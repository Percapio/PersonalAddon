-- Features/FlightCamera.lua
-- On a flight, with the controller: the view turns after the mount, slowly (Architecture/20261226-
-- Phase30.md section 7, 20261226-Patch07.md section 7).
--
-- WHAT IT ADDS. On the pad the game keeps the view pointing one way while the mount turns under it. This adds
-- the mount's turns to the view, and nothing else: an addon can read which way the mount faces, and never
-- where the camera points (section 3.3). So the view keeps the angle it had when the flight was picked.
--
-- THE PLAYER GOES FIRST. While the right stick is off centre, or the left one is pressed (half of the game's
-- Center Camera), nothing is turned and what was still to come is dropped. The view that is left when they
-- let go is the one it keeps from then on (D11, D12).
--
-- THE CONTROLS TURN WITH THE VIEW. The game's MoveView functions turn both, as the right stick does.
-- FlipCameraYaw turns the view alone and leaves the stick's directions behind, which is how the game looks back
-- over the shoulder: with it, the controls were turned round after every landing (Patch 07 section 2.1).
--
-- A TURN GOES ON UNTIL IT IS STOPPED. The game does the turning, at the speed it was last given; each frame counts
-- what it has turned and gives it a new one. So every way out stops it: landing, a rest, a disable, a fault,
-- leaving the world. Enabling stops whatever a UI load before may have left.
--
-- The game's own Follow Camera is a client setting, and an addon that writes one runs Blizzard's settings code in
-- its own name (section 3.4). The first call of each function in a UI load runs inside a CallWindow: an event
-- delivered inside it stands the camera down until /reload (D18; README rule 9).
--
-- Degrees count to the left, as the client's do. The defaults are the user's (Architecture/PROJECT.md, S16).

local ADDON_NAME, ns = ...

local FEATURE_ID = "flightCamera"

local type, pcall, tonumber, tostring, pairs, ipairs = type, pcall, tonumber, tostring, pairs, ipairs
local abs, deg, floor, max, min = math.abs, math.deg, math.floor, math.max, math.min
local format, lower, concat = string.format, string.lower, table.concat

local ClientRead = ns.ClientRead
local PLAIN, WITHHELD = ClientRead.PLAIN, ClientRead.WITHHELD

local ROLE = {
    TURNING = "Turning",
    KEYBOARD = "Keyboard",
    GAME_FOLLOWS = "GameFollows",
    UNREAD = "Unread",
    STOOD_DOWN = "StoodDown",
}

-- Blizzard's names for the pad's camera stick and the left stick's press (premises PAD-STICK-READ and
-- PAD-LEFT-STICK-PRESS), and for the three client settings that are read here and never written (premises
-- PAD-CAMERA-SPEED-CVAR, CAMERA-YAW-SPEED-CVAR and PAD-FOLLOW-CAMERA-CVAR).
local CAMERA_STICK = "Camera"
local LEFT_STICK_PRESS = "PADLSTICK"
local STICK_SPEED_SETTING = "GamePadCameraYawSpeed"
local VIEW_SPEED_SETTING = "cameraYawMoveSpeed"
local FOLLOW_SETTING = "GamepadCameraFollowOnStick"

-- The game's functions, by the side the view turns to. They are named for the way the camera goes round the
-- character, so the view turns the other way (Patch 07, Appendix A.2).
local TURN = {
    LEFT = { start = "MoveViewRightStart", stop = "MoveViewRightStop" },
    RIGHT = { start = "MoveViewLeftStart", stop = "MoveViewLeftStop" },
}

local REFUSED = "the game refused to turn the view"

local COUNTER_NAMES = {
    "flights", "facingUnread", "stickUnread", "speedUnread", "roleUnread", "turnRefused", "eventsInside",
}

-- heading: the mount's, last frame. pickedHeading: at the pick, until the first heading that reads. behind:
-- how far the view still has to turn. rate: how fast the game is turning it, in degrees a second.
local function newFollow(pickedHeading)
    return { heading = nil, pickedHeading = pickedHeading, behind = 0, rate = 0, catchingUp = false }
end

local state = {
    enabled = false,
    -- One bare frame, made once, whose OnUpdate runs in flight.
    driver = nil,
    flying = false,
    follow = newFollow(nil),
    role = ROLE.TURNING,
    playerMoves = false,
    sincePoll = 0,
    -- The most the view turns in a second, and how far the game turns it in one at a speed of 1.
    fastest = 0,
    viewSpeed = 0,
    -- The side the game is turning the view to, or nil.
    turning = nil,
    -- Where the camera stick and the left stick's press are in the pad's state. Looked up once a flight, or
    -- until the stick is found: a controller can wake after take-off.
    stickIndex = nil,
    pressIndex = nil,
    -- The functions that have run inside a window with nothing delivered, by name.
    proven = {},
    -- Why the camera stood down, for the rest of the UI load.
    standDownReason = nil,
    -- The counters that count once a UI load.
    counted = {},
    counters = {},
    settings = { speed = 0.2, ignoreTurns = 15 },
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

local function countOnce(name)
    if not state.counted[name] then
        state.counted[name] = true
        bump(name)
    end
end

-- An angle as the short way round: above -180 and up to 180.
local function shortWay(degrees)
    degrees = degrees % 360
    return degrees > 180 and degrees - 360 or degrees
end

-- Speed and role (section 7.4) ------------------------------------------------------------------------------

-- A client setting's number, or nil when it does not read as one above 0.
local function settingNumber(name)
    local settings = _G.C_CVar
    local kind, text = ClientRead.Call(type(settings) == "table" and settings.GetCVar or nil, "string", name)
    local value = kind == PLAIN and tonumber(text) or nil
    return value and value > 0 and value or nil
end

-- The share the player chose of the right stick's full speed, and the view's speed, which the game multiplies
-- the one it is given by. One of the client's two settings that does not read counts as the test flight's, and the
-- other one stands: by the wrong speed for the view the camera would miscount every turn.
local function readSpeeds()
    local stick, view = settingNumber(STICK_SPEED_SETTING), settingNumber(VIEW_SPEED_SETTING)
    if not stick or not view then
        countOnce("speedUnread")
    end
    state.viewSpeed = view or ns.FLIGHT_CAMERA_FULL_STICK
    state.fastest = state.settings.speed * (stick or 1) * state.viewSpeed
end

-- What the camera does now. An option nobody could read is not one that is off (README rule 10): the game may
-- be turning the view itself, so the camera rests.
local function viewRole()
    if state.standDownReason then
        return ROLE.STOOD_DOWN
    end
    local styles = _G.C_InputInterfaceStyle
    local settings = _G.C_CVar
    local types = _G.Enum and _G.Enum.InputDeviceInterfaceType
    local styleKind, style = ClientRead.Call(type(styles) == "table" and styles.GetCurrentStyle or nil, "number")
    local controllerKind, controller = ClientRead.Field(types, "Gamepad", "number")
    if styleKind ~= PLAIN or controllerKind ~= PLAIN then
        countOnce("roleUnread")
        return ROLE.UNREAD
    elseif style ~= controller then
        return ROLE.KEYBOARD
    end
    local followKind, follows = ClientRead.Call(type(settings) == "table" and settings.GetCVarBool or nil, "boolean",
        FOLLOW_SETTING)
    if followKind == WITHHELD then
        countOnce("roleUnread")
        return ROLE.UNREAD
    end
    return followKind == PLAIN and follows and ROLE.GAME_FOLLOWS or ROLE.TURNING
end

-- When the player moves the view (section 7.3) --------------------------------------------------------------

-- One above the index the client names each by (premise PAD-STICK-READ).
local function lookUpPad(pad, padState)
    local countKind, count = ClientRead.Field(padState, "stickCount", "number")
    for index = 1, countKind == PLAIN and count or 0 do
        local nameKind, name = ClientRead.Call(pad.StickIndexToConfigName, "string", index - 1)
        if nameKind == PLAIN and name == CAMERA_STICK then
            state.stickIndex = index
            break
        end
    end
    local pressKind, press = ClientRead.Call(pad.ButtonBindingToIndex, "number", LEFT_STICK_PRESS)
    state.pressIndex = pressKind == PLAIN and press + 1 or nil
end

-- Whether the camera stick is off centre, or the left stick pressed.
-- post: false, stickUnread, when the pad's state or the stick does not read: the view is followed, as in the
--       test flight, and a turn still to come when the player looks around is finished after
local function playerMovesView()
    local pad = _G.C_GamePad
    local stateKind, padState = ClientRead.Call(type(pad) == "table" and pad.GetDeviceMappedState or nil, "table")
    if stateKind ~= PLAIN then
        countOnce("stickUnread")
        return false
    end
    if not state.stickIndex then
        lookUpPad(pad, padState)
    end
    local _, sticks = ClientRead.Field(padState, "sticks", "table")
    local _, stick = ClientRead.Field(sticks, state.stickIndex or 0, "table")
    local lengthKind, length = ClientRead.Field(stick, "len", "number")
    if lengthKind ~= PLAIN then
        countOnce("stickUnread")
    elseif length ~= 0 then
        return true
    end
    local _, buttons = ClientRead.Field(padState, "buttons", "table")
    local pressKind, pressed = ClientRead.Field(buttons, state.pressIndex or 0, "boolean")
    return pressKind == PLAIN and pressed
end

-- The pad matters only while the camera would turn the view.
local function pollPlayer()
    state.role = viewRole()
    state.playerMoves = state.role == ROLE.TURNING and playerMovesView()
end

-- Turning the view (sections 7.2 and 7.5) -------------------------------------------------------------------

-- How fast to turn from this frame on. Changes follow and nothing else.
-- post: turned is added to what is behind, the short way round, so a heading that crosses north from 359 to 1
--       counts as a turn of 2 degrees. Catching up starts past the turns the player ignores, and ends within
--       FLIGHT_CAMERA_SETTLED_DEGREES. The rate wanted closes the gap over FLIGHT_CAMERA_CATCH_UP_SECONDS, and
--       the rate moves towards it by at most fastest over FLIGHT_CAMERA_RAMP_SECONDS. It is held to fastest
--       again after that, so that a lowered setting counts at once: slowing down is itself held to the new,
--       slower ramp
local function nextRate(follow, turned, frame, ignoreTurns, fastest)
    local settled = ns.FLIGHT_CAMERA_SETTLED_DEGREES
    follow.behind = shortWay(follow.behind + turned)
    if follow.catchingUp then
        follow.catchingUp = abs(follow.behind) > settled
    else
        follow.catchingUp = abs(follow.behind) > max(ignoreTurns, settled)
    end
    local wanted = 0
    if follow.catchingUp then
        wanted = max(-fastest, min(fastest, follow.behind / ns.FLIGHT_CAMERA_CATCH_UP_SECONDS))
    end
    local change = fastest / ns.FLIGHT_CAMERA_RAMP_SECONDS * frame
    local rate = follow.rate + max(-change, min(change, wanted - follow.rate))
    return max(-fastest, min(fastest, rate))
end

local standDown

-- Nothing turns the view any more. Called on every way out, so it asks for no proof and raises nothing.
-- post: a stop that raises stands the camera down: a turn that cannot be stopped is not to be started again
local function stopTurning()
    local turning = state.turning
    state.turning, state.follow.rate = nil, 0
    if turning and not pcall(_G[turning.stop]) then
        standDown("turnRefused", REFUSED)
    end
end

-- Nothing is behind and nothing turns: the view is where it belongs.
local function rest()
    stopTurning()
    state.follow.behind, state.follow.catchingUp = 0, false
end

local function stopFrames()
    if state.driver then
        state.driver:SetScript("OnUpdate", nil)
    end
end

-- For the rest of the UI load, from this frame on. Once: a stop that raises on the way is counted, and no more.
function standDown(counterName, reason)
    bump(counterName)
    if state.standDownReason then
        return
    end
    state.standDownReason = reason
    state.role = ROLE.STOOD_DOWN
    rest()
    stopFrames()
    ns.Log.OnceError("flightcamera:standdown", "the flight camera stands down until /reload: " .. reason)
end

-- One call of the game's, the first of each function in a UI load inside a window.
-- post: true; or false, and the camera has stood down, when it raised or an event arrived inside it
local function callGame(name, speed)
    local ok, inside = nil, nil
    if state.proven[name] then
        ok = pcall(_G[name], speed)
    else
        inside, ok = ns.CallWindow.Capture(function()
            _G[name](speed)
        end)
    end
    if not ok then
        standDown("turnRefused", REFUSED)
        return false
    elseif inside and #inside > 0 then
        standDown("eventsInside", format("the game answered inside the call (%s)",
            ns.EscapeGuard.Neutralize(concat(inside, ", "))))
        return false
    end
    state.proven[name] = true
    return true
end

-- Has the game turn the view at so many degrees a second from now on, to the left when positive.
-- post: follow.rate is what the game was told, or 0 once the camera has stood down
local function turnAt(rate)
    local side = rate > 0 and TURN.LEFT or rate < 0 and TURN.RIGHT or nil
    if state.turning ~= side then
        stopTurning()
    end
    if side then
        -- Before the call, so that standing down inside it stops this side.
        state.turning = side
        if callGame(side.start, abs(rate) / state.viewSpeed) then
            state.follow.rate = rate
        end
    end
end

-- Follows the mount for one frame. The game has turned the view for all of a long one; the speed changes by a
-- short one's worth.
local function onFrame(elapsed)
    local follow, frame = state.follow, min(elapsed, ns.FLIGHT_CAMERA_LONGEST_FRAME_SECONDS)
    follow.behind = follow.behind - follow.rate * elapsed

    -- The first heading that reads is compared with the one at the pick: the mount leaves facing along its
    -- path, and that is the first turn the view follows. One that does not read adds nothing: what was still to
    -- come is finished, since the game would go on turning.
    local kind, facing = ClientRead.Call(_G.GetPlayerFacing, "number")
    local turned = 0
    if kind == PLAIN then
        local heading = deg(facing)
        turned = heading - (follow.heading or follow.pickedHeading or heading)
        follow.heading, follow.pickedHeading = heading, nil
    else
        countOnce("facingUnread")
    end

    state.sincePoll = state.sincePoll + frame
    if state.sincePoll >= ns.FLIGHT_CAMERA_PAD_POLL_SECONDS then
        state.sincePoll = 0
        pollPlayer()
    end
    if state.role ~= ROLE.TURNING or state.playerMoves then
        rest()
        return
    end
    turnAt(nextRate(follow, turned, frame, state.settings.ignoreTurns, state.fastest))
end

local function runFrame(_, elapsed)
    local ok, err = ns.Isolation.Call(onFrame, elapsed)
    if not ok then
        ns.Registry.Fault(FEATURE_ID, "raised turning the view", err)
    end
end

-- The flight --------------------------------------------------------------------------------------------------

local function stopFlying()
    state.flying = false
    stopFrames()
    stopTurning()
    state.follow = newFollow(nil)
end

-- post: the frame's script runs, unless the camera has stood down. The heading at the pick counts at a take-off
--       alone: turned on in flight, or on a flight resumed after a /reload, the camera leaves the view where
--       it is (D11)
local function onTookOff(flight, justNow)
    state.flying = true
    bump("flights")
    stopTurning()
    state.follow = newFollow(justNow and flight.facingAtPick and deg(flight.facingAtPick) or nil)
    readSpeeds()
    state.stickIndex, state.pressIndex = nil, nil
    state.sincePoll = 0
    pollPlayer()
    if state.role ~= ROLE.STOOD_DOWN then
        state.driver:SetScript("OnUpdate", runFrame)
    end
end

-- Lifecycle ----------------------------------------------------------------------------------------------------

local function readSettings(config)
    local settings = config and config.settings or {}
    state.settings.speed = settings.speed or state.settings.speed
    state.settings.ignoreTurns = settings.ignoreTurns or state.settings.ignoreTurns
end

-- Whether this client has all it takes to turn the view, both ways, and to stop.
local function canTurn()
    for _, side in pairs(TURN) do
        if not ClientRead.Available(_G[side.start]) or not ClientRead.Available(_G[side.stop]) then
            return false
        end
    end
    return ClientRead.Available(_G.GetPlayerFacing)
end

-- The frame has no parent, so it goes on while the player hides the interface (Phase 30's test 5), and it is
-- never hidden: a hidden frame runs no OnUpdate. Both turns are stopped first, the second also when the first stands
-- the camera down: a UI load that ended in the middle of one may have left it going. The two stops are proven by it.
local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local following, reason
    if canTurn() then
        for _, side in ipairs({ TURN.LEFT, TURN.RIGHT }) do
            if state.standDownReason then
                pcall(_G[side.stop])
            else
                callGame(side.stop)
            end
        end
        ns.Dispatch.Subscribe(FEATURE_ID, "PLAYER_LEAVING_WORLD", rest)
        state.driver = state.driver or CreateFrame("Frame")
        following, reason = ns.Flight.Follow(FEATURE_ID, { tookOff = onTookOff, landed = stopFlying })
    else
        reason = "this client cannot turn the view for an addon"
    end
    if not following then
        ns.Log.Once("flightcamera:off", "the flight camera is off: " .. reason)
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    state.enabled = true
    return true
end

local function disable()
    state.enabled = false
    ns.Flight.Release(FEATURE_ID)
    stopFlying()
end

-- Applies in flight, from the next frame.
local function onConfigChanged(config)
    readSettings(config)
    readSpeeds()
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Flight camera",
    description = "On a flight, with the controller: the view slowly follows the mount's turns. Move the right stick, and it follows from where you let go.",
    settingsPage = ns.SETTINGS_PAGE.FLIGHTS,
    settingsOrder = 30,
    settings = {
        speed = 0.2,
        ignoreTurns = 15,
    },
    schema = {
        speed = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Fastest turn", order = 1,
            unit = ns.ConfigSchema.UNIT.FRACTION,
            description = "How fast the view may turn, as a share of your right stick's full speed.",
            minimum = 0.05, maximum = 1, step = 0.05,
        },
        ignoreTurns = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Ignore turns up to (degrees)", order = 2,
            unit = ns.ConfigSchema.UNIT.PLAIN,
            description = "The view rests until the mount has turned further than this. 0 follows every turn.",
            minimum = 0, maximum = 45, step = 5,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- /pa flight (section 9) -----------------------------------------------------------------------------------------

local RESTING_WORDS = {
    [ROLE.KEYBOARD] = "resting: mouse and keyboard",
    [ROLE.GAME_FOLLOWS] = "resting: the game's Follow Camera is on",
    [ROLE.UNREAD] = "resting: the game's camera options could not be read",
}

ns.FlightCamera = {
    COUNTER_NAMES = COUNTER_NAMES,
    ROLE = ROLE,

    -- What the camera is doing, in one line; off, unavailable or faulted, with the reason.
    Describe = function()
        if not state.enabled then
            local featureState, reason = ns.Registry.State(FEATURE_ID)
            if featureState == ns.FEATURE_STATE.DISABLED then
                return "off"
            end
            return format("%s: %s", lower(tostring(featureState)),
                ns.EscapeGuard.Neutralize(tostring(reason or "no reason given")))
        elseif state.standDownReason then
            return "stood down until /reload: " .. state.standDownReason
        elseif not state.flying then
            return "waiting for a flight"
        elseif state.role ~= ROLE.TURNING then
            return RESTING_WORDS[state.role]
        end
        return format("following, at most %g degrees a second", floor(state.fastest * 10 + 0.5) / 10)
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
            driver = state.driver,
            flying = state.flying,
            role = state.role,
            playerMoves = state.playerMoves,
            behind = state.follow.behind,
            rate = state.follow.rate,
            catchingUp = state.follow.catchingUp,
            turning = state.turning ~= nil,
            fastest = state.fastest,
            standDownReason = state.standDownReason,
            settings = state.settings,
            counters = state.counters,
        }
    end,
}
