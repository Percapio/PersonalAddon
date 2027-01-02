-- Patch 10 offline checks (Architecture/20270102-Patch10.md section 8.1). Sessions: "patch10", the user's paladin among mobs
-- far below; "patch10-upgrade", the saved file of 1.23.1 with fifty fights of before and eighteen with their mobs, six of
-- those against low-level ones. Groups: L which mobs are low-level and what they no longer teach, K a fight of the watch's,
-- S which fight goes first, W the dim line, D the command, U the upgrade, V the version.

local SESSION = HARNESS_SESSION
local ns = HARNESS_NS
local format, concat, sort = string.format, table.concat, table.sort
local abs, ceil = math.abs, math.ceil
local passed, failures = 0, {}

local LOG, STORE = "fightLog", "fightStore"
-- The plan's own numbers stand in the checks, so that a constant changed by mistake fails here.
local LOOK = 0.25
-- An elite 42 levels below a player of 55, as the user's of 2027-01-01 were.
local LOW_LEVEL_MOB = { level = 13 }
local DIM = 0.6

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function near(value, wanted, within)
    return type(value) == "number" and abs(value - wanted) < (within or 1e-6)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return concat(lines, "\n")
end

-- What a command says. One that raises says so here, as the client would in an error window.
local function said(command)
    local mark = #HARNESS.chat
    local ok, err = pcall(SlashCmdList.PERSONALADDON_DEBUG, command)
    return chatSince(mark) .. (ok and "" or " RAISED " .. tostring(err))
end

local function has(text, needle)
    return text ~= nil and text:find(needle, 1, true) ~= nil
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

local function copyWith(fields, changes)
    local copy = {}
    for key, value in pairs(fields) do
        copy[key] = value
    end
    for key, value in pairs(changes or {}) do
        copy[key] = value
    end
    return copy
end

-- An answer, or "raised" with the error, so that a breakage that raises fails its own check and not the whole session.
local function try(run, ...)
    local answers = { pcall(run, ...) }
    if not answers[1] then
        return "raised " .. tostring(answers[2])
    end
    return unpack(answers, 2, table.maxn(answers))
end

-- A file of ours again, over a table that falls back on the addon's own. Compiling counts as forbidden for the addon,
-- and not for a test.
local function instance(name)
    local target, forbidden = setmetatable({}, { __index = ns }), HARNESS.forbidden
    assert(loadstring(HARNESS_SOURCES[name], "@" .. name))("PersonalAddon", target)
    HARNESS.forbidden = forbidden
    HARNESS.forbiddenNames[#HARNESS.forbiddenNames] = nil
    return target
end

local function login()
    HARNESS.fire("ADDON_LOADED", "PersonalAddon")
    HARNESS.fire("PLAYER_LOGIN")
    HARNESS.fire("PLAYER_ENTERING_WORLD", true, false)
    HARNESS.frame()
end

-- Fights --------------------------------------------------------------------------------------------------------------

local function seconds(count)
    for _ = 1, count / LOOK do
        HARNESS.frame(LOOK)
    end
end

-- A fight on a whole second, so that every look is on a quarter of one, and its first look.
local function begin()
    HARNESS.now = ceil(HARNESS.now)
    HARNESS.combat(true)
    seconds(LOOK)
end

local function finish()
    HARNESS.combat(false)
    seconds(LOOK)
end

-- Out of any fight, without a mob, and alone.
local function clean()
    for token in pairs(HARNESS.plates) do
        HARNESS.removePlate(token)
        HARNESS.guids[token] = nil
    end
    HARNESS.plateOrder, HARNESS.selectedTarget = {}, nil
    HARNESS.playerLevel, HARNESS.fullHealth, HARNESS.group = 55, 4600, "Solo"
    HARNESS.playerDead, HARNESS.taken, HARNESS.done = false, nil, nil
    HARNESS.now = HARNESS.now + 60
end

local function fights()
    return ns.FightStore.Fights()
end

local function newest()
    return fights()[1]
end

-- A fight of these mobs, each with the changes given, as long as the log keeps one, in which every mob but the first few
-- of them stays alive: the record that comes of it.
local function fightWith(mobs, killed)
    for index, fields in ipairs(mobs) do
        HARNESS.mob("nameplate" .. index, fields)
    end
    begin()
    seconds(11)
    for index = 1, killed or 0 do
        HARNESS.kill("nameplate" .. index)
    end
    finish()
    clean()
    return newest()
end

-- L: which mobs are low, and what they no longer teach ---------------------------------------------------------------------

local START = { damageRate = 0.0178, killSeconds = 89 }

-- A fight alone with one mob of so many points, won, which cost so much of a full health a point and second, and took so
-- long a point to kill.
local function lesson(points, rate, killSeconds, changes)
    local stayed = points * (killSeconds or 89)
    return copyWith({
        mobs = { { points = points, came = 0, stayed = stayed, died = true } }, casters = 0, pointSeconds = points * stayed, won = true,
        health = 4600, taken = (rate or 0.0178) * 4600 * points * stayed,
    }, changes)
end

local function lessons(count, points, rate, killSeconds)
    local list = {}
    for index = 1, count do
        list[index] = lesson(points, rate, killSeconds)
    end
    return list
end

local function join(...)
    local all = {}
    for _, list in ipairs({ ... }) do
        for _, fight in ipairs(list) do
            all[#all + 1] = fight
        end
    end
    return all
end

local function teach(list)
    local teaching = try(ns.FightCost.Teach, list)
    return type(teaching) == "table" and teaching or { damageRate = teaching, killSeconds = teaching }
end

-- "10 10": how many fights teach the two numbers, of nine against real mobs and this one.
local function taughtWith(fight)
    local teaching = teach(join(lessons(9, 0.3), { fight }))
    return format("%s %s", tostring(teaching.damageFights), tostring(teaching.killFights))
end

local function theLine()
    check("L1 a mob worth a tenth of a point teaches, and one worth less does not", taughtWith(lesson(0.1)) == "10 10" and taughtWith(lesson(0.0999)) == "9 9",
        taughtWith(lesson(0.1)) .. ", " .. taughtWith(lesson(0.0999)))
    local wrong = {}
    for _, edge in ipairs({ { "normal", 10 }, { "elite", 21 }, { "rare", 13 }, { "rareelite", 23 }, { "minus", 0 } }) do
        local rank, below = edge[1], edge[2]
        local last = taughtWith(lesson(ns.FightScore.PlainPoints({ rank = rank, level = 55 - below }, 55)))
        local first = taughtWith(lesson(ns.FightScore.PlainPoints({ rank = rank, level = 54 - below }, 55)))
        if last ~= "10 10" or first ~= "9 9" then
            wrong[#wrong + 1] = format("%s %d below: %s, and one more: %s", rank, below, last, first)
        end
    end
    check("L2 that is a normal mob more than ten levels below, an elite more than 21, a rare one 13, a rare elite 23, a lesser one any", #wrong == 0,
        concat(wrong, "; "))

    local mixed = lesson(0.3)
    mixed.mobs[2] = { points = 0.012, came = 3, stayed = 5, died = true }
    check("L3 a fight with one low-level mob in it teaches nothing, whatever else was there", taughtWith(mixed) == "9 9", taughtWith(mixed))
    local pair = lesson(0.3)
    pair.mobs[2] = { points = 0.3, came = 3, stayed = 5, died = true }
    check("L3 and one with two real ones does", taughtWith(pair) == "10 9", taughtWith(pair))

    local evening = join(lessons(60, 0.012, 0.054, 200), lessons(12, 0.3, 0.02, 90))
    local teaching = teach(evening)
    check("L4 after an evening of low-level ones the numbers are those of the real ones before it", near(teaching.damageRate, 0.02) and near(teaching.killSeconds, 90)
        and teaching.damageFights == 12, teaching.damageRate)
    teaching = teach(lessons(60, 0.012, 0.054, 200))
    check("L4 and without a real one those to start from", near(teaching.damageRate, 0.0178) and near(teaching.killSeconds, 89), teaching.damageRate)

    local function toughness(list)
        local word, hits, lasts = try(ns.FightCost.ToughnessOf, 7, list, START)
        return format("%s %.3f %.3f", tostring(word), hits or 0, lasts or 0)
    end
    local function met(points, rate, changes)
        local fight = lesson(points, rate, 89, changes)
        fight.mobs[1].kind = 7
        return fight
    end
    check("L5 a low-level kind that cost five times what its points say is as its rank says", toughness({ met(0.012, 0.089) }) == "Ordinary 1.000 1.000"
        and toughness({ met(0.3, 0.089) }) == "Tougher 5.000 1.000", toughness({ met(0.012, 0.089) }))
    check("L5 and does not count when it was met as a real one too", toughness({ met(0.012, 0.0178), met(0.3, 0.0534) }) == "Tougher 3.000 1.000",
        toughness({ met(0.012, 0.0178), met(0.3, 0.0534) }))
    local lost = met(0.012, 0.0178, { won = false, died = true })
    check("L5 one that killed the player is remembered all the same, until it is beaten", toughness({ lost, met(0.3, 0.0178) }) == "Killer 1.000 1.000"
        and toughness({ met(0.012, 0.0178), lost }) == "Ordinary 1.000 1.000", toughness({ lost }))

    local casting, lowCasting = lessons(3, 0.3, 0.0356), lessons(4, 0.012, 0.3)
    for _, fight in ipairs(join(casting, lowCasting)) do
        fight.mobs[1].caster = true
    end
    local comparison = try(ns.FightCost.CasterCost, join(casting, lowCasting, lessons(10, 0.3), lessons(20, 0.012, 0.5)))
    comparison = type(comparison) == "table" and comparison or {}
    check("L6 casters are compared without them on either side", comparison.casters == 3 and comparison.others == 10 and near(comparison.ratio, 2),
        format("%s, %s, %s", tostring(comparison.casters), tostring(comparison.others), tostring(comparison.ratio)))

    local told = {}
    for index, points in ipairs({ 0.012, 0.3, 0.012, 0.3, 0.012 }) do
        told[index] = lesson(points)
        told[index].expected = ns.FightCost.CostOf(told[index]) * (points > 0.1 and 1.2 or 0.1)
    end
    local hindsight = try(ns.FightCost.Hindsight, told)
    hindsight = type(hindsight) == "table" and hindsight or {}
    check("L7 and how near Expected came is asked of the others alone", hindsight.fights == 2 and hindsight.near == 2 and near(hindsight.ratio, 1.2),
        format("%s, %s", tostring(hindsight.fights), tostring(hindsight.ratio)))
    told[6], told[7] = lesson(0.3, nil, nil, { expected = 0.5, pointSeconds = 0 }), lesson(0.3, nil, nil, { expected = 0.5, beyond = true })
    hindsight = try(ns.FightCost.Hindsight, told)
    check("L7 and not of one whose mobs were on the player for no time, nor of one beyond every score", type(hindsight) == "table" and hindsight.fights == 2,
        type(hindsight) == "table" and hindsight.fights or hindsight)
end

-- Which fight is a low-level one, for the store and the window.
local function theFight()
    local real, low, hidden = { points = 0.3, came = 0, stayed = 9 }, { points = 0.012, came = 0, stayed = 9 }, { came = 0, stayed = 9 }
    local function isLow(fight)
        return try(ns.FightCost.IsLowLevelFight, fight)
    end
    check("L8 a low-level fight is one against low-level mobs alone", isLow({ mobs = { low } }) == true and isLow({ mobs = { low, low, low } }) == true
        and isLow({ mobs = { real } }) == false)
    check("L8 not one with another mob among them, wherever it is listed", isLow({ mobs = { low, real } }) == false and isLow({ mobs = { real, low } }) == false)
    check("L8 nor one with a mob beyond every score", isLow({ mobs = { hidden } }) == false and isLow({ mobs = { low, hidden } }) == false,
        tostring(isLow({ mobs = { hidden } })))
    local twelve = {}
    for index = 1, 12 do
        twelve[index] = low
    end
    check("L8 nor one whose mob beyond every score is only counted", isLow({ mobs = twelve, more = 1, beyond = true }) == false and isLow({ mobs = twelve, more = 1 }) == true)
    check("L8 nor one that the player died in", isLow({ mobs = { low }, died = true }) == false)
    check("L8 nor one of before, whose mobs nobody kept", isLow({ bars = {}, score = 0.012 }) == false and isLow({ rows = {} }) == false,
        tostring(isLow({ rows = {} })))
    check("L8 and of those there are more of than are listed the listed ones say it", isLow({ mobs = { low, low }, more = 3 }) == true)
    local leftOut = try(ns.FightCost.LeftOut, { { mobs = { low, low } }, { mobs = { real, low } }, { mobs = { low }, died = true }, { mobs = { low }, shared = true },
        { mobs = { real } }, { mobs = { hidden } }, { rows = {} } })
    check("L9 every fight with a low-level mob is left out, and counted once", leftOut == 4, leftOut)
end

-- K: fights of the watch's --------------------------------------------------------------------------------------------------------

local function theWatch()
    ns.FightStore.Clear()
    clean()
    local fight = fightWith({ copyWith(LOW_LEVEL_MOB, { npcId = 7 }), copyWith(LOW_LEVEL_MOB, { npcId = 8 }) }, 2)
    check("K1 a fight against elites 42 levels below is a low-level one", fight.won == true and near(fight.mobs[1].points, 0.9 ^ 42)
        and ns.FightCost.IsLowLevelFight(fight), fight.mobs[1].points)
    check("K1 with what it was expected to cost, as any", type(fight.expected) == "number" and fight.expected > 0 and fight.expected < 0.001, fight.expected)
    fight = fightWith({ copyWith(LOW_LEVEL_MOB, { npcId = 7 }), { npcId = 9, level = 55 } }, 2)
    check("K2 and with an elite of the player's level among them it is not", #fight.mobs == 2 and not ns.FightCost.IsLowLevelFight(fight))
    local crowd = {}
    for index = 1, 12 do
        crowd[index] = copyWith(LOW_LEVEL_MOB, { npcId = index })
    end
    crowd[13] = { npcId = 99, level = -1 }
    fight = fightWith(crowd)
    check("K3 nor with twelve of them and one of a hidden level, which is only counted", #fight.mobs == 12 and fight.more == 1 and fight.mobs[12].points ~= nil
        and fight.tooMuch == true and not ns.FightCost.IsLowLevelFight(fight), format("%d, %s", #fight.mobs, tostring(fight.beyond)))
    clean()
end

-- S: the store --------------------------------------------------------------------------------------------------------------------

local BAR_FIGHT = {
    at = 2, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    score = 2.4, run = 0, bars = { 0, 40, 2, 0, 0, 0, 0 },
}

-- A fight of 1.23.1's, with one mob of so many points.
local function mobFight(points, changes)
    return copyWith({
        at = 3, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
        score = points, run = 0, bars = { 42, 0, 0, 0, 0, 0, 0 }, taken = 460, done = 3000, health = 4600, level = 55,
        mobs = { { points = points, kind = 2644, came = 0.25, stayed = 30, died = true } }, casters = 0, pointSeconds = points * 30, won = true,
        expected = 0.05,
    }, changes)
end

local function storeFrom(saved)
    PersonalAddonFights = { formatVersion = 1, fights = saved, runnerKinds = {} }
    local target = instance("Core/FightStore.lua")
    target.FightStore.Bind()
    return target.FightStore
end

local function theStore()
    -- 200 fights, each dearer than the one before. The names are when they began.
    local function fullStore(lowOnes)
        local store = storeFrom({})
        for index = 1, 200 do
            store.Add(lowOnes[index] or mobFight(0.3, { at = index, taken = 1000 + index }))
        end
        return store
    end
    local function addAndName(store, fight)
        local before = {}
        for _, one in ipairs(store.Fights()) do
            before[one.at] = true
        end
        store.Add(fight)
        for _, one in ipairs(store.Fights()) do
            before[one.at] = nil
        end
        local gone = {}
        for at in pairs(before) do
            gone[#gone + 1] = at
        end
        return concat(gone, ","), #store.Fights()
    end
    local function real(at)
        return mobFight(0.3, { at = at, taken = 2000 })
    end
    local function low(at, changes)
        return mobFight(0.012, copyWith({ at = at, taken = 90 }, changes))
    end
    local both = low(30, { taken = 1 })
    both.mobs[2] = { points = 0.3, came = 2, stayed = 20, died = true }
    local store = fullStore({
        [30] = both, [40] = low(40, { taken = 1, died = true, won = false }), [180] = low(180, { taken = 99999 }), [190] = low(190),
    })
    local gone, left = addAndName(store, real(201))
    check("S1 the 201st: the oldest low-level one goes, among the newest 150 and the dearest of all", gone == "180" and left == 200, gone .. " of " .. left)
    gone = addAndName(store, real(202))
    check("S1 then the other", gone == "190", gone)
    gone = addAndName(store, real(203))
    check("S2 without one it is as before: of the older ones the cheapest, which has a low-level mob beside a real one", gone == "30", gone)
    gone = addAndName(store, real(204))
    check("S2 and not the one the player died in, against a low-level mob", gone == "1", gone)
    gone = addAndName(store, low(205))
    check("S3 a low-level one that is the newest stays, and the cheapest of the older goes", gone == "2" and store.Fights()[1].at == 205, gone)
    gone = addAndName(store, low(206))
    check("S3 until the next comes, a low-level one or another", gone == "205" and store.Fights()[1].at == 206 and addAndName(store, real(207)) == "206", gone)

    local saved = {}
    for index = 1, 300 do
        saved[index] = index <= 150 and real(index) or low(index)
    end
    local list = storeFrom(saved).Fights()
    local realOnes, oldestLow = 0, 999
    for _, fight in ipairs(list) do
        realOnes = realOnes + (fight.at <= 150 and 1 or 0)
        oldestLow = fight.at > 150 and fight.at < oldestLow and fight.at or oldestLow
    end
    check("S4 a saved file of 300 keeps its 150 real ones and the newest fifty of the low", #list == 200 and realOnes == 150 and oldestLow == 251,
        format("%d: %d, and from %d", #list, realOnes, oldestLow))
    PersonalAddonFights = ns.FightStore.Inspect().store
end

-- W: the dim line ------------------------------------------------------------------------------------------------------------------

local function fill(list)
    ns.FightStore.Clear()
    for index = #list, 1, -1 do
        ns.FightStore.Add(list[index])
    end
end

-- "1 1 1", or what is wrong when its ten columns are not of one colour.
local function inkOf(row)
    local seen
    for _, text in ipairs(ns.FightLog.Inspect().window.lines[row]) do
        local ink = format("%.2g %.2g %.2g", unpack(text.textColor))
        if seen and seen ~= ink then
            return "several"
        end
        seen = ink
    end
    return seen
end

local function theWindow()
    local both = mobFight(0.3)
    both.mobs[2] = { points = 0.012, came = 2, stayed = 20, died = true }
    fill({ mobFight(0.3), mobFight(0.012), mobFight(0.012, { died = true, won = false }), both, copyWith(BAR_FIGHT) })
    said("fights")
    local dim = format("%.2g %.2g %.2g", DIM, DIM, DIM)
    check("W1 a low-level fight's whole line is dim, and a real one's white", inkOf(1) == "1 1 1" and inkOf(2) == dim, inkOf(2))
    check("W1 red for one that the player died in, whatever was there", inkOf(3) == "1 0.4 0.4", inkOf(3))
    check("W1 white for one with a real mob among the low, for one of before, and for no fight", inkOf(4) == "1 1 1" and inkOf(5) == "1 1 1" and inkOf(6) == "1 1 1",
        format("%s, %s, %s", inkOf(4), inkOf(5), inkOf(6)))
    said("fights")

    local list = {}
    for index = 1, 30 do
        list[index] = mobFight(index <= 5 and 0.012 or 0.3)
    end
    fill(list)
    said("fights")
    local before = inkOf(1) .. ", " .. inkOf(6)
    HARNESS.wheel(ns.FightLog.Inspect().window.frame, -1)
    check("W2 the colour goes with the fight when the list is scrolled", before == dim .. ", 1 1 1" and inkOf(1) == "1 1 1", before .. "; " .. inkOf(1))
    said("fights")
    ns.FightStore.Clear()
end

-- D: the command ---------------------------------------------------------------------------------------------------------------------

local function countersNow()
    local parts = {}
    for _, owner in ipairs({ LOG, STORE, "fightWatch" }) do
        for name, value in pairs(ns.Diagnostics.CountersFor(owner)) do
            parts[#parts + 1] = owner .. "." .. name .. "=" .. value
        end
    end
    sort(parts)
    return concat(parts, " ")
end

local function theCommand()
    local both = mobFight(0.3)
    both.mobs[2] = { points = 0.012, came = 2, stayed = 20, died = true }
    local several = mobFight(0.012, { shared = true })
    several.mobs[2] = copyWith(several.mobs[1])
    fill({ mobFight(0.3), mobFight(0.3), mobFight(0.012), both, several })
    local before = countersNow()
    local report = said("fights learned")
    check("D1 learned says how many fights it left out, a mixed one among them", has(report, "left out for low-level mobs: 3 fights")
        and has(report, "full health a second (from the numbers it starts with: 2 fights so far, 10 are needed)"), report)
    check("D2 and moves no counter", countersNow() == before)
    fill({ mobFight(0.3), mobFight(0.012) })
    report = said("fights learned")
    check("D1 or that it was one", has(report, "left out for low-level mobs: 1 fight") and not has(report, "1 fights"), report)
    fill({ mobFight(0.3) })
    report = said("fights learned")
    check("D1 and nothing of it when there was none", not has(report, "left out") and has(report, "killed you: none") and not has(report, "RAISED"), report)
    ns.FightStore.Clear()
    check("D1 nor without a fight", not has(said("fights learned"), "left out"))
end

-- The sessions ----------------------------------------------------------------------------------------------------------------------------

local function mainSession()
    HARNESS.paladin()
    HARNESS.group = "Solo"
    login()
    check("the fight log is on", (ns.Registry.State(LOG)) == ns.FEATURE_STATE.ENABLED, select(2, ns.Registry.State(LOG)))
    theLine()
    theFight()
    theWatch()
    theStore()
    theWindow()
    theCommand()
end

-- The user's log as 1.23.1 left it on 2027-01-02: fifty fights of before, six low-level ones, and twelve real ones after them.
local function upgradeSession()
    HARNESS.paladin()
    HARNESS.group = "Solo"
    local saved = {}
    for index = 1, 68 do
        saved[index] = index <= 50 and copyWith(BAR_FIGHT, { at = index, taken = index }) or mobFight(index <= 56 and 0.012 or 0.243, { at = index })
    end
    PersonalAddonFights = { formatVersion = 1, runnerKinds = { [3244] = true }, fights = saved }
    login()
    check("U1 every fight is there, and none was dropped", #fights() == 68 and counter(STORE, "malformed") == 0 and ns.FightStore.IsRunnerKind(3244), #fights())
    local report = said("fights learned")
    check("U2 the six low-level ones teach nothing any more", has(report, "(12 fights)") and has(report, "left out for low-level mobs: 6 fights"), report)
    said("fights")
    check("U2 and are dim at once", inkOf(12) == "1 1 1" and inkOf(13) == format("%.2g %.2g %.2g", DIM, DIM, DIM), inkOf(13))
    said("fights")
    clean()
    fightWith({ { npcId = 9, level = 53, classification = "normal" } }, 1)
    HARNESS.taken = 120
    HARNESS.advance(3)
    report = said("fights learned")
    check("U3 and a new one beside them does", #fights() == 69 and has(report, "(13 fights)") and has(report, "left out for low-level mobs: 6 fights"), report)
end

local SESSIONS = { ["patch10"] = mainSession, ["patch10-upgrade"] = upgradeSession }

check("V1 the version is Patch 11's", ns.VERSION == "1.23.3-patch11", ns.VERSION)
-- The body runs under xpcall, so a breakage that raises still reports the checks before it, and says where.
local bodyOk, bodyError = xpcall(SESSIONS[SESSION], debug.traceback)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report -----------------------------------------------------------------------------------------------------------------------------------
local errors = {}
for _, line in ipairs(HARNESS.chat) do
    if line:find("raised", 1, true) or line:find("faulted", 1, true) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
