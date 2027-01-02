-- Phase 31 offline checks (Architecture/20261230-Phase31.md section 15.1). Sessions: "phase31", a fresh install;
-- "phase31-upgrade", a 1.20.1 store, and three features more than there are; "phase31-plain", the plain look stored,
-- and a screen whose height is secret; "phase31-noapi", a client without the two calls a border needs, that refuses
-- DISPLAY_SIZE_CHANGED. Groups: L the look, B the border, O the opacity, G the gaps, W the window, R the resets, F the
-- flight countdown, U an upgrade, K commands, V the version.

local SESSION = HARNESS_SESSION
local ns = HARNESS_NS
local format, concat = string.format, table.concat
local abs, max, min, ceil = math.abs, math.max, math.min, math.ceil
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

-- The plan's own numbers, so that a constant changed by mistake fails here.
local LINES = { "39260A", "6E5029", "997A52", "503C22", "362208", "170F05", "0C0B0C" }
local OUTSIDE, SHIFT, PIXEL = 3, 0.0275, 768 / 1440
local WINDOW_COUNT = 17
local TITLE_HEIGHT, PADDING, LINE_HEIGHT = 26, 8, 14
local BAG, PLAIN = "Bag", "Plain"
local BREAKDOWN, COUNTDOWN = "damageBreakdown", "flightCountdown"
local STATE = ns.FEATURE_STATE

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function near(value, wanted)
    return type(value) == "number" and abs(value - wanted) < 1e-6
end

local function slash(text)
    SlashCmdList.PERSONALADDON_DEBUG(text)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return concat(lines, "\n")
end

-- What a command, or anything else, printed.
local function said(text)
    local mark = #HARNESS.chat
    slash(text)
    return chatSince(mark)
end

local function has(text, needle)
    return text ~= nil and text:find(needle, 1, true) ~= nil
end

local function occurrences(text, needle)
    local count, from = 0, 1
    while true do
        local first, last = text:find(needle, from, true)
        if not first then
            return count
        end
        count, from = count + 1, last + 1
    end
end

local function frames(count)
    for _ = 1, count or 1 do
        HARNESS.frame()
    end
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

local function set(featureId, key, value)
    slash(format("set %s %s %s", featureId, key, tostring(value)))
end

local function stored(featureId, key)
    return ns.ConfigStore.Get(featureId, key)
end

local function featureState(featureId)
    return (ns.Registry.State(featureId))
end

local function login()
    local mark = #HARNESS.chat
    HARNESS.fire("ADDON_LOADED", "PersonalAddon")
    HARNESS.fire("PLAYER_LOGIN")
    frames()
    HARNESS.fire("PLAYER_ENTERING_WORLD")
    frames()
    return chatSince(mark)
end

-- Colours ---------------------------------------------------------------------------------------------------------

local function sameColour(actual, wanted)
    if type(actual) ~= "table" then
        return false
    end
    for index = 1, 3 do
        if not near(actual[index], wanted[index]) then
            return false
        end
    end
    return actual[4] == nil or near(actual[4], wanted[4] or 1)
end

local function colourOf(role, look)
    return ns.LOOK_COLOURS[role][look or ns.Look.Current()]
end

local function filled(texture, role, look)
    return sameColour(texture.colorTexture, colourOf(role, look))
end

local function inked(text, role, look)
    return sameColour(text.textColor, colourOf(role, look))
end

-- A button in one of its states, by both its colours.
local function dressed(button, buttonState)
    return filled(button.background, buttonState .. "Fill") and inked(button.label, buttonState .. "Ink")
end

-- The windows -----------------------------------------------------------------------------------------------------

local function view()
    return ns.SettingsWindow.Inspect()
end

local function control(variable)
    return view().controls[variable]
end

local function entry(featureId)
    return view().entries[featureId]
end

local function open(featureId)
    HARNESS.click(entry(featureId).name)
end

local function openSettings()
    if not view().shown then
        slash("options")
    end
end

local function chrome()
    return ns.PanelChrome.Inspect()
end

-- Every window that fails a test, by name. The test answers true, or false and why.
local function windowsFailing(test)
    local failing, count = {}, 0
    for name, window in pairs(HARNESS.windows()) do
        count = count + 1
        local ok, why = test(window)
        if not ok then
            failing[#failing + 1] = name .. (why and (":" .. tostring(why)) or "")
        end
    end
    table.sort(failing)
    return #failing == 0, concat(failing, " "), count
end

local function backgroundAt(alpha)
    return function(window)
        return near(window.background.alpha, alpha) and window.frame.alpha == 1, window.background.alpha
    end
end

local function wearing(look)
    return function(window)
        local bagLook = look == BAG
        local border = window.frame.borderColour
        return window.lines.shown == bagLook and near(border and border[4], bagLook and 0 or 0.7)
            and filled(window.background, "Interior", look), format("%s %s", tostring(window.lines.shown), tostring(border and border[4]))
    end
end

local function fittedAt(scale)
    return function(window)
        return window.lines.ignoresScale == true and near(window.lines.scale, scale),
            format("%s %s", tostring(window.lines.ignoresScale), tostring(window.lines.scale))
    end
end

-- L: the look -----------------------------------------------------------------------------------------------------

local ROLES = {
    "Interior", "ListFill", "SelectedFill", "LitFill", "DimFill", "RestFill", "ArmedFill", "LauncherFill", "BoxFill", "TickFill",
    "TrackFill", "ThumbFill", "FieldFill", "EditorFill", "LabelInk", "QuietInk", "HeadingInk", "ResetInk", "LitInk", "DimInk",
    "RestInk", "ArmedInk", "LauncherInk",
}
-- Every ink on every fill it is drawn on (Appendix A.5).
local PAIRS = {
    { "LitInk", "LitFill" }, { "DimInk", "DimFill" }, { "RestInk", "RestFill" }, { "ArmedInk", "ArmedFill" },
    { "TickFill", "BoxFill" }, { "LabelInk", "ListFill" }, { "LabelInk", "SelectedFill" }, { "LabelInk", "Interior" },
    { "QuietInk", "Interior" }, { "HeadingInk", "Interior" }, { "ResetInk", "Interior" }, { "LauncherInk", "Interior" },
    { "HeadingInk", "ListFill" }, { "DimInk", "ListFill" },
}

-- Relative luminance and contrast, as the web's guidelines have them.
local function luminance(colour)
    local parts = {}
    for index = 1, 3 do
        local part = colour[index]
        parts[index] = part <= 0.03928 and part / 12.92 or ((part + 0.055) / 1.055) ^ 2.4
    end
    return 0.2126 * parts[1] + 0.7152 * parts[2] + 0.0722 * parts[3]
end

local function contrast(first, second)
    local one, other = luminance(first), luminance(second)
    return (max(one, other) + 0.05) / (min(one, other) + 0.05)
end

-- The palette by itself, before anything is painted with it.
local function paletteChecks()
    local wrong, known = {}, {}
    for _, role in ipairs(ROLES) do
        known[role] = true
        for _, look in ipairs({ BAG, PLAIN }) do
            local colour = ns.LOOK_COLOURS[role] and ns.LOOK_COLOURS[role][look]
            for index = 1, 4 do
                local part = colour and colour[index]
                if type(part) ~= "number" or part < 0 or part > 1 then
                    wrong[#wrong + 1] = role .. "." .. look
                    break
                end
            end
        end
    end
    for role in pairs(ns.LOOK_COLOURS) do
        if not known[role] then
            wrong[#wrong + 1] = "unknown " .. role
        end
    end
    check("L4 every role has both looks", #wrong == 0, concat(wrong, " "))

    local faint = {}
    for _, pair in ipairs(PAIRS) do
        local ratio = contrast(ns.LOOK_COLOURS[pair[1]][BAG], ns.LOOK_COLOURS[pair[2]][BAG])
        if ratio < 4.5 then
            faint[#faint + 1] = format("%s on %s %.2f", pair[1], pair[2], ratio)
        end
    end
    check("L5 in the bag look every ink reads on its fill at 4.5 or better", #faint == 0, concat(faint, ", "))
end

local function lookChecks()
    local holder = CreateFrame("Frame")
    local texture, text = holder:CreateTexture(nil, "ARTWORK"), holder:CreateFontString(nil, "OVERLAY")
    ns.Look.Fill(texture, "LitFill")
    ns.Look.Ink(text, "LitInk")
    local fillsAtOnce, inksAtOnce = filled(texture, "LitFill", BAG), inked(text, "LitInk", BAG)
    ns.Look.Use(PLAIN)
    local fillsPlain, inksPlain = filled(texture, "LitFill", PLAIN), inked(text, "LitInk", PLAIN)
    ns.Look.Use(BAG)
    check("L1 a fill paints at once, and after each change of look", fillsAtOnce and fillsPlain and filled(texture, "LitFill", BAG))
    check("L1 and an ink", inksAtOnce and inksPlain and inked(text, "LitInk", BAG))
    ns.Look.Fill(texture, "DimFill")
    ns.Look.Ink(text, "DimInk")
    ns.Look.Use(PLAIN)
    check("L2 a second role replaces the first", filled(texture, "DimFill", PLAIN) and inked(text, "DimInk", PLAIN))
    ns.Look.Use(BAG)

    -- The trinket list open, on a blue trinket in the bags.
    HARNESS.click(ns.TrinketBox.Inspect().box.rows[1])
    frames(3)
    local swatch = control("nameplates.colourNeutral").swatch
    local hex, trinketName = stored("nameplates", "colourNeutral"), ns.TrinketBox.Inspect().list.rows[1].title
    local wanted = { ns.ConfigSchema.HexToRgb(hex) }
    local before, nameBefore = sameColour(swatch.colorTexture, wanted), concat(trinketName.textColor, " ")
    ns.Look.Use(PLAIN)
    check("L3 a colour swatch and a trinket's name keep their colours", before and sameColour(swatch.colorTexture, wanted)
        and concat(trinketName.textColor, " ") == nameBefore and nameBefore ~= "1 1 1", nameBefore)
    ns.Look.Use(BAG)

    local button = { background = texture, label = text }
    local seen, repeated = {}, {}
    for _, look in ipairs({ BAG, PLAIN }) do
        ns.Look.Use(look)
        for _, buttonState in ipairs({ "Lit", "Dim", "Rest", "Armed" }) do
            ns.Look.Dress(button, buttonState)
            local fill, ink = concat(texture.colorTexture, " "), look == BAG and concat(text.textColor, " ") or nil
            for _, colour in ipairs({ look .. fill, ink }) do
                if seen[colour] then
                    repeated[#repeated + 1] = look .. " " .. buttonState
                end
                seen[colour] = true
            end
        end
    end
    ns.Look.Use(BAG)
    check("L6 a button's four states differ, by fill in both looks and by ink in the bag's", #repeated == 0, concat(repeated, ", "))
end

-- B: the border ---------------------------------------------------------------------------------------------------

local function sevenLines(window)
    for side, lines in pairs(HARNESS.borderOf(window)) do
        if #lines ~= #LINES then
            return false, format("%s has %d", side, #lines)
        end
        for index, line in ipairs(lines) do
            if line.colour ~= LINES[index] or line.depth ~= index - 1 or line.thickness ~= #LINES - index + 1
                or line.sublevel ~= index - 1 or line.layer ~= "BORDER" then
                return false, format("%s %d is %s at %s, %s thick, level %s", side, index, tostring(line.colour), tostring(line.depth),
                    tostring(line.thickness), tostring(line.sublevel))
            end
        end
    end
    return true
end

local function anchored(point, name, frame, x, y)
    return point ~= nil and point[1] == name and point[2] == frame and point[3] == name and near(point[4], x) and near(point[5], y)
end

local function wellPlaced(window)
    local lines, frame = window.lines, window.frame
    return lines.parent == frame and #lines.points == 2
        and anchored(lines.points[1], "TOPLEFT", frame, SHIFT - OUTSIDE, SHIFT + OUTSIDE)
        and anchored(lines.points[2], "BOTTOMRIGHT", frame, SHIFT + OUTSIDE, SHIFT - OUTSIDE)
        and lines.sharesLevel == true and lines.mouse == false and next(lines.scripts) == nil
end

local function borderChecks()
    local ok, failing, count = windowsFailing(sevenLines)
    check("B1 seventeen windows, seven lines a side, each reaching in under the next", ok and count == WINDOW_COUNT, count .. " " .. failing)
    ok, failing = windowsFailing(wellPlaced)
    check("B2 three units out and shifted, at the window's level, no mouse and no script", ok, failing)
    ok, failing = windowsFailing(fittedAt(PIXEL))
    check("B2 a unit to a pixel, whatever its parents' scale", ok, failing)

    set(BREAKDOWN, "scale", 1.5)
    HARNESS.resizeScreen(3440, 1440)
    frames(2)
    local breakdown = HARNESS.windows().PersonalAddonDamageBreakdown
    check("B3 a window's own scale leaves its lines alone", breakdown.frame.scale == 1.5 and near(breakdown.lines.scale, PIXEL),
        breakdown.lines.scale)
    set(BREAKDOWN, "scale", 1)

    check("B9 /pa dps and /pa skills name the bags' border", has(said("dps"), "border=bag lines") and has(said("skills"), "border=bag lines"))
    local made = #HARNESS.frames
    set("appearance", "bagLook", "false")
    ok, failing = windowsFailing(wearing(PLAIN))
    check("B4 the plain look: the lines hidden, the grey border back, black behind", ok, failing)
    check("B9 and the grey one", has(said("dps"), "border=backdrop via BackdropTemplate")
        and has(said("skills"), "border=backdrop via BackdropTemplate"))
    set("appearance", "bagLook", "true")
    ok, failing = windowsFailing(wearing(BAG))
    check("B4 the bags' look again: the reverse", ok, failing)
    check("B4 and no frame is made by either", #HARNESS.frames == made, #HARNESS.frames - made)

    HARNESS.resizeScreen(1920, 1080)
    ok, failing = windowsFailing(fittedAt(PIXEL))
    check("B5 nothing happens inside the event", ok, failing)
    frames()
    ok, failing = windowsFailing(fittedAt(768 / 1080))
    check("B5 a frame later every border fits the new screen", ok, failing)

    local refits = counter("appearance", "refits")
    HARNESS.resizeScreen(3440, 1440)
    HARNESS.resizeScreen(3440, 1440)
    frames(3)
    check("B6 two events in a frame are one refit", counter("appearance", "refits") == refits + 1, counter("appearance", "refits") - refits)
    HARNESS.resizeScreen(1920, 1080)
    slash("off appearance")
    frames(3)
    ok, failing = windowsFailing(fittedAt(PIXEL))
    check("B6 a queued one goes with the feature", ok and counter("appearance", "refits") == refits + 1, failing)

    HARNESS.resizeScreen(2560, 1600)
    frames(2)
    slash("on appearance")
    ok, failing = windowsFailing(fittedAt(768 / 1600))
    check("B11 a screen that changed while the feature was off is fitted when it is on", ok, failing)
    HARNESS.resizeScreen(3440, 1440)
    frames(2)
end

-- O: the opacity --------------------------------------------------------------------------------------------------

-- Every setting whose key or label names an opacity.
local function opacitySettings()
    local found = {}
    for _, featureId in ipairs(ns.Registry.Ids()) do
        for key in pairs(ns.Registry.Defaults(featureId).settings) do
            local declaration = ns.ConfigSchema.For(featureId, key)
            local words = (key .. " " .. tostring(declaration and declaration.label)):lower()
            if words:find("alpha", 1, true) or words:find("opacity", 1, true) then
                found[#found + 1] = featureId .. "." .. key
            end
        end
    end
    table.sort(found)
    return concat(found, " ")
end

-- The quest list on, with one quest, and the mouse over its row: its tooltip is made then.
local function hoverQuest()
    HARNESS.setLog({ { header = "Zul'Farrak" }, { questId = 500, title = "A quest", level = 10, overview = "Its text." } })
    slash("on questList")
    HARNESS.fire("QUEST_LOG_UPDATE")
    frames(3)
    local ui = ns.QuestList.Inspect().ui
    HARNESS.mouseOver[ui.list], HARNESS.mouseOver[ui.scroll], HARNESS.mouseOver[ui.rows[1].frame] = true, true, true
    HARNESS.advance(0.15)
end

local function opacityChecks()
    local ok, failing, count = windowsFailing(backgroundAt(0.9))
    check("O1 90% on every window at login, the frames solid", ok and count == WINDOW_COUNT - 1, count .. " " .. failing)
    openSettings()
    open("appearance")
    HARNESS.slide(control("appearance.backgroundOpacity").widget, 40)
    frames()
    ok, failing = windowsFailing(backgroundAt(0.4))
    check("O2 one slider for all of them, the frames solid", ok, failing)
    check("O3 four settings name an opacity, and none a window's own", opacitySettings()
        == "appearance.backgroundOpacity fiveSecondRule.lineAlpha questList.backgroundOpacity questList.barEmptyOpacity", opacitySettings())
    hoverQuest()
    local tip = HARNESS.windows().PersonalAddonQuestListTip
    check("O4 a window first made after that has it too", tip ~= nil and near(tip.background.alpha, 0.4) and tip.lines.shown,
        tip and tip.background.alpha)
    slash("off appearance")
    ok, failing = windowsFailing(backgroundAt(0.8))
    local worn, wearingWhat = windowsFailing(wearing(PLAIN))
    check("O5 turned off: the look and the opacity of before", ok and worn, failing .. wearingWhat)
    slash("on appearance")
    ok, failing = windowsFailing(backgroundAt(0.4))
    worn, wearingWhat = windowsFailing(wearing(BAG))
    check("O5 and on again: the stored ones", ok and worn, failing .. wearingWhat)
    HARNESS.expectedFaults = { "the harness" }
    ns.Registry.Fault("appearance", "the harness")
    ok, failing = windowsFailing(backgroundAt(0.8))
    worn, wearingWhat = windowsFailing(wearing(PLAIN))
    check("O6 a fault leaves the plain look", featureState("appearance") == STATE.FAULTED and ok and worn, failing .. wearingWhat)
    slash("off appearance")
    slash("on appearance")
    set("appearance", "backgroundOpacity", 0.9)
end

-- G: the gaps -----------------------------------------------------------------------------------------------------

local function hangsUnder(frame, above)
    local first, second = frame.points[1], frame.points[2]
    return first ~= nil and second ~= nil and first[1] == "TOPLEFT" and first[2] == above and first[3] == "BOTTOMLEFT" and first[5] == -8
        and second[1] == "TOPRIGHT" and second[2] == above and second[3] == "BOTTOMRIGHT" and second[5] == -8
end

local function standsBeside(frame, box)
    local point = frame.points[1]
    return point[1] == "TOPRIGHT" and point[2] == box and point[3] == "TOPLEFT" and point[4] == -8 and point[5] == 0
end

-- In a party, with a trinket worn and the bags open: the five boxes beside them, and the trinkets' own.
local function openBoxes()
    HARNESS.group = "Party"
    HARNESS.setParty({ { name = "Anna", surname = "Ash" } })
    HARNESS.addTrinket(5001, { name = "Orb of Testing", icon = 135001, quality = 3, use = "Speed" })
    HARNESS.addTrinket(5002, { name = "Charm of Testing", icon = 135002, quality = 3 })
    HARNESS.wear(13, 5001)
    HARNESS.carryTrinket(0, 1, 5002)
    ContainerFrameCombinedBags:Show()
    frames(3)
    HARNESS.advance(1.2)
end

local function gapChecks()
    local windows = HARNESS.windows()
    local function frame(name)
        return windows[name].frame
    end
    local skills, launcher = frame("PersonalAddonEquippedSkills"), frame("PersonalAddonOptionsButton")
    local above, beyond = launcher.points[1], launcher.points[2]
    check("G1 the Options button stands 8 above the skills window", above[1] == "BOTTOMLEFT" and above[2] == skills
        and above[5] == 8 and beyond[1] == "BOTTOMRIGHT" and beyond[5] == 8, above[5])
    local stack, touching = { "rolebox", "PersonalAddonAuctionScan", "PersonalAddonQuestShare" }, {}
    local previous = skills
    for _, name in ipairs(stack) do
        if not frame(name).shown or not hangsUnder(frame(name), previous) then
            touching[#touching + 1] = name
        end
        previous = frame(name)
    end
    check("G1 and under it the other three hang 8 apart", #touching == 0, concat(touching, " "))
    check("G2 both lists stand 8 beside their boxes", standsBeside(frame("PersonalAddonTrinketList"), frame("PersonalAddonTrinketBox"))
        and standsBeside(frame("PersonalAddonQuestShareZones"), frame("PersonalAddonQuestShare")))
    local upkeep = frame("PersonalAddonUpkeep").points[1]
    check("G3 Upkeep stands 8 from the breakdown", upkeep[1] == "BOTTOMRIGHT" and upkeep[2] == frame("PersonalAddonDamageBreakdown")
        and upkeep[4] == -8, upkeep[4])
    check("G4 a gap has room for two borders and some air", ns.WINDOW_GAP >= 2 * ns.BORDER_LINES_OUTSIDE + 2, ns.WINDOW_GAP)
end

-- W: the window ---------------------------------------------------------------------------------------------------

-- Section 7.3's table: each group's features and their names in the list. Phase 32 adds three, and Phase 33 moves the
-- trinket box to Combat.
local LISTED = {
    { "General", { { "appearance", "Appearance" }, { "reloadCommand", "Reload command" } } },
    { "Flights", { { COUNTDOWN, "Flight countdown" }, { "flightCamera", "Flight camera" } } },
    { "Combat", { { "fiveSecondRule", "Five-second rule" }, { BREAKDOWN, "Damage breakdown" }, { "threatPanel", "Threat panel" },
        { "upkeep", "Upkeep" }, { "postureGauge", "Posture gauge" }, { "trinketBox", "Trinket box" },
        { "fightLog", "Fight log" } } },
    { "Nameplates", { { "nameplates", "Colours and names" }, { "rareAlerts", "Rare alerts" },
        { "runnerMarkers", "Runner markers" } } },
    { "Bags & loot", { { "equippedSkills", "Skills window" }, { "toasts", "Toasts" },
        { "autoSortBags", "Tidy bags" }, { "autoSellJunk", "Sell junk" }, { "openAllMail", "Open All mail" } } },
    { "Consumables", { { "consumableMacros", "Macros" } } },
    { "Quests", { { "npcQuests", "Quests on tooltips" }, { "questMarkers", "Quest markers" }, { "questList", "Quest list" },
        { "questShare", "Quest sharing" } } },
    { "Auction & professions", { { "auctionScan", "Auction scan" }, { "itemAdvice", "Item advice" }, { "craftPanel", "Craft panel" },
        { "goldWindow", "Gold window" } } },
}

local function listFits()
    local seen, lowest = view(), 0
    for _, listed in pairs(seen.entries) do
        lowest = max(lowest, -listed.name.points[1][5] + listed.name.height)
    end
    local room = seen.window.frame.height - TITLE_HEIGHT - PADDING
    return lowest <= room, format("%d of %d", lowest, room), seen.window.frame.height
end

local function openPages()
    local shown = {}
    for featureId, page in pairs(view().pages) do
        if page.child.shown then
            shown[#shown + 1] = featureId
        end
    end
    return concat(shown, " ")
end

local function litNames()
    local lit = {}
    for featureId, listed in pairs(view().entries) do
        if filled(listed.name.background, "SelectedFill") then
            lit[#lit + 1] = featureId
        end
    end
    return concat(lit, " ")
end

local function nameInk(featureId)
    local label = entry(featureId).name.label
    return inked(label, "LabelInk") and "lit" or inked(label, "DimInk") and "dim" or "?"
end

-- The frames of the settings window at login: opening a page must add none.
local builtAtLogin = 0

local function windowChecks()
    local seen, wrong = view(), {}
    for index, group in ipairs(LISTED) do
        local ids = {}
        for place, listed in ipairs(group[2]) do
            ids[place] = listed[1]
        end
        local built = seen.groups[index]
        if not built or built.label ~= group[1] or concat(built.features, " ") ~= concat(ids, " ") then
            wrong[#wrong + 1] = format("%s: %s", group[1], built and concat(built.features, " ") or "missing")
        end
    end
    check("W1 eight groups in order, and each feature once, by position", #wrong == 0 and #seen.groups == #LISTED, concat(wrong, "; "))
    local boxless, count = {}, 0
    for featureId, listed in pairs(seen.entries) do
        count = count + 1
        if not listed.box then
            boxless[#boxless + 1] = featureId
        end
    end
    check("W1 a box for each but Appearance", concat(boxless, " ") == "appearance" and count == #ns.Registry.PublicIds(), concat(boxless, " "))
    check("W1 no internal feature", seen.entries.settingsWindow == nil and seen.entries.recipeIndex == nil
        and seen.pages.settingsWindow == nil)

    wrong = {}
    for _, group in ipairs(LISTED) do
        for _, listed in ipairs(group[2]) do
            local title = seen.pages[listed[1]].rows[1]
            if entry(listed[1]).name.label.text ~= listed[2] or #listed[2] > 24 or title.kind ~= "Title"
                or title.label ~= ns.Registry.Defaults(listed[1]).label then
                wrong[#wrong + 1] = listed[1]
            end
        end
    end
    check("W2 short names in the list, full labels as titles", #wrong == 0, concat(wrong, " "))
    local fits, detail, height = listFits()
    -- 600 until Phase 32, whose three features make the list, and so the window, taller (its section 16.2).
    check("W3 the list fits a window of its height", fits and height == 639, detail .. " " .. height)

    openSettings()
    open("nameplates")
    HARNESS.wheel(seen.window.scroll, -5)
    HARNESS.click(control("nameplates.colourNeutral").widget)
    local scrolled, editing = view().scrollOffset > 0, view().editor.variable ~= nil
    open("threatPanel")
    seen = view()
    check("W4 a name opens its page and closes the last", openPages() == "threatPanel" and seen.page == "threatPanel", openPages())
    check("W4 its name alone is lit", litNames() == "threatPanel", litNames())
    check("W4 it is stored", stored("settingsWindow", "lastPage") == "threatPanel", stored("settingsWindow", "lastPage"))
    check("W4 from its top, the colour editor closed", scrolled and editing and seen.scrollOffset == 0 and seen.editor.variable == nil)

    HARNESS.click(entry("toasts").box)
    frames()
    check("W5 a box turns its feature off without opening its page, and dims its name", featureState("toasts") == STATE.DISABLED
        and view().page == "threatPanel" and nameInk("toasts") == "dim", nameInk("toasts"))
    open("toasts")
    check("W5 the open page's name is lit all the same", nameInk("toasts") == "lit", nameInk("toasts"))
    HARNESS.click(entry("toasts").box)
    frames()
    HARNESS.click(entry("toasts").box)
    frames()
    check("W5 and stays lit when its box is cleared", nameInk("toasts") == "lit" and featureState("toasts") == STATE.DISABLED, nameInk("toasts"))
    open("threatPanel")
    check("W5 until another page opens", nameInk("toasts") == "dim", nameInk("toasts"))
    slash("on toasts")
    check("W5 /pa on lights it", nameInk("toasts") == "lit" and entry("toasts").box.checked == true, nameInk("toasts"))

    wrong = {}
    for _, featureId in ipairs(ns.Registry.PublicIds()) do
        local rows, keys, at, group = view().pages[featureId].rows, ns.ConfigSchema.CuratedKeysInOrder(featureId), 1, nil
        for _, key in ipairs(keys) do
            local declaration = ns.ConfigSchema.For(featureId, key)
            if declaration.group and declaration.group ~= group then
                group, at = declaration.group, at + 1
                if not rows[at] or rows[at].kind ~= "GroupHeader" or rows[at].label ~= group then
                    wrong[#wrong + 1] = featureId .. " " .. group
                end
            end
            at = at + 1
            if not rows[at] or rows[at].variable ~= featureId .. "." .. key then
                wrong[#wrong + 1] = featureId .. "." .. key
            end
        end
        local last = rows[#rows]
        if (last.kind == "ResetEverything") ~= (featureId == "appearance") or (#keys == 0) ~= (last.kind == "Note") then
            wrong[#wrong + 1] = featureId .. " ends with " .. last.kind
        end
    end
    check("W6 a title, then the settings in declared order, a group's header before its first", #wrong == 0, concat(wrong, "; "))
    local note = view().pages.reloadCommand.rows[2]
    check("W8 a feature with no settings says so", note ~= nil and note.label == "It has no other settings.", note and note.label)

    open(BREAKDOWN)
    check("W7 nothing while the feature runs", view().pages[BREAKDOWN].status == "", view().pages[BREAKDOWN].status)
    slash("off " .. BREAKDOWN)
    check("W7 off, and it follows /pa off", view().pages[BREAKDOWN].status == "Off. Its settings apply once it is on.", view().pages[BREAKDOWN].status)
    HARNESS.click(entry(BREAKDOWN).box)
    frames()
    check("W7 and the box", view().pages[BREAKDOWN].status == "", view().pages[BREAKDOWN].status)
    open("reloadCommand")
    slash("off reloadCommand")
    check("W7 a feature with no settings is only off", view().pages.reloadCommand.status == "Off.", view().pages.reloadCommand.status)
    slash("on reloadCommand")
    open("appearance")
    slash("off appearance")
    check("W7 Appearance, turned off under its own page, says how to turn it on",
        view().pages.appearance.status == "Off. /pa on appearance turns it on.", view().pages.appearance.status)
    slash("on appearance")
    open("toasts")
    slash("off appearance")
    check("W7 and under another page its name dims", nameInk("appearance") == "dim", nameInk("appearance"))
    slash("on appearance")

    wrong = {}
    for _, featureId in ipairs(ns.Registry.PublicIds()) do
        open(featureId)
        HARNESS.click(control("preview.showAll").widget)
        local on = ns.Preview.IsEnabled()
        HARNESS.click(control("preview.showAll").widget)
        if not on or ns.Preview.IsEnabled() then
            wrong[#wrong + 1] = featureId
        end
    end
    local footer = view().window.footer
    check("W9 the preview's box works from every page, outside what scrolls", #wrong == 0
        and control("preview.showAll").widget.parent == footer and footer.parent == view().window.frame, concat(wrong, " "))
    HARNESS.click(control("preview.showAll").widget)
    HARNESS.fire("PLAYER_REGEN_DISABLED")
    frames()
    check("W9 and a fight unticks it", not ns.Preview.IsEnabled() and control("preview.showAll").value == false)
    HARNESS.fire("PLAYER_REGEN_ENABLED")
    frames()

    local tallest = 0
    for _, region in ipairs(control("nameplates.aggroColouring").row.regions) do
        if region.wordWrap then
            tallest = max(tallest, region.height)
        end
    end
    check("W10 the threat colours' description has its five lines", tallest == 5 * LINE_HEIGHT, tallest / LINE_HEIGHT)

    local made = #HARNESS.frames
    open("nameplates")
    HARNESS.click(control("nameplates.colourNeutral").widget)
    set("nameplates", "colourNeutral", "102030")
    HARNESS.click(control("nameplates.colourNeutral").reset)
    frames()
    local built = #HARNESS.descendantsOf(view().window.frame)
    check("W11 no page makes a frame when it opens, nor the editor or a reset", #HARNESS.frames == made and built == builtAtLogin,
        format("%d, %d of %d", #HARNESS.frames - made, built, builtAtLogin))

    slash("options")
    ns.ConfigStore.Set("settingsWindow", "lastPage", "gone")
    slash("off settingsWindow")
    slash("on settingsWindow")
    slash("options")
    check("W12 a last page that is gone opens Appearance", view().page == "appearance" and openPages() == "appearance", openPages())
end

-- R: the resets ---------------------------------------------------------------------------------------------------

local function marked()
    local names = {}
    for variable, record in pairs(view().controls) do
        if record.reset and record.reset.shown then
            names[#names + 1] = variable
        end
    end
    table.sort(names)
    return concat(names, " ")
end

local function pageButton()
    return view().pageReset
end

-- The page's button by its state and its words.
local function pageButtonSays()
    local button = pageButton()
    for _, buttonState in ipairs({ "Dim", "Rest", "Armed" }) do
        if dressed(button, buttonState) then
            return buttonState .. ", " .. button.label.text
        end
    end
    return "?, " .. tostring(button.label.text)
end

local DIM, REST, ARMED = "Dim, Reset this page", "Rest, Reset this page", "Armed, Click again to reset"

-- Every curated setting and every switch that is not as a fresh install has it.
local function changedAnywhere()
    local changed = {}
    for _, featureId in ipairs(ns.Registry.PublicIds()) do
        local defaults = ns.Registry.Defaults(featureId)
        for _, key in ipairs(ns.ConfigSchema.CuratedKeysInOrder(featureId)) do
            if stored(featureId, key) ~= defaults.settings[key] then
                changed[#changed + 1] = featureId .. "." .. key
            end
        end
        if ns.ConfigStore.IsEnabled(featureId) ~= (defaults.enabledByDefault == true) then
            changed[#changed + 1] = featureId
        end
    end
    return concat(changed, " ")
end

local function flat(value)
    if type(value) ~= "table" then
        return tostring(value)
    end
    local parts = {}
    for key, inner in pairs(value) do
        parts[#parts + 1] = tostring(key) .. "=" .. flat(inner)
    end
    table.sort(parts)
    return "{" .. concat(parts, ",") .. "}"
end

local function resetChecks()
    openSettings()
    slash("off questList")
    check("R1 nothing is marked with everything at its default", marked() == "" and changedAnywhere() == "", marked() .. changedAnywhere())
    set("nameplates", "colourNeutral", "112233")
    set(BREAKDOWN, "sessionType", "Overall")
    set("toasts", "durationSeconds", 4.2)
    set("threatPanel", "panelWidth", 186)
    set("threatPanel", "scale", 1.5)
    ns.ConfigStore.Set("questList", "barEmptyOpacity", 0.09000000000000001)
    ns.SettingsWindow.Reflect("questList", "barEmptyOpacity")
    check("R1 the mark is on the changed settings alone: a colour, a choice, a value between two steps",
        marked() == "damageBreakdown.sessionType nameplates.colourNeutral threatPanel.panelWidth threatPanel.scale toasts.durationSeconds",
        marked())
    check("R1 and not on 9% beside a default of 9%", stored("questList", "barEmptyOpacity") ~= 0.09
        and control("questList.barEmptyOpacity").changed == false)
    ns.ConfigStore.Set("questList", "barEmptyOpacity", 0.09)

    open("threatPanel")
    local applied, resets = counter("settingsWindow", "applies"), counter("settingsWindow", "settingReset")
    HARNESS.click(control("threatPanel.panelWidth").reset)
    check("R2 a mark's click puts its setting back at once, and no other, and goes", stored("threatPanel", "panelWidth") == 200
        and marked() == "damageBreakdown.sessionType nameplates.colourNeutral threatPanel.scale toasts.durationSeconds", marked())
    check("R2 applied a frame later, and counted", counter("settingsWindow", "applies") == applied
        and counter("settingsWindow", "settingReset") == resets + 1)
    frames()
    check("R2 applied", counter("settingsWindow", "applies") == applied + 1
        and HARNESS.windows().PersonalAddonThreatPanel.frame.width == 200)
    set("threatPanel", "scale", 1)

    open("upkeep")
    check("R3 with nothing changed the page's button is dim", pageButtonSays() == DIM, pageButtonSays())
    HARNESS.click(pageButton())
    check("R3 and inert", pageButtonSays() == DIM and view().armed == nil, pageButtonSays())
    HARNESS.slide(control("upkeep.scale").widget, 120)
    local lit = pageButtonSays()
    HARNESS.slide(control("upkeep.scale").widget, 100)
    check("R3 a slider moved lights it, and moved back dims it", lit == REST and pageButtonSays() == DIM, lit .. "; " .. pageButtonSays())
    frames()

    slash("on questList")
    set("questList", "barHeight", 3)
    set("questList", "textSize", 14)
    frames(2)
    open("questList")
    applied = counter("settingsWindow", "applies")
    HARNESS.click(pageButton())
    check("R3 the first click changes nothing", pageButtonSays() == ARMED and stored("questList", "barHeight") == 3, pageButtonSays())
    local mark = #HARNESS.chat
    HARNESS.click(pageButton())
    frames()
    check("R3 the second puts back what was changed, and applies no other", stored("questList", "barHeight") == 2
        and stored("questList", "textSize") == ns.Registry.Defaults("questList").settings.textSize
        and counter("settingsWindow", "applies") == applied + 2 and pageButtonSays() == DIM, counter("settingsWindow", "applies") - applied)
    check("R3 it leaves the switch", ns.ConfigStore.IsEnabled("questList") and featureState("questList") == STATE.ENABLED)
    check("R3 and says how many", has(chatSince(mark), "Quest list: 2 settings back to the default"), chatSince(mark))
    slash("off questList")

    open("toasts")
    local kept = {}
    local function armedThen(name, act)
        set("toasts", "durationSeconds", 4.2)
        openSettings()
        open("toasts")
        HARNESS.click(pageButton())
        local armed = view().armed == "toasts"
        act()
        if not armed or view().armed ~= nil then
            kept[#kept + 1] = name
        end
    end
    armedThen("the deadline", function() HARNESS.advance(5) end)
    check("R4 the deadline draws it again", pageButtonSays() == REST, pageButtonSays())
    armedThen("another page", function() open("upkeep") end)
    armedThen("a closed window", function() slash("options") end)
    armedThen("the mark", function() HARNESS.click(control("toasts.durationSeconds").reset) end)
    check("R4 over a page put right it is dim", pageButtonSays() == DIM, pageButtonSays())
    armedThen("/pa set", function() set("toasts", "durationSeconds", 4) end)
    check("R4 the deadline, another page, a closed window and a page put right each let go", #kept == 0, concat(kept, ", "))

    set("toasts", "durationSeconds", 6)
    check("R7 /pa set on an open window shows the mark and lights the button", control("toasts.durationSeconds").reset.shown
        and pageButtonSays() == REST, pageButtonSays())
    set("toasts", "durationSeconds", 4)
    check("R7 and takes both away", not control("toasts.durationSeconds").reset.shown and pageButtonSays() == DIM, pageButtonSays())

    set("toasts", "durationSeconds", 4.2)
    set("toasts", "anchorOffsetX", 40)
    local realSet = ns.ConfigStore.Set
    ns.ConfigStore.Set = function(featureId, key, value)
        if key == "durationSeconds" then
            return false, "the harness refuses"
        end
        return realSet(featureId, key, value)
    end
    mark = #HARNESS.chat
    HARNESS.click(pageButton())
    HARNESS.click(pageButton())
    ns.ConfigStore.Set = realSet
    frames()
    check("R6 a refused default is not counted", has(chatSince(mark), "Toasts: 1 setting back to the default"), chatSince(mark))
    check("R6 its stored value is shown again, with its mark", near(control("toasts.durationSeconds").value, 4.2)
        and control("toasts.durationSeconds").reset.shown
        and stored("toasts", "anchorOffsetX") == ns.Registry.Defaults("toasts").settings.anchorOffsetX)

    open("appearance")
    set("appearance", "backgroundOpacity", 0.5)
    local everything = view().everythingReset
    HARNESS.click(pageButton())
    HARNESS.click(everything)
    check("R8 arming one button lets the other go", view().armed == "everything" and pageButtonSays() == REST
        and dressed(everything, "Armed") and everything.label.text == "Click again to reset", pageButtonSays())
    HARNESS.click(pageButton())
    check("R8 and neither completes the other", view().armed == "appearance" and stored("appearance", "backgroundOpacity") == 0.5
        and near(stored("toasts", "durationSeconds"), 4.2) and dressed(everything, "Rest"), view().armed)
    HARNESS.advance(5)

    -- Everything. What it must leave: names, the role, the window's place, and what was recorded.
    slash("on questList")
    slash("off toasts")
    slash("off appearance")
    set(BREAKDOWN, "sessionType", "Overall")
    set("consumableMacros", "healMacroName", "My Heal")
    set("nameplates", "threatRole", "Tank")
    set("settingsWindow", "windowX", 50)
    PersonalAddonFlights.routes["21-17"] = { times = { 100 } }
    local recorded = flat(PersonalAddonPrices) .. flat(PersonalAddonRecipes) .. flat(PersonalAddonFlights)
    local changed = changedAnywhere()
    HARNESS.click(everything)
    local untouched = changedAnywhere() == changed
    mark = #HARNESS.chat
    HARNESS.click(everything)
    frames(2)
    check("R5 the first click changes nothing", untouched and has(changed, "appearance.backgroundOpacity appearance "), changed)
    check("R5 the second puts back every setting and every switch", changedAnywhere() == "", changedAnywhere())
    check("R5 Appearance's among them, in effect", featureState("appearance") == STATE.ENABLED and featureState("toasts") == STATE.ENABLED
        and featureState("questList") == STATE.DISABLED and chrome().look == BAG and near(chrome().opacity, 0.9), featureState("appearance"))
    check("R5 with the numbers", has(chatSince(mark), "everything is back to its defaults: 4 settings, and 3 features turned on or off"),
        chatSince(mark))
    check("R5 the names, the role and the window's place stay", stored("consumableMacros", "healMacroName") == "My Heal"
        and stored("nameplates", "threatRole") == "Tank" and stored("settingsWindow", "windowX") == 50)
    check("R5 and what was recorded", flat(PersonalAddonPrices) .. flat(PersonalAddonRecipes) .. flat(PersonalAddonFlights) == recorded)
    local before = view().armed
    check("R5 an unknown page resets nothing", ns.SettingsWindow.ResetClick("nowhere", GetTime()) == ns.SettingsWindow.RESET.NOTHING
        and view().armed == before)
    set("consumableMacros", "healMacroName", "PA Heal")
    set("nameplates", "threatRole", "Dps")
end

-- F: the flight countdown -----------------------------------------------------------------------------------------

local TICK, FRAME = 0.2, 0.02
local KARGATH_ID, REVANTUSK_ID, REVANTUSK = 21, 76, 3
local PANEL = ns.PREVIEW_PANEL

local function box()
    return ns.FlightCountdown.Inspect()
end

local function run(seconds)
    for _ = 1, math.floor(seconds / FRAME + 0.5) do
        HARNESS.frame(FRAME)
    end
end

local function takeOff()
    HARNESS.openFlightMap()
    HARNESS.flyOver(KARGATH_ID)
    HARNESS.pickFlight(REVANTUSK)
    HARNESS.fire("PLAYER_CONTROL_LOST")
    run(0.5)
    HARNESS.flight.onTaxi = true
    run(TICK + 2 * FRAME)
end

local function land()
    HARNESS.flyOver(REVANTUSK_ID, 5, 5)
    HARNESS.flight.onTaxi = false
    run(TICK + 2 * FRAME)
end

-- How wide a box with this heading is, by the client's own measure of it.
local function widthFor(heading)
    local text = CreateFrame("Frame"):CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetText(heading)
    return min(300, max(132, ceil(text:GetStringWidth()) + 12))
end

local function kindOf(panelId)
    for _, window in ipairs(ns.Preview.Inspect().windows) do
        if window.panelId == panelId then
            return window.kind or window.standing
        end
    end
end

local SAMPLE = "Tarren Mill : Grom'gol"

local function sampleShown()
    local seen = box()
    return seen.box.shown == true and seen.placeText.text == SAMPLE and seen.timeText.text == "4:32", seen.placeText.text
end

local function flightChecks()
    HARNESS.resetPhase30()
    local breakdown, player = ns.DamageBreakdown.Frame(), PlayerFrame
    set(BREAKDOWN, "scale", 0.5)
    set(COUNTDOWN, "scale", 1.5)
    takeOff()
    local point = box().box.points[1]
    check("F1 the box has its own Size on the breakdown's corner", box().box.shown and box().box.scale == 1.5 and point[1] == "BOTTOMLEFT"
        and point[2] == breakdown and point[3] == "BOTTOMLEFT" and point[4] == 0 and point[5] == 0, box().box.scale)
    set(COUNTDOWN, "scale", 0.8)
    check("F2 a new Size applies at once in flight", box().box.scale == 0.8, box().box.scale)
    set(COUNTDOWN, "scale", 1)
    set(BREAKDOWN, "scale", 1)
    local heading, width = box().placeText.text, box().box.width
    check("F2 (the flight's own heading and width)", heading ~= SAMPLE and width == widthFor(heading) and width ~= widthFor(SAMPLE),
        format("%s %s %s", tostring(heading), tostring(width), widthFor(SAMPLE)))
    land()

    openSettings()
    open(COUNTDOWN)
    HARNESS.click(control("preview.showAll").widget)
    HARNESS.slide(control(COUNTDOWN .. ".scale").widget, 120)
    frames()
    local shown, what = sampleShown()
    check("F3 adjusting it in the preview shows its sample", shown and kindOf(PANEL.FLIGHT_COUNTDOWN) == "Shown", what)
    check("F3 as wide as its heading, at its Size, raised", box().box.width == widthFor(SAMPLE) and box().box.scale == 1.2
        and box().box.strata == ns.PREVIEW_STRATA, box().box.width)
    check("F3 and the breakdown and the threat panel stand back", kindOf(PANEL.DAMAGE_BREAKDOWN) == "Deferred"
        and kindOf(PANEL.THREAT_PANEL) == "Deferred", kindOf(PANEL.DAMAGE_BREAKDOWN))

    takeOff()
    shown, what = sampleShown()
    check("F4 a take-off leaves the sample", shown and ns.Flight.Current() ~= nil, what)
    land()
    shown, what = sampleShown()
    check("F4 and a landing", shown and ns.Flight.Current() == nil, what)
    takeOff()
    slash("preview off")
    run(TICK + FRAME)
    check("F4 the preview ends in flight: the flight, at its own width", box().box.shown and box().placeText.text == heading
        and box().box.width == width, format("%s %s", tostring(box().placeText.text), tostring(box().box.width)))
    land()
    check("F4 and the landing hides it", not box().box.shown)
    takeOff()
    slash("preview flight")
    slash("preview on")
    local sampled, widened = sampleShown(), box().box.width
    slash("preview off")
    run(TICK + FRAME)
    check("F4 a preview begun and ended in flight: the flight is measured again", sampled and widened == widthFor(SAMPLE)
        and box().placeText.text == heading and box().box.width == width, box().box.width)
    land()

    slash("off threatPanel")
    slash("off " .. BREAKDOWN)
    slash("preview on")
    point = box().box.points[1]
    shown, what = sampleShown()
    check("F5 with the other two off the sample stands in, above the player frame", shown and point[2] == player and point[3] == "TOPLEFT"
        and near(point[5] * box().box.scale, 8), what)
    slash("on threatPanel")
    slash("on " .. BREAKDOWN)
    set("threatPanel", "scale", 1)
    slash("preview threat")
    local threatFirst = kindOf(PANEL.FLIGHT_COUNTDOWN)
    slash("preview flight")
    check("F6 /pa preview flight picks it", threatFirst == "Deferred" and kindOf(PANEL.FLIGHT_COUNTDOWN) == "Shown" and sampleShown(),
        tostring(threatFirst))
    slash("off " .. COUNTDOWN)
    check("F7 turned off, its sample goes and its window says so", not box().box.shown and kindOf(PANEL.FLIGHT_COUNTDOWN) ~= "Shown"
        and has(said("preview"), "FlightCountdown  Skipped (DISABLED)"), said("preview"))
    slash("on " .. COUNTDOWN)
    slash("preview off")
    set(COUNTDOWN, "scale", 1)
end

-- K, V ------------------------------------------------------------------------------------------------------------

local function commandChecks()
    openSettings()
    open("toasts")
    local status = said("options status")
    check("K1 /pa options status gives the page, the look, the opacity, the windows and the pixel", has(status, "page=toasts")
        and has(status, "look: Bag, opacity 90%, 17 windows, one pixel is a scale of 0.5333"), status)
    slash("options reset")
    check("K2 /pa options reset centres it, on Appearance", view().page == "appearance" and view().x == 0 and view().y == 0
        and stored("settingsWindow", "lastPage") == "appearance", view().page)
    check("K3 the help names the countdown's sample", has(said("help"), "/pa preview [on|off|threat|dps|flight]"))
    check("K3 and so does the preview's usage", has(said("preview nonsense"), "dps | flight"))
end

-- The sessions ----------------------------------------------------------------------------------------------------

local function mainSession()
    paletteChecks()
    login()
    builtAtLogin = #HARNESS.descendantsOf(view().window.frame)
    opacityChecks()
    openBoxes()
    lookChecks()
    borderChecks()
    gapChecks()
    ContainerFrameCombinedBags:Hide()
    frames(2)
    slash("off questList")
    HARNESS.mouseOver = {}
    windowChecks()
    resetChecks()
    flightChecks()
    commandChecks()
end

local OLD_OPACITIES = { "damageBreakdown", "threatPanel", "upkeep", "equippedSkills" }
-- Eight settings a user changed under 1.20.1.
local KEPT = {
    { "damageBreakdown", "anchorOffsetX", 80 }, { "damageBreakdown", "maximumRows", 6 }, { "threatPanel", "panelWidth", 186 },
    { "threatPanel", "anchorOffsetY", -25 }, { "upkeep", "scale", 1.2 }, { "nameplates", "colourNeutral", "a0b0c0" },
    { "toasts", "durationSeconds", 5.5 }, { "questList", "barHeight", 3 },
}

local function upgradeSession()
    local features = { settingsWindow = { enabled = true, settings = { lastTab = "Quests", windowX = 619 } } }
    for _, featureId in ipairs(OLD_OPACITIES) do
        features[featureId] = { enabled = true, settings = { panelAlpha = 0.8 } }
    end
    for _, kept in ipairs(KEPT) do
        features[kept[1]] = features[kept[1]] or { enabled = true, settings = {} }
        features[kept[1]].settings[kept[2]] = kept[3]
    end
    PersonalAddonDB = { schemaVersion = 1, features = features }

    -- Three features more: one whose provider is missing, one that will fault, and one that is well.
    local function feature(featureId, enable)
        ns.Registry.Register(featureId, {
            enabledByDefault = true, label = featureId, settingsPage = ns.SETTINGS_PAGE.QUESTS, settingsOrder = 990,
            settings = { side = true },
            schema = { side = { kind = ns.ConfigSchema.KIND.TOGGLE, label = "Side", order = 1 } },
        }, { enable = enable, disable = function() end })
    end
    feature("zzMissing", function() return nil, "needs |cffff0000Something|r", ns.ENABLE_OUTCOME.UNAVAILABLE end)
    feature("zzFaulty", function() return true end)
    feature("zzWell", function() return true end)
    local chat = login()

    local pruned = {}
    for _, featureId in ipairs(OLD_OPACITIES) do
        pruned[#pruned + 1] = occurrences(chat, format("pruned obsolete key '%s.panelAlpha'", featureId))
    end
    pruned[#pruned + 1] = occurrences(chat, "pruned obsolete key 'settingsWindow.lastTab'")
    check("U1 the five old keys go, a line each, and nothing else", concat(pruned, " ") == "1 1 1 1 1" and occurrences(chat, "pruned") == 5,
        concat(pruned, " ") .. " of " .. occurrences(chat, "pruned"))
    local ok, failing = windowsFailing(backgroundAt(0.9))
    local worn, wearingWhat = windowsFailing(wearing(BAG))
    check("U2 the bags' look at 90%, whatever the old sliders said", ok and worn, failing .. wearingWhat)
    local lost = {}
    for _, kept in ipairs(KEPT) do
        if stored(kept[1], kept[2]) ~= kept[3] then
            lost[#lost + 1] = kept[1] .. "." .. kept[2]
        end
    end
    check("U3 the other settings and the quest list's switch are as they were", #lost == 0 and stored("settingsWindow", "windowX") == 619
        and featureState("questList") == STATE.ENABLED, concat(lost, " "))

    local fits, detail, height = listFits()
    check("W3 with three features more the window is taller, and the list fits", fits and height > 639, detail .. " " .. height)
    openSettings()
    open("zzMissing")
    check("W7 a feature that cannot run says why, its codes made harmless",
        view().pages.zzMissing.status == "Not running: needs ||cffff0000Something||r", view().pages.zzMissing.status)
    HARNESS.expectedFaults = { "the harness" }
    ns.Registry.Fault("zzFaulty", "the harness broke it")
    open("zzFaulty")
    check("W7 and one that faulted", view().pages.zzFaulty.status == "Not running: the harness broke it", view().pages.zzFaulty.status)
    open("zzWell")
    check("W7 and one that is well says nothing", view().pages.zzWell.status == "", view().pages.zzWell.status)
end

local UNEVEN = "the window borders may look uneven: "

local function plainSession()
    PersonalAddonDB = { schemaVersion = 1, features = {
        appearance = { enabled = true, settings = { bagLook = false, backgroundOpacity = 0.6 } },
    } }
    HARNESS.screenSecret = true
    local chat = login()
    local function unfitted(window)
        return window.lines.ignoresScale == nil and window.lines.scale == nil, window.lines.scale
    end
    local ok, failing, count = windowsFailing(unfitted)
    check("B7 no height: neither call is made, and the lines keep their window's scale", ok and count == WINDOW_COUNT - 1, count .. failing)
    check("B7 counted, and said once", counter("appearance", "linesUneven") > 0
        and occurrences(chat, UNEVEN .. "this client does not say how high the screen is") == 1, counter("appearance", "linesUneven"))
    ok, failing = windowsFailing(wearing(PLAIN))
    local clear, clearing = windowsFailing(backgroundAt(0.6))
    check("B10 the plain look from login, at the stored opacity", ok and clear, failing .. clearing)
    ContainerFrameCombinedBags:Show()
    frames(3)
    local buttons = ns.EquippedSkills.Inspect().roleBox.buttons
    check("B10 its lit buttons are blue", sameColour(buttons.Dps.background.colorTexture, { 0.22, 0.42, 0.80, 0.95 })
        and sameColour(buttons.Tank.background.colorTexture, { 0.12, 0.12, 0.12, 0.70 }))
    check("K1 and /pa options status says the pixel is not known", has(said("options status"), "look: Plain, opacity 60%, 16 windows, one pixel is not known"))
    HARNESS.screenSecret = false
    HARNESS.resizeScreen(3440, 1440)
    frames()
    ok, failing = windowsFailing(fittedAt(PIXEL))
    check("B7 a height that reads later: every border has both calls", ok, failing)
    for _, height in ipairs({ 0, math.huge, -1440 }) do
        local uneven = counter("appearance", "linesUneven")
        HARNESS.resizeScreen(3440, height)
        frames()
        ok, failing = windowsFailing(fittedAt(PIXEL))
        check(format("B7 a height of %s changes no border, and is counted", tostring(height)),
            ok and counter("appearance", "linesUneven") > uneven, failing)
    end
end

local function newWindow(name)
    return ns.PanelChrome.Build({ frameName = name, width = 40, height = 40, ownerKey = name, ownerLabel = "a test window" })
end

local function noApiSession()
    HARNESS.withoutBorderCalls = true
    HARNESS.refusedEvents.DISPLAY_SIZE_CHANGED = true
    local chat = login()
    local ok, failing = windowsFailing(function(window)
        return window.lines.shown and window.lines.scale == nil and sevenLines(window), window.lines.scale
    end)
    check("B8 without the two calls the lines are drawn all the same, at their window's scale", ok
        and featureState("appearance") == STATE.ENABLED, failing)
    check("B8 counted, and said once", counter("appearance", "linesUneven") > 0
        and occurrences(chat, UNEVEN .. "this client cannot fit them to the screen's pixels") == 1, counter("appearance", "linesUneven"))
    check("B8 the refused event is said once", occurrences(chat, "refused to register 'DISPLAY_SIZE_CHANGED'") == 1)

    HARNESS.withoutBorderCalls, HARNESS.borderScaleRaises = false, true
    local uneven = counter("appearance", "linesUneven")
    local window = newWindow("PersonalAddonHarnessWindow")
    check("B8 the second call raises: the first is undone, and it is counted", window.lines.ignoresScale == false
        and window.lines.scale == nil and window.lines.shown and counter("appearance", "linesUneven") == uneven + 1,
        tostring(window.lines.ignoresScale))
    HARNESS.borderScaleRaises = false
    ns.PanelChrome.FitToScreen()
    ok, failing = windowsFailing(fittedAt(PIXEL))
    HARNESS.borderScaleRaises = true
    ns.PanelChrome.FitToScreen()
    HARNESS.borderScaleRaises = false
    local kept, losing = windowsFailing(fittedAt(PIXEL))
    check("B8 and a border that fitted before keeps its fit", ok and kept, failing .. losing)
end

local SESSIONS = {
    ["phase31"] = mainSession,
    ["phase31-upgrade"] = upgradeSession,
    ["phase31-plain"] = plainSession,
    ["phase31-noapi"] = noApiSession,
}

-- The body runs under pcall, so a breakage that raises still reports the checks before it.
local bodyOk, bodyError = pcall(SESSIONS[SESSION])
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ----------------------------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(line)
    for _, needle in ipairs(HARNESS.expectedFaults) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for _, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(line) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
