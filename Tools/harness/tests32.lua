-- Phase 32 offline checks (Architecture/20270101-Phase32.md section 16.1). Sessions: "phase32", a paladin; "-reload", a
-- UI load in the middle of a fight; "-badsaved", an unreadable store; "-other", a warlock on a German client, and then on
-- an English one; "-noapi", a client without curves, the damage meter and the spellbook's functions; "-refused", one that
-- will not deliver PLAYER_REGEN_ENABLED. Groups: C cast costs, S the store, K the paladin's kit, W the watch, P the pips,
-- R the recorded fights, G the gauge, M the markers, L the log, B its window and button, D commands, O other clients, X
-- never, H the harness's own hidden numbers, V the version.

local SESSION = HARNESS_SESSION
local ns = HARNESS_NS
local format, concat = string.format, table.concat
local abs, ceil = math.abs, math.ceil
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local STATE = ns.FEATURE_STATE
local GAUGE, MARKERS, LOG = "postureGauge", "runnerMarkers", "fightLog"
-- A look of the watch's. The plan's own numbers stand in the checks, so that a constant changed by mistake fails here.
local LOOK = 0.25
local HEAL, SHOCK, STUN, EXECUTE, JUDGEMENT, CONSECRATION = 10329, 20929, 10308, 24274, 20271, 20923
local SOUL_EATER = "Vilebranch Soul Eater"
local BEAST = { name = "Greater Plainstrider", creatureType = "Beast", npcId = 3244 }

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
        ns.Registry.SetEnabled(featureId, false)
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

-- The pips the watch asks for, as "105".
local function cell()
    local share = fight() and fight().share
    return share and format("%d%d%d", share.sys, share.eng, share.wep) or "-"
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

-- Out of any fight, with every knob back.
local function clean()
    if HARNESS.playerInCombat or ns.FightWatch.Inspect().ticking then
        finish()
    end
    clearPlates()
    HARNESS.manaNow, HARNESS.cooldowns, HARNESS.spellRange = 2582, {}, {}
    HARNESS.itemsLoaded, HARNESS.usable, HARNESS.bookHidden = true, nil, nil
    HARNESS.instance, HARNESS.drawRefused, HARNESS.playerDead, HARNESS.taken = false, false, false, nil
end

local function mobOn(token)
    return fight().mobs[HARNESS.guids[token]]
end

local function lit(region)
    return HARNESS.revealed(region.alpha)
end

-- How many frames had been made in a fight before the checks began.
local framesAtStart = 0

-- A follower of the checks' own.
local spy = { looks = 0, ended = {}, gone = {} }
local function followFights()
    ns.FightWatch.Follow("spy", {
        swept = function()
            spy.looks = spy.looks + 1
        end,
        ended = function(over)
            spy.ended[#spy.ended + 1] = over
        end,
        plateGone = function(token)
            spy.gone[#spy.gone + 1] = token
        end,
    })
end

local function lastEnded()
    return spy.ended[#spy.ended]
end

-- C: cast costs -----------------------------------------------------------------------------------------------------

local function castCosts()
    local PRICE, REASON = ns.CastCost.PRICE, ns.CastCost.REASON
    local function priced(entries)
        HARNESS.spellCosts[900001] = entries
        return ns.CastCost.Price(900001)
    end
    local function entry(changes)
        return { copyWith({ type = 0, cost = 0, costPerSec = 0, requiredAuraID = 0 }, changes) }
    end
    local price, amount = priced(entry({ cost = 580 }))
    check("C1 an amount, and how much", price == PRICE.COSTS_MANA and amount == 580, amount)
    price, amount = priced(entry({ cost = 580 })[1])
    check("C1 one entry without a list", price == PRICE.COSTS_MANA and amount == 580, amount)
    check("C2 nothing at all is free", priced(nil) == PRICE.FREE)
    check("C2 a rage cost is free", priced(entry({ type = 1, cost = 20 })) == PRICE.FREE)
    check("C2 a mana cost of 0 is free", priced(entry()) == PRICE.FREE)
    price, amount = priced(entry({ costPerSec = 12 }))
    check("C3 a cost per second alone costs mana, and no amount is known", price == PRICE.COSTS_MANA and amount == 0, amount)
    local function unknown(wanted, ...)
        local kind, reason = ...
        return kind == PRICE.UNKNOWN and reason == wanted
    end
    check("C4 hidden", unknown(REASON.WITHHELD, priced(HARNESS.SECRET)))
    check("C4 refused", unknown(REASON.CALL_FAILED, priced("raise")))
    check("C4 an entry that does not read", unknown(REASON.ENTRY_UNREADABLE, priced(entry({ cost = HARNESS.SECRET }))))
    HARNESS.spellCosts[900001] = nil
    local lookup = C_Spell.GetSpellPowerCost
    C_Spell.GetSpellPowerCost = nil
    check("C4 no such call", unknown(REASON.API_MISSING, ns.CastCost.Price(900001)))
    C_Spell.GetSpellPowerCost = lookup
end

-- S: the store --------------------------------------------------------------------------------------------------------

local SAVED_FIGHT = {
    at = 1, seconds = 42, most = 1, adds = 0, runners = 0, gotAway = 0, offence = 0, heals = 0, hammers = 0, low = 0,
    rows = { Pulled = 42 },
}

-- A store of its own over a saved table, and how it bound.
local function storeFrom(saved)
    PersonalAddonFights = saved
    local target = instance("Core/FightStore.lua")
    local outcome = target.FightStore.Bind()
    return target.FightStore, outcome
end

local function savedWith(fights, kinds)
    return { formatVersion = 1, fights = fights, runnerKinds = kinds or {} }
end

local function theStore()
    local mark = #HARNESS.chat
    local store, outcome = storeFrom(nil)
    check("S1 a fresh store, silently", outcome == "Fresh" and #store.Fights() == 0 and chatSince(mark) == ""
        and PersonalAddonFights == store.Inspect().store, outcome)

    for index = 1, 51 do
        store.Add(copyWith(SAVED_FIGHT, { at = index }))
    end
    local fights = store.Fights()
    check("S2 fifty fights, newest first, and the first gone", #fights == 50 and fights[1].at == 51 and fights[50].at == 2, #fights)

    local short = copyWith(SAVED_FIGHT)
    short.low = nil
    local malformed = {
        short, "no fight", copyWith(SAVED_FIGHT, { heals = -1 }), copyWith(SAVED_FIGHT, { seconds = math.huge }),
        copyWith(SAVED_FIGHT, { seconds = 0 / 0 }), copyWith(SAVED_FIGHT, { most = "1" }),
        copyWith(SAVED_FIGHT, { rows = { Pulled = "x" } }), copyWith(SAVED_FIGHT, { rows = { Pulled = -1 } }),
        copyWith(SAVED_FIGHT, { rows = { Elsewhere = 3 } }), copyWith(SAVED_FIGHT, { rows = 3 }),
        copyWith(SAVED_FIGHT, { taken = -1 }), copyWith(SAVED_FIGHT, { taken = "much" }), copyWith(SAVED_FIGHT, { died = "yes" }),
    }
    local bad = #malformed
    malformed[#malformed + 1] = copyWith(SAVED_FIGHT, { at = 7, note = "somebody", taken = 7, died = true })
    malformed[#malformed + 1] = copyWith(SAVED_FIGHT, { at = 8 })
    local dropped = counted("fightStore", "malformed", function()
        store, outcome = storeFrom(savedWith(malformed))
    end)
    fights = store.Fights()
    check("S3 what cannot be trusted is dropped, and counted", outcome == "Kept" and dropped == bad and #fights == 2, dropped)
    check("S3 the rest stands, with its own fields and no other", #fights == 2 and fights[1].at == 8 and fights[1].taken == nil
        and fights[2].taken == 7 and fights[2].died == true and fights[2].note == nil and fights[2].rows.Pulled == 42)
    check("S3 and no read counts it again", counted("fightStore", "malformed", function() store.Fights() end) == 0)
    local sixty = {}
    for index = 1, 60 do
        sixty[index] = copyWith(SAVED_FIGHT, { at = index })
    end
    fights = storeFrom(savedWith(sixty)).Fights()
    check("S3 of sixty the newest fifty", #fights == 50 and fights[1].at == 60 and fights[50].at == 11, #fights)

    store = storeFrom(savedWith({ copyWith(SAVED_FIGHT), copyWith(SAVED_FIGHT) }, { [3244] = true }))
    check("S4 clear forgets the fights and not the kinds", store.Clear() == 2 and #store.Fights() == 0 and store.IsRunnerKind(3244))
    store.Add(copyWith(SAVED_FIGHT))
    check("S4 forget forgets the kinds and not the fights", store.ForgetRunnerKinds() == 1 and not store.IsRunnerKind(3244)
        and #store.Fights() == 1 and store.RunnerKindCount() == 0)

    store = storeFrom(nil)
    for id = 1, 200 do
        store.LearnRunnerKind(id)
    end
    local full
    local times = counted("fightStore", "kindsFull", function() full = store.LearnRunnerKind(201) end)
    check("S5 the 201st kind is Full, and counted", full == "Full" and times == 1 and not store.IsRunnerKind(201), full)
    check("S5 a known one is Known, and one more was Learned", store.LearnRunnerKind(7) == "Known" and store.RunnerKindCount() == 200
        and not store.IsRunnerKind(nil))

    store = storeFrom(savedWith({}, { [3244] = true, x = true, [7] = 1, [2.5] = true, [-4] = true, [0] = true }))
    check("S7 a kind that is no whole number from 1, or not true, is dropped", store.IsRunnerKind(3244) and not store.IsRunnerKind("x")
        and not store.IsRunnerKind(7) and not store.IsRunnerKind(2.5) and not store.IsRunnerKind(-4) and not store.IsRunnerKind(0)
        and store.RunnerKindCount() == 1, store.RunnerKindCount())
    local kinds = {}
    for id = 1, 260 do
        kinds[id] = true
    end
    store = storeFrom(savedWith({}, kinds))
    check("S7 of 260 the lowest 200", store.RunnerKindCount() == 200 and store.IsRunnerKind(200) and not store.IsRunnerKind(201))

    store = storeFrom(nil)
    store.Add(copyWith(SAVED_FIGHT, { at = 99 }))
    store.LearnRunnerKind(3244)
    store = storeFrom(PersonalAddonFights)
    check("S8 loaded again, the fights and the kinds are there", #store.Fights() == 1 and store.Fights()[1].at == 99
        and store.IsRunnerKind(3244))
    PersonalAddonFights = ns.FightStore.Inspect().store
end

-- K: the paladin's kit ------------------------------------------------------------------------------------------------

local function kit()
    return ns.PaladinKit.Inspect()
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

local function theKit()
    local MANA, ANSWER = ns.PaladinKit.MANA, ns.PaladinKit.ANSWER
    local costliest = kit().costliest
    check("K1 the costliest rank of each, whatever the book's order", costliest.HolyLight == HEAL and costliest.FlashOfLight == 19942
        and costliest.HolyShock == SHOCK and costliest.HammerOfJustice == STUN and costliest.HammerOfWrath == EXECUTE
        and costliest.Judgement == JUDGEMENT, costliest.HolyLight)
    withBook(function()
        HARNESS.learn(99001, "Holy Light", 900, 40, { itemType = Enum.SpellBookItemType.FutureSpell })
        HARNESS.learn(99002, "Holy Light", 900, 40, { isPassive = true })
        HARNESS.learn(99003, "Holy Light", 900, 40, { isOffSpec = true })
    end, function()
        check("K1 never one not learned yet, a passive one or another specialization's", kit().costliest.HolyLight == HEAL,
            kit().costliest.HolyLight)
        check("K11 nor is its cast a heal", ns.PaladinKit.UseOf(99001, false) == "Offence")
    end)
    withBook(function()
        HARNESS.learn(99010, "Holy Light", 700, 40)
    end, function()
        check("K3 a dearer rank learned later takes its place", kit().costliest.HolyLight == 99010 and kit().cost.HolyLight == 700,
            kit().costliest.HolyLight)
    end)

    HARNESS.fire("SPELLS_CHANGED")
    HARNESS.bookHidden = true
    local unread = counted("paladinKit", "bookUnread", begin)
    local reads = HARNESS.bookReads
    looks(4)
    check("K4 a book that does not read in a fight leaves the kit as it was, counted", unread == 1 and kit().stale
        and kit().costliest.HolyLight == HEAL and HARNESS.bookReads == reads, unread)
    HARNESS.bookHidden = nil
    finish()
    check("K4 and is read as the fight ends", not kit().stale and HARNESS.bookReads == reads + 1)
    clean()

    HARNESS.manaNow = 579
    begin()
    check("K5 low at the first look without the heal's mana", fight().mana == MANA.LOW, fight().mana)
    HARNESS.manaNow = 580
    looks(32)
    check("K5 with it again, still low at 7.75 seconds", fight().mana == MANA.LOW, fight().mana)
    looks()
    check("K5 and not at 8", fight().mana == MANA.ENOUGH, fight().mana)
    HARNESS.manaNow = 100
    looks()
    HARNESS.manaNow = 2000
    looks(20)
    HARNESS.manaNow = 100
    looks()
    HARNESS.manaNow = 2000
    looks(32)
    check("K5 short again in between starts the 8 over", fight().mana == MANA.LOW, fight().mana)
    looks()
    check("K5 and then they pass", fight().mana == MANA.ENOUGH, fight().mana)
    HARNESS.manaNow = 100
    looks()
    finish()
    HARNESS.manaNow = 2000
    begin()
    check("K6 a new fight begins with enough", fight().mana == MANA.ENOUGH, fight().mana)

    HARNESS.usable = "hidden"
    local hidden = counted("paladinKit", "manaUnread", looks)
    check("K7 hidden: unread, counted", fight().mana == MANA.UNREAD and hidden == 1, fight().mana)
    HARNESS.usable, HARNESS.manaNow = nil, 100
    looks()
    HARNESS.manaNow = 2000
    looks(20)
    HARNESS.usable = "hidden"
    looks()
    check("K7 hidden while low: still low", fight().mana == MANA.LOW, fight().mana)
    HARNESS.usable = nil
    looks(32)
    check("K7 and the 8 start over", fight().mana == MANA.LOW, fight().mana)
    looks()
    check("K7 and then they pass", fight().mana == MANA.ENOUGH, fight().mana)

    local function answerWith(cooldowns, mana, inReach)
        HARNESS.cooldowns, HARNESS.manaNow = cooldowns, mana or 2000
        return ns.PaladinKit.Answer(inReach)
    end
    check("K8 ready with the stun alone", answerWith({ [EXECUTE] = "own" }, nil, true) == ANSWER.READY)
    check("K8 and with the other hammer alone", answerWith({ [STUN] = "own" }, nil, true) == ANSWER.READY)
    check("K8 none with both on cooldown", answerWith({ [STUN] = "own", [EXECUTE] = "own" }, nil, true) == ANSWER.NONE)
    check("K8 none without mana for the second and past the first's reach", answerWith({}, 215, false) == ANSWER.NONE)
    check("K8 ready within it", answerWith({}, 215, true) == ANSWER.READY and answerWith({}, 215, nil) == ANSWER.READY)
    check("K9 the global cooldown is no cooldown", answerWith({ [STUN] = "gcd", [EXECUTE] = "gcd" }, nil, true) == ANSWER.READY)
    local answer
    hidden = counted("paladinKit", "answerUnread", function()
        answer = answerWith({ [STUN] = "hidden", [EXECUTE] = "hidden" }, nil, true)
    end)
    check("K10 hidden cooldowns: unread, counted", answer == ANSWER.UNREAD and hidden == 1, answer)
    clean()
    withBook(function()
        forget("Hammer of Justice", "Hammer of Wrath")
    end, function()
        hidden = counted("paladinKit", "answerUnread", function() answer = ns.PaladinKit.Answer(true) end)
        check("K10 neither known: unread, uncounted", answer == ANSWER.UNREAD and hidden == 0, answer)
    end)

    local uses = {}
    for _, case in ipairs({ { 635 }, { HEAL }, { 19750 }, { 19942 }, { 1311606, true }, { SHOCK, true }, { SHOCK, false }, { 853 },
            { STUN }, { 24275 }, { EXECUTE }, { CONSECRATION }, { JUDGEMENT, true }, { 19746 }, { 1 } }) do
        uses[#uses + 1] = ns.PaladinKit.UseOf(case[1], case[2] == true):sub(1, 3)
    end
    check("K11 what each cast is for, of any rank", concat(uses, " ") == "Hea Hea Hea Hea Hea Hea Off Ham Ham Ham Ham Off Off Off Off",
        concat(uses, " "))
    check("K11 a shock of any rank, and nothing else", ns.PaladinKit.IsShock(1311606) and ns.PaladinKit.IsShock(SHOCK)
        and not ns.PaladinKit.IsShock(HEAL) and not ns.PaladinKit.IsShock(1))

    HARNESS.mob("nameplate1")
    local PLAIN, ABSENT = ns.ClientRead.PLAIN, ns.ClientRead.ABSENT
    local function within(distance)
        HARNESS.units.nameplate1.distance = distance
        local kind, answered = ns.PaladinKit.InReach("nameplate1")
        return kind == PLAIN and answered or kind == ABSENT and "absent" or kind ~= PLAIN and kind
    end
    HARNESS.spellRange = { [STUN] = "nothing", [JUDGEMENT] = "nothing" }
    check("K12 by the items, when no spell answers", within(3) == true and within(8) == true and within(12) == false)
    HARNESS.itemsLoaded, HARNESS.spellRange = false, { [JUDGEMENT] = "raise" }
    check("K12 by the stun, when the items are not loaded", within(8) == true and within(12) == false)
    HARNESS.spellRange = { [STUN] = "nothing" }
    check("K12 by Judgement, when the stun does not answer either", within(8) == true and within(12) == false)
    HARNESS.spellRange = { [STUN] = "nothing", [JUDGEMENT] = "hidden" }
    check("K12 by none: no answer", within(8) == "absent", within(8))
    clean()

    local price = C_Spell.GetSpellPowerCost
    withBook(function()
        C_Spell.GetSpellPowerCost = function() error("no price") end
    end, function()
        hidden = counted("paladinKit", "manaUnread", looks)
        check("K13 without prices every family is known, and an answer is given", kit().costliest.HammerOfJustice ~= nil
            and kit().costliest.HolyLight ~= nil and fight().answer == ANSWER.READY, fight().answer)
        HARNESS.manaNow = 1
        looks()
        check("K13 but low on mana is not guessed", fight().mana == MANA.UNREAD and hidden == 0, fight().mana)
        C_Spell.GetSpellPowerCost = price
    end)
end

-- W: the watch ----------------------------------------------------------------------------------------------------------

local function liveTickers()
    local count = 0
    for _, timer in ipairs(HARNESS.timers) do
        count = count + (timer.interval == LOOK and not timer.cancelled and 1 or 0)
    end
    return count
end

local function attackersCase()
    -- The nameplates' own sweep has the same interval, and runs all the time.
    local tickers = liveTickers()
    local sweeps = counted("fightWatch", "sweeps", function() looks(4) end)
    check("W1 no timer outside a fight", not ns.FightWatch.Inspect().ticking and sweeps == 0, sweeps)
    HARNESS.mob("nameplate1")
    begin()
    check("W1 one in it", ns.FightWatch.Inspect().ticking and liveTickers() > tickers)
    finish()
    looks(2)
    check("W1 and none left after it", not ns.FightWatch.Inspect().ticking and liveTickers() == tickers, liveTickers())

    HARNESS.now = ceil(HARNESS.now)
    local beganAt = HARNESS.now
    HARNESS.combat(true)
    looks(6)
    HARNESS.frame(0.1)
    HARNESS.combat(false)
    local endedAt = HARNESS.now
    looks()
    check("W2 a fight begins and ends at its events", lastEnded().startedAt == beganAt and lastEnded().endedAt == endedAt,
        lastEnded().endedAt - lastEnded().startedAt)
    clean()

    HARNESS.mob("nameplate1", { targetId = "party1", threat = { player = 2 } })
    HARNESS.mob("nameplate2")
    HARNESS.mob("nameplate3", { targetId = "party1", threat = { player = 1 } })
    HARNESS.mob("nameplate4", { targetId = "party1" })
    begin()
    check("W3 on the player at status 2 and 3, not at 1, and not on a party member", fight().attackersNow == 2
        and mobOn("nameplate1") and mobOn("nameplate2") and not mobOn("nameplate3") and not mobOn("nameplate4"),
        fight().attackersNow)
    clean()

    HARNESS.mob("nameplate1")
    begin()
    looks(18)
    HARNESS.mob("nameplate2")
    looks()
    check("W4 joining at 5 seconds belongs to the pull", fight().attackersNow == 2 and fight().addsNow == 0 and cell() == "105", cell())
    HARNESS.mob("nameplate3")
    looks()
    check("W4 at 5.25 it is an add", fight().addsNow == 1 and fight().adds == 1 and cell() == "303", fight().addsNow)
    seconds(5)
    HARNESS.mob("nameplate4")
    HARNESS.selectedTarget = "nameplate4"
    looks()
    check("W5 the player's target as it joins is no add, at any time", fight().attackersNow == 4 and fight().addsNow == 1,
        fight().addsNow)
    clean()

    HARNESS.mob("nameplate1")
    HARNESS.mob("nameplate2", { targetId = "stranger" })
    begin()
    seconds(6)
    check("W6 a mob on somebody else is no attacker", fight().attackersNow == 1)
    HARNESS.units.nameplate2.targetId = "player"
    looks()
    check("W6 one that turns on the player late is an add", fight().attackersNow == 2 and fight().addsNow == 1, fight().addsNow)
    local guid = HARNESS.guids.nameplate2
    HARNESS.removePlate("nameplate2")
    HARNESS.guids.nameplate2 = nil
    looks()
    check("W7 without its plate it is not counted", fight().attackersNow == 1 and fight().addsNow == 0)
    HARNESS.mob("nameplate9", { guid = guid })
    looks()
    check("W7 back under another token it is the same mob", fight().attackersNow == 2 and fight().adds == 1
        and fight().mobs[guid].token == "nameplate9", fight().adds)
    HARNESS.fire("UNIT_DIED", guid)
    check("W8 a death takes a mob off at once", not fight().mobs[guid].onPlayer)
    looks()
    check("W8 and for good, though its plate stands", fight().attackersNow == 1 and fight().mobs[guid].dead, fight().attackersNow)
    HARNESS.mob("nameplate3")
    HARNESS.mob("nameplate4")
    looks()
    HARNESS.kill("nameplate3")
    HARNESS.kill("nameplate4")
    looks()
    check("W9 the most at once", fight().attackersNow == 1 and fight().most == 3, fight().most)
    clean()
end

local function runsCase()
    HARNESS.mob("nameplate1")
    HARNESS.mob("nameplate2")
    HARNESS.mob("nameplate3")
    HARNESS.mob("nameplate4", { name = "Vilebranch Hideskinner", npcId = 2645 })
    begin()
    HARNESS.units.nameplate3.targetId = "stranger"
    looks()
    HARNESS.flee(SOUL_EATER)
    looks()
    local run = fight().runs[1]
    check("W10 every mob of that name on the player runs", #run.runners == 2 and mobOn("nameplate1").running
        and mobOn("nameplate2").running and not mobOn("nameplate4").running and fight().running, #run.runners)
    local ignored = counted("fightWatch", "emotesNotOurs", function()
        HARNESS.flee("Vilebranch Berserker")
        looks()
    end)
    check("W10 a message about nobody here is counted, and nothing else", ignored == 1 and #fight().runs == 1, ignored)
    looks(29)
    check("W11 in reach, a run is on at 7.75 seconds", fight().running and HARNESS.now - run.at == 7.75, HARNESS.now - run.at)
    looks()
    check("W11 and over at 8", not fight().running and run.over and not run.gotAway and not mobOn("nameplate1").running)

    HARNESS.units.nameplate1.distance, HARNESS.units.nameplate2.distance = 20, 20
    HARNESS.flee(SOUL_EATER)
    seconds(11.75)
    run = fight().runs[2]
    check("W12 out of reach it goes on, and got away", fight().running and run.gotAway and fight().runnerInReach == false)
    HARNESS.units.nameplate1.distance, HARNESS.units.nameplate2.distance = 3, 3
    looks()
    check("W12 back at 12, over at once", not fight().running and fight().runnerInReach == nil)
    HARNESS.units.nameplate1.distance = 20
    HARNESS.flee(SOUL_EATER)
    seconds(19.75)
    check("W12 never back, still on at 19.75", fight().running)
    looks()
    check("W12 and over at 20", not fight().running)

    HARNESS.itemsLoaded, HARNESS.spellRange = false, { [STUN] = "nothing", [JUDGEMENT] = "nothing" }
    local unread = counted("fightWatch", "reachUnread", function()
        HARNESS.flee(SOUL_EATER)
        seconds(14.75)
    end)
    check("W13 a distance that does not read: on at 14.75, counted, and nobody got away", fight().running and unread > 0
        and not fight().runs[4].gotAway and fight().runnerInReach == true, unread)
    looks()
    check("W13 and over at 15", not fight().running)
    HARNESS.itemsLoaded, HARNESS.spellRange = true, {}

    HARNESS.units.nameplate1.distance = 3
    HARNESS.flee("Vilebranch Hideskinner")
    looks()
    check("W14 running", fight().running)
    HARNESS.kill("nameplate4")
    looks()
    check("W14 dead: over", not fight().running)

    HARNESS.kill("nameplate2")
    HARNESS.flee(SOUL_EATER)
    looks()
    local guid = HARNESS.guids.nameplate1
    HARNESS.removePlate("nameplate1")
    HARNESS.guids.nameplate1 = nil
    seconds(19.5)
    check("W15 the plate gone: on until 20", fight().running and fight().attackersNow == 0)
    looks()
    check("W15 and over at 20", not fight().running)
    HARNESS.mob("nameplate1", { guid = guid })
    looks()
    HARNESS.flee(SOUL_EATER)
    looks()
    HARNESS.removePlate("nameplate1")
    looks()
    HARNESS.fire("UNIT_DIED", guid)
    looks()
    check("W15 or over at its death", not fight().running)
    clean()

    HARNESS.mob("nameplate1")
    begin()
    HARNESS.flee(SOUL_EATER)
    looks()
    HARNESS.units.nameplate1.targetId, HARNESS.units.nameplate1.distance = "stranger", 12
    seconds(9)
    check("W16 a runner somebody else takes is followed, and no attacker", fight().running and fight().runs[1].gotAway
        and fight().attackersNow == 0)
    clean()

    HARNESS.mob("nameplate1")
    begin()
    HARNESS.flee(SOUL_EATER)
    HARNESS.flee(SOUL_EATER)
    looks()
    check("W17 two messages, two runs", #fight().runs == 2, #fight().runs)
    local full = counted("fightWatch", "inboxFull", function()
        for _ = 1, 11 do
            HARNESS.flee("Vilebranch Berserker")
        end
    end)
    check("W17 an eleventh message before one look is dropped, counted", full == 1 and #ns.FightWatch.Inspect().inbox == 10, full)
    looks()
    local over = counted("fightWatch", "runsOverCap", function()
        for _ = 1, 19 do
            HARNESS.flee(SOUL_EATER)
            looks()
        end
    end)
    check("W17 a twenty-first run is dropped, counted", #fight().runs == 20 and over == 1, over)
    local other = counted("fightWatch", "emotesOther", function()
        HARNESS.fire("CHAT_MSG_MONSTER_EMOTE", "%s goes into a frenzy!", SOUL_EATER)
    end)
    local hidden = counted("fightWatch", "emotesUnread", function()
        HARNESS.fire("CHAT_MSG_MONSTER_EMOTE", HARNESS.SECRET, SOUL_EATER)
        HARNESS.fire("CHAT_MSG_MONSTER_EMOTE", "%s attempts to run away in fear!", HARNESS.SECRET)
    end)
    check("W18 another emote, and a hidden one, are counted", other == 1 and hidden == 2, other .. " " .. hidden)
    check("W18 and nothing of them is kept", #ns.FightWatch.Inspect().inbox == 0)
    clean()
end

local function kindsCase()
    ns.FightStore.ForgetRunnerKinds()
    HARNESS.mob("nameplate1", BEAST)
    HARNESS.mob("nameplate2", copyWith(BEAST, { name = "Elder Plainstrider" }))
    begin()
    check("W19 a beast nobody saw run may not", not mobOn("nameplate1").mayRun)
    local learned = counted("fightWatch", "kindsLearned", function()
        HARNESS.flee(BEAST.name)
        looks()
        HARNESS.flee(BEAST.name)
        looks()
    end)
    check("W19 one that runs is learned, counted once", ns.FightStore.IsRunnerKind(3244) and learned == 1, learned)
    check("W19 and its kin in the fight may run at once", mobOn("nameplate2").mayRun and not mobOn("nameplate2").running)
    clean()

    ns.FightStore.ForgetRunnerKinds()
    HARNESS.mob("nameplate1")
    begin()
    HARNESS.flee(SOUL_EATER)
    looks()
    check("W19 a humanoid may already, and is not learned", mobOn("nameplate1").running and ns.FightStore.RunnerKindCount() == 0)
    clean()
    HARNESS.mob("nameplate1", BEAST)
    HARNESS.mob("nameplate2", copyWith(BEAST, { npcId = 3245 }))
    begin()
    HARNESS.flee(BEAST.name)
    looks()
    check("W19 two kinds of one name teach nothing", mobOn("nameplate1").running and ns.FightStore.RunnerKindCount() == 0)
    clean()
    for id = 1, 200 do
        ns.FightStore.LearnRunnerKind(id)
    end
    HARNESS.mob("nameplate1", copyWith(BEAST, { health = 0.1 }))
    HARNESS.mob("nameplate2", copyWith(BEAST, { name = "Elder Plainstrider", health = 0.1 }))
    begin()
    HARNESS.flee(BEAST.name)
    looks()
    check("W19 with the list full it runs all the same, and its kin are not marked", mobOn("nameplate1").running
        and not mobOn("nameplate2").mayRun)
    ns.FightStore.ForgetRunnerKinds()
    clean()

    HARNESS.mob("nameplate1", { guid = "Creature-1-2", creatureType = "Beast" })
    local mark = #HARNESS.chat
    local unparsed = counted("fightWatch", "guidUnparsed", begin)
    HARNESS.flee(SOUL_EATER)
    looks()
    check("W31 a GUID that does not parse: counted, said once, and a run that teaches nothing", fight().running and unparsed == 1
        and occurrences(chatSince(mark), "runner markers learn nothing") == 1 and ns.FightStore.RunnerKindCount() == 0, unparsed)
    clean()
end

local function edgesCase()
    local ended, sweeps = #spy.ended, counter("fightWatch", "sweeps")
    local kept, short = counter(LOG, "recorded"), counter(LOG, "tooShort") + counter(LOG, "noMobs") + counter(LOG, "halfSeen")
    HARNESS.mob("nameplate1")
    HARNESS.instance = true
    local plates, asked = C_NamePlate.GetNamePlates, 0
    begin()
    C_NamePlate.GetNamePlates = function()
        asked = asked + 1
        return plates()
    end
    ns.Registry.SetEnabled("threatPanel", false)
    seconds(3)
    check("W20 at rest no plate is read", ns.FightWatch.Inspect().resting and fight() == nil and asked == 0
        and counter("fightWatch", "sweeps") == sweeps, asked)
    finish()
    check("W20 its end is found", not ns.FightWatch.Inspect().ticking and not ns.FightWatch.Inspect().resting)
    begin()
    HARNESS.playerInCombat = false
    looks()
    check("W20 and one that nobody announced", not ns.FightWatch.Inspect().ticking and not ns.FightWatch.Inspect().resting)
    check("W20 no follower hears of it, and the log counts nothing", #spy.ended == ended and counter(LOG, "recorded") == kept
        and counter(LOG, "tooShort") + counter(LOG, "noMobs") + counter(LOG, "halfSeen") == short)
    HARNESS.instance = false
    C_NamePlate.GetNamePlates = plates
    ns.Registry.SetEnabled("threatPanel", true)
    begin()
    check("W20 the next fight outdoors opens", fight() and fight().attackersNow == 1)

    local same = fight()
    HARNESS.combat(false)
    HARNESS.combat(true)
    looks()
    check("W21 a gap shorter than a look is the same fight", fight() == same and #spy.ended == ended, #spy.ended - ended)
    HARNESS.playerInCombat = false
    local lost = counted("fightWatch", "endedUnannounced", looks)
    check("W21 an end nobody announced ends it, counted", fight() == nil and lost == 1 and #spy.ended == ended + 1, lost)
    clean()

    HARNESS.mob("nameplate1", { guid = HARNESS.SECRET })
    local unread = counted("fightWatch", "guidUnread", begin)
    check("W23 a mob without a GUID counts", fight().attackersNow == 1 and unread == 1, unread)
    HARNESS.flee(SOUL_EATER)
    looks()
    check("W23 and may run", fight().running)
    HARNESS.removePlate("nameplate1")
    looks()
    check("W23 it goes with its plate, and its run with it", fight().attackersNow == 0 and not fight().running
        and next(fight().mobs) == nil and fight().mobCount == 0)
    clean()

    for index = 1, 61 do
        HARNESS.mob("nameplate" .. index)
    end
    local over = counted("fightWatch", "mobsOverCap", begin)
    check("W24 a sixty-first mob is not counted in, and is counted", fight().attackersNow == 60 and over == 1, over)
    clean()
end

local function faultsCase()
    HARNESS.expectedFaults = { "following a fight", "postureGauge" }
    HARNESS.mob("nameplate1")
    begin()
    local faultsBefore = #select(2, ns.Diagnostics.Sessions()).faults
    local mark, mana = #HARNESS.chat, ns.PaladinKit.Mana
    ns.PaladinKit.Mana = function() error("a look's own fault") end
    local raised = counted("fightWatch", "sweepFaults", function() looks(3) end)
    ns.PaladinKit.Mana = mana
    local classify = ns.ClientRead.Classify
    ns.ClientRead.Classify = function() error("a handler's own fault") end
    local event = counted("fightWatch", "eventFaults", function() HARNESS.fire("UNIT_DIED", "x") end)
    ns.ClientRead.Classify = classify
    check("W25 a look that raises, and an event, are counted each", raised == 3 and event == 1, raised .. " " .. event)
    check("W25 noted once, and said once", #select(2, ns.Diagnostics.Sessions()).faults == faultsBefore + 1
        and occurrences(chatSince(mark), "following a fight raised an error") == 1, chatSince(mark))
    HARNESS.mob("nameplate2")
    looks()
    check("W25 and the next look runs", fight().attackersNow == 2)

    local heard = 0
    ns.FightWatch.Follow("first", { swept = function() ns.FightWatch.Release("second") end, ended = function() end })
    ns.FightWatch.Follow("second", { swept = function() heard = heard + 1 end, ended = function() end })
    looks(2)
    check("W26 one released in the round hears no more", heard == 0, heard)
    ns.FightWatch.Release("first")
    local frame = ns.PostureGauge.Inspect().frame
    rawset(frame, "Show", function() error("a listener's own fault") end)
    local before = spy.looks
    looks(2)
    check("W26 a listener that raises faults its own feature alone", featureState(GAUGE) == STATE.FAULTED
        and featureState(MARKERS) == STATE.ENABLED and featureState(LOG) == STATE.ENABLED and spy.looks == before + 2,
        featureState(GAUGE))
    rawset(frame, "Show", nil)
    clean()
    ns.Registry.SetEnabled(GAUGE, false)
    ns.Registry.SetEnabled(GAUGE, true)
    check("W26 and can be turned on again", featureState(GAUGE) == STATE.ENABLED, featureState(GAUGE))
end

local function platesCase()
    HARNESS.installCVars({ nameplateShowEnemies = "0" })
    local mark = #HARNESS.chat
    local mine, threats
    mine = counted("fightWatch", "enemyPlatesOff", function()
        threats = counted("threatPanel", "enemyPlatesOff", function()
            for _ = 1, 2 do
                begin()
                finish()
            end
        end)
    end)
    check("W27 enemy nameplates off: one line in all, and a count for each who asked", mine == 2 and threats == 2
        and occurrences(chatSince(mark), "enemy nameplates are off") == 1, mine .. " " .. threats)
    check("W27 and the setting is left alone", HARNESS.cvarWrites == 0 and HARNESS.cvars.nameplateShowEnemies == "0")
    HARNESS.cvars.nameplateShowEnemies = "1"

    HARNESS.mob("nameplate1")
    begin()
    local plates = C_NamePlate.GetNamePlates
    C_NamePlate.GetNamePlates = function() return HARNESS.SECRET end
    mark = #HARNESS.chat
    local unread = counted("fightWatch", "platesUnread", function() looks(2) end)
    check("W28 no list of plates: no mob, counted, said once", fight().attackersNow == 0 and unread == 2
        and occurrences(chatSince(mark), "so no mob is counted in a fight") == 1, unread)
    C_NamePlate.GetNamePlates = plates
    looks()
    check("W28 and the next look has them again", fight().attackersNow == 1)
    clean()

    HARNESS.mob("nameplate1", { name = "Unknown" })
    unread = counted("fightWatch", "nameUnread", function()
        begin()
        looks(3)
    end)
    check("W30 a mob the client has no name for yet: counted once", fight().attackersNow == 1 and mobOn("nameplate1").name == nil
        and unread == 1, unread)
    HARNESS.units.nameplate1.name = SOUL_EATER
    looks()
    HARNESS.flee(SOUL_EATER)
    looks()
    check("W30 a message finds it once it has one", fight().running and mobOn("nameplate1").name == SOUL_EATER)
    clean()
    HARNESS.mob("nameplate1")
    HARNESS.hiddenNames = true
    begin()
    check("W30 a hidden name is none", mobOn("nameplate1").name == nil)
    HARNESS.hiddenNames = false
    clean()
end

-- P: the pips ------------------------------------------------------------------------------------------------------------

local function thePips()
    local CELLS = {
        Pulled = { "105", "303" }, Pressed = { "303", "501" }, Overrun = { "501", "600" }, Running = { "141", "240" },
        RunningPressed = { "330", "330" },
    }
    local MANA, wrong, uneven = ns.PaladinKit.MANA, {}, {}
    local function text(share)
        return format("%d%d%d", share.sys, share.eng, share.wep)
    end
    local rows = 0
    for row, columns in pairs(ns.POSTURE_TABLE) do
        rows = rows + 1
        for _, share in pairs(columns) do
            if share.sys + share.eng + share.wep ~= 6 then
                uneven[#uneven + 1] = row
            end
        end
        if text(ns.FightWatch.ShareFor(row, MANA.ENOUGH)) ~= CELLS[row][1] or text(ns.FightWatch.ShareFor(row, MANA.LOW)) ~= CELLS[row][2] then
            wrong[#wrong + 1] = row
        end
    end
    check("P1 every cell adds up to six, and is the plan's", rows == 5 and #uneven == 0 and #wrong == 0, concat(uneven, " ") .. concat(wrong, " "))
    check("P3 the low column for low alone", text(ns.FightWatch.ShareFor("Pulled", MANA.UNREAD)) == "105")
    -- By adds, 0 to 3, and by mobs, 0 to 5: a letter each.
    local LETTER = { Pulled = "p", Pressed = "P", Overrun = "O", Running = "r", RunningPressed = "R" }
    local seen = {}
    for _, running in ipairs({ false, true }) do
        for adds = 0, 3 do
            for attackers = 0, 5 do
                seen[#seen + 1] = LETTER[ns.FightWatch.RowFor(attackers, adds, running)]
            end
        end
    end
    check("P2 the row for every count", concat(seen) == "pppPOO" .. "PPPPOO" .. "OOOOOO" .. "OOOOOO" .. "rrrrrr" .. ("R"):rep(18), concat(seen))
end

-- R: two of the user's fights (Appendix A.3) --------------------------------------------------------------------------------

-- Each event is { second, what, mob or mana, value }.
local FIGHT_4 = {
    length = 36.5,
    { 0, "join", 1, "Vilebranch Shadow Hunter" }, { 13, "short", 580, true }, { 18.1, "short", 580, false },
    { 23.1, "short", 580, true }, { 25.9, "short", 216, true }, { 26.9, "flee", 1 }, { 30, "short", 216, false },
    { 30.8, "at", 1, 8 }, { 32, "at", 1, 13 }, { 33, "at", 1, 18 }, { 33.3, "short", 216, true }, { 33.8, "at", 1, 13 },
    { 34.6, "at", 1, 8 }, { 35.3, "at", 1, 3 }, { 35.4, "die", 1 }, { 35.6, "short", 216, false },
    pips = { { 0, "105" }, { 13, "303" }, { 27, "240" }, { 35, "303" } },
}
-- Its message came at 52.5 seconds, which the plan's table rounds to 53.
local FIGHT_6 = {
    length = 92.4,
    { 0.1, "join", 1, SOUL_EATER }, { 6.7, "join", 2, SOUL_EATER }, { 52.5, "flee", 2 }, { 54, "at", 2, 8 }, { 55.3, "at", 2, 13 },
    { 56, "at", 2, 18 }, { 57, "at", 2, 23 }, { 58, "at", 2, 28 }, { 59.8, "at", 2, 33 }, { 64.4, "at", 2, 28 }, { 65.4, "at", 2, 23 },
    { 66.6, "at", 2, 18 }, { 68.6, "at", 2, 3 }, { 69.7, "short", 580, true }, { 76.8, "short", 216, true }, { 78, "flee", 1 },
    { 78.3, "short", 216, false }, { 80.8, "at", 1, 8 }, { 81.6, "at", 1, 13 }, { 82.3, "at", 1, 18 }, { 83.1, "at", 1, 23 },
    { 83.6, "at", 1, 28 }, { 84.3, "die", 2 }, { 89.2, "at", 1, 23 }, { 89.9, "at", 1, 18 }, { 90.2, "at", 1, 13 }, { 90.7, "at", 1, 8 },
    { 91.2, "die", 1 },
    pips = { { 0, "105" }, { 52.5, "141" }, { 69, "105" }, { 70, "303" }, { 78, "240" }, { 91, "303" } },
}

-- Plays a fight, each event at its own time and each look on its quarter second. Returns the pips as they changed.
local function replay(recorded)
    HARNESS.now = ceil(HARNESS.now)
    local start, names, short, changes, nextEvent = HARNESS.now, {}, {}, {}, 1
    local function play(event)
        local what, subject, value = event[2], event[3], event[4]
        local token = "nameplate" .. subject
        if what == "join" then
            names[subject] = value
            HARNESS.mob(token, { name = value })
            HARNESS.selectedTarget = token
        elseif what == "flee" then
            HARNESS.flee(names[subject])
        elseif what == "at" then
            HARNESS.units[token].distance = value
        elseif what == "die" then
            HARNESS.kill(token)
        else
            short[subject] = value
            HARNESS.manaNow = short[216] and 215 or short[580] and 579 or 2582
        end
    end
    HARNESS.combat(true)
    for look = 1, recorded.length / LOOK do
        while recorded[nextEvent] and recorded[nextEvent][1] <= look * LOOK do
            HARNESS.now = start + recorded[nextEvent][1]
            play(recorded[nextEvent])
            nextEvent = nextEvent + 1
        end
        HARNESS.now = start + (look - 1) * LOOK
        HARNESS.frame(LOOK)
        if #changes == 0 or changes[#changes][2] ~= cell() then
            changes[#changes + 1] = { HARNESS.now - start, cell() }
        end
    end
    return changes
end

local function sameChanges(seen, wanted)
    local parts, same = {}, #seen == #wanted
    for index, change in ipairs(seen) do
        parts[index] = format("%.2f:%s", change[1], change[2])
        local expected = wanted[index]
        same = same and change[2] == expected[2] and abs(change[1] - expected[1]) <= LOOK
    end
    return same, concat(parts, " ")
end

local function theRecordedFights()
    local same, seen = sameChanges(replay(FIGHT_4), FIGHT_4.pips)
    check("R1 fight 4 gives its pips at their seconds", same, seen)
    clean()
    same, seen = sameChanges(replay(FIGHT_6), FIGHT_6.pips)
    check("R2 fight 6 as well", same, seen)
    clean()
end

-- G: the gauge -----------------------------------------------------------------------------------------------------------------

local function gauge()
    return ns.PostureGauge.Inspect()
end

-- How many of a column's pips are lit, when they are the lowest ones; else what is wrong.
local function column(index)
    local pips, count, broken = gauge().pips[index], 0, nil
    for place = 1, 6 do
        if pips[place].shown then
            count = count + 1
            broken = broken or (count ~= place and "a gap")
        end
        if place > 1 and pips[place].points[1][5] <= pips[place - 1].points[1][5] then
            broken = "upside down"
        end
    end
    return broken or count
end

local function drawn()
    return format("%s%s%s", column(1), column(2), column(3))
end

-- Whether the game lights the warning round ENG.
local function warned()
    for _, outline in ipairs(gauge().outlines) do
        if outline.shown and lit(outline) == 1 then
            return true
        end
    end
    return false
end

local function hollowPips()
    local count = 0
    for _, hollow in ipairs(gauge().hollows) do
        count = count + (hollow.shown and 1 or 0)
    end
    return count
end

local function offsets()
    return ns.ConfigStore.Get(GAUGE, "offsetX") .. "," .. ns.ConfigStore.Get(GAUGE, "offsetY")
end

local function theGauge()
    local frame = gauge().frame
    check("G1 hidden outside a fight", not frame.shown)
    HARNESS.mob("nameplate1")
    HARNESS.now = ceil(HARNESS.now)
    HARNESS.combat(true)
    check("G1 and until its first look", not frame.shown)
    local shownOnce = counted(GAUGE, "fightsShown", function() looks(3) end)
    check("G1 shown from then on, a fight counted once", frame.shown and shownOnce == 1, shownOnce)
    check("G2 the pips, from the bottom", drawn() == "105", drawn())
    check("G3 dim in the table's first cell", near(gauge().pips[3][1].alpha, 0.55), gauge().pips[3][1].alpha)
    HARNESS.manaNow = 300
    looks()
    check("G3 bright when low on mana", drawn() == "303" and gauge().pips[3][1].alpha == 1, drawn())
    HARNESS.flee(SOUL_EATER)
    looks()
    check("G2 a run, low on mana", drawn() == "240", drawn())
    check("G4 solid while an answer is ready", hollowPips() == 0, hollowPips())
    HARNESS.cooldowns = { [STUN] = "own", [EXECUTE] = "own" }
    looks()
    check("G4 hollow when none is", hollowPips() == 4, hollowPips())
    HARNESS.cooldowns = { [STUN] = "hidden", [EXECUTE] = "hidden" }
    looks()
    check("G4 and not when it does not read", hollowPips() == 0, hollowPips())
    finish()
    check("G1 hidden as the fight ends", not frame.shown and not warned())
    clean()

    HARNESS.mob("nameplate1", { health = 0.2 })
    begin()
    check("G5 the warning is lit for a mob at a fifth of its health", warned())
    HARNESS.units.nameplate1.health = 0.3
    looks()
    check("G5 dark at three tenths", not warned())
    HARNESS.mob("nameplate2", { health = 0.1 })
    looks()
    check("G5 lit when one of two is low", warned())
    HARNESS.units.nameplate1.health = 0.1
    HARNESS.units.nameplate2.health = 0.9
    looks()
    check("G5 whichever it is", warned())
    HARNESS.flee(SOUL_EATER)
    looks()
    check("G5 dark once they run", not warned())
    clean()
    ns.FightStore.ForgetRunnerKinds()
    HARNESS.mob("nameplate1", copyWith(BEAST, { health = 0.1 }))
    begin()
    check("G5 dark for a beast nobody saw run", not warned())
    clean()

    for index = 1, 9 do
        HARNESS.mob("nameplate" .. index, { health = 0.1 })
    end
    local short = counted(GAUGE, "outlinesShort", begin)
    check("G6 nine such mobs: eight frames, the ninth counted", warned() and short == 1 and featureState(GAUGE) == STATE.ENABLED, short)
    clean()

    HARNESS.mob("nameplate1")
    begin()
    local writes = 0
    for _, pips in ipairs(gauge().pips) do
        for _, pip in ipairs(pips) do
            for _, method in ipairs({ "Show", "Hide", "SetAlpha" }) do
                local prior = pip[method]
                rawset(pip, method, function(...)
                    writes = writes + 1
                    return prior(...)
                end)
            end
        end
    end
    looks(4)
    check("G7 a look that changes nothing writes no pip", writes == 0, writes)
    HARNESS.flee(SOUL_EATER)
    looks()
    check("G7 and one that does writes them", writes > 0 and drawn() == "141", writes)
    for _, pips in ipairs(gauge().pips) do
        for _, pip in ipairs(pips) do
            rawset(pip, "Show", nil)
            rawset(pip, "Hide", nil)
            rawset(pip, "SetAlpha", nil)
        end
    end

    HARNESS.mob("nameplate2", { health = 0.1 })
    looks()
    check("G12 (lit before it is refused)", warned())
    HARNESS.drawRefused = true
    local mark = #HARNESS.chat
    local refused = counted(GAUGE, "drawsRefused", function() looks(2) end)
    check("G12 a refused draw: dark, counted, said once", not warned() and refused == 2
        and occurrences(chatSince(mark), "the posture gauge's warning") == 1, refused)
    HARNESS.drawRefused = false
    ns.Registry.SetEnabled(GAUGE, false)
    check("G11 turned off in a fight it goes", not frame.shown)
    ns.Registry.SetEnabled(GAUGE, true)
    looks()
    check("G11 and turned on it is back at the next look", frame.shown and drawn() == "141", drawn())
    clean()
end

local function theGaugesPlace()
    local frame = gauge().frame
    check("G9 no mouse without the preview", not frame.mouse and frame.movable and frame.clamped)
    ns.Preview.SetEnabled(true)
    local subjects = ns.Preview.Inspect().subject
    check("G8 the preview shows its sample, beside the other windows", frame.shown and drawn() == "141" and warned()
        and gauge().pips[2][1].alpha == 1 and subjects[ns.PREVIEW_GROUP.POSTURE_GAUGE] == "PostureGauge"
        and subjects[ns.PREVIEW_GROUP.PLAYER_FRAME] ~= nil, drawn())
    check("G9 the mouse with it", frame.mouse)
    local reflected = {}
    local reflect = ns.SettingsWindow.Reflect
    ns.SettingsWindow.Reflect = function(featureId, key)
        reflected[#reflected + 1] = featureId .. "." .. key
        return reflect(featureId, key)
    end
    HARNESS.dragTo(frame, frame, 120.4, -33.6)
    check("G9 a drop is kept, in whole units", offsets() == "120,-34" and frame.points[1][4] == 120 and frame.points[1][5] == -34, offsets())
    check("G9 and the sliders follow", concat(reflected, " ") == "postureGauge.offsetX postureGauge.offsetY", concat(reflected, " "))
    ns.SettingsWindow.Reflect = reflect
    check("G9 the client keeps no place of its own", frame.userPlaced == false and not frame.moving)
    setSetting(GAUGE, "scale", 2)
    check("G10 its size at once, and its place in screen units", frame.scale == 2 and frame.points[1][4] == 60 and frame.points[1][5] == -17)
    HARNESS.dragTo(frame, frame, 300, 200)
    check("G9 at size 2 a drop is kept where it was", offsets() == "300,200" and frame.points[1][4] == 150, offsets())
    HARNESS.dragTo(frame, frame, 9000, -9000)
    check("G9 past the bounds it is cut", offsets() == "1500,-700", offsets())
    setSetting(GAUGE, "offsetX", 10)
    check("G10 a slider moves it at once", frame.points[1][4] == 5 and #frame.points == 1, frame.points[1][4])
    HARNESS.withholdCenter = true
    local unread = counted(GAUGE, "positionUnread", function() HARNESS.dragTo(frame, frame, 50, 50) end)
    HARNESS.withholdCenter = false
    check("G9 a place that does not read: nothing kept, counted, and it goes back", offsets() == "10,-700" and unread == 1
        and frame.points[1][4] == 5, offsets())

    frame.scripts.OnDragStart(frame, "LeftButton")
    rawset(frame, "dragCenter", { HARNESS.uiCenter[1] + 400, HARNESS.uiCenter[2] })
    frame:ClearAllPoints()
    frame:SetPoint("CENTER", UIParent, "CENTER", 400, 0)
    rawset(frame, "userPlaced", true)
    HARNESS.mob("nameplate1")
    begin()
    check("G8 a fight ends the preview, and its own pips show", not ns.Preview.IsEnabled() and frame.shown and drawn() == "105", drawn())
    check("G9 a move under way ends with it: no mouse, and the gauge goes back by its settings", not frame.moving and not frame.mouse
        and frame.userPlaced == false and #frame.points == 1 and frame.points[1][4] == 5, frame.points[1][4])
    frame.scripts.OnDragStop(frame)
    rawset(frame, "dragCenter", nil)
    check("G9 and the late drop keeps nothing", offsets() == "10,-700", offsets())
    ns.Preview.SetEnabled(true)
    looks()
    check("G8 turned on in a fight, the sample shows", drawn() == "141" and frame.mouse, drawn())
    ns.Preview.SetEnabled(false)
    looks()
    check("G8 and off again, the fight", frame.shown and drawn() == "105" and not warned() and not frame.mouse, drawn())
    setSetting(GAUGE, "scale", 1)
    setSetting(GAUGE, "offsetX", 0)
    setSetting(GAUGE, "offsetY", -140)
    clean()
end

-- M: the markers ------------------------------------------------------------------------------------------------------------------

local function marker(token)
    local held = ns.RunnerMarkers.Inspect().held[token]
    return held and held.marker
end

-- What shows over a plate: "LOW", "RUN", "both", "dark", or nil without a marker.
local function tag(token)
    local mark = marker(token)
    if not mark then
        return nil
    end
    local low, run = lit(mark.low) == 1, lit(mark.run) == 1
    return low and run and "both" or low and "LOW" or run and "RUN" or "dark"
end

local function theMarkers()
    HARNESS.mob("nameplate1", { health = 0.249 })
    begin()
    check("M1 LOW under a quarter of the health", tag("nameplate1") == "LOW", tag("nameplate1"))
    HARNESS.units.nameplate1.health = 0.252
    looks()
    check("M1 dark above it", tag("nameplate1") == "dark", tag("nameplate1"))
    HARNESS.units.nameplate1.health = 0.1
    HARNESS.mob("nameplate2", { health = 0.9 })
    looks()
    check("M1 and lit again under it", tag("nameplate1") == "LOW" and tag("nameplate2") == "dark", tag("nameplate1"))
    HARNESS.flee(SOUL_EATER)
    looks()
    check("M2 RUN on the runner, and LOW dark", tag("nameplate1") == "RUN", tag("nameplate1"))
    check("M2 its healthy twin stays dark", mobOn("nameplate2").running and tag("nameplate2") == "dark", tag("nameplate2"))
    local own, point = marker("nameplate1"), marker("nameplate1").points[1]
    check("M3 its bottom middle on the plate's top middle, 2 up", #own.points == 1 and point[1] == "BOTTOM"
        and point[2] == HARNESS.plates.nameplate1 and point[3] == "TOP" and point[4] == 0 and point[5] == 2, point[5])
    setSetting(MARKERS, "markerOffsetX", 10)
    setSetting(MARKERS, "markerOffsetY", 6)
    setSetting(MARKERS, "markerScale", 2)
    looks()
    own, point = marker("nameplate1"), marker("nameplate1").points[1]
    check("M9 settings changed in a fight show at the next look", own.scale == 2 and point[4] == 5 and point[5] == 3 and tag("nameplate1") == "RUN",
        point[4])
    check("M3 the offsets in screen units at any size", point[4] * own.scale == 10 and point[5] * own.scale == 6)
    setSetting(MARKERS, "markerOffsetX", 0)
    setSetting(MARKERS, "markerOffsetY", 2)
    setSetting(MARKERS, "markerScale", 1)
    looks()
    local clickable = {}
    for _, part in ipairs({ marker("nameplate1"), marker("nameplate1").low, marker("nameplate1").run }) do
        if part.mouse or next(part.scripts) or part.parent == HARNESS.plates.nameplate1 then
            clickable[#clickable + 1] = tostring(part.name)
        end
    end
    check("M7 no mouse and no script, and no child of the plate's", #clickable == 0 and marker("nameplate1").parent == UIParent)
    check("M7 no fight has made a frame", HARNESS.framesCreatedInCombat == framesAtStart, HARNESS.framesCreatedInCombat - framesAtStart)

    HARNESS.fire("NAME_PLATE_UNIT_REMOVED", "nameplate1")
    check("M4 gone inside the event that takes the plate", marker("nameplate1") == nil)
    HARNESS.removePlate("nameplate1")
    HARNESS.mob("nameplate1", { health = 0.9, name = "Another" })
    looks()
    check("M4 the plate's next mob has none of it", tag("nameplate1") == "dark", tag("nameplate1"))
    HARNESS.kill("nameplate1")
    check("M4 gone at a death", marker("nameplate1") == nil)
    finish()
    check("M4 and at the fight's end", ns.RunnerMarkers.Count() == 0)
    begin()
    check("M4 (a marker again)", ns.RunnerMarkers.Count() == 1, ns.RunnerMarkers.Count())
    ns.Registry.SetEnabled(MARKERS, false)
    check("M4 and when they are turned off", ns.RunnerMarkers.Count() == 0)
    ns.Registry.SetEnabled(MARKERS, true)
    clean()

    HARNESS.mob("nameplate1", { health = 0.1 })
    begin()
    HARNESS.units.nameplate1.guid = "Creature-0-1-2-3-2644-00FFFF"
    HARNESS.guids.nameplate1 = "Creature-0-1-2-3-2644-00FFFF"
    local held = ns.RunnerMarkers.Inspect().held.nameplate1
    looks()
    check("M4 another mob on the same plate has a marker of its own", ns.RunnerMarkers.Inspect().held.nameplate1 ~= held
        and ns.RunnerMarkers.Count() == 1)
    clean()

    ns.FightStore.ForgetRunnerKinds()
    HARNESS.mob("nameplate1", copyWith(BEAST, { health = 0.1 }))
    begin()
    check("M5 a beast nobody saw run has none", marker("nameplate1") == nil)
    HARNESS.flee(BEAST.name)
    looks()
    check("M5 it runs: RUN", tag("nameplate1") == "RUN", tag("nameplate1"))
    clean()
    HARNESS.mob("nameplate1", copyWith(BEAST, { health = 0.1 }))
    begin()
    check("M5 the next of its kind: LOW", tag("nameplate1") == "LOW", tag("nameplate1"))
    clean()

    for index = 1, 17 do
        HARNESS.mob("nameplate" .. index)
    end
    -- Said once a UI load, so perhaps by W24's sixty-one.
    local short = counted(MARKERS, "poolExhausted", begin)
    check("M6 seventeen mobs: sixteen markers, counted, said once", ns.RunnerMarkers.Count() == 16 and short == 1
        and occurrences(concat(HARNESS.chat, "\n"), "'runnerMarkers' hit its cap") == 1, ns.RunnerMarkers.Count())
    clean()

    HARNESS.mob("nameplate1", { health = 0.1 })
    begin()
    check("M8 (lit before it is refused)", tag("nameplate1") == "LOW")
    HARNESS.drawRefused = true
    local refused = counted(MARKERS, "drawsRefused", function() looks(2) end)
    check("M8 a refused draw: dark, counted, said once", tag("nameplate1") == "dark" and refused == 2
        and occurrences(concat(HARNESS.chat, "\n"), "would not light a runner's marker") == 1, refused)
    clean()

    for _, featureId in ipairs({ "nameplates", GAUGE, LOG }) do
        ns.Registry.SetEnabled(featureId, false)
    end
    HARNESS.mob("nameplate1", { health = 0.1 })
    begin()
    check("M10 they run without the other nameplate features, the gauge and the log", tag("nameplate1") == "LOW", tag("nameplate1"))
    clean()
    for _, featureId in ipairs({ "nameplates", GAUGE, LOG }) do
        ns.Registry.SetEnabled(featureId, true)
    end
    check("M1 the health is asked as the live run asked it", HARNESS.predictedAsked["true"] and not HARNESS.predictedAsked["false"]
        and not HARNESS.predictedAsked["nil"])
end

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

-- L: the log ------------------------------------------------------------------------------------------------------------------------

local function newest()
    return ns.FightStore.Fights()[1]
end

local function kept(run)
    return counted(LOG, "recorded", run)
end

local function theLog()
    HARNESS.units.player.name, HARNESS.units.player.surname = "Testpal", "Surname"
    ns.FightStore.Clear()
    HARNESS.taken = 5021
    HARNESS.mob("nameplate1")
    HARNESS.now = ceil(HARNESS.now)
    HARNESS.combat(true)
    HARNESS.cast(CONSECRATION)
    looks()
    HARNESS.cast(CONSECRATION)
    HARNESS.cast(SHOCK, SOUL_EATER)
    HARNESS.cast(SHOCK, "Testpal")
    HARNESS.cast(STUN, SOUL_EATER)
    seconds(6)
    HARNESS.mob("nameplate2")
    looks()
    HARNESS.manaNow = 300
    seconds(2)
    HARNESS.flee(SOUL_EATER)
    HARNESS.units.nameplate2.distance = 20
    looks()
    HARNESS.units.nameplate2.distance = 3
    HARNESS.manaNow = 2000
    HARNESS.cast(HEAL, "Testpal")
    HARNESS.manaNow = 2000
    seconds(12)
    local times = kept(finish)
    local record = newest()
    check("L1 a fight is kept", times == 1 and #ns.FightStore.Fights() == 1, times)
    check("L1 when, and how long", record.at == HARNESS.epoch and near(record.seconds, 20.75), record.seconds)
    check("L1 the most at once, the adds, the runs and those that got away", record.most == 2 and record.adds == 1
        and record.runners == 1 and record.gotAway == 1 and record.died == nil, record.runners)
    check("L1 the mana and the seconds low", record.offence == 483 and record.heals == 828 and record.hammers == 90 and near(record.low, 10.25),
        record.low)
    check("L2 mana by what it went on", record.offence == 235 + 248 and record.heals == 248 + 580 and record.hammers == 90,
        format("%d %d %d", record.offence, record.heals, record.hammers))
    check("L7 a cast before the first look is in no column", record.offence == 483, record.offence)
    local total, rows = 0, {}
    for row, spent in pairs(record.rows) do
        total = total + spent
        rows[#rows + 1] = row
    end
    check("L4 the seconds of the rows add up to the fight's, to two looks", abs(total - record.seconds) <= 2 * LOOK and #rows == 3, total)
    check("L4 each to the row that held", near(record.rows.Pulled, 6) and near(record.rows.Pressed, 6.75)
        and near(record.rows.RunningPressed, 7.75),
        format("%s %s %s", tostring(record.rows.Pulled), tostring(record.rows.Pressed), tostring(record.rows.RunningPressed)))
    check("L4 and the seconds low on mana", near(record.low, 10.25), record.low)

    local asked = HARNESS.takenAsked
    looks(2)
    check("L5 half a second after it the damage is not asked for yet", record.taken == nil and HARNESS.takenAsked == asked)
    looks()
    HARNESS.taken = 5100
    check("L5 at 0.6 it is", record.taken == 5021, record.taken)
    seconds(2)
    check("L5 and replaced at 2", record.taken == 5100, record.taken)
    clean()

    local function tenSeconds()
        begin()
        seconds(10)
        finish()
    end
    HARNESS.mob("nameplate1")
    HARNESS.taken = 100
    tenSeconds()
    record = newest()
    looks(3)
    HARNESS.taken = 200
    begin()
    seconds(3)
    check("L5 a fight begun in between leaves the first answer", record.taken == 100, record.taken)
    finish()
    local function unreadAfter()
        return counted(LOG, "takenUnread", function()
            tenSeconds()
            seconds(3)
        end)
    end
    HARNESS.taken = "hidden"
    local hidden = unreadAfter()
    HARNESS.taken = "raise"
    local refused = unreadAfter()
    check("L5 hidden or refused: counted, and no damage", hidden == 2 and refused == 2 and newest().taken == nil, hidden .. " " .. refused)
    HARNESS.taken = nil
    local nothing = unreadAfter()
    HARNESS.meterOff, HARNESS.taken = true, 300
    local off = unreadAfter()
    HARNESS.meterOff = false
    check("L5 nothing to say, or the meter off: no damage, and not counted", nothing == 0 and off == 0 and newest().taken == nil,
        nothing .. " " .. off)

    HARNESS.playerDead = true
    tenSeconds()
    check("L6 a fight the player died in says so", newest().died == true)
    HARNESS.playerDead = false
    local count = #ns.FightStore.Fights()
    local short = counted(LOG, "tooShort", function()
        HARNESS.now = ceil(HARNESS.now)
        HARNESS.combat(true)
        looks(39)
        HARNESS.frame(0.15)
        HARNESS.combat(false)
        looks()
    end)
    check("L3 9.9 seconds: not kept, counted", short == 1 and #ns.FightStore.Fights() == count, short)
    clearPlates()
    local empty = counted(LOG, "noMobs", tenSeconds)
    check("L3 a fight without a mob on the player as well", empty == 1 and #ns.FightStore.Fights() == count, empty)

    HARNESS.mob("nameplate1")
    begin()
    local function shocked(target, unit)
        local before = ns.FightLog.Inspect().tally.Heal
        if target then
            HARNESS.fire("UNIT_SPELLCAST_SENT", unit or "player", target, "cast", SHOCK)
        end
        HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", SHOCK)
        return ns.FightLog.Inspect().tally.Heal - before == 248
    end
    check("L2 a shock at the player: by first name, both names, and with a hyphen", shocked("Testpal") and shocked("Testpal Surname")
        and shocked("Testpal-Surname"))
    check("L2 not at a character of that first name, nor at a mob with it in its own", not shocked("Testpal Othername")
        and not shocked("Testpaladin") and not shocked("The Testpal") and not shocked(HARNESS.SECRET))
    check("L2 an aim is used once", shocked("Testpal") and not shocked(nil))
    HARNESS.fire("UNIT_SPELLCAST_SENT", "player", "Testpal", "cast", SHOCK)
    HARNESS.fire("UNIT_SPELLCAST_SENT", "party1", "Somebody", "cast", SHOCK)
    HARNESS.fire("UNIT_SPELLCAST_SENT", "player", SOUL_EATER, "cast", CONSECRATION)
    check("L2 another unit's cast, and another spell's, change nothing", shocked(nil))
    local tally = ns.FightLog.Inspect().tally
    local offence = tally.Offence
    HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast", CONSECRATION)
    check("L2 nor does another unit's mana", tally.Offence == offence)
    local unread = counted(LOG, "castsUnread", function()
        HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", HARNESS.SECRET)
    end)
    HARNESS.spellCosts[900002] = "raise"
    local unpriced = counted(LOG, "castsUnpriced", function()
        HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", 900002)
    end)
    check("L8 a hidden spell, and one without a price, are counted", unread == 1 and unpriced == 1 and tally.Offence == offence,
        unread .. " " .. unpriced)
    HARNESS.fire("UNIT_SPELLCAST_SENT", "player", "Testpal", "cast", SHOCK)
    finish()
    begin()
    check("L2 a fight's first look forgets an aim", not shocked(nil))
    clean()

    local texts = {}
    local function scan(value)
        if type(value) == "table" then
            for key, inner in pairs(value) do
                scan(inner)
                if type(key) == "string" and (key:find("Vilebranch", 1, true) or key:find("Test", 1, true)) then
                    texts[#texts + 1] = key
                end
            end
        elseif type(value) == "string" then
            texts[#texts + 1] = value
        end
    end
    scan(PersonalAddonFights)
    check("X2 no hidden value among them", not hiddenIn(PersonalAddonFights, {}))
    check("L9 no text is saved but a row's name", #texts == 0, concat(texts, " "))

    HARNESS.mob("nameplate1")
    begin()
    seconds(3)
    ns.Registry.SetEnabled(LOG, false)
    ns.Registry.SetEnabled(LOG, true)
    seconds(12)
    local half
    times = kept(function() half = counted(LOG, "halfSeen", finish) end)
    check("L10 a fight the log was turned on in is not kept, counted", times == 0 and half == 1, half)
    check("L10 and the one after it is", kept(tenSeconds) == 1)
    clean()

    ns.Registry.SetEnabled("fiveSecondRule", false)
    local function enabledWithout(refuse)
        ns.Registry.SetEnabled(LOG, false)
        refuse(true)
        local mark = #HARNESS.chat
        ns.Registry.SetEnabled(LOG, true)
        refuse(false)
        return featureState(LOG), occurrences(chatSince(mark), "the fight log is off")
    end
    local function refusing(event)
        return function(on)
            HARNESS.refusedEvents[event] = on or nil
        end
    end
    local standing, lines = enabledWithout(refusing("UNIT_SPELLCAST_SUCCEEDED"))
    check("L11 without the casts' event: unavailable, said once", standing == STATE.UNAVAILABLE and lines == 1, standing)
    local registry = EventRegistry
    standing = enabledWithout(function(on)
        EventRegistry = not on and registry or nil
    end)
    check("L11 without the bags' callbacks as well", standing == STATE.UNAVAILABLE, standing)
    standing = enabledWithout(refusing("UNIT_SPELLCAST_SENT"))
    check("L11 without the event for aims it runs", standing == STATE.ENABLED, standing)
    ns.Registry.SetEnabled(LOG, false)
    ns.Registry.SetEnabled(LOG, true)
    ns.Registry.SetEnabled("fiveSecondRule", true)
end

-- B: its window and its button -----------------------------------------------------------------------------------------------------

local function logView()
    return ns.FightLog.Inspect()
end

local function frames(count)
    for _ = 1, count do
        HARNESS.frame()
    end
end

local function openBag()
    ContainerFrameCombinedBags:Show()
    frames(3)
end

local function closeBag()
    ContainerFrameCombinedBags:Hide()
    frames(3)
end

local function windowLine(row)
    local parts = {}
    for index, text in ipairs(logView().window.lines[row]) do
        parts[index] = text.text
    end
    return concat(parts, "|")
end

local function fillStore(count, changes)
    ns.FightStore.Clear()
    for index = 1, count do
        ns.FightStore.Add(copyWith(SAVED_FIGHT, copyWith({ at = HARNESS.epoch - (count - index) * 60, seconds = index }, changes)))
    end
end

local function firstLength()
    return logView().window.lines[1][2].text
end

local function theWindow()
    local PLACE, SIGNAL = ns.FightLog.PLACE, ns.FightLog.SIGNAL
    local button, window = logView().button, logView().window
    HARNESS.setParty({ { name = "Anna", surname = "Partner", online = true } })
    HARNESS.fire("GROUP_ROSTER_UPDATE")
    frames(2)
    check("B1 no button while the bags are closed", not button.frame.shown)
    openBag()
    -- The share box learns of the party as it is laid out itself, and the button's own look finds it.
    seconds(1.25)
    local share = ns.QuestShare.Inspect().box.frame
    check("B1 under the share box in a party, as wide as it", button.frame.shown and share.shown and button.frame.points[1][2] == share
        and button.frame.points[1][1] == "TOPLEFT" and button.frame.points[1][3] == "BOTTOMLEFT" and button.frame.points[1][5] == -8
        and button.frame.points[2][1] == "TOPRIGHT" and button.frame.points[2][2] == share)
    HARNESS.setParty({})
    HARNESS.group = "Solo"
    HARNESS.fire("GROUP_ROSTER_UPDATE")
    seconds(2.25)
    local scan = ns.AuctionScan.Inspect().boxFrame
    check("B1 under the scan box alone", button.frame.points[1][2] == scan and #button.frame.points == 2)
    for _, featureId in ipairs({ "auctionScan", "trinketBox", "questShare", "equippedSkills", "settingsWindow" }) do
        ns.Registry.SetEnabled(featureId, false)
    end
    seconds(1.25)
    check("B1 at the bags' corner with the others off", #button.frame.points == 1 and button.frame.points[1][1] == "TOPRIGHT"
        and button.frame.points[1][2] == ContainerFrameCombinedBags and button.frame.points[1][3] == "TOPLEFT"
        and button.frame.width == 96, button.frame.points[1][1])
    for _, featureId in ipairs({ "auctionScan", "trinketBox", "questShare", "equippedSkills", "settingsWindow" }) do
        ns.Registry.SetEnabled(featureId, true)
    end

    local moves = {}
    for _, place in ipairs({ PLACE.HIDDEN, PLACE.BESIDE_BUTTON, PLACE.CENTRE }) do
        for _, signal in ipairs({ SIGNAL.CLICK, SIGNAL.COMMAND, SIGNAL.BUTTON_GONE }) do
            for _, shown in ipairs({ true, false }) do
                moves[#moves + 1] = ns.FightLog.NextPlace(place, signal, shown):sub(1, 1)
            end
        end
    end
    check("B2 where it goes from everywhere", concat(moves) == "BBBCHH" .. "HHHHHH" .. "HHHHCC", concat(moves))

    ns.FightStore.Clear()
    HARNESS.click(button.click)
    check("B3 a click opens it beside the button", window.frame.shown and window.frame.points[1][1] == "TOPRIGHT"
        and window.frame.points[1][2] == button.frame and window.frame.points[1][3] == "TOPLEFT" and window.frame.points[1][4] == -8
        and window.frame.strata == "HIGH" and window.frame.clamped)
    check("B7 no fights: it says so", window.nothing.text == "No fights yet. One of ten seconds or more is kept when it ends."
        and window.count.text == "0 of 50" and windowLine(1) == "|||||||", window.nothing.text)
    HARNESS.mob("nameplate1")
    HARNESS.realDates = true
    begin()
    seconds(10)
    finish()
    check("B6 a fight that is kept while it is open shows at once", window.count.text == "1 of 50" and window.nothing.text == ""
        and firstLength() == "0:10", firstLength())
    clean()
    HARNESS.click(button.click)
    check("B2 a second click closes it", not window.frame.shown and logView().place == PLACE.HIDDEN)
    HARNESS.click(button.click)
    closeBag()
    check("B2 the button goes with the bags, and the window with it", not button.frame.shown and not window.frame.shown)
    slash("fights")
    check("B3 by command with the bags closed: in the middle", window.frame.shown and window.frame.points[1][1] == "CENTER"
        and window.frame.points[1][2] == UIParent)
    openBag()
    closeBag()
    check("B2 and there it stays when the bags close", window.frame.shown)
    slash("fights")
    check("B2 the command closes it", not window.frame.shown)
    openBag()
    slash("fights")
    check("B3 by command with the button on screen: beside it", window.frame.points[1][2] == button.frame)
    setSetting(LOG, "showFightButton", false)
    check("B9 its setting off: no button", not button.frame.shown)
    check("B2 and a window beside it goes too", not window.frame.shown and logView().place == PLACE.HIDDEN)
    slash("fights")
    check("B9 and the command still works", window.frame.shown and window.frame.points[1][1] == "CENTER")
    slash("fights")
    setSetting(LOG, "showFightButton", true)
    check("B9 on again, it is back", button.frame.shown)

    ns.FightStore.Clear()
    ns.FightStore.Add(copyWith(SAVED_FIGHT, { at = HARNESS.epoch - 3 * 86400, seconds = 754.4, most = 3, adds = 2, died = true }))
    ns.FightStore.Add(copyWith(SAVED_FIGHT, {
        at = HARNESS.epoch, seconds = 92.39, most = 2, runners = 2, gotAway = 2, offence = 3276, heals = 496, hammers = 522, low = 23.4,
        taken = 5021,
    }))
    HARNESS.click(button.click)
    local now, before = os.date("!%H:%M", HARNESS.epoch), os.date("!%d %b", HARNESS.epoch - 3 * 86400)
    check("B4 a fight of today", windowLine(1) == now .. "|1:32|2|0|2, 2|3,276 · 496 · 522|23 s|5,021", windowLine(1))
    check("B4 an older one, and a dash for a damage that is not known", windowLine(2) == before .. "|12:34 died|3|2|0, 0|0 · 0 · 0|0 s|\226\128\148",
        windowLine(2))
    local white, red = window.lines[1][1].textColor, window.lines[2][1].textColor
    check("B8 a death in red", white[2] == 1 and red[1] == 1 and red[2] < 0.5 and window.lines[2][8].textColor[2] < 0.5, red[2])
    HARNESS.realDates = false

    local seen = {}
    for _, count in ipairs({ 3, 15, 50 }) do
        fillStore(count)
        ns.FightLog.Redraw()
        local steps = { firstLength() }
        for _, notch in ipairs({ 1, -1, -1 }) do
            HARNESS.wheel(window.frame, notch)
            steps[#steps + 1] = firstLength()
        end
        for _ = 1, 20 do
            HARNESS.wheel(window.frame, -1)
        end
        steps[#steps + 1] = firstLength()
        HARNESS.wheel(window.frame, 1)
        steps[#steps + 1] = firstLength()
        for _ = 1, 20 do
            HARNESS.wheel(window.frame, 1)
        end
        steps[#steps + 1] = firstLength()
        seen[#seen + 1] = concat(steps, " ")
    end
    check("B5 three fights, or fifteen, do not scroll", seen[1] == ("0:03 "):rep(6) .. "0:03" and seen[2] == ("0:15 "):rep(6) .. "0:15",
        seen[1] .. " / " .. seen[2])
    check("B5 fifty do, three lines a notch, and stop at both ends", seen[3] == "0:50 0:50 0:47 0:44 0:15 0:18 0:50", seen[3])
    check("B4 newest first", firstLength() == "0:50" and window.lines[15][2].text == "0:36", window.lines[15][2].text)

    check("B10 the button has a click and no other script", button.click.scripts.OnClick ~= nil and button.click.scripts.OnEnter == nil
        and button.click.scripts.OnLeave == nil and button.click.mouse and button.click.clicksRegistered[1] == "LeftButtonUp"
        and not button.frame.mouse and next(button.frame.scripts) == nil)
    check("B10 the window takes the wheel and no click", window.frame.mouseWheel and not window.frame.mouse
        and window.frame.scripts.OnMouseWheel ~= nil and window.frame.scripts.OnEnter == nil and window.frame.scripts.OnLeave == nil)
    HARNESS.click(button.click)
    closeBag()
end

-- D: commands ------------------------------------------------------------------------------------------------------------------------

-- Every counter of the phase's, as one text.
local function everyCounter()
    local parts = {}
    for _, owner in ipairs({ "fightWatch", "paladinKit", GAUGE, MARKERS, LOG, "fightStore" }) do
        local names = {}
        for name, value in pairs(ns.Diagnostics.CountersFor(owner)) do
            names[#names + 1] = name .. "=" .. value
        end
        table.sort(names)
        parts[#parts + 1] = owner .. ": " .. concat(names, " ")
    end
    return concat(parts, "; ")
end

local function theCommands()
    ns.FightStore.Clear()
    ns.FightStore.LearnRunnerKind(3244)
    local before = everyCounter()
    HARNESS.usable = "hidden"
    local usable, asked = C_Spell.IsSpellUsable, 0
    C_Spell.IsSpellUsable = function(...)
        asked = asked + 1
        return usable(...)
    end
    local report = said("gauge")
    check("D1 without a fight", has(report, "posture gauge: on") and has(report, "runner markers: on, 0 on nameplates")
        and has(report, "fight: no fight") and has(report, "HolyLight 10329 for 580") and has(report, "HammerOfJustice 10308 for 90")
        and has(report, "kinds known to run: 1") and has(report, "sweeps="), report)
    check("D1 it asks nothing of the client", asked == 0, asked)
    C_Spell.IsSpellUsable, HARNESS.usable = usable, nil
    report = said("fights last")
    check("D2 no fight yet", has(report, "no fights yet") and has(report, "recorded="), report)
    check("D4 neither moves a counter", everyCounter() == before)

    HARNESS.mob("nameplate1")
    begin()
    seconds(6)
    HARNESS.mob("nameplate2")
    HARNESS.flee(SOUL_EATER)
    looks()
    before = everyCounter()
    report = said("gauge")
    check("D1 in one", has(report, "a fight of 0:06: 2 on you, 1 uninvited, 0 may run; runs 1, one going on; RunningPressed 3·3·0; mana Enough, answer Ready")
        and has(report, "2 on nameplates"), report)
    check("D4 nor does it in a fight", everyCounter() == before)
    seconds(4)
    finish()
    clean()
    HARNESS.realDates = true
    report = said("fights last")
    HARNESS.realDates = false
    check("D2 the newest one, with its rows", has(report, "0:11 long: 2 on you at most, 1 uninvited, 1 ran, 0 got away")
        and has(report, "0 on attacks, 0 on heals, 0 on hammers; low for 0 s; damage taken not known")
        and has(report, "rows: Pulled 0:06, RunningPressed 0:04"), report)
    HARNESS.instance = true
    begin()
    check("D1 resting", has(said("gauge"), "fight: resting, in an instance"))
    clean()

    openBag()
    slash("fights")
    local window = logView().window
    check("D3 (an open log)", window.count.text == "1 of 50", window.count.text)
    report = said("fights clear")
    check("D3 clear forgets the fights, and an open log says so", has(report, "cleared 1 fight") and window.count.text == "0 of 50"
        and window.nothing.text ~= "" and ns.FightStore.RunnerKindCount() == 1, report)
    report = said("fights forget")
    check("D3 forget forgets the kinds", has(report, "forgot 1 kind that run") and ns.FightStore.RunnerKindCount() == 0, report)
    check("D2 another word gets the usage", has(said("fights yesterday"), "/pa fights [last | clear | forget]"))
    before = counter(LOG, "opens")
    slash("fights")
    slash("fights")
    check("D4 opening it is counted", counter(LOG, "opens") == before + 1, counter(LOG, "opens") - before)
    slash("fights")
    closeBag()
    local help = said("help")
    check("D5 both are in the help", has(help, "/pa gauge ") and has(help, "/pa fights [last|clear|forget]"))
    ns.Registry.SetEnabled(GAUGE, false)
    ns.Registry.SetEnabled(LOG, false)
    check("D1 turned off", has(said("gauge"), "posture gauge: off") and has(said("fights"), "the fight log is off"))
    ns.Registry.SetEnabled(GAUGE, true)
    ns.Registry.SetEnabled(LOG, true)
end

-- The files of the addon are compiled before this one runs.
local forbiddenBefore = HARNESS.forbidden

-- X, H, V ------------------------------------------------------------------------------------------------------------------------------

local function never()
    check("X1 nothing forbidden was called", HARNESS.forbidden == forbiddenBefore and HARNESS.cvarWrites == 0,
        concat(HARNESS.forbiddenNames, " ", forbiddenBefore + 1))
    local counters = {}
    for _, owner in ipairs({ "fightWatch", "paladinKit", GAUGE, MARKERS, LOG, "fightStore" }) do
        counters[owner] = ns.Diagnostics.CountersFor(owner)
    end
    check("X2 nothing hidden is saved or counted", not hiddenIn(PersonalAddonFights, {}) and not hiddenIn(counters, {}))
    check("X3 no fight made a frame", HARNESS.framesCreatedInCombat == framesAtStart, HARNESS.framesCreatedInCombat - framesAtStart)

    local frame, ClientRead = CreateFrame("Frame"), ns.ClientRead
    local outcome, hidden = ClientRead.Pass(frame.SetAlpha, frame, nil, 1, function() return HARNESS.hidden(0.5) end)
    check("H1 a hidden number of the harness's is hidden to ClientRead", outcome == ClientRead.SHOWN and hidden == true
        and HARNESS.revealed(frame.alpha) == 0.5
        and ClientRead.Call(function() return HARNESS.hidden(0.5) end, "number") == ClientRead.WITHHELD and not pcall(function()
            return HARNESS.hidden(1) + 1
        end))
end

-- The sessions ----------------------------------------------------------------------------------------------------------------------------

local function mainSession()
    HARNESS.paladin()
    local book = HARNESS.bookOrder
    HARNESS.bookOrder = {}
    HARNESS.cvarWrites = 0
    login()
    check("the three features are on", featureState(GAUGE) == STATE.ENABLED and featureState(MARKERS) == STATE.ENABLED
        and featureState(LOG) == STATE.ENABLED, select(2, ns.Registry.State(GAUGE)))
    followFights()
    check("K2 an empty book at login: no kit, counted", next(kit().costliest) == nil and kit().stale and counter("paladinKit", "bookUnread") >= 1)
    HARNESS.bookOrder = book
    HARNESS.fire("SPELLS_CHANGED")
    begin()
    check("K2 known from the next fight's first look", kit().costliest.HolyLight == HEAL and not kit().stale, kit().costliest.HolyLight)
    clean()
    framesAtStart = HARNESS.framesCreatedInCombat
    castCosts()
    theStore()
    theKit()
    attackersCase()
    runsCase()
    kindsCase()
    edgesCase()
    thePips()
    theRecordedFights()
    theGauge()
    theGaugesPlace()
    theMarkers()
    theLog()
    theWindow()
    theCommands()
    platesCase()
    faultsCase()
    never()
end

local function reloadSession()
    HARNESS.paladin()
    HARNESS.playerInCombat = true
    HARNESS.mob("nameplate1")
    login()
    looks()
    check("W22 after a /reload in a fight, the fight is open and its mobs belong to the pull", fight() and fight().attackersNow == 1
        and fight().adds == 0 and fight().whole == false and ns.PostureGauge.Inspect().frame.shown)
    seconds(20)
    local half
    local times = kept(function() half = counted(LOG, "halfSeen", finish) end)
    check("L10 what is left of it is not kept, counted", times == 0 and half == 1 and #ns.FightStore.Fights() == 0, half)
    times = kept(function()
        begin()
        seconds(10)
        finish()
    end)
    check("L10 and the one after it is", times == 1 and #ns.FightStore.Fights() == 1, times)
end

local function badSavedSession()
    HARNESS.paladin()
    PersonalAddonFights = "nonsense"
    login()
    local text = concat(HARNESS.chat, "\n")
    check("S6 an unreadable store: empty, one line, counted", #ns.FightStore.Fights() == 0 and counter("fightStore", "resetsOnBind") == 1
        and occurrences(text, "the saved fight log was unreadable") == 1 and type(PersonalAddonFights) == "table")
    local outcomes = {}
    for _, saved in ipairs({ { formatVersion = 2, fights = {}, runnerKinds = {} }, { formatVersion = 1, runnerKinds = {} },
            { formatVersion = 1, fights = {} } }) do
        local _, outcome = storeFrom(saved)
        outcomes[#outcomes + 1] = outcome
    end
    check("S6 another version, and no tables of fights or kinds, as well", concat(outcomes, " ") == "Reset Reset Reset", concat(outcomes, " "))
    PersonalAddonFights = ns.FightStore.Inspect().store
    HARNESS.mob("nameplate1")
    begin()
    seconds(10)
    finish()
    check("S6 and a fight is kept after it", #ns.FightStore.Fights() == 1 and #PersonalAddonFights.fights == 1)
end

local function otherSession()
    HARNESS.locale = "deDE"
    local mark = #HARNESS.chat
    login()
    local text = chatSince(mark)
    local _, gaugeReason = ns.Registry.State(GAUGE)
    check("O1 another class: the gauge and the log are unavailable, with the reason", featureState(GAUGE) == STATE.UNAVAILABLE
        and featureState(LOG) == STATE.UNAVAILABLE and gaugeReason == "for paladins only, for now", gaugeReason)
    check("O1 and chat says nothing of it", not has(text, "posture gauge") and not has(text, "fight log"), text)
    local _, markerReason = ns.Registry.State(MARKERS)
    check("O2 another language: the markers as well, said once", featureState(MARKERS) == STATE.UNAVAILABLE
        and markerReason == "the game's flee message is read in English" and occurrences(text, "the runner markers are off") == 1, markerReason)
    local report = said("gauge")
    check("D1 as another class", has(report, "posture gauge: unavailable: for paladins only, for now") and has(report, "HolyLight not known"),
        report)

    HARNESS.locale = "enUS"
    loadUI()
    login()
    check("O2 on an English client they run", featureState(MARKERS) == STATE.ENABLED, featureState(MARKERS))
    HARNESS.mob("nameplate1", { health = 0.1 })
    begin()
    check("O2 LOW for every class", tag("nameplate1") == "LOW", tag("nameplate1"))
    HARNESS.units.nameplate1.distance = 20
    HARNESS.flee(SOUL_EATER)
    seconds(16)
    check("O2 a run is followed by the items", fight().running and fight().runs[1].gotAway and tag("nameplate1") == "RUN")
    HARNESS.units.nameplate1.distance = 3
    looks()
    check("O2 and is over when the runner is back", not fight().running and counter("fightWatch", "reachUnread") == 0)
    HARNESS.itemsLoaded = false
    HARNESS.flee(SOUL_EATER)
    seconds(14.75)
    local on = fight().running
    looks()
    check("O2 without the items, at 15 seconds", on and not fight().running and counter("fightWatch", "reachUnread") > 0)
    check("O1 the kit of another class counts nothing", counter("paladinKit", "manaUnread") == 0 and counter("paladinKit", "answerUnread") == 0
        and fight().mana == "Unread" and fight().answer == "Unread")
    clean()
end

local function noApiSession()
    HARNESS.expectedFaults = { "damageBreakdown" }
    HARNESS.paladin()
    C_CurveUtil, C_DamageMeter = nil, nil
    C_SpellBook.GetNumSpellBookSkillLines, C_SpellBook.GetSpellBookSkillLineInfo, C_SpellBook.GetSpellBookItemInfo = nil, nil, nil
    login()
    local _, reason = ns.Registry.State(MARKERS)
    check("O3 without curves the markers are unavailable", featureState(MARKERS) == STATE.UNAVAILABLE
        and reason == "this client cannot draw from a mob's health", reason)
    check("O3 the gauge and the log run", featureState(GAUGE) == STATE.ENABLED and featureState(LOG) == STATE.ENABLED)
    HARNESS.mob("nameplate1", { health = 0.1 })
    begin()
    check("O3 its warning dark, mana and answer unread", ns.PostureGauge.Inspect().frame.shown and not warned() and drawn() == "105"
        and fight().mana == "Unread" and fight().answer == "Unread" and counter(GAUGE, "drawsRefused") == 0, drawn())
    seconds(10)
    finish()
    seconds(3)
    check("O3 a fight is kept without its damage, and that is no failure", #ns.FightStore.Fights() == 1 and newest().taken == nil
        and counter(LOG, "takenUnread") == 0)
end

local function refusedSession()
    HARNESS.expectedFaults = { "threatPanel", "fiveSecondRule", "damageBreakdown", "upkeep" }
    HARNESS.paladin()
    HARNESS.refusedEvents.PLAYER_REGEN_ENABLED = true
    login()
    local standings, reasons = {}, {}
    for index, featureId in ipairs({ GAUGE, MARKERS, LOG }) do
        standings[index], reasons[index] = ns.Registry.State(featureId)
    end
    check("W29 a client that does not say when a fight ends: all three unavailable, with the reason",
        concat(standings, " ") == ("UNAVAILABLE "):rep(2) .. "UNAVAILABLE"
        and concat(reasons, "; ") == ("this client does not say when a fight begins or ends; "):rep(2) .. "this client does not say when a fight begins or ends",
        concat(standings, " "))
    check("W29 nobody follows, and nothing is subscribed", ns.FightWatch.Inspect().followers == 0
        and ns.Dispatch.SubscriptionCount("fightWatch") == 0)
    local following, reason = ns.FightWatch.Follow("spy", {})
    check("W29 one that is refused is left out by the watch itself", following == nil and reason ~= nil
        and ns.FightWatch.Inspect().followers == 0 and ns.Dispatch.SubscriptionCount("fightWatch") == 0, ns.FightWatch.Inspect().followers)
    HARNESS.mob("nameplate1")
    begin()
    check("W29 and no timer starts", not ns.FightWatch.Inspect().ticking and fight() == nil)
end

local SESSIONS = {
    ["phase32"] = mainSession,
    ["phase32-reload"] = reloadSession,
    ["phase32-badsaved"] = badSavedSession,
    ["phase32-other"] = otherSession,
    ["phase32-noapi"] = noApiSession,
    ["phase32-refused"] = refusedSession,
}

check("V1 the version is Phase 32's", ns.VERSION == "1.22.0-phase32", ns.VERSION)
-- The body runs under xpcall, so a breakage that raises still reports the checks before it, and says where.
local bodyOk, bodyError = xpcall(SESSIONS[SESSION], debug.traceback)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ---------------------------------------------------------------------------------------------------------------------------------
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
