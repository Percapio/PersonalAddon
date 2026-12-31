-- Features/OpenAllMail.lua
-- Shows the mailbox's own Open All button on the controller, so that X finishes what it starts
-- (Architecture/20261225-Phase29.md section 5).
--
-- THE COLLECTING IS THE GAME'S. On the pad, X already is the inbox's Open All: it takes one item, and the
-- button's OnUpdate takes each one after. But with the pad's controls the game hides that button, and a
-- hidden frame runs no OnUpdate, so X stops after one item (premises MAIL-PAD-HIDES-OPEN-ALL,
-- MAIL-PAD-OPEN-ALL-BINDING and MAIL-OPEN-ALL-ON-UPDATE). This feature calls Show on the button, and
-- nothing else. It takes no mail and presses nothing.
--
-- ONLY WHILE THE INBOX IS OFF SCREEN (D12). Then no script of the button runs inside our call. On
-- screen, Hide would run Blizzard's StopOpening in our name, which writes the button's fields (premise
-- MAIL-OPEN-ALL-HIDE-STOPS).
--
-- OURS IS ONLY AS GOOD AS WHAT WE HAVE SEEN. The game hides or shows the button at each change of
-- controls, so Ours lasts from our Show to the next change, or to a disable. After that the button is
-- the game's to us, whichever way it stands.
--
-- To be retired once Blizzard fixes X (Architecture/PROJECT.md, S15).

local ADDON_NAME, ns = ...

local FEATURE_ID = "openAllMail"

local type, format, lower, tostring, ipairs, concat = type, string.format, string.lower, tostring, ipairs, table.concat

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local WorkQueue = ns.WorkQueue

-- Waiting: the inbox is on screen, or did not read, and the next close of the mailbox tries again.
local BUTTON = { UNTOUCHED = "Untouched", WAITING = "Waiting", OURS = "Ours" }

local COUNTER_NAMES = { "shows", "hides", "waits", "leftShown", "inboxUnread" }

local state = {
    enabled = false,
    button = BUTTON.UNTOUCHED,
    -- Whether it waits because a read failed, for /pa mail.
    unread = false,
    -- Whether we hear of a change of controls. Without it the button may be the game's by the time we
    -- would hide it.
    controlsFollowed = false,
    job = nil,
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- The game's button (section 5.2) -------------------------------------------------------------------

-- The inbox and its Open All button; nil for the button when this client has none we can use.
local function mailFrames()
    local inbox = _G.InboxFrame
    local button = type(inbox) == "table" and inbox.OpenAllMail or nil
    if type(button) ~= "table" or not ClientRead.Available(inbox.IsVisible) or not ClientRead.Available(button.IsShown)
            or not ClientRead.Available(button.Show) or not ClientRead.Available(button.Hide) then
        return inbox, nil
    end
    return inbox, button
end

-- Whether the inbox is on screen: the button's scripts run inside our call only then. The mailbox's
-- other tab hides the inbox with the mailbox still open.
local function readOnScreen(inbox)
    return ClientRead.Call(inbox.IsVisible, "boolean", inbox)
end

-- Shows the game's button.
-- pre:  called at enable, or from a WorkQueue step: never inside Blizzard's own hide or show
-- post: Ours already: nothing. Waiting, with nothing called, when the inbox or the button does not read
--       plain, or the inbox is on screen. Untouched when the button is shown: the game shows it, and it
--       is not ours to hide. Otherwise Ours, and Show ran once, with the button's parent off screen
local function showOpenAll()
    if state.button == BUTTON.OURS then
        return
    end
    local inbox, button = mailFrames()
    local screenKind, onScreen = readOnScreen(inbox)
    local shownKind, shown = ClientRead.Call(button.IsShown, "boolean", button)
    state.unread = screenKind ~= PLAIN or shownKind ~= PLAIN
    if state.unread then
        bump("inboxUnread")
        state.button = BUTTON.WAITING
    elseif onScreen then
        bump("waits")
        state.button = BUTTON.WAITING
    elseif shown then
        state.button = BUTTON.UNTOUCHED
    else
        button:Show()
        bump("shows")
        state.button = BUTTON.OURS
    end
end

-- Puts it back, at disable. The state is Untouched after it, whatever it did: while the feature is off
-- nothing sees what the game does to the button, so nothing about it is remembered.
-- post: Hide ran once when the button was Ours, the controls were followed and the inbox is off screen;
--       Ours otherwise, the button is left, and a line says until when
local function hideOpenAll()
    local wasOurs = state.button == BUTTON.OURS
    state.button, state.unread = BUTTON.UNTOUCHED, false
    if not wasOurs then
        return
    end
    local inbox, button = mailFrames()
    local screenKind, onScreen = readOnScreen(inbox)
    if state.controlsFollowed and screenKind == PLAIN and not onScreen then
        button:Hide()
        bump("hides")
        return
    end
    bump("leftShown")
    ns.Log.Info("the mailbox's Open All button stays until the next /reload")
end

-- Looks again a frame later. Both events arrive inside Blizzard's own work: the game's hide or show of
-- the button, before or after our handler, and the mailbox's OnHide (README rule 5). A job the queue
-- refuses leaves the button Waiting, and the next close of the mailbox tries again.
local function queueLook()
    if WorkQueue.IsLive(state.job) then
        return
    end
    state.job = WorkQueue.Start(FEATURE_ID, "open all mail", function()
        state.job = nil
        showOpenAll()
        return WorkQueue.STEP.DONE
    end)
end

local function onControlsChanged()
    state.button, state.unread = BUTTON.WAITING, false
    queueLook()
end

local function onMailClosed()
    if state.button == BUTTON.WAITING then
        queueLook()
    end
end

-- Lifecycle ----------------------------------------------------------------------------------------------

-- Neither event is needed for the button to show at login. When the client refuses one, Dispatch says
-- so once, and a change of controls, or an option turned on with the inbox on screen, waits for the
-- next /reload.
local function enable()
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local _, button = mailFrames()
    if not button then
        local reason = "this client's mailbox has no Open All button"
        ns.Log.Once("openallmail:button", "Open All Mail is off: " .. reason)
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    state.controlsFollowed = ns.Dispatch.Subscribe(FEATURE_ID, "INPUT_DEVICE_INTERFACE_TRANSITION",
        onControlsChanged) ~= nil
    ns.Dispatch.Subscribe(FEATURE_ID, "MAIL_CLOSED", onMailClosed)
    state.enabled = true
    showOpenAll()
    return true
end

-- Registry releases the subscriptions and cancels the job after this returns.
local function disable()
    state.enabled = false
    state.job = nil
    hideOpenAll()
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Open All takes every mail",
    shortLabel = "Open All mail",
    description = "On the controller, the mailbox's Open All (X) stops after one item. This shows the game's own button, which lets it finish. C.O.D. and GM mail stay. Turn it off once the game fixes it.",
    settingsPage = ns.SETTINGS_PAGE.BAGS_AND_LOOT,
    settingsOrder = 50,
    settings = {},
    schema = {},
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = function()
        return ns.CONFIG_RESULT.APPLIED
    end,
})

-- /pa mail (section 9) --------------------------------------------------------------------------------------

local function describeOff()
    local _, button = mailFrames()
    local kind, shown = ClientRead.Call(button and button.IsShown, "boolean", button)
    if kind ~= PLAIN then
        return "off: the button cannot be read"
    end
    return shown and "off: the button is shown" or "off: the button is hidden"
end

local function describeOn()
    if state.button == BUTTON.OURS then
        return "on: PersonalAddon shows the button"
    elseif state.button == BUTTON.UNTOUCHED then
        return "on: the button was shown already"
    elseif state.unread then
        return "on: the inbox could not be read; it is tried again when the mailbox closes"
    end
    return "on: waiting for the mailbox to close"
end

ns.OpenAllMail = {
    COUNTER_NAMES = COUNTER_NAMES,
    BUTTON = BUTTON,

    -- The state in one line. Unavailable, or faulted, with the reason.
    Describe = function()
        if state.enabled then
            return describeOn()
        end
        local featureState, reason = ns.Registry.State(FEATURE_ID)
        if featureState == ns.FEATURE_STATE.DISABLED then
            return describeOff()
        end
        return format("%s: %s", lower(tostring(featureState)), ns.EscapeGuard.Neutralize(tostring(reason or "no reason given")))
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
            button = state.button,
            unread = state.unread,
            controlsFollowed = state.controlsFollowed,
            looking = WorkQueue.IsLive(state.job),
            counters = state.counters,
        }
    end,
}
