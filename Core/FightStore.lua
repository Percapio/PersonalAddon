-- Core/FightStore.lua
-- The last fifty fights, and the kinds of creature that have run from the player, in PersonalAddonFights
-- (Architecture/20270101-Phase32.md section 4.3; 20270101-Phase33.md section 9.1).
--
-- A FIGHT HAS ONE OF TWO SHAPES. Since 1.23 it has its highest score, the seconds of RUN, and those at each number of
-- DEF's bars. A fight of 1.22 has the seconds in each row of the gauge of then, and none of the others. The bind leaves
-- nothing in between, so a reader has to ask one thing: whether it has bars.
--
-- FOR EVERY CHARACTER OF THE ACCOUNT, and without a name in it: a fight is numbers, and a kind is a creature's id.
-- That a kind runs is all that is kept of it. This is no monster database (D23; Architecture/PROJECT.md, S29).
--
-- JUDGED ONCE, AT THE BIND. The saved file is user-editable, so nothing in it is taken on faith: each fight is made
-- anew from the fields that were checked, and one that cannot be trusted is dropped. What is read later needs no
-- second look, so a reading command moves no counter.

local ADDON_NAME, ns = ...

local FightStore = {}
ns.FightStore = FightStore

local type, pairs, ipairs, format = type, pairs, ipairs, string.format
local concat, remove, sort = table.concat, table.remove, table.sort
local huge, min = math.huge, math.min

local SAVED_VARIABLE = "PersonalAddonFights"
local COUNTER_OWNER = "fightStore"

local BIND = { FRESH = "Fresh", KEPT = "Kept", RESET = "Reset" }
local LEARN = { LEARNED = "Learned", KNOWN = "Known", FULL = "Full" }
FightStore.BIND = BIND
FightStore.LEARN = LEARN

local COUNTER_NAMES = { "resetsOnBind", "malformed", "kindsFull" }
FightStore.COUNTER_NAMES = COUNTER_NAMES

-- The numbers every fight has: when it began by the calendar, its length, the most mobs at once, the unplanned adds,
-- the runs and those that got away, the mana by what it went on, and the seconds low on mana.
local NUMBERS = { "at", "seconds", "most", "adds", "runners", "gotAway", "offence", "heals", "hammers", "low" }

-- What a fight has beside its bars, since 1.23: its highest score, and the seconds the gauge said RUN.
local SCORES = { "score", "run" }

local RETIRED_ROW = {}
for _, row in ipairs(ns.FIGHT_LOG_RETIRED_ROWS) do
    RETIRED_ROW[row] = true
end

-- The largest id the client's tables hold.
local LARGEST_ID = 2147483647

local function newStore()
    return { formatVersion = ns.FIGHTS_FORMAT_VERSION, fights = {}, runnerKinds = {} }
end

local state = {
    bound = false,
    -- Empty and unsaved until the bind.
    store = newStore(),
    kindCount = 0,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(COUNTER_OWNER), name)
end

-- The bind --------------------------------------------------------------------------------------------------

-- A number a fight can have. NaN is not at least 0.
local function trusted(value)
    return type(value) == "number" and value >= 0 and value < huge
end

-- The seconds in each row of 1.22's gauge, or nil when one of them is no row or no such number.
local function trustedRows(saved)
    if type(saved) ~= "table" then
        return nil
    end
    local rows = {}
    for row, seconds in pairs(saved) do
        if not RETIRED_ROW[row] or not trusted(seconds) then
            return nil
        end
        rows[row] = seconds
    end
    return rows
end

-- The seconds at each number of DEF's bars, from none to all: a list of as many numbers and nothing else, or nil.
local function trustedBars(saved)
    if type(saved) ~= "table" then
        return nil
    end
    local bars, count = {}, 0
    for index, seconds in pairs(saved) do
        if type(index) ~= "number" or index < 1 or index > ns.DEFENCE_BARS + 1 or index % 1 ~= 0 or not trusted(seconds) then
            return nil
        end
        bars[index], count = seconds, count + 1
    end
    return count == ns.DEFENCE_BARS + 1 and bars or nil
end

-- Copies the numbers of these names from a saved fight into one of ours. False when one of them cannot be trusted.
local function copyNumbers(saved, fight, names)
    for _, name in ipairs(names) do
        if not trusted(saved[name]) then
            return false
        end
        fight[name] = saved[name]
    end
    return true
end

-- Whether a value is a mark a fight may have or lack.
local function isMark(value)
    return value == nil or type(value) == "boolean"
end

-- A saved fight made anew from its own fields and no others, or nil when one of them cannot be trusted. The damage
-- taken may be missing, and so may the two marks: that the player died, and that a mob was beyond every score. With bars
-- it is a fight of 1.23, which needs its score and RUN's seconds too, and any rows are nobody's; without, one of 1.22.
local function rebuiltFight(saved)
    if type(saved) ~= "table" or (saved.taken ~= nil and not trusted(saved.taken)) or not isMark(saved.died)
            or not isMark(saved.beyond) then
        return nil
    end
    local fight = { taken = saved.taken, died = saved.died }
    if saved.bars ~= nil then
        fight.bars, fight.beyond = trustedBars(saved.bars), saved.beyond
        if not fight.bars or not copyNumbers(saved, fight, SCORES) then
            return nil
        end
    else
        fight.rows = trustedRows(saved.rows)
        if not fight.rows then
            return nil
        end
    end
    return copyNumbers(saved, fight, NUMBERS) and fight or nil
end

-- The saved fights that can be trusted, oldest first, the newest of them when there are too many.
local function rebuiltFights(saved)
    local fights = {}
    for index = 1, #saved do
        local fight = rebuiltFight(saved[index])
        if fight then
            fights[#fights + 1] = fight
        else
            bump("malformed")
        end
    end
    while #fights > ns.FIGHT_LOG_CAPACITY do
        remove(fights, 1)
    end
    return fights
end

-- The saved kinds that can be trusted, the lowest ids when there are too many, and how many they are.
local function rebuiltKinds(saved)
    local ids = {}
    for id, runs in pairs(saved) do
        if type(id) == "number" and id >= 1 and id <= LARGEST_ID and id % 1 == 0 and runs == true then
            ids[#ids + 1] = id
        end
    end
    sort(ids)
    local kinds, count = {}, min(#ids, ns.RUNNER_KIND_CAPACITY)
    for index = 1, count do
        kinds[ids[index]] = true
    end
    return kinds, count
end

-- Binds PersonalAddonFights once per UI load, from Registry's ADDON_LOADED.
-- post: Fresh (no saved table: an empty store, silently); Reset (not a table, another format version, or no tables
--       of fights and kinds: an empty store, one line, resetsOnBind); Kept, without what cannot be trusted. Only the
--       store's own fields go on
function FightStore.Bind()
    if state.bound then
        return BIND.KEPT
    end
    state.bound = true
    local saved = _G[SAVED_VARIABLE]
    local outcome
    if saved == nil then
        outcome = BIND.FRESH
    elseif type(saved) ~= "table" or saved.formatVersion ~= ns.FIGHTS_FORMAT_VERSION
            or type(saved.fights) ~= "table" or type(saved.runnerKinds) ~= "table" then
        outcome = BIND.RESET
        bump("resetsOnBind")
        ns.Log.OnceError("fights:reset", "the saved fight log was unreadable, so it was cleared")
    else
        outcome = BIND.KEPT
        state.store.fights = rebuiltFights(saved.fights)
        state.store.runnerKinds, state.kindCount = rebuiltKinds(saved.runnerKinds)
    end
    _G[SAVED_VARIABLE] = state.store
    return outcome
end

-- The fights ------------------------------------------------------------------------------------------------

-- Keeps a fight, as the newest. The record itself is saved, so what is written into it later is saved too.
function FightStore.Add(record)
    local fights = state.store.fights
    fights[#fights + 1] = record
    while #fights > ns.FIGHT_LOG_CAPACITY do
        remove(fights, 1)
    end
end

-- The fights, newest first, as a new list of the saved records.
function FightStore.Fights()
    local newestFirst, fights = {}, state.store.fights
    for index = #fights, 1, -1 do
        newestFirst[#newestFirst + 1] = fights[index]
    end
    return newestFirst
end

-- Forgets every fight, and answers how many there were. The kinds stay.
function FightStore.Clear()
    local count = #state.store.fights
    state.store.fights = {}
    return count
end

-- The kinds that run ----------------------------------------------------------------------------------------

-- Whether a creature of this kind has run from the player. No id, no.
function FightStore.IsRunnerKind(npcId)
    return npcId ~= nil and state.store.runnerKinds[npcId] == true
end

-- Remembers that a kind runs. Full when there is no room for another.
function FightStore.LearnRunnerKind(npcId)
    if FightStore.IsRunnerKind(npcId) then
        return LEARN.KNOWN
    end
    if state.kindCount >= ns.RUNNER_KIND_CAPACITY then
        bump("kindsFull")
        return LEARN.FULL
    end
    state.store.runnerKinds[npcId] = true
    state.kindCount = state.kindCount + 1
    return LEARN.LEARNED
end

function FightStore.RunnerKindCount()
    return state.kindCount
end

-- Forgets every kind, and answers how many there were. The fights stay.
function FightStore.ForgetRunnerKinds()
    local count = state.kindCount
    state.store.runnerKinds, state.kindCount = {}, 0
    return count
end

function FightStore.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(COUNTER_OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

function FightStore.Inspect()
    return {
        bound = state.bound,
        store = state.store,
        kindCount = state.kindCount,
        counters = ns.Diagnostics.CountersFor(COUNTER_OWNER),
    }
end
