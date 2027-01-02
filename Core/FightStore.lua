-- Core/FightStore.lua
-- The last two hundred fights, and the kinds of creature that have run from the player, in PersonalAddonFights
-- (Architecture/20270101-Phase32.md section 4.3; 20270101-Phase33.md section 9.1; 20270101-Patch09.md section 4.2).
--
-- A FIGHT HAS ONE OF THREE SHAPES. Since 1.23 it has its highest score, the seconds of RUN, and those at each number of
-- DEF's bars. Since 1.23.1 it has its mobs beside those, and what it was expected to cost. A fight of 1.22 has the seconds
-- in each row of the gauge of then, and none of the others. The bind leaves nothing in between, so a reader has to ask two
-- things: whether it has bars, and whether it has mobs.
--
-- WHICH ONE GOES when there is one too many: one against mobs far under the player's level, which says nothing of the next
-- (20270102-Patch10.md section 4). Without one, of the older ones the one that cost the least, for the costly ones are what
-- the log is there to remember (D8).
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

local type, pairs, ipairs, next, format = type, pairs, ipairs, next, string.format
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

-- What it may have beside its mobs, since 1.23.1: the player's full health, the damage done, and the share it was expected
-- to cost. And the marks it may have: that no number was enough, and that it was not fought alone.
local MAY_HAVE = { "health", "done", "expected" }
local MARKS = { "tooMuch", "shared" }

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

local function isWhole(value, least)
    return trusted(value) and value >= least and value % 1 == 0
end

-- Whether a value can be the id of a kind of creature.
local function isId(value)
    return isWhole(value, 1) and value <= LARGEST_ID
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

-- One mob of a fight, made anew, or nil. It may lack its points, when it was beyond every score, and its kind; what
-- divides by its points needs them above 0.
local function trustedMob(saved)
    if type(saved) ~= "table" or not trusted(saved.came) or not trusted(saved.stayed)
            or not isMark(saved.caster) or not isMark(saved.died)
            or (saved.points ~= nil and not (trusted(saved.points) and saved.points > 0))
            or (saved.kind ~= nil and not isId(saved.kind)) then
        return nil
    end
    return {
        points = saved.points, caster = saved.caster, kind = saved.kind, came = saved.came, stayed = saved.stayed,
        died = saved.died,
    }
end

-- The mobs a fight keeps: a list of 1 to FIGHT_LOG_MOBS and nothing else, or nil.
local function trustedMobs(saved)
    if type(saved) ~= "table" then
        return nil
    end
    local mobs, count = {}, 0
    for index, mob in pairs(saved) do
        mobs[index] = isWhole(index, 1) and index <= ns.FIGHT_LOG_MOBS and trustedMob(mob) or nil
        if not mobs[index] then
            return nil
        end
        count = count + 1
    end
    return count > 0 and #mobs == count and mobs or nil
end

-- The tools spent in a fight, as a set with one of them at least, or nil and whether there was none to check.
local function trustedTools(saved)
    if saved == nil then
        return nil, true
    elseif type(saved) ~= "table" or next(saved) == nil then
        return nil, false
    end
    local isTool, tools = {}, {}
    for _, tool in ipairs(ns.FightScore.TOOLS) do
        isTool[tool] = true
    end
    for tool, spent in pairs(saved) do
        if not isTool[tool] or spent ~= true then
            return nil, false
        end
        tools[tool] = true
    end
    return tools, true
end

-- Copies what a fight has since 1.23.1 into one of ours. False when one of its fields cannot be trusted. More mobs than
-- are listed are told of beside a full list only, and a cost that was expected is either a share or too much.
local function copyMobs(saved, fight)
    local tools, sound = trustedTools(saved.tools)
    local mobs = trustedMobs(saved.mobs)
    if not mobs or not sound or not isWhole(saved.casters, 0) or not trusted(saved.pointSeconds)
            or type(saved.won) ~= "boolean" or (saved.level ~= nil and not isWhole(saved.level, 1))
            or (saved.more ~= nil and not (isWhole(saved.more, 1) and #mobs == ns.FIGHT_LOG_MOBS))
            or (saved.tooMuch and saved.expected ~= nil) then
        return false
    end
    for _, name in ipairs(MAY_HAVE) do
        if saved[name] ~= nil and not trusted(saved[name]) then
            return false
        end
        fight[name] = saved[name]
    end
    for _, name in ipairs(MARKS) do
        if not isMark(saved[name]) then
            return false
        end
        fight[name] = saved[name]
    end
    fight.mobs, fight.more, fight.casters, fight.pointSeconds = mobs, saved.more, saved.casters, saved.pointSeconds
    fight.won, fight.level, fight.tools = saved.won, saved.level, tools
    return true
end

-- A saved fight made anew from its own fields and no others, or nil when one of them cannot be trusted. The damage
-- taken may be missing, and so may the two marks: that the player died, and that a mob was beyond every score. With bars
-- it is a fight of 1.23, which needs its score and RUN's seconds too, and any rows are nobody's; with mobs as well, one of
-- 1.23.1; without bars, one of 1.22.
local function rebuiltFight(saved)
    if type(saved) ~= "table" or (saved.taken ~= nil and not trusted(saved.taken)) or not isMark(saved.died)
            or not isMark(saved.beyond) then
        return nil
    end
    local fight = { taken = saved.taken, died = saved.died }
    if saved.bars ~= nil then
        fight.bars, fight.beyond = trustedBars(saved.bars), saved.beyond
        if not fight.bars or not copyNumbers(saved, fight, SCORES) or (saved.mobs ~= nil and not copyMobs(saved, fight)) then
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

-- Which fight goes when there is one too many.
-- pre:  there are more than FIGHT_LOG_CAPACITY, oldest first
-- post: its place. The oldest against low-level mobs alone, wherever it stands but at the end: the newest fight stays, to
--       be seen. Without one, of those older than the newest FIGHT_LOG_RECENT the one that cost the least damage, and of
--       equals the oldest. One in which the player died cost more than any, and one whose damage is not known costs nothing
local function spareFight(fights)
    for index = 1, #fights - 1 do
        if ns.FightCost.IsLowLevelFight(fights[index]) then
            return index
        end
    end
    local spare, least = 1, huge
    for index = 1, #fights - ns.FIGHT_LOG_RECENT do
        local fight = fights[index]
        local cost = fight.died and huge or fight.taken or 0
        if cost < least then
            spare, least = index, cost
        end
    end
    return spare
end

local function dropSpare(fights)
    while #fights > ns.FIGHT_LOG_CAPACITY do
        remove(fights, spareFight(fights))
    end
end

-- The saved fights that can be trusted, oldest first, as many as there is room for.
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
    dropSpare(fights)
    return fights
end

-- The saved kinds that can be trusted, the lowest ids when there are too many, and how many they are.
local function rebuiltKinds(saved)
    local ids = {}
    for id, runs in pairs(saved) do
        if isId(id) and runs == true then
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
    dropSpare(fights)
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
