-- Phase 30 additions to the offline stand-ins (Architecture/20261226-Phase30.md section 14.1, amended by
-- 20261226-Patch07.md section 9.1). Loaded after stubs29.lua for every session.
--
-- The flight countdown and the flight camera are on by default, so every session enables them. Until a test
-- says otherwise nobody is on a flight and the controls are the pad's. C_CVar is whatever the session has,
-- which is nothing until a test installs it (stubs11.lua, stubs27.lua): then the game's camera options do not
-- read, and the camera rests.
--
-- HARNESS.resetPhase30() puts every knob back to its default. An answer below can be a value, HARNESS.SECRET,
-- nil, or "raise", which raises.
--
--   HARNESS.epoch                    time()
--   HARNESS.flight.onTaxi            UnitOnTaxi("player"). taxiReads counts the asks
--   HARNESS.flight.facing            GetPlayerFacing(): radians, to the left
--   HARNESS.flight.known             C_SpellBook.IsSpellKnown of Frequent Flier
--   HARNESS.flight.mapId, .nodes     GetTaxiMapID() and C_TaxiMap.GetAllTaxiNodes
--   HARNESS.flight.routes[slot]      a route as slots, the start first; or an answer for GetNumRoutes
--   HARNESS.flight.types[slot]       TaxiNodeGetType: "DISTANT" for a point that is not discovered
--   HARNESS.openFlightMap()          a map at Kargath, and TAXIMAP_OPENED: slot 2 Hammerfall, one leg; 3
--                                    Revantusk Village, by Hammerfall; 4 a place the table lacks; 5 one no
--                                    route leads to
--   HARNESS.pickFlight(slot), HARNESS.askStop()   the player's own clicks
--   HARNESS.flight.position          UnitPosition("player"): { yards north, yards west }, or an answer
--   HARNESS.flyOver(id, north, west)   the mount that many yards from a flight point
--
--   HARNESS.flight.style             C_InputInterfaceStyle.GetCurrentStyle()
--   HARNESS.flight.followOption      C_CVar.GetCVarBool("GamepadCameraFollowOnStick")
--   HARNESS.flight.cvars[name]       C_CVar.GetCVar of the two speeds. Both need HARNESS.installFlightCVars()
--   HARNESS.flight.stick, .leftPressed   the camera stick's length, and the left stick's press
--   HARNESS.flight.stickNames        the pad's sticks in order; the user's controller's to begin with
--   HARNESS.flight.sticksMissing     GetDeviceMappedState answers nil
--   HARNESS.flight.view, .controls   where the view points, and the way the stick is read by, in degrees to the
--                                    left. MoveViewRightStart turns both to the left and MoveViewLeftStart to the
--                                    right, by 180 degrees a second at a speed of 1, for as long as each runs: every
--                                    HARNESS.frame turns them by its length. FlipCameraYaw turns the view alone
--   HARNESS.flight.turns             how often a turn was started
--   HARNESS.turnRate()               how fast the game is turning the view, in degrees a second to the left
--   HARNESS.flight.turnRaises, .stopRaises   the two starts, or the two stops, raise; a turn then goes on
--   HARNESS.flight.eventInside, .eventInStop   an event delivered inside each start, or each stop
--
--   HARNESS.narrowOnes               a 1 is three narrower than any other letter, for GetStringWidth
--   HARNESS.hiddenFrames[frame]      Hide was called on it. The harness starts every frame hidden and runs
--                                    OnUpdate on hidden ones, so it cannot see one that stopped running
--   HARNESS.forbidden                as stubs29.lua has it: now also a client setting written, a flight picked
--                                    or stopped, and the camera moved in any way but by the two turns, by our code

local FREQUENT_FLIER = 1225490

local function answer(value)
    if value == "raise" then
        error("the client refused")
    end
    return value
end

function HARNESS.resetPhase30()
    HARNESS.epoch = 1790000000
    HARNESS.flight = {
        onTaxi = false, taxiReads = 0, facing = 0, known = false, mapId = 1464, nodes = {}, routes = {}, types = {},
        style = 1, followOption = false, cvars = { GamePadCameraYawSpeed = "1", cameraYawMoveSpeed = "180" },
        stick = 0, leftPressed = false, sticksMissing = false,
        stickNames = { "Left", "Right", "Gyro", "Pad", "Movement", "Camera", "Look", "Cursor" },
        view = 0, controls = 0, turns = 0, turningLeft = 0, turningRight = 0, turnRaises = false, eventInside = nil,
        stopRaises = false, eventInStop = nil,
        position = { 0, 0 },
    }
end
HARNESS.resetPhase30()

function time()
    return HARNESS.epoch
end

-- What our code must never do. The player's own click, through HARNESS.pickFlight or askStop, does not count.
local playersClick = nil

local function forbid(container, name)
    local prior = container[name]
    container[name] = function(...)
        if playersClick == name then
            playersClick = nil
        else
            HARNESS.forbidden = HARNESS.forbidden + 1
            HARNESS.forbiddenNames[#HARNESS.forbiddenNames + 1] = name
        end
        if type(prior) == "function" then
            return prior(...)
        end
    end
end

-- Flights ------------------------------------------------------------------------------------------------------

function UnitOnTaxi()
    HARNESS.flight.taxiReads = HARNESS.flight.taxiReads + 1
    return answer(HARNESS.flight.onTaxi)
end

function GetPlayerFacing()
    return answer(HARNESS.flight.facing)
end

C_SpellBook = {
    IsSpellKnown = function(spellId)
        return spellId == FREQUENT_FLIER and answer(HARNESS.flight.known) or false
    end,
}

function GetTaxiMapID()
    return answer(HARNESS.flight.mapId)
end

C_TaxiMap = {
    GetAllTaxiNodes = function()
        return answer(HARNESS.flight.nodes)
    end,
}

function GetNumRoutes(slot)
    local route = HARNESS.flight.routes[slot]
    if type(route) == "table" and route ~= HARNESS.SECRET then
        return #route - 1
    end
    return route == nil and 0 or answer(route)
end

function TaxiGetNodeSlot(slot, leg, isSource)
    return HARNESS.flight.routes[slot][isSource and leg or leg + 1]
end

function TaxiNodeGetType(slot)
    return answer(HARNESS.flight.types[slot])
end

function TakeTaxiNode(slot)
    HARNESS.flight.taken = slot
end

function TaxiRequestEarlyLanding()
    HARNESS.flight.stopAsked = true
end

function UnitPosition()
    local place = answer(HARNESS.flight.position)
    if type(place) ~= "table" or place == HARNESS.SECRET then
        return place, place, 0, 0
    end
    return place[1], place[2], 100, 0
end

function HARNESS.flyOver(id, north, west)
    local place = HARNESS_NS.FlightPaths.Place(id)
    HARNESS.flight.position = { place.north + (north or 0), place.west + (west or 0) }
end

for _, name in ipairs({ "TakeTaxiNode", "TaxiRequestEarlyLanding" }) do
    forbid(_G, name)
end

function HARNESS.pickFlight(slot)
    playersClick = "TakeTaxiNode"
    TakeTaxiNode(slot)
end

function HARNESS.askStop()
    playersClick = "TaxiRequestEarlyLanding"
    TaxiRequestEarlyLanding()
end

function HARNESS.openFlightMap()
    HARNESS.flight.nodes = {
        { slotIndex = 1, nodeID = 21, name = "Kargath, Badlands", state = 0 },
        { slotIndex = 2, nodeID = 17, name = "Hammerfall, Arathi", state = 1 },
        { slotIndex = 3, nodeID = 76, name = "Revantusk Village, The Hinterlands", state = 1 },
        { slotIndex = 4, nodeID = 9999, name = "New Place, Somewhere", state = 1 },
        { slotIndex = 5, nodeID = 70, name = "Flame Crest, Burning Steppes", state = 2 },
    }
    HARNESS.flight.routes = { [2] = { 1, 2 }, [3] = { 1, 2, 3 }, [4] = { 1, 4 } }
    HARNESS.flight.types = { "CURRENT", "REACHABLE", "REACHABLE", "REACHABLE", "UNREACHABLE" }
    HARNESS.fire("TAXIMAP_OPENED", 1)
end

-- The pad and the view -------------------------------------------------------------------------------------------

Enum.InputDeviceInterfaceType = { Mkb = 0, Gamepad = 1 }

C_InputInterfaceStyle = {
    GetCurrentStyle = function()
        return answer(HARNESS.flight.style)
    end,
}

C_GamePad = {
    GetDeviceMappedState = function()
        local flight = HARNESS.flight
        if flight.sticksMissing then
            return nil
        end
        local sticks, buttons = {}, {}
        for index, name in ipairs(flight.stickNames) do
            local length = 0
            if name == "Camera" then
                length = answer(flight.stick)
            end
            sticks[index] = { x = 0, y = 0, len = length }
        end
        for index = 1, 12 do
            buttons[index] = false
        end
        buttons[9] = answer(flight.leftPressed)
        return { name = "", stickCount = #sticks, axisCount = 0, buttonCount = #buttons, sticks = sticks, buttons = buttons }
    end,
    StickIndexToConfigName = function(index)
        return HARNESS.flight.stickNames[index + 1]
    end,
    ButtonBindingToIndex = function(binding)
        return binding == "PADLSTICK" and 8 or nil
    end,
}

function FlipCameraYaw(degrees)
    HARNESS.flight.view = HARNESS.flight.view + degrees
end

local function startTurn(field, speed)
    local flight = HARNESS.flight
    if flight.turnRaises then
        error("the client refused")
    end
    flight[field] = speed * (tonumber(flight.cvars.cameraYawMoveSpeed) or 180)
    flight.turns = flight.turns + 1
    if flight.eventInside then
        HARNESS.fire(flight.eventInside)
    end
end

function MoveViewRightStart(speed) startTurn("turningLeft", speed) end
function MoveViewLeftStart(speed) startTurn("turningRight", speed) end

local function stopTurn(field)
    local flight = HARNESS.flight
    if flight.stopRaises then
        error("the client refused")
    end
    flight[field] = 0
    if flight.eventInStop then
        HARNESS.fire(flight.eventInStop)
    end
end

function MoveViewRightStop() stopTurn("turningLeft") end
function MoveViewLeftStop() stopTurn("turningRight") end

function HARNESS.turnRate()
    return HARNESS.flight.turningLeft - HARNESS.flight.turningRight
end

-- The game turns the view for the whole of a frame, before any script of it runs.
local priorFrame = HARNESS.frame
function HARNESS.frame(elapsed)
    elapsed = elapsed or 0.016
    local flight, turned = HARNESS.flight, HARNESS.turnRate() * elapsed
    flight.view, flight.controls = flight.view + turned, flight.controls + turned
    priorFrame(elapsed)
end

for _, name in ipairs({ "CenterCamera", "SetView", "SetCVar", "FlipCameraYaw" }) do
    forbid(_G, name)
end
for _, direction in ipairs({ "In", "Out", "Up", "Down" }) do
    forbid(_G, "MoveView" .. direction .. "Start")
    forbid(_G, "MoveView" .. direction .. "Stop")
end

-- The camera's settings, over whatever C_CVar the session has.
local function dressCVars()
    C_CVar = C_CVar or {}
    local priorGet, priorBool = C_CVar.GetCVar, C_CVar.GetCVarBool
    C_CVar.GetCVar = function(name)
        if name == "GamePadCameraYawSpeed" or name == "cameraYawMoveSpeed" then
            return answer(HARNESS.flight.cvars[name])
        end
        return priorGet and priorGet(name)
    end
    C_CVar.GetCVarBool = function(name)
        if name == "GamepadCameraFollowOnStick" then
            return answer(HARNESS.flight.followOption)
        end
        return priorBool and priorBool(name)
    end
    for _, name in ipairs({ "SetCVar", "SetTempCVar", "RemoveTempCVar" }) do
        forbid(C_CVar, name)
    end
end

function HARNESS.installFlightCVars()
    dressCVars()
    local priorInstall = HARNESS.installCVars
    function HARNESS.installCVars(values)
        priorInstall(values)
        dressCVars()
    end
end

-- Frames ---------------------------------------------------------------------------------------------------------

HARNESS.hiddenFrames = {}

-- A font string that was given a width measures no more than that (stubs27.lua has the measure).
local function cutToWidth(text)
    local full = text.GetStringWidth
    rawset(text, "GetStringWidth", function(self)
        local width, given = full(self), self.width or 0
        if type(width) ~= "number" then
            return width
        elseif HARNESS.narrowOnes then
            width = width - 3 * select(2, tostring(self.text):gsub("1", ""))
        end
        return given > 0 and width > given and given or width
    end)
    return text
end

local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    local priorString = frame.CreateFontString
    rawset(frame, "CreateFontString", function(self, ...)
        return cutToWidth(priorString(self, ...))
    end)
    local priorHide = frame.Hide
    rawset(frame, "Hide", function(self, ...)
        HARNESS.hiddenFrames[self] = true
        return priorHide(self, ...)
    end)
    return frame
end
