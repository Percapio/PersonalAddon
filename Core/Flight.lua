-- Core/Flight.lua
-- Knows when you are on a flight, where it goes and when it lands, for the features that follow it: the
-- countdown and the camera (Architecture/20261226-Phase30.md section 5).
--
-- ASKED, NOT TOLD. No event says a flight has begun or ended, so the watch asks UnitOnTaxi five times a
-- second: for ten seconds after anything that could begin one, and all through one. The rest of the time it
-- has no timer.
--
-- WHERE A FLIGHT GOES is known from the flight map alone. Its routes are read as it opens, in our own handler
-- of TAXIMAP_OPENED, and a post-hook on TakeTaxiNode says which one was picked. A flight no map began, such
-- as a quest's, has no stops.
--
-- WHERE THE MOUNT IS on the way comes from the player's position, five times a second, and never from the clock:
-- the next stop is the first one it has not passed (Architecture/20261226-Patch07.md section 5). So does where
-- it lands, which says whether a flight's time is a whole one.
--
-- THE HOOKS ONLY NOTE (README rules 1, 4 and 5). Both run inside Blizzard's click: one writes the pick, the
-- other when a stop was asked for. The watch does the rest in our own execution.
--
-- WHOSE FAULT. An error in the watch faults every feature that follows it, so none goes on over a watch that
-- is broken. An error in a listener faults its own feature alone, and one in a hook costs that pick.

local ADDON_NAME, ns = ...

local Flight = {}
ns.Flight = Flight

local type, pairs, ipairs, format, remove, concat = type, pairs, ipairs, string.format, table.remove, table.concat
local floor, min, sqrt = math.floor, math.min, math.sqrt

local ClientRead = ns.ClientRead
local PLAIN, ABSENT = ClientRead.PLAIN, ClientRead.ABSENT

-- The name the watch subscribes and counts under: it is substrate, not a feature.
local OWNER = "flight"

-- The largest id the client's tables hold.
local LARGEST_ID = 2147483647

-- The flight map's word for a point it hides until a route passes over it, one the character has not discovered
-- (premise TAXI-ROUTE-OVER-DISTANT; Patch 07 section 3.4).
local DISTANT = "DISTANT"

local COUNTER_NAMES = {
    "mapsRead", "mapsUnread", "picks", "takeOffs", "landings", "resumed", "resumeDropped", "routesUnknown",
    "neverLeft", "stopsAsked", "stopsPassed", "stopsLost", "landedElsewhere", "taxiUnread", "hookFaults",
}

local state = {
    -- { featureId, listener, live }, in the order they came.
    followers = {},
    -- The routes of the flight map that opened last, by the slot they lead to: { stops, names, undiscovered }.
    routes = nil,
    -- The last pick: { at, route, facing }.
    pick = nil,
    -- The flight the last UI load held, after a /reload, until take-off.
    held = nil,
    -- The flight under way.
    flight = nil,
    -- Boarding while there is a ticker and no flight; Flying while there is one.
    ticker = nil,
    generation = 0,
    boardingUntil = 0,
    -- Latched, so that an unread answer counts once for as long as it lasts.
    taxiUnread = false,
    hooked = {},
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(OWNER), name)
end

local function followersNow()
    local followers = {}
    for index, follower in ipairs(state.followers) do
        followers[index] = follower
    end
    return followers
end

-- Runs one step of the watch.
local function guarded(step, ...)
    local ok, err = ns.Isolation.Call(step, ...)
    if ok then
        return
    end
    for _, follower in ipairs(followersNow()) do
        ns.Registry.Fault(follower.featureId, "the flight watch raised", err)
    end
end

-- Tells every follower. One that is released on the way, by itself or by the one before it, hears nothing.
local function tell(what, ...)
    for _, follower in ipairs(followersNow()) do
        local heard = follower.live and follower.listener[what]
        if heard then
            local ok, err = ns.Isolation.Call(heard, ...)
            if not ok then
                ns.Registry.Fault(follower.featureId, "raised following a flight", err)
            end
        end
    end
end

-- The flight map (section 5.3) ----------------------------------------------------------------------------

-- The points of the open map, by slot: { id, name, undiscovered }. Nil when the map or its list does not read.
local function readPoints()
    local taxi = _G.C_TaxiMap
    local mapKind, mapId = ClientRead.Call(_G.GetTaxiMapID, "number")
    if mapKind ~= PLAIN then
        return nil
    end
    local listKind, list = ClientRead.Call(type(taxi) == "table" and taxi.GetAllTaxiNodes or nil, "table", mapId)
    if listKind ~= PLAIN then
        return nil
    end
    local points = {}
    for index = 1, ns.FLIGHT_MAP_NODES_MAXIMUM do
        local kind, node = ClientRead.Field(list, index, "table")
        if kind == ABSENT then
            break
        end
        local slotKind, slot = ClientRead.Field(node, "slotIndex", "number")
        local idKind, id = ClientRead.Field(node, "nodeID", "number")
        if kind == PLAIN and slotKind == PLAIN and idKind == PLAIN then
            local nameKind, name = ClientRead.Field(node, "name", "string")
            local typeKind, pointType = ClientRead.Call(_G.TaxiNodeGetType, "string", slot)
            points[slot] = {
                id = id,
                name = nameKind == PLAIN and name or "",
                undiscovered = typeKind == PLAIN and pointType == DISTANT,
            }
        end
    end
    return points
end

-- The route to one slot: the source of its first leg, then each leg's destination. Nil for one with no legs,
-- with more than FLIGHT_STOPS_MAXIMUM stops, through a slot that is not on the map, or that ends elsewhere.
local function readRoute(slot, points)
    local countKind, legs = ClientRead.Call(_G.GetNumRoutes, "number", slot)
    if countKind ~= PLAIN or legs < 1 or legs + 1 > ns.FLIGHT_STOPS_MAXIMUM then
        return nil
    end
    local route, at = { stops = {}, names = {}, undiscovered = {} }, nil
    for stop = 1, legs + 1 do
        local kind
        if stop == 1 then
            kind, at = ClientRead.Call(_G.TaxiGetNodeSlot, "number", slot, 1, true)
        else
            kind, at = ClientRead.Call(_G.TaxiGetNodeSlot, "number", slot, stop - 1, false)
        end
        local point = kind == PLAIN and points[at] or nil
        if not point then
            return nil
        end
        route.stops[stop], route.names[stop] = point.id, point.name
        route.undiscovered[stop] = point.undiscovered or nil
    end
    return at == slot and route or nil
end

-- The last map's routes go first, whatever follows: its slots are another map's now.
local function onMapOpened()
    state.routes = nil
    local points = readPoints()
    if not points then
        bump("mapsUnread")
        return
    end
    local routes = {}
    for slot in pairs(points) do
        routes[slot] = readRoute(slot, points)
    end
    state.routes = routes
    bump("mapsRead")
end

-- A flight held across a /reload (section 5.4) --------------------------------------------------------------

local function between(value, least, most)
    return type(value) == "number" and value >= least and value <= most
end

-- The flight the last UI load held, checked: the file is user-editable, and a value that is no number, NaN
-- included, fails every comparison.
-- post: nil, resumeDropped, unless it has 2 to FLIGHT_STOPS_MAXIMUM whole ids, a name for each, a start within
--       the last hour, a speed factor from 1 to 2 and, if a stop was asked for, a time for that.
--       Otherwise the flight, resumed, its startedAt worked out from the wall clock. A next stop that is not one of
--       its stops is nil, and nothing but true says that a stop is undiscovered
local function resume(held, now)
    local stops, names = {}, {}
    local flown = type(held) == "table" and between(held.startedOn, 0, time()) and time() - held.startedOn or nil
    local sound = between(flown, 0, ns.FLIGHT_LONGEST_SECONDS) and between(held.speedFactor, 1, 2)
        and (held.stopAskedAfter == nil or between(held.stopAskedAfter, 0, ns.FLIGHT_LONGEST_SECONDS))
        and type(held.stops) == "table" and type(held.names) == "table"
        and between(#held.stops, 2, ns.FLIGHT_STOPS_MAXIMUM)
    for index = 1, sound and #held.stops or 0 do
        local id, name = held.stops[index], held.names[index]
        if not between(id, 1, LARGEST_ID) or id ~= floor(id) or type(name) ~= "string" then
            sound = false
            break
        end
        stops[index], names[index] = id, name
    end
    if not sound then
        bump("resumeDropped")
        return nil
    end
    local undiscovered, nextStop = {}, held.nextStop
    for index = 2, #stops - 1 do
        undiscovered[index] = type(held.undiscovered) == "table" and held.undiscovered[index] == true or nil
    end
    if not between(nextStop, 2, #stops) or nextStop ~= floor(nextStop) then
        nextStop = nil
    end
    bump("resumed")
    return {
        stops = stops, names = names, undiscovered = undiscovered, nextStop = nextStop,
        startedAt = now - flown, startedOn = held.startedOn,
        speedFactor = held.speedFactor, stopAskedAfter = held.stopAskedAfter, resumed = true,
        -- Asked before the /reload: where the mount was then is not known any more.
        asked = held.stopAskedAfter and {} or nil,
    }
end

-- Where the mount is (Patch 07 section 5.2) -------------------------------------------------------------------

-- The player's place, in yards north and west, or nil.
local function readPosition()
    local kind, north, west = ClientRead.CallMany(_G.UnitPosition, 2, "number", "player")
    if kind ~= PLAIN then
        return nil
    end
    return north, west
end

-- How far a flight point is from there, or nil for one the table lacks.
local function yardsTo(id, north, west)
    local place = ns.FlightPaths.Place(id)
    if not place then
        return nil
    end
    local northward, westward = north - place.north, west - place.west
    return sqrt(northward * northward + westward * westward)
end

-- Whether the next stop is behind the mount, now that it is this far from it. The mount passes a stop within 160
-- yards, so it has been reached at 100, or when it came within 200 and is leaving. After Request Stop it lands
-- there, so coming near says nothing: then only having gone far past it does.
local function isBehind(flight, distance)
    flight.nearest = min(flight.nearest or distance, distance)
    local seen, away = flight.nearest <= ns.FLIGHT_STOP_SEEN_YARDS, distance - flight.nearest
    if flight.stopAskedAfter then
        return seen and away >= ns.FLIGHT_STOP_MISSED_YARDS
    end
    return distance <= ns.FLIGHT_STOP_REACHED_YARDS or (seen and away >= ns.FLIGHT_STOP_LEFT_YARDS)
end

-- Every stop before that one is behind the mount: each counts.
local function passTo(flight, stop)
    for _ = flight.nextStop, stop - 1 do
        bump("stopsPassed")
    end
    flight.nextStop, flight.nearest = stop, nil
end

-- Moves nextStop on past what is behind the mount.
-- post: on a resumed flight, first on to the last stop on the way that is reached: the ones before it went by
--       during the /reload. That one is then looked at like any other, so that with a stop asked for the mount can
--       land there. Nil for the rest of the flight, stopsLost, when the position or the next stop's place does not
--       read: a stop nobody saw may be behind us
local function followStops(flight)
    local last = #flight.stops
    if not flight.nextStop or flight.nextStop >= last then
        return
    end
    local north, west = readPosition()
    for index = flight.nextStop + 1, north and flight.resumed and last - 1 or 0 do
        local later = yardsTo(flight.stops[index], north, west)
        if later and later <= ns.FLIGHT_STOP_REACHED_YARDS then
            passTo(flight, index)
        end
    end
    local distance = north and yardsTo(flight.stops[flight.nextStop], north, west)
    if not distance then
        flight.nextStop = nil
        bump("stopsLost")
    elseif isBehind(flight, distance) then
        passTo(flight, flight.nextStop + 1)
    end
end

-- The stop Request Stop would land at now, by its index: the next one the player has discovered. Nil on the
-- last leg and on a direct flight, when none ahead is discovered, and when the position does not tell.
function Flight.StopAhead(flight)
    local last = flight.stops and #flight.stops or 0
    for index = flight.nextStop or last, last - 1 do
        if not flight.undiscovered[index] then
            return index
        end
    end
    return nil
end

-- Where the flight will land, by the stop's index: the last, until a stop is asked for. Nil when one was, and
-- the position does not tell which.
function Flight.LandsAt(flight)
    if not flight.stopAskedAfter then
        return #flight.stops
    elseif not flight.nextStop then
        return nil
    end
    return Flight.StopAhead(flight) or #flight.stops
end

-- Notes for the log where a stop asked for would land and how far that was, once: at the tick after the request, before
-- the stops are followed, or at the landing when that comes first. The hook itself only notes when.
local function noteRequest(flight)
    if not flight.stopAskedAfter or flight.asked then
        return
    end
    local stop = Flight.LandsAt(flight)
    local north, west = readPosition()
    local yards = stop and north and yardsTo(flight.stops[stop], north, west)
    flight.asked = { stop = stop and flight.stops[stop] or nil, yards = yards and floor(yards + 0.5) or nil }
end

-- Which of its stops the flight ended at, by its index: false for none of them, nil when nothing says, as when it is
-- none of those with a place and there is one without.
local function landedStop(flight)
    local north, west = readPosition()
    if not north then
        return nil
    end
    local unplaced = false
    for index = #flight.stops, 1, -1 do
        local yards = yardsTo(flight.stops[index], north, west)
        if yards == nil then
            unplaced = true
        elseif yards <= ns.FLIGHT_LANDED_YARDS then
            return index
        end
    end
    if unplaced then
        return nil
    end
    return false
end

-- The watch (section 5.1) -----------------------------------------------------------------------------------

local function stopTicker()
    if state.ticker then
        state.ticker:Cancel()
        state.ticker = nil
    end
    state.generation = state.generation + 1
end

-- The flight that has just begun: the pick's, when it was made in time, or one nobody picked.
local function newFlight(pick, now)
    local flight = { startedAt = now, startedOn = time(), speedFactor = 1, resumed = false }
    if pick and now - pick.at <= ns.FLIGHT_BOARDING_SECONDS then
        flight.speedFactor = ns.FlightTimes.SpeedFactor()
        flight.facingAtPick = pick.facing
        if pick.route then
            flight.stops, flight.names, flight.undiscovered = pick.route.stops, pick.route.names, pick.route.undiscovered
            flight.nextStop = 2
        end
    end
    return flight
end

-- A flight with stops is held in the store as the same table, so a stop asked for later is saved with it.
local function fly(flight)
    state.flight = flight
    ns.FlightTimes.HoldCurrent(flight.stops and flight or nil)
end

local function takeOff(now)
    local held, pick = state.held, state.pick
    state.held, state.pick = nil, nil
    local flight = held ~= nil and resume(held, now) or newFlight(pick, now)
    if not flight.stops then
        bump("routesUnknown")
    end
    bump("takeOffs")
    fly(flight)
    tell("tookOff", flight, not flight.resumed)
end

local function land(now)
    local flight = state.flight
    flight.landedAt = now
    if flight.stops then
        noteRequest(flight)
        flight.landedStop = landedStop(flight)
        if flight.landedStop == false then
            bump("landedElsewhere")
        end
    end
    state.flight = nil
    ns.FlightTimes.HoldCurrent(nil)
    stopTicker()
    bump("landings")
    tell("landed", flight)
end

local function stopBoarding()
    if state.pick then
        bump("neverLeft")
    end
    state.held, state.pick = nil, nil
    stopTicker()
end

-- An answer that does not read changes nothing, but Boarding still ends on time.
local function tick(now)
    local kind, onTaxi = ClientRead.Call(_G.UnitOnTaxi, "boolean", "player")
    local unread = kind ~= PLAIN
    if unread and not state.taxiUnread then
        bump("taxiUnread")
    end
    state.taxiUnread = unread
    if state.flight then
        if unread then
            return
        elseif onTaxi then
            if state.flight.stops then
                noteRequest(state.flight)
                followStops(state.flight)
            end
            tell("ticked", state.flight, now)
        else
            land(now)
        end
    elseif onTaxi and not unread then
        takeOff(now)
    elseif now >= state.boardingUntil then
        stopBoarding()
    end
end

-- Begins Boarding, or makes it last longer.
local function board()
    state.boardingUntil = GetTime() + ns.FLIGHT_BOARDING_SECONDS
    if state.ticker then
        return
    end
    local generation = state.generation
    state.ticker = C_Timer.NewTicker(ns.FLIGHT_POLL_SECONDS, function()
        if generation == state.generation then
            guarded(tick, GetTime())
        end
    end)
end

-- Signals ------------------------------------------------------------------------------------------------------

-- At take-off, and for a stun or a fear.
local function onControlLost()
    if not state.flight then
        board()
    end
end

-- Features are enabled at PLAYER_LOGIN, before this event, so the watch may have looked, and taken off,
-- already. A login drops the held flight: only a /reload resumes one (D8).
local function onEnteringWorld(_, isReloadingUi)
    local held = ns.FlightTimes.TakeHeld()
    local kind, reloading = ClientRead.Classify(isReloadingUi, "boolean")
    if held ~= nil and kind == PLAIN and reloading then
        if not state.flight then
            state.held = held
        elseif not state.flight.stops then
            local flight = resume(held, GetTime())
            if flight then
                fly(flight)
                tell("tookOff", flight, false)
            end
        end
    end
    if not state.flight then
        board()
    end
end

local SIGNALS = {
    { event = "TAXIMAP_OPENED", handler = onMapOpened },
    { event = "PLAYER_CONTROL_LOST", handler = onControlLost },
    { event = "PLAYER_ENTERING_WORLD", handler = onEnteringWorld },
}

-- The hooks (section 5.3) ----------------------------------------------------------------------------------

-- After TakeTaxiNode(slot), from either flight map (premise TAXI-PICK-CALLERS). It reads one clock and one
-- heading and looks one route up. A pick made earlier is replaced.
local function onPicked(slot)
    if #state.followers == 0 or state.flight then
        return
    end
    local slotKind, picked = ClientRead.Classify(slot, "number")
    local facingKind, facing = ClientRead.Call(_G.GetPlayerFacing, "number")
    state.pick = {
        at = GetTime(),
        route = slotKind == PLAIN and state.routes and state.routes[picked] or nil,
        facing = facingKind == PLAIN and facing or nil,
    }
    bump("picks")
    board()
end

-- After TaxiRequestEarlyLanding(), from any of its three buttons (premise EARLY-LANDING-CALLERS).
local function onStopAsked()
    local flight = state.flight
    if not flight or flight.stopAskedAfter then
        return
    end
    flight.stopAskedAfter = GetTime() - flight.startedAt
    bump("stopsAsked")
end

local function noted(body, ...)
    local ok, err = ns.Isolation.Call(body, ...)
    if not ok then
        bump("hookFaults")
        ns.Diagnostics.NoteFault(OWNER, err)
    end
end

-- Made once a UI load and never undone: with nobody following they note nothing.
local function installHooks()
    if not ClientRead.Available(_G.hooksecurefunc) then
        return
    end
    if not state.hooked.pick and ClientRead.Available(_G.TakeTaxiNode) then
        state.hooked.pick = pcall(hooksecurefunc, "TakeTaxiNode", function(slot)
            noted(onPicked, slot)
        end)
    end
    if not state.hooked.stop and ClientRead.Available(_G.TaxiRequestEarlyLanding) then
        state.hooked.stop = pcall(hooksecurefunc, "TaxiRequestEarlyLanding", function()
            noted(onStopAsked)
        end)
    end
end

-- Following (section 5.2) ------------------------------------------------------------------------------------

-- Tells a feature about flights from now on.
--
-- listener.tookOff(flight, justNow)  at take-off, and with justNow false for a flight already under way
-- listener.ticked(flight, now)       five times a second in flight; may be nil
-- listener.landed(flight)            flight.landedAt is set, and flight.landedStop when it has stops
--
-- pre:  the feature is being enabled and its frames are made: tookOff may be called before this returns
-- post: true; or nil and a reason when the client cannot say whether you fly. The first follower brings the
--       hooks and the events, and begins Boarding, so a flight already under way is found
-- raises: what that one call of tookOff raises, and nothing else. The feature's enable then raises and the
--         registry faults it. Caught here the error would be lost: the registry marks a feature enabled
--         whenever its enable returns true
function Flight.Follow(featureId, listener)
    if not ClientRead.Available(_G.UnitOnTaxi) or type(C_Timer) ~= "table"
            or not ClientRead.Available(C_Timer.NewTicker) then
        return nil, "this client cannot say when you are on a flight"
    end
    state.followers[#state.followers + 1] = { featureId = featureId, listener = listener, live = true }
    if #state.followers == 1 then
        installHooks()
        for _, signal in ipairs(SIGNALS) do
            ns.Dispatch.Subscribe(OWNER, signal.event, function(...)
                guarded(signal.handler, ...)
            end)
        end
        board()
    elseif state.flight then
        listener.tookOff(state.flight, false)
    end
    return true
end

-- post: the feature hears nothing more, in the middle of a round of listeners too. With the last one gone the
--       events and the ticker are released, and the map, the pick and the flight are forgotten
function Flight.Release(featureId)
    for index = #state.followers, 1, -1 do
        local follower = state.followers[index]
        if follower.featureId == featureId then
            follower.live = false
            remove(state.followers, index)
            if #state.followers == 0 then
                ns.Dispatch.UnsubscribeAll(OWNER)
                stopTicker()
                state.routes, state.pick, state.held, state.flight = nil, nil, nil, nil
                ns.FlightTimes.HoldCurrent(nil)
            end
        end
    end
end

-- The flight under way, or nil. Read-only.
function Flight.Current()
    return state.flight
end

-- Whether a pick can be told, and its route read. Asked after Follow, which makes the hook.
function Flight.CanReadPicks()
    local taxi = _G.C_TaxiMap
    return state.hooked.pick == true and ClientRead.Available(_G.GetTaxiMapID) and type(taxi) == "table"
        and ClientRead.Available(taxi.GetAllTaxiNodes) and ClientRead.Available(_G.GetNumRoutes)
        and ClientRead.Available(_G.TaxiGetNodeSlot)
end

function Flight.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

Flight.COUNTER_NAMES = COUNTER_NAMES

function Flight.Inspect()
    return {
        followers = #state.followers,
        ticking = state.ticker ~= nil,
        routes = state.routes,
        pick = state.pick,
        held = state.held,
        flight = state.flight,
        hooked = state.hooked,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
