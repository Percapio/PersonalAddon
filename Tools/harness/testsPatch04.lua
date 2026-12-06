-- Patch 04 offline checks (Architecture/20261205-Patch04.md section 11.1).
-- Session: "patch04", with a saved settingsPanel config seeded before login.
-- Check names follow the design's groups: X nothing in Blizzard's Settings; C the checks of
-- kept contracts carried over from the deleted tests12.lua (revision 2, audit finding 6).

local ns = HARNESS_NS
local format = string.format
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function slash(text)
    SlashCmdList.PERSONALADDON_DEBUG(text)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return table.concat(lines, "\n")
end

local function occurrences(text, needle)
    local count, from = 0, 1
    while true do
        local at = text:find(needle, from, true)
        if not at then
            return count
        end
        count, from = count + 1, at + #needle
    end
end

local function entries(list)
    local count = 0
    for _ in pairs(list or {}) do
        count = count + 1
    end
    return count
end

-- Before login ----------------------------------------------------------------------------------

-- The config 1.13.0 saved for the settings pages, which no feature claims any more.
PersonalAddonDB = { schemaVersion = 1, features = {
    settingsPanel = { enabled = true, settings = {} },
} }

-- C2: a public feature that names no page and no order.
ns.Registry.Register("patch04Unplaced", {
    enabledByDefault = false,
    label = "Unplaced test feature",
    settings = {},
    schema = {},
}, {
    enable = function() return true end,
    disable = function() end,
    onConfigChanged = function() return ns.CONFIG_RESULT.APPLIED end,
})

local bootMark = #HARNESS.chat
HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()
HARNESS.frame()
HARNESS.frame()
local bootChat = chatSince(bootMark)

-- V ----------------------------------------------------------------------------------------------

-- V1 moved to tests24.lua when Phase 24 bumped the version.

-- X: nothing in Blizzard's Settings --------------------------------------------------------------

check("X1 nothing registered in Blizzard's Settings",
    entries(HARNESS.settingsCategories) == 0 and entries(HARNESS.addOnCategories) == 0
    and entries(HARNESS.settingsPages) == 0 and entries(HARNESS.settingsControls) == 0
    and next(HARNESS.settingsByVariable or {}) == nil,
    format("categories=%d addOn=%d pages=%d controls=%d",
        entries(HARNESS.settingsCategories), entries(HARNESS.addOnCategories),
        entries(HARNESS.settingsPages), entries(HARNESS.settingsControls)))

check("X2 the saved panel config is pruned with one line",
    occurrences(bootChat, "pruned stored config for unknown feature 'settingsPanel'") == 1
    and PersonalAddonDB.features.settingsPanel == nil, bootChat)

local mark = #HARNESS.chat
slash("panel")
local panelReply = chatSince(mark)
check("X3 /pa panel is unknown", panelReply:find("unknown command: panel", 1, true) ~= nil, panelReply)

mark = #HARNESS.chat
slash("help")
local help = chatSince(mark)
check("X4 the help lists no /pa panel",
    help:find("/pa panel", 1, true) == nil and help:find("/pa set", 1, true) ~= nil, help)

mark = #HARNESS.chat
slash("set itemAdvice auctionMargin 0.1")
local setReply = chatSince(mark)
check("X5 /pa set still applies live",
    ns.ConfigStore.Get("itemAdvice", "auctionMargin") == 0.1
    and ns.Registry.NotifyConfigChanged("itemAdvice", "auctionMargin") == ns.CONFIG_RESULT.APPLIED
    and setReply:find("after a reload", 1, true) == nil,
    setReply)
slash("set itemAdvice auctionMargin 0")

-- C: kept contracts, carried over from tests12.lua ------------------------------------------------

-- C1, was A14: declared order first, then the rest by name.
ns.ConfigSchema.Declare("patch04Schema", {
    b = { kind = ns.ConfigSchema.KIND.TOGGLE },
    a = { kind = ns.ConfigSchema.KIND.TOGGLE },
    z = { kind = ns.ConfigSchema.KIND.TOGGLE, order = 2 },
    y = { kind = ns.ConfigSchema.KIND.TOGGLE, order = 1 },
})
local keyOrder = table.concat(ns.ConfigSchema.CuratedKeysInOrder("patch04Schema"), ",")
check("C1 curated keys: declared order first, then by name", keyOrder == "y,z,a,b", keyOrder)

-- C2, was A2's unplaced placement.
local page, position = ns.Registry.PlacementOf("patch04Unplaced")
check("C2 a feature naming no page goes on General, after every placed one",
    page == ns.SETTINGS_PAGE.GENERAL and type(position) == "number" and position > ns.SETTINGS_UNPLACED_ORDER,
    tostring(page) .. " " .. tostring(position))

-- C3, C4, was A8: the scale divides the offsets, which stay screen pixels.
slash("set threatPanel scale 2")
HARNESS.frame()
local threatFrame = _G.PersonalAddonThreatPanel
local _, _, _, threatX, threatY = threatFrame:GetPoint(1)
check("C3 the threat panel's scale divides its offsets",
    threatFrame.scale == 2 and threatX == 0 and threatY == 4,
    format("scale %s, offsets %s,%s", tostring(threatFrame.scale), tostring(threatX), tostring(threatY)))
slash("set threatPanel scale 1")
HARNESS.frame()

slash("set damageBreakdown scale 0.5")
HARNESS.frame()
local breakdownFrame = _G.PersonalAddonDamageBreakdown
local _, _, _, breakdownX, breakdownY = breakdownFrame:GetPoint(1)
check("C4 the damage breakdown's scale divides its offsets",
    breakdownFrame.scale == 0.5 and breakdownX == 0 and breakdownY == 16,
    format("scale %s, offsets %s,%s", tostring(breakdownFrame.scale), tostring(breakdownX), tostring(breakdownY)))
slash("set damageBreakdown scale 1")
HARNESS.frame()

-- C5, was A9: the threat panel's horizontal offset stops at 1200.
slash("set threatPanel anchorOffsetX 1200")
local acceptedOffset = ns.ConfigStore.Get("threatPanel", "anchorOffsetX")
mark = #HARNESS.chat
slash("set threatPanel anchorOffsetX 1201")
local boundReply = chatSince(mark)
check("C5 the threat panel's horizontal offset stops at 1200",
    acceptedOffset == 1200 and boundReply:find("must be at most 1200", 1, true) ~= nil
    and ns.ConfigStore.Get("threatPanel", "anchorOffsetX") == 1200,
    format("%s; %s", tostring(acceptedOffset), boundReply))
slash("set threatPanel anchorOffsetX 0")

-- Report ---------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(index)
    for _, needle in ipairs(HARNESS.expectedFaults or {}) do
        local line, nextLine = HARNESS.chat[index], HARNESS.chat[index + 1] or ""
        if line:find(needle, 1, true) or nextLine:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for index, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(index) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
