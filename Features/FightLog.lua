-- Features/FightLog.lua
-- The last fifty outdoor fights of a paladin, in a window that a button by the open bags opens and closes
-- (Architecture/20270101-Phase32.md section 9).
--
-- WHAT A LINE SAYS. When, how long, how many mobs at once and how many came uninvited, who ran and who got away, what
-- the mana went on, how long the player was low on it, and the damage taken. No mob's name (D16). Core/FightWatch.lua
-- says what happened, Core/PaladinKit.lua what a cast was for, Core/FightStore.lua keeps it.
--
-- HALF A FIGHT IS NO FIGHT. One that was under way when the watch or this log came on is left out: its mana and its
-- mobs would be those of its second half.
--
-- THE DAMAGE COMES LATE. The game hides its meter's figures in a fight, so they are asked for after it, twice, as the
-- damage breakdown does. The record is the saved one, so a late answer is saved too.
--
-- THE MOUSE'S, NEVER THE PAD'S. Button and window are ours, under UIParent, where the pad's cursor never walks, and
-- neither carries an enter or leave script (Architecture/20261205-Phase24.md section 5.4).

local ADDON_NAME, ns = ...

local FEATURE_ID = "fightLog"

local type, ipairs, tostring, format, concat = type, ipairs, tostring, string.format, table.concat
local floor, max, min, sub, gsub, reverse = math.floor, math.max, math.min, string.sub, string.gsub, string.reverse

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD
local FightWatch, FightStore, PaladinKit, Look = ns.FightWatch, ns.FightStore, ns.PaladinKit, ns.Look
local PRICE, USE = ns.CastCost.PRICE, PaladinKit.USE
local STEP = ns.WorkQueue.STEP

local COUNTER_NAMES = {
    "recorded", "halfSeen", "tooShort", "noMobs", "castsUnread", "castsUnpriced", "takenUnread", "opens", "queueFull",
}

-- Where the window is, and what may move it (section 9.2).
local PLACE = { HIDDEN = "Hidden", BESIDE_BUTTON = "BesideButton", CENTRE = "Centre" }
local SIGNAL = { CLICK = "Click", COMMAND = "Command", BUTTON_GONE = "ButtonGone" }

local BAG_EVENTS = { "ContainerFrame.OpenBag", "ContainerFrame.CloseBag" }

-- Layout (section 9.2): 560 by 270.
local FONT = "GameFontHighlightSmall"
local TITLE_HEIGHT, HEADER_HEIGHT, LINE_HEIGHT, PADDING = 26, 18, 14, 8
local WIDTH, HEIGHT = 560, TITLE_HEIGHT + HEADER_HEIGHT + ns.FIGHT_LOG_ROWS * LINE_HEIGHT + PADDING * 2
local LINES_A_NOTCH = 3

local WHITE, DEATH_INK = { 1, 1, 1 }, { 1, 0.4, 0.4 }
local DASH = "\226\128\148"
local NOTHING_YET = "No fights yet. One of ten seconds or more is kept when it ends."

local state = {
    enabled = false,
    -- Bumped on enable and disable: a tick from before does nothing.
    generation = 0,
    -- What the fight under way has come to (section 9.1); nil before its first look.
    tally = nil,
    -- The fight that was under way when the log came on.
    halfSeen = nil,
    -- Whether the last Holy Shock sent was aimed at the player, until a cast uses it up.
    shockAtPlayer = false,
    -- Bumped when a fight begins and on disable: the meter is not asked for a fight before it any more.
    meterGeneration = 0,
    bagShown = false,
    poll = nil,
    layoutJob = nil,
    button = nil,
    window = nil,
    place = PLACE.HIDDEN,
    -- How many of the newest fights are scrolled past.
    scrolled = 0,
    settings = { showFightButton = true },
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- What it keeps (section 9.1) ------------------------------------------------------------------------------------

-- post: the seconds since the last look go to the row that holds now, and to low while the player is. A fight's first
--       look starts the tally and adds none; a damage still asked for, and a shock noted, were the last fight's
local function tallyLook(fight, now)
    local tally = state.tally
    if not tally then
        state.tally = { [USE.OFFENCE] = 0, [USE.HEAL] = 0, [USE.HAMMER] = 0, low = 0, rows = {}, lastLook = now }
        state.meterGeneration = state.meterGeneration + 1
        state.shockAtPlayer = false
        return
    end
    local seconds = now - tally.lastLook
    tally.lastLook = now
    tally.rows[fight.row] = (tally.rows[fight.row] or 0) + seconds
    if fight.mana == PaladinKit.MANA.LOW then
        tally.low = tally.low + seconds
    end
end

-- Whether a text is the player's whole name, in one of the ways the client may write one: the first name, both names, or
-- both with a hyphen. Part of a name will not do: another character can share the first (Architecture/PROJECT.md).
local function isPlayersName(text)
    local fullKind, full = ns.UnitIdentity.FullNameFor("player")
    local firstKind, first = ClientRead.Call(_G.UnitName, "string", "player")
    if fullKind ~= PLAIN or firstKind ~= PLAIN then
        return false
    end
    return text == first or text == full or text == first .. "-" .. sub(full, #first + 2)
end

-- UNIT_SPELLCAST_SENT, whose target is whom a cast is aimed at (premise CAST-SENT-PAYLOAD). Only a Holy Shock's matters:
-- at the player it heals.
local function onCastSent(unit, target, _, spellId)
    local unitKind, unitToken = ClientRead.Classify(unit, "string")
    local spellKind, spell = ClientRead.Classify(spellId, "number")
    if unitKind ~= PLAIN or unitToken ~= "player" or spellKind ~= PLAIN or not PaladinKit.IsShock(spell) then
        return
    end
    local targetKind, aim = ClientRead.Classify(target, "string")
    state.shockAtPlayer = targetKind == PLAIN and isPlayersName(aim)
end

-- UNIT_SPELLCAST_SUCCEEDED: the mana of the player's cast, to what it went on. The pull itself, before the fight's first
-- look, is in no column.
local function onCastSucceeded(unit, _, spellId)
    local unitKind, unitToken = ClientRead.Classify(unit, "string")
    local tally = state.tally
    if not tally or unitKind ~= PLAIN or unitToken ~= "player" then
        return
    end
    local spellKind, spell = ClientRead.Classify(spellId, "number")
    if spellKind ~= PLAIN then
        bump("castsUnread")
        return
    end
    local atPlayer = false
    if PaladinKit.IsShock(spell) then
        atPlayer, state.shockAtPlayer = state.shockAtPlayer, false
    end
    local price, amount = ns.CastCost.Price(spell)
    if price == PRICE.COSTS_MANA then
        local use = PaladinKit.UseOf(spell, atPlayer)
        tally[use] = tally[use] + amount
    elseif price == PRICE.UNKNOWN then
        bump("castsUnpriced")
    end
end

-- The damage the player took in the fight that ended last, or nil and whether that is a failure. A meter that is off, or
-- has nothing for the fight, is none (premises METER-DAMAGE-TAKEN, METER-CURRENT-SESSION and METER-SOURCE-TOTAL).
local function readDamageTaken()
    local meter, enum = _G.C_DamageMeter, type(_G.Enum) == "table" and _G.Enum or {}
    local taken = type(enum.DamageMeterType) == "table" and enum.DamageMeterType.DamageTaken
    local current = type(enum.DamageMeterSessionType) == "table" and enum.DamageMeterSessionType.Current
    if type(meter) ~= "table" or not taken or not current then
        return nil, false
    end
    local availableKind, available = ClientRead.Call(meter.IsDamageMeterAvailable, "boolean")
    if availableKind == PLAIN and not available then
        return nil, false
    end
    local guidKind, guid = ClientRead.Call(_G.UnitGUID, "string", "player")
    if guidKind ~= PLAIN then
        return nil, true
    end
    local sourceKind, source = ClientRead.Call(meter.GetCombatSessionSourceFromType, "table", current, taken, guid)
    if sourceKind ~= PLAIN then
        return nil, sourceKind ~= ABSENT
    end
    local totalKind, total = ClientRead.Field(source, "totalAmount", "number")
    if totalKind ~= PLAIN then
        return nil, totalKind == WITHHELD
    end
    return total
end

local redraw

-- Asks for the damage after the fight, each time again, because the meter goes on settling for a moment.
local function askForDamage(record)
    local generation = state.meterGeneration
    for _, seconds in ipairs(ns.FIGHT_METER_SECONDS) do
        C_Timer.After(seconds, function()
            if not state.enabled or generation ~= state.meterGeneration then
                return
            end
            local ok, err = ns.Isolation.Call(function()
                local total, failed = readDamageTaken()
                if total then
                    record.taken = total
                    redraw()
                elseif failed then
                    bump("takenUnread")
                end
            end)
            if not ok then
                ns.Registry.Fault(FEATURE_ID, "raised asking for the damage taken", err)
            end
        end)
    end
end

-- Keeps a fight that is over, unless it was half seen, short, or without a mob on the player.
local function keepFight(fight)
    local tally, halfSeen = state.tally, state.halfSeen
    state.tally, state.halfSeen = nil, nil
    local seconds = fight.endedAt - fight.startedAt
    if not fight.whole or fight == halfSeen or not tally then
        bump("halfSeen")
        return
    elseif seconds < ns.FIGHT_LOG_SHORTEST_SECONDS then
        bump("tooShort")
        return
    elseif fight.most < 1 then
        bump("noMobs")
        return
    end
    local gotAway = 0
    for _, run in ipairs(fight.runs) do
        gotAway = gotAway + (run.gotAway and 1 or 0)
    end
    local record = {
        at = fight.startedOn,
        seconds = seconds,
        most = fight.most,
        adds = fight.adds,
        runners = #fight.runs,
        gotAway = gotAway,
        offence = tally[USE.OFFENCE],
        heals = tally[USE.HEAL],
        hammers = tally[USE.HAMMER],
        low = tally.low,
        rows = tally.rows,
        died = fight.died or nil,
    }
    FightStore.Add(record)
    bump("recorded")
    redraw()
    askForDamage(record)
end

-- What a line says (section 9.2) ------------------------------------------------------------------------------------

-- "11:26" today, "31 Dec" before.
local function beganText(at)
    local today = date("%Y%m%d", at) == date("%Y%m%d", time())
    return date(today and "%H:%M" or "%d %b", at)
end

local function clockText(seconds)
    local whole = floor(seconds + 0.5)
    return format("%d:%02d", floor(whole / 60), whole % 60)
end

-- "12,419".
local function thousands(value)
    local grouped = reverse((gsub(reverse(tostring(floor(value + 0.5))), "(%d%d%d)", "%1,")))
    return (gsub(grouped, "^,", ""))
end

-- The columns, left to right: where each begins, how wide it is, and what it says of a fight.
local COLUMNS = {
    { heading = "Began", left = 8, width = 60, justify = "LEFT", text = function(fight) return beganText(fight.at) end },
    { heading = "Length", left = 68, width = 72, justify = "LEFT",
        text = function(fight) return clockText(fight.seconds) .. (fight.died and " died" or "") end },
    { heading = "On you", left = 140, width = 46, justify = "CENTER", text = function(fight) return tostring(fight.most) end },
    { heading = "Adds", left = 186, width = 38, justify = "CENTER", text = function(fight) return tostring(fight.adds) end },
    { heading = "Ran, away", left = 224, width = 64, justify = "CENTER",
        text = function(fight) return format("%d, %d", fight.runners, fight.gotAway) end },
    { heading = "Attacks · heals · hammers", left = 288, width = 168, justify = "CENTER",
        text = function(fight)
            return format("%s · %s · %s", thousands(fight.offence), thousands(fight.heals), thousands(fight.hammers))
        end },
    { heading = "Low", left = 456, width = 44, justify = "RIGHT",
        text = function(fight) return format("%d s", floor(fight.low + 0.5)) end },
    { heading = "Taken", left = 500, width = 52, justify = "RIGHT",
        text = function(fight) return fight.taken and thousands(fight.taken) or DASH end },
}

-- The window -------------------------------------------------------------------------------------------------------------

local function newText(frame, justify)
    local text = frame:CreateFontString(nil, "OVERLAY", FONT)
    text:SetHeight(LINE_HEIGHT)
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

-- One text a column, at this height from the window's top.
local function newLine(frame, top)
    local texts = {}
    for index, column in ipairs(COLUMNS) do
        local text = newText(frame, column.justify)
        text:SetWidth(column.width)
        text:SetPoint("TOPLEFT", frame, "TOPLEFT", column.left, -top)
        texts[index] = text
    end
    return texts
end

-- Writes the fights that are scrolled to. Nothing is written while the window is hidden.
function redraw()
    local window = state.window
    if state.place == PLACE.HIDDEN or not window then
        return
    end
    local fights = FightStore.Fights()
    state.scrolled = max(0, min(state.scrolled, #fights - ns.FIGHT_LOG_ROWS))
    window.count:SetText(format("%d of %d", #fights, ns.FIGHT_LOG_CAPACITY))
    window.nothing:SetText(#fights == 0 and NOTHING_YET or "")
    for row, texts in ipairs(window.lines) do
        local fight = fights[state.scrolled + row]
        local ink = fight and fight.died and DEATH_INK or WHITE
        for index, column in ipairs(COLUMNS) do
            texts[index]:SetText(fight and column.text(fight) or "")
            texts[index]:SetTextColor(ink[1], ink[2], ink[3])
        end
    end
end

-- One notch of the wheel is three lines; redraw stops it at both ends.
local function onWheel(_, delta)
    state.scrolled = state.scrolled - delta * LINES_A_NOTCH
    redraw()
end

local function buildWindow()
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonFightLog",
        width = WIDTH,
        height = HEIGHT,
        strata = "HIGH",
        ownerKey = "fightlog",
        ownerLabel = "the fight log",
    })
    local frame = chrome.frame
    frame:SetClampedToScreen(true)
    local title = newText(frame, "LEFT")
    title:SetPoint("TOPLEFT", frame, "TOPLEFT", PADDING, -PADDING)
    title:SetText("Fights")
    Look.Ink(title, "HeadingInk")
    local count = newText(frame, "RIGHT")
    count:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -PADDING, -PADDING)
    Look.Ink(count, "QuietInk")
    local headings = newLine(frame, TITLE_HEIGHT)
    for index, column in ipairs(COLUMNS) do
        headings[index]:SetText(column.heading)
        Look.Ink(headings[index], "QuietInk")
    end
    local lines = {}
    for row = 1, ns.FIGHT_LOG_ROWS do
        lines[row] = newLine(frame, TITLE_HEIGHT + HEADER_HEIGHT + (row - 1) * LINE_HEIGHT)
    end
    local nothing = newText(frame, "CENTER")
    nothing:SetPoint("CENTER", frame, "CENTER", 0, 0)
    frame:EnableMouseWheel(true)
    frame:SetScript("OnMouseWheel", onWheel)
    return { chrome = chrome, frame = frame, count = count, headings = headings, lines = lines, nothing = nothing }
end

-- Where the window goes next. Pure.
-- post: a click or the command closes an open window. A click opens it beside the button, and so does the command while
--       the button is on screen; else it opens in the middle. Beside the button, it goes when the button does
local function nextPlace(place, signal, buttonShown)
    if signal == SIGNAL.BUTTON_GONE then
        return place == PLACE.BESIDE_BUTTON and PLACE.HIDDEN or place
    end
    if place ~= PLACE.HIDDEN then
        return PLACE.HIDDEN
    end
    return (signal == SIGNAL.CLICK or buttonShown) and PLACE.BESIDE_BUTTON or PLACE.CENTRE
end

local function moveWindow(signal)
    local place = nextPlace(state.place, signal, state.button.shown)
    if place == state.place then
        return
    end
    local frame, opening = state.window.frame, state.place == PLACE.HIDDEN
    state.place = place
    if place == PLACE.HIDDEN then
        frame:Hide()
        return
    end
    frame:ClearAllPoints()
    if place == PLACE.BESIDE_BUTTON then
        frame:SetPoint("TOPRIGHT", state.button.frame, "TOPLEFT", -ns.WINDOW_GAP, 0)
    else
        frame:SetPoint("CENTER", _G.UIParent, "CENTER", 0, 0)
    end
    if opening then
        bump("opens")
        state.scrolled = 0
    end
    redraw()
    frame:Show()
end

-- The button (section 9.3) -------------------------------------------------------------------------------------------

local function combinedBagShown()
    local bag = _G.ContainerFrameCombinedBags
    if not bag then
        return false
    end
    local kind, shown = ClientRead.Call(bag.IsShown, "boolean", bag)
    return kind == PLAIN and shown == true
end

-- The lowest box of the group beside the bags, which this button hangs under, or nil. The share box answers for what is
-- above itself.
local function frameAbove()
    local share = ns.QuestShare
    return share and share.GroupBottom and share.GroupBottom() or nil
end

-- Re-anchored only when what it hangs under changes. Two points give it that frame's width.
local function anchorButton(button)
    local above = frameAbove()
    local target = above or _G.ContainerFrameCombinedBags
    if button.anchoredTo == target then
        return
    end
    local frame = button.frame
    frame:ClearAllPoints()
    if above then
        frame:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -ns.WINDOW_GAP)
        frame:SetPoint("TOPRIGHT", above, "BOTTOMRIGHT", 0, -ns.WINDOW_GAP)
    elseif target then
        frame:SetWidth(ns.LAUNCHER_WIDTH)
        frame:SetPoint("TOPRIGHT", target, "TOPLEFT", ns.LAUNCHER_ORIGIN_X, ns.LAUNCHER_ORIGIN_Y)
    end
    button.anchoredTo = target
end

-- Shows the button while the bags are open and its setting is on. As it goes, a window beside it goes with it.
local function layoutButton()
    local button = state.button
    if not button then
        return
    end
    local due = state.enabled and state.settings.showFightButton and state.bagShown
    if due then
        anchorButton(button)
        button.frame:Show()
        button.shown = true
    elseif button.shown then
        button.frame:Hide()
        button.shown = false
        moveWindow(SIGNAL.BUTTON_GONE)
    end
end

local function onButtonClick()
    local ok, err = ns.Isolation.Call(moveWindow, SIGNAL.CLICK)
    if not ok then
        ns.Registry.Fault(FEATURE_ID, "raised opening the fight log", err)
    end
end

local function buildButton()
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonFightLogButton",
        width = ns.LAUNCHER_WIDTH,
        height = ns.LAUNCHER_HEIGHT,
        strata = "MEDIUM",
        ownerKey = "fightlogbutton",
        ownerLabel = "the Fight log button",
    })
    local click = CreateFrame("Button", nil, chrome.frame)
    click:SetAllPoints(chrome.frame)
    click:EnableMouse(true)
    click:RegisterForClicks("LeftButtonUp")
    click:SetScript("OnClick", onButtonClick)
    local background = click:CreateTexture(nil, "BACKGROUND")
    background:SetAllPoints(click)
    Look.Fill(background, "LauncherFill")
    local label = click:CreateFontString(nil, "OVERLAY", FONT)
    label:SetPoint("CENTER", click, "CENTER", 0, 0)
    label:SetText("Fight log")
    Look.Ink(label, "LauncherInk")
    click:Show()
    return { chrome = chrome, frame = chrome.frame, click = click, anchoredTo = nil, shown = false }
end

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

-- The boxes above come and go on clocks of their own, so the button looks once a second while the bags are open.
local function startPoll()
    stopPoll()
    local generation = state.generation
    state.poll = C_Timer.NewTicker(ns.LAUNCHER_POLL_SECONDS, function()
        if generation ~= state.generation or not state.bagShown then
            return
        end
        local ok, err = ns.Isolation.Call(function()
            if not combinedBagShown() then
                state.bagShown = false
                stopPoll()
            end
            layoutButton()
        end)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised laying out the Fight log button", err)
        end
    end)
end

-- A frame after the bag's callbacks, which come in no fixed order, so the group above has settled (Phase 23 section
-- 4.2). If the queue refuses, the button is laid out at once and the poll corrects it.
local function scheduleLayout()
    if ns.WorkQueue.IsLive(state.layoutJob) then
        return
    end
    state.layoutJob = ns.WorkQueue.Start(FEATURE_ID, "fight log button layout", function()
        state.layoutJob = nil
        layoutButton()
        return STEP.DONE
    end)
    if not state.layoutJob then
        bump("queueFull")
        layoutButton()
    end
end

local function onBagSignal()
    if not state.enabled then
        return
    end
    local shown = combinedBagShown()
    if shown and not state.bagShown then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    elseif not shown and state.bagShown then
        state.bagShown = false
        stopPoll()
        layoutButton()
    end
end

-- Lifecycle ------------------------------------------------------------------------------------------------------------

local function readSettings(config)
    state.settings.showFightButton = config.settings.showFightButton ~= false
end

local function unavailable(reason)
    ns.Log.Once("fightlog:off", "the fight log is off: " .. reason)
    return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
end

-- Which events it needs (section 9). Without the one that says whom a cast is aimed at, which Dispatch says, every Holy
-- Shock counts as an attack.
local function enable(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local isPaladin, reason = PaladinKit.IsPaladin()
    if not isPaladin then
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    readSettings(config)
    for _, event in ipairs(BAG_EVENTS) do
        if not ns.Dispatch.SubscribeCallback(FEATURE_ID, event, onBagSignal) then
            return unavailable("this client does not say when your bags open")
        end
    end
    if not ns.Dispatch.Subscribe(FEATURE_ID, "UNIT_SPELLCAST_SUCCEEDED", onCastSucceeded) then
        return unavailable("this client does not say what you cast")
    end
    ns.Dispatch.Subscribe(FEATURE_ID, "UNIT_SPELLCAST_SENT", onCastSent)
    state.window = state.window or buildWindow()
    state.button = state.button or buildButton()
    local following, refusal = FightWatch.Follow(FEATURE_ID, { swept = tallyLook, ended = keepFight })
    if not following then
        return unavailable(refusal)
    end
    state.enabled = true
    state.generation = state.generation + 1
    state.halfSeen = FightWatch.Current()
    if combinedBagShown() then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    end
    return true
end

-- Also after an enable that failed, which may have built nothing. Registry releases the subscriptions and cancels the
-- layout job.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    state.meterGeneration = state.meterGeneration + 1
    FightWatch.Release(FEATURE_ID)
    stopPoll()
    state.tally, state.halfSeen, state.shockAtPlayer = nil, nil, false
    state.bagShown, state.layoutJob = false, nil
    layoutButton()
    if state.place ~= PLACE.HIDDEN then
        state.place = PLACE.HIDDEN
        state.window.frame:Hide()
    end
end

local function onConfigChanged(config)
    readSettings(config)
    layoutButton()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Fight log",
    shortLabel = "Fight log",
    description = "Your last fifty fights of ten seconds or more: mobs, adds, runners, mana and damage taken. A button by the bags opens and closes it, and so does /pa fights. For paladins, outdoors.",
    settingsPage = ns.SETTINGS_PAGE.COMBAT,
    settingsOrder = 60,
    settings = {
        showFightButton = true,
    },
    schema = {
        showFightButton = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Show the button by the bags", order = 1,
            description = "Fight log, the lowest of the boxes beside your bags, clicked with the mouse. /pa fights does the same.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- /pa fights (section 12) --------------------------------------------------------------------------------------------------

-- The seconds in each row of the posture table, in the table's order, which the window leaves out.
local function rowsText(rows)
    local parts = {}
    for _, row in ipairs({ FightWatch.ROW.PULLED, FightWatch.ROW.PRESSED, FightWatch.ROW.OVERRUN, FightWatch.ROW.RUNNING,
            FightWatch.ROW.RUNNING_PRESSED }) do
        if rows[row] then
            parts[#parts + 1] = format("%s %s", row, clockText(rows[row]))
        end
    end
    return #parts > 0 and concat(parts, ", ") or "none"
end

ns.FightLog = {
    COUNTER_NAMES = COUNTER_NAMES,
    PLACE = PLACE,
    SIGNAL = SIGNAL,
    NextPlace = nextPlace,

    -- The command's way in. Answers whether the log is on to be opened or closed.
    Toggle = function()
        if not state.enabled then
            return false
        end
        local ok, err = ns.Isolation.Call(moveWindow, SIGNAL.COMMAND)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised opening the fight log", err)
        end
        return ok
    end,

    -- After the fights were cleared: an open window says so.
    Redraw = function()
        redraw()
    end,

    -- The newest fight, a line a part; nil without one.
    DescribeLast = function()
        local fight = FightStore.Fights()[1]
        if not fight then
            return nil
        end
        return {
            format("began %s, %s long%s: %d on you at most, %d uninvited, %d ran, %d got away", beganText(fight.at),
                clockText(fight.seconds), fight.died and ", you died" or "", fight.most, fight.adds, fight.runners,
                fight.gotAway),
            format("mana: %s on attacks, %s on heals, %s on hammers; low for %d s; damage taken %s",
                thousands(fight.offence), thousands(fight.heals), thousands(fight.hammers), floor(fight.low + 0.5),
                fight.taken and thousands(fight.taken) or "not known"),
            "rows: " .. rowsText(fight.rows),
        }
    end,

    CounterLine = function()
        local values, parts = ns.Diagnostics.CountersFor(FEATURE_ID), {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, values[name] or 0)
        end
        return concat(parts, " ")
    end,

    Inspect = function()
        return {
            enabled = state.enabled,
            tally = state.tally,
            shockAtPlayer = state.shockAtPlayer,
            place = state.place,
            scrolled = state.scrolled,
            window = state.window,
            button = state.button,
            bagShown = state.bagShown,
            counters = state.counters,
        }
    end,
}
