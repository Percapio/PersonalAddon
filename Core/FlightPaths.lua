-- Core/FlightPaths.lua
-- The flight paths as Core/FlightPathData.lua holds them, parsed at the first use: how long a leg is, where
-- on it the mount changes to its faster speed, and where a flight point is (Architecture/20261226-Patch07.md
-- section 4.2). Core/FlightTimes.lua asks for legs and Core/Flight.lua for places.

local ADDON_NAME, ns = ...

local FlightPaths = {}
ns.FlightPaths = FlightPaths

local pairs, tonumber, gmatch, match = pairs, tonumber, string.gmatch, string.match

local parsed = nil

local function tables()
    if parsed then
        return parsed
    end
    parsed = { legs = {}, places = {} }
    for start, stops in pairs(ns.FLIGHT_PATH_DATA.legs) do
        local row = {}
        for stop, yards, fastFrom in gmatch(stops, "(%d+):(%d+)/?(%d*)") do
            row[tonumber(stop)] = { yards = tonumber(yards), fastFrom = tonumber(fastFrom) }
        end
        parsed.legs[start] = row
    end
    for id, place in pairs(ns.FLIGHT_PATH_DATA.points) do
        local north, west = match(place, "^(%-?%d+) (%-?%d+)$")
        parsed.places[id] = { north = tonumber(north), west = tonumber(west) }
    end
    return parsed
end

-- The leg from one flight point to the next: { yards, fastFrom }, fastFrom being the yards at which the mount
-- changes to its faster speed, or nil. Nil when the table lacks the leg.
function FlightPaths.Leg(start, stop)
    local row = tables().legs[start]
    return row and row[stop]
end

-- Where a flight point is: { north, west } in yards, as UnitPosition counts them. Nil for one the table lacks.
function FlightPaths.Place(id)
    return tables().places[id]
end
