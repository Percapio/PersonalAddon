-- Core/FightWatch.lua
-- Who attacks the player outdoors, who joined uninvited and who runs, told to the features that follow it: the posture
-- gauge, the runner markers and the fight log (Architecture/20270101-Phase32.md section 6).
--
-- LOOKED AT FOUR TIMES A SECOND, IN A FIGHT ONLY. A look reads the nameplates and asks each fighting mob for the
-- player's threat on it. What happens between two looks the event handlers only record (README rules 1, 5 and 9), and
-- the next look takes up. Outside a fight there is no timer, and in an instance a look asks only whether the fight is
-- over (D18).
--
-- A MOB'S HEALTH IS SECRET, so nothing here knows who is about to run. The features light their frames from one curve,
-- BreakCurve, at a health that only the game reads (section 3.1).
--
-- A RUN. The game says that a mob of some name runs, and never which one. So every mob of that name on the player is a
-- runner (D10), and a run is over once all of them are dead, back, or out of time (D11).
--
-- WHOSE FAULT. An error in a listener faults its own feature. One in the watch costs that look or that event, and no
-- feature: the next look starts from what the client says then, so nothing broken is carried over.

local ADDON_NAME, ns = ...

local FightWatch = {}
ns.FightWatch = FightWatch

local type, pairs, ipairs, pcall, format = type, pairs, ipairs, pcall, string.format
local concat, remove, floor = table.concat, table.remove, math.floor

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local Threat, PaladinKit, FightStore = ns.Threat, ns.PaladinKit, ns.FightStore

-- The name the watch subscribes and counts under: it is substrate, not a feature.
local OWNER = "fightWatch"

-- The rows of ns.POSTURE_TABLE (section 6.4).
local ROW = {
    PULLED = "Pulled",
    PRESSED = "Pressed",
    OVERRUN = "Overrun",
    RUNNING = "Running",
    RUNNING_PRESSED = "RunningPressed",
}
FightWatch.ROW = ROW

-- Whether a mob is of the type that may run before one of its kind has.
local CREATURE = { HUMANOID = "Humanoid", OTHER = "Other", UNREAD = "Unread" }

local FAULT_LINE = "following a fight raised an error, which was skipped; /pa diag shows it"

local COUNTER_NAMES = {
    "fights", "sweeps", "sweepFaults", "eventFaults", "rested", "instanceUnread", "endedUnannounced", "combatUnread",
    "platesUnread", "guidUnread", "guidUnparsed", "nameUnread", "typeUnread", "mobsOverCap", "emotesFlee", "emotesOther",
    "emotesUnread", "emotesNotOurs", "inboxFull", "runsOverCap", "reachUnread", "kindsLearned", "enemyPlatesOff",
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

-- The pips (section 6.4) --------------------------------------------------------------------------------------

-- Which row of the posture table holds. Pure. A run outranks everything else.
function FightWatch.RowFor(attackers, adds, running)
    if running then
        return adds > 0 and ROW.RUNNING_PRESSED or ROW.RUNNING
    end
    if adds >= 2 or attackers >= 4 then
        return ROW.OVERRUN
    end
    if adds == 1 or attackers == 3 then
        return ROW.PRESSED
    end
    return ROW.PULLED
end

-- A row's pips: { sys, eng, wep }. Pure. Mana that does not read counts as enough: it raises no alarm.
function FightWatch.ShareFor(row, mana)
    return ns.POSTURE_TABLE[row][mana == PaladinKit.MANA.LOW and "low" or "normal"]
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

-- The plate of the player's target, compared with a mob's by identity. Nil without one.
local function readTargetPlate()
    local api = _G.C_NamePlate
    local kind, plate = ClientRead.Call(type(api) == "table" and api.GetNamePlateForUnit or nil, "table", "target")
    return kind == PLAIN and plate or nil
end

-- A mob that joins. Planned when it joins with the pull, or is the player's target as it joins; any other is an add
-- (D6).
local function newAttacker(key, knownByToken, token, plate, fight, now)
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
    local planned = now - fight.startedAt <= ns.FIGHT_OPENING_SECONDS or plate == readTargetPlate()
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
        onPlayer = false,
        dead = false,
        running = false,
    }
end

-- Brings the fight's mobs to what the nameplates show now.
-- post: a mob met for the first time joins when the player holds it, at TANKING_STATUS or above: one can be on the
--       player's threat list and fight somebody else. A mob of the fight keeps its plate whoever it is on, so that a
--       runner somebody else takes is still followed, and has none while it is on no plate
local function readAttackers(fight, now)
    for _, attacker in pairs(fight.mobs) do
        attacker.onPlayer, attacker.token, attacker.plate = false, nil, nil
    end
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
            local statusKind, status = Threat.ReadStatus("player", token, counters())
            local onPlayer = statusKind == PLAIN and status >= ns.TANKING_STATUS
            local attacker = fight.mobs[key]
            if not attacker and onPlayer then
                if fight.mobCount >= ns.FIGHT_MOBS_CAPACITY then
                    bump("mobsOverCap")
                else
                    attacker = newAttacker(key, guidKind ~= PLAIN, token, plate, fight, now)
                    fight.mobs[key], fight.mobCount = attacker, fight.mobCount + 1
                end
            end
            if attacker then
                -- A mob that died stays dead, though its plate may stand for a moment longer.
                attacker.onPlayer, attacker.token, attacker.plate = onPlayer and not attacker.dead, token, plate
                attacker.name = attacker.name or readName(token)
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

-- Follows one runner of a run. Returns whether its run is over, and whether the mob is within the stun's reach: true,
-- false, or nil when that does not read or the mob has no plate.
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
    return within and age >= ns.RUN_SHORTEST_SECONDS, within
end

-- post: fight.running while any run goes on, and fight.runnerInReach: nil when none does, false when every runner is
--       known to be out of reach, and true otherwise
local function followRuns(fight, now)
    fight.running, fight.runnerInReach = false, nil
    for _, attacker in pairs(fight.mobs) do
        attacker.running = false
    end
    for _, run in ipairs(fight.runs) do
        if not run.over then
            run.over = true
            for _, runner in ipairs(run.runners) do
                if not runner.over then
                    local over, within = followRunner(run, runner.attacker, now)
                    runner.over = over
                    if not over then
                        run.over, runner.attacker.running = false, true
                        fight.runnerInReach = fight.runnerInReach or within ~= false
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
    }
end

-- Counts who is on the player, and says what the fight calls for.
local function settle(fight, now)
    local attackers, adds = 0, 0
    for _, attacker in pairs(fight.mobs) do
        if attacker.onPlayer then
            attackers = attackers + 1
            if not attacker.planned then
                adds = adds + 1
            end
        end
    end
    fight.attackersNow, fight.addsNow = attackers, adds
    if attackers > fight.most then
        fight.most = attackers
    end
    fight.mana = PaladinKit.Mana(now)
    fight.answer = PaladinKit.Answer(fight.runnerInReach)
    fight.row = FightWatch.RowFor(attackers, adds, fight.running)
    fight.share = FightWatch.ShareFor(fight.row, fight.mana)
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

local SIGNALS = {
    { event = "PLAYER_REGEN_DISABLED", handler = onCombatStart, required = true },
    { event = "PLAYER_REGEN_ENABLED", handler = onCombatEnd, required = true },
    { event = "CHAT_MSG_MONSTER_EMOTE", handler = onMonsterEmote },
    { event = "UNIT_DIED", handler = onUnitDied },
    { event = "NAME_PLATE_UNIT_REMOVED", handler = onPlateRemoved },
    { event = "SPELLS_CHANGED", handler = PaladinKit.MarkStale },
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

-- The curve a frame is lit by at a mob's hidden health: 1 up to RUNNER_BREAK_HEALTH, 0 from a thousandth above it. Of the
-- type Linear, with that steep step (premise CURVE-LINEAR-TYPE; section 3.1). Made once a UI load; nil when the client
-- has no such curves, or refuses a step of making one.
function FightWatch.BreakCurve()
    if state.breakCurve == nil then
        local made, curve = pcall(function()
            local built, breakAt = C_CurveUtil.CreateCurve(), ns.RUNNER_BREAK_HEALTH
            built:SetType(Enum.LuaCurveType.Linear)
            built:AddPoint(0, 1)
            built:AddPoint(breakAt, 1)
            built:AddPoint(breakAt + 0.001, 0)
            built:AddPoint(1, 0)
            return built
        end)
        state.breakCurve = made and curve or false
    end
    return state.breakCurve or nil
end

-- /pa gauge (section 12) ------------------------------------------------------------------------------------------

-- The fight in one line, as the last look left it. How many of its mobs may run is all that is known of the gauge's
-- amber frame: only the game knows whether one is lit. Moves no counter.
function FightWatch.Describe(now)
    local fight = state.fight
    if state.resting then
        return "resting, in an instance"
    elseif not fight or not fight.share then
        return "no fight"
    end
    local mayRun = 0
    for _, attacker in pairs(fight.mobs) do
        mayRun = mayRun + (attacker.onPlayer and attacker.mayRun and not attacker.running and 1 or 0)
    end
    local seconds, share = floor(now - fight.startedAt), fight.share
    return format("a fight of %d:%02d: %d on you, %d uninvited, %d may run; runs %d%s; %s %d·%d·%d; mana %s, answer %s",
        floor(seconds / 60), seconds % 60, fight.attackersNow, fight.addsNow, mayRun, #fight.runs,
        fight.running and ", one going on" or "", fight.row, share.sys, share.eng, share.wep, fight.mana, fight.answer)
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
