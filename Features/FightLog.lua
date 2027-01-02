-- Features/FightLog.lua
-- The last two hundred outdoor fights of a paladin, in a window that the Fight log button opens and closes
-- (Architecture/20270101-Phase32.md section 9; 20270101-Phase33.md section 9; 20270101-Patch09.md section 4).
--
-- WHAT A LINE SAYS. When, how long, how many mobs at once, how many of all that came cast and how many came uninvited, who
-- ran and who got away, what the mana went on, how long the player was low on it, what the fight was expected to cost and
-- whether the gauge said RUN, and the damage taken with what that is of what the player can take. No mob's name (D16).
-- Core/FightWatch.lua says what happened, Core/PaladinKit.lua what a cast was for, Core/FightStore.lua keeps it.
--
-- EXPECTED IS TOLD BY THE FIGHTS BEFORE IT, never by the fight itself, so that the two figures of a line can be held
-- against each other (Core/FightCost.lua). The gauge does not go by it (Patch 09, D1).
--
-- A DIM LINE is a fight against mobs far under the player's level alone. It teaches nothing, and is the first to go when the
-- log is full (20270102-Patch10.md).
--
-- THE BUTTON stands where the gauge does, out of combat and under the trinket box (Core/RestPlace.lua). A window beside
-- it goes as it does, and opens on the side that has room.
--
-- HALF A FIGHT IS NO FIGHT. One that was under way when the watch or this log came on is left out: its mana and its
-- mobs would be those of its second half.
--
-- THE DAMAGE COMES LATE, what was taken and what was done. The game hides its meter's figures in a fight, so they are asked
-- for after it, twice, as the damage breakdown does. The record is the saved one, so a late answer is saved too.
--
-- THE MOUSE'S, NEVER THE PAD'S. Button and window are ours, under UIParent, where the pad's cursor never walks, and
-- neither carries an enter or leave script (Architecture/20261205-Phase24.md section 5.4).

local ADDON_NAME, ns = ...

local FEATURE_ID = "fightLog"

local type, pairs, ipairs, next, tostring, format = type, pairs, ipairs, next, tostring, string.format
local concat, sort = table.concat, table.sort
local floor, max, min, huge = math.floor, math.max, math.min, math.huge
local sub, gsub, reverse = string.sub, string.gsub, string.reverse

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD
local FightWatch, FightStore, PaladinKit, RestPlace, Look = ns.FightWatch, ns.FightStore, ns.PaladinKit, ns.RestPlace, ns.Look
local FightScore, FightCost, PanelChrome = ns.FightScore, ns.FightCost, ns.PanelChrome
local PRICE, USE, TOOL = ns.CastCost.PRICE, PaladinKit.USE, FightScore.TOOL

local COUNTER_NAMES = {
    "recorded", "halfSeen", "tooShort", "noMobs", "castsUnread", "castsUnpriced", "takenUnread", "doneUnread",
    "healthUnread", "partyUnread", "opens", "measureUnread",
}

-- Where the window is, and what may move it (section 9.2).
local PLACE = { HIDDEN = "Hidden", BESIDE_BUTTON = "BesideButton", CENTRE = "Centre" }
local SIGNAL = { CLICK = "Click", COMMAND = "Command", BUTTON_GONE = "ButtonGone" }

-- The button's turn from the top, at the gauge's place: under the trinket box.
local PLACE_ORDER = 2

-- Layout (20270101-Patch09.md section 4.3): 706 by 270.
local FONT = "GameFontHighlightSmall"
local TITLE_HEIGHT, HEADER_HEIGHT, LINE_HEIGHT, PADDING = 26, 18, 14, 8
local WIDTH, HEIGHT = 706, TITLE_HEIGHT + HEADER_HEIGHT + ns.FIGHT_LOG_ROWS * LINE_HEIGHT + PADDING * 2
local LINES_A_NOTCH = 5

local WHITE, DEATH_INK, LOW_LEVEL_INK = { 1, 1, 1 }, { 1, 0.4, 0.4 }, { 0.6, 0.6, 0.6 }
local DASH = "\226\128\148"
local NOTHING_YET = "No fights yet. One of ten seconds or more is kept when it ends."
-- In place of a number, as the game writes a level that it hides.
local BEYOND_SCORE = "??"
-- In place of a share, for a fight that no share was enough for.
local TOO_MUCH_SHARE = ">100%"
-- The limit's tools as /pa fights last names them.
local TOOL_WORDS = {
    [TOOL.LAY_ON_HANDS] = "Lay on Hands", [TOOL.SHIELD] = "a shield", [TOOL.POTION] = "a potion", [TOOL.STUN] = "a stun",
}
-- The kinds of mob that /pa fights learned names as tougher than their rank.
local KINDS_NAMED = 5

local state = {
    enabled = false,
    -- What the fight under way has come to (section 9.1); nil before its first look.
    tally = nil,
    -- The fight that was under way when the log came on.
    halfSeen = nil,
    -- Whether the last Holy Shock sent was aimed at the player, until a cast uses it up.
    shockAtPlayer = false,
    -- Bumped when a fight begins and on disable: the meter is not asked for a fight before it any more.
    meterGeneration = 0,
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

-- What it keeps (section 9.1; 20270101-Patch09.md section 4.1) ---------------------------------------------------

-- Whether the player is in a group. One that does not read counts as one: a fight that may have been shared teaches
-- nothing.
local function isGrouped()
    local kind, grouped = ClientRead.Call(_G.IsInGroup, "boolean")
    if kind ~= PLAIN then
        bump("partyUnread")
        return true
    end
    return grouped
end

-- The player's full health, or nil.
local function readFullHealth()
    local kind, health = ClientRead.Call(_G.UnitHealthMax, "number", "player")
    if kind ~= PLAIN then
        bump("healthUnread")
        return nil
    end
    return health
end

-- post: the seconds since the last look go to the number of bars DEF has now, to RUN while it shows, to low while the
--       player is, and to every mob that is on the player; the score is the highest so far, the first look's included. The
--       player's level is the last that the watch could read. A fight's first look starts the tally and adds no seconds; a
--       damage still asked for, and a shock noted, were the last fight's
local function tallyLook(fight, now)
    local tally = state.tally
    if not tally then
        tally = {
            [USE.OFFENCE] = 0, [USE.HEAL] = 0, [USE.HAMMER] = 0, low = 0, score = 0, beyond = false, run = 0, bars = {},
            lastLook = now,
            -- By mob, as the watch has it: the seconds it was on the player. One that the watch forgets stays here.
            stayed = {},
            grouped = isGrouped(),
            health = readFullHealth(),
            level = nil,
        }
        for index = 1, ns.DEFENCE_BARS + 1 do
            tally.bars[index] = 0
        end
        state.tally = tally
        state.meterGeneration = state.meterGeneration + 1
        state.shockAtPlayer = false
    end
    local seconds = now - tally.lastLook
    tally.lastLook = now
    tally.score, tally.beyond = max(tally.score, fight.score), tally.beyond or fight.beyond
    tally.bars[fight.bars + 1] = tally.bars[fight.bars + 1] + seconds
    if fight.bailout then
        tally.run = tally.run + seconds
    end
    if fight.mana == PaladinKit.MANA.LOW then
        tally.low = tally.low + seconds
    end
    for _, attacker in pairs(fight.mobs) do
        if attacker.onPlayer then
            tally.stayed[attacker] = (tally.stayed[attacker] or 0) + seconds
        end
    end
    tally.level = fight.ownLevel or tally.level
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

-- What the game's meter has of the player in the fight that ended last, "DamageTaken" or "DamageDone", or nil and whether
-- that is a failure. A meter that is off, or has nothing for the fight, is none (premises METER-DAMAGE-TAKEN,
-- METER-DAMAGE-DONE, METER-CURRENT-SESSION and METER-SOURCE-TOTAL).
local function readMeter(typeName)
    local meter, enum = _G.C_DamageMeter, type(_G.Enum) == "table" and _G.Enum or {}
    local meterType = type(enum.DamageMeterType) == "table" and enum.DamageMeterType[typeName]
    local current = type(enum.DamageMeterSessionType) == "table" and enum.DamageMeterSessionType.Current
    if type(meter) ~= "table" or not meterType or not current then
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
    local sourceKind, source = ClientRead.Call(meter.GetCombatSessionSourceFromType, "table", current, meterType, guid)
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

-- What a fight has of the meter's: the field it goes to, the meter's word, and what counts one that failed.
local DAMAGES = {
    { field = "taken", typeName = "DamageTaken", unread = "takenUnread" },
    { field = "done", typeName = "DamageDone", unread = "doneUnread" },
}

-- Asks for the damages after the fight, each time again, because the meter goes on settling for a moment.
local function askForDamage(record)
    local generation = state.meterGeneration
    for _, seconds in ipairs(ns.FIGHT_METER_SECONDS) do
        C_Timer.After(seconds, function()
            if not state.enabled or generation ~= state.meterGeneration then
                return
            end
            local ok, err = ns.Isolation.Call(function()
                for _, damage in ipairs(DAMAGES) do
                    local total, failed = readMeter(damage.typeName)
                    if total then
                        record[damage.field] = total
                    elseif failed then
                        bump(damage.unread)
                    end
                end
                redraw()
            end)
            if not ok then
                ns.Registry.Fault(FEATURE_ID, "raised asking for a fight's damage", err)
            end
        end)
    end
end

-- The fight's mobs as the log keeps them: every one that was on the player at a look, in the order they came, and of
-- those that came together the one with the fewest points first and one without any last.
-- post: { points?, caster?, kind?, came, stayed, died? } each. A mob that the watch knew by its plate alone is not known to
--       have died: the watch marks it dead as its plate goes, to end its run
local function loggedMobs(fight, tally)
    local mobs = {}
    for attacker, stayed in pairs(tally.stayed) do
        local points = FightScore.PlainPoints(attacker.strength, tally.level)
        mobs[#mobs + 1] = {
            points = points ~= FightScore.BEYOND and points or nil,
            caster = attacker.strength.caster or nil,
            kind = attacker.npcId,
            came = attacker.joinedAt - fight.startedAt,
            stayed = stayed,
            died = attacker.dead and not attacker.knownByToken or nil,
        }
    end
    sort(mobs, function(first, second)
        if first.came ~= second.came then
            return first.came < second.came
        elseif first.points ~= second.points then
            return (first.points or huge) < (second.points or huge)
        end
        return (first.kind or 0) < (second.kind or 0)
    end)
    return mobs
end

-- What a fight with these mobs is expected to cost, by what the log's fights teach.
local function expectedCost(mobs)
    local fights = FightStore.Fights()
    local teaching = FightCost.Teach(fights)
    return FightCost.Expected(mobs, teaching, function(kind)
        return FightCost.ToughnessOf(kind, fights, teaching)
    end)
end

-- The limit's tools that were spent in the fight, as a set; nil without one.
local function spentTools(fight)
    local tools = PaladinKit.SpentSince(fight.startedAt)
    tools[TOOL.POTION] = ns.HealingPotions.Drunk() or nil
    return next(tools) ~= nil and tools or nil
end

-- Writes what the log keeps of a fight's mobs, and of how it was fought, into its record.
-- pre:  the record is not in the store yet: what it was expected to cost is told by the fights before it
local function addMobs(record, fight, tally)
    local mobs, kept = loggedMobs(fight, tally), {}
    local casters, pointSeconds, won = 0, 0, not fight.died
    for index, mob in ipairs(mobs) do
        casters = casters + (mob.caster and 1 or 0)
        pointSeconds = pointSeconds + (mob.points or 0) * mob.stayed
        won = won and mob.died == true
        if index <= ns.FIGHT_LOG_MOBS then
            kept[index] = mob
        end
    end
    local expected = expectedCost(mobs)
    record.mobs, record.more = kept, #mobs > #kept and #mobs - #kept or nil
    record.casters, record.pointSeconds, record.won = casters, pointSeconds, won
    record.shared = tally.grouped or isGrouped() or nil
    record.level, record.health, record.tools = tally.level, tally.health, spentTools(fight)
    record.tooMuch = expected == FightCost.TOO_MUCH or nil
    record.expected = not record.tooMuch and expected or nil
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
        score = tally.score,
        beyond = tally.beyond or nil,
        run = tally.run,
        bars = tally.bars,
        died = fight.died or nil,
    }
    addMobs(record, fight, tally)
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

-- "12%".
local function percent(share)
    return format("%d%%", floor(share * 100 + 0.5))
end

-- "12%" of what the player can take, or more than all of it, with RUN when the gauge said so; a dash for a fight of
-- before 1.23.1, of which nobody asked it.
local function expectedText(fight)
    local share = fight.tooMuch and TOO_MUCH_SHARE or fight.expected and percent(fight.expected)
    if not share then
        return DASH
    end
    return fight.run > 0 and share .. " RUN" or share
end

-- "2,702 · 10%": the damage taken, and what that is of what the player can take; the damage alone without a full health.
local function takenText(fight)
    if not fight.taken then
        return DASH
    end
    local cost = FightCost.CostOf(fight)
    return cost and format("%s · %s", thousands(fight.taken), percent(cost)) or thousands(fight.taken)
end

-- The columns, left to right: where each begins, how wide it is, and what it says of a fight.
local COLUMNS = {
    { heading = "Began", left = 8, width = 60, justify = "LEFT", text = function(fight) return beganText(fight.at) end },
    { heading = "Length", left = 68, width = 72, justify = "LEFT",
        text = function(fight) return clockText(fight.seconds) .. (fight.died and " died" or "") end },
    { heading = "On you", left = 140, width = 46, justify = "CENTER", text = function(fight) return tostring(fight.most) end },
    { heading = "Casters", left = 186, width = 46, justify = "CENTER",
        text = function(fight) return fight.casters and tostring(fight.casters) or DASH end },
    { heading = "Adds", left = 232, width = 38, justify = "CENTER", text = function(fight) return tostring(fight.adds) end },
    { heading = "Ran, away", left = 270, width = 64, justify = "CENTER",
        text = function(fight) return format("%d, %d", fight.runners, fight.gotAway) end },
    { heading = "Attacks · heals · hammers", left = 334, width = 168, justify = "CENTER",
        text = function(fight)
            return format("%s · %s · %s", thousands(fight.offence), thousands(fight.heals), thousands(fight.hammers))
        end },
    { heading = "Low", left = 502, width = 44, justify = "RIGHT",
        text = function(fight) return format("%d s", floor(fight.low + 0.5)) end },
    { heading = "Expected", left = 546, width = 68, justify = "RIGHT", text = expectedText },
    { heading = "Taken", left = 614, width = 84, justify = "RIGHT", text = takenText },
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

-- A line's colour: red for a fight the player died in, and dim for one against low-level mobs alone.
local function inkOf(fight)
    if fight and fight.died then
        return DEATH_INK
    end
    return fight and FightCost.IsLowLevelFight(fight) and LOW_LEVEL_INK or WHITE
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
        local ink = inkOf(fight)
        for index, column in ipairs(COLUMNS) do
            texts[index]:SetText(fight and column.text(fight) or "")
            texts[index]:SetTextColor(ink[1], ink[2], ink[3])
        end
    end
end

-- One notch of the wheel is five lines; redraw stops it at both ends.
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

-- Stands the window beside the button: to its left, or to its right when the screen has no room there, and upwards while the
-- button stands on other windows (20270101-Patch09.md section 7.3).
local function standBesideButton()
    local button, size = state.button.frame, RestPlace.Where()
    local side = PanelChrome.SideWithRoom(button, size, WIDTH, PanelChrome.SIDE.LEFT, state.counters)
    PanelChrome.PlaceBeside(state.window.frame, button, side, RestPlace.IsGrouped())
end

local function moveWindow(signal)
    local place = nextPlace(state.place, signal, RestPlace.Shows(FEATURE_ID))
    if place == state.place then
        return
    end
    local frame, opening = state.window.frame, state.place == PLACE.HIDDEN
    state.place = place
    if place == PLACE.HIDDEN then
        frame:Hide()
        return
    end
    if place == PLACE.BESIDE_BUTTON then
        standBesideButton()
    else
        frame:ClearAllPoints()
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

local function buttonDue()
    return state.settings.showFightButton
end

-- The place is the boxes' from now, or no longer (20270101-Phase33.md section 10.1), and shows or hides the button itself.
-- As that goes, a window beside it goes with it.
local function onPlaceChanged(resting)
    if not resting then
        moveWindow(SIGNAL.BUTTON_GONE)
    end
end

-- The combat windows became one group, or no longer are, and the button is where it will be.
local function onRegrouped()
    if state.place == PLACE.BESIDE_BUTTON then
        standBesideButton()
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
        strata = "LOW",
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
    return { chrome = chrome, frame = chrome.frame, click = click }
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
    local joined
    joined, refusal = RestPlace.Join({
        featureId = FEATURE_ID, order = PLACE_ORDER, frame = state.button.frame, isDue = buttonDue, changed = onPlaceChanged,
        regrouped = onRegrouped,
    })
    if not joined then
        return unavailable(refusal)
    end
    state.enabled = true
    state.halfSeen = FightWatch.Current()
    return true
end

-- Also after an enable that failed, which may have built nothing. Registry releases the subscriptions.
local function disable()
    state.enabled = false
    state.meterGeneration = state.meterGeneration + 1
    FightWatch.Release(FEATURE_ID)
    RestPlace.Leave(FEATURE_ID)
    state.tally, state.halfSeen, state.shockAtPlayer = nil, nil, false
    if state.place ~= PLACE.HIDDEN then
        state.place = PLACE.HIDDEN
        state.window.frame:Hide()
    end
end

local function onConfigChanged(config)
    readSettings(config)
    RestPlace.Arrange()
    if not RestPlace.Shows(FEATURE_ID) then
        moveWindow(SIGNAL.BUTTON_GONE)
    end
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Fight log",
    shortLabel = "Fight log",
    description = "Your last 200 fights of ten seconds or more: mobs, casters, runners and mana, and what each was expected to cost beside what it did. A button under the trinkets opens and closes it, and so does /pa fights. For paladins, outdoors.",
    settingsPage = ns.SETTINGS_PAGE.COMBAT,
    settingsOrder = 60,
    settings = {
        showFightButton = true,
    },
    schema = {
        showFightButton = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Show the Fight log button", order = 1,
            description = "Under the trinkets, out of combat, clicked with the mouse. /pa fights does the same.",
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- /pa fights (section 12) --------------------------------------------------------------------------------------------------

-- The seconds at each number of DEF's bars, which the window leaves out; for a fight of 1.22 those in each row of the
-- gauge of then.
local function secondsText(fight)
    local parts = {}
    if fight.bars then
        for index, seconds in ipairs(fight.bars) do
            if seconds > 0 then
                parts[#parts + 1] = format("%d for %s", index - 1, clockText(seconds))
            end
        end
        return format("score %s at most, RUN for %d s; DEF's bars: %s", fight.beyond and BEYOND_SCORE
            or format("%.1f", fight.score), floor(fight.run + 0.5), #parts > 0 and concat(parts, ", ") or "none")
    end
    for _, row in ipairs(ns.FIGHT_LOG_RETIRED_ROWS) do
        if fight.rows[row] then
            parts[#parts + 1] = format("%s %s", row, clockText(fight.rows[row]))
        end
    end
    return "rows: " .. (#parts > 0 and concat(parts, ", ") or "none")
end

local function countOf(count, noun)
    return format("%d %s%s", count, noun, count == 1 and "" or "s")
end

-- The mobs of a fight, what it was expected to cost and did, what was spent on it, and whether it was fought alone; nil for
-- one of before 1.23.1.
local function costText(fight)
    if not fight.mobs then
        return nil
    end
    local expected = fight.tooMuch and "more than you can take"
        or fight.expected and percent(fight.expected) .. " of what you can take" or "not known"
    local cost = FightCost.CostOf(fight)
    local parts = {
        format("%s, %s", countOf(#fight.mobs + (fight.more or 0), "mob"), countOf(fight.casters, "caster")),
        format("expected %s, cost %s", expected, cost and percent(cost) or "not known"),
    }
    local spent = {}
    for _, tool in ipairs(fight.tools and FightScore.TOOLS or {}) do
        spent[#spent + 1] = fight.tools[tool] and TOOL_WORDS[tool] or nil
    end
    if #spent > 0 then
        parts[#parts + 1] = "spent: " .. concat(spent, ", ")
    end
    if fight.shared then
        parts[#parts + 1] = "in a group"
    end
    return concat(parts, "; ")
end

-- /pa fights learned (20270101-Patch09.md section 4.5) ---------------------------------------------------------------

-- How many fights one of the two numbers comes from, or that it is still the one it starts with.
local function sourceText(fights)
    if fights < ns.TEACHING_LEAST then
        return format("from the numbers it starts with: %s so far, %d are needed", countOf(fights, "fight"), ns.TEACHING_LEAST)
    end
    return countOf(fights, "fight")
end

local function castersText(comparison)
    if comparison.ratio then
        return format("casters, alone on you: %s, %.1f times what another mob of the same rank and level cost",
            countOf(comparison.casters, "fight"), comparison.ratio)
    elseif comparison.casters < ns.CASTERS_LEAST then
        return format("casters: %s so far, %d are needed", countOf(comparison.casters, "fight"), ns.CASTERS_LEAST)
    end
    return format("casters: %s, and %d with other mobs so far, %d are needed", countOf(comparison.casters, "fight"),
        comparison.others, ns.TEACHING_LEAST)
end

local function hindsightText(hindsight)
    if not hindsight.ratio then
        return "expected beside taken: no fight yet"
    end
    return format("expected beside taken: %s, %d of them within a half; the middle one was %.1f times what it cost",
        countOf(hindsight.fights, "fight"), hindsight.near, hindsight.ratio)
end

-- A kind is named by its number: the client has no name for one that is not there, and the log keeps none.
local function kindsText(marked)
    local tougher, killers = {}, {}
    for index = 1, min(KINDS_NAMED, #marked.tougher) do
        tougher[index] = format("creature %d, %.1f times", marked.tougher[index].kind, marked.tougher[index].times)
    end
    for index, kind in ipairs(marked.killers) do
        killers[index] = format("creature %d", kind)
    end
    return format("tougher than their rank: %s; killed you: %s", #tougher > 0 and concat(tougher, ", ") or "none",
        #killers > 0 and concat(killers, ", ") or "none")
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
        local lines = {
            format("began %s, %s long%s: %d on you at most, %d uninvited, %d ran, %d got away", beganText(fight.at),
                clockText(fight.seconds), fight.died and ", you died" or "", fight.most, fight.adds, fight.runners,
                fight.gotAway),
            format("mana: %s on attacks, %s on heals, %s on hammers; low for %d s; damage taken %s",
                thousands(fight.offence), thousands(fight.heals), thousands(fight.hammers), floor(fight.low + 0.5),
                fight.taken and thousands(fight.taken) or "not known"),
            secondsText(fight),
        }
        lines[#lines + 1] = costText(fight)
        return lines
    end,

    -- What the fights have taught, a line a part. It asks the client nothing, and moves no counter.
    DescribeLearned = function()
        local fights = FightStore.Fights()
        local teaching, leftOut = FightCost.Teach(fights), FightCost.LeftOut(fights)
        return {
            format("a point of the gauge costs %.1f%% of your full health a second (%s), and takes %d s to kill (%s)",
                teaching.damageRate * 100, sourceText(teaching.damageFights), floor(teaching.killSeconds + 0.5),
                sourceText(teaching.killFights)),
            castersText(FightCost.CasterCost(fights)),
            hindsightText(FightCost.Hindsight(fights)),
            kindsText(FightCost.MarkedKinds(fights, teaching)),
            leftOut > 0 and "left out for low-level mobs: " .. countOf(leftOut, "fight") or nil,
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
            buttonShown = RestPlace.Shows(FEATURE_ID),
            counters = state.counters,
        }
    end,
}
