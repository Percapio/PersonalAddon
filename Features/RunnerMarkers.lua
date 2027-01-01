-- Features/RunnerMarkers.lua
-- On the nameplates of the mobs fighting you, outdoors: LOW over one that is about to run, and RUN over one that does
-- (Architecture/20270101-Phase32.md section 8).
--
-- THE GAME LIGHTS BOTH. A mob's health is secret, so our code does not know who is low. Every mob that may run has a
-- marker all the time, and its alpha is a curve at that hidden health: 1 under a quarter, 0 above (section 3.1). The
-- same goes for RUN: the flee message does not say which mob of a name it is about, so each gets one, and a healthy
-- twin's stays dark (D10).
--
-- WHO MAY RUN is Core/FightWatch.lua's: every humanoid, and any other kind once one of it has run from you (D9). Not
-- every humanoid does. On those LOW still says that the mob is nearly dead, which the user wants for Hammer of Wrath.
--
-- The markers are ours, under UIParent, and only anchored to a plate (README rule 6). They keep no record of a plate
-- and need no other feature: a marker goes by the unit token the watch read.

local ADDON_NAME, ns = ...

local FEATURE_ID = "runnerMarkers"

local pairs, ipairs, tostring, format, concat = pairs, ipairs, tostring, string.format, table.concat

local ClientRead = ns.ClientRead
local PLAIN, SHOWN = ClientRead.PLAIN, ClientRead.SHOWN
local FightWatch = ns.FightWatch

local COUNTER_NAMES = { "shown", "drawsRefused", "poolExhausted" }

local FONT = "GameFontHighlightSmall"
local MARKER_WIDTH, MARKER_HEIGHT, PLATE_ALPHA = 40, 16, 0.9

-- The clients whose flee message and creature types are in English (D20).
local ENGLISH = { enUS = true, enGB = true }

local state = {
    enabled = false,
    pool = nil,
    -- By unit token: { marker, key, plate, look }. key is the mob's; look is the last one that wanted the marker.
    held = {},
    heldCount = 0,
    look = 0,
    settings = { markerOffsetX = 0, markerOffsetY = 2, markerScale = 1 },
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- The markers ---------------------------------------------------------------------------------------------------

-- A coloured plate with a word. A frame of its own, so that one alpha hides and shows both.
local function newTag(marker, word, colour)
    local tag = CreateFrame("Frame", nil, marker)
    tag:SetAllPoints(marker)
    tag:EnableMouse(false)
    local plate = tag:CreateTexture(nil, "BACKGROUND")
    plate:SetAllPoints(tag)
    plate:SetColorTexture(colour[1], colour[2], colour[3], PLATE_ALPHA)
    local label = tag:CreateFontString(nil, "OVERLAY", FONT)
    label:SetPoint("CENTER", tag, "CENTER", 0, 0)
    label:SetText(word)
    tag:SetAlpha(0)
    tag:Show()
    return tag
end

local function newMarker()
    local marker = CreateFrame("Frame", nil, _G.UIParent)
    marker:SetFrameStrata("MEDIUM")
    marker:SetWidth(MARKER_WIDTH)
    marker:SetHeight(MARKER_HEIGHT)
    marker:EnableMouse(false)
    marker.low = newTag(marker, "LOW", ns.GAUGE_COLOURS.BREAK)
    marker.run = newTag(marker, "RUN", ns.GAUGE_COLOURS.ENG)
    return marker
end

local function resetMarker(marker)
    marker:Hide()
    marker:ClearAllPoints()
    marker.low:SetAlpha(0)
    marker.run:SetAlpha(0)
end

-- Made once, at enable: a fight makes no frame.
local function ensurePool()
    if state.pool then
        return
    end
    state.pool = ns.FramePool.Create({
        poolName = "runnerMarkers",
        capacity = ns.RUNNER_MARKER_CAPACITY,
        dropPolicy = ns.DROP_POLICY.SURFACE_AND_FAIL,
        factory = newMarker,
        reset = resetMarker,
    })
    ns.FramePool.Prewarm(state.pool)
end

local function release(token)
    local held = state.held[token]
    if held then
        state.held[token] = nil
        state.heldCount = state.heldCount - 1
        ns.FramePool.Release(state.pool, held.marker)
    end
end

local function releaseAll()
    for token in pairs(state.held) do
        release(token)
    end
end

-- A marker over the middle of a mob's plate, in screen units at any size; nil when every marker is taken.
local function attach(attacker)
    local marker = ns.FramePool.Acquire(state.pool)
    if not marker then
        bump("poolExhausted")
        return nil
    end
    local own = state.settings
    marker:SetScale(own.markerScale)
    marker:SetPoint("BOTTOM", attacker.plate, "TOP", own.markerOffsetX / own.markerScale,
        own.markerOffsetY / own.markerScale)
    marker:Show()
    local held = { marker = marker, key = attacker.key, plate = attacker.plate }
    state.held[attacker.token] = held
    state.heldCount = state.heldCount + 1
    bump("shown")
    return held
end

-- Hands a mob's hidden health to the tag that is meant, and darkens the other.
local function light(marker, attacker, curve)
    local lit, dark = marker.low, marker.run
    if attacker.running then
        lit, dark = dark, lit
    end
    dark:SetAlpha(0)
    local outcome, detail = ClientRead.Pass(lit.SetAlpha, lit, nil, 1, _G.UnitHealthPercent, attacker.token, true, curve)
    if outcome ~= SHOWN then
        lit:SetAlpha(0)
        bump("drawsRefused")
        ns.Log.Once("runnermarkers:draw", format(
            "the client would not light a runner's marker (%s), so it stays dark", tostring(detail)))
    end
end

-- Following the fight ----------------------------------------------------------------------------------------------

-- Brings the markers to what the fight is now.
-- post: a mob on a plate has a marker while it runs, and while it is on the player and may run. No other plate has one
local function onSwept(fight)
    local curve = FightWatch.BreakCurve()
    state.look = state.look + 1
    for _, attacker in pairs(fight.mobs) do
        if attacker.token and (attacker.running or (attacker.onPlayer and attacker.mayRun)) then
            local held = state.held[attacker.token]
            if held and (held.key ~= attacker.key or held.plate ~= attacker.plate) then
                release(attacker.token)
                held = nil
            end
            held = held or attach(attacker)
            if held then
                held.look = state.look
                light(held.marker, attacker, curve)
            end
        end
    end
    for token, held in pairs(state.held) do
        if held.look ~= state.look then
            release(token)
        end
    end
end

-- Lifecycle ----------------------------------------------------------------------------------------------------------

local function readSettings(config)
    for key in pairs(state.settings) do
        state.settings[key] = config.settings[key]
    end
end

local function unavailable(reason)
    ns.Log.Once("runnermarkers:off", "the runner markers are off: " .. reason)
    return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
end

local function enable(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    readSettings(config)
    if not FightWatch.BreakCurve() or not ClientRead.Available(_G.UnitHealthPercent) then
        return unavailable("this client cannot draw from a mob's health")
    end
    local localeKind, locale = ClientRead.Call(_G.GetLocale, "string")
    if localeKind == PLAIN and not ENGLISH[locale] then
        return unavailable("the game's flee message is read in English")
    end
    ensurePool()
    local following, reason = FightWatch.Follow(FEATURE_ID, { swept = onSwept, ended = releaseAll, plateGone = release })
    if not following then
        return unavailable(reason)
    end
    state.enabled = true
    return true
end

-- Also after an enable that failed, which may have made no marker.
local function disable()
    state.enabled = false
    FightWatch.Release(FEATURE_ID)
    if state.pool then
        releaseAll()
    end
end

-- The next look places the markers anew.
local function onConfigChanged(config)
    readSettings(config)
    releaseAll()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Runner markers on nameplates",
    shortLabel = "Runner markers",
    description = "LOW over a mob that is about to run, and RUN over one that does. For humanoids, and for other kinds once one has run from you. Outdoors, with enemy nameplates on.",
    settingsPage = ns.SETTINGS_PAGE.NAMEPLATES,
    settingsOrder = 30,
    settings = {
        markerOffsetX = 0,
        markerOffsetY = 2,
        markerScale = 1,
    },
    schema = {
        markerOffsetX = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Marker offset, left and right", order = 1,
            unit = ns.ConfigSchema.UNIT.PIXELS, minimum = -100, maximum = 100, step = 1,
            description = "From the middle of the nameplate.",
        },
        markerOffsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Marker offset, up and down", order = 2,
            unit = ns.ConfigSchema.UNIT.PIXELS, minimum = -100, maximum = 100, step = 1,
            description = "From the top of the nameplate.",
        },
        markerScale = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Marker size", order = 3,
            unit = ns.ConfigSchema.UNIT.FRACTION, minimum = 0.5, maximum = 2, step = 0.05,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

ns.RunnerMarkers = {
    COUNTER_NAMES = COUNTER_NAMES,

    -- How many markers are on plates, lit or dark: only the game knows which.
    Count = function()
        return state.heldCount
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
            held = state.held,
            heldCount = state.heldCount,
            pool = state.pool,
            settings = state.settings,
            counters = state.counters,
        }
    end,
}
