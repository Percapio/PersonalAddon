-- Phase 30 and Patch 07 offline checks (Architecture/20261226-Phase30.md section 14.1, 20261226-Patch07.md section
-- 9.1). Sessions: "phase30";
-- "phase30-reload" and "phase30-login", a UI load in mid-flight, reloaded and logged in; "phase30-badsaved", an
-- unreadable store; and "phase30-noapi", a client without TakeTaxiNode and MoveViewLeftStart. Groups: T times, W the
-- watch, B the box, C the camera, K the command, L lifecycle, X never, V the version. The flight points and the
-- yards are the client's; the times flown are invented, but for the test flight's 352.0 seconds.

local SESSION = HARNESS_SESSION
local format, concat = string.format, table.concat
local abs, floor, max, rad, pi = math.abs, math.floor, math.max, math.rad, math.pi
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

-- The addon of the UI load under test: loadUI puts another one here.
local ns = HARNESS_NS

-- The plan's own numbers, so that a constant changed by mistake fails here.
local TICK, FRAME = 0.2, 0.02
local COUNTDOWN, CAMERA, BREAKDOWN = "flightCountdown", "flightCamera", "damageBreakdown"
local HAMMERFALL, REVANTUSK, UNKNOWN_PLACE = 2, 3, 4
-- The flight points' ids: Kargath, Hammerfall and Revantusk Village.
local KARGATH_ID, HAMMERFALL_ID, REVANTUSK_ID = 21, 17, 76
local STATE = ns.FEATURE_STATE

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function near(value, wanted, by)
    return type(value) == "number" and abs(value - wanted) <= by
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

-- What a command printed.
local function said(text)
    local mark = #HARNESS.chat
    slash(text)
    return chatSince(mark)
end

local function has(text, needle)
    return text ~= nil and text:find(needle, 1, true) ~= nil
end

-- A list as text, and anything else as what it is.
local function joined(list)
    return type(list) == "table" and concat(list, " ") or tostring(list)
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

local function flight()
    return HARNESS.flight
end

local function watch()
    return ns.Flight.Inspect()
end

local function box()
    return ns.FlightCountdown.Inspect()
end

local function camera()
    return ns.FlightCamera.Inspect()
end

local function breakdownShown()
    return ns.DamageBreakdown.Frame().shown == true
end

local function boxShown()
    return box().box.shown == true
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

local function featureState(featureId)
    return (ns.Registry.State(featureId))
end

local function stopsOf(current)
    return current and current.stops and concat(current.stops, "-") or nil
end

-- Loading ---------------------------------------------------------------------------------------------------------

-- A file of ours again, over another table. Compiling counts as forbidden for the addon, and not for a test.
local function loadInto(target, name)
    local forbidden = HARNESS.forbidden
    assert(loadstring(HARNESS_SOURCES[name], "@" .. name))("PersonalAddon", target)
    HARNESS.forbidden = forbidden
    HARNESS.forbiddenNames[#HARNESS.forbiddenNames] = nil
end

-- A login, or a /reload, with so many frames between its two events.
local function enterWorld(reloading, framesBetween)
    HARNESS.fire("ADDON_LOADED", "PersonalAddon")
    HARNESS.fire("PLAYER_LOGIN")
    for _ = 1, framesBetween or 0 do
        HARNESS.frame(FRAME)
    end
    HARNESS.fire("PLAYER_ENTERING_WORLD", not reloading, reloading)
end

-- Another UI load in this runtime: the last addon's features off, no settings but those given, and every file
-- again.
local function loadUI(saved, reloading, framesBetween, settings)
    for _, featureId in ipairs(ns.Registry.Ids()) do
        ns.Registry.SetEnabled(featureId, false)
    end
    PersonalAddonDB, PersonalAddonFlights = settings, saved
    ns = {}
    for _, name in ipairs(HARNESS_FILES) do
        loadInto(ns, name)
    end
    enterWorld(reloading, framesBetween)
end

-- A flight as the last UI load held it, 100 seconds after its take-off by the wall clock.
local function heldFlight(changes)
    local held = {
        stops = { 21, 17, 76 },
        names = { "Kargath, Badlands", "Hammerfall, Arathi", "Revantusk Village, The Hinterlands" },
        undiscovered = {}, nextStop = 2,
        startedAt = 92105.9, startedOn = HARNESS.epoch - 100, speedFactor = 1, facingAtPick = 0, resumed = false,
    }
    for field, value in pairs(changes or {}) do
        held[field] = value
    end
    return { formatVersion = 2, routes = {}, log = {}, current = held }
end

-- Time and flights ------------------------------------------------------------------------------------------------

-- So many seconds of frames, the mount turning by turnRate degrees a second.
local function run(seconds, turnRate, frame)
    frame = frame or FRAME
    for _ = 1, floor(seconds / frame + 0.5) do
        if turnRate then
            flight().facing = (flight().facing + rad(turnRate * frame)) % (2 * pi)
        end
        HARNESS.frame(frame)
    end
end

local function pick(slot)
    HARNESS.pickFlight(slot)
    HARNESS.fire("PLAYER_CONTROL_LOST")
end

-- Picks a flight at Kargath and takes off.
local function takeOff(slot)
    HARNESS.openFlightMap()
    HARNESS.flyOver(KARGATH_ID)
    pick(slot)
    run(0.5)
    flight().onTaxi = true
    run(TICK + 2 * FRAME)
    return ns.Flight.Current()
end

-- Frames up to the last tick before that second of the flight. Returns the frame that ends on it. One long frame
-- passes most of the time, unless every tick is wanted.
local function flyUntil(seconds, everyTick)
    local wanted = ns.Flight.Current().startedAt + seconds
    if not everyTick and wanted - HARNESS.now > 5 * TICK then
        HARNESS.frame(wanted - HARNESS.now - 4 * TICK)
    end
    while wanted - HARNESS.now > 2 * TICK + 1e-6 do
        HARNESS.frame(TICK)
    end
    return wanted - HARNESS.now
end

-- The box as the tick at that second of the flight draws it.
local function boxAt(seconds)
    HARNESS.frame(flyUntil(seconds))
    return box()
end

-- The mount that far from a flight point, for a tick.
local function flyBy(id, north, west)
    HARNESS.flyOver(id, north, west)
    run(TICK + FRAME)
end

-- The mount comes down by a flight point; far from any of them when that one has no place.
local function touchDown(id)
    flight().position = { 0, 0 }
    if ns.FlightPaths.Place(id) then
        HARNESS.flyOver(id, 5, 5)
    end
    flight().onTaxi = false
end

-- The flight ends at that second, at its last stop or at the one given: a time to keep.
local function landAt(seconds, everyTick, id)
    local last = flyUntil(seconds, everyTick)
    local stops = ns.Flight.Current().stops
    touchDown(id or stops[#stops])
    HARNESS.frame(last)
end

-- The flight ends here and now, at none of its stops, so its time is not kept; or at the one given.
local function land(id)
    touchDown(id)
    run(TICK + 2 * FRAME)
end

local function set(featureId, key, value)
    slash(format("set %s %s %s", featureId, key, tostring(value)))
end

-- Every scenario starts here: on the ground with the watch stopped, the features on with their defaults, no time
-- kept, and a breakdown of two spells on show.
local function fresh()
    if ns.Preview.IsEnabled() then
        slash("preview off")
    end
    flight().onTaxi = false
    run(2 * TICK)
    HARNESS.resetPhase30()
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    for _, featureId in ipairs({ COUNTDOWN, CAMERA, BREAKDOWN }) do
        if featureState(featureId) ~= STATE.ENABLED then
            slash("off " .. featureId)
            slash("on " .. featureId)
        end
    end
    set(CAMERA, "speed", 0.2)
    set(CAMERA, "ignoreTurns", 15)
    set(BREAKDOWN, "showWhenEmpty", "false")
    set(BREAKDOWN, "scale", 1)
    set(COUNTDOWN, "scale", 1)
    ns.DamageBreakdown.Refresh()
    ns.FlightTimes.Forget()
    run(11, nil, TICK)
end

-- T: times ----------------------------------------------------------------------------------------------------------

local function tableChecks()
    local legs, points, count, strange, fast = {}, 0, 0, 0, {}
    for start, stops in pairs(ns.FLIGHT_PATH_DATA.legs) do
        points = points + 1
        for pair in stops:gmatch("%S+") do
            local stop, yards, fastFrom = pair:match("^(%d+):(%d+)/?(%d*)$")
            yards, fastFrom = tonumber(yards), tonumber(fastFrom)
            if not yards or yards < 1 or yards > 60000 or (fastFrom and fastFrom >= yards) then
                strange = strange + 1
            else
                legs[start .. "-" .. stop] = yards
                count = count + 1
                if fastFrom then
                    fast[#fast + 1] = start .. "-" .. stop .. "/" .. fastFrom
                end
            end
        end
        if not (ns.FLIGHT_PATH_DATA.points[start] or ""):match("^%-?%d+ %-?%d+$") then
            strange = strange + 1
        end
    end
    table.sort(fast)
    local oneWay = 0
    for leg in pairs(legs) do
        if not legs[(leg:gsub("^(%d+)%-(%d+)$", "%2-%1"))] then
            oneWay = oneWay + 1
        end
    end
    check("T1 286 legs from 65 flight points", count == 286 and points == 65, format("%d from %d", count, points))
    check("T1 whole yards from 1 to 60,000, each leg with its way back, and a place for each point", strange == 0 and oneWay == 0,
        format("%d strange, %d one way", strange, oneWay))
    check("T10 the nine legs on which the mount changes speed", concat(fast, " ") == "10-13/1271 11-21/2971 13-10/1076 "
        .. "3242-52/0 3242-53/0 3242-559/0 52-3242/0 53-3242/0 559-3242/0", concat(fast, " "))
    local sepulcher, grom = ns.FlightPaths.Place(10), ns.FlightPaths.Place(20)
    check("T10 the places are where the player stood", near(sepulcher.north, 479, 2) and near(sepulcher.west, 1537, 2)
        and near(grom.north, -12414, 5) and near(grom.west, 146, 5) and ns.FlightPaths.Place(9999) == nil)
    check("T1 the two legs of the test flight", legs["21-17"] == 7881 and legs["17-76"] == 2705,
        format("%s and %s", tostring(legs["21-17"]), tostring(legs["17-76"])))
    check("T1 a build that reads like one", ns.FLIGHT_PATH_DATA.build:match("^%d+%.%d+%.%d+%.%d+$") ~= nil,
        ns.FLIGHT_PATH_DATA.build)
end

local function timeChecks()
    fresh()
    local Times = ns.FlightTimes
    local KEEP, SOURCE = Times.KEEP, Times.SOURCE
    local route = { 21, 17, 76 }

    local expected = Times.Expect(route)
    check("T2 the test flight, calculated: Hammerfall at 262.7 and Revantusk Village at 352.9", expected ~= nil
        and near(expected.arrivals[2], 262.7, 0.05) and near(expected.arrivals[3], 352.87, 0.05)
        and expected.source == SOURCE.CALCULATED, expected and format("%s, %s", tostring(expected.arrivals[2]),
        tostring(expected.arrivals[3])))

    for _, way in ipairs({ { "the Sepulcher to Grom'gol", { 10, 13, 17, 21, 20 }, 486.4 }, { "and back", { 20, 21, 17, 13, 10 }, 777.6 },
        { "Mount Hyjal to Everlook", { 559, 3242, 53 }, 117 }, { "the Undercity to Kargath", { 11, 21 }, 336.6 },
        { "the Undercity to Booty Bay", { 11, 21, 20, 18 }, 571.1 } }) do
        expected = Times.Expect(way[2])
        local whole = expected and expected.arrivals[#way[2]]
        check("T10 " .. way[1] .. ", with the faster speed kept until it lands, is near what was flown", near(whole, way[3], 3.5), whole)
    end

    check("T3 a first time is kept", Times.Keep(route, 340) == KEEP.KEPT and concat(PersonalAddonFlights.routes["21-17-76"], " ") == "340")
    expected = Times.Expect(route)
    check("T3 and stands for the route, Hammerfall's share being 253.1", near(expected.arrivals[2], 253.12, 0.05)
        and near(expected.arrivals[3], 340, 1e-6) and expected.source == SOURCE.FLOWN and expected.flights == 1, expected.arrivals[2])
    Times.Keep(route, 350)
    Times.Keep(route, 366)
    expected = Times.Expect(route)
    check("T3 three are averaged", near(expected.arrivals[3], 352, 1e-6) and expected.flights == 3, expected.arrivals[3])
    for index = 1, 9 do
        Times.Keep(route, 400 + index)
    end
    expected = Times.Expect(route)
    check("T3 of more than ten, the last ten", #PersonalAddonFlights.routes["21-17-76"] == 10 and expected.flights == 10
        and near(expected.arrivals[3], (366 + 405 * 9) / 10, 1e-6) and PersonalAddonFlights.routes["21-17-76"][1] == 366, expected.arrivals[3])
    PersonalAddonFlights.routes["21-17-76"] = { 3000, 3000, 352, 352, 352, 352, 352, 352, 352, 352, 352, 352 }
    local malformed, peeked = counter("flightTimes", "malformed"), Times.Peek(route)
    check("T3 /pa flight takes the last ten too, and leaves the store alone", near(peeked.arrivals[3], 352, 1e-6) and peeked.flights == 10
        and #PersonalAddonFlights.routes["21-17-76"] == 12 and counter("flightTimes", "malformed") == malformed, peeked.arrivals[3])
    expected = Times.Expect(route)
    check("T3 a list that is too long loses its oldest at the next flight, and it is counted", near(expected.arrivals[3], 352, 1e-6)
        and #PersonalAddonFlights.routes["21-17-76"] == 10 and counter("flightTimes", "malformed") == malformed + 1, expected.arrivals[3])

    local odd, outcomes = counter("flightTimes", "odd"), {}
    for index, seconds in ipairs({ 262.7 * 0.6, 262.7 * 1.5, 0, -5, 3601, 0 / 0, 3600 }) do
        outcomes[index] = Times.Keep({ 21, 17 }, seconds)
    end
    check("T4 a time far from the calculated one is kept; 0, a negative, more than an hour and no number are Odd",
        concat(outcomes, " ") == "Kept Kept Odd Odd Odd Odd Kept", concat(outcomes, " "))
    check("T4 so is a route of one stop", Times.Keep({ 21 }, 100) == KEEP.ODD and PersonalAddonFlights.routes["21"] == nil)
    check("T4 each is counted", counter("flightTimes", "odd") == odd + 5, counter("flightTimes", "odd") - odd)

    Times.Forget()
    local unknown = counter("flightTimes", "legsUnknown")
    check("T5 a leg the table lacks: nothing is known, and it is counted", Times.Expect({ 21, 9999, 76 }) == nil
        and counter("flightTimes", "legsUnknown") == unknown + 1)
    check("T5 its flight is kept", Times.Keep({ 21, 9999, 76 }, 300) == KEEP.KEPT)
    expected = Times.Expect({ 21, 9999, 76 })
    check("T5 and then the last arrival alone is known", expected ~= nil and expected.arrivals[3] == 300
        and expected.arrivals[2] == nil and expected.source == SOURCE.FLOWN)

    local unread = counter("flightTimes", "perkUnread")
    flight().known = true
    check("T6 with Frequent Flier, 1.2", Times.SpeedFactor() == 1.2, Times.SpeedFactor())
    flight().known = false
    check("T6 without, 1, and neither counts", Times.SpeedFactor() == 1 and counter("flightTimes", "perkUnread") == unread)
    for index, answer in ipairs({ HARNESS.SECRET, "raise" }) do
        flight().known = answer
        check("T6 withheld or raising, 1 and counted", Times.SpeedFactor() == 1
            and counter("flightTimes", "perkUnread") == unread + index, counter("flightTimes", "perkUnread") - unread)
    end
    local book = C_SpellBook
    C_SpellBook = nil
    check("T6 missing, the same", Times.SpeedFactor() == 1 and counter("flightTimes", "perkUnread") == unread + 3)
    C_SpellBook = book

    Times.Forget()
    for index = 1, 1999 do
        PersonalAddonFlights.routes["9-" .. index] = { 100 }
    end
    check("T7 the 2,000th route is kept", Times.Keep({ 21, 17 }, 262) == KEEP.KEPT and Times.Count() == 2000)
    check("T7 and the 2,001st is Full, and counted", Times.Keep(route, 352) == KEEP.FULL and Times.Count() == 2000
        and counter("flightTimes", "full") == 1, Times.Count())
    check("T7 a route that is there takes another flight", Times.Keep({ 21, 17 }, 264) == KEEP.KEPT
        and concat({ Times.Count() }, " ") == "2000 2001", concat({ Times.Count() }, " "))
    Times.Note({ flown = 1 })
    check("T9 Forget empties it, the log with it, and says how many", Times.Forget() == 2000 and Times.Count() == 0
        and next(PersonalAddonFlights.routes) == nil and #PersonalAddonFlights.log == 0)
end

-- What a store of that shape binds as, in a FlightTimes of its own.
local function bindWith(saved)
    local kept = PersonalAddonFlights
    PersonalAddonFlights = saved
    local copy = setmetatable({}, { __index = ns })
    loadInto(copy, "Core/FlightTimes.lua")
    local mark = #HARNESS.chat
    local outcome = copy.FlightTimes.Bind()
    local stored = PersonalAddonFlights
    PersonalAddonFlights = kept
    return outcome, stored, chatSince(mark)
end

local function storeChecks()
    fresh()
    local Times = ns.FlightTimes
    local outcome, stored, chat = bindWith(nil)
    check("T8 a fresh store is silent", outcome == Times.BIND.FRESH and chat == "" and type(stored.routes) == "table", chat)
    outcome, stored = bindWith({ formatVersion = 2, routes = { ["21-17"] = { 262, 264 } }, log = { { flown = 9 } }, track = { "junk" } })
    check("T8 a sound one is kept, and what is not the store's own is dropped", outcome == Times.BIND.KEPT
        and concat(stored.routes["21-17"], " ") == "262 264" and #stored.log == 1 and stored.track == nil)
    outcome, stored, chat = bindWith({ formatVersion = 1, routes = { ["21-17"] = 262, ["17-76"] = "fast", ["10-11"] = 111.8 }, track = {} })
    check("T11 Phase 30's store is converted, silently: each time is the first of its route's", outcome == Times.BIND.CONVERTED
        and stored.formatVersion == 2 and joined(stored.routes["21-17"]) == "262" and joined(stored.routes["10-11"]) == "111.8"
        and type(stored.routes["21-17"]) == "table"
        and stored.routes["17-76"] == nil and stored.track == nil and #stored.log == 0 and chat == "", outcome)
    local outcomes = {}
    for index, saved in ipairs({ "junk", 5, {}, { formatVersion = 2 }, { formatVersion = 2, routes = 5 },
        { formatVersion = 3, routes = { ["21-17"] = { 262 } } } }) do
        outcome, stored = bindWith(saved)
        outcomes[index] = outcome .. tostring(type(stored) == "table" and type(stored.routes) == "table"
            and next(stored.routes) == nil)
    end
    check("T8 any other shape is reset", concat(outcomes, " ") == "Resettrue Resettrue Resettrue Resettrue Resettrue Resettrue",
        concat(outcomes, " "))

    local routes = PersonalAddonFlights.routes
    routes["17-76"] = { 91 }
    local malformed, dropped = counter("flightTimes", "malformed"), 0
    for _, value in ipairs({ "fast", 262, { "fast" }, { -5 }, { 0, 4000 }, { math.huge }, { 0 / 0 }, {} }) do
        routes["21-17"] = value
        local expected = Times.Expect({ 21, 17 })
        if expected and expected.source == Times.SOURCE.CALCULATED and routes["21-17"] == nil then
            dropped = dropped + 1
        end
    end
    check("T8 malformed times are dropped as they are read, counted, and the calculated one stands", dropped == 8
        and counter("flightTimes", "malformed") == malformed + 8, format("%d, %d", dropped, counter("flightTimes", "malformed") - malformed))
    local counts = {}
    for index, value in ipairs({ "fast", 5, true, { "fast", 262 }, { 262, 264 } }) do
        routes["21-17"] = value
        local ok, many, flights = pcall(Times.Count)
        counts[index] = ok and many .. "/" .. flights or "raised"
    end
    check("T8 a count takes no such value for a flight, and raises for none", concat(counts, " ") == "2/1 2/1 2/1 2/2 2/3", concat(counts, " "))
    routes["21-17"] = { [1] = 260, [3] = 264 }
    Times.Expect({ 21, 17 })
    check("T8 a list with a hole is read up to it", joined(routes["21-17"]) == "260", joined(routes["21-17"]))
    routes["21-17"] = { 260, "fast", 264 }
    check("T8 one among sound ones goes alone, and does not stand in the way of a new one", Times.Keep({ 21, 17 }, 270)
        == Times.KEEP.KEPT and concat(routes["21-17"], " ") == "260 264 270", type(routes["21-17"]) == "table" and concat(routes["21-17"], " "))
    check("T8 and the others stand", concat(PersonalAddonFlights.routes["17-76"], " ") == "91")
end

-- W: the watch ------------------------------------------------------------------------------------------------------------

-- The session's own login, before anything else.
local function loginChecks()
    check("T8 a first load says nothing of the flight times", not has(chatSince(0), "flight times"))
    check("W1 the watch looks after a login", watch().ticking and watch().followers == 2)
    run(10.5)
    local reads = flight().taxiReads
    check("W1 and stops within ten seconds", not watch().ticking)
    run(5)
    check("W1 after which no client read follows", reads > 0 and flight().taxiReads == reads, flight().taxiReads - reads)
end

local function boardingChecks()
    fresh()
    local takeOffs = counter("flight", "takeOffs")
    HARNESS.openFlightMap()
    pick(REVANTUSK)
    run(1)
    check("W2 a pick is not yet a flight", ns.Flight.Current() == nil and counter("flight", "takeOffs") == takeOffs)
    flight().onTaxi = true
    run(0.24)
    local current = ns.Flight.Current()
    check("W2 the take-off is seen within a quarter of a second, with its three stops", stopsOf(current) == "21-17-76",
        stopsOf(current))
    run(2)
    check("W2 one take-off", counter("flight", "takeOffs") == takeOffs + 1 and ns.Flight.Current() == current)
    check("W2 the names are the map's", current ~= nil and concat(current.names, "|")
        == "Kargath, Badlands|Hammerfall, Arathi|Revantusk Village, The Hinterlands")
    land()

    local neverLeft = counter("flight", "neverLeft")
    HARNESS.openFlightMap()
    pick(REVANTUSK)
    run(10.5)
    check("W3 a pick that never leaves is dropped after ten seconds, and counted", not watch().ticking
        and watch().pick == nil and counter("flight", "neverLeft") == neverLeft + 1)
    HARNESS.pickFlight(HAMMERFALL)
    pick(REVANTUSK)
    flight().onTaxi = true
    run(0.3)
    check("W3 a second pick replaces the first", stopsOf(ns.Flight.Current()) == "21-17-76", stopsOf(ns.Flight.Current()))
    land()
    pick(REVANTUSK)
    run(6)
    HARNESS.fire("PLAYER_CONTROL_LOST")
    run(5)
    flight().onTaxi = true
    run(0.3)
    current = ns.Flight.Current()
    check("W3 a pick made eleven seconds before a flight is not that flight's", current ~= nil and current.stops == nil,
        stopsOf(current))
end

local function unreadChecks()
    fresh()
    local current = takeOff(REVANTUSK)
    local unread, landings = counter("flight", "taxiUnread"), counter("flight", "landings")
    for index, answer in ipairs({ HARNESS.SECRET, "raise" }) do
        flight().onTaxi = answer
        run(2)
        check("W4 an unread answer lands nobody, and counts once for as long as it lasts", ns.Flight.Current() == current
            and counter("flight", "landings") == landings and counter("flight", "taxiUnread") == unread + index,
            counter("flight", "taxiUnread") - unread)
        flight().onTaxi = true
        run(0.3)
    end
    flight().onTaxi = nil
    run(1)
    check("W4 nor does one that is nil", ns.Flight.Current() == current)
    land()
    flight().onTaxi = HARNESS.SECRET
    HARNESS.fire("PLAYER_CONTROL_LOST")
    run(10.5)
    check("W4 unread while boarding, the watch still stops", not watch().ticking)
end

local function mapChecks()
    fresh()
    HARNESS.openFlightMap()
    local nodes, routes = flight().nodes, flight().routes
    nodes[6] = { slotIndex = 6, nodeID = 66, name = HARNESS.SECRET, state = 1 }
    nodes[7] = { slotIndex = 7, nodeID = 67, name = "By a Slot That Is Not There", state = 1 }
    nodes[8] = { slotIndex = 8, nodeID = 68, name = "That Ends Elsewhere", state = 1 }
    routes[6], routes[7], routes[8] = { 1, 6 }, { 1, 99, 7 }, { 1, 2 }
    -- Slots 9 to 32: one route of 24 stops, and one of 25.
    local longest, tooLong = { 1 }, { 1, 2 }
    for slot = 9, 32 do
        nodes[slot] = { slotIndex = slot, nodeID = 1000 + slot, name = "Stop " .. slot, state = 1 }
        if slot >= 10 then
            longest[#longest + 1] = slot
        end
        if slot <= 31 then
            tooLong[#tooLong + 1] = slot
        end
    end
    routes[32], routes[31] = longest, tooLong
    nodes[33] = { slotIndex = HARNESS.SECRET, nodeID = 90, name = "No Slot", state = 1 }
    HARNESS.fire("TAXIMAP_OPENED", 1)
    local read = watch().routes or {}
    check("W5 a direct route, and one by a stop", stopsOf(read[2]) == "21-17" and stopsOf(read[3]) == "21-17-76")
    check("W5 through a slot that is not on the map, or ending elsewhere, a route is left out", read[7] == nil and read[8] == nil)
    check("W5 one of 24 stops is kept, and one of 25 is not", #longest == 24 and #tooLong == 25 and read[32] ~= nil
        and #read[32].stops == 24 and read[31] == nil)
    check("W5 a point nothing leads to has none", read[5] == nil and read[1] == nil)
    check("W5 a withheld name is empty", read[6] ~= nil and read[6].names[2] == "")
    flight().types[2] = "DISTANT"
    HARNESS.fire("TAXIMAP_OPENED", 1)
    read = watch().routes or {}
    check("W5 a point the player has not discovered is known for one, on the way and at the end", read[3].undiscovered[2] == true
        and read[3].undiscovered[3] == nil and read[2].undiscovered[2] == true)
    local unknownTypes = 0
    for _, answer in ipairs({ HARNESS.SECRET, "raise", 5, "REACHABLE" }) do
        flight().types[2] = answer
        HARNESS.fire("TAXIMAP_OPENED", 1)
        unknownTypes = unknownTypes + (watch().routes[3].undiscovered[2] == nil and 1 or 0)
    end
    local typeOf = TaxiNodeGetType
    TaxiNodeGetType, flight().types[2] = nil, "DISTANT"
    HARNESS.fire("TAXIMAP_OPENED", 1)
    TaxiNodeGetType = typeOf
    check("W5 any other, and one whose type does not read, counts as discovered", unknownTypes == 4 and watch().routes[3].undiscovered[2] == nil,
        unknownTypes)

    for index, answer in ipairs({ HARNESS.SECRET, "raise" }) do
        HARNESS.openFlightMap()
        local unread = counter("flight", "mapsUnread")
        if index == 1 then
            flight().mapId = answer
        else
            flight().mapId, flight().nodes = 1464, answer
        end
        HARNESS.fire("TAXIMAP_OPENED", 1)
        check("W5 a map that does not read after one that did leaves no route, and is counted", watch().routes == nil
            and counter("flight", "mapsUnread") == unread + 1)
        pick(REVANTUSK)
        flight().onTaxi = true
        run(0.3)
        local current = ns.Flight.Current()
        check("W5 and its flight has no stops", current ~= nil and current.stops == nil, stopsOf(current))
        land()
    end
end

local function unpickedChecks()
    fresh()
    local noTime, unknown = counter(COUNTDOWN, "noTime"), counter("flight", "routesUnknown")
    HARNESS.fire("PLAYER_CONTROL_LOST")
    flight().onTaxi = true
    run(0.3)
    local current = ns.Flight.Current()
    check("W6 a flight nobody picked has no stops", current ~= nil and current.stops == nil
        and counter("flight", "routesUnknown") == unknown + 1)
    check("W6 and both features are told", counter(COUNTDOWN, "noTime") == noTime + 1 and camera().flying == true)

    -- A client that refuses two of the watch's events: Dispatch says so, and a pick still begins the watch.
    fresh()
    slash("off " .. COUNTDOWN)
    slash("off " .. CAMERA)
    HARNESS.refusedEvents = { TAXIMAP_OPENED = true, PLAYER_CONTROL_LOST = true }
    slash("on " .. COUNTDOWN)
    slash("on " .. CAMERA)
    HARNESS.refusedEvents = {}
    run(11, nil, TICK)
    HARNESS.openFlightMap()
    pick(REVANTUSK)
    flight().onTaxi = true
    run(0.3)
    current = ns.Flight.Current()
    check("W6 with the map's event refused, a pick is still seen, and its flight has no stops", current ~= nil
        and current.stops == nil and camera().flying and not boxShown() and featureState(COUNTDOWN) == STATE.ENABLED)
    land()
    slash("off " .. COUNTDOWN)
    slash("off " .. CAMERA)
end

local function hookChecks()
    fresh()
    for _ = 1, 3 do
        for _, word in ipairs({ "off", "on" }) do
            slash(word .. " " .. COUNTDOWN)
            slash(word .. " " .. CAMERA)
        end
    end
    HARNESS.openFlightMap()
    local picks = counter("flight", "picks")
    pick(REVANTUSK)
    check("W7 the hook is made once, over three cycles of off and on", counter("flight", "picks") == picks + 1,
        counter("flight", "picks") - picks)
    check("W7 and the game's own call still runs", flight().taken == REVANTUSK)
    fresh()
    slash("off " .. COUNTDOWN)
    slash("off " .. CAMERA)
    HARNESS.openFlightMap()
    pick(REVANTUSK)
    check("W7 with nobody following, a pick is not noted", counter("flight", "picks") == picks + 1 and watch().pick == nil
        and not watch().ticking, counter("flight", "picks") - picks)
    slash("on " .. COUNTDOWN)
    slash("on " .. CAMERA)
    flight().onTaxi = true
    run(0.3)
    local current = ns.Flight.Current()
    check("W7 nor used later", current ~= nil and current.stops == nil, stopsOf(current))
end

local function followerChecks()
    fresh()
    slash("off " .. CAMERA)
    local current = takeOff(REVANTUSK)
    slash("on " .. CAMERA)
    check("W9 a feature turned on in flight is told before Follow returns", camera().flying == true)
    local heard = {}
    ns.Flight.Follow("probe", { tookOff = function(told, justNow)
        heard[#heard + 1] = { told, justNow }
    end, landed = function() end })
    check("W9 of that flight, and that it did not just begin", #heard == 1 and heard[1][1] == current and heard[1][2] == false)

    local secondHeard = 0
    ns.Flight.Follow("probe-one", { tookOff = function() end, landed = function() end, ticked = function()
        ns.Flight.Release("probe-two")
    end })
    ns.Flight.Follow("probe-two", { tookOff = function() end, landed = function() end, ticked = function()
        secondHeard = secondHeard + 1
    end })
    run(0.5)
    check("W9 one turned off by the listener before it hears nothing more", secondHeard == 0 and watch().followers == 4,
        secondHeard)
    for _, featureId in ipairs({ "probe", "probe-one" }) do
        ns.Flight.Release(featureId)
    end

    -- A listener that raises, at a take-off and while its feature is being enabled.
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "raised following a flight"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "FAULTED: enable raised"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "deliberate"
    fresh()
    local expect = ns.FlightTimes.Expect
    ns.FlightTimes.Expect = function()
        error("deliberate")
    end
    takeOff(REVANTUSK)
    check("W9 a listener that raises faults its own feature alone", featureState(COUNTDOWN) == STATE.FAULTED
        and featureState(CAMERA) == STATE.ENABLED and camera().flying and watch().followers == 1, featureState(COUNTDOWN))
    slash("off " .. COUNTDOWN)
    slash("on " .. COUNTDOWN)
    ns.FlightTimes.Expect = expect
    check("W9 one that raises while its feature is being enabled leaves it faulted and released", featureState(COUNTDOWN)
        == STATE.FAULTED and watch().followers == 1 and not box().enabled, featureState(COUNTDOWN))
    check("W9 with the breakdown back", breakdownShown() and not ns.DamageBreakdown.Inspect().standingAside)

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "the flight watch raised"
    fresh()
    local speedFactor = ns.FlightTimes.SpeedFactor
    ns.FlightTimes.SpeedFactor = function()
        error("deliberate")
    end
    takeOff(REVANTUSK)
    ns.FlightTimes.SpeedFactor = speedFactor
    check("W9 an error in the watch faults both", featureState(COUNTDOWN) == STATE.FAULTED
        and featureState(CAMERA) == STATE.FAULTED and watch().followers == 0 and not watch().ticking,
        featureState(COUNTDOWN) .. " " .. featureState(CAMERA))

    fresh()
    HARNESS.openFlightMap()
    local faults, boarding = counter("flight", "hookFaults"), ns.FLIGHT_BOARDING_SECONDS
    ns.FLIGHT_BOARDING_SECONDS = nil
    local clicked = pcall(HARNESS.pickFlight, REVANTUSK)
    ns.FLIGHT_BOARDING_SECONDS = boarding
    check("W9 an error in a hook is counted, goes no further, and faults nothing", clicked
        and counter("flight", "hookFaults") == faults + 1 and featureState(COUNTDOWN) == STATE.ENABLED)
end

local function inFlightChecks()
    fresh()
    local current = takeOff(REVANTUSK)
    local picks, reading = counter("flight", "picks"), boxAt(50).time
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, false)
    HARNESS.fire("PLAYER_CONTROL_LOST")
    HARNESS.pickFlight(HAMMERFALL)
    check("W10 a loading screen, a loss of control and a pick in flight change nothing", ns.Flight.Current() == current
        and counter("flight", "picks") == picks and watch().pick == nil and box().time == reading and boxShown())
    run(1)
    check("W10 nor after it", ns.Flight.Current() == current and stopsOf(current) == "21-17-76"
        and box().heading == "Hammerfall : Revantusk Village", box().heading)
    land()
    check("W10 and the watch stops at landing", not watch().ticking)
end

-- Kargath to the Sepulcher by Hammerfall and Tarren Mill, picked and flown. A slot whose number is in undiscovered
-- is a place the player has not found.
local SEPULCHER, TARREN_MILL_ID, SEPULCHER_ID = 7, 13, 10
local function takeOffFar(undiscovered)
    HARNESS.openFlightMap()
    HARNESS.flyOver(KARGATH_ID)
    local nodes = flight().nodes
    nodes[6] = { slotIndex = 6, nodeID = TARREN_MILL_ID, name = "Tarren Mill, Hillsbrad", state = 1 }
    nodes[7] = { slotIndex = 7, nodeID = SEPULCHER_ID, name = "The Sepulcher, Silverpine Forest", state = 1 }
    flight().routes[7] = { 1, 2, 6, 7 }
    for _, slot in ipairs(undiscovered or {}) do
        flight().types[slot] = "DISTANT"
    end
    HARNESS.fire("TAXIMAP_OPENED", 1)
    pick(SEPULCHER)
    run(0.5)
    flight().onTaxi = true
    run(TICK + 2 * FRAME)
    return ns.Flight.Current()
end

-- W11: which stop is next, by where the mount is.
local function stopWatchChecks()
    fresh()
    local Flight = ns.Flight
    local current = takeOffFar()
    local passed, lost = counter("flight", "stopsPassed"), counter("flight", "stopsLost")
    check("W11 at take-off the first stop is ahead, and the flight lands at the last", Flight.StopAhead(current) == 2
        and Flight.LandsAt(current) == 4)
    flyBy(HAMMERFALL_ID, 1500)
    flyBy(HAMMERFALL_ID, 101)
    check("W11 101 yards from it, still", Flight.StopAhead(current) == 2 and current.nearest == 101, current.nearest)
    flyBy(HAMMERFALL_ID, 99)
    check("W11 99 yards from it, the next one is", Flight.StopAhead(current) == 3 and counter("flight", "stopsPassed") == passed + 1,
        Flight.StopAhead(current))
    flyBy(HAMMERFALL_ID, 0)
    check("W11 and it stays so", Flight.StopAhead(current) == 3 and current.nearest > 1000, current.nearest)
    local ahead = {}
    for index, yards in ipairs({ 230, 199, 160, 170, 179.9, 180 }) do
        flyBy(TARREN_MILL_ID, 0, yards)
        ahead[index] = tostring(Flight.StopAhead(current))
    end
    check("W11 one passed at 160 yards is behind once it is 20 further away", concat(ahead, " ") == "3 3 3 3 3 nil"
        and Flight.LandsAt(current) == 4, concat(ahead, " "))
    land()
    current = takeOffFar()
    for _, yards in ipairs({ 260, 201, 260, 900 }) do
        flyBy(HAMMERFALL_ID, yards)
    end
    check("W11 one the mount never came within 200 yards of is still ahead", Flight.StopAhead(current) == 2)
    flyBy(TARREN_MILL_ID)
    check("W11 and a later one does not take it along", Flight.StopAhead(current) == 2, Flight.StopAhead(current))
    check("W11 (nothing was lost)", counter("flight", "stopsLost") == lost)
    land()

    for index, answer in ipairs({ HARNESS.SECRET, "raise" }) do
        current = takeOffFar()
        flight().position = answer
        run(TICK + FRAME)
        check("W11 a position that does not read, once: no stop ahead for the rest of the flight, and it is counted",
            Flight.StopAhead(current) == nil and counter("flight", "stopsLost") == lost + index, counter("flight", "stopsLost") - lost)
        flyBy(HAMMERFALL_ID, 1500)
        check("W11 it still lands at the last stop, until one is asked for", Flight.StopAhead(current) == nil
            and Flight.LandsAt(current) == 4 and counter("flight", "stopsLost") == lost + index)
        HARNESS.askStop()
        run(TICK + FRAME)
        check("W11 and then nothing says where", Flight.LandsAt(current) == nil)
        land()
    end
    local readPosition = UnitPosition
    UnitPosition = nil
    current = takeOffFar()
    run(TICK + FRAME)
    check("W11 nor does it on a client without the read", Flight.StopAhead(current) == nil and counter("flight", "stopsLost") == lost + 3)
    UnitPosition = readPosition
    land()
    HARNESS.openFlightMap()
    flight().nodes[6] = { slotIndex = 6, nodeID = 66, name = "Far Place, Far Away", state = 1 }
    flight().routes[6] = { 1, 4, 6 }
    HARNESS.fire("TAXIMAP_OPENED", 1)
    pick(6)
    flight().onTaxi = true
    run(0.5)
    check("W11 a stop whose place the table lacks: the same", Flight.StopAhead(ns.Flight.Current()) == nil
        and counter("flight", "stopsLost") == lost + 4)
    land()

    current = takeOffFar({ 2 })
    check("W12 a stop the player has not discovered is passed over for the next one", Flight.StopAhead(current) == 3
        and Flight.LandsAt(current) == 4 and current.nextStop == 2)
    HARNESS.askStop()
    run(TICK + FRAME)
    check("W12 where a stop asked for lands", Flight.LandsAt(current) == 3)
    land(TARREN_MILL_ID)
    current = takeOffFar({ 2, 6 })
    check("W12 with none discovered there is none, and a stop asked for is the last", Flight.StopAhead(current) == nil
        and Flight.LandsAt(current) == 4)
    HARNESS.askStop()
    run(TICK + FRAME)
    check("W12 (asked)", Flight.LandsAt(current) == 4)
    land()
end

-- W13: after Request Stop, and where a flight ended.
local function landingPlaceChecks()
    fresh()
    local Flight = ns.Flight
    local current = takeOffFar()
    flyBy(HAMMERFALL_ID, 300, 400)
    HARNESS.askStop()
    run(TICK + FRAME)
    check("W13 a stop asked for on the first leg is that leg's, and its distance is noted", Flight.LandsAt(current) == 2
        and current.asked.stop == HAMMERFALL_ID and current.asked.yards == 500, current.asked and current.asked.yards)
    for _, yards in ipairs({ 90, 0, 150, 399 }) do
        flyBy(HAMMERFALL_ID, yards)
    end
    check("W13 coming near it says nothing: the mount circles in", Flight.LandsAt(current) == 2 and current.nextStop == 2)
    flyBy(HAMMERFALL_ID, 400)
    check("W13 400 yards past it, the game has flown on: the next one", Flight.LandsAt(current) == 3, Flight.LandsAt(current))
    check("W13 what was asked is noted once", current.asked.stop == HAMMERFALL_ID and current.asked.yards == 500)
    land(TARREN_MILL_ID)
    check("W13 it ended at the third", current.landedStop == 3, current.landedStop)

    local endings, elsewhere = {}, counter("flight", "landedElsewhere")
    for index, place in ipairs({ { HAMMERFALL_ID, 99 }, { HAMMERFALL_ID, 101 }, { SEPULCHER_ID, 0 }, { KARGATH_ID, 0 } }) do
        current = takeOffFar()
        HARNESS.flyOver(place[1], place[2])
        flight().onTaxi = false
        run(TICK + 2 * FRAME)
        endings[index] = tostring(current.landedStop)
    end
    check("W13 within 100 yards of a stop it ended there; elsewhere at none of them, which is counted", concat(endings, " ")
        == "2 false 4 1" and counter("flight", "landedElsewhere") == elsewhere + 1, concat(endings, " "))
    current = takeOffFar()
    flight().position, flight().onTaxi = HARNESS.SECRET, false
    run(TICK + 2 * FRAME)
    check("W13 with no position nothing says", current.landedAt ~= nil and current.landedStop == nil)

    -- Kargath to a far place by one without a place, over legs the table lacks.
    local function takeOffUnplaced()
        HARNESS.openFlightMap()
        HARNESS.flyOver(KARGATH_ID)
        flight().nodes[6] = { slotIndex = 6, nodeID = SEPULCHER_ID, name = "The Sepulcher, Silverpine Forest", state = 1 }
        flight().routes[6] = { 1, 4, 6 }
        HARNESS.fire("TAXIMAP_OPENED", 1)
        pick(6)
        flight().onTaxi = true
        run(0.5)
        return ns.Flight.Current()
    end
    endings = {}
    for index, id in ipairs({ KARGATH_ID, SEPULCHER_ID, HAMMERFALL_ID }) do
        current = takeOffUnplaced()
        land(id)
        endings[index] = tostring(current.landedStop)
    end
    check("W13 a stop without a place does not hide the others; at none of those, nothing says", concat(endings, " ") == "1 3 nil",
        concat(endings, " "))

    -- What a request is noted as.
    local function asked(place, before)
        current = takeOffFar()
        for _, step in ipairs(before or {}) do
            step()
        end
        HARNESS.flyOver(place[1], place[2], place[3])
        HARNESS.askStop()
        run(TICK + FRAME)
        local noted = format("%s %s", tostring(current.asked.stop), tostring(current.asked.yards))
        land()
        return noted
    end
    local noted = asked({ SEPULCHER_ID, 300, 400 }, { function() flyBy(HAMMERFALL_ID, 50) end, function() flyBy(TARREN_MILL_ID, 50) end })
    check("W13 a request on the last leg is for the destination", noted == "10 500", noted)
    noted = asked({ HAMMERFALL_ID, 300, 400 }, { function() flight().position = HARNESS.SECRET run(TICK + FRAME) end })
    check("W13 one after the position was lost says neither", noted == "nil nil", noted)
    current = takeOffFar()
    flyBy(HAMMERFALL_ID, 1000)
    HARNESS.askStop()
    HARNESS.flyOver(HAMMERFALL_ID, 60, 80)
    flight().onTaxi = false
    run(TICK + 2 * FRAME)
    check("W13 one that the landing follows before a tick is noted there", current.landedStop == nil or current.landedStop == 2
        and current.asked ~= nil and current.asked.stop == HAMMERFALL_ID and current.asked.yards == 100, current.asked and current.asked.yards)
end

-- B: the box ----------------------------------------------------------------------------------------------------------------

local function readingChecks()
    fresh()
    local shown = counter(COUNTDOWN, "shown")
    takeOff(REVANTUSK)
    check("B1 at take-off: Hammerfall : Revantusk Village, and 5:53 to the second", boxShown()
        and box().placeText.text == "Hammerfall : Revantusk Village" and box().timeText.text == "5:53"
        and counter(COUNTDOWN, "shown") == shown + 1, format("%s %s", tostring(box().placeText.text), tostring(box().timeText.text)))
    check("B1 100 seconds on, 4:13", boxAt(100).timeText.text == "4:13", box().timeText.text)
    check("B1 11.2 seconds before the end, 0:12", boxAt(341.67).timeText.text == "0:12", box().timeText.text)
    check("B1 late, 0:00 and still shown", boxAt(360).timeText.text == "0:00" and boxShown(), box().timeText.text)
    landAt(362)

    takeOff(HAMMERFALL)
    check("B1 a direct flight names its one place", box().placeText.text == "Hammerfall" and box().timeText.text == "4:23",
        format("%s %s", tostring(box().placeText.text), tostring(box().timeText.text)))
    land()
end

local function placeChecks()
    fresh()
    takeOff(REVANTUSK)
    local panel = ns.DamageBreakdown.Frame()
    local function at(frame, corner, up)
        local point = box().box.points[1]
        return #box().box.points == 1 and point[1] == "BOTTOMLEFT" and point[2] == frame and point[3] == corner
            and point[4] == 0 and near(point[5], up, 1e-9)
    end
    check("B2 its bottom left corner is the breakdown's", at(panel, "BOTTOMLEFT", 0), tostring(box().box.points[1][3]))
    set(BREAKDOWN, "scale", 1.5)
    run(TICK + FRAME)
    check("B2 at its own Size, whatever the breakdown's scale, and at every window's opacity", box().box.scale == 1
        and near(box().background.alpha, 0.9, 1e-9), format("%s %s", tostring(box().box.scale), tostring(box().background.alpha)))
    slash("off " .. BREAKDOWN)
    run(TICK + FRAME)
    check("B2 the breakdown off: 8 above the player frame, the same size and opacity", at(PlayerFrame, "TOPLEFT", 8)
        and box().box.scale == 1 and near(box().background.alpha, 0.9, 1e-9), tostring(box().box.points[1][5]))
    local player = PlayerFrame
    PlayerFrame = nil
    run(TICK + FRAME)
    check("B2 no player frame: the centre of the screen", at(UIParent, "CENTER", 0))
    PlayerFrame = player
    slash("on " .. BREAKDOWN)
    run(TICK + FRAME)
    check("B2 the breakdown on again: in its place", at(panel, "BOTTOMLEFT", 0))
    land()
end

-- What the box says, as "heading 1:23".
local function says()
    return format("%s %s", tostring(box().heading), tostring(box().time))
end

local function stopChecks()
    fresh()
    takeOffFar()
    -- By Hammerfall at 262.7 seconds and Tarren Mill at 379.1 to the Sepulcher at 453.3.
    check("B3 of two stops on the way, the next one is named", says() == "Hammerfall : The Sepulcher 7:34", says())
    boxAt(253)
    flyBy(HAMMERFALL_ID, 90)
    check("B3 past it the second, with the time still the destination's", says() == "Tarren Mill : The Sepulcher 3:21", says())
    boxAt(373)
    flyBy(TARREN_MILL_ID, 90)
    check("B3 past the last, the destination alone", says() == "The Sepulcher 1:21", says())
    land()

    takeOffFar({ 2 })
    check("B3 a stop the player has not discovered is not named", box().heading == "Tarren Mill : The Sepulcher", says())
    land()

    takeOff(REVANTUSK)
    boxAt(30)
    local asked = counter("flight", "stopsAsked")
    HARNESS.askStop()
    HARNESS.askStop()
    boxAt(31)
    check("B3 a stop asked for on the first leg: Hammerfall alone, and its time", says() == "Hammerfall 3:52"
        and counter("flight", "stopsAsked") == asked + 1, says())
    flyBy(HAMMERFALL_ID, 90)
    boxAt(266)
    check("B3 near it, and late, still that stop", says() == "Hammerfall 0:00", says())
    flyBy(HAMMERFALL_ID, 500)
    check("B3 flown on past it, the destination", says() == "Revantusk Village 1:27", says())
    land()
    takeOff(REVANTUSK)
    boxAt(300)
    flyBy(HAMMERFALL_ID, 90)
    HARNESS.askStop()
    boxAt(301)
    check("B3 asked for on the last leg: the destination", says() == "Revantusk Village 0:52", says())
    land()

    flight().known = true
    takeOff(REVANTUSK)
    boxAt(30)
    HARNESS.askStop()
    boxAt(31)
    -- 262.7 / 1.2 is 218.9.
    check("B3 with Frequent Flier, the stop's time is shorter too", says() == "Hammerfall 3:08", says())
    land()
    flight().known = false

    takeOff(REVANTUSK)
    flight().position = HARNESS.SECRET
    run(TICK + FRAME)
    check("B3 with no position to go by, the destination alone, and its time", says() == "Revantusk Village 5:53", says())
    HARNESS.askStop()
    run(TICK + FRAME)
    check("B3 and after a stop nothing says where it will land: no box, and the breakdown is back", not boxShown()
        and breakdownShown() and not ns.DamageBreakdown.Inspect().standingAside)
    land()

    -- Kargath to a far place by one the table lacks, flown before.
    ns.FlightTimes.Keep({ 21, 9999, 66 }, 300)
    HARNESS.openFlightMap()
    flight().nodes[6] = { slotIndex = 6, nodeID = 66, name = "Far Place, Far Away", state = 1 }
    flight().routes[6] = { 1, 4, 6 }
    HARNESS.fire("TAXIMAP_OPENED", 1)
    pick(6)
    flight().onTaxi = true
    run(0.3)
    check("B3 a route with a leg the table lacks shows its flown time", boxShown() and box().time == "5:00", says())
    HARNESS.askStop()
    run(0.3)
    check("B3 but not when a stop would be reached: no box, and the breakdown is back", not boxShown()
        and breakdownShown() and not ns.DamageBreakdown.Inspect().standingAside)
    run(2)
    check("B3 for the rest of the flight", not boxShown() and breakdownShown())
    land()

    -- The Sepulcher has a place, and no leg from Kargath.
    ns.FlightTimes.Keep({ 21, 10, 76 }, 300)
    HARNESS.openFlightMap()
    HARNESS.flyOver(KARGATH_ID)
    flight().nodes[6] = { slotIndex = 6, nodeID = SEPULCHER_ID, name = "The Sepulcher, Silverpine Forest", state = 1 }
    flight().routes[3] = { 1, 6, 3 }
    HARNESS.fire("TAXIMAP_OPENED", 1)
    pick(REVANTUSK)
    flight().onTaxi = true
    run(0.5)
    check("B3 so with a stop whose place is known, and the way there is not", says() == "The Sepulcher : Revantusk Village 5:00", says())
    HARNESS.askStop()
    run(0.3)
    check("B3 (asked for)", not boxShown() and breakdownShown() and ns.Flight.LandsAt(ns.Flight.Current()) == 2)
    land()
end

local function keepingChecks()
    fresh()
    -- The times kept of a route, or "none".
    local function kept(route)
        return concat(PersonalAddonFlights.routes[route] or { "none" }, " ")
    end
    local function lastNoted()
        return PersonalAddonFlights.log[#PersonalAddonFlights.log]
    end
    takeOff(REVANTUSK)
    landAt(352, true)
    check("B4 after the test flight 352.0 is kept", kept("21-17-76") == "352", kept("21-17-76"))
    local noted = lastNoted()
    check("B12 and noted: 5:53 shown, 352 seconds flown, landed at 76", #PersonalAddonFlights.log == 1 and noted.route == "21-17-76"
        and noted.shown == 353 and noted.flown == 352 and noted.landedAt == REVANTUSK_ID and noted.whole == true
        and noted.resumed == false and noted.asked == nil and noted.speedFactor == 1 and noted.endedOn == HARNESS.epoch)
    takeOff(REVANTUSK)
    check("B4 and the next one counts from it", box().expected.source == ns.FlightTimes.SOURCE.FLOWN and boxAt(100).time == "4:12",
        box().time)
    landAt(362)
    check("B4 its own time is the second of two", kept("21-17-76") == "352 362", kept("21-17-76"))
    flight().known = true
    takeOff(REVANTUSK)
    check("B4 a character with Frequent Flier sees the average, 357, over 1.2: 4:58", box().time == "4:58", box().time)
    landAt(294)
    check("B4 whose own flight is kept as if without it", kept("21-17-76"):match("^352 362 352%.8$") ~= nil and lastNoted().flown == 294
        and lastNoted().speedFactor == 1.2, kept("21-17-76"))
    flight().known = false
    ns.FlightTimes.Forget()

    takeOff(REVANTUSK)
    boxAt(30)
    flyBy(HAMMERFALL_ID, 300, 400)
    HARNESS.askStop()
    landAt(262, false, HAMMERFALL_ID)
    noted = lastNoted()
    check("B5 a flight that a stop ended on the way is not kept, and is noted with it", kept("21-17-76") == "none"
        and kept("21-17") == "none" and noted.landedAt == HAMMERFALL_ID and noted.whole == false
        and noted.asked.stop == HAMMERFALL_ID and noted.asked.yards == 500, noted.asked and noted.asked.yards)
    takeOff(REVANTUSK)
    boxAt(30)
    HARNESS.askStop()
    landAt(350)
    check("B5 one that flew on to its destination is, though a stop was asked for", kept("21-17-76") == "350" and lastNoted().whole == true,
        kept("21-17-76"))
    ns.FlightTimes.Forget()
    takeOff(REVANTUSK)
    boxAt(30)
    HARNESS.flyOver(HAMMERFALL_ID, 2000)
    flight().onTaxi = false
    run(TICK + 2 * FRAME)
    check("B5 one that ended at none of its stops is not", kept("21-17-76") == "none" and lastNoted().landedAt == nil
        and lastNoted().whole == false)
    for index, asks in ipairs({ false, true }) do
        ns.FlightTimes.Forget()
        takeOff(REVANTUSK)
        boxAt(300)
        if asks then
            HARNESS.askStop()
        end
        flight().position, flight().onTaxi = HARNESS.SECRET, false
        run(TICK + 2 * FRAME)
        check("B5 with no position, a flight is whole unless a stop was asked for", (kept("21-17-76") == "none") == asks
            and lastNoted().whole == not asks, kept("21-17-76"))
    end
    ns.FlightTimes.Forget()
    takeOff(REVANTUSK)
    landAt(200)
    check("B5 a time far from the calculated one is kept too", kept("21-17-76") == "200", kept("21-17-76"))
    for index = 1, 22 do
        takeOff(HAMMERFALL)
        landAt(5 + index)
    end
    local log = PersonalAddonFlights.log
    check("B12 the log holds the last twenty", #log == 20 and near(log[1].flown, 8, 0.05) and near(log[20].flown, 27, 0.05)
        and #PersonalAddonFlights.routes["21-17"] == 10, format("%d, from %s", #log, tostring(log[1].flown)))
    local fields = {}
    for name in pairs(log[20]) do
        fields[#fields + 1] = name
    end
    table.sort(fields)
    check("B12 and says nothing of who flew", concat(fields, " ") == "endedOn flown landedAt resumed route shown speedFactor whole",
        concat(fields, " "))
    ns.FlightTimes.Forget()

    local noTime = counter(COUNTDOWN, "noTime")
    takeOff(UNKNOWN_PLACE)
    check("B6 no known time: no box, and it is counted", not boxShown() and box().heading == nil
        and counter(COUNTDOWN, "noTime") == noTime + 1)
    landAt(120)
    check("B6 but the flight's own is kept, and noted with none shown", kept("21-9999") == "120" and lastNoted().shown == nil
        and lastNoted().flown == 120, kept("21-9999"))
    takeOff(UNKNOWN_PLACE)
    check("B6 and shown the next time", boxShown() and says() == "New Place 2:00", says())
    land()
    local noted = #PersonalAddonFlights.log
    HARNESS.fire("PLAYER_CONTROL_LOST")
    flight().onTaxi = true
    run(0.3)
    check("B6 no stops: no box", ns.Flight.Current() ~= nil and not boxShown())
    land()
    check("B6 and nothing noted", #PersonalAddonFlights.log == noted)
end

-- B11: how wide the box is, and that its two lines stand in the middle. A letter is 6.6 wide here.
local function widthChecks()
    fresh()
    takeOff(HAMMERFALL)
    local frame, heading, time = box().box, box().placeText, box().timeText
    check("B11 a short name: as wide as the breakdown's panel", frame.width == ns.DamageBreakdown.Frame().width and frame.width == 132,
        frame.width)
    local function point(text)
        local anchor = text.points[1]
        return #text.points == 1 and anchor[1] .. " " .. anchor[3] .. " " .. anchor[4] .. " " .. anchor[5]
            .. (anchor[2] == frame and "" or " of another frame")
    end
    check("B11 both lines stand in the middle, 6 from the top and the bottom", point(heading) == "TOP TOP 0 -6"
        and point(time) == "BOTTOM BOTTOM 0 6" and heading.justifyH == "CENTER" and heading.width == 120,
        format("%s, %s", tostring(point(heading)), tostring(point(time))))
    land()

    takeOffFar()
    -- "Tarren Mill : The Sepulcher" has 27 letters and "Hammerfall : The Sepulcher" 26: 178.2 and 6 on each side.
    check("B11 long names: as wide as the longest heading of the flight", frame.width == 191 and heading.width == 179, frame.width)
    boxAt(253)
    flyBy(HAMMERFALL_ID, 90)
    boxAt(373)
    flyBy(TARREN_MILL_ID, 90)
    check("B11 it keeps that width in the air", box().heading == "The Sepulcher" and frame.width == 191, frame.width)
    land()
    takeOffFar({ 6 })
    check("B11 a stop that is never named does not count", frame.width == 184, frame.width)
    land()
    for _ = 1, 2 do
        takeOffFar()
        check("B11 the same flight again: its heading is drawn", heading.text == "Hammerfall : The Sepulcher", heading.text)
        land()
    end
    takeOff(HAMMERFALL)
    check("B11 and the next flight has its own", frame.width == 132, frame.width)
    boxAt(191)
    check("B11 the time is as wide as 0:00", box().time == "1:12" and time.width == 27, time.width)
    land()
    ns.FlightTimes.Keep({ 21, 17 }, 661)
    HARNESS.narrowOnes = true
    takeOff(HAMMERFALL)
    check("B11 from ten minutes, as 00:00, whatever its digits, so that it stands still", box().time == "11:01" and time.width == 33,
        time.width)
    boxAt(59)
    HARNESS.narrowOnes = false
    check("B11 (still)", box().time == "10:02" and time.width == 33, time.width)
    boxAt(62)
    check("B11 and under them narrower again", box().time == "9:59" and time.width == 27, time.width)
    land()
    ns.FlightTimes.Forget()

    HARNESS.openFlightMap()
    flight().nodes[2].name = ("Long "):rep(12) .. "Hold, Arathi"
    HARNESS.fire("TAXIMAP_OPENED", 1)
    pick(REVANTUSK)
    flight().onTaxi = true
    run(0.3)
    check("B11 never wider than 300", frame.width == 300 and heading.width == 288 and heading.wordWrap == false, frame.width)
    land()
    local unread = counter(COUNTDOWN, "measureUnread")
    HARNESS.measureWithheld = true
    takeOffFar()
    run(10)
    HARNESS.measureWithheld = false
    check("B11 a width that does not read: 6 a letter", frame.width == 27 * 6 + 12, frame.width)
    check("B11 neither line can wrap", heading.wordWrap == false and time.wordWrap == false)
    check("B11 it is counted: once for each of the flight's three headings, and not every second", counter(COUNTDOWN, "measureUnread")
        == unread + 3, counter(COUNTDOWN, "measureUnread") - unread)
    land()
    ns.FlightTimes.Keep({ 21, 17 }, 661)
    HARNESS.measureWithheld = true
    takeOff(HAMMERFALL)
    HARNESS.measureWithheld = false
    check("B11 and 10 a digit, for the larger letters of the time", box().time == "11:01" and time.width == 50, time.width)
    land()
    ns.FlightTimes.Forget()
end

local function boxChecks()
    fresh()
    takeOff(REVANTUSK)
    local frame, made = box().box, #HARNESS.createdFrames
    check("B7 under UIParent, with no mouse and no script", frame.parent == UIParent and not frame.mouse
        and next(frame.scripts) == nil)
    slash("off " .. COUNTDOWN)
    check("B7 hidden when turned off", not frame.shown)
    slash("on " .. COUNTDOWN)
    check("B7 on again in flight it is drawn at once: it was made before Follow, and once", featureState(COUNTDOWN) == STATE.ENABLED
        and box().box == frame and frame.shown and #HARNESS.createdFrames == made, featureState(COUNTDOWN))
    land()
    check("B7 hidden at landing", not frame.shown)
    HARNESS.openFlightMap()
    flight().nodes[2].name, flight().nodes[4].name = "|cffff0000Red|r Hold, Arathi", "Lonely Rock"
    HARNESS.fire("TAXIMAP_OPENED", 1)
    ns.FlightTimes.Keep({ 21, 9999 }, 120)
    pick(UNKNOWN_PLACE)
    flight().onTaxi = true
    run(0.3)
    check("B8 a name with no comma is whole", box().placeText.text == "Lonely Rock", box().placeText.text)
    land()
    for _, way in ipairs({ { HAMMERFALL, "||cffff0000Red||r Hold" }, { REVANTUSK, "||cffff0000Red||r Hold : Revantusk Village" } }) do
        pick(way[1])
        flight().onTaxi = true
        run(0.3)
        check("B8 an escape code is neutralised", box().placeText.text == way[2], box().placeText.text)
        land()
    end
end

local function asideChecks()
    fresh()
    check("B9 on the ground the breakdown shows", breakdownShown())
    takeOff(REVANTUSK)
    check("B9 from take-off it is out of sight", not breakdownShown() and boxShown() and ns.DamageBreakdown.Inspect().standingAside)
    ns.DamageBreakdown.Refresh()
    check("B9 a read of the meter does not show it", not breakdownShown() and ns.DamageBreakdown.Inspect().poolLive == 2)
    set(BREAKDOWN, "maximumRows", 5)
    check("B9 nor a changed setting", not breakdownShown())
    HARNESS.fire("PLAYER_REGEN_DISABLED")
    set(BREAKDOWN, "hideInCombat", "false")
    check("B9 nor one that lets it show in a fight", not breakdownShown())
    set(BREAKDOWN, "hideInCombat", "true")
    HARNESS.fire("PLAYER_REGEN_ENABLED")
    run(2.5)
    check("B9 nor the end of a fight and its settle reads", not breakdownShown())
    slash("off " .. BREAKDOWN)
    slash("on " .. BREAKDOWN)
    check("B9 nor off and on", not breakdownShown() and featureState(BREAKDOWN) == STATE.ENABLED)
    land()
    check("B9 at landing it is back, with its rows", breakdownShown() and ns.DamageBreakdown.Inspect().poolLive == 2)

    HARNESS.meterEmpty = true
    ns.DamageBreakdown.Refresh()
    takeOff(REVANTUSK)
    land()
    check("B9 with nothing to show it stays away", not breakdownShown())
    set(BREAKDOWN, "showWhenEmpty", "true")
    takeOff(REVANTUSK)
    check("B9 (aside, with showWhenEmpty)", not breakdownShown())
    land()
    check("B9 unless showWhenEmpty is on", breakdownShown())
    local readMeter = C_DamageMeter.GetCombatSessionSourceFromType
    C_DamageMeter.GetCombatSessionSourceFromType = function()
        return HARNESS.SECRET
    end
    set(BREAKDOWN, "showWhenEmpty", "false")
    C_DamageMeter.GetCombatSessionSourceFromType = readMeter
    check("B9 which, turned off with the meter withheld, leaves no empty panel", not breakdownShown())
    HARNESS.meterEmpty = false

    fresh()
    takeOff(REVANTUSK)
    slash("off " .. BREAKDOWN)
    land()
    check("B9 turned off in flight, it does not come back", not breakdownShown())
    slash("on " .. BREAKDOWN)
    check("B9 until it is turned on", breakdownShown())

    takeOff(REVANTUSK)
    slash("off " .. COUNTDOWN)
    check("B9 the countdown turned off brings it back", breakdownShown() and not boxShown())
    slash("on " .. COUNTDOWN)
    check("B9 and on again takes its place", not breakdownShown() and boxShown())
    local neutralize = ns.EscapeGuard.Neutralize
    ns.EscapeGuard.Neutralize = function()
        error("deliberate")
    end
    run(TICK + FRAME)
    ns.EscapeGuard.Neutralize = neutralize
    check("B9 so does a fault of the countdown", featureState(COUNTDOWN) == STATE.FAULTED and breakdownShown()
        and not boxShown(), featureState(COUNTDOWN))

    fresh()
    takeOff(UNKNOWN_PLACE)
    check("B9 with no box it never went", breakdownShown() and not ns.DamageBreakdown.Inspect().standingAside)
    land()

    -- The preview's end takes the rows off. With the meter withheld nothing puts them back.
    fresh()
    takeOff(REVANTUSK)
    slash("preview on")
    slash("preview dps")
    local source = C_DamageMeter.GetCombatSessionSourceFromType
    C_DamageMeter.GetCombatSessionSourceFromType = function()
        return HARNESS.SECRET
    end
    slash("preview off")
    check("B9 (the preview off with the meter withheld leaves no row)", ns.DamageBreakdown.Inspect().poolLive == 0
        and ns.DamageBreakdown.Inspect().rowsShown == 2)
    land()
    check("B9 landing then shows no empty panel", not breakdownShown())
    takeOff(REVANTUSK)
    C_DamageMeter.GetCombatSessionSourceFromType = source
    land()
    check("B9 and once the meter reads again, landing reads it first", breakdownShown()
        and ns.DamageBreakdown.Inspect().poolLive == 2, ns.DamageBreakdown.Inspect().poolLive)
end

local function previewChecks()
    fresh()
    takeOff(REVANTUSK)
    slash("preview on")
    slash("preview dps")
    run(TICK + FRAME)
    check("B10 the preview turned on in flight: the box goes within a tick, and the sample has the place", not boxShown()
        and breakdownShown())
    slash("preview off")
    check("B10 turned off, the breakdown is still aside", not breakdownShown())
    run(TICK + FRAME)
    check("B10 and the box is back", boxShown() and not breakdownShown())
    land()
    slash("preview on")
    slash("preview dps")
    takeOff(REVANTUSK)
    check("B10 a take-off with it on leaves the sample where it is", breakdownShown() and not boxShown())
    land()
    check("B10 and so does the landing", breakdownShown())
    slash("preview off")
    check("B10 after which the real figures are back", breakdownShown() and ns.DamageBreakdown.Inspect().poolLive == 2)

    -- A settle read, two seconds after a fight, with the preview on by then.
    HARNESS.fire("PLAYER_REGEN_DISABLED")
    HARNESS.fire("PLAYER_REGEN_ENABLED")
    slash("preview on")
    slash("preview dps")
    run(2.5)
    check("B10 a settle read does not take the sample's panel away", breakdownShown())
    slash("preview off")
end

-- The countdown turned on for the first time in the UI load, and in flight: its box is not there yet.
local function firstEnableChecks()
    HARNESS.resetPhase30()
    loadUI(nil, false, 0, { schemaVersion = 1, features = { flightCountdown = { enabled = false, settings = {} } } })
    check("B7 (a UI load with the countdown off makes no box)", featureState(COUNTDOWN) == STATE.DISABLED and box().box == nil,
        featureState(COUNTDOWN))
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    ns.DamageBreakdown.Refresh()
    local current = takeOff(REVANTUSK)
    check("B7 (the camera alone follows, and the route is known)", watch().followers == 1 and stopsOf(current) == "21-17-76")
    slash("on " .. COUNTDOWN)
    check("B7 first turned on in flight, it is drawn at once", featureState(COUNTDOWN) == STATE.ENABLED and box().box ~= nil
        and boxShown() and box().heading == "Hammerfall : Revantusk Village" and not breakdownShown(), featureState(COUNTDOWN))
    land()
end

-- C: the camera ----------------------------------------------------------------------------------------------------------------

-- The player touches the right stick, so nothing is left to turn: the view may rest a degree short of the mount's
-- last turn, or as much as the player ignores.
local function touchStick()
    flight().stick = 1
    run(0.12)
    flight().stick = 0
    run(0.12)
end

-- The mount turns by so many degrees over a second, and the view is given time to come round. Returns how far it
-- turned, and the fastest it did, in degrees a second.
local function turnMount(degrees, seconds)
    local from, last, fastest = flight().view, flight().view, 0
    for index = 1, floor((1 + (seconds or 12)) / FRAME + 0.5) do
        if index <= 50 then
            flight().facing = (flight().facing + rad(degrees / 50)) % (2 * pi)
        end
        HARNESS.frame(FRAME)
        fastest = max(fastest, abs(flight().view - last) / FRAME)
        last = flight().view
    end
    return last - from, fastest
end

-- The mount faces another way from one frame to the next.
local function jump(degrees)
    flight().facing = (flight().facing + rad(degrees)) % (2 * pi)
end

local function followChecks()
    fresh()
    takeOff(REVANTUSK)
    local turned, fastest = turnMount(90)
    check("C1 90 degrees to the left: the view comes round to within one", near(turned, 90, 1.01), turned)
    check("C1 never above 36 degrees a second", fastest <= 36.001 and fastest > 30, fastest)
    touchStick()
    turned, fastest = turnMount(-90)
    check("C1 and to the right", near(turned, -90, 1.01) and fastest <= 36.001, turned)
    flight().facing = rad(350)
    touchStick()
    turned = turnMount(60)
    check("C1 and across north, to the left", near(turned, 60, 1.01), turned)
    touchStick()
    turned = turnMount(-60)
    check("C1 and to the right", near(turned, -60, 1.01), turned)

    touchStick()
    turned = turnMount(14.9)
    check("C2 a turn of almost 15 degrees moves nothing", turned == 0, turned)
    turned = turnMount(-14.9)
    check("C2 nor back again", turned == 0, turned)
    touchStick()
    turned = turnMount(16.5)
    check("C2 one of 16 is followed, to within a degree", near(turned, 16.5, 1.01), turned)
    set(CAMERA, "ignoreTurns", 0)
    touchStick()
    turned = turnMount(2)
    check("C2 with 0 ignored, so is one of 2", near(turned, 2, 1.01) and turned > 0.5, turned)
end

local function playerChecks()
    for _, way in ipairs({ { "C3 the right stick", "stick", 1, 0 }, { "C4 the left stick's press", "leftPressed", true, false } }) do
        local name, knob, on, off = way[1], way[2], way[3], way[4]
        fresh()
        takeOff(REVANTUSK)
        run(0.5, 90)
        flight()[knob] = on
        run(0.12)
        local held = flight().view
        run(1, 60)
        check(name .. " in the middle of a turn: nothing is turned after a tenth of a second", held ~= 0
            and flight().view == held and camera().playerMoves, flight().view - held)
        flight()[knob] = off
        run(5)
        check(name .. ", let go: the view stays where it is", flight().view == held, flight().view - held)
        local turned = turnMount(60)
        check(name .. ", and the next turn is followed from there", near(turned, 60, 1.01), turned)
        land()
    end
    flight().stickNames = { "Cursor", "Look", "Left", "Camera", "Movement", "Pad", "Gyro", "Right" }
    takeOff(REVANTUSK)
    run(0.5, 90)
    flight().stick = 0.4
    run(0.12)
    local held = flight().view
    run(1, 60)
    check("C3 the stick is found by its name, on each flight", held ~= 0 and flight().view == held, flight().view - held)
    land()
end

local function pickedHeadingChecks()
    -- Leaves the ground facing so many degrees to the left of where it faced at the pick.
    local function leaveAt(degrees)
        HARNESS.openFlightMap()
        flight().facing = 0
        pick(REVANTUSK)
        run(0.5)
        flight().facing = rad(degrees)
        flight().onTaxi = true
        run(12)
        return flight().view
    end
    fresh()
    local turned = leaveAt(120)
    check("C5 a mount that leaves 120 degrees round is followed", near(turned, 120, 1.01), turned)
    slash("off " .. CAMERA)
    jump(170)
    slash("on " .. CAMERA)
    run(6)
    check("C5 turned on in flight, the view stays", flight().view == turned, flight().view - turned)
    fresh()
    HARNESS.fire("PLAYER_CONTROL_LOST")
    run(0.5)
    jump(120)
    flight().onTaxi = true
    run(6)
    check("C5 and on a flight nobody picked", camera().flying and flight().view == 0, flight().view)
    fresh()
    turned = leaveAt(200)
    check("C7 200 degrees to the left is followed as 160 to the right", near(turned, -160, 1.01), turned)
end

local function speedChecks()
    fresh()
    takeOff(REVANTUSK)
    jump(150)
    local last, lastSpeed, steepest, atHalf = flight().view, 0, 0, nil
    for index = 1, 60 do
        HARNESS.frame(FRAME)
        local speed = (flight().view - last) / FRAME
        steepest = max(steepest, (speed - lastSpeed) / FRAME)
        last, lastSpeed = flight().view, speed
        if index == 25 then
            atHalf = speed
        end
    end
    check("C6 from rest the speed grows by at most 36 degrees a second each second", steepest <= 36.01 and near(atHalf, 18, 0.8),
        format("%s, %s after half a second", tostring(steepest), tostring(atHalf)))
    set(CAMERA, "speed", 1)
    run(1)
    local before = HARNESS.turnRate()
    set(CAMERA, "speed", 0.05)
    HARNESS.frame(FRAME)
    local after = HARNESS.turnRate()
    check("C6 a setting lowered in mid-turn holds from the next frame", before > 20 and after > 0 and after <= 9.001,
        format("%s, then %s", tostring(before), tostring(after)))

    fresh()
    takeOff(REVANTUSK)
    check("C9 36 degrees a second at 20%, with the stick's setting at 1", near(camera().fastest, 36, 1e-9), camera().fastest)
    land()
    flight().cvars.GamePadCameraYawSpeed = "1.3"
    takeOff(REVANTUSK)
    local _, fastest = turnMount(170, 4)
    check("C9 46.8 with it at 1.3", near(fastest, 46.8, 0.01), fastest)
    land()
    flight().cvars = { GamePadCameraYawSpeed = "1", cameraYawMoveSpeed = "230" }
    takeOff(REVANTUSK)
    _, fastest = turnMount(170, 4)
    check("C9 and 46 when the view turns by 230 at a speed of 1", near(fastest, 46, 0.01), fastest)
    land()
    local unread, wrong = counter(CAMERA, "speedUnread"), 0
    for name, wanted in pairs({ GamePadCameraYawSpeed = 0.2 * 230, cameraYawMoveSpeed = 0.2 * 1.3 * 180 }) do
        for _, answer in ipairs({ HARNESS.SECRET, "raise", "fast", "0", "-2", "nan", false }) do
            flight().cvars = { GamePadCameraYawSpeed = "1.3", cameraYawMoveSpeed = "230" }
            flight().cvars[name] = answer or nil
            set(CAMERA, "speed", 0.4)
            set(CAMERA, "speed", 0.2)
            wrong = wrong + (near(camera().fastest, wanted, 1e-9) and 0 or 1)
        end
    end
    check("C9 one setting that does not read as a number above 0 counts as 1, or as 180, and the other stands", wrong == 0, wrong)
    check("C9 counted once", counter(CAMERA, "speedUnread") == unread + 1, counter(CAMERA, "speedUnread") - unread)
    flight().cvars = { GamePadCameraYawSpeed = nil, cameraYawMoveSpeed = "230" }
    takeOff(REVANTUSK)
    jump(170)
    run(2)
    check("C9 so that the camera counts what the game turns", near(camera().rate, HARNESS.turnRate(), 1e-6) and near(HARNESS.turnRate(), 46, 0.01),
        format("%s, %s", tostring(camera().rate), tostring(HARNESS.turnRate())))
    land()

    fresh()
    takeOff(REVANTUSK)
    jump(60)
    run(1.2)
    last = HARNESS.turnRate()
    HARNESS.frame(2)
    check("C10 a frame of two seconds: the game turns the view for all of it, and too far", flight().view > 65, flight().view)
    check("C10 but its speed changes by a tenth of a second's worth", near(last - HARNESS.turnRate(), 3.6, 0.01), last - HARNESS.turnRate())
    run(10)
    check("C10 and it comes back", near(flight().view, 60, 1.01) and HARNESS.turnRate() == 0, flight().view)
end

local function roleChecks()
    local ROLE = ns.FlightCamera.ROLE
    fresh()
    takeOff(REVANTUSK)
    local function rests(name, knob, value, role, back)
        run(0.5, 90)
        flight()[knob] = value
        run(0.12)
        local held = flight().view
        run(1, 90)
        local still, wasRole = flight().view == held, camera().role
        flight()[knob] = back
        run(4)
        check(name .. ": nothing is turned", still and wasRole == role, format("%s %s", tostring(wasRole), flight().view - held))
        check(name .. ", and back again nothing was pending", flight().view == held, flight().view - held)
    end
    local unread = counter(CAMERA, "roleUnread")
    rests("C8 mouse and keyboard", "style", 0, ROLE.KEYBOARD, 1)
    rests("C8 the game's Follow Camera on", "followOption", true, ROLE.GAME_FOLLOWS, false)
    local stickUnread = counter(CAMERA, "stickUnread")
    flight().style, flight().sticksMissing = 0, true
    run(0.5)
    flight().style, flight().sticksMissing = 1, false
    check("C8 (neither counts, nor does a missing pad on mouse and keyboard)", counter(CAMERA, "roleUnread") == unread
        and counter(CAMERA, "stickUnread") == stickUnread, counter(CAMERA, "stickUnread") - stickUnread)
    rests("C8 the controls withheld", "style", HARNESS.SECRET, ROLE.UNREAD, 1)
    check("C8 which is counted", counter(CAMERA, "roleUnread") == unread + 1, counter(CAMERA, "roleUnread") - unread)
    rests("C8 the option withheld", "followOption", HARNESS.SECRET, ROLE.UNREAD, false)
    rests("C8 the option raising", "followOption", "raise", ROLE.UNREAD, false)
    check("C8 once a UI load", counter(CAMERA, "roleUnread") == unread + 1, counter(CAMERA, "roleUnread") - unread)
    flight().followOption = nil
    run(0.12)
    local turned = turnMount(90)
    check("C8 a client without the option is followed", near(turned, 90, 1.01), turned)
end

local function headingChecks()
    fresh()
    takeOff(REVANTUSK)
    local unread = counter(CAMERA, "facingUnread")
    jump(150)
    run(1)
    local facing = flight().facing
    for _, answer in ipairs({ HARNESS.SECRET, "raise" }) do
        flight().facing = answer
        run(10)
        check("C11 an unread heading: what was still to come is finished, and no more is turned", near(flight().view, 150, 1.01)
            and HARNESS.turnRate() == 0, flight().view)
    end
    flight().facing = nil
    run(0.2)
    check("C11 counted once", counter(CAMERA, "facingUnread") == unread + 1, counter(CAMERA, "facingUnread") - unread)
    flight().facing = facing
    jump(60)
    run(10)
    check("C11 and when it reads again, what the mount turned meanwhile", near(flight().view, 210, 1.01), flight().view)
    land()

    HARNESS.openFlightMap()
    flight().facing, flight().view = 0, 0
    pick(REVANTUSK)
    run(0.5)
    flight().facing, flight().onTaxi = nil, true
    run(1)
    check("C11 unread at take-off: nothing until it reads", camera().flying and flight().view == 0, flight().view)
    flight().facing = rad(90)
    run(10)
    check("C11 and then the turn since the pick", near(flight().view, 90, 1.01), flight().view)

    fresh()
    unread = counter(CAMERA, "stickUnread")
    flight().sticksMissing = true
    takeOff(REVANTUSK)
    local turned = turnMount(90)
    check("C12 an unread pad: the view is followed, and it is counted once", near(turned, 90, 1.01)
        and counter(CAMERA, "stickUnread") == unread + 1, format("%s, %d", tostring(turned), counter(CAMERA, "stickUnread") - unread))
    flight().sticksMissing = false
    touchStick()
    flight().stick = HARNESS.SECRET
    turned = turnMount(-90)
    check("C12 and so is a stick that does not read", near(turned, -90, 1.01) and counter(CAMERA, "stickUnread") == unread + 1, turned)

    fresh()
    local names = flight().stickNames
    flight().stickNames = {}
    takeOff(REVANTUSK)
    run(0.5, 90)
    flight().stickNames, flight().stick = names, 1
    run(0.22)
    local held = flight().view
    run(1, 60)
    check("C12 a controller that wakes after take-off: its stick is found, and heeded", held ~= 0 and flight().view == held,
        flight().view - held)
    land()
end

-- The first turn of a UI load, so each case needs its own.
local function windowChecks()
    fresh()
    local windows, capture = 0, ns.CallWindow.Capture
    ns.CallWindow.Capture = function(...)
        windows = windows + 1
        return capture(...)
    end
    takeOff(REVANTUSK)
    turnMount(90, 3)
    ns.CallWindow.Capture = capture
    check("C13 after a clean first turn no window is opened again", windows == 0 and flight().turns > 100, windows)

    for _, way in ipairs({
        { "an event inside the first turn", function() flight().eventInside = "PLAYER_SOFT_INTERACT_CHANGED" end, "eventsInside", 1,
            "the game answered inside the call (PLAYER_SOFT_INTERACT_CHANGED)" },
        { "a first turn that raises", function() flight().turnRaises = true end, "turnRefused", 0,
            "the game refused to turn the view" },
    }) do
        local name, arm, counterName, turns, reason = way[1], way[2], way[3], way[4], way[5]
        HARNESS.resetPhase30()
        loadUI(nil, false)
        fresh()
        arm()
        local mark = #HARNESS.chat
        takeOff(REVANTUSK)
        jump(120)
        for _ = 1, 50 do
            if counter(CAMERA, counterName) == 0 then
                HARNESS.frame(FRAME)
            end
        end
        local view = camera()
        check("C13 " .. name .. ": stood down in that same frame", counter(CAMERA, counterName) == 1
            and view.role == ns.FlightCamera.ROLE.STOOD_DOWN and view.behind == 0 and view.rate == 0
            and view.driver.scripts.OnUpdate == nil, format("%s, %s behind", tostring(view.role), tostring(view.behind)))
        run(2, 90)
        check("C13 " .. name .. ": one line, no further call, and nothing goes on turning", flight().turns == turns
            and HARNESS.turnRate() == 0
            and occurrences(chatSince(mark), "the flight camera stands down until /reload: " .. reason) == 1, flight().turns)
        check("K1 " .. name .. ": /pa flight says why", has(said("flight"), "camera: stood down until /reload: " .. reason))
        land()
        flight().eventInside, flight().turnRaises = nil, false
        takeOff(REVANTUSK)
        run(2, 90)
        check("C13 " .. name .. ": nor in the next flight", flight().turns == turns and counter(CAMERA, counterName) == 1
            and camera().driver.scripts.OnUpdate == nil, flight().turns)
        slash("off " .. CAMERA)
        slash("on " .. CAMERA)
        run(2, 90)
        check("C13 " .. name .. ": nor turned off and on", flight().turns == turns, flight().turns)
        land()
    end

    HARNESS.resetPhase30()
    loadUI(nil, false)
    fresh()
    local mark = #HARNESS.chat
    takeOff(REVANTUSK)
    jump(120)
    run(1)
    flight().stopRaises, flight().stick = true, 1
    run(0.2)
    flight().stick = 0
    local turns = flight().turns
    run(2, 90)
    check("C13 a stop that raises: stood down, one line, and no turn is started again", camera().role == ns.FlightCamera.ROLE.STOOD_DOWN
        and flight().turns == turns and counter(CAMERA, "turnRefused") == 1 and camera().driver.scripts.OnUpdate == nil
        and occurrences(chatSince(mark), "the flight camera stands down until /reload: the game refused to turn the view") == 1,
        format("%s, %d", tostring(camera().role), counter(CAMERA, "turnRefused")))
    flight().stopRaises = false
    land()

    for _, way in ipairs({ { "raises", "stopRaises", true, false }, { "an event arrives inside", "eventInStop", "PLAYER_SOFT_INTERACT_CHANGED", nil } }) do
        HARNESS.resetPhase30()
        flight().turningRight = 36
        local first, stopRight = MoveViewRightStop, MoveViewLeftStop
        -- The left side's stop is the first one enable calls.
        function MoveViewRightStop() flight()[way[2]] = way[3] first() end
        function MoveViewLeftStop() flight()[way[2]] = way[4] stopRight() end
        loadUI(nil, false)
        MoveViewRightStop, MoveViewLeftStop = first, stopRight
        check("C13 at enable, the first stop " .. way[1] .. ": stood down, and the other side is stopped all the same", camera().role
            == ns.FlightCamera.ROLE.STOOD_DOWN and flight().turningRight == 0 and featureState(CAMERA) == STATE.ENABLED,
            format("%s, %s", tostring(camera().role), tostring(flight().turningRight)))
    end
end

local function scriptChecks()
    fresh()
    local driver = camera().driver
    check("C14 no script on the ground", driver.scripts.OnUpdate == nil)
    takeOff(REVANTUSK)
    check("C14 one in flight, on a frame with no parent that Hide was never called on", driver.scripts.OnUpdate ~= nil
        and rawget(driver, "parent") == nil and not HARNESS.hiddenFrames[driver])
    land()
    check("C14 gone at landing", driver.scripts.OnUpdate == nil and not HARNESS.hiddenFrames[driver])
    takeOff(REVANTUSK)
    slash("off " .. CAMERA)
    check("C14 and when turned off", driver.scripts.OnUpdate == nil)
    slash("on " .. CAMERA)
    check("C14 (back in flight)", driver.scripts.OnUpdate ~= nil and camera().driver == driver)
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "raised turning the view"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "FLIGHT_CAMERA_LONGEST_FRAME_SECONDS"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "number expected, got nil"
    local longest = ns.FLIGHT_CAMERA_LONGEST_FRAME_SECONDS
    ns.FLIGHT_CAMERA_LONGEST_FRAME_SECONDS = nil
    run(0.1)
    ns.FLIGHT_CAMERA_LONGEST_FRAME_SECONDS = longest
    check("C14 and at a fault, which leaves the countdown", driver.scripts.OnUpdate == nil and featureState(CAMERA) == STATE.FAULTED
        and featureState(COUNTDOWN) == STATE.ENABLED and boxShown(), featureState(CAMERA))
    check("K1 a faulted camera is said to be, with the reason", has(said("flight"), "camera: faulted: raised turning the view"),
        said("flight"))
end

-- C15 to C17: the game goes on turning the view until it is told to stop, and the way the stick is read by turns
-- with it.
local function controlChecks()
    fresh()
    takeOff(REVANTUSK)
    jump(90)
    run(1)
    check("C15 to the left by MoveViewRightStart alone", flight().turningLeft > 0 and flight().turningRight == 0 and flight().view > 0)
    run(10)
    jump(-90)
    run(1)
    check("C15 to the right by MoveViewLeftStart alone", flight().turningRight > 0 and flight().turningLeft == 0)
    jump(100)
    run(3)
    check("C15 and never both at once", flight().turningLeft == 0 or flight().turningRight == 0)
    land()
    check("C15 after landing the stick's directions are the view's", flight().controls == flight().view and flight().view ~= 0)

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "raised turning the view"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "the flight watch raised"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "deliberate"
    local ways = {
        { "landing", function() flight().onTaxi = false end },
        { "turned off", function() slash("off " .. CAMERA) end },
        { "the world left behind", function() HARNESS.fire("PLAYER_LEAVING_WORLD") end, true },
        { "the right stick moved", function() flight().stick = 1 end },
        { "the left stick pressed", function() flight().leftPressed = true end },
        { "mouse and keyboard", function() flight().style = 0 end },
        { "the game's own Follow Camera", function() flight().followOption = true end },
        { "an error of its own", function()
            local seconds = ns.FLIGHT_CAMERA_RAMP_SECONDS
            ns.FLIGHT_CAMERA_RAMP_SECONDS = nil
            HARNESS.frame(FRAME)
            ns.FLIGHT_CAMERA_RAMP_SECONDS = seconds
        end },
        { "an error in the watch", function()
            local read = ns.FlightPaths.Place
            ns.FlightPaths.Place = function()
                error("deliberate")
            end
            run(TICK + FRAME)
            ns.FlightPaths.Place = read
        end },
    }
    for _, way in ipairs(ways) do
        fresh()
        takeOff(REVANTUSK)
        jump(150)
        run(1)
        local before = HARNESS.turnRate()
        way[2]()
        local atOnce = HARNESS.turnRate()
        if not way[3] then
            run(TICK + 2 * FRAME)
        end
        local held = flight().view
        local after = HARNESS.turnRate()
        run(way[3] and 0 or 2)
        check("C16 " .. way[1] .. ": the game stops turning", before > 30 and after == 0 and flight().view == held,
            format("%s, %s, %s", tostring(before), tostring(atOnce), tostring(after)))
        flight().stick, flight().leftPressed, flight().style, flight().followOption = 0, false, 1, false
        land()
    end

    -- After a /reload the watch may look, and take off, before the held flight is given back: then the camera is told of a
    -- second flight in the middle of a turn.
    fresh()
    HARNESS.fire("PLAYER_CONTROL_LOST")
    flight().onTaxi = true
    run(0.5)
    jump(150)
    run(1)
    local before, starts = HARNESS.turnRate(), flight().turns
    PersonalAddonFlights.current = nil
    local takeHeld = ns.FlightTimes.TakeHeld
    ns.FlightTimes.TakeHeld = function()
        return heldFlight().current
    end
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, true)
    ns.FlightTimes.TakeHeld = takeHeld
    check("C16 told of another flight in mid-turn: the game stops turning", before > 30 and HARNESS.turnRate() == 0
        and stopsOf(ns.Flight.Current()) == "21-17-76" and camera().rate == 0, format("%s, %s", tostring(before), tostring(HARNESS.turnRate())))
    run(2)
    check("C16 and the view stays", HARNESS.turnRate() == 0 and flight().turns == starts, flight().turns - starts)
    land()

    for _, side in ipairs({ "turningLeft", "turningRight" }) do
        fresh()
        slash("off " .. CAMERA)
        flight()[side] = 36
        slash("on " .. CAMERA)
        check("C17 a turn that a UI load left behind is stopped as the camera is enabled", HARNESS.turnRate() == 0, HARNESS.turnRate())
    end
    flight().turningLeft = 0
    flight().turningRight = 0
end

-- K: the command -------------------------------------------------------------------------------------------------------------------

local function commandChecks()
    fresh()
    local chat = said("flight")
    check("K1 on the ground", has(chat, "flight: not on a flight") and has(chat, "countdown: on") and has(chat, "camera: waiting for a flight")
        and has(chat, "Frequent Flier: no") and has(chat, "times kept: 0 routes"), chat)
    takeOff(REVANTUSK)
    boxAt(100)
    chat = said("flight")
    check("K1 in flight", has(chat, "flight: Kargath to Revantusk Village by Hammerfall, 4:13 left (calculated); Request Stop would land at Hammerfall\n")
        and has(chat, "camera: following, at most 36 degrees a second"), chat)
    HARNESS.askStop()
    check("K1 with a stop asked for", has(said("flight"), "by Hammerfall, landing at Hammerfall, 2:43 left (calculated)\n"), said("flight"))
    for _, way in ipairs({ { "style", 0, 1, "mouse and keyboard" }, { "followOption", true, false, "the game's Follow Camera is on" },
        { "style", HARNESS.SECRET, 1, "the game's camera options could not be read" } }) do
        flight()[way[1]] = way[2]
        run(0.12)
        chat = said("flight")
        check("K1 resting: " .. way[4], has(chat, "camera: resting: " .. way[4]), chat)
        flight()[way[1]] = way[3]
        run(0.12)
    end
    land()

    ns.FlightTimes.Keep({ 21, 17, 76 }, 352)
    flight().known = true
    takeOff(REVANTUSK)
    chat = said("flight")
    check("K1 a flown time, and the perk", has(chat, "4:54 left (from one flight)") and has(chat, "Frequent Flier: yes")
        and has(chat, "times kept: 1 route, 1 flight\n"), chat)
    land()
    ns.FlightTimes.Keep({ 21, 17, 76 }, 362)
    takeOff(REVANTUSK)
    chat = said("flight")
    check("K1 an average", has(chat, "4:58 left (the average of 2 flights)") and has(chat, "times kept: 1 route, 2 flights\n"), chat)
    landAt(294)
    check("K1 the last flight: what was shown at its take-off, and what it took", has(said("flight"), "  the last flight: 4:58 shown, 4:54 flown\n"),
        said("flight"))
    local log = PersonalAddonFlights.log
    for _, way in ipairs({ { { flown = 485 }, "  the last flight: no time shown, 8:05 flown\n" }, { { flown = "far" } }, { "junk" }, { 5 },
        { { flown = math.huge } }, { { flown = 0 / 0 } }, { { flown = -5 } }, { { flown = 485, shown = "13:05" }, "no time shown, 8:05 flown\n" },
        { { flown = 485, shown = math.huge }, "no time shown, 8:05 flown\n" }, { { flown = 485, shown = 785 }, "13:05 shown, 8:05 flown\n" } }) do
        log[#log + 1] = way[1]
        local ok
        ok, chat = pcall(said, "flight")
        check("K1 a log that says less", ok and (way[2] and has(chat, way[2]) or not way[2] and not has(chat, "the last flight")), chat)
    end
    PersonalAddonFlights.log = {}
    flight().known = HARNESS.SECRET
    check("K1 a perk that does not read", has(said("flight"), "Frequent Flier: could not be read"))
    HARNESS.fire("PLAYER_CONTROL_LOST")
    flight().onTaxi = true
    run(0.3)
    check("K1 a flight whose route is not known", has(said("flight"), "flight: on a flight whose route is not known"), said("flight"))
    land()

    -- On a leg the table lacks, with the perk unread: everything that could count.
    takeOff(UNKNOWN_PLACE)
    PersonalAddonFlights.routes["21-9999"] = "fast"
    local function counted()
        local parts = {}
        for _, owner in ipairs({ "flight", "flightTimes", COUNTDOWN, CAMERA }) do
            for name, value in pairs(ns.Diagnostics.CountersFor(owner)) do
                parts[#parts + 1] = owner .. "." .. name .. "=" .. value
            end
        end
        table.sort(parts)
        return concat(parts, " ")
    end
    local before = counted()
    chat = said("flight")
    check("K1 a route whose time is not known", has(chat, "flight: Kargath to New Place, whose time is not known yet"), chat)
    check("K3 it moves no counter and drops nothing", counted() == before and PersonalAddonFlights.routes["21-9999"] == "fast")
    PersonalAddonFlights.routes["21-9999"] = nil
    slash("off " .. COUNTDOWN)
    slash("off " .. CAMERA)
    chat = said("flight")
    check("K1 both off", has(chat, "countdown: off") and has(chat, "camera: off") and has(chat, "flight: not on a flight"), chat)
    slash("on " .. COUNTDOWN)
    slash("on " .. CAMERA)
    land()

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "deliberate"
    local expect = ns.FlightTimes.Expect
    ns.FlightTimes.Expect = function()
        error("deliberate")
    end
    takeOff(REVANTUSK)
    ns.FlightTimes.Expect = expect
    check("K1 a faulted countdown is said to be, with the reason", has(said("flight"), "countdown: faulted: raised following a flight"),
        said("flight"))

    fresh()
    ns.FlightTimes.Keep({ 21, 17 }, 262)
    ns.FlightTimes.Keep({ 17, 76 }, 90)
    check("K2 clear forgets the times, and says how many", has(said("flight clear"), "forgot the times of 2 routes")
        and has(said("flight"), "times kept: 0 routes, 0 flights") and next(PersonalAddonFlights.routes) == nil, said("flight"))
    check("K2 any other word is answered with the usage", has(said("flight what"), "/pa flight [clear]"))
    check("K4 the help line", has(said("help"), "/pa flight [clear] "))
    takeOff(REVANTUSK)
    chat = said("dps")
    check("K1 /pa dps says the panel stands aside", has(chat, "panel=false") and has(chat, "aside=true"), chat)
    land()
    check("K1 and that it does not", has(said("dps"), "aside=false"))
end

-- L: lifecycle -----------------------------------------------------------------------------------------------------------------------

local function lifecycleChecks()
    fresh()
    local made = #HARNESS.createdFrames
    for _, pair in ipairs({ { COUNTDOWN, CAMERA }, { CAMERA, COUNTDOWN } }) do
        takeOff(REVANTUSK)
        slash("off " .. pair[1])
        check("L1 one off, the other goes on", watch().followers == 1 and watch().ticking and ns.Flight.Current() ~= nil)
        slash("off " .. pair[2])
        local reads = flight().taxiReads
        run(1)
        check("L2 both off: no event of ours, no ticker, no read, no script", ns.Dispatch.SubscriptionCount("flight") == 0
            and not watch().ticking and flight().taxiReads == reads and camera().driver.scripts.OnUpdate == nil
            and ns.Flight.Current() == nil, ns.Dispatch.SubscriptionCount("flight"))
        local mapsRead = counter("flight", "mapsRead")
        HARNESS.openFlightMap()
        check("L2 and a flight map opened is not read", counter("flight", "mapsRead") == mapsRead)
        check("L2 nor is a flight held in the store", PersonalAddonFlights.current == nil)
        slash("on " .. pair[1])
        slash("on " .. pair[2])
        run(0.3)
        check("L1 on again in flight: the camera follows, and no time is known", camera().flying and not boxShown()
            and breakdownShown() and ns.Dispatch.SubscriptionCount("flight") == 3, ns.Dispatch.SubscriptionCount("flight"))
        land()
    end
    check("L1 no frame is made twice", #HARNESS.createdFrames == made, #HARNESS.createdFrames - made)

    local settings = ns.SettingsWindow.Inspect()
    local missing = {}
    for _, featureId in ipairs({ COUNTDOWN, CAMERA }) do
        if settings.entries[featureId].group ~= ns.SETTINGS_PAGE.FLIGHTS then
            missing[#missing + 1] = featureId
        end
    end
    for variable, featureId in pairs({ ["flightCountdown.enabled"] = COUNTDOWN, ["flightCountdown.scale"] = COUNTDOWN,
        ["flightCamera.enabled"] = CAMERA, ["flightCamera.speed"] = CAMERA, ["flightCamera.ignoreTurns"] = CAMERA }) do
        if not settings.controls[variable] or settings.controls[variable].page ~= featureId then
            missing[#missing + 1] = variable
        end
    end
    check("L3 both are under Flights, each with its settings", #missing == 0, concat(missing, " "))
    fresh()
    takeOff(REVANTUSK)
    set(CAMERA, "speed", 0.5)
    check("L3 a changed speed applies in flight", near(camera().fastest, 90, 1e-9), camera().fastest)
    local _, fastest = turnMount(170, 3)
    check("L3 and is flown", fastest > 80 and fastest <= 90.001, fastest)
    set(CAMERA, "ignoreTurns", 45)
    touchStick()
    local turned = turnMount(40)
    check("L3 so do the turns ignored", turned == 0, turned)
end

-- W8: a UI load in mid-flight -------------------------------------------------------------------------------------------------------

-- What the watch makes of a held flight after a /reload: a watch of its own, over a store of its own.
local function resumedFrom(saved)
    PersonalAddonFlights = saved
    local copy = setmetatable({}, { __index = ns })
    loadInto(copy, "Core/FlightTimes.lua")
    loadInto(copy, "Core/Flight.lua")
    copy.FlightTimes.Bind()
    copy.Flight.Follow("probe", { tookOff = function() end, landed = function() end })
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, true)
    run(0.5)
    local current, dropped = copy.Flight.Current(), counter("flight", "resumeDropped")
    copy.Flight.Release("probe")
    return current, dropped
end

local function reloadChecks()
    check("W8 half a second between the two events: the watch looked first, and the countdown reads 4:13", boxShown()
        and box().heading == "Hammerfall : Revantusk Village" and box().time == "4:13", format("%s %s", tostring(box().heading), tostring(box().time)))
    check("W8 the flight is held again", type(PersonalAddonFlights.current) == "table" and stopsOf(PersonalAddonFlights.current) == "21-17-76"
        and counter("flight", "resumed") == 1)
    run(6)
    check("C5 a resumed flight leaves the view where it is", camera().flying and flight().view == 0, flight().view)
    landAt(352)
    check("B5 and its time is not kept, but noted", next(PersonalAddonFlights.routes) == nil and PersonalAddonFlights.current == nil
        and #PersonalAddonFlights.log == 1 and PersonalAddonFlights.log[1].resumed == true and PersonalAddonFlights.log[1].whole == true)
    check("B12 with the whole flight's time as the one shown, not what was left at the /reload", PersonalAddonFlights.log[1].shown == 353
        and near(PersonalAddonFlights.log[1].flown, 352, 0.3), PersonalAddonFlights.log[1].shown)

    HARNESS.resetPhase30()
    flight().onTaxi = true
    loadUI(heldFlight(), true, 0)
    run(0.3)
    check("W8 the events one after the other: the same", boxShown() and box().time == "4:13" and counter("flight", "resumed") == 1,
        tostring(box().time))
    HARNESS.resetPhase30()
    flight().onTaxi = true
    loadUI(heldFlight({ stopAskedAfter = 50 }), true, 0)
    run(0.3)
    check("W8 a stop asked for before the /reload still stands", box().heading == "Hammerfall" and box().time == "2:43",
        format("%s %s", tostring(box().heading), tostring(box().time)))
    run(TICK + FRAME)
    land()
    local asked = PersonalAddonFlights.log[#PersonalAddonFlights.log].asked
    check("W8 and is noted without a distance, which would be the one after the /reload", type(asked) == "table" and next(asked) == nil)
    HARNESS.resetPhase30()
    flight().onTaxi = true
    loadUI(heldFlight({ nextStop = 3 }), true, 0)
    run(0.5)
    check("W8 a stop that was passed before it is not named again", box().heading == "Revantusk Village" and box().time == "4:13",
        format("%s %s", tostring(box().heading), tostring(box().time)))
    land()
    HARNESS.resetPhase30()
    flight().onTaxi = true
    loadUI({ formatVersion = 1, routes = { ["21-17-76"] = 340 }, track = { "junk" }, current = { stops = { 21, 17, 76 },
        names = { "Kargath, Badlands", "Hammerfall, Arathi", "Revantusk Village, The Hinterlands" }, startedAt = 92105.9,
        startedOn = HARNESS.epoch - 100, speedFactor = 1, resumed = false } }, true, 0)
    run(0.5)
    check("T11 the /reload that brings the patch, in mid-flight: the destination, and the time flown before", box().heading == "Revantusk Village"
        and box().time == "4:00" and PersonalAddonFlights.formatVersion == 2 and PersonalAddonFlights.track == nil,
        format("%s %s", tostring(box().heading), tostring(box().time)))
    land()
    loadUI(heldFlight(), true, 0)
    run(11)
    check("W8 a held flight that is over is dropped with the boarding", not watch().ticking and watch().held == nil
        and ns.Flight.Current() == nil and PersonalAddonFlights.current == nil)

    -- Each malformed held flight alone.
    slash("off " .. COUNTDOWN)
    slash("off " .. CAMERA)
    flight().onTaxi = true
    local current, before = resumedFrom(heldFlight())
    check("W8 (a sound one is resumed)", stopsOf(current) == "21-17-76" and before == 0, stopsOf(current))
    local far = { stops = { 21, 17, 13, 10 }, names = { "Kargath", "Hammerfall", "Tarren Mill", "The Sepulcher" } }
    HARNESS.flyOver(TARREN_MILL_ID, 60)
    current = resumedFrom(heldFlight(far))
    check("W8 two stops that went by during the /reload are both behind", current.nextStop == 4, current.nextStop)
    HARNESS.flyOver(SEPULCHER_ID, 60)
    current = resumedFrom(heldFlight(far))
    check("W8 but the last stop takes none along: the flight is over there", current.nextStop == 2, current.nextStop)
    far.stopAskedAfter = 90
    local landings = {}
    for index, place in ipairs({ { 60, 0 }, { 0, 0 }, { 0, 459 }, { 0, 460 } }) do
        HARNESS.flyOver(TARREN_MILL_ID, 0, 60)
        PersonalAddonFlights = heldFlight(far)
        local copy = setmetatable({}, { __index = ns })
        loadInto(copy, "Core/FlightTimes.lua")
        loadInto(copy, "Core/Flight.lua")
        copy.FlightTimes.Bind()
        copy.Flight.Follow("probe", { tookOff = function() end, landed = function() end })
        HARNESS.fire("PLAYER_ENTERING_WORLD", false, true)
        run(0.5)
        HARNESS.flyOver(TARREN_MILL_ID, place[1], place[2])
        run(TICK + FRAME)
        landings[index] = tostring(copy.Flight.LandsAt(copy.Flight.Current()))
        copy.Flight.Release("probe")
    end
    check("W8 with a stop asked for, the mount that is near a later stop may be landing there: that is the one, until 400 yards past it",
        concat(landings, " ") == "3 3 3 4", concat(landings, " "))
    far.stopAskedAfter = nil
    local passed = counter("flight", "stopsPassed")
    HARNESS.flyOver(11, 60)
    resumedFrom(heldFlight({ stops = { 21, 17, 13, 11, 10 }, names = { "A", "B", "C", "D", "E" } }))
    check("W8 each stop that went by counts", counter("flight", "stopsPassed") == passed + 3, counter("flight", "stopsPassed") - passed)
    local unplaced = { stops = { 21, 17, 9999, 13, 10 }, names = { "A", "B", "C", "D", "E" } }
    HARNESS.flyOver(TARREN_MILL_ID, 60)
    current = resumedFrom(heldFlight(unplaced))
    check("W8 a stop without a place among the later ones is passed over", current.nextStop == 5, current.nextStop)
    HARNESS.flyOver(KARGATH_ID, 60)
    current = resumedFrom(heldFlight(unplaced))
    check("W8 and is not taken for one that is near", current.nextStop == 2, current.nextStop)
    HARNESS.flyOver(KARGATH_ID, 60)
    local nexts = {}
    for index, nextStop in ipairs({ 0, 1, 5, 2.5, "2", 0 / 0, math.huge }) do
        far.nextStop = nextStop
        current = resumedFrom(heldFlight(far))
        nexts[index] = stopsOf(current) == "21-17-13-10" and tostring(current.nextStop) or "dropped"
    end
    check("W8 a next stop that is none of its stops: no stop is named, and the flight goes on", concat(nexts, " ") == "nil nil nil nil nil nil nil",
        concat(nexts, " "))
    far.nextStop = 2
    local marks = {}
    for index, undiscovered in ipairs({ "junk", { [2] = "yes", [3] = true }, { [1] = true, [4] = true, [99] = true } }) do
        far.undiscovered = undiscovered
        current = resumedFrom(heldFlight(far))
        for stop = 1, 4 do
            marks[#marks + 1] = current.undiscovered[stop] and format("%d:%d", index, stop) or nil
        end
    end
    check("W8 nothing but true says that a stop on the way is undiscovered", concat(marks, " ") == "2:3", concat(marks, " "))
    HARNESS.resetPhase30()
    flight().onTaxi = true
    before = counter("flight", "resumeDropped")
    local tooMany, manyNames = {}, {}
    for index = 1, 25 do
        tooMany[index], manyNames[index] = index, "Stop"
    end
    local taken, tried = {}, 0
    for name, changes in pairs({
        ["no stops"] = { stops = {} },
        ["one stop"] = { stops = { 21 } },
        ["25 stops"] = { stops = tooMany, names = manyNames },
        ["an id that is text"] = { stops = { 21, "17", 76 } },
        ["an id of 0"] = { stops = { 21, 0, 76 } },
        ["an id of 1.5"] = { stops = { 21, 1.5, 76 } },
        ["an infinite id"] = { stops = { 21, math.huge, 76 } },
        ["a missing name"] = { names = { "Kargath", "Hammerfall" } },
        ["stops that are no table"] = { stops = 5 },
        ["names that are no table"] = { names = "Kargath" },
        ["a start in the future"] = { startedOn = HARNESS.epoch + 50 },
        ["one over an hour old"] = { startedOn = HARNESS.epoch - 3601 },
        ["a start that is text"] = { startedOn = "now" },
        ["a start that is no number"] = { startedOn = 0 / 0 },
        ["a factor of 3"] = { speedFactor = 3 },
        ["a factor that is no number"] = { speedFactor = 0 / 0 },
        ["a stop asked for after -1 seconds"] = { stopAskedAfter = -1 },
        ["a stop asked for after an infinite time"] = { stopAskedAfter = math.huge },
        ["a stop asked for after no number"] = { stopAskedAfter = 0 / 0 },
    }) do
        tried = tried + 1
        local resumed, dropped = resumedFrom(heldFlight(changes))
        if not resumed or resumed.stops or dropped ~= before + tried then
            taken[#taken + 1] = name
        end
    end
    for _, junk in ipairs({ 5, "flight", true }) do
        tried = tried + 1
        local resumed, dropped = resumedFrom({ formatVersion = 2, routes = {}, current = junk })
        if not resumed or resumed.stops or dropped ~= before + tried then
            taken[#taken + 1] = tostring(junk)
        end
    end
    check("W8 each malformed held flight is dropped, and counted", #taken == 0 and tried == 22, concat(taken, ", "))
end

local function loginInFlightChecks()
    for index, order in ipairs({ "half a second between the two events", "one after the other" }) do
        if index == 2 then
            HARNESS.resetPhase30()
            flight().onTaxi = true
            loadUI(heldFlight(), false, 0)
        end
        run(1)
        check("W8 a login in mid-flight, " .. order .. ": no countdown", not boxShown() and ns.Flight.Current() ~= nil
            and ns.Flight.Current().stops == nil and counter("flight", "resumed") == 0)
        check("W8 " .. order .. ": nothing stays in the store", PersonalAddonFlights.current == nil and watch().held == nil)
        check("W8 " .. order .. ": the camera follows", near(turnMount(90), 90, 1.01), flight().view)
        land()
    end
    loadUI(heldFlight(), false, 0)
    check("W8 a login on the ground: the held flight has left the store", PersonalAddonFlights.current == nil
        and watch().held == nil)
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, true)
    flight().onTaxi = true
    run(0.3)
    check("W8 and nothing later brings it back", ns.Flight.Current() ~= nil and ns.Flight.Current().stops == nil)
    land()
end

-- The sessions ------------------------------------------------------------------------------------------------------------------------

-- Each group under pcall, so a breakage that raises in one still leaves the others their checks.
local function group(name, body)
    local ok, err = pcall(body)
    if not ok then
        failures[#failures + 1] = format("%s: the group raised -- %s", name, tostring(err))
    end
end

HARNESS.installFlightCVars()
if SESSION == "phase30" then
    PersonalAddonFlights = nil
    enterWorld(false)
elseif SESSION == "phase30-reload" or SESSION == "phase30-login" then
    -- GetTime begins again with the UI load; the wall clock goes on.
    HARNESS.now = 5
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    PersonalAddonFlights = heldFlight()
    flight().onTaxi, flight().facing = true, rad(120)
    enterWorld(SESSION == "phase30-reload", 25)
elseif SESSION == "phase30-badsaved" then
    PersonalAddonFlights = { formatVersion = 99, routes = { ["21-17"] = 262 }, current = heldFlight().current }
    enterWorld(true)
elseif SESSION == "phase30-noapi" then
    TakeTaxiNode, MoveViewLeftStart = nil, nil
    enterWorld(false)
end
local forbiddenBefore = HARNESS.forbidden

-- V1 moved to tests31.lua when Phase 31 bumped the version.

if SESSION == "phase30-noapi" then
    check("X2 without TakeTaxiNode the countdown is Unavailable, and says so once", featureState(COUNTDOWN) == STATE.UNAVAILABLE
        and occurrences(chatSince(0), "the flight countdown is off: this client's flight map cannot be read") == 1,
        featureState(COUNTDOWN))
    check("X2 without MoveViewLeftStart the camera is Unavailable, and says so once", featureState(CAMERA) == STATE.UNAVAILABLE
        and occurrences(chatSince(0), "the flight camera is off: this client cannot turn the view for an addon") == 1,
        featureState(CAMERA))
    check("X2 and nothing is left running", watch().followers == 0 and not watch().ticking and ns.Dispatch.SubscriptionCount("flight") == 0)
    local chat = said("flight")
    check("K1 both unavailable, with the reasons", has(chat, "countdown: unavailable: this client's flight map cannot be read")
        and has(chat, "camera: unavailable: this client cannot turn the view for an addon"), chat)
    flight().onTaxi = true
    HARNESS.fire("PLAYER_CONTROL_LOST")
    run(1)
    check("X2 a flight changes nothing", breakdownShown() and not boxShown() and ns.Flight.Current() == nil)
elseif SESSION == "phase30-badsaved" then
    check("T8 an unreadable store is reset, with one line", occurrences(chatSince(0), "the saved flight times were unreadable, so they were cleared") == 1
        and counter("flightTimes", "resetsOnBind") == 1 and PersonalAddonFlights.formatVersion == 2
        and next(PersonalAddonFlights.routes) == nil and PersonalAddonFlights.current == nil)
    check("T8 and the features are on", featureState(COUNTDOWN) == STATE.ENABLED and featureState(CAMERA) == STATE.ENABLED)
elseif SESSION == "phase30-reload" then
    group("W reload", reloadChecks)
elseif SESSION == "phase30-login" then
    group("W login in flight", loginInFlightChecks)
else
    check("V1 the features enable", featureState(COUNTDOWN) == STATE.ENABLED and featureState(CAMERA) == STATE.ENABLED)
    group("W login", loginChecks)
    group("T table", tableChecks)
    group("T times", timeChecks)
    group("T store", storeChecks)
    group("W boarding", boardingChecks)
    group("W unread", unreadChecks)
    group("W map", mapChecks)
    group("W unpicked", unpickedChecks)
    group("W hooks", hookChecks)
    group("W followers", followerChecks)
    group("W in flight", inFlightChecks)
    group("W stops", stopWatchChecks)
    group("W landing", landingPlaceChecks)
    group("B reading", readingChecks)
    group("B place", placeChecks)
    group("B stops", stopChecks)
    group("B keeping", keepingChecks)
    group("B box", boxChecks)
    group("B width", widthChecks)
    group("B aside", asideChecks)
    group("B preview", previewChecks)
    group("C follow", followChecks)
    group("C player", playerChecks)
    group("C picked", pickedHeadingChecks)
    group("C speed", speedChecks)
    group("C role", roleChecks)
    group("C heading", headingChecks)
    group("C script", scriptChecks)
    group("C controls", controlChecks)
    group("K", commandChecks)
    group("L", lifecycleChecks)
    -- Last: they load the addon three times more.
    group("C window", windowChecks)
    group("B first", firstEnableChecks)
end
check("X1 nothing of ours writes a client setting, picks or stops a flight, or moves the camera in any way but one",
    HARNESS.forbidden == forbiddenBefore, concat(HARNESS.forbiddenNames, " ", forbiddenBefore + 1))

-- Report ------------------------------------------------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(index)
    for _, needle in ipairs(HARNESS.expectedFaults) do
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
