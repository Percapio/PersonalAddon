-- Features/Appearance.lua
-- Phase 31 (Architecture/20261230-Phase31.md section 6): how this addon's windows look, and how solid their backgrounds
-- are. One look and one opacity for all of them (decisions D4 and D9).
--
-- First among the features in the load order, so at login its choice stands before any window is built. While it is off,
-- the windows have the look and the opacity they had before this phase (decision D19). A fault disables a feature, so a
-- fault here ends there too.
--
-- The settings window's list has no box for it (switchless): /pa off appearance is the way.

local ADDON_NAME, ns = ...

local FEATURE_ID = "appearance"

local STEP = ns.WorkQueue.STEP

local state = { counters = nil, fitJob = nil }

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

local function wear(config)
    local settings = config.settings
    ns.PanelChrome.UseLook(settings.bagLook and ns.LOOK.BAG or ns.LOOK.PLAIN)
    ns.PanelChrome.SetOpacity(settings.backgroundOpacity)
end

local function fitStep()
    state.fitJob = nil
    ns.PanelChrome.FitToScreen()
    bump("refits")
    return STEP.DONE
end

-- It runs inside whatever changed the screen, Blizzard's own settings among it, so it only queues (README rule 9). One
-- job however many events a frame brings.
local function onDisplaySizeChanged()
    if ns.WorkQueue.IsLive(state.fitJob) then
        return
    end
    local job, refusal = ns.WorkQueue.Start(FEATURE_ID, "window borders", fitStep)
    state.fitJob = job
    if not job then
        bump("refitsRefused")
        ns.Log.Once("appearance:queue", "the window borders could not follow the screen's new size ("
            .. tostring(refusal) .. "); they may look uneven until /reload")
    end
end

local function enable(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    wear(config)
    -- The screen may have changed while this was off, and nothing followed it then (audit finding 1).
    ns.PanelChrome.FitToScreen()
    -- A client that refuses the event has said so once, in Dispatch: the borders keep their size until /reload.
    ns.Dispatch.Subscribe(FEATURE_ID, "DISPLAY_SIZE_CHANGED", onDisplaySizeChanged)
    return true
end

-- Registry drops the subscription and a queued job after this.
local function disable()
    state.fitJob = nil
    ns.PanelChrome.UseLook(ns.LOOK.PLAIN)
    ns.PanelChrome.SetOpacity(ns.PLAIN_OPACITY)
end

local KIND, UNIT = ns.ConfigSchema.KIND, ns.ConfigSchema.UNIT

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    switchless = true,
    label = "Appearance",
    description = "The colours, borders and backgrounds of PersonalAddon's windows.",
    settingsPage = ns.SETTINGS_PAGE.GENERAL,
    settingsOrder = 5,
    settings = {
        bagLook = true,
        backgroundOpacity = 0.9,
    },
    schema = {
        bagLook = {
            kind = KIND.TOGGLE, label = "Use the bag's colours", order = 1,
            description = "Bronze borders on charcoal, as the game draws its bags."
                .. " Off: grey borders on black, as before.",
        },
        backgroundOpacity = {
            kind = KIND.NUMBER, label = "Background opacity", order = 2, unit = UNIT.FRACTION,
            description = "Every window's background. Borders and text stay solid. The quest list has its own.",
            minimum = 0.1, maximum = 1, step = 0.05,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = function(config)
        wear(config)
        return ns.CONFIG_RESULT.APPLIED
    end,
})
