-- Features/GoldWindow.lua
-- The ten most profitable crafts your characters know: a passive window that opens beside the
-- auction house, and anywhere with /pa gold (Architecture/20261206-Phase26.md).
--
-- RANKED ONLY WHILE SHOWN. A ranking is a WorkQueue job: each step costs some of the recipes and
-- asks Kaydee about a few items. Every step first reads what the ranking depends on, and starts
-- it over when that has changed. While the window is shown the poll makes the same test, so a
-- scan, a recipe or a setting re-ranks it within a second. Hiding it cancels the job (D10).
--
-- ONE STATE SAYS WHERE THE WINDOW IS (section 4.2). Dismissed, closed by hand at the auction
-- house, is one of its values: the window then stays closed until the auction house closes,
-- whatever the bags do in between (D13).
--
-- BLIZZARD'S FRAMES ARE READ AND NEVER TOUCHED. Whether the auction house is open is the auction
-- scan's read (D11): AUCTION_HOUSE_CLOSED is raised inside the panel's hide path, so nothing here
-- subscribes to it. The window anchors to AuctionHouseFrame and is not parented to it (README
-- rule 6), and has no mouse and no script (D12).

local ADDON_NAME, ns = ...

local FEATURE_ID = "goldWindow"

local format, match, type, tostring, pairs, max = string.format, string.match, type, tostring, pairs, math.max
local concat, insert = table.concat, table.insert

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local WorkQueue = ns.WorkQueue
local STEP = WorkQueue.STEP
local RecipeStore, PriceStore = ns.RecipeStore, ns.PriceStore
local KaydeeBridge, CraftCost = ns.KaydeeBridge, ns.CraftCost
local Neutralize = ns.EscapeGuard.Neutralize

local PADDING = 8
local ROW_HEIGHT = 14
local CELL_GAP = 8
local FOOTER_GAP = 4
-- The title, the rows, the scan's age, and two lines for what was left out.
local WINDOW_HEIGHT = PADDING * 2 + ROW_HEIGHT * (ns.GOLD_ROWS + 4) + FOOTER_GAP
local DEFAULT_ALPHA = 0.8
local QUIET = { 0.70, 0.70, 0.70 }

local PLACE = { HIDDEN = "Hidden", HOUSE = "AtAuctionHouse", AWAY = "Away", DISMISSED = "Dismissed" }
local SIGNAL = { TICK = "Tick", COMMAND = "Command" }
local RANKING = { READY = "Ready", NO_SCAN = "NoScan", OLD_SCAN = "OldScan", NO_RECIPES = "NoRecipes" }

-- Where the window goes next: by where it is, the signal, and whether the auction house is open.
-- What is not here changes nothing (section 4.2).
local NEXT_PLACE = {
    [PLACE.HIDDEN] = {
        [SIGNAL.TICK] = { open = PLACE.HOUSE },
        [SIGNAL.COMMAND] = { open = PLACE.HOUSE, closed = PLACE.AWAY },
    },
    [PLACE.AWAY] = {
        [SIGNAL.TICK] = { open = PLACE.HOUSE },
        [SIGNAL.COMMAND] = { open = PLACE.DISMISSED, closed = PLACE.HIDDEN },
    },
    [PLACE.HOUSE] = {
        [SIGNAL.TICK] = { closed = PLACE.HIDDEN },
        [SIGNAL.COMMAND] = { open = PLACE.DISMISSED, closed = PLACE.HIDDEN },
    },
    [PLACE.DISMISSED] = {
        [SIGNAL.TICK] = { closed = PLACE.HIDDEN },
        [SIGNAL.COMMAND] = { open = PLACE.HOUSE, closed = PLACE.AWAY },
    },
}

-- What a ranking depends on, field by field (section 3.2).
local INPUTS = {
    "recipes", "prices", "vendors", "cutPercent", "scanOld", "minimumListings", "includeUnlearned",
}

local BAG_EVENTS = { "ContainerFrame.OpenBag", "ContainerFrame.CloseBag" }

local COUNTER_NAMES = { "ranks", "ranksAbandoned", "opensAtAuctionHouse", "opensAway", "queueRefused" }

local state = {
    enabled = false,
    -- Bumped on enable and disable: a step or tick from before does nothing.
    generation = 0,
    window = nil,
    place = PLACE.HIDDEN,
    poll = nil,
    job = nil,
    -- The last ranking, kept while the window is hidden: { kind, rows, leftOut, scannedAt?,
    -- inputs, computedAt }.
    ranking = nil,
    counters = {},
    settings = {
        showAtAuctionHouse = true, minimumListings = 2, includeUnlearned = false, offsetX = 6, offsetY = 0,
    },
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- Reads -------------------------------------------------------------------------------------------

-- Open only on a plain true (README rule 10), and only when the window is wanted there.
local function houseOpen()
    if not state.settings.showAtAuctionHouse then
        return false
    end
    local kind, open = ns.AuctionScan.HouseOpen()
    return kind == PLAIN and open == true
end

local function bagShown()
    local bag = _G.ContainerFrameCombinedBags
    if type(bag) ~= "table" then
        return false
    end
    local kind, shown = ClientRead.Call(bag.IsShown, "boolean", bag)
    return kind == PLAIN and shown == true
end

-- What a ranking depends on: equal inputs rank alike.
local function readInputs(now)
    local rules, scan = CraftCost.Rules(), PriceStore.Summary()
    return {
        recipes = RecipeStore.Generation(),
        prices = PriceStore.Generation(),
        vendors = KaydeeBridge.Generation(),
        cutPercent = rules.cutPercent,
        scanOld = scan ~= nil and now - scan.scannedAt > rules.maximumAgeSeconds,
        minimumListings = state.settings.minimumListings,
        includeUnlearned = state.settings.includeUnlearned,
    }
end

local function sameInputs(first, second)
    for index = 1, #INPUTS do
        local field = INPUTS[index]
        if first[field] ~= second[field] then
            return false
        end
    end
    return true
end

-- Who ---------------------------------------------------------------------------------------------

-- What the rows call each character: its first name, or its surname where two characters share
-- a first name (D18). The whole of both would not fit beside a long recipe.
local function shortNames(names)
    local sharing, short = {}, {}
    for _, name in pairs(names) do
        local first = match(name, "^%S+") or name
        sharing[first] = (sharing[first] or 0) + 1
    end
    for key, name in pairs(names) do
        local first, surname = match(name, "^(%S+) (.+)$")
        if first then
            short[key] = sharing[first] > 1 and surname or first
        else
            short[key] = name
        end
    end
    return short
end

-- Whether one character is named before another: the current one, then by name, those whose
-- name was never read last.
local function namedBefore(first, second, currentKey, names)
    if first == currentKey or second == currentKey then
        return first == currentKey
    end
    local firstName, secondName = names[first], names[second]
    if firstName and secondName and firstName ~= secondName then
        return firstName < secondName
    end
    if (firstName == nil) ~= (secondName == nil) then
        return firstName ~= nil
    end
    return tostring(first) < tostring(second)
end

-- pre:  learners holds the keys of the characters who learned the recipe, or is nil; currentKey
--       is nil when the client withholds it
local function whoText(learners, currentKey, names)
    if not learners then
        return "learn"
    end
    local first = learners[1]
    for index = 2, #learners do
        if namedBefore(learners[index], first, currentKey, names) then
            first = learners[index]
        end
    end
    local name = names[first] and Neutralize(names[first]) or "(name unread)"
    if #learners > 1 then
        return format("%s +%d", name, #learners - 1)
    end
    return name
end

-- The ranking -------------------------------------------------------------------------------------

-- Best first: by profit, then by margin, an absent one above any number, then by name (D8).
local function better(first, second)
    if first.profit ~= second.profit then
        return first.profit > second.profit
    end
    if first.margin ~= second.margin then
        return first.margin == nil or (second.margin ~= nil and first.margin > second.margin)
    end
    if first.name ~= second.name then
        return first.name < second.name
    end
    return first.recipeId < second.recipeId
end

-- Puts a row in its place among the best, which stay at most GOLD_ROWS.
local function keepBest(rows, row)
    local position = #rows + 1
    while position > 1 and better(row, rows[position - 1]) do
        position = position - 1
    end
    if position <= ns.GOLD_ROWS then
        insert(rows, position, row)
        rows[ns.GOLD_ROWS + 1] = nil
    end
end

-- Ranks one recipe, or counts the first reason it is left out (section 3.1).
local function judge(rank, recipe)
    local costing, leftOut = CraftCost.Cost(recipe, rank.costInputs), rank.leftOut
    if not costing.complete then
        leftOut.unpricedReagents = leftOut.unpricedReagents + 1
    elseif costing.sale ~= CraftCost.SALE.AUCTION then
        leftOut.noAuctionPrice = leftOut.noAuctionPrice + 1
    elseif costing.listings < rank.inputs.minimumListings then
        leftOut.fewListings = leftOut.fewListings + 1
    elseif costing.profit <= 0 then
        leftOut.unprofitable = leftOut.unprofitable + 1
    else
        keepBest(rank.rows, {
            recipeId = recipe.recipeId, name = recipe.name, profit = costing.profit, margin = costing.margin,
            listings = costing.listings,
        })
    end
end

local function candidatesFor(holders, includeUnlearned)
    local craftable = RecipeStore.CraftableIds()
    if includeUnlearned then
        return craftable
    end
    local learned = {}
    for index = 1, #craftable do
        if holders.learners[craftable[index]] then
            learned[#learned + 1] = craftable[index]
        end
    end
    return learned
end

-- Starts a ranking on these inputs. Returns the kind it ends as when there is nothing to cost.
local function beginRank(rank, inputs)
    rank.inputs = inputs
    rank.rows = {}
    rank.leftOut = { unpricedReagents = 0, noAuctionPrice = 0, fewListings = 0, unprofitable = 0 }
    local scan = PriceStore.Summary()
    rank.scannedAt = scan and scan.scannedAt
    if not scan then
        return RANKING.NO_SCAN
    end
    if inputs.scanOld then
        return RANKING.OLD_SCAN
    end
    rank.holders = RecipeStore.Holders()
    rank.candidates = candidatesFor(rank.holders, inputs.includeUnlearned)
    rank.nextCandidate = 1
    rank.costInputs = CraftCost.Inputs()
    if #rank.candidates == 0 then
        return RANKING.NO_RECIPES
    end
    return nil
end

local function reagentIds(recipe)
    local ids = {}
    for index = 1, #recipe.reagents do
        ids[index] = recipe.reagents[index].itemId
    end
    return ids
end

-- One step's share: at most GOLD_RANK_PER_STEP recipes, or KAYDEE_RESOLVE_PER_STEP items asked
-- of Kaydee. A recipe whose vendors are not all known yet is taken up again in the next step.
-- Returns whether every candidate is done.
local function costSome(rank)
    local asksLeft = ns.KAYDEE_RESOLVE_PER_STEP
    local last = rank.nextCandidate + ns.GOLD_RANK_PER_STEP
    while rank.candidates[rank.nextCandidate] do
        if rank.nextCandidate >= last or asksLeft <= 0 then
            return false
        end
        local recipe = RecipeStore.Recipe(rank.candidates[rank.nextCandidate])
        if recipe then
            local pending, asked = KaydeeBridge.Resolve(reagentIds(recipe), asksLeft)
            if pending > 0 then
                return false
            end
            asksLeft = asksLeft - asked
            judge(rank, recipe)
        end
        rank.nextCandidate = rank.nextCandidate + 1
    end
    return true
end

-- Each kept row's texts. A margin has no bound, so it is not formatted as an integer.
local function writeRows(rank)
    if #rank.rows == 0 then
        return
    end
    local kind, currentKey = ClientRead.Call(_G.UnitGUID, "string", "player")
    if kind ~= PLAIN then
        currentKey = nil
    end
    local learners, names = rank.holders.learners, shortNames(rank.holders.names)
    for index = 1, #rank.rows do
        local row = rank.rows[index]
        row.who = whoText(learners[row.recipeId], currentKey, names)
        row.left = format("%d. %s - %s", index, Neutralize(row.name), row.who)
        row.right = format("%s · %s%d listed", ns.Money.CoinText(row.profit),
            row.margin and format("%.0f%% · ", row.margin * 100) or "", row.listings)
    end
end

local draw

-- The one way a ranking ends with something to show.
local function publish(rank, kind)
    writeRows(rank)
    state.ranking = {
        kind = kind, rows = rank.rows, leftOut = rank.leftOut, scannedAt = rank.scannedAt,
        inputs = rank.inputs, computedAt = time(),
    }
    state.job = nil
    bump("ranks")
    draw()
    return STEP.DONE
end

-- One frame of a ranking.
local function rankStep(rank)
    if rank.generation ~= state.generation or not state.enabled then
        return STEP.ABANDON, "Stale"
    end
    local inputs = readInputs(time())
    if rank.inputs and not sameInputs(rank.inputs, inputs) then
        bump("ranksAbandoned")
        rank.inputs = nil
    end
    if not rank.inputs then
        local ending = beginRank(rank, inputs)
        if ending then
            return publish(rank, ending)
        end
        return STEP.CONTINUE
    end
    if costSome(rank) then
        return publish(rank, RANKING.READY)
    end
    return STEP.CONTINUE
end

-- Ranks when the inputs differ from the last ranking's. A live job sees to its own.
local function rankIfChanged()
    if WorkQueue.IsLive(state.job) then
        return
    end
    if state.ranking and sameInputs(state.ranking.inputs, readInputs(time())) then
        return
    end
    local rank = { generation = state.generation }
    local job, refusal = WorkQueue.Start(FEATURE_ID, "gold ranking", function()
        return rankStep(rank)
    end)
    if not job then
        bump("queueRefused")
        ns.Log.Once("goldwindow:queue", format(
            "the gold window could not rank yet (%s); it tries again each second", tostring(refusal)))
        return
    end
    state.job = job
end

-- The frame ---------------------------------------------------------------------------------------

-- The skills window's opacity, as the craft panel takes it.
local function panelAlpha()
    local alpha = ns.ConfigStore.Get("equippedSkills", "panelAlpha")
    if type(alpha) ~= "number" then
        return DEFAULT_ALPHA
    end
    return alpha
end

-- Made once, at enable, with every row it will ever need.
local function ensureWindow()
    if state.window then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonGold",
        width = ns.GOLD_WINDOW_WIDTH,
        height = WINDOW_HEIGHT,
        alpha = panelAlpha(),
        strata = ns.GOLD_WINDOW_STRATA,
        ownerKey = "goldwindow",
        ownerLabel = "the gold window",
    })
    local frame = chrome.frame
    frame:SetClampedToScreen(true)

    local function newText(justify, top, height)
        local text = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        text:SetJustifyH(justify)
        text:SetHeight(height)
        if justify == "LEFT" then
            text:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING, top)
        end
        text:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PADDING, top)
        return text
    end
    local function newRow(index)
        local top = -(PADDING + index * ROW_HEIGHT)
        local row = { left = newText("LEFT", top, ROW_HEIGHT), right = newText("RIGHT", top, ROW_HEIGHT), top = top }
        row.left:SetWordWrap(false)
        return row
    end

    local title = newRow(0)
    title.right:SetTextColor(QUIET[1], QUIET[2], QUIET[3])
    local rows = {}
    for index = 1, ns.GOLD_ROWS do
        rows[index] = newRow(index)
    end
    local footerTop = -(PADDING + (ns.GOLD_ROWS + 1) * ROW_HEIGHT + FOOTER_GAP)
    local scanLine = newText("LEFT", footerTop, ROW_HEIGHT)
    scanLine:SetTextColor(QUIET[1], QUIET[2], QUIET[3])
    scanLine:SetWordWrap(false)
    local leftOutLine = newText("LEFT", footerTop - ROW_HEIGHT, ROW_HEIGHT * 2)
    leftOutLine:SetTextColor(QUIET[1], QUIET[2], QUIET[3])
    leftOutLine:SetWordWrap(true)
    leftOutLine:SetJustifyV("TOP")
    state.window = {
        chrome = chrome, frame = frame, title = title, rows = rows, scanLine = scanLine, leftOutLine = leftOutLine,
    }
end

-- The left text ends where the right one begins, or at the window's edge when there is none, and
-- is cut short there.
local function fillRow(row, left, right)
    local paired = right ~= ""
    if row.paired ~= paired then
        if paired then
            row.left:SetPoint("TOPRIGHT", row.right, "TOPLEFT", -CELL_GAP, 0)
        else
            row.left:SetPoint("TOPRIGHT", state.window.frame, "TOPRIGHT", -PADDING, row.top)
        end
        row.paired = paired
    end
    row.left:SetText(left)
    row.right:SetText(right)
end

-- What the first row says instead of a craft, or nil.
local function messageFor(ranking, now)
    if ranking.kind == RANKING.NO_SCAN then
        return "No auction scan yet"
    end
    if ranking.kind == RANKING.OLD_SCAN then
        return format("The last scan is %s old: scan again", CraftCost.AgeText(max(0, now - ranking.scannedAt)))
    end
    if ranking.kind == RANKING.NO_RECIPES then
        return "No recipes in the index yet: open each profession once"
    end
    if #ranking.rows == 0 then
        return "No craft makes a profit at these prices"
    end
    return nil
end

local function leftOutText(ranking)
    local leftOut, parts = ranking.leftOut, {}
    if leftOut.unpricedReagents > 0 then
        parts[#parts + 1] = format("%d with an unpriced reagent", leftOut.unpricedReagents)
    end
    if leftOut.noAuctionPrice > 0 then
        parts[#parts + 1] = format("%d not on the auction house", leftOut.noAuctionPrice)
    end
    if leftOut.fewListings > 0 then
        parts[#parts + 1] = format("%d with fewer than %d listings", leftOut.fewListings, ranking.inputs.minimumListings)
    end
    if leftOut.unprofitable > 0 then
        parts[#parts + 1] = format("%d at a loss", leftOut.unprofitable)
    end
    if #parts == 0 then
        return ""
    end
    return "Left out: " .. concat(parts, ", ")
end

-- The last ranking, with the scan's age as it is now. The rows stay while a new one runs.
draw = function()
    local window, ranking, now = state.window, state.ranking, time()
    fillRow(window.title, "Most profitable crafts", WorkQueue.IsLive(state.job) and "Ranking..." or "")
    for index = 1, ns.GOLD_ROWS do
        local row = ranking and ranking.rows[index]
        fillRow(window.rows[index], row and row.left or "", row and row.right or "")
    end
    local message = ranking and messageFor(ranking, now)
    if message then
        fillRow(window.rows[1], message, "")
    end
    local ready = ranking and ranking.kind == RANKING.READY
    window.scanLine:SetText(ready and format("From a scan %s old",
        CraftCost.AgeText(max(0, now - ranking.scannedAt))) or "")
    window.leftOutLine:SetText(ready and leftOutText(ranking) or "")
    ns.PanelChrome.SetAlpha(window.chrome, panelAlpha())
end

-- An anchor to Blizzard's frame, never a parent (rule 6).
local function placeWindow()
    local frame = state.window.frame
    frame:ClearAllPoints()
    if state.place == PLACE.HOUSE then
        local house = _G.AuctionHouseFrame
        if type(house) == "table" then
            frame:SetPoint("TOPLEFT", house, "TOPRIGHT", state.settings.offsetX, state.settings.offsetY)
            return
        end
        ns.Log.Once("goldwindow:nohouse", "the auction house's window was not found, so the gold window is centred")
    end
    frame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
end

-- Showing and hiding ------------------------------------------------------------------------------

local function nextPlace(place, open, signal)
    return NEXT_PLACE[place][signal][open and "open" or "closed"] or place
end

local function isShown()
    return state.place == PLACE.HOUSE or state.place == PLACE.AWAY
end

local function showWindow()
    placeWindow()
    rankIfChanged()
    draw()
    state.window.frame:Show()
end

local function hideWindow()
    WorkQueue.Cancel(state.job)
    state.job = nil
    if state.window then
        state.window.frame:Hide()
    end
end

local function take(signal)
    local place = nextPlace(state.place, houseOpen(), signal)
    if place == state.place then
        return
    end
    state.place = place
    if isShown() then
        bump(place == PLACE.HOUSE and "opensAtAuctionHouse" or "opensAway")
        showWindow()
    else
        hideWindow()
    end
end

-- The poll ----------------------------------------------------------------------------------------

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

local pollTick

local function startPoll()
    local generation = state.generation
    state.poll = C_Timer.NewTicker(ns.GOLD_POLL_SECONDS, function()
        if not state.enabled or generation ~= state.generation then
            return
        end
        local ok, err = ns.Isolation.Call(pollTick)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised refreshing the gold window", err)
        end
    end)
end

-- It runs while the bags are open, which the auction house opens, and while there is a place to
-- leave: so a dismissed window still sees the auction house close.
local function settlePoll()
    if bagShown() or state.place ~= PLACE.HIDDEN then
        if not state.poll then
            startPoll()
        end
    else
        stopPoll()
    end
end

local function react(signal)
    take(signal)
    settlePoll()
end

pollTick = function()
    react(SIGNAL.TICK)
    if isShown() then
        rankIfChanged()
        draw()
    end
end

-- Both bag callbacks, a frame after Blizzard's OnShow or OnHide, through Dispatch.
local function onBagSignal()
    if state.enabled then
        react(SIGNAL.TICK)
    end
end

-- Lifecycle ---------------------------------------------------------------------------------------

local function readSettings(config)
    local settings, own = config and config.settings or {}, state.settings
    own.showAtAuctionHouse = settings.showAtAuctionHouse ~= false
    own.includeUnlearned = settings.includeUnlearned == true
    for _, key in ipairs({ "minimumListings", "offsetX", "offsetY" }) do
        if type(settings[key]) == "number" then
            own[key] = settings[key]
        end
    end
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local timer = _G.C_Timer
    if type(timer) ~= "table" or not ClientRead.Available(timer.NewTicker) then
        local missing = "this client has no C_Timer.NewTicker"
        ns.Log.Once("goldwindow:api", "the gold window is off: " .. missing)
        return nil, missing, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    ensureWindow()
    for index = 1, #BAG_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, BAG_EVENTS[index], onBagSignal)
        if not token then
            return nil, format("cannot follow %s (%s)", BAG_EVENTS[index], tostring(reason))
        end
    end
    KaydeeBridge.Attach()
    state.enabled = true
    state.generation = state.generation + 1
    -- The auction house, or the bags, may already be open: /pa on, or the settings window.
    react(SIGNAL.TICK)
    return true
end

-- Registry releases the subscriptions after this returns; the ticker is ours to cancel.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    stopPoll()
    state.place = PLACE.HIDDEN
    hideWindow()
end

-- minimumListings and includeUnlearned are inputs, so a shown window's next tick ranks on them.
local function onConfigChanged(config, key)
    readSettings(config)
    if key == "showAtAuctionHouse" then
        react(SIGNAL.TICK)
    elseif (key == "offsetX" or key == "offsetY") and isShown() then
        placeWindow()
    end
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Gold window",
    description = "The ten most profitable crafts your characters know, at the last auction scan's prices. It opens beside the auction house; /pa gold shows or hides it anywhere.",
    settingsPage = ns.SETTINGS_PAGE.TRADE,
    settingsOrder = 40,
    settings = {
        showAtAuctionHouse = true,
        minimumListings = 2,
        includeUnlearned = false,
        offsetX = 6,
        offsetY = 0,
    },
    schema = {
        showAtAuctionHouse = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Show beside the auction house", order = 1,
        },
        minimumListings = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Fewest listings to rank", order = 2,
            description = "A product with fewer listings is left out. 1 leaves none out.",
            unit = ns.ConfigSchema.UNIT.COUNT,
            minimum = 1, maximum = 20, step = 1,
        },
        includeUnlearned = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Include recipes to learn", order = 3,
            description = "Recipes your professions list that none of your characters has learned.",
        },
        offsetX = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Horizontal offset", order = 4,
            description = "From the auction house's right edge.",
            unit = ns.ConfigSchema.UNIT.PIXELS,
            minimum = -400, maximum = 400, step = 1,
        },
        offsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Vertical offset", order = 5,
            unit = ns.ConfigSchema.UNIT.PIXELS,
            minimum = -400, maximum = 400, step = 1,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- What /pa gold runs and the harness reads ----------------------------------------------------------

ns.GoldWindow = {
    COUNTER_NAMES = COUNTER_NAMES,
    PLACE = PLACE,
    SIGNAL = SIGNAL,
    RANKING = RANKING,
    NextPlace = nextPlace,

    -- /pa gold. Isolated like a handler. Returns where the window is now, or nil when it is off.
    Toggle = function()
        if not state.enabled then
            return nil
        end
        local ok, err = ns.Isolation.Call(react, SIGNAL.COMMAND)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised showing the gold window", err)
            return nil
        end
        return state.place
    end,

    Inspect = function()
        local window = state.window
        return {
            enabled = state.enabled,
            place = state.place,
            ranking = state.ranking,
            rankingNow = WorkQueue.IsLive(state.job),
            polling = state.poll ~= nil,
            frame = window and window.frame,
            title = window and window.title,
            rows = window and window.rows,
            scanLine = window and window.scanLine,
            leftOutLine = window and window.leftOutLine,
            counters = state.counters,
        }
    end,

    CounterLine = function(counters)
        local parts = {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, (counters or {})[name] or 0)
        end
        return concat(parts, " ")
    end,
}
