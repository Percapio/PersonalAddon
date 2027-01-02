-- Features/CraftPanel.lua
-- A passive panel beside the profession window: what the selected recipe costs, what it sells
-- for, the profit, and the skill-ups left. And a line on a reagent's tooltip saying where it is
-- found (Architecture/20261206-Phase25.md sections 5 and 6).
--
-- BLIZZARD'S WINDOW IS READ AND NEVER TOUCHED. The panel is our own frame under UIParent,
-- anchored to ProfessionsFrame and not parented to it (README rule 6), with no mouse and no
-- script. The window's state reaches us through EventRegistry callbacks, a frame later, and
-- through reads, every one of them through ClientRead.
--
-- ONE REDRAW JOB, AND NO OTHER WAY TO DRAW. A redraw is a WorkQueue job: it reads the view,
-- waits a bounded time for item data, asks Kaydee about the reagents, then costs and draws. A
-- job the queue refuses draws nothing, and the poll asks again. So Kaydee's vendor lookup never
-- runs outside a step (D14).
--
-- THE SAME JOB THEN LOOKS THE ZONES UP (Architecture/20261225-Phase29.md section 4.5). The panel
-- draws first; each frame after it reads a few of the creatures that drop a reagent, and the line
-- comes when that reagent's walk ends. As one job it looks at the view before anything else in every
-- frame, so no creature is read for a recipe that is no longer on show.
--
-- THE POLL COMPARES. While the window is shown, each tick compares what a redraw would draw
-- with what the last one drew, and asks for one when they differ. That catches what no callback
-- announces: the recipe selected as the window opens, the overview tab, a skill-up, a scan. It
-- stands back only until the recipe is drawn, not while the zones are looked up.
--
-- NO ITEM DATA IS REQUESTED (D16; Architecture/PROJECT.md, Hazards). Names and the product's
-- sell price come from the client's cache, which the window fills for what it shows. What is
-- not there yet is retried for ITEM_DATA_RETRY_FRAMES, drawn as unread, and looked for again by
-- the poll.

local ADDON_NAME, ns = ...

local FEATURE_ID = "craftPanel"

local format, type, tostring, pcall, next = string.format, type, tostring, pcall, next
local floor, min, max, concat, remove = math.floor, math.min, math.max, table.concat, table.remove

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local WorkQueue = ns.WorkQueue
local STEP = WorkQueue.STEP
local RecipeStore, PriceStore = ns.RecipeStore, ns.PriceStore
local ROOM = RecipeStore.ROOM
local KaydeeBridge, CraftCost, RecipeColours = ns.KaydeeBridge, ns.CraftCost, ns.RecipeColours
local SOURCE, SALE = CraftCost.SOURCE, CraftCost.SALE
local ReagentSources, QuestieDBBridge = ns.ReagentSources, ns.QuestieDBBridge
local WALK = ReagentSources.WALK

local PANEL_PADDING = 6
local ROW_HEIGHT = 14
local CELL_GAP = 6
-- The skill, the reagents, "+N more", the cost, the sale, the cut, the result and the age.
local ROW_CAPACITY = ns.CRAFT_PANEL_MAX_REAGENTS + 9

local COLOUR = {
    TEXT = { 1.00, 1.00, 1.00 },
    QUIET = { 0.70, 0.70, 0.70 },
    -- The skill line while the recipe gives skill-ups: #9DD9F3, the user's choice (Patch 05 D9).
    SKILL = { 157 / 255, 217 / 255, 243 / 255 },
    GAIN = { 0.40, 0.85, 0.40 },
    LOSS = { 1.00, 0.35, 0.35 },
}

local SOURCE_WORD = { [SOURCE.AUCTION] = "auction", [SOURCE.VENDOR] = "vendor" }

local VIEW = { SHOWN = "Shown", READING = "Reading", NOT_INDEXED = "NotIndexed", HIDDEN = "Hidden" }
local HIDDEN = {
    DISABLED = "Disabled", WINDOW = "WindowHidden", PAGE = "PageHidden", NOT_READY = "NotReady",
    LINKED = "Linked", GUILD = "Guild", NPC = "NpcCrafting", IDENTITY = "IdentityWithheld",
    NO_RECIPE = "NoRecipeSelected",
}
local MESSAGE = {
    [VIEW.READING] = "Reading recipes...",
    [VIEW.NOT_INDEXED] = "Not in the recipe index: open /pa recipes",
}

-- What the client had not loaded when a redraw drew, and the counter each adds to.
local UNREAD = { NAME = "Name", SELL_PRICE = "SellPrice" }
local UNREAD_COUNTER = { [UNREAD.NAME] = "namesUnresolved", [UNREAD.SELL_PRICE] = "sellPricesUnread" }

-- What the poll compares, field by field, of a drawn state.
local COMPARED = {
    "kind", "reason", "recipeId", "recipes", "prices", "vendors", "cutPercent", "maximumAgeSeconds",
}

local WINDOW_EVENTS = { "ProfessionsFrame.Show", "ProfessionsFrame.Hide" }
local SELECTION_EVENTS = { "Professions.RecipeSelected", "Professions.ProfessionSelected" }

local TRADE_SKILL_FLAGS = { "IsTradeSkillReady", "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting" }

local COUNTER_NAMES = {
    "redraws", "redrawsAbandoned", "namesUnresolved", "sellPricesUnread", "recipesNotIndexed",
    "hookRaises", "queueRefused",
}

-- The item post-call, at most once per UI load: there is no RemoveTooltipPostCall.
local registered = false

local state = {
    enabled = false,
    -- Bumped on enable and disable: a step or tick from before does nothing.
    generation = 0,
    panel = nil,
    visible = false,
    poll = nil,
    job = nil,
    -- Whether the live job has drawn its recipe and is looking the zones up.
    walking = false,
    redrawWanted = false,
    -- The recipe the index does not hold yet, and since when: { recipeId, since, counted }.
    wait = nil,
    -- What the last redraw drew, for the poll to compare.
    drawn = nil,
    lines = {},
    costing = nil,
    -- "Found in: ...", "Fished in: ..." or "Looted in: ..." by item id, for the recipe on show.
    zoneLines = {},
    counters = {},
    settings = { panelOffsetX = 80, panelOffsetY = 0, showZones = true },
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- Reads -------------------------------------------------------------------------------------------

local function tradeSkillFunction(name)
    local api = _G.C_TradeSkillUI
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- A guard must read plainly: a withheld one hides the panel, whichever way it asks (rule 10).
local function readFlag(name, wanted)
    local kind, value = ClientRead.Call(tradeSkillFunction(name), "boolean")
    return kind == PLAIN and value == wanted
end

local function readShown(frame)
    if type(frame) ~= "table" then
        return false
    end
    local kind, shown = ClientRead.Call(frame.IsShown, "boolean", frame)
    return kind == PLAIN and shown == true
end

-- The selected recipe, or nil. GetRecipeInfo only returns a field (premise
-- SCHEMATIC-FORM-RECIPE-INFO), so calling it writes nothing in our name.
local function readRecipeId(page)
    local formKind, form = ClientRead.Field(page, "SchematicForm", "table")
    if formKind ~= PLAIN then
        return nil
    end
    local infoKind, recipeInfo = ClientRead.Call(form.GetRecipeInfo, "table", form)
    if infoKind ~= PLAIN then
        return nil
    end
    local idKind, recipeId = ClientRead.Field(recipeInfo, "recipeID", "number")
    if idKind ~= PLAIN or recipeId <= 0 then
        return nil
    end
    return recipeId
end

local function hiddenBecause(reason)
    return { kind = VIEW.HIDDEN, reason = reason }
end

-- What the panel should show now (section 5.2). Reads only; writes nothing. wait is state.wait.
local function readView(now, wait)
    if not state.enabled then
        return hiddenBecause(HIDDEN.DISABLED)
    end
    local window = _G.ProfessionsFrame
    if not readShown(window) then
        return hiddenBecause(HIDDEN.WINDOW)
    end
    -- The overview tab's book page replaces this page, and leaves the window shown, the trade
    -- skill open and the form's recipe in place (premise PROFESSIONS-BOOK-HIDES-CRAFTING).
    local pageKind, page = ClientRead.Field(window, "CraftingPage", "table")
    if pageKind ~= PLAIN or not readShown(page) then
        return hiddenBecause(HIDDEN.PAGE)
    end
    if not readFlag("IsTradeSkillReady", true) then
        return hiddenBecause(HIDDEN.NOT_READY)
    end
    if not readFlag("IsTradeSkillLinked", false) then
        return hiddenBecause(HIDDEN.LINKED)
    end
    if not readFlag("IsTradeSkillGuild", false) then
        return hiddenBecause(HIDDEN.GUILD)
    end
    if not readFlag("IsNPCCrafting", false) then
        return hiddenBecause(HIDDEN.NPC)
    end
    local keyKind, characterKey = ClientRead.Call(_G.UnitGUID, "string", "player")
    if keyKind ~= PLAIN then
        return hiddenBecause(HIDDEN.IDENTITY)
    end
    local recipeId = readRecipeId(page)
    if not recipeId then
        return hiddenBecause(HIDDEN.NO_RECIPE)
    end
    local recipe = RecipeStore.Recipe(recipeId)
    if recipe then
        return { kind = VIEW.SHOWN, recipeId = recipeId, recipe = recipe, characterKey = characterKey }
    end
    if wait and wait.recipeId == recipeId and now - wait.since >= ns.CRAFT_PANEL_RECIPE_WAIT_SECONDS then
        return { kind = VIEW.NOT_INDEXED, recipeId = recipeId }
    end
    return { kind = VIEW.READING, recipeId = recipeId }
end

local function sameView(first, second)
    return first.kind == second.kind and first.reason == second.reason and first.recipeId == second.recipeId
end

-- Item data ---------------------------------------------------------------------------------------

-- An item's name from the client's cache, or nil while it is not there.
local function readItemName(itemId)
    local itemApi = _G.C_Item
    if type(itemApi) ~= "table" then
        return nil
    end
    local kind, name = ClientRead.Call(itemApi.GetItemNameByID, "string", itemId)
    if kind ~= PLAIN or name == "" then
        return nil
    end
    return name
end

-- The drawn reagents' names, and a list of what is not loaded: each name that is not, and the
-- sell price of a product with no auction price.
local function readItemData(recipe)
    local names, unread = {}, {}
    for index = 1, min(#recipe.reagents, ns.CRAFT_PANEL_MAX_REAGENTS) do
        local itemId = recipe.reagents[index].itemId
        names[itemId] = readItemName(itemId)
        if not names[itemId] then
            unread[#unread + 1] = { what = UNREAD.NAME, itemId = itemId }
        end
    end
    local product = recipe.outputItemId
    if product and PriceStore.UnitPrice(product) ~= PriceStore.PRICED
            and CraftCost.Inputs().sellPrice(product) == nil then
        unread[#unread + 1] = { what = UNREAD.SELL_PRICE, itemId = product }
    end
    return names, unread
end

local function readsNow(item)
    if item.what == UNREAD.NAME then
        return readItemName(item.itemId) ~= nil
    end
    return CraftCost.Inputs().sellPrice(item.itemId) ~= nil
end

-- What was drawn ------------------------------------------------------------------------------------

-- A view as the poll compares it, with the generations and settings its costs came from.
local function drawnState(view, unread)
    local rules = CraftCost.Rules()
    return {
        kind = view.kind,
        reason = view.reason,
        recipeId = view.recipeId,
        recipes = RecipeStore.Generation(),
        prices = PriceStore.Generation(),
        vendors = KaydeeBridge.Generation(),
        cutPercent = rules.cutPercent,
        maximumAgeSeconds = rules.maximumAgeSeconds,
        unread = unread,
    }
end

local function needsRedraw(view)
    local drawn = state.drawn
    if not drawn then
        return true
    end
    local current = drawnState(view)
    for index = 1, #COMPARED do
        local field = COMPARED[index]
        if drawn[field] ~= current[field] then
            return true
        end
    end
    for index = 1, #drawn.unread do
        if readsNow(drawn.unread[index]) then
            return true
        end
    end
    return false
end

-- Lines -----------------------------------------------------------------------------------------------

-- A vendor's unit price can be a fraction of a copper. It is rounded here, for display only.
local function coins(amount)
    return ns.Money.CoinText(floor(amount + 0.5))
end

local function skillUps(count)
    return format("%d skill-up%s", count, count == 1 and "" or "s")
end

-- The skill line and its colour, or nil (Architecture/20261231-Patch08.md section 3.2). The count ends
-- at the grey point, or at the profession's maximum when that comes first; at a maximum there are no
-- skill-ups to count. A recipe still orange or yellow gives both counts, when its green point is known
-- and comes before that end.
local function skillText(recipe, characterKey)
    local skill, grey = RecipeStore.Skill(characterKey, recipe.professionId), recipe.maxTrivialLevel
    if not skill or not grey then
        return nil
    end
    local level, maximum = skill.skillLevel, skill.maxSkillLevel
    if level >= grey then
        return "Grey: no skill-ups", COLOUR.QUIET
    end
    local room = RecipeStore.SkillRoom(level, maximum)
    if room == ROOM.HIGHEST then
        return format("No skill-ups: %d is the highest", maximum), COLOUR.QUIET
    end
    if room == ROOM.UNTRAINED then
        return format("No skill-ups until you train past %d", maximum), COLOUR.QUIET
    end
    local capped = maximum < grey
    local lastSkill = min(maximum, grey)
    local kind, _, green = RecipeColours.Points(recipe.recipeId, grey)
    if kind == RecipeColours.KNOWN and level < green and green < lastSkill then
        return format("%s to green at %d, %d to %s at %d", skillUps(green - level), green, lastSkill - level,
            capped and "your cap" or "grey", lastSkill), COLOUR.SKILL
    end
    return format(capped and "%s left, your cap is %d" or "%s left, grey at %d", skillUps(lastSkill - level), lastSkill),
        COLOUR.SKILL
end

local function reagentTexts(line, name)
    local left = format("%d × %s", line.quantity, ns.EscapeGuard.Neutralize(name or format("item %d", line.itemId)))
    if line.source == SOURCE.UNPRICED then
        return left, "no price"
    end
    return left, format("%s %s · %s", coins(line.unit), SOURCE_WORD[line.source], coins(line.subtotal))
end

local function saleText(recipe, costing)
    local text
    if costing.sale == SALE.AUCTION then
        text = format("Sells for (%d listing%s)", costing.listings, costing.listings == 1 and "" or "s")
    elseif costing.sale == SALE.VENDOR then
        text = "Vendor value"
    elseif costing.sale == SALE.UNREAD then
        return "Sale value not read yet"
    else
        return "Nothing to sell"
    end
    if recipe.quantityMax > recipe.quantityMin then
        text = format("%s, makes %d-%d", text, recipe.quantityMin, recipe.quantityMax)
    end
    return text
end

-- The scan's age, whether or not this recipe used one of its prices (audit finding 7).
local function ageText(rules)
    local scan = PriceStore.Summary()
    if not scan then
        return "No auction scan yet"
    end
    local age = max(0, time() - scan.scannedAt)
    return format("Prices from a scan %s old%s", CraftCost.AgeText(age),
        age > rules.maximumAgeSeconds and " (old)" or "")
end

-- The panel's lines for one costing (section 5.4).
local function linesFor(view, costing, names)
    local recipe, rules = view.recipe, CraftCost.Rules()
    local lines = {}
    local function add(left, right, colour)
        lines[#lines + 1] = { left = left, right = right or "", colour = colour or COLOUR.TEXT }
    end

    local skill, skillColour = skillText(recipe, view.characterKey)
    if skill then
        add(skill, nil, skillColour)
    end
    local drawn = min(#costing.reagents, ns.CRAFT_PANEL_MAX_REAGENTS)
    for index = 1, drawn do
        local line = costing.reagents[index]
        add(reagentTexts(line, names[line.itemId]))
    end
    if #costing.reagents > drawn then
        add(format("+%d more", #costing.reagents - drawn), nil, COLOUR.QUIET)
    end
    add(costing.complete and "Cost" or "Cost (incomplete)", coins(costing.cost))
    add(saleText(recipe, costing), costing.saleValue and coins(costing.saleValue))
    if costing.sale == SALE.AUCTION then
        add(format("Auction house cut (%d%%)", rules.cutPercent), "-" .. coins(costing.cut))
    end
    -- No result without a sale value (audit finding 7).
    if costing.saleValue then
        if not costing.profit then
            add("Profit unknown: a reagent has no price", nil, COLOUR.QUIET)
        elseif costing.profit < 0 then
            add("Loss", coins(-costing.profit), COLOUR.LOSS)
        else
            add("Profit", coins(costing.profit), COLOUR.GAIN)
        end
    end
    add(ageText(rules), nil, COLOUR.QUIET)
    return lines
end

-- Where the drawn reagents come from: the lines that can be said at once, and a list of the items whose
-- droppers must be walked first, in the order drawn. Neither with showZones off, nor for a reagent a
-- friendly vendor keeps in stock (Phase 25 D20; Phase 29 D10).
local function zoneLinesFor(recipe, names)
    local zoneLines, unwalked, listed = {}, {}, {}
    if not state.settings.showZones then
        return zoneLines, unwalked
    end
    for index = 1, min(#recipe.reagents, ns.CRAFT_PANEL_MAX_REAGENTS) do
        local itemId = recipe.reagents[index].itemId
        if not listed[itemId] and KaydeeBridge.UnitPrice(itemId) == KaydeeBridge.PRICE.NO_VENDOR then
            listed[itemId] = true
            local reading = ReagentSources.Known(itemId, names[itemId])
            zoneLines[itemId] = ReagentSources.TooltipLine(reading)
            if ReagentSources.NeedsWalk(reading) then
                unwalked[#unwalked + 1] = itemId
            end
        end
    end
    return zoneLines, unwalked
end

-- The frame -------------------------------------------------------------------------------------------

local function rowOffset(index)
    return -(PANEL_PADDING + (index - 1) * ROW_HEIGHT)
end

-- Made once, at enable, with every row it will ever need.
local function ensurePanel()
    if state.panel then
        return
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonCraftPanel",
        width = ns.CRAFT_PANEL_WIDTH,
        height = PANEL_PADDING * 2 + ROW_HEIGHT,
        strata = ns.CRAFT_PANEL_STRATA,
        ownerKey = "craftpanel",
        ownerLabel = "the craft panel",
    })
    local frame = chrome.frame
    frame:SetClampedToScreen(true)
    local rows = {}
    for index = 1, ROW_CAPACITY do
        local left = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        left:SetPoint("TOPLEFT", frame, "TOPLEFT", PANEL_PADDING, rowOffset(index))
        left:SetHeight(ROW_HEIGHT)
        left:SetJustifyH("LEFT")
        left:SetWordWrap(false)
        local right = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        right:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PANEL_PADDING, rowOffset(index))
        right:SetHeight(ROW_HEIGHT)
        right:SetJustifyH("RIGHT")
        rows[index] = { left = left, right = right, paired = nil }
    end
    state.panel = { chrome = chrome, frame = frame, rows = rows }
end

-- The left text ends where the right one begins, or at the panel's edge when there is none, and
-- is cut short there.
local function fillRow(index, line)
    local row = state.panel.rows[index]
    local paired = line.right ~= ""
    if row.paired ~= paired then
        if paired then
            row.left:SetPoint("TOPRIGHT", row.right, "TOPLEFT", -CELL_GAP, 0)
        else
            row.left:SetPoint("TOPRIGHT", state.panel.frame, "TOPRIGHT", -PANEL_PADDING, rowOffset(index))
        end
        row.paired = paired
    end
    row.left:SetText(line.left)
    row.right:SetText(line.right)
    row.left:SetTextColor(line.colour[1], line.colour[2], line.colour[3])
    row.right:SetTextColor(line.colour[1], line.colour[2], line.colour[3])
end

-- An anchor to Blizzard's window, never a parent (rule 6).
local function placePanel()
    local window = _G.ProfessionsFrame
    if not state.panel or type(window) ~= "table" then
        return
    end
    local frame = state.panel.frame
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", window, "TOPRIGHT", state.settings.panelOffsetX, state.settings.panelOffsetY)
end

local function drawLines(lines)
    local panel = state.panel
    local count = min(#lines, ROW_CAPACITY)
    for index = 1, count do
        fillRow(index, lines[index])
    end
    for index = count + 1, ROW_CAPACITY do
        panel.rows[index].left:SetText("")
        panel.rows[index].right:SetText("")
    end
    panel.frame:SetHeight(PANEL_PADDING * 2 + ROW_HEIGHT * count)
    if not state.visible then
        placePanel()
        panel.frame:Show()
        state.visible = true
    end
    state.lines = lines
    bump("redraws")
end

local function hidePanel()
    if state.panel then
        state.panel.frame:Hide()
    end
    state.visible = false
    state.lines = {}
    state.costing = nil
    state.zoneLines = {}
end

-- The redraw job ----------------------------------------------------------------------------------------

local scheduleRedraw

-- The one way a job ends: it honours redrawWanted. What it drew was noted when it drew it, so a scan
-- that ends while the zones are looked up still differs from it.
local function endRedraw()
    state.job, state.walking = nil, false
    if state.redrawWanted then
        state.redrawWanted = false
        scheduleRedraw()
    end
    return STEP.DONE
end

-- The wait for the index (section 5.2): it starts with "Reading recipes...", runs while the same
-- recipe is missing, and counts once when it runs out.
local function settleWait(view, now)
    local wait = state.wait
    if view.kind == VIEW.READING then
        if not wait or wait.recipeId ~= view.recipeId then
            state.wait = { recipeId = view.recipeId, since = now, counted = false }
        end
    elseif view.kind == VIEW.NOT_INDEXED then
        if not wait.counted then
            wait.counted = true
            bump("recipesNotIndexed")
        end
    else
        state.wait = nil
    end
end

local function drawMessage(view)
    state.costing = nil
    state.zoneLines = {}
    drawLines({ { left = MESSAGE[view.kind], right = "", colour = COLOUR.QUIET } })
end

-- Draws a recipe. Returns the reagents whose droppers are still to be walked.
local function drawRecipe(view, names)
    local costing = CraftCost.Cost(view.recipe, CraftCost.Inputs())
    state.costing = costing
    local zoneLines, unwalked = zoneLinesFor(view.recipe, names)
    state.zoneLines = zoneLines
    drawLines(linesFor(view, costing, names))
    return unwalked
end

local function reagentIds(recipe)
    local ids = {}
    for index = 1, #recipe.reagents do
        ids[index] = recipe.reagents[index].itemId
    end
    return ids
end

-- Back to the start of a redraw, whatever stage it was in.
local function startOver(redraw)
    redraw.tries, redraw.dataSettled = 0, false
    redraw.unwalked, redraw.walk = nil, nil
    state.walking = false
end

-- One frame of the zones' stage: one step of the walk for the first reagent left. Its line is added
-- when the walk is done. A walk QuestieDB does not answer adds nothing, and is tried again at the next
-- redraw; with no QuestieDB to ask, the rest are not tried, and the bridge says so once a UI load.
local function zoneStep(redraw)
    local itemId = redraw.unwalked[1]
    redraw.walk = redraw.walk or ReagentSources.NewWalk(itemId)
    local outcome, answer = ReagentSources.WalkStep(redraw.walk)
    if outcome == WALK.CONTINUE then
        return STEP.CONTINUE
    end
    if outcome == WALK.DONE then
        state.zoneLines[itemId] = ReagentSources.TooltipLine(answer)
    elseif not QuestieDBBridge.IsAvailable() then
        QuestieDBBridge.Require(FEATURE_ID)
        return endRedraw()
    end
    redraw.walk = nil
    remove(redraw.unwalked, 1)
    if #redraw.unwalked == 0 then
        return endRedraw()
    end
    return STEP.CONTINUE
end

-- One frame of a redraw (section 5.3). Each begins by reading the view again: one that differs
-- from the frame before starts the redraw over. Once the recipe is drawn, a redraw asked for
-- meanwhile does too.
local function redrawStep(redraw)
    if redraw.generation ~= state.generation or not state.enabled then
        return STEP.ABANDON, "Stale"
    end
    local now = GetTime()
    local view = readView(now, state.wait)
    if redraw.view and not sameView(redraw.view, view) then
        bump("redrawsAbandoned")
        startOver(redraw)
    end
    redraw.view = view

    settleWait(view, now)
    if view.kind == VIEW.HIDDEN then
        hidePanel()
        state.drawn = drawnState(view, {})
        return endRedraw()
    end
    if view.kind ~= VIEW.SHOWN then
        drawMessage(view)
        state.drawn = drawnState(view, {})
        return endRedraw()
    end
    if redraw.unwalked then
        if not state.redrawWanted then
            return zoneStep(redraw)
        end
        state.redrawWanted = false
        startOver(redraw)
    end

    if not redraw.dataSettled then
        redraw.names, redraw.unread = readItemData(view.recipe)
        if #redraw.unread > 0 and redraw.tries < ns.ITEM_DATA_RETRY_FRAMES then
            redraw.tries = redraw.tries + 1
            return STEP.CONTINUE
        end
        redraw.dataSettled = true
    end
    local pending = KaydeeBridge.Resolve(reagentIds(view.recipe), ns.KAYDEE_RESOLVE_PER_STEP)
    if pending > 0 then
        return STEP.CONTINUE
    end
    local unwalked = drawRecipe(view, redraw.names)
    state.drawn = drawnState(view, redraw.unread)
    for index = 1, #redraw.unread do
        bump(UNREAD_COUNTER[redraw.unread[index].what])
    end
    if #unwalked == 0 then
        return endRedraw()
    end
    redraw.unwalked = unwalked
    state.walking = true
    return STEP.CONTINUE
end

-- One job at a time. A request while one is live makes it run once more when it ends.
scheduleRedraw = function()
    if not state.enabled then
        return
    end
    if WorkQueue.IsLive(state.job) then
        state.redrawWanted = true
        return
    end
    -- unwalked is set once the recipe is drawn: the reagents left, and the walk of the first.
    local redraw = { generation = state.generation, view = nil, tries = 0, dataSettled = false,
        unwalked = nil, walk = nil }
    local job, refusal = WorkQueue.Start(FEATURE_ID, "craft panel redraw", function()
        return redrawStep(redraw)
    end)
    if not job then
        bump("queueRefused")
        ns.Log.Once("craftpanel:queue", format(
            "the craft panel could not be drawn yet (%s); it tries again each second", tostring(refusal)))
        return
    end
    state.job = job
end

-- The poll --------------------------------------------------------------------------------------------------

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

-- The window hid, or the feature is going off: at once, not queued (section 5.3).
local function endPanel()
    WorkQueue.Cancel(state.job)
    state.job, state.walking = nil, false
    state.redrawWanted = false
    hidePanel()
    state.wait = nil
    state.drawn = nil
    stopPoll()
end

-- A tick before a live job has drawn compares nothing: the job draws what is current. While it only
-- looks zones up, the tick compares, and the redraw it asks for starts the job over.
local function pollTick()
    if WorkQueue.IsLive(state.job) and not state.walking then
        return
    end
    local view = readView(GetTime(), state.wait)
    if view.reason == HIDDEN.WINDOW then
        -- In case the window's own Hide never came.
        endPanel()
    elseif needsRedraw(view) then
        scheduleRedraw()
    end
end

local function startPoll()
    stopPoll()
    local generation = state.generation
    state.poll = C_Timer.NewTicker(ns.CRAFT_PANEL_POLL_SECONDS, function()
        if not state.enabled or generation ~= state.generation then
            return
        end
        local ok, err = ns.Isolation.Call(pollTick)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised comparing the craft panel", err)
        end
    end)
end

local function beginPanel()
    if not state.poll then
        startPoll()
    end
    scheduleRedraw()
end

-- Both window callbacks, a frame after Blizzard's OnShow or OnHide. Level-triggered, as the bag
-- signals are: what counts is whether the window is shown now.
local function onWindowSignal()
    if not state.enabled then
        return
    end
    if readShown(_G.ProfessionsFrame) then
        beginPanel()
    else
        endPanel()
    end
end

local function onSelection()
    if state.poll then
        scheduleRedraw()
    end
end

-- The zone line ------------------------------------------------------------------------------------------

-- Runs inside Blizzard's tooltip build, as ItemAdvice's does (README, Known Exceptions): one
-- lookup in lines the redraw computed. GameTooltip is the one a reagent slot shows.
local function onItemTooltip(tooltip, tooltipData)
    if not state.enabled or tooltip ~= _G.GameTooltip or next(state.zoneLines) == nil then
        return
    end
    local idKind, itemId = ClientRead.Field(tooltipData, "id", "number")
    local zoneLine = idKind == PLAIN and state.zoneLines[itemId] or nil
    if zoneLine then
        local colour = ns.ZONE_LINE_COLOUR
        tooltip:AddLine(zoneLine, colour[1], colour[2], colour[3], true)
    end
end

-- Without the processor the panel still works; only the zone lines are lost.
local function registerHook()
    if registered then
        return
    end
    local processor = _G.TooltipDataProcessor
    local dataType = _G.Enum and _G.Enum.TooltipDataType and _G.Enum.TooltipDataType.Item
    local accepted = false
    if type(processor) == "table" and type(processor.AddTooltipPostCall) == "function"
            and type(dataType) == "number" then
        accepted = pcall(processor.AddTooltipPostCall, dataType, function(tooltip, tooltipData)
            -- Contained: a defect of ours must not break the tooltip for those after us.
            local ok, err = pcall(onItemTooltip, tooltip, tooltipData)
            if not ok then
                ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(FEATURE_ID), "hookRaises")
                ns.Log.OnceError("craftpanel:hook",
                    "the craft panel's zone line raised: " .. ns.EscapeGuard.Neutralize(tostring(err)))
            end
        end)
    end
    if accepted then
        registered = true
    else
        ns.Log.Once("craftpanel:nohook",
            "this client has no item tooltip data processor, so reagent tooltips show no zones")
    end
end

-- Lifecycle ------------------------------------------------------------------------------------------------

local function readSettings(config)
    local settings = config and config.settings or {}
    local own = state.settings
    if type(settings.panelOffsetX) == "number" then
        own.panelOffsetX = settings.panelOffsetX
    end
    if type(settings.panelOffsetY) == "number" then
        own.panelOffsetY = settings.panelOffsetY
    end
    own.showZones = settings.showZones ~= false
end

local function missingRequirement()
    local timer = _G.C_Timer
    if type(timer) ~= "table" or not ClientRead.Available(timer.NewTicker) then
        return "this client has no C_Timer.NewTicker"
    end
    for index = 1, #TRADE_SKILL_FLAGS do
        if not ClientRead.Available(tradeSkillFunction(TRADE_SKILL_FLAGS[index])) then
            return "this client has no C_TradeSkillUI." .. TRADE_SKILL_FLAGS[index]
        end
    end
    return nil
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local missing = missingRequirement()
    if missing then
        ns.Log.Once("craftpanel:api", "the craft panel is off: " .. missing)
        return nil, missing, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    ensurePanel()
    for index = 1, #WINDOW_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, WINDOW_EVENTS[index], onWindowSignal)
        if not token then
            return nil, format("cannot follow %s (%s)", WINDOW_EVENTS[index], tostring(reason))
        end
    end
    for index = 1, #SELECTION_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, SELECTION_EVENTS[index], onSelection)
        if not token then
            return nil, format("cannot follow %s (%s)", SELECTION_EVENTS[index], tostring(reason))
        end
    end
    registerHook()
    KaydeeBridge.Attach()
    state.enabled = true
    state.generation = state.generation + 1
    -- The window may already be open: enabling from the settings window or /pa on.
    if readShown(_G.ProfessionsFrame) then
        beginPanel()
    end
    return true
end

-- Registry releases the subscriptions after this returns; the ticker is ours to cancel.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    endPanel()
end

local function onConfigChanged(config, key)
    readSettings(config)
    if key == "showZones" then
        -- Off, the lines go at once. What was drawn is forgotten, so the poll asks again for a redraw
        -- the queue refuses.
        if not state.settings.showZones then
            state.zoneLines = {}
        end
        state.drawn = nil
        onSelection()
    elseif state.visible then
        placePanel()
    end
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Craft panel",
    description = "Beside the profession window: what the selected recipe costs, what it sells for and the profit, with the skill-ups left. A reagent's tooltip adds where it is found.",
    settingsPage = ns.SETTINGS_PAGE.TRADE,
    settingsOrder = 30,
    settings = {
        panelOffsetX = 80,
        panelOffsetY = 0,
        showZones = true,
    },
    schema = {
        panelOffsetX = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Horizontal offset", order = 1,
            description = "From the profession window's right edge. 80 clears its side tabs.",
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true,
            minimum = -400, maximum = 400, step = 1,
        },
        panelOffsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Vertical offset", order = 2,
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true,
            minimum = -400, maximum = 400, step = 1,
        },
        showZones = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Zones on reagent tooltips", order = 3,
            description = "Where a reagent is found, fished or looted, unless a vendor keeps it in stock. Looted zones need QuestieDB.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- What /pa craft prints and the harness reads ------------------------------------------------------------

-- One item's answers, as they stand, with where it comes from.
local function explainItem(itemId, source)
    local name = readItemName(itemId)
    local kind, unitBuyout, listings, _, ageSeconds = PriceStore.UnitPrice(itemId)
    local vendorKind, vendorUnit = KaydeeBridge.UnitPrice(itemId)
    return {
        itemId = itemId,
        name = name,
        auctionKind = kind,
        unitBuyout = unitBuyout,
        listings = listings,
        ageSeconds = ageSeconds,
        vendorKind = vendorKind,
        vendorText = vendorUnit and coins(vendorUnit) or nil,
        zones = ReagentSources.FullText(source),
    }
end

-- One frame of a lookup: Kaydee asked in the first, then a step of the item's walk when nothing else
-- says where it comes from. Returns that, or nil while the walk goes on.
local function lookupStep(lookup)
    if not lookup.asked then
        lookup.asked = true
        KaydeeBridge.Resolve({ lookup.itemId }, 1)
    end
    local source = ReagentSources.Known(lookup.itemId, readItemName(lookup.itemId))
    if not ReagentSources.NeedsWalk(source) then
        return source
    end
    lookup.walk = lookup.walk or ReagentSources.NewWalk(lookup.itemId)
    local outcome, answer = ReagentSources.WalkStep(lookup.walk)
    if outcome == WALK.CONTINUE then
        return nil
    end
    if outcome == WALK.DONE then
        return answer
    end
    return ReagentSources.Unread(ReagentSources.UNREAD.UNAVAILABLE, answer)
end

ns.CraftPanel = {
    COUNTER_NAMES = COUNTER_NAMES,
    VIEW = VIEW,
    HIDDEN = HIDDEN,

    -- Hands report one item's answers, once: from a WorkQueue job that has asked Kaydee and, when need
    -- be, walked the item's droppers; or at once, with nothing asked, when the panel is off or the queue
    -- is full (section 8; Architecture/20261225-Phase29.md section 4.5).
    Lookup = function(itemId, report)
        local why = "the craft panel is off"
        if state.enabled then
            local lookup = { itemId = itemId, asked = false, walk = nil }
            local job = WorkQueue.Start(FEATURE_ID, "craft item lookup", function()
                local source = lookupStep(lookup)
                if not source then
                    return STEP.CONTINUE
                end
                report(explainItem(itemId, source))
                return STEP.DONE
            end)
            if job then
                return
            end
            why = "the work queue is full; try again"
        end
        local source = ReagentSources.Known(itemId, readItemName(itemId))
        if ReagentSources.NeedsWalk(source) then
            source = ReagentSources.Unread(ReagentSources.UNREAD.UNAVAILABLE, why)
        end
        report(explainItem(itemId, source))
    end,

    Inspect = function()
        local panel = state.panel
        return {
            enabled = state.enabled,
            view = readView(GetTime(), state.wait),
            visible = state.visible,
            frame = panel and panel.frame,
            rows = panel and panel.rows,
            lines = state.lines,
            costing = state.costing,
            zoneLines = state.zoneLines,
            polling = state.poll ~= nil,
            drawing = WorkQueue.IsLive(state.job),
            walking = state.walking,
            registered = registered,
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
