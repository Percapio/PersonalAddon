-- Patch 09 offline checks (Architecture/20270101-Patch09.md section 10.1). Sessions: "patch09", the user's paladin, and then a
-- warlock; "patch09-upgrade", the saved file of 1.23.0 with fifty fights of 1.22 and 1.23; "patch09-noapi", a client without
-- IsMouseButtonDown, GetPhysicalScreenSize and the meter's DamageDone. Groups: C the expected cost, T what the fights teach,
-- M kinds of mob, K the record, S the store, W the window, G the group, B what opens beside a box, D the command, H the lists
-- that close, N the buttons for one pixel, U an upgrade, O another client, X never, V the version.

local SESSION = HARNESS_SESSION
local ns = HARNESS_NS
local format, concat, sort = string.format, table.concat, table.sort
local abs, ceil, floor = math.abs, math.ceil, math.floor
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local STATE = ns.FEATURE_STATE
local GAUGE, LOG, BOX, SHARE, WINDOW = "postureGauge", "fightLog", "trinketBox", "questShare", "settingsWindow"
local THREAT, BREAKDOWN, COUNTDOWN = "threatPanel", "damageBreakdown", "flightCountdown"
-- The plan's own numbers stand in the checks, so that a constant changed by mistake fails here.
local LOOK, PIXEL = 0.25, 768 / 1440 / 0.64
local DASH = "\226\128\148"
local TOP, BOTTOM = 13, 14
local ORB, CHARM, IDOL, TOTEM = 5001, 5002, 5003, 5004
local LAY, SHIELD, STUN, FREEDOM, POTION = 10310, 1020, 10308, 1044, 8801
-- A melee elite of the player's level: one point. And a normal mob: three tenths.
local ELITE, NORMAL = { level = 55 }, { level = 55, classification = "normal" }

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

-- What a command says. One that raises says so here, as the client would in an error window.
local function said(command)
    local mark = #HARNESS.chat
    local ok, err = pcall(slash, command)
    return chatSince(mark) .. (ok and "" or " RAISED " .. tostring(err))
end

local function has(text, needle)
    return text ~= nil and text:find(needle, 1, true) ~= nil
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

-- How far a counter moves while something runs.
local function counted(owner, name, run)
    local before = counter(owner, name)
    run()
    return counter(owner, name) - before
end

local function featureState(featureId)
    return (ns.Registry.State(featureId))
end

local function turn(featureId, on)
    ns.Registry.SetEnabled(featureId, on)
end

local function stored(featureId, key)
    return ns.ConfigStore.Get(featureId, key)
end

local function setSetting(featureId, key, value)
    assert(ns.ConfigStore.Set(featureId, key, value))
    ns.Registry.NotifyConfigChanged(featureId, key)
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

-- The same table without some of its fields.
local function lacking(fields, ...)
    for _, name in ipairs({ ... }) do
        fields[name] = nil
    end
    return fields
end

-- Runs a check's own breakage. What the addon says of it in chat is no error of the session's.
local provoked = {}
local function provoke(run)
    local mark = #HARNESS.chat
    run()
    for index = mark + 1, #HARNESS.chat do
        provoked[index] = true
    end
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

-- Another UI load in this runtime: the last addon's features off, no settings, and every file again.
local function loadUI()
    for _, featureId in ipairs(ns.Registry.Ids()) do
        turn(featureId, false)
    end
    PersonalAddonDB = nil
    local target, forbidden = {}, HARNESS.forbidden
    for _, name in ipairs(HARNESS_FILES) do
        assert(loadstring(HARNESS_SOURCES[name], "@" .. name))("PersonalAddon", target)
    end
    HARNESS.forbidden, HARNESS.forbiddenNames = forbidden, {}
    ns = target
end

local function login()
    HARNESS.fire("ADDON_LOADED", "PersonalAddon")
    HARNESS.fire("PLAYER_LOGIN")
    HARNESS.fire("PLAYER_ENTERING_WORLD", true, false)
    HARNESS.frame()
end

-- Fights --------------------------------------------------------------------------------------------------------------

local function looks(count)
    for _ = 1, count or 1 do
        HARNESS.frame(LOOK)
    end
end

local function seconds(count)
    looks(count / LOOK)
end

-- A fight on a whole second, so that every look is on a quarter of one, and its first look.
local function begin()
    HARNESS.now = ceil(HARNESS.now)
    HARNESS.combat(true)
    looks()
end

local function finish()
    HARNESS.combat(false)
    looks()
end

local function clearPlates()
    for token in pairs(HARNESS.plates) do
        HARNESS.removePlate(token)
        HARNESS.guids[token] = nil
    end
    HARNESS.plateOrder, HARNESS.selectedTarget = {}, nil
end

local function emptyBags()
    for bag = 0, 4 do
        HARNESS.bags[bag] = { size = bag == 0 and 16 or 0, locked = {}, items = {} }
    end
    HARNESS.itemCooldowns = {}
end

-- Out of any fight, with every knob back, and alone.
local function clean()
    if HARNESS.playerInCombat or ns.FightWatch.Inspect().ticking then
        finish()
    end
    clearPlates()
    emptyBags()
    HARNESS.manaNow, HARNESS.cooldowns = 2582, {}
    HARNESS.playerDead, HARNESS.taken, HARNESS.done = false, nil, nil
    HARNESS.playerLevel, HARNESS.ownLevelWord = 55, nil
    HARNESS.fullHealth, HARNESS.group, HARNESS.groupWord, HARNESS.itemCountWord = 4600, "Solo", nil, nil
    -- Forbearance, and a cast that was noted, run out.
    HARNESS.now = HARNESS.now + 60
end

local function fights()
    return ns.FightStore.Fights()
end

local function newest()
    return fights()[1]
end

-- C: what a fight is expected to cost ---------------------------------------------------------------------------------

local START = { damageRate = 0.0178, killSeconds = 89 }

local function ordinary()
    return "Ordinary", 1, 1
end

local function work(points, came, kind)
    return { points = points, came = came or 0, stayed = 0, kind = kind }
end

local function expected(mobs, toughnessOf, teaching)
    return try(ns.FightCost.Expected, mobs, teaching or START, toughnessOf or ordinary)
end

local function theCost()
    check("C1 one normal mob, and an elite, of the player's level", near(expected({ work(0.3) }), 0.024238) and near(expected({ work(1) }), 0.269314),
        expected({ work(1) }))
    check("C2 three normal ones at once: each beside the first gets two fifths of the work on it", near(expected({ work(0.3), work(0.3), work(0.3) }),
        0.110526), expected({ work(0.3), work(0.3), work(0.3) }))
    check("C3 a second one that comes at 10 seconds, and at 100, when the first is dead", near(expected({ work(0.3), work(0.3, 10) }), 0.057573)
        and near(expected({ work(0.3), work(0.3, 100) }), 0.048477), expected({ work(0.3), work(0.3, 10) }))
    check("C4 an elite and a normal mob that came together: the normal one first, however they are listed",
        near(expected({ work(1), work(0.3) }), 0.342029) and near(expected({ work(0.3), work(1) }), 0.342029), expected({ work(1), work(0.3) }))
    local function killer(kind)
        return kind == 9 and "Killer" or "Ordinary", 1, 1
    end
    check("C5 no share for a mob beyond every score, nor for a kind that killed the player", expected({ work(0.3), work(nil) }) == "TooMuch"
        and expected({ work(0.3), work(0.3, 0, 9) }, killer) == "TooMuch" and expected({ work(0.3) }, killer) ~= "TooMuch", expected({ work(nil) }))
    local function tough(kind)
        if kind == 9 then
            return "Tougher", 1.5, 2
        end
        return "Ordinary", 1, 1
    end
    check("C6 a kind that hits half as hard again and lasts twice as long, alone and with a normal mob", near(expected({ work(1, 0, 9) }, tough), 0.807942)
        and near(expected({ work(1, 0, 9), work(0.3) }, tough), 0.904895), expected({ work(1, 0, 9), work(0.3) }, tough))
    check("C7 a full health is 17% of what the player can take", near(ns.FightCost.ShareOf(1), 0.17), ns.FightCost.ShareOf(1))
    local sixty = {}
    for index = 1, 60 do
        sixty[index] = work(0.1 + index / 100, index % 7)
    end
    check("C8 no mob costs nothing, and sixty raise nothing", expected({}) == 0 and type(expected(sixty)) == "number", expected({}))
    -- Five of the user's fights of 2027-01-01 (Appendix A.2): each mob's points, and the second it came.
    local real = {
        { 0.213631, { { 0.531441, 0.11 }, { 0.59049, 6.68 } } }, { 0.124021, { { 0.430467, 0.05 }, { 0.478297, 23.96 } } },
        { 0.313910, { { 0.430467, 0.03 }, { 0.478297, 2.31 }, { 0.478297, 41.61 }, { 0.478297, 78.42 }, { 0.12914, 117.14 } } },
        { 0.247047, { { 0.4782969, 0.1 }, { 0.14348907, 1.9 }, { 0.4782969, 0.36 }, { 0.4782969, 54.94 } } }, { 0.269314, { { 1, 0.09 } } },
    }
    local wrong = {}
    for index, known in ipairs(real) do
        local mobs = {}
        for place, one in ipairs(known[2]) do
            mobs[place] = work(one[1], one[2])
        end
        if not near(expected(mobs), known[1]) then
            wrong[#wrong + 1] = format("%d: %s", index, tostring(expected(mobs)))
        end
    end
    check("C9 five real fights", #wrong == 0, concat(wrong, "; "))
end

-- T: what the fights teach ------------------------------------------------------------------------------------------------

-- A fight that teaches: one mob of one point, that took so long to kill, and cost so much of a full health a second.
local function lesson(rate, killSeconds, changes)
    killSeconds = killSeconds or 89
    return copyWith({
        mobs = { { points = 1, came = 0, stayed = killSeconds, died = true } }, casters = 0, pointSeconds = killSeconds, won = true,
        health = 4600, taken = rate * 4600 * killSeconds,
    }, changes)
end

local function lessons(...)
    local list = {}
    for index, number in ipairs({ ... }) do
        list[index] = lesson(number / 1000, number * 10)
    end
    return list
end

local function teach(list)
    local teaching = try(ns.FightCost.Teach, list)
    return type(teaching) == "table" and teaching or { damageRate = teaching, killSeconds = teaching }
end

local function teachingChecks()
    local nine = teach(lessons(9, 1, 8, 2, 7, 3, 6, 4, 50))
    check("T1 nine fights teach nothing: the numbers to start from stand", near(nine.damageRate, 0.0178) and near(nine.killSeconds, 89), nine.damageRate)
    local ten, eleven = teach(lessons(9, 1, 8, 2, 7, 3, 6, 4, 50, 60)), teach(lessons(9, 1, 8, 2, 7, 3, 6, 4, 50, 60, 70))
    -- In order 1 2 3 4 6 7 8 9 50 60 (70): half way between 6 and 7, and then 7.
    check("T1 ten do, half way between the middle two", near(ten.damageRate, 0.0065) and near(ten.killSeconds, 65), ten.damageRate)
    check("T1 and eleven the middle one", near(eleven.damageRate, 0.007) and near(eleven.killSeconds, 70), eleven.damageRate)
    local many = {}
    for index = 1, 110 do
        many[index] = lesson(index <= 50 and 0.01 or 0.03, index <= 50 and 50 or 90)
    end
    local newestFifty = teach(many)
    check("T2 the newest fifty alone", near(newestFifty.damageRate, 0.01) and near(newestFifty.killSeconds, 50) and newestFifty.damageFights == 50,
        newestFifty.damageRate)

    local refused = {
        ["one in a group"] = { shared = true }, ["a lost one"] = { won = false, died = true }, ["one that was not won"] = { won = false },
        ["one with a mob beyond every score"] = { beyond = true }, ["one of 0 point-seconds"] = { pointSeconds = 0 },
    }
    local wrong = {}
    local function countsAs(what, fight)
        local list = lessons(1, 2, 3, 4, 5, 6, 7, 8, 9)
        list[#list + 1] = fight
        local teaching = teach(list)
        if teaching.damageFights ~= 9 or not near(teaching.damageRate, 0.0178) then
            wrong[#wrong + 1] = what .. " " .. tostring(teaching.damageRate)
        end
    end
    for what, changes in pairs(refused) do
        countsAs(what, lesson(0.05, 89, changes))
    end
    for _, field in ipairs({ "health", "taken", "mobs" }) do
        local fight = lesson(0.05)
        fight[field] = nil
        countsAs("one without " .. field, fight)
    end
    check("T3 a fight teaches only when it was fought alone and won, with all its figures", #wrong == 0, concat(wrong, "; "))

    local mixed = lessons(1, 2, 3, 4, 5, 6, 7, 8, 9, 10)
    for index = 1, 10 do
        local two = lesson(0.005, 300)
        two.mobs[index % 2 == 0 and 2 or 1] = { points = 1, came = 0, stayed = 300, died = true }
        two.mobs[2], two.more = two.mobs[2] or { points = 1, came = 0, stayed = 300, died = true }, index % 2 == 0 and 3 or nil
        mixed[#mixed + 1] = two
    end
    local told = lesson(0.005, 300)
    told.more = 4
    mixed[#mixed + 1] = told
    mixed[#mixed + 1] = lesson(0.005, 300, { shared = true })
    local teaching = teach(mixed)
    check("T4 the seconds come from the fights with one mob alone", near(teaching.killSeconds, 55), teaching.killSeconds)
    check("T5 and each says from how many it comes", teaching.damageFights == 21 and teaching.killFights == 10,
        format("%s, %s", tostring(teaching.damageFights), tostring(teaching.killFights)))
end

-- M: kinds of mob -----------------------------------------------------------------------------------------------------------

-- A fight alone with one mob of a kind, that hit and lasted so many times what its rank says.
local function met(kind, hits, lasts, changes)
    local fight = lesson(0.0178 * hits, 89 * lasts, changes)
    fight.mobs[1].kind = kind
    return fight
end

local function toughness(kind, list)
    local word, hits, lasts = try(ns.FightCost.ToughnessOf, kind, list, START)
    return format("%s %.3f %.3f", word, hits or 0, lasts or 0)
end

local function theKinds()
    check("M1 from twice the cost of its rank on a kind is tougher, by how hard it hits and how long it lasts",
        toughness(7, { met(7, 1.25, 1.6) }) == "Tougher 1.250 1.600" and toughness(7, { met(7, 1, 2) }) == "Tougher 1.000 2.000",
        toughness(7, { met(7, 1.25, 1.6) }))
    check("M1 and at 1.9 times it is not", toughness(7, { met(7, 1, 1.9) }) == "Ordinary 1.000 1.000", toughness(7, { met(7, 1, 1.9) }))
    check("M2 by the mean of its fights, and not by one", toughness(7, { met(7, 1, 1), met(7, 4, 1), met(7, 4, 1) }) == "Tougher 3.000 1.000"
        and toughness(7, { met(7, 1, 1), met(7, 1, 1), met(7, 3, 1) }) == "Ordinary 1.000 1.000", toughness(7, { met(7, 1, 1), met(7, 4, 1), met(7, 4, 1) }))

    local lost = met(7, 1, 1, { won = false, died = true })
    check("M3 a kind that killed the player", toughness(7, { lost, met(7, 1, 1) }) == "Killer 1.000 1.000", toughness(7, { lost, met(7, 1, 1) }))
    check("M3 until it is beaten alone", toughness(7, { met(7, 1, 1), lost }) == "Ordinary 1.000 1.000", toughness(7, { met(7, 1, 1), lost }))
    local unmetered = met(7, 1, 1)
    unmetered.taken = nil
    check("M3 with the damage meter off as well", toughness(7, { unmetered, lost }) == "Ordinary 1.000 1.000", toughness(7, { unmetered, lost }))
    local pair = met(7, 1, 1, { won = false, died = true })
    pair.mobs[2] = { points = 1, came = 0, stayed = 10 }
    check("M3 a death with a second mob there says nothing, nor one in a group", toughness(7, { pair }) == "Ordinary 1.000 1.000"
        and toughness(7, { met(7, 1, 1, { won = false, died = true, shared = true }) }) == "Ordinary 1.000 1.000", toughness(7, { pair }))
    local unfinished = met(7, 1, 1, { won = false })
    check("M3 nor does one that was neither won nor lost", toughness(7, { unfinished, lost }) == "Killer 1.000 1.000", toughness(7, { unfinished, lost }))

    check("M4 no kind, and one never met, are as their rank says", toughness(nil, { met(nil, 3, 1) }) == "Ordinary 1.000 1.000"
        and toughness(8, { met(7, 3, 1) }) == "Ordinary 1.000 1.000", toughness(nil, { met(nil, 3, 1) }))
end

-- K: the record -----------------------------------------------------------------------------------------------------------------

local function mobText(mob)
    return format("%s%s%s at %.2f for %.2f%s", mob.points and format("%.4f", mob.points) or "??", mob.caster and " caster" or "",
        mob.kind and " #" .. mob.kind or "", mob.came, mob.stayed, mob.died and " died" or "")
end

local function mobsText(fight)
    local parts = {}
    for index, mob in ipairs(fight.mobs or {}) do
        parts[index] = mobText(mob)
    end
    return concat(parts, "; ")
end

-- A fight of one mob that dies, as long as the log keeps one: the record that comes of it.
local function fightOne(fields, during)
    HARNESS.mob("nameplate1", fields or NORMAL)
    begin()
    seconds(10)
    if during then
        during()
    end
    HARNESS.kill("nameplate1")
    looks()
    finish()
    return newest()
end

local function theRecord()
    ns.FightStore.Clear()
    clean()
    HARNESS.mob("nameplate1", { level = 55, npcId = 100 })
    begin()
    seconds(6)
    HARNESS.mob("nameplate2", { level = 55, classification = "normal", npcId = 200, power = 0 })
    seconds(3)
    HARNESS.mob("nameplate3", { level = 54, npcId = 300 })
    seconds(1)
    HARNESS.kill("nameplate2")
    seconds(2)
    HARNESS.kill("nameplate1")
    seconds(1)
    finish()
    local fight = newest()
    check("K1 a fight's mobs in the order they came, each with its points, its time, its kind, whether it casts and whether it died",
        mobsText(fight) == "1.0000 #100 at 0.25 for 12.00 died; 0.3000 caster #200 at 6.50 for 4.00 died; 0.9000 #300 at 9.50 for 4.00", mobsText(fight))
    check("K5 and their points times their time", near(fight.pointSeconds, 12 + 0.3 * 4 + 0.9 * 4), fight.pointSeconds)
    check("K6 one left alive: not won", fight.won == false, tostring(fight.won))
    clean()
    for index = 1, 6 do
        HARNESS.mob("nameplate" .. index, { level = 55 - index, npcId = 100 + index, classification = index % 2 == 0 and "normal" or "elite" })
    end
    begin()
    for index = 7, 9 do
        seconds(3)
        HARNESS.mob("nameplate" .. index, { level = 55, npcId = 100 + index })
    end
    seconds(3)
    finish()
    local order, before = {}, nil
    local sorted = true
    for index, mob in ipairs(newest().mobs) do
        order[index] = mob.kind
        sorted = sorted and (before == nil or before.came < mob.came or (before.came == mob.came and before.points <= mob.points))
        before = mob
    end
    check("K1 and of those that came together the one with the fewest points first", sorted and concat(order, " ") == "106 104 102 105 103 101 107 108 109",
        concat(order, " "))
    clean()

    HARNESS.mob("nameplate1", ELITE)
    begin()
    seconds(4)
    HARNESS.units.nameplate1.targetId = "stranger"
    seconds(3)
    HARNESS.units.nameplate1.targetId = "player"
    seconds(5)
    HARNESS.kill("nameplate1")
    finish()
    check("K2 on somebody else its time stands, and goes on when it is back", near(newest().mobs[1].stayed, 9), newest().mobs[1].stayed)
    clean()

    HARNESS.mob("nameplate1", { level = 55, power = 0 })
    HARNESS.mob("nameplate2", { level = -1, npcId = 9 })
    HARNESS.mob("nameplate3", NORMAL)
    begin()
    seconds(8)
    HARNESS.playerLevel = 56
    seconds(2)
    HARNESS.ownLevelWord = "hidden"
    seconds(1)
    finish()
    fight = newest()
    check("K3 by the player's level as last read, no more for a caster, and one of a hidden level has none and comes last",
        mobsText(fight) == "0.2700 #2644 at 0.25 for 11.00; 0.9000 caster #2644 at 0.25 for 11.00; ?? #9 at 0.25 for 11.00", mobsText(fight))
    check("K8 the level it was reckoned by", fight.level == 56, fight.level)
    check("K5 and a mob without points adds none", near(fight.pointSeconds, 11 * 1.17), fight.pointSeconds)
    check("K11 a mob beyond every score is too much", fight.tooMuch == true and fight.expected == nil, tostring(fight.expected))
    clean()

    HARNESS.mob("nameplate1", { level = 55, classification = "normal", power = 0 })
    HARNESS.mob("nameplate2", NORMAL)
    begin()
    seconds(4)
    HARNESS.kill("nameplate1")
    seconds(2)
    HARNESS.mob("nameplate3", { level = 55, classification = "normal", power = 0 })
    seconds(6)
    HARNESS.kill("nameplate2")
    HARNESS.kill("nameplate3")
    finish()
    check("K4 each caster of the whole fight once", newest().casters == 2 and #newest().mobs == 3, newest().casters)
    check("K6 all of them dead: won", newest().won == true and newest().shared == nil)
    clean()

    HARNESS.mob("nameplate1", NORMAL)
    begin()
    seconds(10)
    HARNESS.playerDead = true
    HARNESS.kill("nameplate1")
    finish()
    check("K6 not when the player died as well", newest().won == false and newest().died == true, tostring(newest().won))
    clean()
    HARNESS.mob("nameplate1", copyWith(NORMAL, { guid = HARNESS.SECRET }))
    HARNESS.mob("nameplate2", NORMAL)
    begin()
    seconds(8)
    HARNESS.removePlate("nameplate1")
    seconds(3)
    HARNESS.kill("nameplate2")
    finish()
    check("K6 and a mob that was known by its plate alone is not known to have died as that goes", newest().won == false
        and mobsText(newest()) == "0.3000 at 0.25 for 8.00; 0.3000 #2644 at 0.25 for 11.00 died", mobsText(newest()))
    clean()

    fightOne()
    check("K7 alone: not shared", newest().shared == nil and newest().won == true)
    clean()
    HARNESS.group = "Party"
    fightOne(nil, function() HARNESS.group = "Solo" end)
    check("K7 in a group at its first look", newest().shared == true)
    clean()
    fightOne(nil, function() HARNESS.group = "Party" end)
    check("K7 or at its end", newest().shared == true)
    clean()
    HARNESS.groupWord = "hidden"
    local unread = counted(LOG, "partyUnread", function() fightOne(nil, function() HARNESS.groupWord = nil end) end)
    check("K7 or when that does not read, counted", newest().shared == true and unread == 1, unread)
    clean()

    check("K8 the player's full health", newest().health == 4600, newest().health)
    HARNESS.fullHealth = "hidden"
    unread = counted(LOG, "healthUnread", function() fightOne() end)
    check("K8 none when it does not read, counted once", newest().health == nil and unread == 1, unread)
    clean()

    fightOne()
    HARNESS.taken, HARNESS.done = 120, 4000
    HARNESS.advance(0.7)
    HARNESS.taken, HARNESS.done = 138, 5200
    HARNESS.advance(1.5)
    check("K9 the damage done beside the damage taken, as late", newest().taken == 138 and newest().done == 5200, newest().done)
    clean()
    fightOne()
    HARNESS.taken, HARNESS.done = 120, "hidden"
    unread = counted(LOG, "doneUnread", function() HARNESS.advance(3) end)
    check("K9 one that does not read is missing, counted each time it was asked for, and the other is there", newest().done == nil
        and newest().taken == 120 and unread == 2, unread)
    clean()

    HARNESS.potion(0, 1, POTION)
    HARNESS.itemCounts[POTION] = 3
    fightOne(nil, function()
        HARNESS.cast(SHIELD)
        HARNESS.cast(FREEDOM)
        HARNESS.itemCounts[POTION] = 2
    end)
    local function toolsOf(record)
        local names = {}
        for tool in pairs(record.tools or {}) do
            names[#names + 1] = tool
        end
        sort(names)
        return concat(names, " ")
    end
    check("K10 the limit's tools that were spent, and a potion drunk", toolsOf(newest()) == "Potion Shield", toolsOf(newest()))
    fightOne(nil, function() HARNESS.cast(STUN) end)
    check("K10 those of this fight and not of the one before", toolsOf(newest()) == "Stun", toolsOf(newest()))
    fightOne(nil, function() HARNESS.cast(LAY) end)
    check("K10 and Lay on Hands", toolsOf(newest()) == "LayOnHands", toolsOf(newest()))
    clean()
    HARNESS.potion(0, 1, POTION)
    fightOne(nil, function() HARNESS.itemCountWord = "hidden" end)
    HARNESS.itemCountWord = nil
    check("K10 none at all is nothing kept, and a count that does not read is none", newest().tools == nil, toolsOf(newest()))
    clean()

    ns.FightStore.Clear()
    HARNESS.mob("nameplate1", { level = 55, npcId = 77 })
    begin()
    seconds(10)
    HARNESS.playerDead = true
    finish()
    fight = newest()
    check("K11 what it was expected to cost, told by the fights before it and not by itself: this mob has killed nobody yet",
        near(fight.expected, 0.269314) and fight.tooMuch == nil and fight.died == true, tostring(fight.expected))
    clean()
    fightOne({ level = 55, npcId = 77 })
    check("K11 and by now it has", newest().tooMuch == true and newest().expected == nil, tostring(newest().expected))
    clean()
    fightOne({ level = 55, npcId = 77 })
    check("K11 until it is beaten", near(newest().expected, 0.269314), tostring(newest().expected))
    clean()

    for index = 1, 13 do
        HARNESS.mob("nameplate" .. index, copyWith(NORMAL, { power = index == 13 and 0 or nil }))
    end
    begin()
    seconds(10)
    finish()
    fight = newest()
    local all = {}
    for index = 1, 13 do
        all[index] = work(0.3, 0.25)
    end
    check("K12 of thirteen mobs twelve are kept, and that there was one more", #fight.mobs == 12 and fight.more == 1, #fight.mobs)
    check("K12 but all of them are counted and cost", fight.casters == 1 and near(fight.pointSeconds, 13 * 0.3 * 10) and near(fight.expected, expected(all)),
        tostring(fight.expected))
    clean()
    ns.FightStore.Clear()
end

-- S: the store ------------------------------------------------------------------------------------------------------------------------

local OLD_FIGHT = {
    at = 1, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    rows = { Pulled = 36, RunningPressed = 6 },
}
local BAR_FIGHT = {
    at = 2, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    score = 2.4, run = 0, bars = { 0, 40, 2, 0, 0, 0, 0 },
}

-- A fight of this patch's, made anew each time, since the log writes into what it is given.
local function mobFight(changes)
    return copyWith({
        at = 3, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
        score = 0.3, run = 0, bars = { 42, 0, 0, 0, 0, 0, 0 }, taken = 460, done = 3000, health = 4600, level = 55,
        mobs = { { points = 0.3, kind = 2644, came = 0.25, stayed = 30, died = true }, { points = 0.3, caster = true, came = 4, stayed = 20, died = true } },
        casters = 1, pointSeconds = 15, won = true, expected = 0.05, tools = { Shield = true },
    }, changes)
end

local function storeFrom(saved)
    PersonalAddonFights = { formatVersion = 1, fights = saved, runnerKinds = {} }
    local target = instance("Core/FightStore.lua")
    target.FightStore.Bind()
    return target.FightStore
end

local function manyMobs(count)
    local mobs = {}
    for index = 1, count do
        mobs[index] = { points = 0.3, came = 0, stayed = 1 }
    end
    return mobs
end

local function theStore()
    local store = storeFrom({ copyWith(OLD_FIGHT), copyWith(BAR_FIGHT), mobFight(), lacking(mobFight({ tooMuch = true }), "expected", "tools") })
    local list = store.Fights()
    local third = list[2] or {}
    check("S1 a fight of each of the three shapes is there", #list == 4 and list[4].rows ~= nil and list[3].bars ~= nil and list[3].mobs == nil
        and third.mobs ~= nil, #list)
    check("S1 with all it had", #list == 4 and mobsText(third) == "0.3000 #2644 at 0.25 for 30.00 died; 0.3000 caster at 4.00 for 20.00 died" and third.casters == 1
        and third.pointSeconds == 15 and third.won == true and third.health == 4600 and third.level == 55 and third.done == 3000 and third.taken == 460
        and third.expected == 0.05 and third.tools.Shield == true and third.shared == nil, mobsText(third))
    check("S2 too much is a mark, and no figure", #list == 4 and list[1].tooMuch == true and list[1].expected == nil and list[1].tools == nil)
    local full = mobFight({ mobs = manyMobs(12), more = 3 })
    check("S1 and one with more mobs than are kept", #storeFrom({ full }).Fights() == 1)

    local function withMob(changes)
        return mobFight({ mobs = { copyWith({ points = 0.3, came = 0, stayed = 1 }, changes) } })
    end
    local function without(field)
        return lacking(mobFight(), field)
    end
    local bad = {
        ["a mob that is a number"] = mobFight({ mobs = { 3 } }), ["a mob of no points"] = withMob({ points = 0 }),
        ["a mob of points below none"] = withMob({ points = -1 }), ["a mob's points as a text"] = withMob({ points = "much" }),
        ["a mob that came at no time"] = withMob({ came = 0 / 0 }), ["a mob that stayed for ever"] = withMob({ stayed = math.huge }),
        ["a kind that is no whole number"] = withMob({ kind = 7.5 }), ["a kind of 0"] = withMob({ kind = 0 }),
        ["a kind that is a name"] = withMob({ kind = "Shadra" }), ["a mob that casts by a word"] = withMob({ caster = "yes" }),
        ["a death by a number"] = withMob({ died = 1 }), ["no mob"] = mobFight({ mobs = {} }), ["a word for its mobs"] = mobFight({ mobs = "two" }),
        ["thirteen mobs"] = mobFight({ mobs = manyMobs(13) }), ["a mob by a name"] = mobFight({ mobs = { first = { points = 1, came = 0, stayed = 1 } } }),
        ["others beside a short list"] = mobFight({ more = 2 }), ["others by a fraction"] = mobFight({ mobs = manyMobs(12), more = 1.5 }),
        ["no casters"] = without("casters"), ["casters by a fraction"] = mobFight({ casters = 0.5 }), ["no point-seconds"] = without("pointSeconds"),
        ["won or not is missing"] = without("won"), ["won by a word"] = mobFight({ won = "yes" }), ["a level of 0"] = mobFight({ level = 0 }),
        ["a full health below 0"] = mobFight({ health = -1 }), ["a damage that is a text"] = mobFight({ done = "much" }),
        ["an expected cost that is a text"] = mobFight({ expected = "TooMuch" }), ["too much by a number"] = lacking(mobFight({ tooMuch = 1 }), "expected"),
        ["too much and a share"] = mobFight({ tooMuch = true }), ["shared by a word"] = mobFight({ shared = "party" }),
        ["a tool nobody knows"] = mobFight({ tools = { Hearthstone = true } }), ["a list of tools"] = mobFight({ tools = { "Shield" } }),
        ["no tool in the set"] = mobFight({ tools = {} }), ["a tool not spent"] = mobFight({ tools = { Shield = false } }),
        ["no bars beside its mobs"] = without("bars"), ["no score beside its mobs"] = without("score"),
    }
    local kept, count = {}, 0
    for what, fight in pairs(bad) do
        count = count + 1
        local dropped = counted("fightStore", "malformed", function()
            if #try(function() return storeFrom({ fight }).Fights() end) ~= 0 then
                kept[#kept + 1] = what
            end
        end)
        if dropped ~= 1 and kept[#kept] ~= what then
            kept[#kept + 1] = what .. " uncounted"
        end
    end
    sort(kept)
    check("S2 what cannot be trusted is dropped, and counted", #kept == 0 and count == 35, concat(kept, "; "))

    store = storeFrom({})
    for index = 1, 200 do
        store.Add(copyWith(BAR_FIGHT, { at = index, taken = 1000 + index }))
    end
    local function change(at, changes)
        for _, fight in ipairs(store.Fights()) do
            if fight.at == at then
                for field, value in pairs(changes) do
                    fight[field] = value
                end
            end
        end
    end
    local function addAndName(at)
        local before = {}
        for _, fight in ipairs(store.Fights()) do
            before[fight.at] = true
        end
        store.Add(copyWith(BAR_FIGHT, { at = at, taken = 2000 }))
        for _, fight in ipairs(store.Fights()) do
            before[fight.at] = nil
        end
        local gone = {}
        for missing in pairs(before) do
            gone[#gone + 1] = missing
        end
        return concat(gone, ","), #store.Fights()
    end
    change(1, { taken = 5000 })
    change(2, { taken = 1, died = true })
    change(3, { taken = 500 })
    change(4, { taken = 500 })
    change(20, { taken = 1500 })
    change(120, { taken = 0 })
    for _, fight in ipairs(store.Fights()) do
        if fight.at == 30 then
            fight.taken = nil
        end
    end
    local gone, left = addAndName(201)
    check("S3 the 201st: of those older than the newest 150 one without a damage goes first", gone == "30" and left == 200, gone .. " of " .. left)
    gone = addAndName(202)
    check("S3 then the cheapest, and of equals the oldest", gone == "3", gone)
    gone = addAndName(203)
    check("S3 and then the other", gone == "4", gone)
    for index = 204, 204 + 50 do
        addAndName(index)
    end
    local there = {}
    for _, fight in ipairs(store.Fights()) do
        there[fight.at] = true
    end
    check("S3 a death never goes, nor the costliest", there[2] == true and there[1] == true and #store.Fights() == 200)

    local saved = {}
    for index = 1, 300 do
        saved[index] = mobFight({ at = index, taken = index <= 150 and (index % 3 == 0 and 9000 or 10) or 1 })
    end
    list = storeFrom(saved).Fights()
    local costly, recent = 0, 0
    for _, fight in ipairs(list) do
        costly = costly + (fight.at <= 150 and fight.taken == 9000 and 1 or 0)
        recent = recent + (fight.at > 150 and 1 or 0)
    end
    check("S4 a saved file of 300 is cut to the newest 150 and the fifty older ones that cost the most", #list == 200 and recent == 150 and costly == 50,
        format("%d: %d and %d", #list, recent, costly))
    PersonalAddonFights = ns.FightStore.Inspect().store
end

-- W: the window -------------------------------------------------------------------------------------------------------------------------

local function logView()
    return ns.FightLog.Inspect()
end

local COLUMN = { CASTERS = 4, EXPECTED = 9, TAKEN = 10 }

local function cell(row, column)
    return logView().window.lines[row][column].text
end

local function theWindow()
    clean()
    ns.FightStore.Clear()
    for _, fight in ipairs({
        copyWith(BAR_FIGHT, { taken = 2702, run = 3 }), mobFight({ expected = 0.1249, taken = 2702 }), mobFight({ expected = 0.3, run = 4 }),
        lacking(mobFight({ tooMuch = true }), "expected"), lacking(mobFight({ tooMuch = true, run = 9 }), "expected"),
        mobFight({ taken = 62300, expected = 1.204 }), lacking(mobFight({ casters = 0 }), "health"), lacking(mobFight(), "taken"),
    }) do
        ns.FightStore.Add(fight)
    end
    slash("fights")
    local window, heads, right, overlap = logView().window, {}, 0, false
    for index, text in ipairs(window.headings) do
        local left = text.points[1][4]
        heads[index], overlap, right = text.text, overlap or left < right, left + text.width
    end
    check("W1 ten columns in a window of 706 by 270, none over another", window.frame.width == 706 and window.frame.height == 270 and not overlap
        and right == 698 and concat(heads, "|") == "Began|Length|On you|Casters|Adds|Ran, away|Attacks · heals · hammers|Low|Expected|Taken", concat(heads, "|"))
    check("W2 a share in whole percents, one above all there is, and with RUN when the gauge said so", cell(7, COLUMN.EXPECTED) == "12%"
        and cell(6, COLUMN.EXPECTED) == "30% RUN" and cell(3, COLUMN.EXPECTED) == "120%", cell(7, COLUMN.EXPECTED))
    check("W2 too much, with RUN and without", cell(5, COLUMN.EXPECTED) == ">100%" and cell(4, COLUMN.EXPECTED) == ">100% RUN", cell(4, COLUMN.EXPECTED))
    check("W2 a dash for a fight of before, whatever the gauge said", cell(8, COLUMN.EXPECTED) == DASH, cell(8, COLUMN.EXPECTED))
    check("W2 the damage, and what that is of what the player can take", cell(7, COLUMN.TAKEN) == "2,702 · 10%" and cell(3, COLUMN.TAKEN) == "62,300 · 230%",
        cell(7, COLUMN.TAKEN))
    check("W2 the damage alone without a full health, and a dash without a damage", cell(2, COLUMN.TAKEN) == "460" and cell(8, COLUMN.TAKEN) == "2,702"
        and cell(1, COLUMN.TAKEN) == DASH, cell(2, COLUMN.TAKEN))
    check("W3 how many cast, and a dash where nobody counted", cell(7, COLUMN.CASTERS) == "1" and cell(2, COLUMN.CASTERS) == "0" and cell(8, COLUMN.CASTERS) == DASH,
        cell(8, COLUMN.CASTERS))
    slash("fights")

    ns.FightStore.Clear()
    for index = 1, 40 do
        ns.FightStore.Add(mobFight({ seconds = index }))
    end
    slash("fights")
    local steps = { cell(1, 2) }
    for _, notch in ipairs({ 1, -1, -1, 1 }) do
        HARNESS.wheel(window.frame, notch)
        steps[#steps + 1] = cell(1, 2)
    end
    for _ = 1, 10 do
        HARNESS.wheel(window.frame, -1)
    end
    steps[#steps + 1] = cell(15, 2)
    check("W4 five lines a notch, and it stops at both ends", concat(steps, " ") == "0:40 0:40 0:35 0:30 0:35 0:01", concat(steps, " "))
    slash("fights")
    ns.FightStore.Clear()
end

-- G: the group --------------------------------------------------------------------------------------------------------------------------------

local function gauge()
    return ns.PostureGauge.Inspect()
end

local function box()
    return ns.TrinketBox.Inspect()
end

local function trinket(itemId, name)
    return HARNESS.addTrinket(itemId, { name = name, icon = 130000 + itemId, quality = 2 })
end

-- One look of the box: every frame of two tenths is one.
local function tick(count)
    for _ = 1, count or 1 do
        HARNESS.frame(0.2)
    end
end

local function wearBoth()
    HARNESS.resetPhase29()
    trinket(ORB, "Orb of Testing")
    trinket(CHARM, "Charm of Testing")
    trinket(IDOL, "Idol of Testing")
    trinket(TOTEM, "Totem of Testing")
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    HARNESS.onFrame(nil)
    tick(2)
end

-- The windows by what the checks call them.
local function frameNames()
    return {
        [UIParent] = "screen", [PlayerFrame] = "player", [ns.ThreatPanel.Frame()] = "threat", [ns.DamageBreakdown.Frame()] = "breakdown",
        [ns.FlightCountdown.Inspect().box] = "flight", [box().box.frame] = "trinkets", [gauge().frame or false] = "gauge",
        [logView().button and logView().button.frame or false] = "button",
    }
end

-- Where a window stands, its offsets in the screen's units: "BOTTOMLEFT on threat TOPLEFT +0 +8".
local function on(frame)
    local point, scale = frame.points[1], frame.scale or 1
    return point and #frame.points == 1 and format("%s on %s %s %+.4g %+.4g", point[1], frameNames()[point[2]] or "?", point[3], (point[4] or 0) * scale,
        (point[5] or 0) * scale) or "nowhere"
end

local function shownNames(...)
    local names, parts = frameNames(), {}
    for _, frame in ipairs({ ... }) do
        parts[#parts + 1] = frame.shown and names[frame] or nil
    end
    return concat(parts, " ")
end

local KARGATH_ID = 21

-- Picks a flight at Kargath and takes off.
local function takeOff()
    HARNESS.openFlightMap()
    HARNESS.flyOver(KARGATH_ID)
    HARNESS.pickFlight(2)
    HARNESS.fire("PLAYER_CONTROL_LOST")
    HARNESS.advance(0.5)
    HARNESS.flight.onTaxi = true
    HARNESS.advance(0.5)
end

local function land()
    HARNESS.flight.position, HARNESS.flight.onTaxi = { 0, 0 }, false
    HARNESS.advance(0.5)
end

local function group(grouped)
    setSetting(GAUGE, "grouped", grouped)
end

local function theGroup()
    clean()
    wearBoth()
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    slash("dps")
    local meter, trinkets, button = gauge().frame, box().box.frame, logView().button.frame
    local threat, breakdown, flight = ns.ThreatPanel.Frame(), ns.DamageBreakdown.Frame(), ns.FlightCountdown.Inspect().box
    check("G1 (the breakdown shows)", breakdown.shown and trinkets.shown and button.shown, shownNames(breakdown, trinkets, button))
    check("G1 with the switch off the gauge and the boxes stand at the gauge's place", on(meter) == "CENTER on screen CENTER +0 -140"
        and on(trinkets) == "TOP on screen CENTER +0 -99" and on(button) == "TOP on trinkets BOTTOM +0 -8", on(trinkets) .. "; " .. on(button))
    check("G1 and the threat panel and the countdown at theirs", on(threat) == "BOTTOMLEFT on player TOPLEFT +0 +8"
        and on(flight) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", on(threat) .. "; " .. on(flight))
    check("G1 (off until the user says so)", stored(GAUGE, "grouped") == false and not ns.RestPlace.IsGrouped())

    local wrong = {}
    for _, size in ipairs({ 0.5, 2, 1 }) do
        setSetting(GAUGE, "scale", size)
        group(true)
        if on(button) ~= "BOTTOMLEFT on breakdown TOPLEFT +0 +8" or on(trinkets) ~= "BOTTOMLEFT on button TOPLEFT +0 +8"
                or button.scale ~= size or trinkets.scale ~= size then
            wrong[#wrong + 1] = format("%s: %s; %s", tostring(size), on(button), on(trinkets))
        end
        group(false)
    end
    check("G2 turned on, the button stands on the breakdown and the trinkets on the button, 8 of the screen's units apart at any size", #wrong == 0,
        concat(wrong, " | "))
    group(true)
    check("G7 the threat panel and the countdown begin at the breakdown's corner", on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0"
        and on(flight) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", on(threat) .. "; " .. on(flight))
    setSetting(THREAT, "scale", 1.5)
    setSetting(COUNTDOWN, "scale", 0.8)
    check("G7 each at a size of its own", threat.scale == 1.5 and flight.scale == 0.8 and on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0"
        and on(flight) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", on(threat))
    check("G7 and the threat panel's command says so", has(said("threat"), "anchor=group"), said("threat"))
    setSetting(THREAT, "scale", 1)
    setSetting(COUNTDOWN, "scale", 1)

    HARNESS.mob("nameplate1", ELITE)
    HARNESS.combat(true)
    check("G3 a fight begins: the gauge stands on the threat panel before that shows, and no box is there", on(meter) == "BOTTOMLEFT on threat TOPLEFT +0 +8"
        and shownNames(trinkets, button, breakdown, threat) == "", on(meter) .. "; " .. shownNames(trinkets, button, breakdown, threat))
    looks(2)
    check("G3 and with it", shownNames(threat, meter) == "threat gauge" and on(meter) == "BOTTOMLEFT on threat TOPLEFT +0 +8", on(meter))
    clearPlates()
    looks(2)
    check("G5 in a fight with nobody listed the gauge stays where the threat panel was last", not threat.shown and on(meter) == "BOTTOMLEFT on threat TOPLEFT +0 +8",
        on(meter))
    finish()
    check("G4 after the fight the button is on the breakdown again", on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8"
        and shownNames(breakdown, button, trinkets) == "breakdown button trinkets", on(button))
    takeOff()
    check("G4 in flight on the countdown, and the trinkets on it", flight.shown and on(button) == "BOTTOMLEFT on flight TOPLEFT +0 +8"
        and on(trinkets) == "BOTTOMLEFT on button TOPLEFT +0 +8", on(button))
    land()
    check("G4 and landed on the breakdown", not flight.shown and breakdown.shown and on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8", on(button))

    local height = breakdown.height
    HARNESS.meterEmpty = true
    slash("dps")
    tick(2)
    check("G5 without a figure to show, the button stays over the breakdown's place and its last height", not breakdown.shown
        and on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8" and button.shown, format("%s, %s", on(button), tostring(height)))
    HARNESS.meterEmpty = nil
    slash("dps")

    setSetting(LOG, "showFightButton", false)
    check("G6 without the button the trinkets stand on the breakdown", on(trinkets) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8" and not button.shown, on(trinkets))
    setSetting(LOG, "showFightButton", true)
    HARNESS.wear(TOP, nil)
    HARNESS.wear(BOTTOM, nil)
    tick(2)
    check("G6 and without a trinket the button is alone there", shownNames(trinkets, button) == "button" and on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8",
        on(button))
    wearBoth()

    turn(BREAKDOWN, false)
    check("G8 the breakdown off: the threat panel at its own place, and the others there", on(threat) == "BOTTOMLEFT on player TOPLEFT +0 +8"
        and on(button) == "BOTTOMLEFT on threat TOPLEFT +0 +8" and on(flight) == "BOTTOMLEFT on threat BOTTOMLEFT +0 +0", on(threat) .. "; " .. on(button))
    turn(THREAT, false)
    check("G8 both off: as with the switch off", on(meter) == "CENTER on screen CENTER +0 -140" and on(trinkets) == "TOP on screen CENTER +0 -99"
        and on(button) == "TOP on trinkets BOTTOM +0 -8" and not ns.RestPlace.IsGrouped(), on(meter) .. "; " .. on(trinkets))
    turn(THREAT, true)
    check("G8 one of them on again is enough, though it does not show", on(button) == "BOTTOMLEFT on threat TOPLEFT +0 +8"
        and on(threat) == "BOTTOMLEFT on player TOPLEFT +0 +8" and not threat.shown, on(button))
    turn(BREAKDOWN, true)
    check("G8 both on again, in another order: the group is back", on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8"
        and on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0" and on(flight) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", on(button) .. "; " .. on(threat))
    turn(THREAT, false)
    HARNESS.mob("nameplate1", ELITE)
    begin()
    check("G8 the threat panel off: in a fight the gauge stands on the breakdown", on(meter) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8", on(meter))
    turn(THREAT, true)
    setSetting(BREAKDOWN, "hideInCombat", false)
    looks(2)
    check("G8 on again last of the three, it is still the first to be stood on", shownNames(threat, breakdown) == "threat breakdown"
        and on(meter) == "BOTTOMLEFT on threat TOPLEFT +0 +8", on(meter))
    setSetting(BREAKDOWN, "hideInCombat", true)
    clean()
    tick()

    local function front()
        return shownNames(threat, flight, breakdown)
    end
    ns.Preview.SetEnabled(true)
    ns.Preview.Focus(ns.PREVIEW_PANEL.THREAT_PANEL)
    check("G13 showing the windows puts a real breakdown away that is not in front", front() == "threat", front())
    check("G9 the gauge's sample stands on the window in front", meter.shown and on(meter) == "BOTTOMLEFT on threat TOPLEFT +0 +8" and not trinkets.shown, on(meter))
    ns.Preview.Focus(ns.PREVIEW_PANEL.DAMAGE_BREAKDOWN)
    check("G9 and on the next that comes up", front() == "breakdown" and on(meter) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8", front() .. ": " .. on(meter))
    check("G9 where it cannot be dragged", not meter.mouse)
    group(false)
    check("G9 the switch turned off meanwhile, it can", meter.mouse and on(meter) == "CENTER on screen CENTER +0 -140", tostring(meter.mouse))
    meter.scripts.OnDragStart(meter, "LeftButton")
    local moving = gauge().dragging and meter.moving
    group(true)
    check("G9 and turned on again it ends a move, and the gauge stands on the window", moving and not gauge().dragging and not meter.moving and not meter.mouse
        and on(meter) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8" and stored(GAUGE, "offsetX") == 0, on(meter))
    meter.scripts.OnDragStop(meter)
    check("G9 (its late drop does nothing)", on(meter) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8" and stored(GAUGE, "offsetX") == 0)
    group(false)
    HARNESS.dragTo(meter, meter, 120, 30)
    check("G9 dragged while it can be, it stands where it was dropped", on(meter) == "CENTER on screen CENTER +120 +30", on(meter))
    setSetting(GAUGE, "offsetX", 0)
    setSetting(GAUGE, "offsetY", -140)
    group(true)
    ns.Preview.SetEnabled(false)
    check("G13 and the breakdown is back after it", front() == "breakdown" and on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8" and not meter.shown,
        front() .. ": " .. on(button))

    local writes, frames, priors = 0, { meter, trinkets, button, threat, flight }, {}
    for index, frame in ipairs(frames) do
        priors[index] = frame.SetPoint
        rawset(frame, "SetPoint", function(...)
            writes = writes + 1
            return priors[index](...)
        end)
    end
    tick(10)
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 }, { 3, 300 }, { 4, 200 } }, 10)
    slash("dps")
    tick(2)
    check("G10 nothing is written while nothing changes, nor when a panel grows", writes == 0 and breakdown.height > height, writes)
    HARNESS.mob("nameplate1", ELITE)
    begin()
    writes = 0
    HARNESS.mob("nameplate2", ELITE)
    looks(4)
    check("G10 nor in a fight with a mob that joins", writes == 0 and threat.shown, writes)
    for index, frame in ipairs(frames) do
        rawset(frame, "SetPoint", priors[index])
    end
    clean()

    HARNESS.meterEmpty = true
    slash("dps")
    local get = ns.ConfigStore.Get
    ns.ConfigStore.Get = function(featureId, key)
        if key == "grouped" then
            error("the store refused")
        end
        return get(featureId, key)
    end
    HARNESS.meterEmpty = nil
    local faults = counted("restPlace", "eventFaults", function()
        provoke(function() try(ns.DamageBreakdown.Refresh) end)
    end)
    ns.ConfigStore.Get = get
    check("G12 an error of the place's own, as a panel comes up, is counted and keeps nothing from showing", faults == 1 and breakdown.shown
        and featureState(BREAKDOWN) == STATE.ENABLED, faults)

    -- Anchoring one window raises, from that call on and so many times.
    local place = ns.PanelChrome.Place
    local function refusing(frame, from, times, run)
        local calls = 0
        ns.PanelChrome.Place = function(target, ...)
            if target == frame then
                calls = calls + 1
                if calls >= from and calls < from + times then
                    error("the client refused")
                end
            end
            return place(target, ...)
        end
        provoke(run)
        ns.PanelChrome.Place = place
        return calls
    end
    group(false)
    refusing(threat, 1, 1, function() group(true) end)
    check("G12 one that a panel raises as it is told of the corner costs that panel alone", featureState(THREAT) == STATE.FAULTED
        and featureState(GAUGE) == STATE.ENABLED and on(flight) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0" and on(button) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8",
        tostring(featureState(THREAT)) .. "; " .. on(button))
    turn(THREAT, false)
    turn(BREAKDOWN, false)
    refusing(threat, 1, 1, function() turn(THREAT, true) end)
    check("G12 one raised as a panel is turned on fails its enable, and it is not in the group", featureState(THREAT) == STATE.FAULTED
        and not ns.RestPlace.IsGrouped() and on(button) == "TOP on trinkets BOTTOM +0 -8", tostring(featureState(THREAT)) .. "; " .. on(button))
    turn(THREAT, false)
    local calls = refusing(threat, 2, 1, function() turn(THREAT, true) end)
    check("G12 and turned on, it anchors itself and is not told of the corner that it brings", calls == 1 and featureState(THREAT) == STATE.ENABLED
        and ns.RestPlace.IsGrouped() and on(button) == "BOTTOMLEFT on threat TOPLEFT +0 +8", format("%d, %s", calls, on(button)))
    turn(BREAKDOWN, true)
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    slash("dps")

    group(false)
    check("G14 the switch off again: each where it was", on(meter) == "CENTER on screen CENTER +0 -140" and on(trinkets) == "TOP on screen CENTER +0 -99"
        and on(button) == "TOP on trinkets BOTTOM +0 -8" and on(threat) == "BOTTOMLEFT on player TOPLEFT +0 +8", on(meter) .. "; " .. on(threat))
end

-- A warlock: no gauge and no button, in a UI load of its own.
local function otherClass()
    HARNESS.playerClassFile = "WARLOCK"
    loadUI()
    wearBoth()
    login()
    HARNESS.meterFight({ { 1, 600 }, { 2, 400 } }, 10)
    slash("dps")
    local trinkets, threat = box().box.frame, ns.ThreatPanel.Frame()
    check("G11 (no gauge and no button for another class)", featureState(GAUGE) == STATE.UNAVAILABLE and logView().button == nil)
    group(true)
    check("G11 nobody is there to hear of the switch", on(trinkets) == "TOP on screen CENTER +0 -99", on(trinkets))
    tick(2)
    check("G11 but at the box's next look the trinkets stand on the breakdown", on(trinkets) == "BOTTOMLEFT on breakdown TOPLEFT +0 +8"
        and on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", on(trinkets) .. "; " .. on(threat))
    group(false)
    turn(BOX, false)
    HARNESS.mob("nameplate1", ELITE)
    HARNESS.combat(true)
    looks(2)
    finish()
    check("G11 (and back)", on(threat) == "BOTTOMLEFT on player TOPLEFT +0 +8", on(threat))
    group(true)
    HARNESS.combat(true)
    looks(2)
    check("G11 without the box the threat panel is at the corner as it next comes up", threat.shown and on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0",
        on(threat))
    check("G11 and no fight is heard of for the place", ns.Dispatch.SubscriptionCount("restPlace") == 0 and #ns.RestPlace.Inspect().members == 0)
    clean()
    group(false)
    ns.Preview.SetEnabled(true)
    ns.Preview.Focus(ns.PREVIEW_PANEL.THREAT_PANEL)
    group(true)
    local before = on(threat)
    ns.Preview.Focus(ns.PREVIEW_PANEL.DAMAGE_BREAKDOWN)
    ns.Preview.Focus(ns.PREVIEW_PANEL.THREAT_PANEL)
    check("G11 turned while the windows show for adjusting, it is there as the next of them comes up", before == "BOTTOMLEFT on player TOPLEFT +0 +8"
        and threat.shown and on(threat) == "BOTTOMLEFT on breakdown BOTTOMLEFT +0 +0", before .. "; " .. on(threat))
    ns.Preview.SetEnabled(false)
end

-- B: what opens beside a box ---------------------------------------------------------------------------------------------------------------------

-- Where something stands beside a box: "left, top to top".
local function beside(frame, of)
    local point = frame.points[1]
    if not point or point[2] ~= of or #frame.points ~= 1 or point[5] ~= 0 then
        return "?"
    end
    local edge = point[1]:match("^TOP") or point[1]:match("^BOTTOM")
    if point[1] == edge .. "RIGHT" and point[3] == edge .. "LEFT" and point[4] == -8 then
        return "left " .. edge
    elseif point[1] == edge .. "LEFT" and point[3] == edge .. "RIGHT" and point[4] == 8 then
        return "right " .. edge
    end
    return "?"
end

-- Opens the list for the top slot with the mouse on it, and answers where it stands.
local function openList()
    HARNESS.onFrame(box().box.rows[1])
    HARNESS.click(box().box.rows[1])
    return beside(box().list.frame, box().box.frame)
end

local function closeList()
    if box().listShown then
        HARNESS.click(box().box.rows[box().open.index])
    end
end

local function listAt(offsetX)
    closeList()
    setSetting(GAUGE, "offsetX", offsetX)
    local where = openList()
    closeList()
    return where
end

local function logAt(offsetX)
    setSetting(GAUGE, "offsetX", offsetX)
    HARNESS.click(logView().button.click)
    local where = beside(logView().window.frame, logView().button.frame)
    HARNESS.click(logView().button.click)
    return where
end

local function theSides()
    clean()
    wearBoth()
    HARNESS.carryTrinket(0, 1, IDOL)
    -- The screen is 1920 wide, and the box and the button 96, in its middle.
    check("B1 on the left with room, the list and the log", listAt(0) == "left TOP" and logAt(0) == "left TOP", listAt(0) .. ", " .. logAt(0))
    check("B1 and on the right without", listAt(-800) == "right TOP" and logAt(-400) == "right TOP", listAt(-800) .. ", " .. logAt(-400))
    check("B2 the list's room is its 220 and the gap, and not a unit less", listAt(-684) == "left TOP" and listAt(-685) == "right TOP",
        listAt(-684) .. ", " .. listAt(-685))
    check("B2 the log's its 706", logAt(-198) == "left TOP" and logAt(-199) == "right TOP", logAt(-198) .. ", " .. logAt(-199))
    setSetting(GAUGE, "scale", 2)
    check("B6 a box of twice the size, by where its sides are on the screen", listAt(-636) == "left TOP" and listAt(-637) == "right TOP",
        listAt(-636) .. ", " .. listAt(-637))
    setSetting(GAUGE, "scale", 1)
    HARNESS.screenWidth = 400
    check("B1 with room on neither side it is the near one", listAt(0) == "left TOP", listAt(0))
    HARNESS.screenWidth = 1920

    -- Off everything first: over the same row a tooltip stays where it is for a second.
    local function hover(row)
        HARNESS.onFrame(nil)
        tick()
        HARNESS.onFrame(row)
        tick(2)
    end
    local function tipAt()
        hover(box().box.rows[2])
        return beside(ns.ItemTip.Inspect().frame, box().box.frame)
    end
    local function rowTipAt()
        hover(box().list.rows[1])
        return beside(ns.ItemTip.Inspect().frame, box().list.frame)
    end
    for _, itemId in ipairs({ ORB, CHARM, IDOL }) do
        HARNESS.tips[itemId] = { { leftText = "A trinket" } }
    end
    setSetting(GAUGE, "offsetX", 0)
    openList()
    check("B4 the list on the left: a slot's tooltip on the right, and a row's on the left of the list", tipAt() == "right TOP" and rowTipAt() == "left TOP",
        tipAt() .. ", " .. rowTipAt())
    closeList()
    -- The box's left side 100 from the screen's: the list goes to the right, and a tooltip of 260 has no room on the left.
    setSetting(GAUGE, "offsetX", -812)
    openList()
    check("B4 the list on the right, and no room on the left: a slot's over the list, and a row's on the right of it", box().open.side == "Right"
        and tipAt() == "right TOP" and rowTipAt() == "right TOP", tipAt() .. ", " .. rowTipAt())
    closeList()
    HARNESS.sides[box().box.frame] = { 300, 1750 }
    openList()
    local onLeft = tipAt()
    closeList()
    HARNESS.sides[box().box.frame] = { 200, 1000 }
    openList()
    local pushed = box().open.side
    HARNESS.sides[box().box.frame] = { 300, 1000 }
    check("B4 and with room on both sides a slot's is where the list is not", onLeft == "left TOP" and pushed == "Right" and tipAt() == "left TOP",
        onLeft .. ", " .. tipAt())
    closeList()
    HARNESS.sides[box().box.frame] = nil
    HARNESS.onFrame(nil)
    tick(2)

    local wrong = {}
    setSetting(GAUGE, "offsetX", -800)
    local function unreadAs(what, owner, open)
        local where
        local times = counted(owner, "measureUnread", function() where = try(open) end)
        if where ~= "left TOP" or times ~= 1 then
            wrong[#wrong + 1] = format("%s: %s, %d", what, tostring(where), times)
        end
    end
    for _, word in ipairs({ "hidden", "nothing", "raise" }) do
        closeList()
        HARNESS.sides[box().box.frame], HARNESS.sides[logView().button.frame] = word, word
        unreadAs(word .. " list", BOX, openList)
        closeList()
        unreadAs(word .. " log", LOG, function()
            HARNESS.click(logView().button.click)
            return beside(logView().window.frame, logView().button.frame)
        end)
        HARNESS.click(logView().button.click)
        HARNESS.sides[box().box.frame], HARNESS.sides[logView().button.frame] = nil, nil
    end
    HARNESS.screenWidthWithheld = true
    unreadAs("the screen", BOX, openList)
    HARNESS.screenWidthWithheld = false
    closeList()
    check("B5 sides or a screen that do not read, or are nothing: the near side, counted", #wrong == 0, concat(wrong, "; "))

    setSetting(GAUGE, "offsetX", 0)
    openList()
    HARNESS.click(logView().button.click)
    local list, window = box().list.frame, logView().window.frame
    group(true)
    -- On the player frame, whose left side is 384 from the screen's: room for the list, and none for the log.
    check("B7 an open list and an open log are stood again as the windows are grouped, by where their boxes are then",
        beside(list, box().box.frame) == "left BOTTOM" and beside(window, logView().button.frame) == "right BOTTOM",
        beside(list, box().box.frame) .. ", " .. beside(window, logView().button.frame))
    check("B3 and grouped, bottom to bottom", beside(list, box().box.frame) == "left BOTTOM" and tipAt() == "right BOTTOM", tipAt())
    HARNESS.sides[PlayerFrame] = { 100, 332 }
    group(false)
    local apart = beside(list, box().box.frame)
    group(true)
    check("B7 the list goes where there is room at its new place", apart == "left TOP" and beside(list, box().box.frame) == "right BOTTOM",
        apart .. ", " .. beside(list, box().box.frame))
    group(false)
    check("B3 no longer grouped, top to top", beside(list, box().box.frame) == "left TOP" and beside(window, logView().button.frame) == "left TOP",
        beside(list, box().box.frame))
    HARNESS.sides[PlayerFrame] = { 384, 616 }
    HARNESS.click(logView().button.click)
    closeList()
    HARNESS.onFrame(nil)
    HARNESS.tips = {}
    tick(2)
end

-- D: the command -----------------------------------------------------------------------------------------------------------------------------------

local function fill(list)
    ns.FightStore.Clear()
    for index = #list, 1, -1 do
        ns.FightStore.Add(mobFight(list[index]))
    end
end

local OWNERS = { LOG, "fightStore", "restPlace", BOX, SHARE, GAUGE, WINDOW, "fightWatch" }

local function everyCounter()
    local parts = {}
    for _, owner in ipairs(OWNERS) do
        for name, value in pairs(ns.Diagnostics.CountersFor(owner)) do
            parts[#parts + 1] = owner .. "." .. name .. "=" .. value
        end
    end
    sort(parts)
    return concat(parts, " ")
end

local function theCommand()
    ns.FightStore.Clear()
    local before = everyCounter()
    local report = said("fights learned")
    check("D1 without a fight: what it starts with", has(report, "a point of the gauge costs 1.8% of your full health a second (from the numbers it starts with: "
        .. "0 fights so far, 10 are needed), and takes 89 s to kill (from the numbers it starts with: 0 fights so far, 10 are needed)")
        and not has(report, "RAISED"), report)
    check("D2 and no caster yet", has(report, "casters: 0 fights so far, 3 are needed"), report)
    check("D3 and none to compare", has(report, "expected beside taken: no fight yet"), report)
    check("D4 and no kind", has(report, "tougher than their rank: none; killed you: none"), report)
    check("D6 it moves no counter", everyCounter() == before)

    local few = {}
    for index = 1, 4 do
        few[index] = met(nil, 1, 1)
    end
    few[5] = met(nil, 2, 1, { mobs = { { points = 1, came = 0, stayed = 89, caster = true, died = true } } })
    fill(few)
    report = said("fights learned")
    check("D1 with few, how many there are", has(report, "5 fights so far, 10 are needed"), report)
    check("D2 one caster is too few", has(report, "casters: 1 fight so far, 3 are needed"), report)
    for index = 6, 7 do
        few[index] = few[5]
    end
    fill(few)
    report = said("fights learned")
    check("D2 three are enough, and four other mobs are not", has(report, "casters: 3 fights, and 4 with other mobs so far, 10 are needed"), report)
    for index = 8, 14 do
        few[index] = met(nil, 1, 1)
    end
    fill(few)
    report = said("fights learned")
    check("D1 with enough, from how many it comes", has(report, "costs 1.8% of your full health a second (14 fights), and takes 89 s to kill (14 fights)"), report)
    check("D2 and how much more casters cost", has(report, "casters, alone on you: 3 fights, 2.0 times what another mob of the same rank and level cost"), report)

    -- Each cost 0.269314 of what the player can take: a full health times 1.5842.
    local told = {}
    for index, wanted in ipairs({ 0.269314, 0.269314 * 1.4, 0.269314 * 0.7, 0.269314 * 1.6, 0.269314 * 3 }) do
        told[index] = met(nil, 1, 1, { expected = wanted })
    end
    told[6] = met(nil, 1, 1, { expected = 9, shared = true })
    told[7] = met(nil, 1, 1, { expected = 9, won = false })
    fill(told)
    for _, fight in ipairs(fights()) do
        fight.tooMuch = nil
    end
    report = said("fights learned")
    check("D3 how many were expected within a half of what they cost, and the middle one", has(report,
        "expected beside taken: 5 fights, 3 of them within a half; the middle one was 1.4 times what it cost"), report)

    local kinds = {}
    for kind = 1, 7 do
        kinds[#kinds + 1] = met(kind, kind, 1)
    end
    kinds[#kinds + 1] = met(8, 1, 1, { won = false, died = true })
    kinds[#kinds + 1] = met(9, 1, 1)
    kinds[#kinds + 1] = met(9, 1, 1, { won = false, died = true })
    fill(kinds)
    report = said("fights learned")
    check("D4 the five toughest kinds, the toughest first, and who killed the player and was not beaten since", has(report,
        "tougher than their rank: creature 7, 7.0 times, creature 6, 6.0 times, creature 5, 5.0 times, creature 4, 4.0 times, creature 3, 3.0 times; "
        .. "killed you: creature 8"), report)
    check("D4 and not one that was beaten", not has(report, "creature 9"), report)
    fill({ met(1, 1, 1), met(3, 3, 1), met(2, 1.2, 1.2) })
    report = said("fights learned")
    check("D4 nor one that is as its rank says", has(report, "tougher than their rank: creature 3, 3.0 times; killed you: none"), report)

    fill({ { mobs = manyMobs(12), more = 1, expected = 0.1249, taken = 2702, tools = { Shield = true, Potion = true, LayOnHands = true, Stun = true }, shared = true } })
    report = said("fights last")
    check("D5 last says what it was expected to cost, and did, in each of its parts", has(report,
        "13 mobs, 1 caster; expected 12% of what you can take, cost 10%; spent: Lay on Hands, a shield, a potion, a stun; in a group"), report)
    fill({ { mobs = manyMobs(1), casters = 0, tooMuch = true } })
    newest().expected, newest().tools, newest().taken = nil, nil, nil
    report = said("fights last")
    check("D5 without what does not apply", has(report, "1 mob, 0 casters; expected more than you can take, cost not known")
        and not has(report, "spent") and not has(report, "in a group"), report)
    ns.FightStore.Clear()
    ns.FightStore.Add(copyWith(BAR_FIGHT))
    check("D5 and not at all for a fight of before", not has(said("fights last"), "expected"), said("fights last"))
    check("D6 the help and the usage have it", has(said("help"), "/pa fights [last|learned|clear|forget]")
        and has(said("fights yesterday"), "/pa fights [last | learned | clear | forget]"))
    ns.FightStore.Clear()
end

-- H: the lists that close ------------------------------------------------------------------------------------------------------------------------------

local function share()
    return ns.QuestShare.Inspect()
end

local function theLists()
    clean()
    wearBoth()
    HARNESS.carryTrinket(0, 1, IDOL)
    local rows = box().box.rows
    local function open()
        closeList()
        HARNESS.onFrame(rows[1])
        HARNESS.click(rows[1])
        tick()
    end
    open()
    HARNESS.onFrame(nil)
    tick()
    local first = box().listShown
    tick()
    HARNESS.frame(0.1)
    local early = box().listShown
    -- A hair more than two tenths since the last look, for a stand-in clock whose sums are fractions.
    local left = counted(BOX, "listsLeft", function()
        HARNESS.frame(0.101)
    end)
    check("H1 the trinket list is there 0.3 seconds after the first look off it", first and early)
    check("H1 and gone at 0.4", not box().listShown and not box().list.frame.shown)
    check("H8 and counted", left == 1, left)
    open()
    local untouched = counted(BOX, "listsLeft", function() tick(10) end)
    check("H2 it stays while the mouse is on the box", box().listShown and untouched == 0)
    HARNESS.onFrame(box().list.rows[1])
    tick(10)
    check("H2 and while it is on the list", box().listShown)
    HARNESS.onFrame(box().box.frame)
    tick()
    HARNESS.onFrame(nil)
    tick(2)
    HARNESS.onFrame(box().list.frame)
    tick(3)
    check("H3 and while it crosses from one to the other in less than that", box().listShown)
    HARNESS.onFrame(nil)
    HARNESS.mouseOverWithheld = true
    tick(10)
    check("H4 an answer that does not read is no leaving", box().listShown)
    HARNESS.mouseOverWithheld = false
    HARNESS.onFrame(nil)
    tick(2)
    HARNESS.onFrame(rows[1])
    tick()
    HARNESS.onFrame(nil)
    tick(2)
    check("H5 back on it and off again, its time starts anew", box().listShown)
    closeList()
    local closed = not box().listShown
    HARNESS.click(rows[1])
    tick()
    check("H5 and so it does when a click closed the list and another opens it", closed and box().listShown)
    HARNESS.click(rows[2])
    HARNESS.onFrame(nil)
    tick(2)
    check("H5 or switches it to the other slot", box().listShown and box().open.index == 2)
    tick(2)
    check("H1 (gone)", not box().listShown)

    HARNESS.tips[IDOL] = { { leftText = "Idol of Testing" } }
    open()
    HARNESS.onFrame(box().list.rows[1])
    tick(2)
    local tip = ns.ItemTip.Inspect().frame
    local showed = tip.shown
    HARNESS.click(rows[1])
    check("H7 the list's tooltip goes with it at once", showed and not box().listShown and not tip.shown)
    open()
    HARNESS.onFrame(box().list.rows[1])
    tick(2)
    HARNESS.onFrame(nil)
    tick(3)
    check("H7 and when the mouse has left", not box().listShown and not tip.shown)
    HARNESS.tips = {}

    HARNESS.group = "Party"
    HARNESS.setParty({ { name = "Anna", surname = "Ash" }, { name = "Bram", surname = "Birch" } })
    HARNESS.setLog({ { header = "Zul'Farrak" }, { questId = 1, title = "One", level = 10 }, { questId = 2, title = "Two", level = 10 } })
    ContainerFrameCombinedBags:Show()
    for _ = 1, 3 do
        HARNESS.frame()
    end
    -- A timer that was cancelled is off the list a frame later.
    local function timers()
        HARNESS.frame()
        return #HARNESS.timers
    end
    local resting = timers()
    local function openZones()
        HARNESS.onFrame(share().box.share)
        HARNESS.click(share().box.share)
    end
    openZones()
    check("H6 (the zone list is open)", share().listShown and share().list.frame.shown, tostring(share().listShown))
    tick(10)
    check("H6 it stays while the mouse is on its box", share().listShown)
    HARNESS.onFrame(share().list.rows[1])
    tick(10)
    check("H6 and on the list", share().listShown)
    HARNESS.onFrame(nil)
    tick(2)
    early = share().listShown
    left = counted(SHARE, "listsLeft", function() tick(2) end)
    check("H6 and closes as the other does", early and not share().listShown and not share().list.frame.shown)
    check("H8 counted as well", left == 1, left)
    check("H6 its timer is gone", timers() == resting, timers() - resting)
    openZones()
    local looking = timers()
    openZones()
    check("H6 and as a click closes it", looking == resting + 1 and not share().listShown and timers() == resting, timers() - resting)
    openZones()
    turn(SHARE, false)
    -- The box's own look at the bag goes with it.
    check("H6 and as the feature goes", not share().listShown and timers() == resting - 1, timers() - resting)
    turn(SHARE, true)
    ContainerFrameCombinedBags:Hide()
    HARNESS.advance(1.3)
    HARNESS.group = "Solo"
    HARNESS.setParty({})
    HARNESS.setLog({})
    HARNESS.onFrame(nil)
end

-- N: the buttons for one pixel -------------------------------------------------------------------------------------------------------------------------------

local PLACES = {
    "damageBreakdown.anchorOffsetX", "damageBreakdown.anchorOffsetY", "threatPanel.anchorOffsetX", "threatPanel.anchorOffsetY",
    "upkeep.anchorOffsetX", "upkeep.anchorOffsetY", "toasts.anchorOffsetX", "toasts.anchorOffsetY",
    "equippedSkills.anchorOffsetX", "equippedSkills.anchorOffsetY", "postureGauge.offsetX", "postureGauge.offsetY",
    "goldWindow.offsetX", "goldWindow.offsetY", "questList.offsetX", "questList.offsetY", "craftPanel.panelOffsetX", "craftPanel.panelOffsetY",
    "questMarkers.markerOffsetX", "questMarkers.markerOffsetY", "runnerMarkers.markerOffsetX", "runnerMarkers.markerOffsetY",
}

local function view()
    return ns.SettingsWindow.Inspect()
end

local function control(variable)
    return view().controls[variable]
end

-- A button goes down and up again.
local function tap(button)
    HARNESS.press(button)
    HARNESS.mouseHeld = false
    HARNESS.frame(0.05)
end

local function openPage(featureId)
    if not view().shown then
        slash("options")
    end
    HARNESS.click(view().entries[featureId].name)
end

local function theButtons()
    clean()
    HARNESS.mouseHeld = false
    local wanted, wrong, count = {}, {}, 0
    for _, variable in ipairs(PLACES) do
        wanted[variable] = true
    end
    for variable, one in pairs(view().controls) do
        local hasBoth = one.less ~= nil and one.more ~= nil
        count = count + (hasBoth and 1 or 0)
        if hasBoth ~= (wanted[variable] == true) or (one.less ~= nil) ~= (one.more ~= nil) then
            wrong[#wrong + 1] = variable
        end
    end
    check("N1 the twenty-two settings that are places have both, and no other has one", #wrong == 0 and count == 22, concat(wrong, " "))

    openPage(GAUGE)
    local across = control("postureGauge.offsetX")
    local function edges(region)
        local right = region.points[1][4]
        return right - region.width, right
    end
    local lessLeft, lessRight = edges(across.less)
    local sliderLeft, sliderRight = edges(across.widget)
    local moreLeft, moreRight = edges(across.more)
    check("N2 minus at the left end, plus at the right, 14 wide and 3 from the slider", lessRight - lessLeft == 14 and sliderLeft - lessRight == 3
        and sliderRight - sliderLeft == 146 and moreLeft - sliderRight == 3 and moreRight - moreLeft == 14, format("%d %d %d %d %d %d", lessLeft, lessRight,
        sliderLeft, sliderRight, moreLeft, moreRight))
    local plain = control("postureGauge.scale").widget
    check("N2 together as wide as another slider, and at the same place", moreRight - lessLeft == 180 and plain.width == 180 and plain.points[1][4] == moreRight,
        moreRight - lessLeft)

    setSetting(GAUGE, "offsetX", 0)
    setSetting(GAUGE, "offsetY", -140)
    openPage(GAUGE)
    local moved = counted(WINDOW, "nudged", function() tap(across.more) end)
    check("N3 a click is a pixel of the screen, stored, and the boxes are there with the next frame", near(stored(GAUGE, "offsetX"), PIXEL) and moved == 1
        and near(box().box.frame.points[1][4], PIXEL) and near(gauge().frame.points[1][4], PIXEL), stored(GAUGE, "offsetX"))
    setSetting(GAUGE, "scale", 2)
    tap(across.more)
    check("N3 the same at twice the size", near(stored(GAUGE, "offsetX"), 2 * PIXEL) and near(box().box.frame.points[1][4] * 2, 2 * PIXEL), stored(GAUGE, "offsetX"))
    setSetting(GAUGE, "scale", 1)
    check("N4 the number with its decimal", across.valueText.text == "1.7", across.valueText.text)
    for _ = 1, 4 do
        tap(across.more)
    end
    check("N4 and six clicks are a whole five", stored(GAUGE, "offsetX") == 5 and across.valueText.text == "5", stored(GAUGE, "offsetX"))
    tap(across.less)
    check("N3 and back by the other", near(stored(GAUGE, "offsetX"), 5 - PIXEL), stored(GAUGE, "offsetX"))
    across.widget:SetValue(7.4)
    HARNESS.frame()
    check("N6 after a click the slider is whole again", stored(GAUGE, "offsetX") == 7 and across.valueText.text == "7", stored(GAUGE, "offsetX"))
    tap(across.less)
    check("N7 a place that is not the default has its mark", control("postureGauge.offsetX").reset.shown)
    setSetting(GAUGE, "offsetX", 0)
    openPage(GAUGE)
    tap(across.more)
    local marked = across.reset.shown
    HARNESS.click(across.reset)
    HARNESS.frame()
    check("N7 after one pixel already, and the mark puts it back", marked and stored(GAUGE, "offsetX") == 0 and not across.reset.shown, stored(GAUGE, "offsetX"))

    setSetting(GAUGE, "offsetX", 1499.5)
    openPage(GAUGE)
    tap(across.more)
    local atBound = stored(GAUGE, "offsetX")
    local applies = counter(WINDOW, "applies")
    moved = counted(WINDOW, "nudged", function()
        tap(across.more)
        HARNESS.frame()
    end)
    check("N5 to the bound and no further", atBound == 1500 and stored(GAUGE, "offsetX") == 1500, atBound)
    check("N5 and there nothing is stored or applied again", moved == 0 and counter(WINDOW, "applies") == applies, moved)

    -- Held: how many steps come of so many looks.
    local function steps(offset)
        return floor((stored(GAUGE, "offsetX") - offset) / PIXEL + 0.5)
    end
    local function hold(from)
        HARNESS.mouseHeld = false
        setSetting(GAUGE, "offsetX", from or 0)
        openPage(GAUGE)
        HARNESS.press(across.more)
    end
    local function wait(count_)
        for _ = 1, count_ do
            HARNESS.frame(0.05)
        end
    end
    hold()
    wait(7)
    local early = steps(0)
    wait(1)
    local first = steps(0)
    wait(10)
    check("N8 held, nothing more before 0.4 seconds", early == 1, early)
    check("N8 then a step at every twentieth of one", first == 2 and steps(0) == 12, steps(0))
    HARNESS.onFrame(nil)
    wait(10)
    check("N8 not while the mouse is off the button", steps(0) == 12, steps(0))
    HARNESS.onFrame(across.more)
    wait(2)
    check("N8 and on when it is back", steps(0) == 14, steps(0))
    HARNESS.mouseHeld = false
    wait(1)
    HARNESS.mouseHeld = true
    wait(10)
    check("N8 over when the button is let go", steps(0) == 14 and not view().holding, steps(0))
    hold(1498)
    wait(20)
    check("N8 and at the bound", stored(GAUGE, "offsetX") == 1500 and not view().holding, stored(GAUGE, "offsetX"))
    hold()
    wait(8)
    local set = ns.ConfigStore.Set
    ns.ConfigStore.Set = function(featureId, key, value)
        if key == "offsetX" then
            return false, "the store refuses"
        end
        return set(featureId, key, value)
    end
    local refused = counted(WINDOW, "appliesRefused", function() wait(10) end)
    ns.ConfigStore.Set = set
    check("N8 and when the store refuses, asked once", refused == 1 and not view().holding and steps(0) == 2, refused)
    hold()
    wait(8)
    HARNESS.click(view().entries[LOG].name)
    HARNESS.onFrame(across.more)
    wait(10)
    check("N8 and on another page", steps(0) == 2 and not view().holding, steps(0))
    hold()
    wait(8)
    slash("options")
    HARNESS.onFrame(across.more)
    wait(10)
    check("N8 and with the window closed", steps(0) == 2 and not view().holding, steps(0))
    hold()
    wait(8)
    turn(WINDOW, false)
    HARNESS.onFrame(across.more)
    wait(10)
    check("N8 and with the feature off", steps(0) == 2 and not view().holding, steps(0))
    turn(WINDOW, true)
    hold()
    HARNESS.mouseHeld = "hidden"
    wait(12)
    check("N9 a button that does not read: one step", steps(0) == 1 and not view().holding, steps(0))
    hold()
    HARNESS.mouseOverWithheld = true
    wait(12)
    local unread = steps(0)
    HARNESS.mouseOverWithheld = false
    wait(2)
    check("N9 a mouse that does not read: none until it does", unread == 1 and steps(0) == 3, format("%d, %d", unread, steps(0)))
    HARNESS.mouseHeld = false
    wait(1)

    local blind = {}
    local function oneUnit(what, change, undo)
        setSetting(GAUGE, "offsetX", 0)
        openPage(GAUGE)
        change()
        local times = counted(WINDOW, "pixelUnread", function() try(tap, across.more) end)
        if stored(GAUGE, "offsetX") ~= 1 or times ~= 1 then
            blind[#blind + 1] = format("%s: %s, %d", what, tostring(stored(GAUGE, "offsetX")), times)
        end
        undo()
    end
    local function scaleBack()
        HARNESS.effectiveScale = 0.64
    end
    oneUnit("a hidden screen", function() HARNESS.screenSecret = true end, function() HARNESS.screenSecret = false end)
    for _, scale in ipairs({ "hidden", "nothing", "raise", 0, math.huge }) do
        oneUnit("a scale of " .. tostring(scale), function() HARNESS.effectiveScale = scale end, scaleBack)
    end
    check("N10 a screen that does not read, or an interface of no size: one unit, counted", #blind == 0, concat(blind, "; "))
    setSetting(GAUGE, "offsetX", 0)
    HARNESS.onFrame(nil)
end

-- X: never -----------------------------------------------------------------------------------------------------------------------------------------------------

-- Whether a hidden value stands anywhere in a table.
local function hiddenIn(value, seen)
    if HARNESS.isHidden(value) or value == HARNESS.SECRET then
        return true
    end
    if type(value) ~= "table" or seen[value] then
        return false
    end
    seen[value] = true
    for key, inner in pairs(value) do
        if hiddenIn(key, seen) or hiddenIn(inner, seen) then
            return true
        end
    end
    return false
end

local function textsIn(value, texts)
    for key, inner in pairs(value) do
        if type(inner) == "table" then
            textsIn(inner, texts)
        elseif type(inner) == "string" then
            texts[#texts + 1] = tostring(key) .. "=" .. inner
        end
    end
    return texts
end

-- The files of the addon are compiled before this one runs.
local forbiddenBefore = HARNESS.forbidden
local framesAtStart = 0

local function never()
    check("X1 nothing forbidden was called: no trinket equipped by a call of ours, no setting of the game's written", HARNESS.forbidden == forbiddenBefore
        and HARNESS.cvarWrites == 0, concat(HARNESS.forbiddenNames, " ", forbiddenBefore + 1))
    clean()
    ns.FightStore.Clear()
    HARNESS.mob("nameplate1", { level = 55, power = 0, npcId = 77 })
    HARNESS.mob("nameplate2", { level = -1 })
    HARNESS.playerInCombat = true
    openPage(GAUGE)
    tap(control("postureGauge.offsetY").more)
    slash("options")
    HARNESS.playerInCombat = false
    begin()
    HARNESS.cast(SHIELD)
    seconds(11)
    HARNESS.taken, HARNESS.done = "hidden", "hidden"
    finish()
    HARNESS.advance(3)
    local counters = {}
    for _, owner in ipairs(OWNERS) do
        counters[owner] = ns.Diagnostics.CountersFor(owner)
    end
    local texts = textsIn(PersonalAddonFights, {})
    check("X2 no text is saved", #PersonalAddonFights.fights == 1 and #texts == 0, concat(texts, " "))
    check("X2 and nothing hidden, nor in a counter", not hiddenIn(PersonalAddonFights, {}) and not hiddenIn(counters, {}))
    check("X3 no frame was made in a fight", HARNESS.framesCreatedInCombat == framesAtStart, HARNESS.framesCreatedInCombat - framesAtStart)
    local wrong = {}
    for _, root in ipairs({ view().window.frame, box().box.frame, box().list.frame, logView().window.frame, logView().button.frame }) do
        for _, part in ipairs({ root, unpack(HARNESS.descendantsOf(root)) }) do
            if part.scripts.OnEnter or part.scripts.OnLeave then
                wrong[#wrong + 1] = tostring(part.name)
            end
        end
    end
    check("X4 no enter or leave script under any of them", #wrong == 0, concat(wrong, " "))
    clean()
end

-- The sessions ----------------------------------------------------------------------------------------------------------------------------------------------------

local function mainSession()
    HARNESS.paladin()
    HARNESS.cvarWrites, HARNESS.group = 0, "Solo"
    emptyBags()
    login()
    check("the features of this patch are on", featureState(GAUGE) == STATE.ENABLED and featureState(LOG) == STATE.ENABLED and featureState(BOX) == STATE.ENABLED
        and featureState(SHARE) == STATE.ENABLED and featureState(WINDOW) == STATE.ENABLED, select(2, ns.Registry.State(LOG)))
    framesAtStart = HARNESS.framesCreatedInCombat
    theCost()
    teachingChecks()
    theKinds()
    theRecord()
    theStore()
    theWindow()
    theGroup()
    theSides()
    theCommand()
    theLists()
    theButtons()
    never()
    otherClass()
end

local function upgradeSession()
    HARNESS.paladin()
    HARNESS.group = "Solo"
    PersonalAddonDB = { schemaVersion = 1, features = {
        postureGauge = { enabled = true, settings = { fullLimit = 5, scale = 0.95, offsetX = -287, offsetY = -71 } },
        damageBreakdown = { enabled = true, settings = { anchorOffsetX = 86, anchorOffsetY = -14, scale = 0.95 } },
        threatPanel = { enabled = true, settings = { anchorOffsetX = 40, anchorOffsetY = -14, scale = 0.95 } },
        fightLog = { enabled = true, settings = { showFightButton = true } },
        trinketBox = { enabled = true, settings = {} },
    } }
    local saved = {}
    for index = 1, 50 do
        saved[index] = copyWith(index <= 20 and OLD_FIGHT or BAR_FIGHT, { at = index, taken = index })
    end
    PersonalAddonFights = { formatVersion = 1, runnerKinds = { [3244] = true }, fights = saved }
    trinket(ORB, "Orb of Testing")
    HARNESS.wear(TOP, ORB)
    login()
    check("U1 the fifty fights of before are there", #fights() == 50 and fights()[1].at == 50 and fights()[1].bars ~= nil and fights()[50].rows ~= nil
        and ns.FightStore.IsRunnerKind(3244) and counter("fightStore", "malformed") == 0, #fights())
    slash("fights")
    check("U1 with dashes where they have nothing", cell(1, COLUMN.CASTERS) == DASH and cell(1, COLUMN.EXPECTED) == DASH and cell(1, COLUMN.TAKEN) == "50",
        cell(1, COLUMN.EXPECTED))
    slash("fights")
    check("U2 the switch is off, and the limit as it was", stored(GAUGE, "grouped") == false and stored(GAUGE, "fullLimit") == 5, tostring(stored(GAUGE, "grouped")))
    check("U2 and every window where it was", on(gauge().frame) == "CENTER on screen CENTER -287 -71" and on(ns.ThreatPanel.Frame()) == "BOTTOMLEFT on player TOPLEFT +40 -14"
        and on(ns.DamageBreakdown.Frame()) == "BOTTOMLEFT on player TOPLEFT +86 -14", on(gauge().frame) .. "; " .. on(ns.ThreatPanel.Frame()))
    HARNESS.mob("nameplate1", NORMAL)
    begin()
    seconds(10)
    HARNESS.kill("nameplate1")
    finish()
    HARNESS.taken = 120
    HARNESS.advance(3)
    local fight = newest()
    check("U3 a new fight beside them has all of this patch's", #fights() == 51 and fight.mobs ~= nil and #fight.mobs == 1 and fight.casters == 0 and fight.won == true
        and near(fight.pointSeconds, 3) and near(fight.expected, 0.024238) and fight.health == 4600 and fight.level == 55 and fight.taken == 120,
        mobsText(fight))
end

local function noApiSession()
    HARNESS.paladin()
    HARNESS.group = "Solo"
    HARNESS.expectedFaults = { "damageBreakdown" }
    IsMouseButtonDown, GetPhysicalScreenSize = nil, nil
    Enum.DamageMeterType.DamageDone = nil
    login()
    openPage(GAUGE)
    local across = control("postureGauge.offsetX")
    HARNESS.press(across.more)
    for _ = 1, 30 do
        HARNESS.frame(0.05)
    end
    check("O1 without a screen's height and the mouse's buttons: one click is one unit, and nothing repeats", stored(GAUGE, "offsetX") == 1
        and featureState(WINDOW) == STATE.ENABLED, stored(GAUGE, "offsetX"))
    check("O1 counted once", counter(WINDOW, "pixelUnread") == 1, counter(WINDOW, "pixelUnread"))
    slash("options")
    HARNESS.fullHealth = 4600
    for _ = 1, 10 do
        HARNESS.mob("nameplate1", ELITE)
        begin()
        seconds(40)
        HARNESS.kill("nameplate1")
        finish()
        HARNESS.taken = 460
        HARNESS.advance(3)
        clean()
    end
    local teaching = ns.FightCost.Teach(fights())
    check("O2 a fight without its damage done is kept, and teaches", #fights() == 10 and newest().done == nil and newest().taken == 460
        and teaching.damageFights == 10 and near(teaching.damageRate, 0.1 / 40), teaching.damageFights)
    check("O2 and that is no failure", counter(LOG, "doneUnread") == 0, counter(LOG, "doneUnread"))
end

local SESSIONS = {
    ["patch09"] = mainSession,
    ["patch09-upgrade"] = upgradeSession,
    ["patch09-noapi"] = noApiSession,
}

check("V1 the version is this patch's, and the phase still 33", ns.VERSION == "1.23.1-patch09", ns.VERSION)
-- The body runs under xpcall, so a breakage that raises still reports the checks before it, and says where.
local bodyOk, bodyError = xpcall(SESSIONS[SESSION], debug.traceback)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report -------------------------------------------------------------------------------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(line)
    for _, needle in ipairs(HARNESS.expectedFaults) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for index, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not provoked[index] and not expectedFault(line) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
