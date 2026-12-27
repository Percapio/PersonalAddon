-- Core/FlightTimes.lua
-- How long a flight takes (Architecture/20261226-Phase30.md section 4, 20261226-Patch07.md section 4). The
-- client never says, but its tables hold every flight path, so a route's time is the yards along it at a flight
-- mount's speed. Once a route has been flown, its time is the average of its last ten complete flights (Patch 07
-- D4; Architecture/PROJECT.md, S19).
--
-- KEPT AS IF FLOWN WITHOUT FREQUENT FLIER, whose mounts fly 20% faster, and for every character of the
-- account, in PersonalAddonFlights. A route is the flight that was picked, with its stops: a flight from here
-- to there says nothing about the legs between.
--
-- The saved file is user-editable, so nothing in it is taken on faith: the top level is checked at the
-- bind, a route's times when they are read, and a held flight by Core/Flight.lua.

local ADDON_NAME, ns = ...

local FlightTimes = {}
ns.FlightTimes = FlightTimes

local type, pairs, ipairs, format = type, pairs, ipairs, string.format
local floor, concat, insert, remove = math.floor, table.concat, table.insert, table.remove

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN

local SAVED_VARIABLE = "PersonalAddonFlights"
local COUNTER_OWNER = "flightTimes"
-- Phase 30's store: one number a route. It becomes the first of the route's times (Patch 07 D5).
local FIRST_FORMAT_VERSION = 1

local BIND = { FRESH = "Fresh", KEPT = "Kept", CONVERTED = "Converted", RESET = "Reset" }
local SOURCE = { CALCULATED = "Calculated", FLOWN = "Flown" }
local KEEP = { KEPT = "Kept", ODD = "Odd", FULL = "Full" }
FlightTimes.BIND = BIND
FlightTimes.SOURCE = SOURCE
FlightTimes.KEEP = KEEP

local COUNTER_NAMES = { "kept", "odd", "full", "malformed", "legsUnknown", "perkUnread", "converted", "resetsOnBind" }
FlightTimes.COUNTER_NAMES = COUNTER_NAMES

local function newStore()
    return { formatVersion = ns.FLIGHTS_FORMAT_VERSION, routes = {}, log = {} }
end

local state = {
    bound = false,
    -- Empty and unsaved until the bind.
    store = newStore(),
    -- The flight the last UI load held, until TakeHeld is asked for it.
    held = nil,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(COUNTER_OWNER), name)
end

-- Whether a value is a length a flight can have. A value that is no number, NaN included, is not.
local function plausible(seconds)
    return type(seconds) == "number" and seconds > 0 and seconds <= ns.FLIGHT_LONGEST_SECONDS
end

-- Phase 30's routes as this format's. A time that is malformed goes, uncounted: the route is as if never flown.
local function convertedRoutes(routes)
    local converted = {}
    for key, seconds in pairs(routes) do
        converted[key] = plausible(seconds) and { seconds } or nil
    end
    return converted
end

-- Binds PersonalAddonFlights once per UI load, from Registry's ADDON_LOADED.
-- post: Fresh (no saved table: an empty store, silently); Reset (not a table, a format version of neither kind, or
--       no routes table: an empty store, one line, resetsOnBind); Converted, from Phase 30's; Kept. The flight the
--       last UI load held leaves the store and waits for TakeHeld. Only the store's own fields go on: anything
--       else in the saved table is dropped
function FlightTimes.Bind()
    if state.bound then
        return BIND.KEPT
    end
    state.bound = true
    local persisted = _G[SAVED_VARIABLE]
    local outcome
    if persisted == nil then
        outcome = BIND.FRESH
    elseif type(persisted) ~= "table" or type(persisted.routes) ~= "table"
            or (persisted.formatVersion ~= ns.FLIGHTS_FORMAT_VERSION and persisted.formatVersion ~= FIRST_FORMAT_VERSION) then
        outcome = BIND.RESET
        bump("resetsOnBind")
        ns.Log.OnceError("flights:reset", "the saved flight times were unreadable, so they were cleared")
    else
        state.held = persisted.current
        if persisted.formatVersion == FIRST_FORMAT_VERSION then
            outcome = BIND.CONVERTED
            bump("converted")
            state.store.routes = convertedRoutes(persisted.routes)
        else
            outcome = BIND.KEPT
            state.store.routes = persisted.routes
            state.store.log = type(persisted.log) == "table" and persisted.log or {}
        end
    end
    _G[SAVED_VARIABLE] = state.store
    return outcome
end

-- The calculated times ----------------------------------------------------------------------------------

-- The seconds from take-off to each stop, by the stop's index, and the whole flight's. Nil when the table
-- lacks a leg of the route. Once the mount has changed to its faster speed it keeps it until it lands.
local function calculate(stops)
    local slow, fast = ns.TAXI_YARDS_PER_SECOND, ns.TAXI_FAST_YARDS_PER_SECOND
    local arrivals, total, isFast = {}, 0, false
    for index = 2, #stops do
        local leg = ns.FlightPaths.Leg(stops[index - 1], stops[index])
        if not leg then
            return nil
        end
        local slowYards = isFast and 0 or leg.fastFrom or leg.yards
        total = total + slowYards / slow + (leg.yards - slowYards) / fast
        isFast = isFast or leg.fastFrom ~= nil
        arrivals[index] = total
    end
    return arrivals, total
end

-- The flown times ----------------------------------------------------------------------------------------

local function routeKey(stops)
    return concat(stops, "-")
end

-- What is sound in a saved value that should be a route's times: the times a flight can have, up to the first hole,
-- the last ten of them, oldest first. Nil for none, and for no table. Changes nothing.
local function soundTimes(saved)
    local sound = {}
    for _, seconds in ipairs(type(saved) == "table" and saved or {}) do
        if plausible(seconds) then
            sound[#sound + 1] = seconds
        end
    end
    while #sound > ns.FLIGHT_TIMES_PER_ROUTE do
        remove(sound, 1)
    end
    return #sound > 0 and sound or nil
end

-- The average of a route's times and how many there are, or nil.
local function averageOf(times)
    if not times then
        return nil
    end
    local sum = 0
    for _, seconds in ipairs(times) do
        sum = sum + seconds
    end
    return sum / #times, #times
end

-- A route's times, after the store has lost what is not sound in them: malformed, once, when it loses anything. Nil,
-- and the route gone, when nothing is left.
local function timesOf(key)
    local saved = state.store.routes[key]
    if saved == nil then
        return nil
    end
    local sound = soundTimes(saved)
    if not sound or #sound ~= #saved then
        bump("malformed")
    end
    state.store.routes[key] = sound
    return sound
end

-- What is known of a route with this average of so many flights, or with none.
local function expectation(stops, average, flights)
    local arrivals, total = calculate(stops)
    if not average then
        return arrivals and { arrivals = arrivals, source = SOURCE.CALCULATED, flights = 0 } or nil
    end
    if not arrivals then
        return { arrivals = { [#stops] = average }, source = SOURCE.FLOWN, flights = flights }
    end
    for index = 2, #stops do
        arrivals[index] = arrivals[index] * average / total
    end
    return { arrivals = arrivals, source = SOURCE.FLOWN, flights = flights }
end

-- When a flight reaches each of its stops, for a character without the perk.
-- post: { arrivals, source, flights }: seconds from take-off by the stop's index, the start being 1. Calculated;
--       or Flown, when the route has been flown: the calculated ones scaled so that the last is the average of
--       those flights, or the last alone when the table lacks a leg. Nil for fewer than two stops, and,
--       legsUnknown, for a route with a leg the table lacks that was never flown
function FlightTimes.Expect(stops)
    if #stops < 2 then
        return nil
    end
    local expected = expectation(stops, averageOf(timesOf(routeKey(stops))))
    if not expected then
        bump("legsUnknown")
    end
    return expected
end

-- The same answer for /pa flight, which changes nothing: no counter moves and nothing is dropped.
function FlightTimes.Peek(stops)
    if #stops < 2 then
        return nil
    end
    return expectation(stops, averageOf(soundTimes(state.store.routes[routeKey(stops)])))
end

-- How many routes the store holds, and how many sound times they have. Changes nothing.
function FlightTimes.Count()
    local routes, flights = 0, 0
    for _, saved in pairs(state.store.routes) do
        routes = routes + 1
        flights = flights + #(soundTimes(saved) or {})
    end
    return routes, flights
end

-- Keeps the time of a complete flight, to a tenth of a second. The oldest goes when there are more than ten.
-- pre:  seconds is the time in the air times the flight's speedFactor, and the flight ended where it was going
-- post: Odd for a time no flight has, or fewer than two stops; Full for a new route at FLIGHT_ROUTES_MAXIMUM;
--       otherwise Kept. Each counts
function FlightTimes.Keep(stops, seconds)
    if #stops < 2 or not plausible(seconds) then
        bump("odd")
        return KEEP.ODD
    end
    local key = routeKey(stops)
    local times = timesOf(key)
    if not times then
        if FlightTimes.Count() >= ns.FLIGHT_ROUTES_MAXIMUM then
            bump("full")
            return KEEP.FULL
        end
        times = {}
        state.store.routes[key] = times
    end
    insert(times, floor(seconds * 10 + 0.5) / 10)
    if #times > ns.FLIGHT_TIMES_PER_ROUTE then
        remove(times, 1)
    end
    bump("kept")
    return KEEP.KEPT
end

-- Forgets every flown time, and the log. Returns how many routes there were.
function FlightTimes.Forget()
    local routes = FlightTimes.Count()
    state.store.routes, state.store.log = {}, {}
    return routes
end

-- The log (Patch 07 D7) -----------------------------------------------------------------------------------------

-- Notes a flight that has ended: what was shown and what it took. The oldest goes when there are more than twenty.
function FlightTimes.Note(record)
    local log = state.store.log
    log[#log + 1] = record
    while #log > ns.FLIGHT_LOG_CAPACITY do
        remove(log, 1)
    end
end

-- What the last flight noted took and what was shown at its take-off, in seconds. Nil for a record that is no table or
-- took a time no flight can take; the second alone nil when it is no such time.
function FlightTimes.LastNoted()
    local record = state.store.log[#state.store.log]
    if type(record) ~= "table" or not plausible(record.flown) then
        return nil
    end
    return record.flown, plausible(record.shown) and record.shown or nil
end

-- Frequent Flier ---------------------------------------------------------------------------------------

-- Whether this character has the perk; nil when the client does not say.
function FlightTimes.ReadPerk()
    local book = _G.C_SpellBook
    local kind, known = ClientRead.Call(type(book) == "table" and book.IsSpellKnown or nil, "boolean",
        ns.FREQUENT_FLIER_SPELL)
    if kind ~= PLAIN then
        return nil
    end
    return known
end

-- How much faster than usual this character flies: 1 without the perk, and 1, perkUnread, when it does not
-- read.
function FlightTimes.SpeedFactor()
    local known = FlightTimes.ReadPerk()
    if known == nil then
        bump("perkUnread")
    end
    return known and ns.FREQUENT_FLIER_SPEED or 1
end

-- The flight in the air, for a /reload (section 5.4) -----------------------------------------------------

-- Holds a flight in the store, so that the next UI load finds it. Nil clears it.
function FlightTimes.HoldCurrent(flight)
    state.store.current = flight
end

-- The flight the last UI load held, unchecked, once.
function FlightTimes.TakeHeld()
    local held = state.held
    state.held = nil
    return held
end

function FlightTimes.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(COUNTER_OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end
