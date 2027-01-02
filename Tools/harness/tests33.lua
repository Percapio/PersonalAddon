-- Phase 33 offline checks (Architecture/20270101-Phase33.md section 18.1). Sessions: "phase33", a paladin; "-reload", a UI
-- load in the middle of a fight; "-other", a warlock on an English client; "-noapi", a client without curves and then one
-- without animation groups, neither with a mob's kind of power, a tooltip's lines or an item's cooldown; "-upgrade", the
-- settings and fights of 1.22; "-refused", one that will not deliver PLAYER_REGEN_ENABLED. Groups: F the score, T the
-- tools, Q the potions, W the watch, G the gauge, M the tags, L the log, S the store, R the place, B the trinket box, P its
-- tooltip, D commands, O other clients, X never. The version is testsPatch09.lua's since Patch 09.

local SESSION = HARNESS_SESSION
local ns = HARNESS_NS
local format, concat, sort = string.format, table.concat, table.sort
local abs, ceil, huge = math.abs, math.ceil, math.huge
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local STATE = ns.FEATURE_STATE
local GAUGE, MARKERS, LOG, BOX = "postureGauge", "runnerMarkers", "fightLog", "trinketBox"
-- A look of the watch's. The plan's own numbers stand in the checks, so that a constant changed by mistake fails here.
local LOOK = 0.25
local LAY, SHIELD, PROTECTION, DIVINE, BULWARK, FREEDOM = 10310, 1020, 10278, 5573, 1311015, 1044
local STUN, HAMMER = 10308, 24274
local SOUL_EATER = "Vilebranch Soul Eater"
local BEAST = { name = "Greater Plainstrider", creatureType = "Beast", npcId = 3244 }
-- A melee elite of the player's level: one point.
local EVEN = { level = 55 }
local TOP, BOTTOM = 13, 14
local ORB, CHARM, IDOL, TOTEM = 5001, 5002, 5003, 5004

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function near(value, wanted)
    return type(value) == "number" and abs(value - wanted) < 1e-6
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

-- Fights -----------------------------------------------------------------------------------------------------------

local function fight()
    return ns.FightWatch.Current()
end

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
    HARNESS.itemCooldowns, HARNESS.bagsWord, HARNESS.usesWord, HARNESS.uncachedItems = {}, nil, nil, {}
    HARNESS.referenceNamesAbsent, HARNESS.itemCountSecret = false, false
end

-- Out of any fight, with every knob back.
local function clean()
    if HARNESS.playerInCombat or ns.FightWatch.Inspect().ticking then
        finish()
    end
    clearPlates()
    emptyBags()
    HARNESS.manaNow, HARNESS.cooldowns, HARNESS.spellRange = 2582, {}, {}
    HARNESS.itemsLoaded, HARNESS.usable, HARNESS.bookHidden = true, nil, nil
    HARNESS.instance, HARNESS.drawRefused, HARNESS.playerDead, HARNESS.taken = false, false, false, nil
    HARNESS.powerWord, HARNESS.poolWord, HARNESS.ownLevelWord = nil, nil, nil
    HARNESS.playerLevel, HARNESS.units.player.health = 55, nil
    -- Forbearance, and a cast that was noted, run out.
    HARNESS.now = HARNESS.now + 60
end

-- So many melee elites of the player's level on the player, from this plate on.
local function pack(count, from, fields)
    for index = from or 1, (from or 1) + count - 1 do
        HARNESS.mob("nameplate" .. index, fields or EVEN)
    end
end

local function mobOn(token)
    return fight().mobs[HARNESS.guids[token]]
end

local function lit(region)
    return HARNESS.revealed(region.alpha)
end

local function tools()
    return fight().readiness.tools
end

-- Puts a tool, or several, on a cooldown of its own.
local function spend(...)
    for _, id in ipairs({ ... }) do
        HARNESS.cooldowns[id] = "own"
    end
end

-- The book as it is after a change, and as it was before.
local function withBook(change, run)
    local spells, order, costs = copyWith(HARNESS.spells), copyWith(HARNESS.bookOrder), copyWith(HARNESS.spellCosts)
    change()
    HARNESS.fire("SPELLS_CHANGED")
    begin()
    run()
    finish()
    HARNESS.spells, HARNESS.bookOrder, HARNESS.spellCosts = spells, order, costs
    HARNESS.fire("SPELLS_CHANGED")
    begin()
    clean()
end

local function forget(...)
    for _, unwanted in ipairs({ ... }) do
        for index = #HARNESS.bookOrder, 1, -1 do
            if HARNESS.spells[HARNESS.bookOrder[index]].name == unwanted then
                table.remove(HARNESS.bookOrder, index)
            end
        end
    end
end

-- How many frames had been made in a fight, and groups in all, before the checks began.
local framesAtStart, groupsAtStart = 0, 0

-- F: the score ------------------------------------------------------------------------------------------------------

local function theScore()
    local FightScore = ns.FightScore
    local BEYOND = FightScore.BEYOND
    local function weight(strength, level)
        return FightScore.WeightOf(copyWith({ rank = "elite", level = 55, caster = false, finishable = false }, strength), level or 55)
    end
    local points = {}
    for _, rank in ipairs({ "minus", "normal", "rare", "elite", "rareelite" }) do
        points[#points + 1] = format("%.2f", weight({ rank = rank }))
    end
    check("F1 every rank's points at the player's level", concat(points, " ") == "0.10 0.30 0.40 1.00 1.25", concat(points, " "))
    check("F1 a word nobody knows counts as a normal mob's", near(weight({ rank = "trivial" }), 0.3))
    check("F2 three levels above, a fifth more for each", near(weight({ level = 58 }), 1.728), weight({ level = 58 }))
    check("F2 seven below, a tenth less for each", near(weight({ level = 48 }), 0.4782969), weight({ level = 48 }))
    check("F3 a caster half as much again", near(weight({ caster = true }), 1.5), weight({ caster = true }))
    check("F4 a mob that can be finished a quarter", near(weight({ finishable = true }), 0.25), weight({ finishable = true }))
    check("F5 a hidden level is beyond, and a world boss", weight({ level = -1 }) == BEYOND and weight({ level = 0 }) == BEYOND
        and weight({ rank = "worldboss" }) == BEYOND and weight({ rank = "worldboss", finishable = true }) == BEYOND)
    local unread = { finishable = false }
    check("F6 unread, a mob counts as a normal one of the player's level that does not cast", near(FightScore.WeightOf(unread, 55), 0.3),
        FightScore.WeightOf(unread, 55))
    check("F6 an unread level as the player's own, and so does an unread one of the player's",
        near(FightScore.WeightOf({ rank = "elite", caster = true }, 55), 1.5) and near(FightScore.WeightOf({ rank = "elite", level = 60 }, nil), 1))

    local function limit(changes, mana, full)
        return FightScore.LimitOf({ mana = mana or "Enough",
            tools = copyWith({ LayOnHands = "Ready", Shield = "Ready", Potion = "Ready", Stun = "Ready" }, changes) }, full or 5)
    end
    check("F7 with everything ready the shares add up to the whole", near(limit(), 5), limit())
    local lost = {}
    for _, tool in ipairs({ "LayOnHands", "Shield", "Potion", "Stun" }) do
        lost[#lost + 1] = format("%.3f", 5 - limit({ [tool] = "Spent" }))
        lost[#lost + 1] = format("%.3f", 5 - limit({ [tool] = "Absent" }))
        lost[#lost + 1] = format("%.3f", 5 - limit({ [tool] = "Unread" }))
    end
    check("F7 each that is spent or not there takes its share, and an unread one none", concat(lost, " ")
        == "0.850 0.850 0.000 0.850 0.850 0.000 0.250 0.250 0.000 0.100 0.100 0.000", concat(lost, " "))
    check("F7 a shield that waits half of its own", near(5 - limit({ Shield = "Waiting" }), 0.425), 5 - limit({ Shield = "Waiting" }))
    check("F8 low on mana", near(limit({}, "Low"), 3.3), limit({}, "Low"))
    check("F8 and an unread mana is enough", near(limit({}, "Unread"), 5))
    check("F8 with nothing left there is a limit all the same", limit({ LayOnHands = "Spent", Shield = "Spent", Potion = "Spent",
        Stun = "Spent" }, "Low") > 0)

    local bars = {}
    for seventh = 1, 7 do
        bars[#bars + 1] = FightScore.BarsFor(seventh / 7 * 3.3 - 0.001, 3.3)
        bars[#bars + 1] = FightScore.BarsFor(seventh / 7 * 3.3, 3.3)
    end
    check("F9 the bars just under each seventh of the limit, and at it", concat(bars) == "01122334455666", concat(bars))
    check("F9 none for no score, and six past the limit", FightScore.BarsFor(0, 5) == 0 and FightScore.BarsFor(50, 5) == 6)
    check("F10 another full limit scales the limit alone", near(limit({ Shield = "Spent" }, nil, 10), 2 * limit({ Shield = "Spent" }))
        and near(weight(), 1))

    local function bailout(since, score, now, beyond)
        return FightScore.NextBailout(since, beyond == true, score, 5, now)
    end
    check("F11 RUN not at the limit", bailout(nil, 5, 10) == nil)
    check("F11 above it at once", bailout(nil, 5.01, 10) == 10)
    check("F11 and at once for a mob beyond every score", bailout(nil, 0, 10, true) == 10)
    check("F11 it stays as it came while that holds", bailout(10, 5.01, 20) == 10, bailout(10, 5.01, 20))
    check("F11 for three seconds from its start, whatever the score", bailout(10, 0, 12.75) == 10 and bailout(10, 0, 13) == nil)
    check("F11 not gone under the limit, but under six sevenths of it", bailout(10, 4.99, 60) == 10 and bailout(10, 5 * 6 / 7, 60) == 10
        and bailout(10, 5 * 6 / 7 - 0.01, 60) == nil)
end

-- T: the tools --------------------------------------------------------------------------------------------------------

local function theTools()
    begin()
    check("T1 (everything ready)", tools().LayOnHands == "Ready" and tools().Shield == "Ready" and tools().Stun == "Ready"
        and tools().Potion == "Absent" and near(fight().limit, 4.75), fight().limit)
    spend(LAY)
    looks(8)
    check("T1 on its own cooldown a tool is ready at 1.75 seconds", tools().LayOnHands == "Ready", tools().LayOnHands)
    looks()
    check("T1 and spent at 2, with its share", tools().LayOnHands == "Spent" and near(fight().limit, 3.9), fight().limit)
    HARNESS.cooldowns = {}
    looks()
    check("T4 ready again at the first look that says so", tools().LayOnHands == "Ready" and near(fight().limit, 4.75), tools().LayOnHands)
    clean()

    local every = { LAY, SHIELD, PROTECTION, DIVINE, BULWARK, FREEDOM, STUN }
    pack(3)
    begin()
    spend(unpack(every))
    local least, ran = huge, false
    for _ = 1, 8 do
        looks()
        least, ran = math.min(least, fight().limit), ran or fight().bailout ~= nil
    end
    HARNESS.cooldowns = {}
    looks(2)
    check("T2 1.75 seconds of a misread global cooldown change no limit, and bring no RUN", near(least, 4.75) and not ran, least)
    spend(unpack(every))
    looks(12)
    check("T2 (but what lasts does both)", near(fight().limit, 2.95) and fight().bailout ~= nil, fight().limit)
    finish()
    HARNESS.cooldowns = {}
    HARNESS.now = HARNESS.now + 30
    spend(unpack(every))
    begin()
    check("T2 a tool that was spent in one fight is not at the first look of the next", near(fight().limit, 4.75)
        and fight().bailout == nil, fight().limit)
    looks(7)
    check("T2 nor before its two seconds", near(fight().limit, 4.75), fight().limit)
    looks()
    check("T2 and is after them", near(fight().limit, 2.95), fight().limit)
    clean()
    pack(1)
    begin()
    spend(LAY)
    looks(6)
    finish()
    begin()
    looks(2)
    check("T2 nor does a wait that a fight's end cut short go on in the next", tools().LayOnHands == "Ready", tools().LayOnHands)
    clean()

    begin()
    HARNESS.cast(LAY)
    spend(LAY)
    looks()
    check("T3 after its own cast a tool is spent at the first look", tools().LayOnHands == "Spent", tools().LayOnHands)
    looks(80)
    check("T3 and for as long as it reads so", tools().LayOnHands == "Spent", tools().LayOnHands)
    clean()
    begin()
    HARNESS.cast(STUN)
    looks()
    check("T3 a look that comes before the cooldown does not lose the cast", tools().Stun == "Ready", tools().Stun)
    spend(STUN)
    looks()
    check("T3 (as the next one shows)", tools().Stun == "Spent", tools().Stun)
    HARNESS.cooldowns = {}
    seconds(15)
    spend(STUN)
    looks()
    check("T3 and a cast of 15 seconds ago says nothing of a cooldown now", tools().Stun == "Ready", tools().Stun)
    clean()

    begin()
    HARNESS.cooldowns[LAY] = "hidden"
    local unread = counted("paladinKit", "toolUnread", looks)
    check("T5 a hidden cooldown: unread, counted, and the limit stands", tools().LayOnHands == "Unread" and unread == 1
        and near(fight().limit, 4.75), tools().LayOnHands)
    spend(LAY)
    looks(6)
    HARNESS.cooldowns[LAY] = "hidden"
    looks()
    spend(LAY)
    looks(8)
    check("T5 and a wait begins anew after it", tools().LayOnHands == "Ready", tools().LayOnHands)
    clean()

    begin()
    HARNESS.manaNow = 89
    looks(8)
    local before = tools().Stun
    looks()
    check("T6 without its mana a tool is spent, by the same two seconds", before == "Ready" and tools().Stun == "Spent"
        and tools().Shield == "Ready", tools().Stun)
    clean()

    withBook(function() forget("Lay on Hands", "Hammer of Justice") end, function()
        unread = counted("paladinKit", "toolUnread", looks)
        check("T7 tools the player does not know: absent, uncounted, and without their shares", tools().LayOnHands == "Absent"
            and tools().Stun == "Absent" and unread == 0 and near(fight().limit, 3.8), fight().limit)
    end)

    begin()
    HARNESS.cast(SHIELD)
    spend(SHIELD)
    looks()
    check("T8 a shield cast: another waits, at half of its share", tools().Shield == "Waiting" and near(fight().limit, 4.325), tools().Shield)
    seconds(49.5)
    check("T8 at 49.75 seconds still", tools().Shield == "Waiting", tools().Shield)
    looks()
    check("T8 at 50 it is ready", tools().Shield == "Ready" and near(fight().limit, 4.75), tools().Shield)
    spend(PROTECTION, DIVINE, BULWARK)
    looks(9)
    check("T8 with none of the four left the share is gone", tools().Shield == "Spent" and near(fight().limit, 3.9), tools().Shield)
    HARNESS.cooldowns[DIVINE] = "hidden"
    looks()
    check("T8 and one that does not read keeps it", tools().Shield == "Unread" and near(fight().limit, 4.75), tools().Shield)
    clean()

    begin()
    HARNESS.cast(FREEDOM)
    HARNESS.cast(STUN)
    spend(FREEDOM, STUN)
    looks()
    check("T9 Blessing of Freedom and the stun bring no Forbearance", tools().Shield == "Ready" and ns.PaladinKit.ForbearanceLeft(HARNESS.now) == 0,
        tools().Shield)
    clean()

    begin()
    local names = { tostring(fight().readiness.escape) }
    for _, id in ipairs({ SHIELD, PROTECTION, DIVINE, BULWARK, FREEDOM, STUN }) do
        spend(id)
        looks(9)
        names[#names + 1] = tostring(fight().readiness.escape)
    end
    check("T10 the escape is the first of six that is ready, and none when none is", concat(names, ", ") == "Divine Shield, Blessing of "
        .. "Protection, Divine Protection, Templar's Bulwark, Blessing of Freedom, Hammer of Justice, nil", concat(names, ", "))
    clean()
    begin()
    HARNESS.cast(DIVINE)
    spend(DIVINE)
    looks()
    check("T10 no shield under Forbearance", fight().readiness.escape == "Blessing of Freedom", fight().readiness.escape)
    clean()

    HARNESS.mob("nameplate1", { health = 0.2 })
    HARNESS.selectedTarget = "nameplate1"
    local target = HARNESS.units.nameplate1
    local function asked()
        local finishable, castable = ns.PaladinKit.TargetState()
        return (finishable and "finish" or "-") .. " " .. (castable and "cast" or "-")
    end
    check("T11 a target with a fifth of its health can be finished, and the hammer cast", asked() == "finish cast", asked())
    target.health = 0.21
    check("T11 above that neither", asked() == "- -", asked())
    target.health, HARNESS.manaNow = 0.1, 215
    check("T11 short of the hammer's mana neither", asked() == "- -", asked())
    HARNESS.manaNow = 2582
    spend(HAMMER)
    check("T11 on its own cooldown it can be finished and not cast", asked() == "finish -", asked())
    HARNESS.cooldowns[HAMMER] = "gcd"
    check("T11 the global cooldown does not count", asked() == "finish cast", asked())
    HARNESS.cooldowns, target.distance = {}, 31
    check("T11 out of range it is not cast", asked() == "finish -", asked())
    HARNESS.spellRange[HAMMER] = "hidden"
    local hidden = asked()
    HARNESS.spellRange[HAMMER] = "nothing"
    check("T11 a range that does not read does not count against it", hidden == "finish cast" and asked() == "finish cast", hidden)
    HARNESS.spellRange, HARNESS.usable = {}, "hidden"
    unread = counted("paladinKit", "executeUnread", function() hidden = asked() end)
    check("T11 a hidden answer: neither, counted", hidden == "- -" and unread == 1, hidden)
    clean()
    withBook(function() forget("Hammer of Wrath") end, function()
        HARNESS.mob("nameplate1", { health = 0.1 })
        HARNESS.selectedTarget = "nameplate1"
        unread = counted("paladinKit", "executeUnread", function() hidden = asked() end)
        check("T11 without the spell neither, uncounted", hidden == "- -" and unread == 0, hidden)
    end)
end

-- Q: the potions ------------------------------------------------------------------------------------------------------

local POTION, GREATER, MANA_POTION, BREAD, RING = 929, 1710, 2455, 4540, 7001

local function thePotions()
    local function carried()
        local ids = {}
        for id in pairs(ns.HealingPotions.Inspect().carried) do
            ids[#ids + 1] = id
        end
        sort(ids)
        return concat(ids, " ")
    end
    HARNESS.potion(0, 1, POTION)
    HARNESS.item(0, 2, MANA_POTION, "Restore Mana")
    HARNESS.item(0, 3, BREAD, "Food")
    HARNESS.item(0, 5, RING, nil)
    HARNESS.bags[2].size = 8
    HARNESS.potion(2, 8, GREATER)
    begin()
    check("Q1 a healing potion is told by the name of its Use, in every bag, and nothing else is", carried() == POTION .. " " .. GREATER, carried())
    check("Q1 with one the limit is whole", tools().Potion == "Ready" and near(fight().limit, 5), fight().limit)
    clean()

    local function standing(first, second)
        HARNESS.itemCooldowns[POTION], HARNESS.itemCooldowns[GREATER] = first, second
        looks()
        return tools().Potion
    end
    HARNESS.potion(0, 1, POTION)
    begin()
    check("Q2 ready with a cooldown that is over, as without one", standing("over") == "Ready" and standing(nil) == "Ready")
    check("Q2 spent on one", standing("own") == "Spent" and near(fight().limit, 4.75), tools().Potion)
    check("Q2 and on hold until the fight ends", standing("hold") == "Spent", tools().Potion)
    clean()
    HARNESS.potion(0, 1, POTION)
    HARNESS.potion(0, 2, GREATER)
    begin()
    check("Q2 one of two is enough, either way", standing("own", nil) == "Ready" and standing(nil, "own") == "Ready" and standing("own", "own") == "Spent")
    local hidden
    local unread = counted("healingPotions", "potionUnread", function() hidden = standing("hidden", "own") end)
    check("Q4 hidden: unread, counted, and the limit stands", hidden == "Unread" and unread == 1 and near(fight().limit, 5), hidden)
    unread = counted("healingPotions", "potionUnread", function() hidden = standing("hidden", nil) end)
    check("Q4 and no matter while the other is ready", hidden == "Ready" and unread == 0, hidden)
    HARNESS.itemCountSecret = true
    unread = counted("healingPotions", "potionUnread", function() hidden = standing(nil, nil) end)
    check("Q4 a hidden count as well: it is not none", hidden == "Unread" and unread == 1, hidden)
    HARNESS.itemCountSecret = false
    HARNESS.itemCounts[POTION] = 0
    check("Q3 one kind drunk, the other counts", standing(nil, nil) == "Ready")
    HARNESS.itemCounts[GREATER] = 0
    check("Q3 the last one drunk: gone at the next look", standing(nil, nil) == "Absent" and near(fight().limit, 4.75), tools().Potion)
    clean()

    local function unsure(change)
        HARNESS.potion(0, 1, POTION)
        change()
        local times = counted("healingPotions", "bagsUnread", function()
            begin()
            looks(3)
        end)
        local result = format("%s %d %.2f", tools().Potion, times, fight().limit)
        clean()
        ns.HealingPotions.Inspect().carried[POTION] = nil
        return result
    end
    check("Q5 bags that do not read: unread and not none, counted once a fight", unsure(function() HARNESS.bagsWord = "hidden" end) == "Unread 1 5.00")
    check("Q5 nor does a refusal say none", unsure(function() HARNESS.bagsWord = "raise" end) == "Unread 1 5.00")
    check("Q5 nor a client without a name for the spell", unsure(function() HARNESS.referenceNamesAbsent = true end) == "Unread 1 5.00")
    local asked, requests = HARNESS.itemInfoCalls or 0, HARNESS.itemDataRequests
    local newcomer = 3928
    check("Q5 nor an item whose data is not loaded", unsure(function()
        HARNESS.itemCounts[POTION] = 0
        HARNESS.potion(0, 1, newcomer)
        HARNESS.uncachedItems[newcomer] = true
    end) == "Unread 1 5.00")
    check("Q5 and the server is asked for none", (HARNESS.itemInfoCalls or 0) == asked and HARNESS.itemDataRequests == requests)

    HARNESS.spellCallsFor = {}
    HARNESS.potion(0, 1, newcomer)
    HARNESS.potion(0, 2, POTION)
    local walks = HARNESS.bagWalks
    begin()
    looks(20)
    check("Q6 the bags are walked once a fight", HARNESS.bagWalks == walks + 1, HARNESS.bagWalks - walks)
    finish()
    begin()
    check("Q6 a Use is asked for once a UI load, or once it can be", HARNESS.spellCallsFor[newcomer] == 1 and HARNESS.spellCallsFor[POTION] == nil
        and tools().Potion == "Ready", tostring(HARNESS.spellCallsFor[newcomer]))
    finish()
    HARNESS.item(0, 3, 8801, "Healing Potion")
    HARNESS.usesWord = "hidden"
    begin()
    local first = tools().Potion
    finish()
    HARNESS.usesWord = nil
    begin()
    check("Q6 and again while it did not read", HARNESS.spellCallsFor[8801] == 1 and first == "Ready" and ns.HealingPotions.Inspect().carried[8801],
        tostring(HARNESS.spellCallsFor[8801]))
    finish()
    HARNESS.bags[0].size = 130
    for slot = 4, 130 do
        HARNESS.item(0, slot, 9000 + slot, nil)
    end
    begin()
    check("Q6 no more than 128 answers are kept", ns.HealingPotions.Inspect().answers <= 128 and tools().Potion == "Ready",
        ns.HealingPotions.Inspect().answers)
    clean()
end

-- W: the watch ------------------------------------------------------------------------------------------------------------

local function theWatch()
    HARNESS.mob("nameplate1", { level = 54, power = 0 })
    HARNESS.mob("nameplate2", { level = 57, classification = "normal" })
    HARNESS.mob("nameplate3", { rankWord = "hidden", levelWord = "nothing", powerWord = "raise" })
    local unread = {}
    for _, name in ipairs({ "rankUnread", "levelUnread", "powerUnread" }) do
        unread[name] = counter("fightWatch", name)
    end
    begin()
    local first, second, third = mobOn("nameplate1").strength, mobOn("nameplate2").strength, mobOn("nameplate3").strength
    check("W1 a mob's rank, level and kind of power, as it joins", first.rank == "elite" and first.level == 54 and second.rank == "normal"
        and second.level == 57, first.level)
    check("W1 with mana it is a caster, and with another power not", first.caster == true and second.caster == false)
    looks(3)
    local each = true
    for name, before in pairs(unread) do
        each = each and counter("fightWatch", name) == before + 1
    end
    check("W1 what does not read is counted once", each and third.rank == nil and third.level == nil and third.caster == nil)
    local raw = HARNESS.units.nameplate3
    raw.rankWord, raw.levelWord, raw.powerWord = nil, nil, nil
    raw.level, raw.power = 55, 0
    looks()
    check("W1 and asked for again until it does", third.rank == "elite" and third.level == 55 and third.caster == true)
    raw.level = 20
    looks()
    check("W1 and no longer", third.level == 55, third.level)
    clean()
    HARNESS.mob("nameplate1", { level = 55, power = 0, pool = 0 })
    HARNESS.mob("nameplate2", { level = 55, power = 0, poolWord = "hidden" })
    HARNESS.mob("nameplate3", { level = 55, power = 1, poolWord = "hidden" })
    local unsized = counted("fightWatch", "poolUnread", function()
        begin()
        looks(3)
    end)
    check("W1 a mob of the mana kind that can have none is no caster", mobOn("nameplate1").strength.caster == false)
    check("W1 and when the client hides how much, the kind decides, counted once", mobOn("nameplate2").strength.caster == true
        and mobOn("nameplate3").strength.caster == false and unsized == 1, unsized)
    clean()

    pack(3)
    begin()
    check("W2 (three on the player)", near(fight().score, 3), fight().score)
    HARNESS.kill("nameplate3")
    looks()
    check("W2 one that dies is out of the score at the next look", near(fight().score, 2), fight().score)
    HARNESS.units.nameplate2.targetId = "stranger"
    looks()
    check("W2 and one that turns to somebody else", near(fight().score, 1), fight().score)
    clean()

    pack(3)
    HARNESS.selectedTarget = "nameplate1"
    begin()
    HARNESS.units.nameplate1.health = 0.1
    looks()
    check("W3 the target that the hammer can finish counts a quarter, and no other mob", near(fight().score, 2.25), fight().score)
    HARNESS.selectedTarget = "nameplate2"
    looks()
    check("W3 from then on, though the target changes", near(fight().score, 2.25), fight().score)
    clean()

    pack(1)
    begin()
    HARNESS.playerLevel = 56
    looks()
    check("W4 a level gained in the fight counts at once", near(fight().score, 0.9), fight().score)
    HARNESS.ownLevelWord = "hidden"
    local hidden = counted("fightWatch", "ownLevelUnread", looks)
    check("W4 and one that does not read takes the mob's for the player's, counted", near(fight().score, 1) and hidden == 1, fight().score)
    clean()

    HARNESS.potion(0, 1, POTION)
    begin()
    local function shown()
        return fight().bailout and "RUN" or tostring(fight().bars)
    end
    local seen = { shown() }
    for count = 1, 6 do
        pack(1, count)
        looks()
        seen[#seen + 1] = shown()
    end
    check("W5 none to six melee elites: none, 1, 2, 4, 5, 6 bars, and RUN", concat(seen, " ") == "0 1 2 4 5 6 RUN", concat(seen, " "))
    seen = {}
    seconds(3)
    for count = 6, 1, -1 do
        HARNESS.kill("nameplate" .. count)
        looks()
        seen[#seen + 1] = shown()
    end
    check("W5 and back as they die, RUN until the score is under six sevenths", concat(seen, " ") == "RUN 5 4 2 1 0", concat(seen, " "))
    clean()

    pack(1)
    begin()
    pack(4, 2)
    looks()
    check("W6 a pack of four that joins between two looks counts whole at the second", fight().attackersNow == 5 and near(fight().score, 5),
        fight().score)
    clean()

    pack(1)
    HARNESS.mob("nameplate2", { level = 55, targetId = "stranger" })
    HARNESS.selectedTarget = "nameplate2"
    begin()
    check("W7 the target is the fight's, whomever it fights", fight().target and fight().target.token == "nameplate2"
        and fight().target.plate == HARNESS.plates.nameplate2 and fight().target.key == HARNESS.guids.nameplate2 and fight().attackersNow == 1)
    local function without(change, back)
        change()
        looks()
        local none = fight().target == nil
        back()
        looks()
        return none and fight().target ~= nil
    end
    local unit = HARNESS.units.nameplate2
    check("W7 not a dead one", without(function() unit.dead = true end, function() unit.dead = nil end))
    check("W7 nor a friendly one", without(function() unit.canAttack = false end, function() unit.canAttack = true end))
    check("W7 nor one that is not fighting", without(function() unit.inCombat = false end, function() unit.inCombat = true end))
    check("W7 nor one without a plate, and that is no error", without(function() HARNESS.selectedTarget = "stranger" end,
        function() HARNESS.selectedTarget = "nameplate2" end) and counter("fightWatch", "sweepFaults") == 0)
    clean()

    HARNESS.cast(LAY)
    spend(LAY)
    begin()
    check("W8 a cast before the fight is noted", tools().LayOnHands == "Spent", tools().LayOnHands)
    clean()
    begin()
    HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast", LAY)
    HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast", SHIELD)
    HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", HARNESS.SECRET, "cast", SHIELD)
    spend(LAY)
    looks()
    check("W8 another unit's is not", tools().LayOnHands == "Ready" and tools().Shield == "Ready", tools().LayOnHands)
    hidden = counted("fightWatch", "castUnread", function() HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", HARNESS.SECRET) end)
    check("W8 a hidden one of the player's is counted", hidden == 1, hidden)
    clean()

    local walks = HARNESS.bagWalks
    HARNESS.now = HARNESS.now + 5
    local resting = HARNESS.bagWalks
    begin()
    check("W9 the potions are looked for as a fight opens, and only then", resting == walks and HARNESS.bagWalks == walks + 1, HARNESS.bagWalks - walks)
    clean()

    HARNESS.mob("nameplate1", { level = -1 })
    begin()
    check("W10 a mob whose level is hidden: every bar and RUN at once, and no score of its own", fight().beyond and fight().bars == 6
        and fight().bailout ~= nil and fight().score == 0, fight().score)
    pack(1, 2)
    looks()
    check("W10 the others' points are summed beside it", fight().beyond and near(fight().score, 1) and fight().bars == 6, fight().score)
    HARNESS.kill("nameplate1")
    seconds(3)
    check("W10 and without it the bars are theirs", not fight().beyond and fight().bars == 1 and fight().bailout == nil, fight().bars)
    clean()
    HARNESS.mob("nameplate1", { classification = "worldboss", level = 55 })
    begin()
    check("W10 a world boss as well", fight().beyond and fight().bailout ~= nil)
    clean()
end

-- G: the gauge ---------------------------------------------------------------------------------------------------------------

local function gauge()
    return ns.PostureGauge.Inspect()
end

-- How many of each column's bars are lit, ATK's then DEF's: "42". Of ATK and DEF alike they have to be the lowest.
local function drawn()
    local counts = {}
    for index, column in ipairs({ "ATK", "DEF" }) do
        local count = 0
        for place = 1, 6 do
            if lit(gauge().bars[column][place]) == 1 then
                count = count + 1
                if count ~= place then
                    return column .. " has a gap"
                end
            end
        end
        counts[index] = count
    end
    return concat(counts)
end

local function escapeText()
    return gauge().run.escape.text
end

local function runs()
    return gauge().run.frame.shown == true
end

local function playerHealth(health)
    HARNESS.units.player.health = health
    looks()
end

local function theGauge()
    local frame, face, run = gauge().frame, gauge().face, gauge().run
    local wrong = {}
    for index, column in ipairs({ "ATK", "DEF" }) do
        for place = 1, 6 do
            local bar = gauge().bars[column][place]
            local point = bar.points[1]
            if bar.width ~= 36 or bar.height ~= 7 or point[1] ~= "BOTTOMLEFT" or point[4] ~= 8 + (index - 1) * 44
                    or point[5] ~= 22 + (place - 1) * 9 or bar.owner ~= face then
                wrong[#wrong + 1] = column .. place
            end
        end
    end
    check("G1 two columns of six, ATK left, by the plan's measures", #wrong == 0 and frame.width == 96 and frame.height == 82, concat(wrong, " "))
    check("G1 no mouse in the gauge or under it", not frame.mouse and not face.mouse and not run.frame.mouse)

    HARNESS.potion(0, 1, POTION)
    begin()
    local seen = { drawn() }
    for count = 1, 5 do
        pack(1, count)
        looks()
        seen[#seen + 1] = drawn()
    end
    HARNESS.mob("nameplate6", { level = 55, classification = "minus" })
    check("G2 the fight's bars from none to six, ATK the rest, each from the bottom", concat(seen, " ") == "60 51 42 24 15 06", concat(seen, " "))
    clearPlates()
    pack(1)
    HARNESS.mob("nameplate2", { level = 57, classification = "elite" })
    looks()
    check("G2 three of each", drawn() == "33", drawn() .. " " .. fight().score)

    clearPlates()
    looks()
    seen = {}
    for _, health in ipairs({ 1, 0.801, 0.80, 0.651, 0.65, 0.501, 0.50, 0.351, 0.35, 0.201, 0.20, 0.01 }) do
        playerHealth(health)
        seen[#seen + 1] = drawn()
    end
    check("G3 health lights a bar at 80, 65, 50, 35 and 20 in a hundred, and not a thousandth above, and never the sixth",
        concat(seen, " ") == "60 60 51 51 42 42 33 33 24 24 15 15", concat(seen, " "))
    check("G3 by a health that stays hidden", HARNESS.isHidden(gauge().bars.DEF[1].alpha) and HARNESS.isHidden(gauge().bars.ATK[6].alpha))
    pack(1)
    HARNESS.mob("nameplate2", { level = 57, classification = "elite" })
    seen = {}
    for _, health in ipairs({ 1, 0.80, 0.50, 0.36, 0.35, 0.20, 0.01 }) do
        playerHealth(health)
        seen[#seen + 1] = drawn()
    end
    check("G3 over three of the fight's it is the larger of the two", concat(seen, " ") == "33 33 33 33 24 15 15", concat(seen, " "))
    check("G3 and brings no RUN", not runs() and fight().bailout == nil)
    clean()

    pack(1, 1, { level = 50, classification = "normal" })
    begin()
    check("G4 dim at six to none with mana enough", drawn() == "60" and near(face.alpha, 0.55), face.alpha)
    HARNESS.manaNow = 300
    looks()
    check("G4 not when low on mana, at six to none as well", drawn() == "60" and face.alpha == 1, drawn() .. " " .. face.alpha)
    clean()
    pack(1)
    begin()
    check("G4 nor at 5·1", drawn() == "51" and face.alpha == 1, face.alpha)
    clean()

    setSetting("appearance", "backgroundOpacity", 0.1)
    begin()
    local shown = counted(GAUGE, "runsShown", function()
        pack(5)
        looks(4)
    end)
    local fill, edge = run.frame.regions[2], run.frame.regions[1]
    local around = run.frame.allPoints and run.frame.allPoints.points
    check("G5 RUN over the gauge, three past it on every side", runs() and around and around[1][1] == "TOPLEFT" and around[1][4] == -3
        and around[1][5] == 3 and around[2][1] == "BOTTOMRIGHT" and around[2][4] == 3 and around[2][5] == -3 and around[1][2] == frame)
    check("G5 above the bars, whose frame is not so deep", run.frame.parent.parent == frame and face.parent == frame)
    check("G5 white, and red within five, solid at any opacity", near(edge.colorTexture[1], 1) and near(edge.colorTexture[3], 1)
        and near(fill.colorTexture[1], 230 / 255) and near(fill.colorTexture[2], 26 / 255) and fill.colorTexture[4] == 1 and fill.alpha == 1
        and fill.points[1][4] == 5 and frame.background.alpha == 0.1, fill.colorTexture[4])
    check("G5 its word white, and large", run.word.text == "RUN" and run.word.textColor[3] == 1 and run.large.scale == 1.4)
    check("G5 counted once while it stays", shown == 1, shown)
    setSetting("appearance", "backgroundOpacity", 0.9)
    clearPlates()
    seconds(3.25)
    check("G5 gone whole", not runs() and frame.shown)
    shown = counted(GAUGE, "runsShown", function()
        pack(5)
        looks(2)
    end)
    check("G5 and counted again when it comes back", runs() and shown == 1, shown)

    check("G6 the escape's name under it", escapeText() == "Divine Shield" and run.word.points[1][5] > 0, escapeText())
    HARNESS.cast(SHIELD)
    spend(SHIELD)
    looks()
    check("G6 another as tools go", escapeText() == "Blessing of Freedom", escapeText())
    spend(FREEDOM, STUN)
    looks(9)
    check("G6 and none: the word alone, in the middle", escapeText() == "" and run.word.points[1][5] == 0 and #run.word.points == 1, escapeText())
    clean()

    pack(1)
    begin()
    local same = fight()
    HARNESS.combat(false)
    check("G7 the gauge goes inside the event that ends the fight", not frame.shown)
    HARNESS.combat(true)
    looks()
    check("G7 and is back when the fight goes on within a look", frame.shown and fight() == same)
    HARNESS.playerInCombat = false
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, false)
    check("G7 and with the loading screen that a fight ended behind", not frame.shown)
    looks()
    clean()

    pack(6)
    begin()
    ns.Preview.SetEnabled(true)
    check("G8 the preview's three of each, without RUN, over a fight that has it", drawn() == "33" and not runs() and frame.mouse, drawn())
    looks()
    check("G8 and no look draws over it", drawn() == "33" and not runs(), drawn())
    ns.Preview.SetEnabled(false)
    looks()
    check("G8 and off again, the fight's", runs() and not frame.mouse)
    clean()

    pack(2)
    begin()
    playerHealth(0.3)
    check("G9 (lit by health)", drawn() == "24", drawn())
    HARNESS.drawRefused = true
    local mark = #HARNESS.chat
    local refused = counted(GAUGE, "drawsRefused", function() looks(2) end)
    check("G9 a refused draw: the fight's bars stand, the others as at full health, counted a look, said once", drawn() == "42" and refused == 2
        and occurrences(chatSince(mark), "the posture gauge by your health") == 1, drawn() .. " " .. refused)
    clean()

    pack(3)
    begin()
    check("G12 (no RUN)", not runs())
    setSetting(GAUGE, "fullLimit", 2)
    looks()
    check("G12 the slider brings RUN at the next look", runs() and near(fight().limit, 1.9), fight().limit)
    setSetting(GAUGE, "fullLimit", 12)
    seconds(3)
    check("G12 and takes it away", not runs())
    setSetting(GAUGE, "fullLimit", 5)
    clean()

    local own = 0
    for _, group in ipairs(HARNESS.animationGroups) do
        local owner = group.owner.owner or group.owner
        own = own + ((owner == frame or HARNESS.descendsFrom(owner, frame)) and 1 or 0)
    end
    check("G13 no animation group is the gauge's, and it makes no sound", own == 0 and #HARNESS.sounds == 0, own .. " " .. #HARNESS.sounds)
end

-- RUN to be looked at, and what may not take it away or strand the boxes.
local function theSample()
    local frame, button = gauge().frame, ns.FightLog.Inspect().button.frame
    local function everyCounter()
        local parts = {}
        for _, owner in ipairs({ GAUGE, "paladinKit", "fightWatch", "healingPotions", "restPlace" }) do
            for name, value in pairs(ns.Diagnostics.CountersFor(owner)) do
                parts[#parts + 1] = owner .. name .. value
            end
        end
        sort(parts)
        return concat(parts, " ")
    end
    spend(SHIELD)
    local before = everyCounter()
    check("G11 (the button at rest)", button.shown and not frame.shown)
    check("G11 RUN's sample shows, with the escape that is ready now", said("gauge run") == "" and frame.shown and runs()
        and escapeText() == "Blessing of Protection", escapeText())
    check("G11 and the boxes step aside", not button.shown)
    HARNESS.advance(4.9)
    check("G11 for five seconds", runs() and frame.shown)
    HARNESS.advance(0.2)
    check("G11 and no more, and they are back", not frame.shown and not runs() and button.shown)
    check("G11 no counter moves for it", everyCounter() == before)
    HARNESS.cooldowns = {}

    slash("gauge run")
    HARNESS.advance(4)
    slash("gauge run")
    HARNESS.advance(3)
    check("G11 asked for again, its five seconds start over", runs() and frame.shown)
    HARNESS.advance(2.2)
    check("G11 and then it goes", not frame.shown and button.shown)

    slash("gauge run")
    HARNESS.combat(true)
    check("G11 a fight ends it inside its event", not frame.shown and not runs())
    check("G11 and it is refused in one", has(said("gauge run"), "you are in a fight") and not runs())
    finish()
    check("G11 (the button is back)", button.shown)
    HARNESS.instance = true
    slash("gauge run")
    HARNESS.combat(true)
    check("G11 a fight in an instance too", not frame.shown and not button.shown)
    HARNESS.advance(6)
    check("G11 which keeps the place empty", not frame.shown and not button.shown)
    finish()
    HARNESS.instance = false

    slash("gauge run")
    ns.Preview.SetEnabled(true)
    check("G11 the preview takes the gauge over", drawn() == "33" and not runs() and frame.shown and not button.shown, drawn())
    HARNESS.advance(6)
    check("G11 and the sample's end does not take it back", frame.shown and not button.shown)
    check("G11 refused while it shows", has(said("gauge run"), "showing for adjusting") and not runs())
    ns.Preview.SetEnabled(false)
    check("G11 and the boxes are back after it", not frame.shown and button.shown)

    slash("gauge run")
    turn(GAUGE, false)
    check("G11 turned off, the gauge gives the place back", not frame.shown and button.shown)
    check("G11 and refuses", has(said("gauge run"), "the posture gauge is off") and not frame.shown)
    turn(GAUGE, true)
    HARNESS.advance(6)
    check("G11 and nothing of it is left", not frame.shown and button.shown)
    local after = C_Timer.After
    C_Timer.After = nil
    local refusal = said("gauge run")
    C_Timer.After = after
    check("G11 nor does it show where nothing would end it", has(refusal, "no timer to end it by") and not frame.shown and button.shown, refusal)
    clean()
end

-- M: the tags -------------------------------------------------------------------------------------------------------------------

local function marker(token)
    local held = ns.RunnerMarkers.Inspect().held[token]
    return held and held.marker
end

-- What shows over a plate: "LOW", "RUNNER", "EXECUTE", two of them, "dark", or nil without a marker.
local function tags(token)
    local mark = marker(token)
    if not mark then
        return nil
    end
    local parts = {}
    for _, tag in ipairs({ "low", "runner" }) do
        if lit(mark[tag]) == 1 then
            parts[#parts + 1] = mark[tag].word.text
        end
    end
    if mark.execute.shown then
        parts[#parts + 1] = mark.execute.word.text
    end
    return #parts > 0 and concat(parts, " ") or "dark"
end

local function playing()
    local count = 0
    for _, group in ipairs(HARNESS.animationGroups) do
        count = count + (group.playing and 1 or 0)
    end
    return count
end

local function theTags()
    HARNESS.mob("nameplate1", { health = 0.1 })
    HARNESS.mob("nameplate2", { health = 0.1, name = "Vilebranch Hideskinner", npcId = 2645 })
    begin()
    check("M1 (LOW on both)", tags("nameplate1") == "LOW" and tags("nameplate2") == "LOW", tags("nameplate1"))
    HARNESS.flee(SOUL_EATER)
    looks()
    check("M1 a runner says RUNNER", tags("nameplate1") == "RUNNER" and tags("nameplate2") == "LOW", tags("nameplate1"))
    clean()

    HARNESS.mob("nameplate1", { health = 0.24 })
    HARNESS.mob("nameplate2", { health = 0.1, name = "Vilebranch Hideskinner", npcId = 2645 })
    HARNESS.selectedTarget = "nameplate1"
    begin()
    check("M2 LOW on a target that the hammer cannot finish yet", tags("nameplate1") == "LOW", tags("nameplate1"))
    HARNESS.units.nameplate1.health = 0.2
    local times = counted(MARKERS, "executesShown", function() looks(3) end)
    check("M2 EXECUTE in its place while the hammer can be cast, on the target alone", tags("nameplate1") == "EXECUTE"
        and tags("nameplate2") == "LOW" and times == 1, tags("nameplate1") .. " " .. times)
    local execute = marker("nameplate1").execute
    check("M2 in the middle of the plate, 60 wide", #execute.points == 1 and execute.points[1][1] == "BOTTOM" and execute.points[1][4] == 0
        and execute.width == 60)
    spend(HAMMER)
    looks()
    check("M2 gone at the look at which it cannot, and LOW back", tags("nameplate1") == "LOW", tags("nameplate1"))
    HARNESS.cooldowns = {}
    times = counted(MARKERS, "executesShown", looks)
    check("M2 and counted again when it comes back", tags("nameplate1") == "EXECUTE" and times == 1, times)

    HARNESS.flee(SOUL_EATER)
    looks()
    local mark = marker("nameplate1")
    local runner, beside = mark.runner.points[1], mark.execute.points[1]
    check("M3 beside RUNNER, which stands left, two apart and centred as one", tags("nameplate1") == "RUNNER EXECUTE"
        and runner[4] == -31 and beside[4] == 27 and mark.runner.width == 52, format("%s %s", tostring(runner[4]), tostring(beside[4])))
    spend(HAMMER)
    looks()
    check("M3 and alone in the middle again", tags("nameplate1") == "RUNNER" and mark.runner.points[1][4] == 0 and #mark.runner.points == 1,
        mark.runner.points[1][4])
    clean()

    ns.FightStore.ForgetRunnerKinds()
    HARNESS.mob("nameplate1", copyWith(BEAST, { health = 0.1 }))
    HARNESS.mob("nameplate2", { health = 0.1, targetId = "stranger" })
    HARNESS.selectedTarget = "nameplate1"
    begin()
    check("M4 over a beast nobody saw run", tags("nameplate1") == "EXECUTE" and marker("nameplate2") == nil, tags("nameplate1"))
    HARNESS.selectedTarget = "nameplate2"
    looks()
    check("M4 over a mob on somebody else, and the last one's marker goes with it", tags("nameplate2") == "EXECUTE"
        and marker("nameplate1") == nil and ns.RunnerMarkers.Count() == 1, tags("nameplate2"))
    HARNESS.units.nameplate2.distance = 31
    looks()
    check("M4 out of the hammer's range its marker goes", marker("nameplate2") == nil and ns.RunnerMarkers.Count() == 0)
    HARNESS.units.nameplate2.distance = 3
    HARNESS.selectedTarget = nil
    looks()
    check("M5 no target: none", ns.RunnerMarkers.Count() == 0)
    HARNESS.selectedTarget = "stranger"
    looks()
    check("M5 nor for one without a plate, and that is no error", ns.RunnerMarkers.Count() == 0 and counter("fightWatch", "sweepFaults") == 0
        and featureState(MARKERS) == STATE.ENABLED)
    HARNESS.selectedTarget = "nameplate2"
    looks()
    HARNESS.fire("NAME_PLATE_UNIT_REMOVED", "nameplate2")
    check("M4 gone inside the event that takes its plate", marker("nameplate2") == nil and playing() == 0)
    clean()

    HARNESS.mob("nameplate1", { health = 0.1 })
    HARNESS.selectedTarget = "nameplate1"
    begin()
    execute = marker("nameplate1").execute
    local pulse = execute.pulse
    local plays = pulse.plays
    local fade = pulse.animations[1]
    check("M6 its background bounces between full and nothing while it shows", pulse.playing and pulse.looping == "BOUNCE"
        and pulse.owner == execute.fill and #pulse.animations == 1 and fade.kind == "Alpha" and fade.from == 1 and fade.to == 0
        and fade.seconds == 0.45)
    check("M6 the word and its base stand still", execute.word.alpha == 1 and execute.regions[1].alpha == 1 and execute.alpha == 1
        and execute.regions[1] ~= execute.fill and near(execute.word.textColor[1], 31 / 255))
    local held = ns.RunnerMarkers.Inspect().held.nameplate1
    looks(4)
    check("M6 begun once, and its marker kept, though the mob has one of its own right", pulse.plays == plays
        and ns.RunnerMarkers.Inspect().held.nameplate1 == held, pulse.plays - plays)
    HARNESS.units.nameplate1.health = 0.3
    looks()
    check("M6 and stopped after it", not pulse.playing and not execute.shown and playing() == 0)
    HARNESS.units.nameplate1.health = 0.1
    looks()
    finish()
    check("M6 and at the fight's end", playing() == 0 and ns.RunnerMarkers.Count() == 0)
    clean()
end

-- L: the log ------------------------------------------------------------------------------------------------------------------------

local function newest()
    return ns.FightStore.Fights()[1]
end

local function logView()
    return ns.FightLog.Inspect()
end

local EXPECTED_COLUMN = 9

local function expectedCell(row)
    return logView().window.lines[row][EXPECTED_COLUMN].text
end

local OLD_FIGHT = {
    at = 1, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    rows = { Pulled = 36, RunningPressed = 6 },
}
local NEW_FIGHT = {
    at = 2, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    score = 2.4, run = 0, bars = { 0, 40, 2, 0, 0, 0, 0 },
}

local function theLog()
    ns.FightStore.Clear()
    pack(3)
    begin()
    HARNESS.kill("nameplate3")
    seconds(6)
    pack(3, 4)
    seconds(4)
    HARNESS.kill("nameplate4")
    HARNESS.kill("nameplate5")
    HARNESS.kill("nameplate6")
    seconds(4)
    finish()
    local record = newest()
    local total = 0
    for _, spent in ipairs(record.bars) do
        total = total + spent
    end
    -- Two elites ask for two bars, and five of them, without a potion, for RUN: 3, then 2, then 5, then 2.
    check("L1 the highest score, of whatever look", near(record.score, 5), record.score)
    check("L1 the seconds of RUN", near(record.run, 4), record.run)
    check("L1 the seconds at each number of bars, which add up to the fight's to two looks", #record.bars == 7 and near(record.bars[3], 10)
        and near(record.bars[7], 4) and abs(total - record.seconds) <= 2 * LOOK, format("%s %s", tostring(record.bars[3]), total))
    check("L1 and no row, and no mark of a mob beyond every score", record.rows == nil and record.beyond == nil)
    clean()
    pack(3)
    begin()
    HARNESS.kill("nameplate3")
    HARNESS.kill("nameplate2")
    seconds(10)
    finish()
    check("L1 the opening look's score counts too", near(newest().score, 3), newest().score)
    clean()
    HARNESS.mob("nameplate1", { level = -1 })
    begin()
    seconds(10)
    finish()
    check("L1 a mob beyond every score is marked", newest().beyond == true and newest().score == 0 and near(newest().run, 10), newest().run)
    local texts = {}
    local function scan(value)
        for key, inner in pairs(value) do
            if type(inner) == "table" then
                scan(inner)
            elseif type(inner) == "string" then
                texts[#texts + 1] = tostring(key)
            end
        end
    end
    scan(PersonalAddonFights)
    check("L2 no text is saved", #texts == 0, concat(texts, " "))
    clean()

    ns.FightStore.Clear()
    for _, fightRecord in ipairs({ OLD_FIGHT, NEW_FIGHT, copyWith(NEW_FIGHT, { score = 6.14, run = 4 }),
            copyWith(NEW_FIGHT, { score = 1, run = 9, beyond = true }) }) do
        ns.FightStore.Add(fightRecord)
    end
    slash("fights")
    local window = logView().window
    -- Since Patch 09 the score is /pa fights last's alone, and its column says what the fight was expected to cost.
    check("L3 the score has no column any more", window.headings[EXPECTED_COLUMN].text == "Expected" and #window.headings == 10,
        window.headings[EXPECTED_COLUMN].text)
    check("L3 nobody asked what a fight of 1.23 would cost", expectedCell(3) == "\226\128\148" and expectedCell(2) == "\226\128\148"
        and expectedCell(1) == "\226\128\148", expectedCell(2))
    check("L3 nor one of 1.22", expectedCell(4) == "\226\128\148", expectedCell(4))
    local lefts, overlap = {}, false
    for index, text in ipairs(window.headings) do
        local left = text.points[1][4]
        overlap = overlap or (index > 1 and left < lefts[index - 1])
        lefts[index] = left + text.width
    end
    check("L3 in a window of 706, no column over another", window.frame.width == 706 and not overlap and lefts[#lefts] == 698, lefts[#lefts])
    slash("fights")

    local report = said("fights last")
    check("L4 last has the score, RUN and the bars", has(report, "score ?? at most, RUN for 9 s; DEF's bars: 1 for 0:40, 2 for 0:02"), report)
    ns.FightStore.Clear()
    ns.FightStore.Add(NEW_FIGHT)
    check("L4 and the number, when there is one", has(said("fights last"), "score 2.4 at most, RUN for 0 s"))
    ns.FightStore.Clear()
    ns.FightStore.Add(OLD_FIGHT)
    check("L4 and the rows of a fight of 1.22", has(said("fights last"), "rows: Pulled 0:36, RunningPressed 0:06"), said("fights last"))
    ns.FightStore.Clear()

    HARNESS.click(logView().button.click)
    check("L5 (open beside the button)", window.frame.shown and window.frame.points[1][2] == logView().button.frame)
    HARNESS.combat(true)
    check("L5 a fight closes the log beside the button, inside its event", not window.frame.shown and not logView().button.frame.shown)
    slash("fights")
    check("L5 by command in a fight it opens in the middle", window.frame.shown and window.frame.points[1][1] == "CENTER")
    finish()
    HARNESS.combat(true)
    check("L5 and there a fight leaves it", window.frame.shown)
    finish()
    slash("fights")
    HARNESS.click(logView().button.click)
    setSetting(LOG, "showFightButton", false)
    check("L5 the button's switch closes the one beside it", not window.frame.shown and not logView().button.frame.shown)
    setSetting(LOG, "showFightButton", true)
end

-- S: the store ------------------------------------------------------------------------------------------------------------------------

local function storeFrom(saved)
    PersonalAddonFights = saved
    local target = instance("Core/FightStore.lua")
    local outcome = target.FightStore.Bind()
    return target.FightStore, outcome
end

local function theStore()
    local store, outcome = storeFrom({ formatVersion = 1, fights = { OLD_FIGHT, NEW_FIGHT }, runnerKinds = { [3244] = true } })
    local fights = store.Fights()
    check("S1 a fight of 1.22 is there with its rows, and one of 1.23 with its bars", outcome == "Kept" and #fights == 2
        and fights[2].rows.Pulled == 36 and fights[2].bars == nil and fights[1].bars[2] == 40 and fights[1].score == 2.4 and fights[1].run == 0
        and store.IsRunnerKind(3244))
    local bars = NEW_FIGHT.bars
    local bad = {
        copyWith(NEW_FIGHT, { bars = { 0, 1, 2, 3, 4, 5 } }), copyWith(NEW_FIGHT, { bars = { 0, 1, 2, 3, 4, 5, 6, 7 } }),
        copyWith(NEW_FIGHT, { bars = { 0, 1, -2, 3, 4, 5, 6 } }), copyWith(NEW_FIGHT, { bars = { 0, 1, "2", 3, 4, 5, 6 } }),
        copyWith(NEW_FIGHT, { bars = { [0] = 0, 1, 2, 3, 4, 5, 6 } }), copyWith(NEW_FIGHT, { bars = { [1.5] = 0, 1, 2, 3, 4, 5, 6 } }),
        copyWith(NEW_FIGHT, { bars = "many" }), copyWith(NEW_FIGHT, { score = "high" }), copyWith(NEW_FIGHT, { score = huge }),
        copyWith(NEW_FIGHT, { run = -1 }), copyWith(NEW_FIGHT, { beyond = "yes" }),
    }
    local unscored, unrun, neither = copyWith(NEW_FIGHT), copyWith(NEW_FIGHT), copyWith(NEW_FIGHT)
    unscored.score, unrun.run, neither.bars = nil, nil, nil
    bad[#bad + 1], bad[#bad + 2], bad[#bad + 3] = unscored, unrun, neither
    local wanted = #bad
    bad[#bad + 1] = copyWith(NEW_FIGHT, { rows = { Pulled = 3 }, beyond = true })
    bad[#bad + 1] = copyWith(OLD_FIGHT, { score = 3, run = 2, beyond = true })
    local dropped = counted("fightStore", "malformed", function()
        store = storeFrom({ formatVersion = 1, fights = bad, runnerKinds = {} })
    end)
    fights = store.Fights()
    check("S2 bars that are not seven such numbers, a bad score, and a fight with part of its figures: dropped, counted", dropped == wanted
        and #fights == 2, dropped .. " of " .. wanted)
    check("S2 and what is left has one of two shapes", #fights == 2 and fights[2].bars ~= nil and fights[2].rows == nil and fights[2].beyond == true
        and fights[1].rows ~= nil and fights[1].score == nil and fights[1].run == nil and fights[1].beyond == nil)
    check("S2 its bars are a list of our own", fights[2] and fights[2].bars ~= bars and #fights[2].bars == 7)
    PersonalAddonFights = ns.FightStore.Inspect().store
end

-- R: the place ------------------------------------------------------------------------------------------------------------------------------

local function box()
    return ns.TrinketBox.Inspect()
end

local function trinket(itemId, name, facts)
    facts = copyWith({ name = name, icon = 130000 + itemId, quality = 2 }, facts)
    return HARNESS.addTrinket(itemId, facts)
end

-- One tick of the box at least.
local function tick()
    HARNESS.advance(0.25)
end

local function wearBoth()
    HARNESS.resetPhase29()
    trinket(ORB, "Orb of Testing", { use = "Speed" })
    trinket(CHARM, "Charm of Testing")
    trinket(IDOL, "Idol of Testing", { use = "Haste" })
    trinket(TOTEM, "Totem of Testing")
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    tick()
end

local function thePlace()
    wearBoth()
    local frame, trinkets, button = gauge().frame, box().box.frame, logView().button.frame
    local function who()
        return (frame.shown and "gauge " or "") .. (trinkets.shown and "trinkets " or "") .. (button.shown and "button" or "")
    end
    check("R1 out of combat the trinkets and the button", who() == "trinkets button", who())
    pack(1)
    HARNESS.combat(true)
    check("R1 neither from the moment a fight begins", who() == "", who())
    looks()
    check("R1 and then the gauge", who() == "gauge ", who())
    HARNESS.combat(false)
    check("R1 and both again at its end, never with the gauge", who() == "trinkets button", who())
    looks()
    HARNESS.instance = true
    begin()
    check("R1 in an instance nothing", who() == "", who())
    HARNESS.combat(false)
    check("R1 and both after it", who() == "trinkets button", who())
    looks()
    HARNESS.instance = false
    clean()

    setSetting(GAUGE, "offsetX", 200)
    setSetting(GAUGE, "offsetY", -60)
    local own, under = trinkets.points[1], button.points[1]
    check("R2 the box's top middle where the gauge's is", #trinkets.points == 1 and own[1] == "TOP" and own[2] == UIParent and own[3] == "CENTER"
        and own[4] == 200 and own[5] == -60 + 41 and trinkets.scale == 1, own[5])
    check("R2 and the button eight under it", #button.points == 1 and under[1] == "TOP" and under[2] == trinkets and under[3] == "BOTTOM"
        and under[4] == 0 and under[5] == -8, under[5])
    check("R2 both low, so that a window of the game's covers them", trinkets.strata == "LOW" and button.strata == "LOW")
    setSetting(GAUGE, "scale", 2)
    own, under = trinkets.points[1], button.points[1]
    check("R2 at twice the size as well", trinkets.scale == 2 and button.scale == 2 and own[4] * 2 == 200 and own[5] * 2 == -60 + 82
        and under[5] == -8 and frame.scale == 2 and frame.points[1][5] * 2 == -60, own[5])
    setSetting(GAUGE, "scale", 1)
    setSetting(GAUGE, "offsetX", 75)
    check("R3 a slider moves both at once while the gauge is on", trinkets.points[1][4] == 75 and button.points[1][2] == trinkets,
        trinkets.points[1][4])
    turn(GAUGE, false)
    setSetting(GAUGE, "offsetX", 33)
    tick()
    check("R3 and at the box's next look while it is off", trinkets.points[1][4] == 33 and who() == "trinkets button", trinkets.points[1][4])
    setSetting(GAUGE, "offsetX", 0)
    setSetting(GAUGE, "offsetY", -140)
    turn(GAUGE, true)
    local writes, prior = 0, trinkets.SetPoint
    rawset(trinkets, "SetPoint", function(...)
        writes = writes + 1
        return prior(...)
    end)
    HARNESS.advance(1)
    rawset(trinkets, "SetPoint", prior)
    check("R2 a box that stands as it should is not stood again", writes <= 1, writes)

    ns.Preview.SetEnabled(true)
    check("R4 the preview's gauge has the place alone", who() == "gauge ", who())
    HARNESS.advance(1)
    check("R4 and keeps it", who() == "gauge ", who())
    HARNESS.dragTo(frame, frame, 120, 30)
    ns.Preview.SetEnabled(false)
    check("R4 and gives it back where it was dragged to", who() == "trinkets button" and trinkets.points[1][4] == 120
        and trinkets.points[1][5] == 30 + 41, who())
    setSetting(GAUGE, "offsetX", 0)
    setSetting(GAUGE, "offsetY", -140)

    HARNESS.wear(TOP, nil)
    HARNESS.wear(BOTTOM, nil)
    tick()
    check("R7 without a trinket the button stands at the top", who() == "button" and button.points[1][2] == UIParent
        and button.points[1][5] == -140 + 41, who())
    wearBoth()
    turn(BOX, false)
    check("R7 and with the box off", who() == "button" and button.points[1][2] == UIParent, who())
    turn(LOG, false)
    check("R7 (the gauge alone still hears of fights)", ns.Dispatch.SubscriptionCount("restPlace") == 3, ns.Dispatch.SubscriptionCount("restPlace"))
    turn(GAUGE, false)
    check("R7 with none of the three there is nothing subscribed", ns.Dispatch.SubscriptionCount("restPlace") == 0
        and #ns.RestPlace.Inspect().members == 0, ns.Dispatch.SubscriptionCount("restPlace"))
    turn(LOG, true)
    turn(BOX, true)
    turn(GAUGE, true)
    check("R7 turned on in another order they stand as before", who() == "trinkets button" and trinkets.points[1][2] == UIParent
        and button.points[1][2] == trinkets, who())
    for _, featureId in ipairs({ BOX, LOG, GAUGE }) do
        turn(featureId, false)
    end
    HARNESS.combat(true)
    turn(BOX, true)
    turn(LOG, true)
    check("R7 turned on in a fight, with nobody there who knew of it, they wait for its end", who() == "", who())
    finish()
    check("R7 (and show then)", who() == "trinkets button", who())
    turn(GAUGE, true)

    HARNESS.combat(true)
    HARNESS.playerInCombat = false
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, false)
    check("R8 a fight that ended behind a loading screen gives the place back", who() == "trinkets button", who())
    looks()
    HARNESS.combat(true)
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, false)
    check("R8 and one that did not keeps it", who() == "", who())
    local affecting = UnitAffectingCombat
    UnitAffectingCombat = function() return HARNESS.SECRET end
    local unread = counted("restPlace", "combatUnread", function() HARNESS.fire("PLAYER_ENTERING_WORLD", false, false) end)
    UnitAffectingCombat = affecting
    check("R8 unread, it stays what it was, counted", who() == "" and unread == 1, who())
    finish()

    -- A box that raises takes itself away and no other.
    HARNESS.expectedFaults = { "the gauge's resting place", BOX }
    local read = ns.ItemTip.Hide
    ns.ItemTip.Hide = function() error("a box's own fault") end
    HARNESS.combat(true)
    ns.ItemTip.Hide = read
    check("R10 a box that raises as the fight begins faults itself, and the others go all the same", featureState(BOX) == STATE.FAULTED
        and featureState(LOG) == STATE.ENABLED and who() == "", who())
    finish()
    check("R10 and the button has the place to itself", who() == "button" and counter("restPlace", "eventFaults") == 0, who())
    turn(BOX, false)
    ns.ItemTip.Hide = function() error("a box's own fault") end
    turn(BOX, true)
    ns.ItemTip.Hide = read
    check("R10 one that raises as it joins is faulted, and not left on", featureState(BOX) == STATE.FAULTED and who() == "button"
        and #ns.RestPlace.Inspect().members == 2 and not box().ticking, tostring(ns.Registry.State(BOX)))
    turn(BOX, false)
    turn(BOX, true)
    check("R10 (and the box can be turned on again)", featureState(BOX) == STATE.ENABLED and who() == "trinkets button", who())

    HARNESS.setParty({ { name = "Anna", surname = "Partner", online = true } })
    HARNESS.fire("GROUP_ROSTER_UPDATE")
    ContainerFrameCombinedBags:Show()
    HARNESS.advance(1.3)
    local scan, share = ns.AuctionScan.Inspect().boxFrame, ns.QuestShare.Inspect().box.frame
    local function above()
        return scan.points[1][2]
    end
    check("R9 beside the bags the scan box hangs under the role switch, and the share box under it", above() == ns.EquippedSkills.Inspect().roleBox.frame
        and share.shown and share.points[1][2] == scan)
    slash("set equippedSkills roleChoice false")
    HARNESS.advance(1.1)
    check("R9 then under the skills window", above() == _G.PersonalAddonEquippedSkills)
    slash("off equippedSkills")
    HARNESS.advance(1.1)
    check("R9 then the Options button", above() == ns.SettingsWindow.LauncherFrame() and above() ~= nil)
    slash("set settingsWindow showLauncher false")
    HARNESS.advance(1.1)
    check("R9 and then the bag", above() == ContainerFrameCombinedBags and scan.points[1][1] == "TOPRIGHT")
    slash("set settingsWindow showLauncher true")
    slash("on equippedSkills")
    slash("set equippedSkills roleChoice true")
    ContainerFrameCombinedBags:Hide()
    HARNESS.setParty({})
    HARNESS.group = "Solo"
    HARNESS.fire("GROUP_ROSTER_UPDATE")
    HARNESS.advance(1.1)
    check("R9 and the trinkets do not mind the bags", who() == "trinkets button", who())
end

-- B: the trinket box ------------------------------------------------------------------------------------------------------------------------

local function theBox()
    wearBoth()
    local reads, item = 0, GetInventoryItemID
    GetInventoryItemID = function(...)
        reads = reads + 1
        return item(...)
    end
    HARNESS.now = ceil(HARNESS.now)
    for _ = 1, 20 do
        HARNESS.frame(0.05)
    end
    local atRest = reads
    HARNESS.combat(true)
    reads = 0
    HARNESS.advance(2)
    local inFight = reads
    GetInventoryItemID = item
    check("B1 five looks a second at rest", atRest == 10 or atRest == 8, atRest)
    check("B1 and no timer in a fight", inFight == 0 and not box().ticking, inFight)
    finish()
    check("B1 and again after it", box().ticking)

    local asked = HARNESS.slotItemCalls
    HARNESS.advance(1)
    check("B2 with a trinket worn the bags are not asked", HARNESS.slotItemCalls == asked, HARNESS.slotItemCalls - asked)
    HARNESS.carryTrinket(0, 1, IDOL)
    HARNESS.onFrame(box().box.frame)
    HARNESS.click(box().box.rows[1])
    asked = HARNESS.slotItemCalls
    HARNESS.advance(1)
    check("B2 while the list is open they are", box().listShown and HARNESS.slotItemCalls - asked >= 4, HARNESS.slotItemCalls - asked)

    HARNESS.combat(true)
    check("B3 a fight closes the list", not box().listShown and not box().list.frame.shown)
    HARNESS.combat(false)
    HARNESS.advance(1)
    check("B3 and it stays closed after", not box().listShown and not box().list.frame.shown and box().boxShown)
    asked = HARNESS.slotItemCalls
    HARNESS.advance(1)
    check("B2 closed again they are not", HARNESS.slotItemCalls == asked)

    HARNESS.wear(TOP, nil)
    HARNESS.wear(BOTTOM, nil)
    asked = HARNESS.slotItemCalls
    HARNESS.advance(1)
    check("B2 and with neither slot holding one they are, and the box is there for the one they hold", HARNESS.slotItemCalls - asked >= 4
        and box().boxShown, HARNESS.slotItemCalls - asked)
    HARNESS.carried = {}
    tick()
    local button = logView().button.frame
    check("B4 the last trinket gone: the button is at the top by the next look", not box().box.frame.shown and button.shown
        and button.points[1][2] == UIParent)
    wearBoth()
end

-- P: its tooltip ------------------------------------------------------------------------------------------------------------------------------

local GOLD, GREEN = { r = 1, g = 0.82, b = 0 }, { r = 0, g = 1, b = 0 }

local function tip()
    return ns.ItemTip.Inspect()
end

local function tipLines()
    local parts = {}
    for _, line in ipairs(tip().lines) do
        if line.left.shown then
            parts[#parts + 1] = line.left.text .. (line.right.shown and " = " .. line.right.text or "")
        end
    end
    return concat(parts, " | ")
end

-- The mouse onto a frame, and so onto what it stands in, or off everything; it has moved.
local function point(frame)
    HARNESS.onFrame(frame)
end

local function hover(frame)
    point(frame)
    tick()
end

local function theTip()
    wearBoth()
    point(nil)
    HARNESS.carryTrinket(0, 4, IDOL)
    HARNESS.carryTrinket(1, 2, TOTEM)
    HARNESS.tips = {
        [ORB] = {
            { leftText = "Orb of Testing", leftColor = GREEN },
            { leftText = "Trinket", leftColor = GOLD, rightText = "Unique", rightColor = GREEN },
            { leftText = " " }, { leftText = "" }, {},
            { leftText = "Cooldown remaining: 27 |4Sec:Sec;", leftColor = { r = HARNESS.SECRET, g = 0, b = 0 } },
        },
        [CHARM] = { { leftText = "Charm of Testing" } }, [IDOL] = { { leftText = "Idol of Testing" } },
        [TOTEM] = { { leftText = "Totem of Testing" } },
    }
    local rows, frame = box().box.rows, tip().frame
    check("P4 none while the mouse is elsewhere", not frame.shown)
    local shown = counted(BOX, "tipsShown", function() hover(rows[1]) end)
    check("P1 the client's lines in their order, both texts, without the blank ones, its codes as they came", frame.shown
        and tipLines() == "Orb of Testing | Trinket = Unique | Cooldown remaining: 27 |4Sec:Sec;" and shown == 1, tipLines())
    local lines = tip().lines
    check("P1 each in its colour, and white for one that does not read", lines[1].left.textColor[2] == 1 and lines[1].left.textColor[1] == 0
        and near(lines[2].left.textColor[2], 0.82) and lines[2].right.textColor[1] == 0 and lines[3].left.textColor[2] == 1)
    local rightWidth = lines[2].right:GetStringWidth()
    check("P1 a right text at the right end, and the left one in what it leaves", lines[2].right.points[1][1] == "TOPRIGHT"
        and lines[2].right.points[1][4] == -8 and lines[2].left.width == 244 - rightWidth - 12 and lines[1].left.width == 244
        and lines[2].left.points[1][5] == lines[2].right.points[1][5], lines[2].left.width)
    local height = 8
    for index = 1, 3 do
        height = height + lines[index].left:GetStringHeight() + 2
    end
    check("P1 as wide as the plan says, and as high as its lines", frame.width == 260 and frame.height == height - 2 + 8, frame.height)
    hover(rows[2])
    check("P2 the other slot's", tipLines() == "Charm of Testing" and not lines[2].left.shown, tipLines())
    HARNESS.click(rows[1])
    tick()
    local listed = box().list.rows
    hover(listed[1])
    check("P2 and each row's of the list", tipLines() == "Idol of Testing", tipLines())
    hover(listed[2])
    check("P2 by its own place in the bags", tipLines() == "Totem of Testing", tipLines())

    point(rows[1])
    HARNESS.now = ceil(HARNESS.now)
    tick()
    local reads = HARNESS.tipReads
    HARNESS.tips[ORB][1].leftText = "Orb, later"
    for _ = 1, 15 do
        HARNESS.frame(0.05)
    end
    check("P3 within the second it is not read again", HARNESS.tipReads == reads and has(tipLines(), "Orb of Testing"), HARNESS.tipReads - reads)
    HARNESS.advance(3)
    check("P3 and each second it is, with what changed", has(tipLines(), "Orb, later") and HARNESS.tipReads - reads >= 2 and HARNESS.tipReads - reads <= 4,
        HARNESS.tipReads - reads)

    HARNESS.wear(TOP, nil)
    local unread = counted(BOX, "tipUnread", function() hover(rows[1]) end)
    check("P4 none for an empty slot, and that is no unread one", not frame.shown and unread == 0, unread)
    HARNESS.wear(TOP, ORB)
    hover(rows[1])
    hover(nil)
    check("P4 nor off the rows", not frame.shown)
    hover(rows[1])
    check("P3 back on the same row within that second, it shows at the next look", frame.shown)
    HARNESS.combat(true)
    check("P4 nor once a fight takes the box", not frame.shown)
    HARNESS.combat(false)
    point(nil)
    tick()
    HARNESS.click(rows[1])
    tick()
    hover(listed[1])
    check("P4 (over the list)", frame.shown)
    HARNESS.click(rows[1])
    check("P4 nor once the list is closed", not box().listShown and not frame.shown)
    hover(rows[1])
    turn(BOX, false)
    check("P4 nor with the box off", not frame.shown)
    turn(BOX, true)
    HARNESS.covering = CreateFrame("Frame", nil, UIParent)
    hover(rows[2])
    check("P4 nor under a window that covers the box", not frame.shown)
    HARNESS.covering = nil
    hover(rows[2])
    check("P4 (and with it gone, again)", frame.shown)
    HARNESS.fociWord = "nothing"
    hover(rows[1])
    check("P4 a client that does not say what the mouse is on hides none", frame.shown and has(tipLines(), "Orb"))
    HARNESS.fociWord = nil

    HARNESS.now = ceil(HARNESS.now)
    hover(rows[1])
    HARNESS.advance(14.5)
    check("P5 a pointer that rests keeps it for 15 seconds", frame.shown)
    HARNESS.advance(0.8)
    check("P5 and no longer", not frame.shown)
    HARNESS.advance(5)
    check("P5 (gone for good)", not frame.shown)
    hover(rows[1])
    check("P5 back at the next look as it moves, over the same row", frame.shown)
    HARNESS.advance(3)
    check("P5 and it stays", frame.shown)
    HARNESS.pointerWord = "hidden"
    HARNESS.advance(20)
    check("P5 and one that does not read counts as moving", frame.shown)
    HARNESS.pointerWord = nil

    local good = HARNESS.tips[ORB]
    local function unreadWith(lines_)
        HARNESS.tips[ORB] = lines_
        hover(nil)
        local times = counted(BOX, "tipUnread", function()
            hover(rows[1])
            HARNESS.advance(3)
        end)
        local hidden = not frame.shown
        HARNESS.tips[ORB] = good
        HARNESS.advance(1.2)
        return hidden and frame.shown and times or -1
    end
    check("P6 lines that do not read: none, counted once for as long as it lasts, and back when they do", unreadWith("hidden") == 1)
    check("P6 nor a refusal, nor nothing", unreadWith("raise") == 1 and unreadWith(nil) == 1)
    check("P6 one text withheld, and there is none of it", unreadWith({ { leftText = "Orb" }, { leftText = HARNESS.SECRET } }) == 1)
    check("P6 a right one as well", unreadWith({ { leftText = "Orb", rightText = HARNESS.SECRET } }) == 1)
    check("P6 and nothing but blank lines is nothing", unreadWith({ { leftText = " " } }) == 1)

    local function side()
        local placed = frame.points[1]
        return placed[1] == "TOPLEFT" and placed[3] == "TOPRIGHT" and placed[4] == 8 and placed[2] == box().box.frame and "right of the box"
            or placed[1] == "TOPRIGHT" and placed[3] == "TOPLEFT" and placed[4] == -8 and (placed[2] == box().box.frame and "left of the box"
                or "left of the list") or placed[2] == box().list.frame and "right of the list" or "?"
    end
    hover(rows[2])
    check("P7 a slot's stands right of the box, top to top", side() == "right of the box" and frame.points[1][5] == 0 and frame.clamped
        and frame.strata == "TOOLTIP", side())
    -- The screen is 1920 wide, and the box 96: right of 960 + 644 + 48 there are 268.
    setSetting(GAUGE, "offsetX", 644)
    hover(rows[1])
    local fits = side()
    setSetting(GAUGE, "offsetX", 645)
    hover(rows[2])
    check("P7 left without the room", fits == "right of the box" and side() == "left of the box", fits .. ", " .. side())
    HARNESS.screenWidthWithheld = true
    unread = counted(BOX, "measureUnread", function() hover(rows[1]) end)
    HARNESS.screenWidthWithheld = false
    check("P7 right when the screen does not say how wide it is, counted", side() == "right of the box" and unread == 1, side())
    setSetting(GAUGE, "offsetX", 0)
    HARNESS.click(rows[1])
    tick()
    hover(listed[1])
    check("P7 a row's of the list stands left of it", side() == "left of the list", side())
    setSetting(GAUGE, "offsetX", -500)
    hover(listed[2])
    check("P7 or right without the room", side() == "right of the list", side())
    setSetting(GAUGE, "offsetX", 0)
    HARNESS.click(rows[1])

    local wrong = {}
    for _, part in ipairs({ frame, unpack(HARNESS.descendantsOf(frame)) }) do
        if part.mouse or next(part.scripts) then
            wrong[#wrong + 1] = tostring(part.name)
        end
    end
    check("P8 the window takes no mouse and has no script", #wrong == 0 and frame.parent == UIParent, concat(wrong, " "))
    check("P8 and the game's own tooltip is never called", (HARNESS.spies27.GameTooltip or 0) == 0, tostring(HARNESS.spies27.GameTooltip))

    local many = {}
    for index = 1, 35 do
        many[index] = { leftText = "line " .. index }
    end
    HARNESS.tips[CHARM] = many
    hover(rows[2])
    check("P9 thirty-five lines: thirty, and no error", has(tipLines(), "line 30") and not has(tipLines(), "line 31")
        and featureState(BOX) == STATE.ENABLED)
    HARNESS.measureWithheld = true
    HARNESS.tips[ORB] = { { leftText = ("long words "):rep(12) }, { leftText = "Trinket", rightText = "Unique" } }
    unread = counted(BOX, "measureUnread", function() hover(rows[1]) end)
    HARNESS.measureWithheld = false
    check("P9 and lines that are not measured are estimated, counted, and do not overlap", unread == 3
        and lines[2].left.points[1][5] == -(8 + 3 * 12 + 2) and lines[2].left.width < 244 - 12, lines[2].left.points[1][5])
    HARNESS.tips[ORB] = good
    hover(nil)
end

-- D: commands ------------------------------------------------------------------------------------------------------------------------------------

local OWNERS = { "fightWatch", "paladinKit", "healingPotions", GAUGE, MARKERS, LOG, "fightStore", "restPlace", BOX }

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

local function theCommands()
    local before = everyCounter()
    local report = said("gauge")
    check("D2 outside a fight", has(report, "fight: no fight") and has(report, "LayOnHands 10310 for 0") and has(report, "DivineShield 1020 for 99")
        and has(report, "potion counters: bagsUnread=") and has(report, "place counters: combatUnread=") and not has(report, "RAISED"), report)
    check("D5 no counter moves for it", everyCounter() == before)

    HARNESS.potion(0, 1, POTION)
    HARNESS.mob("nameplate1", { level = 54, power = 0 })
    HARNESS.mob("nameplate2", { level = -1, classification = "normal" })
    for index = 3, 10 do
        HARNESS.mob("nameplate" .. index, { level = 50, classification = "normal" })
    end
    begin()
    HARNESS.cast(SHIELD)
    spend(SHIELD)
    looks()
    before = everyCounter()
    local asked = HARNESS.hammerAsked
    report = said("gauge")
    -- A caster a level below: 0.9 by 1.5. Eight normal ones five below: 0.3 by 0.9 to the fifth each.
    check("D1 the score, the limit, the bars and RUN", has(report, "score 2.8 and one beyond any of 4.6: 6 of 6 bars, RUN"), report)
    check("D1 eight of ten mobs, the strongest first, and two more", has(report, "on you: normal ??, elite 54 caster, normal 50, normal 50, "
        .. "normal 50, normal 50, normal 50, normal 50, and 2 more"), report)
    check("D1 each part of the limit, Forbearance and the escape", has(report, "left: mana Enough, LayOnHands Ready, Shield Waiting, Potion Ready, "
        .. "Stun Ready, Forbearance 50 s, escape: Blessing of Freedom"), report)
    check("D5 no counter moves for it in a fight, and the client is not asked", everyCounter() == before and HARNESS.hammerAsked == asked)
    clean()
    begin()
    check("D1 with nobody on you", has(said("gauge"), "on you: none"))
    clean()

    check("D3 run shows the sample", said("gauge run") == "" and runs())
    HARNESS.advance(6)
    check("D3 another word gets the usage", has(said("gauge walk"), "/pa gauge [run]"))
    check("D4 the help has it", has(said("help"), "/pa gauge [run]"))
    report = said("trinkets")
    check("D2 /pa trinkets says shown at rest", has(report, "trinket box: shown") and has(report, "tipsShown="), report)
end

-- X -----------------------------------------------------------------------------------------------------------------------------------------------------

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

-- The files of the addon are compiled before this one runs.
local forbiddenBefore = HARNESS.forbidden

local function never()
    check("X1 nothing forbidden was called", HARNESS.forbidden == forbiddenBefore and HARNESS.cvarWrites == 0,
        concat(HARNESS.forbiddenNames, " ", forbiddenBefore + 1))
    pack(2)
    begin()
    seconds(11)
    finish()
    HARNESS.advance(10)
    clean()
    local counters = {}
    for _, owner in ipairs(OWNERS) do
        counters[owner] = ns.Diagnostics.CountersFor(owner)
    end
    check("X2 nothing hidden is saved or counted", #PersonalAddonFights.fights == 1 and not hiddenIn(PersonalAddonFights, {})
        and not hiddenIn(counters, {}), #PersonalAddonFights.fights)
    check("X3 no fight made a frame, and none an animation group", HARNESS.framesCreatedInCombat == framesAtStart
        and #HARNESS.animationGroups == groupsAtStart, HARNESS.framesCreatedInCombat - framesAtStart)
    local wrong = {}
    for _, root in ipairs({ box().box.frame, box().list.frame, logView().button.frame, logView().window.frame, tip().frame, gauge().frame }) do
        for _, part in ipairs({ root, unpack(HARNESS.descendantsOf(root)) }) do
            if part.scripts.OnEnter or part.scripts.OnLeave then
                wrong[#wrong + 1] = tostring(part.name)
            end
        end
    end
    check("X4 no enter or leave script under any of them", #wrong == 0, concat(wrong, " "))
end

-- The sessions ----------------------------------------------------------------------------------------------------------------------------------------

local function mainSession()
    HARNESS.paladin()
    HARNESS.cvarWrites = 0
    emptyBags()
    login()
    check("the four features are on", featureState(GAUGE) == STATE.ENABLED and featureState(MARKERS) == STATE.ENABLED
        and featureState(LOG) == STATE.ENABLED and featureState(BOX) == STATE.ENABLED, select(2, ns.Registry.State(GAUGE)))
    framesAtStart, groupsAtStart = HARNESS.framesCreatedInCombat, #HARNESS.animationGroups
    -- The consumable macros ask for items' data and for their Use as well, which Q5 and Q6 count.
    turn("consumableMacros", false)
    theScore()
    theTools()
    thePotions()
    theWatch()
    theGauge()
    theSample()
    theTags()
    theLog()
    theStore()
    thePlace()
    theBox()
    theTip()
    theCommands()
    never()
end

local function reloadSession()
    HARNESS.paladin()
    HARNESS.playerInCombat = true
    HARNESS.addTrinket(ORB, { name = "Orb of Testing", icon = 1, quality = 2 })
    HARNESS.wear(TOP, ORB)
    pack(1)
    HARNESS.fire("ADDON_LOADED", "PersonalAddon")
    HARNESS.fire("PLAYER_LOGIN")
    check("R5 after a /reload in a fight neither box is there, not for a moment", not box().box.frame.shown and not logView().button.frame.shown)
    HARNESS.fire("PLAYER_ENTERING_WORLD", false, true)
    HARNESS.frame()
    check("R5 nor once the world is there", not box().box.frame.shown and not logView().button.frame.shown)
    looks()
    check("R5 and the gauge is at the next look", gauge().frame.shown and drawn() == "51", drawn())
    seconds(3)
    HARNESS.combat(false)
    check("R5 and the boxes come as it ends", box().box.frame.shown and logView().button.frame.shown and not gauge().frame.shown)
end

local function otherSession()
    HARNESS.addTrinket(ORB, { name = "Orb of Testing", icon = 1, quality = 2 })
    HARNESS.wear(TOP, ORB)
    HARNESS.tips[ORB] = { { leftText = "Orb of Testing" } }
    login()
    check("O1 another class has the trinket box, at the same place", featureState(BOX) == STATE.ENABLED and box().box.frame.shown
        and box().box.frame.points[1][5] == -140 + 41 and featureState(GAUGE) == STATE.UNAVAILABLE)
    hover(box().box.rows[1])
    check("O1 and its tooltip", tip().frame.shown and tipLines() == "Orb of Testing", tipLines())
    check("O1 and no button", logView().button == nil and featureState(LOG) == STATE.UNAVAILABLE)
    HARNESS.mob("nameplate1", { health = 0.1 })
    HARNESS.selectedTarget = "nameplate1"
    begin()
    check("O1 the box goes in its fights too", not box().box.frame.shown)
    check("M8 no EXECUTE for another class, and the hammer is not asked", tags("nameplate1") == "LOW" and HARNESS.hammerAsked == 0, tags("nameplate1"))
    check("O1 and its kit counts nothing", counter("paladinKit", "toolUnread") == 0 and counter("paladinKit", "executeUnread") == 0
        and counter(BOX, "tipUnread") == 0)
    HARNESS.combat(false)
    check("O1 and comes back after them", box().box.frame.shown)
    check("O1 the command says why there is no gauge", has(said("gauge run"), "the posture gauge is off"))
end

local function noApiSession()
    HARNESS.paladin()
    local curves, groups = C_CurveUtil, HARNESS.withoutAnimations
    C_CurveUtil, C_TooltipInfo.GetInventoryItem, C_TooltipInfo.GetBagItem, C_Spell.GetItemCooldown = nil, nil, nil, nil
    HARNESS.powerWord = "raise"
    HARNESS.addTrinket(ORB, { name = "Orb of Testing", icon = 1, quality = 2 })
    HARNESS.wear(TOP, ORB)
    HARNESS.potion(0, 1, POTION)
    login()
    local _, reason = ns.Registry.State(MARKERS)
    check("O2 without curves the tags are unavailable, EXECUTE among them", featureState(MARKERS) == STATE.UNAVAILABLE
        and reason == "this client cannot draw from a mob's health", reason)
    pack(2)
    HARNESS.units.player.health = 0.1
    local mark = #HARNESS.chat
    begin()
    looks(2)
    check("G10 and the gauge runs, its bars by the fight alone, counted, said once", featureState(GAUGE) == STATE.ENABLED and drawn() == "42"
        and counter(GAUGE, "drawsRefused") == 3 and occurrences(chatSince(mark), "the posture gauge by your health") == 1, drawn())
    check("O2 a mob that will not say its kind of power is no caster, and ends no look", near(fight().score, 2) and counter("fightWatch", "powerUnread") == 2
        and counter("fightWatch", "sweepFaults") == 0, fight().score)
    check("O2 a potion that cannot be asked counts as ready", tools().Potion == "Unread" and near(fight().limit, 5), tools().Potion)
    finish()
    hover(box().box.rows[1])
    check("O2 without the client's lines there is no tooltip, and no error", not tip().frame.shown and counter(BOX, "tipUnread") == 1
        and featureState(BOX) == STATE.ENABLED, counter(BOX, "tipUnread"))

    -- Another client: with curves, and without animation groups.
    clearPlates()
    C_CurveUtil, HARNESS.withoutAnimations = curves, true
    HARNESS.units.player.health = nil
    loadUI()
    login()
    check("M7 without animation groups the tags are made", featureState(MARKERS) == STATE.ENABLED, select(2, ns.Registry.State(MARKERS)))
    HARNESS.mob("nameplate1", { health = 0.1 })
    HARNESS.selectedTarget = "nameplate1"
    begin()
    local execute = marker("nameplate1") and marker("nameplate1").execute
    check("M7 and EXECUTE shows, its background still", tags("nameplate1") == "EXECUTE" and execute.pulse == nil and execute.fill.alpha == 1
        and featureState(MARKERS) == STATE.ENABLED, tags("nameplate1"))
    HARNESS.withoutAnimations = groups
end

local function upgradeSession()
    HARNESS.paladin()
    PersonalAddonDB = { schemaVersion = 1, features = {
        postureGauge = { enabled = true, settings = { scale = 1.5, offsetX = 1087, offsetY = -140 } },
        fightLog = { enabled = true, settings = { showFightButton = true } },
        trinketBox = { enabled = true, settings = {} },
    } }
    PersonalAddonFights = { formatVersion = 1, runnerKinds = { [3244] = true }, fights = { copyWith(OLD_FIGHT), copyWith(OLD_FIGHT, { at = 9, taken = 5 }) } }
    HARNESS.addTrinket(ORB, { name = "Orb of Testing", icon = 1, quality = 2 })
    HARNESS.wear(TOP, ORB)
    login()
    local settings = gauge().settings
    check("O3 over 1.22 the gauge's place and size stay, and the limit is five", settings.scale == 1.5 and settings.offsetX == 1087
        and settings.offsetY == -140 and ns.ConfigStore.Get(GAUGE, "fullLimit") == 5, ns.ConfigStore.Get(GAUGE, "fullLimit"))
    local own = box().box.frame.points[1]
    check("O3 and the boxes stand there", box().box.frame.scale == 1.5 and near(own[4] * 1.5, 1087) and near(own[5] * 1.5, -140 + 41 * 1.5), own[4])
    check("O3 the fights are there, and the kinds that run", #ns.FightStore.Fights() == 2 and ns.FightStore.Fights()[1].at == 9
        and ns.FightStore.Fights()[1].rows.Pulled == 36 and ns.FightStore.IsRunnerKind(3244), #ns.FightStore.Fights())
    pack(1)
    begin()
    seconds(10)
    finish()
    check("O3 and a new one beside them", #ns.FightStore.Fights() == 3 and newest().bars ~= nil and newest().rows == nil)
end

local function refusedSession()
    HARNESS.expectedFaults = { "threatPanel", "fiveSecondRule", "damageBreakdown", "upkeep" }
    HARNESS.paladin()
    HARNESS.refusedEvents.PLAYER_REGEN_ENABLED = true
    HARNESS.addTrinket(ORB, { name = "Orb of Testing", icon = 1, quality = 2 })
    HARNESS.wear(TOP, ORB)
    login()
    local standing, reason = ns.Registry.State(BOX)
    check("R6 a client that does not say when a fight ends: the box is unavailable, with the reason", standing == STATE.UNAVAILABLE
        and reason == "this client does not say when a fight begins or ends", reason)
    check("R6 and nothing is subscribed or shown", ns.Dispatch.SubscriptionCount("restPlace") == 0 and #ns.RestPlace.Inspect().members == 0
        and not box().box.frame.shown and not box().ticking, ns.Dispatch.SubscriptionCount("restPlace"))
    check("R6 said once", occurrences(chatSince(0), "the trinket box is off: this client does not say when a fight begins or ends") == 1)
end

local SESSIONS = {
    ["phase33"] = mainSession,
    ["phase33-reload"] = reloadSession,
    ["phase33-other"] = otherSession,
    ["phase33-noapi"] = noApiSession,
    ["phase33-upgrade"] = upgradeSession,
    ["phase33-refused"] = refusedSession,
}

-- The body runs under xpcall, so a breakage that raises still reports the checks before it, and says where.
local bodyOk, bodyError = xpcall(SESSIONS[SESSION], debug.traceback)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ---------------------------------------------------------------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(line)
    for _, needle in ipairs(HARNESS.expectedFaults) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for _, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(line) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
