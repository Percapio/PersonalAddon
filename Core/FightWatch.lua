-- Core/FightWatch.lua
-- Who attacks the player outdoors, how strong each is, who joined uninvited and who runs, and how much of what the player
-- can take that is, told to the features that follow it: the posture gauge, the runner markers and the fight log
-- (Architecture/20270101-Phase32.md section 6; 20270101-Phase33.md section 6).
--
-- LOOKED AT FOUR TIMES A SECOND, IN A FIGHT ONLY. A look reads the nameplates and asks each fighting mob for the
-- player's threat on it. What happens between two looks the event handlers only record (README rules 1, 5 and 9), and
-- the next look takes up. Outside a fight there is no timer, and in an instance a look asks only whether the fight is
-- over (D18).
--
-- A MOB'S HEALTH IS SECRET, so nothing here knows who is about to run. The features light their frames from a curve of
-- one step, StepCurve, at a health that only the game reads (section 3.1). One step of the target's health Hammer of
-- Wrath tells: once it can finish a mob, that mob counts a quarter in this fight (20270101-Phase33.md, D17).
--
-- THE SCORE IS Core/FightScore.lua's, and what is left to the player Core/PaladinKit.lua's. The watch asks both at every
-- look, and keeps whether the gauge says RUN.
--
-- A RUN. The game says that a mob of some name runs, and never which one. So every mob of that name on the player is a
-- runner (D10), and a run is over once all of them are dead, back, or out of time (D11).
--
-- WHOSE FAULT. An error in a listener faults its own feature. One in the watch costs that look or that event, and no
-- feature: the next look starts from what the client says then, so nothing broken is carried over.

local ADDON_NAME, ns = ...

local FightWatch = {}
ns.FightWatch = FightWatch

local type, pairs, ipairs, pcall, tostring, format = type, pairs, ipairs, pcall, tostring, string.format
local concat, remove, sort, floor, min, huge = table.concat, table.remove, table.sort, math.floor, math.min, math.huge

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local Threat, PaladinKit, FightStore, FightScore = ns.Threat, ns.PaladinKit, ns.FightStore, ns.FightScore

-- The name the watch subscribes and counts under: it is substrate, not a feature.
local OWNER = "fightWatch"

-- Whose setting says what the player can take with everything ready.
local LIMIT_FEATURE, LIMIT_KEY = "postureGauge", "fullLimit"

-- Whether a mob is of the type that may run before one of its kind has.
local CREATURE = { HUMANOID = "Humanoid", OTHER = "Other", UNREAD = "Unread" }

local FAULT_LINE = "following a fight raised an error, which was skipped; /pa diag shows it"

-- The mobs /pa gauge names.
local MOBS_NAMED = 8

local COUNTER_NAMES = {
    "fights", "sweeps", "sweepFaults", "eventFaults", "rested", "instanceUnread", "endedUnannounced", "combatUnread",
    "platesUnread", "guidUnread", "guidUnparsed", "nameUnread", "typeUnread", "mobsOverCap", "emotesFlee", "emotesOther",
    "emotesUnread", "emotesNotOurs", "inboxFull", "runsOverCap", "reachUnread", "kindsLearned", "enemyPlatesOff",
    "rankUnread", "levelUnread", "powerUnread", "poolUnread", "ownLevelUnread", "castUnread",
    "threatReadsPlain", "threatReadsAbsent", "threatReadsWithheld", "filterReadsWithheld", "platesWithoutToken",
}
FightWatch.COUNTER_NAMES = COUNTER_NAMES

local state = {
    -- { featureId, listener, live }, in the order they came.
    followers = {},
    -- There is a ticker from the start of a fight to the look that ends it.
    ticker = nil,
    generation = 0,
    -- When the client said that the fight began and, until the next look, that it ended.
    beganAt = nil,
    endedAt = nil,
    -- Whether the fight was under way when the watch came on, as after a /reload.
    found = false,
    -- The fight under way; nil before its first look, and while the watch rests.
    fight = nil,
    resting = false,
    -- The flee messages since the last look: { at, name }.
    inbox = {},
    faultNoted = false,
    breakCurve = nil,
}

-- Reused by every look, so a warm one allocates nothing. Bounded by the nameplates the client shows at once.
local plateFrames, plateTokens = {}, {}

local function counters()
    return ns.Diagnostics.CountersFor(OWNER)
end

local function bump(name)
    ns.Diagnostics.Bump(counters(), name)
end

-- Telling the followers -----------------------------------------------------------------------------------------

-- Tells every follower. One that is released on the way, by itself or by the one before it, hears nothing.
local function tell(what, ...)
    local followers = {}
    for index, follower in ipairs(state.followers) do
        followers[index] = follower
    end
    for _, follower in ipairs(followers) do
        local heard = follower.live and follower.listener[what]
        if heard then
            local ok, err = ns.Isolation.Call(heard, ...)
            if not ok then
                ns.Registry.Fault(follower.featureId, "raised following a fight", err)
            end
        end
    end
end

-- Who is attacking (section 6.2) --------------------------------------------------------------------------------

-- A mob's name, or nil while the client has none for it (premise UNIT-NAME-PLACEHOLDER).
local function readName(token)
    local kind, name = ClientRead.Call(_G.UnitName, "string", token)
    if kind ~= PLAIN or name == "" then
        return nil
    end
    local placeholderKind, placeholder = ClientRead.Classify(_G.UNKNOWNOBJECT, "string")
    if placeholderKind == PLAIN and name == placeholder then
        return nil
    end
    return name
end

local function readCreatureType(token)
    local kind, creatureType = ClientRead.Call(_G.UnitCreatureType, "string", token)
    if kind ~= PLAIN then
        bump("typeUnread")
        return CREATURE.UNREAD
    end
    return creatureType == ns.HUMANOID_TYPE and CREATURE.HUMANOID or CREATURE.OTHER
end

-- Counts once what did not read of a mob, however long it does not.
local function countOnce(attacker, counterName)
    if not attacker.counted[counterName] then
        attacker.counted[counterName] = true
        bump(counterName)
    end
end

-- Whether a mob is a caster: true, false, or nil while its kind of power does not read. One that casts has mana, and the
-- other kinds of mob have none (D7; the user, 2027-01-01). A mob without any might still be of that kind, so a plain 0
-- for the most it can have says no; when the client hides that, the kind alone decides.
local function readCaster(attacker)
    local kind, power = ClientRead.Call(_G.UnitPowerType, "number", attacker.token)
    if kind ~= PLAIN then
        countOnce(attacker, "powerUnread")
        return nil
    elseif power ~= ns.POWER_TYPE_MANA then
        return false
    end
    local poolKind, pool = ClientRead.Call(_G.UnitPowerMax, "number", attacker.token, ns.POWER_TYPE_MANA)
    if poolKind ~= PLAIN then
        countOnce(attacker, "poolUnread")
        return true
    end
    return pool > 0
end

-- What makes a mob strong: its rank by the client's word, its level, and whether it casts (20270101-Phase33.md section
-- 6.1). None of them changes in a fight, so each is read until it reads, and no longer.
local function readStrength(attacker)
    local strength, token = attacker.strength, attacker.token
    if strength.rank == nil then
        local kind, rank = ClientRead.Call(_G.UnitClassification, "string", token)
        if kind == PLAIN then
            strength.rank = rank
        else
            countOnce(attacker, "rankUnread")
        end
    end
    if strength.level == nil then
        local kind, level = ClientRead.Call(_G.UnitLevel, "number", token)
        if kind == PLAIN then
            strength.level = level
        else
            countOnce(attacker, "levelUnread")
        end
    end
    if strength.caster == nil then
        strength.caster = readCaster(attacker)
    end
end

-- The plate of the player's target, compared with a mob's by identity. Nil without one.
local function readTargetPlate()
    local api = _G.C_NamePlate
    local kind, plate = ClientRead.Call(type(api) == "table" and api.GetNamePlateForUnit or nil, "table", "target")
    return kind == PLAIN and plate or nil
end

-- A mob that joins. Planned when it joins with the pull, or is the player's target as it joins; any other is an add
-- (D6).
local function newAttacker(key, knownByToken, token, isTarget, fight, now)
    local reading, npcId = ns.UnitIdentity.NpcIdFor(token)
    if reading == ns.UnitIdentity.READING.UNPARSED then
        bump("guidUnparsed")
    end
    if reading ~= ns.UnitIdentity.READING.RESOLVED then
        npcId = nil
    end
    local name, creatureType = readName(token), readCreatureType(token)
    if not name then
        bump("nameUnread")
    end
    local planned = now - fight.startedAt <= ns.FIGHT_OPENING_SECONDS or isTarget
    if not planned then
        fight.adds = fight.adds + 1
    end
    return {
        key = key,
        knownByToken = knownByToken,
        name = name,
        npcId = npcId,
        creatureType = creatureType,
        joinedAt = now,
        planned = planned,
        mayRun = creatureType == CREATURE.HUMANOID or FightStore.IsRunnerKind(npcId),
        strength = { finishable = false },
        counted = {},
        onPlayer = false,
        dead = false,
        running = false,
    }
end

-- Brings the fight's mobs to what the nameplates show now.
-- post: a mob met for the first time joins when the player holds it, at TANKING_STATUS or above: one can be on the
--       player's threat list and fight somebody else. A mob of the fight keeps its plate whoever it is on, so that a
--       runner somebody else takes is still followed, and has none while it is on no plate. fight.target is the player's
--       target, whoever it fights, when it is on a plate and fighting; else nil
local function readAttackers(fight, now)
    for _, attacker in pairs(fight.mobs) do
        attacker.onPlayer, attacker.token, attacker.plate = false, nil, nil
    end
    fight.target = nil
    local targetPlate = readTargetPlate()
    local count, refusal = Threat.ReadPlates(plateFrames, plateTokens, counters())
    if refusal then
        bump("platesUnread")
        ns.Log.Once("fightwatch:noplatelist", format(
            "the client gave no nameplate list (%s), so no mob is counted in a fight", refusal))
    end
    for index = 1, count do
        local token, plate = plateTokens[index], plateFrames[index]
        if Threat.IsFighting(token, counters()) then
            local guidKind, guid = ClientRead.Call(_G.UnitGUID, "string", token)
            if guidKind ~= PLAIN then
                bump("guidUnread")
            end
            local key = guidKind == PLAIN and guid or token
            if plate == targetPlate then
                fight.target = { key = key, token = token, plate = plate, castable = false }
            end
            local statusKind, status = Threat.ReadStatus("player", token, counters())
            local onPlayer = statusKind == PLAIN and status >= ns.TANKING_STATUS
            local attacker = fight.mobs[key]
            if not attacker and onPlayer then
                if fight.mobCount >= ns.FIGHT_MOBS_CAPACITY then
                    bump("mobsOverCap")
                else
                    attacker = newAttacker(key, guidKind ~= PLAIN, token, plate == targetPlate, fight, now)
                    fight.mobs[key], fight.mobCount = attacker, fight.mobCount + 1
                end
            end
            if attacker then
                -- A mob that died stays dead, though its plate may stand for a moment longer.
                attacker.onPlayer, attacker.token, attacker.plate = onPlayer and not attacker.dead, token, plate
                attacker.name = attacker.name or readName(token)
                readStrength(attacker)
            end
        end
    end
end

-- Runs (section 6.3) ----------------------------------------------------------------------------------------------

-- When every runner is of one known kind that is no humanoid, that kind runs: from now on its mobs may (D9). Humanoids
-- may already.
local function learnFrom(run)
    local first = run.runners[1].attacker
    for _, runner in ipairs(run.runners) do
        if runner.attacker.npcId ~= first.npcId then
            return
        end
    end
    if first.npcId and first.creatureType == CREATURE.OTHER
            and FightStore.LearnRunnerKind(first.npcId) == FightStore.LEARN.LEARNED then
        bump("kindsLearned")
    end
end

-- Turns the messages since the last look into runs, each with every mob of its name on the player.
local function takeMessages(fight)
    local messages = state.inbox
    state.inbox = {}
    for _, message in ipairs(messages) do
        local runners = {}
        for _, attacker in pairs(fight.mobs) do
            if attacker.onPlayer and attacker.name == message.name then
                runners[#runners + 1] = { attacker = attacker, over = false }
            end
        end
        if #runners == 0 then
            bump("emotesNotOurs")
        elseif #fight.runs >= ns.FIGHT_RUNS_CAPACITY then
            bump("runsOverCap")
        else
            local run = { at = message.at, runners = runners, gotAway = false, over = false }
            fight.runs[#fight.runs + 1] = run
            learnFrom(run)
            for _, attacker in pairs(fight.mobs) do
                attacker.mayRun = attacker.mayRun or FightStore.IsRunnerKind(attacker.npcId)
            end
        end
    end
end

-- Follows one runner of a run. Returns whether its run is over.
local function followRunner(run, attacker, now)
    local age = now - run.at
    if attacker.dead or age >= ns.RUN_LONGEST_SECONDS then
        return true
    end
    if not attacker.token then
        return false
    end
    local kind, within = PaladinKit.InReach(attacker.token)
    if kind ~= PLAIN then
        bump("reachUnread")
        return age >= ns.RUN_UNSEEN_SECONDS
    end
    if not within then
        run.gotAway = true
    end
    return within and age >= ns.RUN_SHORTEST_SECONDS
end

-- post: fight.running while any run goes on
local function followRuns(fight, now)
    fight.running = false
    for _, attacker in pairs(fight.mobs) do
        attacker.running = false
    end
    for _, run in ipairs(fight.runs) do
        if not run.over then
            run.over = true
            for _, runner in ipairs(run.runners) do
                if not runner.over then
                    runner.over = followRunner(run, runner.attacker, now)
                    if not runner.over then
                        run.over, runner.attacker.running = false, true
                    end
                end
            end
            fight.running = fight.running or not run.over
        end
    end
end

-- A look (section 6.2) --------------------------------------------------------------------------------------------

local function stopTicker()
    if state.ticker and state.ticker.Cancel then
        state.ticker:Cancel()
    end
    state.ticker = nil
    state.generation = state.generation + 1
end

-- Nothing of a fight is kept, and there is no timer.
local function forgetFight()
    stopTicker()
    state.beganAt, state.endedAt, state.found = nil, nil, false
    state.fight, state.resting, state.inbox = nil, false, {}
end

-- The fight is over. Only one that was opened is told of: none was while the watch rested, or when it ended before its
-- first look.
local function finishFight(now)
    local fight, endedAt = state.fight, state.endedAt
    forgetFight()
    if not fight then
        return
    end
    fight.endedAt = endedAt or now
    local kind, dead = ClientRead.Call(_G.UnitIsDeadOrGhost, "boolean", "player")
    fight.died = kind == PLAIN and dead
    tell("ended", fight)
    PaladinKit.Refresh()
end

-- The first look: a fight outdoors, or rest in an instance of any kind (D18).
local function openFight()
    local kind, inside = ClientRead.Call(_G.IsInInstance, "boolean")
    if kind == PLAIN and inside then
        bump("rested")
        state.resting = true
        return
    end
    if kind ~= PLAIN then
        bump("instanceUnread")
    end
    bump("fights")
    PaladinKit.Refresh()
    PaladinKit.BeginFight()
    ns.HealingPotions.Refresh()
    Threat.EnemyPlatesOff(counters())
    state.fight = {
        whole = not state.found,
        startedAt = state.beganAt,
        startedOn = time(),
        mobs = {},
        mobCount = 0,
        attackersNow = 0,
        addsNow = 0,
        most = 0,
        adds = 0,
        runs = {},
        running = false,
        target = nil,
        -- Since when the gauge says RUN; nil while it does not.
        bailout = nil,
    }
end

-- Asks Hammer of Wrath about the target. A mob of the fight that it can finish is known to be nearly dead from then on,
-- whatever the target is later.
local function askOfTarget(fight)
    local target = fight.target
    if not target then
        return
    end
    local finishable
    finishable, target.castable = PaladinKit.TargetState()
    local attacker = fight.mobs[target.key]
    if attacker and finishable then
        attacker.strength.finishable = true
    end
end

-- The player's level now, or nil: one gained in the fight counts at once.
local function readOwnLevel()
    local kind, level = ClientRead.Call(_G.UnitLevel, "number", "player")
    if kind ~= PLAIN then
        bump("ownLevelUnread")
        return nil
    end
    return level
end

-- Counts who is on the player, and sets that against what the player can take.
-- post: score is the points of the mobs on the player that have any. While one is beyond every score, beyond, and all of
--       DEF's bars are asked for, since no sum says how much it is
local function settle(fight, now)
    local attackers, adds, score, beyond = 0, 0, 0, false
    local ownLevel = readOwnLevel()
    for _, attacker in pairs(fight.mobs) do
        if attacker.onPlayer then
            attackers = attackers + 1
            if not attacker.planned then
                adds = adds + 1
            end
            local weight = FightScore.WeightOf(attacker.strength, ownLevel)
            if weight == FightScore.BEYOND then
                beyond = true
            else
                score = score + weight
            end
        end
    end
    fight.attackersNow, fight.addsNow, fight.ownLevel = attackers, adds, ownLevel
    if attackers > fight.most then
        fight.most = attackers
    end
    fight.readiness = PaladinKit.Readiness(now)
    fight.mana = fight.readiness.mana
    fight.limit = FightScore.LimitOf(fight.readiness, ns.ConfigStore.Get(LIMIT_FEATURE, LIMIT_KEY))
    fight.score, fight.beyond = score, beyond
    fight.bars = beyond and ns.DEFENCE_BARS or FightScore.BarsFor(score, fight.limit)
    fight.bailout = FightScore.NextBailout(fight.bailout, beyond, score, fight.limit, now)
end

-- One look. An end that waits, or one that nobody announced, ends the fight; an unread answer does not.
local function look(now)
    if state.endedAt then
        finishFight(now)
        return
    end
    local kind, inCombat = ClientRead.Call(_G.UnitAffectingCombat, "boolean", "player")
    if kind ~= PLAIN then
        bump("combatUnread")
    elseif not inCombat then
        bump("endedUnannounced")
        finishFight(now)
        return
    end
    if not state.fight and not state.resting then
        openFight()
    end
    local fight = state.fight
    if not fight then
        return
    end
    bump("sweeps")
    readAttackers(fight, now)
    takeMessages(fight)
    followRuns(fight, now)
    askOfTarget(fight)
    settle(fight, now)
    tell("swept", fight, now)
end

-- An error of the watch's own: counted, and its first message in a UI load noted. The fault notes are shared by every
-- feature, and a look runs four times a second.
local function noteFault(counterName, err)
    bump(counterName)
    if not state.faultNoted then
        state.faultNoted = true
        ns.Diagnostics.NoteFault(OWNER, err)
    end
    ns.Log.OnceError("fightwatch:fault", FAULT_LINE)
end

local function startTicker()
    local generation = state.generation
    state.ticker = C_Timer.NewTicker(ns.FIGHT_SWEEP_SECONDS, function()
        if generation ~= state.generation then
            return
        end
        local ok, err = ns.Isolation.Call(look, GetTime())
        if not ok then
            noteFault("sweepFaults", err)
        end
    end)
end

-- What happens between two looks (section 6.1) ---------------------------------------------------------------------

-- A fight that begins again before its end was looked at is the same fight.
local function beginFight(found)
    if state.ticker then
        state.endedAt = nil
        return
    end
    state.beganAt, state.endedAt, state.found = GetTime(), nil, found
    startTicker()
end

local function onCombatStart()
    beginFight(false)
end

local function onCombatEnd()
    if state.ticker then
        state.endedAt = GetTime()
    end
end

-- The message has no GUID, so its name is kept until the next look, and no other text is.
local function onMonsterEmote(text, sender)
    if not state.fight then
        return
    end
    local textKind, words = ClientRead.Classify(text, "string")
    local senderKind, name = ClientRead.Classify(sender, "string")
    if textKind ~= PLAIN or senderKind ~= PLAIN then
        bump("emotesUnread")
        return
    end
    if words ~= ns.FLEE_EMOTE then
        bump("emotesOther")
        return
    end
    bump("emotesFlee")
    if #state.inbox >= ns.FLEE_INBOX_CAPACITY then
        bump("inboxFull")
        return
    end
    state.inbox[#state.inbox + 1] = { at = GetTime(), name = name }
end

local function onUnitDied(guid)
    if not state.fight then
        return
    end
    local kind, key = ClientRead.Classify(guid, "string")
    local attacker = kind == PLAIN and state.fight.mobs[key]
    if attacker then
        attacker.dead, attacker.onPlayer = true, false
    end
end

-- The mob on that plate is off the player until a look finds it again. One known by the token alone could not be told
-- from the plate's next mob, so it is forgotten, and a run of its with it. The features' frames go at once.
local function onPlateRemoved(token)
    local fight = state.fight
    if not fight then
        return
    end
    for key, attacker in pairs(fight.mobs) do
        if attacker.token == token then
            attacker.onPlayer, attacker.token, attacker.plate = false, nil, nil
            if attacker.knownByToken then
                attacker.dead = true
                fight.mobs[key], fight.mobCount = nil, fight.mobCount - 1
            end
        end
    end
    tell("plateGone", token)
end

-- The player's own casts, in a fight or before one: a tool that was just cast is spent at the next look, and a shield
-- brings Forbearance (20270101-Phase33.md section 6.2).
local function onCastSucceeded(unit, _, spellId)
    local unitKind, unitToken = ClientRead.Classify(unit, "string")
    if unitKind ~= PLAIN or unitToken ~= "player" then
        return
    end
    local spellKind, spell = ClientRead.Classify(spellId, "number")
    if spellKind ~= PLAIN then
        bump("castUnread")
        return
    end
    PaladinKit.NoteCast(spell, GetTime())
end

local SIGNALS = {
    { event = "PLAYER_REGEN_DISABLED", handler = onCombatStart, required = true },
    { event = "PLAYER_REGEN_ENABLED", handler = onCombatEnd, required = true },
    { event = "CHAT_MSG_MONSTER_EMOTE", handler = onMonsterEmote },
    { event = "UNIT_DIED", handler = onUnitDied },
    { event = "NAME_PLATE_UNIT_REMOVED", handler = onPlateRemoved },
    { event = "SPELLS_CHANGED", handler = PaladinKit.MarkStale },
    { event = "UNIT_SPELLCAST_SUCCEEDED", handler = onCastSucceeded },
}

-- The dispatcher faults the feature an event belongs to, and the watch is none: without this an error would be lost.
local function guarded(handler)
    return function(...)
        local ok, err = ns.Isolation.Call(handler, ...)
        if not ok then
            noteFault("eventFaults", err)
        end
    end
end

-- Following (section 6.5) -----------------------------------------------------------------------------------------

-- Tells a feature about fights from now on.
--
-- listener.swept(fight, now)   after every look, four times a second
-- listener.ended(fight)        fight.endedAt and fight.died are set
-- listener.plateGone(token)    inside NAME_PLATE_UNIT_REMOVED; touches frames of ours only. May be nil
--
-- pre:  the feature is being enabled and its frames are made
-- post: true; or nil and a reason when the client has no timer to look by, or will not say when a fight begins or ends.
--       The feature does not follow then, and nothing stays subscribed. The first follower brings the events and reads
--       the spellbook, and finds a fight that is under way
function FightWatch.Follow(featureId, listener)
    if type(C_Timer) ~= "table" or not ClientRead.Available(C_Timer.NewTicker) then
        return nil, "this client has no timer to follow a fight with"
    end
    state.followers[#state.followers + 1] = { featureId = featureId, listener = listener, live = true }
    if #state.followers > 1 then
        return true
    end
    for _, signal in ipairs(SIGNALS) do
        if not ns.Dispatch.Subscribe(OWNER, signal.event, guarded(signal.handler)) and signal.required then
            FightWatch.Release(featureId)
            return nil, "this client does not say when a fight begins or ends"
        end
    end
    PaladinKit.Refresh()
    local kind, inCombat = ClientRead.Call(_G.UnitAffectingCombat, "boolean", "player")
    if kind == PLAIN and inCombat then
        beginFight(true)
    end
    return true
end

-- post: the feature hears nothing more, in the middle of a round of listeners too. With the last one gone the events and
--       the timer are released, and the fight is forgotten
function FightWatch.Release(featureId)
    for index = #state.followers, 1, -1 do
        local follower = state.followers[index]
        if follower.featureId == featureId then
            follower.live = false
            remove(state.followers, index)
            if #state.followers == 0 then
                ns.Dispatch.UnsubscribeAll(OWNER)
                forgetFight()
            end
        end
    end
end

-- The fight under way, or nil. Read-only.
function FightWatch.Current()
    return state.fight
end

-- A curve of one step, for a frame to be lit by at a health that only the game reads: upTo from 0 to at, and beyond from a
-- thousandth above it. Of the type Linear, with that steep step (premise CURVE-LINEAR-TYPE; section 3.1). Nil when the
-- client has no such curves, or refuses a step of making one.
function FightWatch.StepCurve(at, upTo, beyond)
    local made, curve = pcall(function()
        local built = C_CurveUtil.CreateCurve()
        built:SetType(Enum.LuaCurveType.Linear)
        built:AddPoint(0, upTo)
        built:AddPoint(at, upTo)
        built:AddPoint(at + 0.001, beyond)
        built:AddPoint(1, beyond)
        return built
    end)
    return made and curve or nil
end

-- The one for a mob about to run: lit at RUNNER_BREAK_HEALTH and under. Made once a UI load.
function FightWatch.BreakCurve()
    if state.breakCurve == nil then
        state.breakCurve = FightWatch.StepCurve(ns.RUNNER_BREAK_HEALTH, 1, 0) or false
    end
    return state.breakCurve or nil
end

-- /pa gauge (section 12; 20270101-Phase33.md section 14) ----------------------------------------------------------------

-- The mobs on the player, the strongest first: "elite 54 caster, normal 52", and how many more.
local function describeMobs(fight)
    local mobs = {}
    for _, attacker in pairs(fight.mobs) do
        if attacker.onPlayer then
            local strength = attacker.strength
            local weight = FightScore.WeightOf(strength, fight.ownLevel)
            mobs[#mobs + 1] = {
                points = weight == FightScore.BEYOND and huge or weight,
                text = format("%s %s%s%s", strength.rank or "unread", strength.level and (strength.level > 0
                    and tostring(strength.level) or "??") or "unread", strength.caster and " caster" or "",
                    strength.finishable and " nearly dead" or ""),
            }
        end
    end
    sort(mobs, function(first, second)
        if first.points ~= second.points then
            return first.points > second.points
        end
        return first.text < second.text
    end)
    local parts = {}
    for index = 1, min(#mobs, MOBS_NAMED) do
        parts[index] = mobs[index].text
    end
    if #mobs > MOBS_NAMED then
        parts[#parts + 1] = format("and %d more", #mobs - MOBS_NAMED)
    end
    return #parts > 0 and concat(parts, ", ") or "none"
end

-- What the limit was made of at the last look: "mana Enough, LayOnHands Spent, ...", Forbearance and the escape.
local function describeReadiness(readiness, now)
    local parts, forbearance = { "mana " .. readiness.mana }, PaladinKit.ForbearanceLeft(now)
    for index, tool in ipairs(FightScore.TOOLS) do
        parts[index + 1] = tool .. " " .. readiness.tools[tool]
    end
    parts[#parts + 1] = forbearance > 0 and format("Forbearance %d s", floor(forbearance + 0.5)) or "no Forbearance"
    parts[#parts + 1] = "escape: " .. (readiness.escape or "none")
    return concat(parts, ", ")
end

-- The fight, a line a part, as the last look left it. Moves no counter.
function FightWatch.Describe(now)
    local fight = state.fight
    if state.resting then
        return { "fight: resting, in an instance" }
    elseif not fight or not fight.readiness then
        return { "fight: no fight" }
    end
    local seconds = floor(now - fight.startedAt)
    return {
        format("fight: %d:%02d long: %d on you, %d uninvited; runs %d%s", floor(seconds / 60), seconds % 60,
            fight.attackersNow, fight.addsNow, #fight.runs, fight.running and ", one going on" or ""),
        format("score %.1f%s of %.1f: %d of %d bars%s", fight.score, fight.beyond and " and one beyond any" or "",
            fight.limit, fight.bars, ns.DEFENCE_BARS, fight.bailout and ", RUN" or ""),
        "on you: " .. describeMobs(fight),
        "left: " .. describeReadiness(fight.readiness, now),
    }
end

function FightWatch.CounterLine()
    local values, parts = counters(), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

function FightWatch.Inspect()
    return {
        followers = #state.followers,
        ticking = state.ticker ~= nil,
        resting = state.resting,
        fight = state.fight,
        inbox = state.inbox,
        counters = counters(),
    }
end
