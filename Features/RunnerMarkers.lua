-- Features/RunnerMarkers.lua
-- On the nameplates of the mobs fighting you, outdoors: LOW over one that is about to run, and RUNNER over one that does.
-- And for a paladin EXECUTE over the target, while Hammer of Wrath can be cast on it
-- (Architecture/20270101-Phase32.md section 8; 20270101-Phase33.md section 8).
--
-- THE GAME LIGHTS THE FIRST TWO. A mob's health is secret, so our code does not know who is low. Every mob that may run
-- has a marker all the time, and its alpha is a curve at that hidden health: 1 under a quarter, 0 above (section 3.1).
-- The same goes for RUNNER: the flee message does not say which mob of a name it is about, so each gets one, and a healthy
-- twin's stays dark (D10).
--
-- EXECUTE WE KNOW OF. The client says in the open whether the hammer can be cast on the target, and nothing else of its
-- health. It takes LOW's place, and stands beside RUNNER. Its background pulses by an animation of the client's own: no
-- script of ours runs for it.
--
-- WHO MAY RUN is Core/FightWatch.lua's: every humanoid, and any other kind once one of it has run from you (D9). Not
-- every humanoid does. On those LOW still says that the mob is nearly dead, which the user wants for Hammer of Wrath.
--
-- The markers are ours, under UIParent, and only anchored to a plate (README rule 6). They keep no record of a plate
-- and need no other feature: a marker goes by the unit token the watch read.

local ADDON_NAME, ns = ...

local FEATURE_ID = "runnerMarkers"

local pairs, ipairs, pcall, tostring, format, concat = pairs, ipairs, pcall, tostring, string.format, table.concat

local ClientRead = ns.ClientRead
local PLAIN, SHOWN = ClientRead.PLAIN, ClientRead.SHOWN
local FightWatch = ns.FightWatch

local COUNTER_NAMES = { "shown", "executesShown", "drawsRefused", "poolExhausted" }

local FONT = "GameFontHighlightSmall"
local COLOURS = ns.GAUGE_COLOURS
local TAG_HEIGHT, TAG_GAP, TAG_ALPHA = 16, 2, 0.9
-- The tags by their place in a marker: how wide each is.
local LOW, RUNNER, EXECUTE = "low", "runner", "execute"
local WIDTH = { [LOW] = 40, [RUNNER] = 52, [EXECUTE] = 60 }

-- The clients whose flee message and creature types are in English (D20).
local ENGLISH = { enUS = true, enGB = true }

local state = {
    enabled = false,
    pool = nil,
    -- By unit token: { marker, key, plate, look, tag, execute }. key is the mob's; look is the last one that wanted the
    -- marker; tag is LOW, RUNNER or nil, which its health lights, and execute whether EXECUTE is wanted.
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

local function newPlate(tag, layer, colour)
    local plate = tag:CreateTexture(nil, layer)
    plate:SetAllPoints(tag)
    plate:SetColorTexture(colour[1], colour[2], colour[3], TAG_ALPHA)
    return plate
end

-- A coloured plate with a word. A frame of its own, so that one alpha hides and shows both.
local function newTag(marker, name, word, colour)
    local tag = CreateFrame("Frame", nil, marker)
    tag:SetWidth(WIDTH[name])
    tag:SetHeight(TAG_HEIGHT)
    tag:SetPoint("BOTTOM", marker, "BOTTOM", 0, 0)
    tag:EnableMouse(false)
    newPlate(tag, "BACKGROUND", colour)
    tag.word = tag:CreateFontString(nil, "OVERLAY", FONT)
    tag.word:SetPoint("CENTER", tag, "CENTER", 0, 0)
    tag.word:SetText(word)
    return tag
end

-- A tag that the game lights by a health: shown all the time, and dark until it is lit.
local function newLitTag(marker, name, word, colour)
    local tag = newTag(marker, name, word, colour)
    tag:SetAlpha(0)
    tag:Show()
    return tag
end

-- An animation group that fades a texture out and in again for as long as it plays (premises ANIMATION-GROUP-BOUNCES and
-- ALPHA-ANIMATION). Nil on a client without them: then the texture stands still.
local function newPulse(texture)
    local made, pulse = pcall(function()
        local group = texture:CreateAnimationGroup()
        group:SetLooping("BOUNCE")
        local fade = group:CreateAnimation("Alpha")
        fade:SetFromAlpha(1)
        fade:SetToAlpha(0)
        fade:SetDuration(ns.EXECUTE_PULSE_SECONDS)
        return group
    end)
    return made and pulse or nil
end

local function newExecuteTag(marker)
    local tag = newTag(marker, EXECUTE, "EXECUTE", COLOURS.EXECUTE_BASE)
    local ink = COLOURS.EXECUTE_INK
    tag.word:SetTextColor(ink[1], ink[2], ink[3])
    tag.fill = newPlate(tag, "BORDER", COLOURS.EXECUTE)
    tag.pulse = newPulse(tag.fill)
    tag:Hide()
    return tag
end

local function newMarker()
    local marker = CreateFrame("Frame", nil, _G.UIParent)
    marker:SetFrameStrata("MEDIUM")
    marker:SetWidth(WIDTH[LOW])
    marker:SetHeight(TAG_HEIGHT)
    marker:EnableMouse(false)
    marker[LOW] = newLitTag(marker, LOW, "LOW", COLOURS.BREAK)
    marker[RUNNER] = newLitTag(marker, RUNNER, "RUNNER", COLOURS.RUN)
    marker[EXECUTE] = newExecuteTag(marker)
    -- Whether EXECUTE shows, and whether it stands beside RUNNER: what was last drawn.
    marker.executing, marker.paired = false, false
    return marker
end

-- Shows or hides EXECUTE, whose background pulses while it shows. Counted each time it comes up.
local function setExecuting(marker, executing)
    if marker.executing == executing then
        return
    end
    marker.executing = executing
    local tag = marker[EXECUTE]
    if executing then
        tag:Show()
        bump("executesShown")
    else
        tag:Hide()
    end
    if tag.pulse then
        if executing then
            tag.pulse:Play()
        else
            tag.pulse:Stop()
        end
    end
end

-- RUNNER and EXECUTE side by side, centred on the plate as one; or each in the middle.
local function setPaired(marker, paired)
    if marker.paired == paired then
        return
    end
    marker.paired = paired
    local runner, execute = marker[RUNNER], marker[EXECUTE]
    local half = (WIDTH[RUNNER] + TAG_GAP + WIDTH[EXECUTE]) / 2
    runner:ClearAllPoints()
    runner:SetPoint("BOTTOM", marker, "BOTTOM", paired and WIDTH[RUNNER] / 2 - half or 0, 0)
    execute:ClearAllPoints()
    execute:SetPoint("BOTTOM", marker, "BOTTOM", paired and half - WIDTH[EXECUTE] / 2 or 0, 0)
end

local function resetMarker(marker)
    marker:Hide()
    marker:ClearAllPoints()
    marker[LOW]:SetAlpha(0)
    marker[RUNNER]:SetAlpha(0)
    setExecuting(marker, false)
    setPaired(marker, false)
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
local function attach(mob)
    local marker = ns.FramePool.Acquire(state.pool)
    if not marker then
        bump("poolExhausted")
        return nil
    end
    local own = state.settings
    marker:SetScale(own.markerScale)
    marker:SetPoint("BOTTOM", mob.plate, "TOP", own.markerOffsetX / own.markerScale, own.markerOffsetY / own.markerScale)
    marker:Show()
    local held = { marker = marker, key = mob.key, plate = mob.plate }
    state.held[mob.token] = held
    state.heldCount = state.heldCount + 1
    bump("shown")
    return held
end

-- The marker of a mob's plate for this look: the one it has, unless that was another mob's, or a new one. Nil when every
-- marker is taken. A mob that is asked for twice, as one that runs and as the target, has one marker.
-- pre:  mob is an attacker or the fight's target, with a token, a plate and the same key for the same mob
local function claim(mob)
    local held = state.held[mob.token]
    if held and (held.key ~= mob.key or held.plate ~= mob.plate) then
        release(mob.token)
        held = nil
    end
    held = held or attach(mob)
    if held and held.look ~= state.look then
        held.look, held.tag, held.execute = state.look, nil, false
    end
    return held
end

-- Hands a mob's hidden health to a tag, or darkens it.
local function light(tag, lit, token, curve)
    if not lit then
        tag:SetAlpha(0)
        return
    end
    local outcome, detail = ClientRead.Pass(tag.SetAlpha, tag, nil, 1, _G.UnitHealthPercent, token, true, curve)
    if outcome ~= SHOWN then
        tag:SetAlpha(0)
        bump("drawsRefused")
        ns.Log.Once("runnermarkers:draw", format(
            "the client would not light a runner's marker (%s), so it stays dark", tostring(detail)))
    end
end

local function draw(token, held, curve)
    local marker, tag = held.marker, held.tag
    light(marker[LOW], tag == LOW and not held.execute, token, curve)
    light(marker[RUNNER], tag == RUNNER, token, curve)
    setPaired(marker, held.execute and tag == RUNNER)
    setExecuting(marker, held.execute)
end

-- Following the fight ----------------------------------------------------------------------------------------------

-- Brings the markers to what the fight is now.
-- post: a mob on a plate has a marker while it runs, and while it is on the player and may run; and so has the target
--       while Hammer of Wrath can be cast on it, whatever it is and whomever it fights. No other plate has one
local function onSwept(fight)
    state.look = state.look + 1
    for _, attacker in pairs(fight.mobs) do
        if attacker.token and (attacker.running or (attacker.onPlayer and attacker.mayRun)) then
            local held = claim(attacker)
            if held then
                held.tag = attacker.running and RUNNER or LOW
            end
        end
    end
    if fight.target and fight.target.castable then
        local held = claim(fight.target)
        if held then
            held.execute = true
        end
    end
    local curve = FightWatch.BreakCurve()
    for token, held in pairs(state.held) do
        if held.look == state.look then
            draw(token, held, curve)
        else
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

-- EXECUTE needs neither curves nor English, and goes with the two tags that do: it is one of this feature's.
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
    description = "LOW over a mob that is about to run, RUNNER over one that does, and EXECUTE over your target while Hammer of Wrath can finish it. The first two are for humanoids, and for other kinds once one has run from you. Outdoors, with enemy nameplates on.",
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
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true, minimum = -100, maximum = 100, step = 1,
            description = "From the middle of the nameplate.",
        },
        markerOffsetY = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Marker offset, up and down", order = 2,
            unit = ns.ConfigSchema.UNIT.PIXELS, place = true, minimum = -100, maximum = 100, step = 1,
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

    -- How many markers are on plates, lit or dark: of LOW and RUNNER only the game knows which.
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
