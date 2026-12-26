-- Core/ReagentSources.lua
-- Where a reagent comes from (Architecture/20261225-Phase29.md section 4), from three sources in
-- turn: the first that answers wins (D2).
--
--   1. The user's table of gathered reagents, by English item name (Core/ReagentZones.lua).
--   2. The fish table, by item id (Core/FishingZones.lua).
--   3. The creatures that drop the item, and where they spawn, from QuestieDB through its bridge.
--      Its licence keeps its data out of this repo, so it is read in the game.
--
-- THE FIRST TWO ANSWER AT ONCE; THE THIRD IS A WALK. An item can have hundreds of droppers, and each
-- read of QuestieDB is a fresh copy. So the caller runs WalkStep from a WorkQueue step of its own, a
-- few creatures a frame, and the finished answer is kept by item id for the UI load. This module owns
-- no feature, so it queues nothing.
--
-- SPAWN POINTS COUNT CREATURES, NOT DROP CHANCES (D3): QuestieDB has no chances for this. A zone full
-- of creatures that rarely drop the item can come first.
--
-- QuestieDB gives ids and numbers only. The zones' names are the client's, in its language; the two
-- tables are in English.

local ADDON_NAME, ns = ...

local ReagentSources = {}
ns.ReagentSources = ReagentSources

local type, pairs, ipairs, format, tostring = type, pairs, ipairs, string.format, tostring
local min, max, concat, sort = math.min, math.max, table.concat, table.sort

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local Bridge = ns.QuestieDBBridge
local DROPS, SPAWNS = Bridge.DROPS, Bridge.SPAWNS

local COUNTER_OWNER = "reagentSources"

-- A SourceReading's kinds: Placed { text }; Fished { entry }; Looted { zones, lowest?, highest?,
-- creatures }; Widespread { creatures }; Nowhere; Unread { reason, why? }.
local KIND = {
    PLACED = "Placed", FISHED = "Fished", LOOTED = "Looted", WIDESPREAD = "Widespread",
    NOWHERE = "Nowhere", UNREAD = "Unread",
}
-- Why an item was not read. Unavailable carries the reason in why.
local UNREAD = { NOT_WALKED = "NotWalked", NAME_NOT_LOADED = "NameNotLoaded", UNAVAILABLE = "Unavailable" }
-- What a step of a walk answers: Continue; Done and the reading; Unavailable and why.
local WALK = { CONTINUE = "Continue", DONE = "Done", UNAVAILABLE = "Unavailable" }
ReagentSources.KIND = KIND
ReagentSources.UNREAD = UNREAD
ReagentSources.WALK = WALK
ReagentSources.COUNTER_NAMES = {
    "zoneWalks", "creaturesRead", "creaturesUnread", "walksUnavailable", "zonesUnnamed", "factionUnread",
    "answersDropped",
}

-- QuestieDB's letter for each faction, by UnitFactionGroup's word.
local FACTION_LETTER = { Alliance = "A", Horde = "H" }

local NOWHERE = { kind = KIND.NOWHERE }

local state = {
    -- Finished answers by item id, for the UI load: the character's faction does not move within one.
    -- A correction another addon registers in QuestieDB later is not seen until the next.
    kept = {},
    keptCount = 0,
}

local function bump(name, amount)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(COUNTER_OWNER), name, amount)
end

-- A reading of an item that was not read, and why.
function ReagentSources.Unread(reason, why)
    return { kind = KIND.UNREAD, reason = reason, why = why }
end

-- One answer past the capacity empties the memory first: a UI load that asks about so many items is
-- not the usual one, and what is on show is walked again.
local function keep(itemId, reading)
    if state.kept[itemId] == nil then
        if state.keptCount >= ns.LOOT_ANSWER_CAPACITY then
            bump("answersDropped", state.keptCount)
            state.kept, state.keptCount = {}, 0
        end
        state.keptCount = state.keptCount + 1
    end
    state.kept[itemId] = reading
end

-- What can be said at once about where an item comes from.
-- post: Placed when the user's table has the item's name; else Fished when the fish table has its id:
--       no fish in it is in the user's table, so a missing name changes nothing here; else Unread
--       (NameNotLoaded) when there is no name, because the user's table comes first and cannot be
--       asked; else the answer kept from an earlier walk; else Unread (NotWalked)
function ReagentSources.Known(itemId, name)
    local text = name and ns.REAGENT_ZONES[name]
    if text then
        return { kind = KIND.PLACED, text = text }
    end
    local entry = ns.FISHING_ZONES[itemId]
    if entry then
        return { kind = KIND.FISHED, entry = entry }
    end
    if not name then
        return ReagentSources.Unread(UNREAD.NAME_NOT_LOADED)
    end
    return state.kept[itemId] or ReagentSources.Unread(UNREAD.NOT_WALKED)
end

-- Whether a walk is what a reading is missing.
function ReagentSources.NeedsWalk(reading)
    return reading.kind == KIND.UNREAD and reading.reason == UNREAD.NOT_WALKED
end

-- The walk (section 4.2) --------------------------------------------------------------------------

-- The letter QuestieDB marks the player's faction by, or nil, counted, when it does not read plain
-- or is neither.
local function playerFaction()
    local kind, faction = ClientRead.Call(_G.UnitFactionGroup, "string", "player")
    local letter = kind == PLAIN and FACTION_LETTER[faction] or nil
    if not letter then
        bump("factionUnread")
    end
    return letter
end

-- A walk over the creatures that drop one item. Nothing is read yet but the player's faction.
-- pre:  Known answered Unread (NotWalked): the item has a name, and neither table has it
function ReagentSources.NewWalk(itemId)
    bump("zoneWalks")
    local faction = playerFaction()
    return {
        itemId = itemId,
        faction = faction,
        creatures = nil,
        nextIndex = 1,
        -- By the zone's area id: { points, lowest?, highest? }.
        tallies = {},
        counted = 0,
        -- Whether the answer may be kept: the faction and every creature so far read.
        complete = faction ~= nil,
    }
end

local function lower(first, second)
    return first and second and min(first, second) or first or second
end

local function higher(first, second)
    return first and second and max(first, second) or first or second
end

-- Takes points and levels into a tally.
local function addTo(tally, points, lowest, highest)
    tally.points = tally.points + points
    tally.lowest = lower(tally.lowest, lowest)
    tally.highest = higher(tally.highest, highest)
end

-- Adds one creature to a walk. One friendly to the player's faction alone is left out (D5): "AH" is a
-- neutral creature, and with the faction unread none is.
local function countCreature(walk, creatureId)
    local kind, spawns = Bridge.CreatureSpawns(creatureId)
    if kind ~= SPAWNS.SPAWNS then
        bump("creaturesUnread")
        walk.complete = false
        return
    end
    if walk.faction and spawns.friendlyTo == walk.faction then
        return
    end
    local placed = false
    for areaId, points in pairs(spawns.points) do
        local zone = Bridge.ZoneOfArea(areaId)
        if zone then
            placed = true
            local tally = walk.tallies[zone]
            if not tally then
                tally = { points = 0 }
                walk.tallies[zone] = tally
            end
            addTo(tally, points, spawns.lowest, spawns.highest)
        end
    end
    if placed then
        walk.counted = walk.counted + 1
    end
end

-- The zones of a finished walk, best first: most spawn points, then by name. Two areas the client
-- gives one name are one zone. One whose name does not read is left out, counted.
-- post: Looted, its levels those of the first ZONES_SHOWN zones; Nowhere when no zone is left
local function rankZones(walk)
    local mapApi = _G.C_Map
    local areaInfo = type(mapApi) == "table" and mapApi.GetAreaInfo or nil
    local ranked, byName = {}, {}
    for zone, tally in pairs(walk.tallies) do
        local kind, name = ClientRead.Call(areaInfo, "string", zone)
        if kind == PLAIN and name ~= "" then
            local named = byName[name]
            if not named then
                named = { name = name, points = 0 }
                byName[name] = named
                ranked[#ranked + 1] = named
            end
            addTo(named, tally.points, tally.lowest, tally.highest)
        else
            bump("zonesUnnamed")
        end
    end
    if #ranked == 0 then
        return NOWHERE
    end
    sort(ranked, function(first, second)
        if first.points ~= second.points then
            return first.points > second.points
        end
        return first.name < second.name
    end)
    local zones, lowest, highest = {}, nil, nil
    for index, named in ipairs(ranked) do
        zones[index] = named.name
        if index <= ns.ZONES_SHOWN then
            lowest, highest = lower(lowest, named.lowest), higher(highest, named.highest)
        end
    end
    return { kind = KIND.LOOTED, zones = zones, lowest = lowest, highest = highest, creatures = walk.counted }
end

local function finish(walk, reading)
    if walk.complete then
        keep(walk.itemId, reading)
    end
    return WALK.DONE, reading
end

local function unavailable(why)
    bump("walksUnavailable")
    return WALK.UNAVAILABLE, why
end

-- One step of a walk.
-- pre:  called from a WorkQueue step of the caller's
-- post: Unavailable and why, with nothing kept, when the bridge is not Available or does not answer
--       what drops the item. Done with Widespread, and no creature read, when more than
--       LOOT_CREATURES_MAXIMUM creatures drop it. Otherwise at most LOOT_CREATURES_PER_STEP creatures
--       are read: Continue while any is left, then Done with Looted or Nowhere. Done's reading is kept
--       when every creature and the faction read; one past LOOT_ANSWER_CAPACITY empties the memory
function ReagentSources.WalkStep(walk)
    if not Bridge.IsAvailable() then
        return unavailable("QuestieDB is " .. tostring((Bridge.State())))
    end
    if not walk.creatures then
        local kind, found = Bridge.DroppingCreatures(walk.itemId, ns.LOOT_CREATURES_MAXIMUM)
        if kind == DROPS.UNANSWERED then
            return unavailable("QuestieDB did not answer")
        end
        if kind == DROPS.TOO_MANY then
            return finish(walk, { kind = KIND.WIDESPREAD, creatures = found })
        end
        walk.creatures = found
    end
    local last = min(walk.nextIndex + ns.LOOT_CREATURES_PER_STEP - 1, #walk.creatures)
    for index = walk.nextIndex, last do
        countCreature(walk, walk.creatures[index])
    end
    bump("creaturesRead", last - walk.nextIndex + 1)
    walk.nextIndex = last + 1
    if walk.nextIndex <= #walk.creatures then
        return WALK.CONTINUE
    end
    return finish(walk, rankZones(walk))
end

-- The words (section 4.3) -------------------------------------------------------------------------

-- " (level 1-17)", " (level 12)" when both are the same, or nothing when either is missing.
local function levelText(reading)
    local lowest, highest = reading.lowest, reading.highest
    if not (lowest and highest) then
        return ""
    end
    if lowest == highest then
        return format(" (level %d)", lowest)
    end
    return format(" (level %d-%d)", lowest, highest)
end

local function seasonText(entry)
    return entry.season and format(" (%s)", entry.season) or ""
end

-- The first ZONES_SHOWN zones, then how many more.
local function shownZones(zones)
    local shown = min(#zones, ns.ZONES_SHOWN)
    local text = concat(zones, ", ", 1, shown)
    if #zones > shown then
        text = format("%s, +%d more", text, #zones - shown)
    end
    return text
end

-- The line a tooltip gains, or nil for a reading that says nothing. Pure.
function ReagentSources.TooltipLine(reading)
    if reading.kind == KIND.PLACED then
        return "Found in: " .. reading.text
    elseif reading.kind == KIND.FISHED then
        return "Fished in: " .. shownZones(reading.entry.zones) .. seasonText(reading.entry)
    elseif reading.kind == KIND.LOOTED then
        return "Looted in: " .. shownZones(reading.zones) .. levelText(reading)
    elseif reading.kind == KIND.WIDESPREAD then
        return "Drops in many zones"
    end
    return nil
end

-- Everything a reading holds, for /pa craft: every zone, a fish's source, how many creatures, and for
-- an item that was not read, why. Pure.
function ReagentSources.FullText(reading)
    if reading.kind == KIND.PLACED then
        return reading.text
    elseif reading.kind == KIND.FISHED then
        local entry = reading.entry
        return format("%s%s; fished, from %s", concat(entry.zones, ", "), seasonText(entry), entry.source)
    elseif reading.kind == KIND.LOOTED then
        return format("%s%s; dropped by %d creature%s", concat(reading.zones, ", "), levelText(reading),
            reading.creatures, reading.creatures == 1 and "" or "s")
    elseif reading.kind == KIND.WIDESPREAD then
        return format("many; dropped by %d creatures", reading.creatures)
    elseif reading.kind == KIND.NOWHERE then
        return "none listed"
    elseif reading.reason == UNREAD.NAME_NOT_LOADED then
        return "the name is not cached yet"
    elseif reading.reason == UNREAD.NOT_WALKED then
        return "not looked up yet"
    end
    return "not read: " .. tostring(reading.why)
end

function ReagentSources.CounterLine()
    local values = ns.Diagnostics.CountersFor(COUNTER_OWNER)
    local parts = {}
    for index, name in ipairs(ReagentSources.COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

-- For the harness, which starts a scenario with nothing kept; nothing in the addon calls it.
function ReagentSources.Reset()
    state.kept, state.keptCount = {}, 0
end
