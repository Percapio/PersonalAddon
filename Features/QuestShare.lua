-- Features/QuestShare.lua
-- Offers the quests of a quest log zone to the party, one at a time, from a box by the bags or
-- typed /pa share (Architecture/20261225-Phase28.md).
--
-- A REPLY NEVER GATES THE RUN (D1). Each quest has a time limit, and a reply only ends its wait
-- sooner. A result nobody has mapped, a "busy", a silence or a member who leaves costs at most
-- that limit, so a run always ends.
--
-- THE HANDLER ONLY STORES (section 5). A reply is a CHAT_MSG_SYSTEM, a SynchronousEvent, so it
-- may arrive inside somebody's call: the handler classifies the text and puts it in the run's
-- inbox. The next tick, in our own execution, reads it. Subscribed only while a run is live.
--
-- ONE CALL CHANGES ANYTHING: QuestLogPushQuest, from our own ticker, inside CallWindow.Capture
-- (D19). None was seen to deliver an event before it returned; one that does stands the feature
-- down until /reload, and everything the reply needs is already set when it runs.
--
-- "COULD NOT READ" IS NEVER "NO" (README rule 10). An unread party keeps the last one, an unread
-- lockdown or fight holds nothing back, and each is counted.
--
-- OUTSIDE DUNGEONS AND RAIDS ONLY (D4): the replies' text is secret there, so a refusal cannot be
-- told from an open offer.
--
-- THE MOUSE'S, NEVER THE PAD'S (section 6.5): the box, its two buttons and the zone list are ours,
-- under UIParent, and each button carries an OnClick and nothing else.
--
-- NO MEMBER'S NAME IS SAVED (D16): names live in the run and the last run's summary, in memory.

local ADDON_NAME, ns = ...

local FEATURE_ID = "questShare"

local format, lower, find, match = string.format, string.lower, string.find, string.match
local ceil, floor, max, min, huge = math.ceil, math.floor, math.max, math.min, math.huge
local type, pairs, ipairs, tostring, tonumber = type, pairs, ipairs, tostring, tonumber
local concat, remove = table.concat, table.remove

local ClientRead = ns.ClientRead
local PLAIN, WITHHELD = ClientRead.PLAIN, ClientRead.WITHHELD
local ClientFormat = ns.ClientFormat
local CallWindow = ns.CallWindow
local STEP = ns.WorkQueue.STEP

-- Quests the log files under no header.
local OTHER_QUESTS = "Other quests"
-- Zones the run's line in chat names before "+n more" (section 4.8).
local ZONES_NAMED = 3

local BOX_HEIGHT = ns.QUEST_SHARE_PADDING * 2 + ns.QUEST_SHARE_BUTTON_HEIGHT
    + (ns.QUEST_SHARE_GAP + ns.QUEST_SHARE_LINE_HEIGHT) * 2
local ROW_TEXT_INSET = 4

local BUTTON = ns.Look.STATE
local ROW_HIGHLIGHT = { 1, 1, 1, 0.18 }

local PARTY = { PARTY = "Party", NOT_A_PARTY = "NotAParty", UNREAD = "Unread" }
local PHASE = { BETWEEN = "Between", ASKING = "Asking", HELD = "Held" }
local ORIGIN = { BOX = "Box", COMMAND = "Command" }
local OUTCOME = {
    WAITING = "Waiting", OFFERED = "Offered", TOOK = "Took", DECLINED = "Declined", HAS_IT = "HasIt",
    DID_IT = "DidIt", LATER = "Later", CANNOT = "Cannot", NO_ANSWER = "NoAnswer", SILENT = "Silent", GONE = "Gone",
}
-- The effects of a result string that names nobody.
local WHOLE = { QUEST_REFUSED = "QuestRefused", PARTY_REFUSED = "PartyRefused", EXPIRED = "Expired" }
local SKIPPED = { NOT_IN_LOG = "NotInLog", NOT_SHAREABLE = "NotShareable" }
local PUSH = { PUSHED = "Pushed", SKIPPED = "Skipped", STOOD_DOWN = "StoodDown", RAISED = "Raised" }
local ENDING = { COMPLETED = "Completed", STOPPED = "Stopped" }
local STOP = {
    USER = "User", PARTY_GONE = "PartyGone", NOBODY_ONLINE = "NobodyOnline", REPLIES_HIDDEN = "RepliesHidden",
    CROSS_FACTION = "CrossFaction", STOOD_DOWN = "StoodDown", CALL_FAILED = "CallFailed",
}
local REFUSAL = {
    DISABLED = "Disabled", STOOD_DOWN = "StoodDown", NOT_A_PARTY = "NotAParty", PARTY_UNREAD = "PartyUnread",
    NOBODY_ONLINE = "NobodyOnline", REPLIES_HIDDEN = "RepliesHidden", LOG_UNREADABLE = "LogUnreadable",
    NO_SUCH_ZONE = "NoSuchZone", NOTHING_TO_SHARE = "NothingToShare", ALREADY_IN_RUN = "AlreadyInRun",
    NO_REPLY_EVENT = "NoReplyEvent",
}
local SHARE = { STARTED = "Started", ADDED = "Added", REFUSED = "Refused" }
local PROGRESS = { SENDING = "Sending", AGAIN = "Again" }

local STOP_WORDS = {
    [STOP.USER] = "you stopped it",
    [STOP.PARTY_GONE] = "you left the party",
    [STOP.NOBODY_ONLINE] = "nobody else is online",
    [STOP.REPLIES_HIDDEN] = "the game hides the replies here",
    [STOP.CROSS_FACTION] = "the game does not share quests in cross-faction groups",
    [STOP.STOOD_DOWN] = "the share call failed",
    [STOP.CALL_FAILED] = "the share call failed",
}

local REFUSAL_LINES = {
    [REFUSAL.NOT_A_PARTY] = "quests are shared with a party: not alone, and not in a raid",
    [REFUSAL.PARTY_UNREAD] = "could not read your party; try again",
    [REFUSAL.NOBODY_ONLINE] = "nobody else in your party is online",
    [REFUSAL.REPLIES_HIDDEN] = "share outside: the game hides the replies here",
    [REFUSAL.LOG_UNREADABLE] = "could not read your quest log; try again",
    [REFUSAL.NO_SUCH_ZONE] = "that zone has no quest to share now",
    [REFUSAL.NOTHING_TO_SHARE] = "no quest in your log can be shared",
    [REFUSAL.ALREADY_IN_RUN] = "those quests are already being shared",
    [REFUSAL.NO_REPLY_EVENT] = "this client does not deliver system messages to addons, so no reply could be read",
}

-- What a member's line says, in the order it says it (section 4.8). HasIt and DidIt follow, as a
-- count.
local GROUPS = {
    { kind = OUTCOME.TOOK, words = "took %s" },
    { kind = OUTCOME.DECLINED, words = "declined %s" },
    { kind = OUTCOME.NO_ANSWER, words = "no answer on %s" },
    { kind = OUTCOME.SILENT, words = "no reply on %s" },
    { kind = OUTCOME.LATER, reason = "Busy", words = "busy for %s" },
    { kind = OUTCOME.LATER, reason = "Dead", words = "dead for %s" },
    { kind = OUTCOME.LATER, reason = "TooFar", words = "too far away for %s" },
    { kind = OUTCOME.CANNOT, reason = "LowLevel", words = "too low level for %s" },
    { kind = OUTCOME.CANNOT, reason = "HighLevel", words = "too high level for %s" },
    { kind = OUTCOME.CANNOT, reason = "Prerequisite", words = "missing a prerequisite for %s" },
    { kind = OUTCOME.CANNOT, reason = "Class", words = "wrong class for %s" },
    { kind = OUTCOME.CANNOT, reason = "Race", words = "wrong race for %s" },
    { kind = OUTCOME.CANNOT, reason = "Reputation", words = "wrong reputation for %s" },
    { kind = OUTCOME.CANNOT, reason = "Faction", words = "wrong faction for %s" },
    { kind = OUTCOME.CANNOT, reason = "LogFull", words = "quest log full for %s" },
    { kind = OUTCOME.CANNOT, reason = "NotEligible", words = "can't take %s" },
    { kind = OUTCOME.GONE, words = "gone before answering %s" },
}

-- What each outcome counts as when the run ends.
local OUTCOME_COUNTER = {
    [OUTCOME.TOOK] = "offersTaken", [OUTCOME.DECLINED] = "offersDeclined", [OUTCOME.NO_ANSWER] = "offersUnanswered",
    [OUTCOME.SILENT] = "membersSilent", [OUTCOME.LATER] = "membersLater", [OUTCOME.CANNOT] = "membersRefused",
    [OUTCOME.GONE] = "membersGone",
}

local COUNTER_NAMES = {
    "runsStarted", "runsCompleted", "runsStopped", "runsCancelled", "zonesAdded", "sharesRefused",
    "questsPushed", "questsRepeated", "questsSkipped",
    "repliesRead", "repliesUnmatched", "repliesHidden", "repliesUnavailable", "inboxDropped",
    "offersOpened", "offersTaken", "offersDeclined", "offersUnanswered",
    "membersSilent", "membersLater", "membersRefused", "membersGone",
    "listsLeft", "heldForCombat", "partyUnread", "lockdownUnread", "mapUnread", "combatUnread", "logUnreadable",
    "inlineDrift", "callsRaised",
}

local state = {
    enabled = false,
    -- Bumped on enable and disable: a tick or a poll from before does nothing.
    generation = 0,
    settings = { showShareBox = true, answerSeconds = 20, endToast = true },
    matchers = {},
    -- The events that arrived inside a push, neutralized and joined. Outlives a disable: only
    -- /reload clears it, as the auction scan's does.
    standDown = nil,
    -- The live run (section 4), and the last one's summary.
    run = nil,
    lastRun = nil,
    ticker = nil,
    replyToken = nil,
    -- The last survey that read, and whether the last party reading that read was a party.
    survey = nil,
    inParty = false,
    box = nil,
    list = nil,
    listOpen = false,
    -- While the list is open: asks whether the mouse has left the box and it (20270101-Patch09.md section 5.2).
    leaveTicker = nil,
    builds = 0,
    bagShown = false,
    poll = nil,
    layoutJob = nil,
    -- The zones /pa share last printed, by number.
    printed = nil,
}

local function counters()
    return ns.Diagnostics.CountersFor(FEATURE_ID)
end

local function bump(name, amount)
    ns.Diagnostics.Bump(counters(), name, amount)
end

local function neutral(text)
    return ns.EscapeGuard.Neutralize(text)
end

local function countOf(count, noun)
    return format("%d %s%s", count, noun, count == 1 and "" or "s")
end

local function questLogFunction(name)
    local api = _G.C_QuestLog
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- Who can be shared with (section 4.1) ---------------------------------------------------------

-- Everyone in the party but the player: { kind, members }, each member { name, online }. NotAParty
-- alone or in a raid. Unread, counted, when any read of it is not plain, a member's name that has
-- not loaded among them: half a party would report the rest as gone.
local function readParty()
    local groupKind, inGroup = ClientRead.Call(_G.IsInGroup, "boolean")
    local raidKind, inRaid = ClientRead.Call(_G.IsInRaid, "boolean")
    if (groupKind == PLAIN and inGroup == false) or (raidKind == PLAIN and inRaid == true) then
        return { kind = PARTY.NOT_A_PARTY }
    end
    local plain = groupKind == PLAIN and raidKind == PLAIN
    local members = {}
    for slot = 1, plain and ns.QUEST_SHARE_PARTY_SLOTS or 0 do
        local token = "party" .. slot
        local existsKind, exists = ClientRead.Call(_G.UnitExists, "boolean", token)
        if existsKind ~= PLAIN then
            plain = false
        elseif exists then
            local nameKind, name = ns.UnitIdentity.FullNameFor(token)
            local onlineKind, online = ClientRead.Call(_G.UnitIsConnected, "boolean", token)
            if nameKind == PLAIN and onlineKind == PLAIN then
                members[#members + 1] = { name = name, online = online }
            else
                plain = false
            end
        end
    end
    if not plain then
        bump("partyUnread")
        return { kind = PARTY.UNREAD }
    end
    return { kind = PARTY.PARTY, members = members }
end

-- Reads the party and keeps whether it is one. Unread keeps the last answer.
local function readAndNoteParty()
    local reading = readParty()
    if reading.kind ~= PARTY.UNREAD then
        state.inParty = reading.kind == PARTY.PARTY
    end
    return reading
end

-- Whether the game hides the replies' text now: in a dungeon or a raid (D4), or while chat is
-- locked down, which adds an encounter and a PvP match. A read that does not read is counted and
-- hides nothing: the run goes on, and a reply that then arrives hidden ends it.
local function repliesAreHidden()
    local map = ns.MapRestriction.Read()
    if map == ns.MapRestriction.UNREADABLE then
        bump("mapUnread")
    end
    local chat = _G.C_ChatInfo
    local lockKind, locked = ClientRead.Call(type(chat) == "table" and chat.InChatMessagingLockdown or nil, "boolean")
    if lockKind ~= PLAIN then
        bump("lockdownUnread")
    end
    return map == ns.MapRestriction.RESTRICTED or (lockKind == PLAIN and locked == true)
end

-- Whether the game would offer its own Share for a quest, the party aside (premise
-- QUEST-SHARE-GATE).
local function canBeShared(questId)
    local pushKind, pushable = ClientRead.Call(questLogFunction("IsPushableQuest"), "boolean", questId)
    if pushKind ~= PLAIN or pushable ~= true then
        return false
    end
    local disabledKind, disabled = ClientRead.Call(questLogFunction("IsQuestDisabledForSession"), "boolean", questId)
    return not (disabledKind == PLAIN and disabled == true)
end

local function nobodyOnline(members)
    for index = 1, #members do
        if members[index].online then
            return false
        end
    end
    return true
end

-- The zones (section 4.2) ------------------------------------------------------------------------

-- The log's shareable quests by zone: { zones, shareable, notShareable, collapsed }, each zone
-- { title, quests } and each quest { questId, title, zone }. In log order, headers with one title
-- one zone, and the zone the player is in first. Nil, counted, when the log does not read; the
-- caller keeps its last survey.
local function surveyLog()
    local zones, byTitle = {}, {}
    local shareable, notShareable = 0, 0
    local tally = ns.QuestLog.Walk(function(questAt)
        if not canBeShared(questAt.questId) then
            notShareable = notShareable + 1
            return
        end
        shareable = shareable + 1
        local zoneTitle = questAt.header or OTHER_QUESTS
        local zone = byTitle[zoneTitle]
        if not zone then
            zone = { title = zoneTitle, quests = {} }
            byTitle[zoneTitle] = zone
            zones[#zones + 1] = zone
        end
        local titleKind, title = ClientRead.Field(questAt.info, "title", "string")
        if titleKind ~= PLAIN or title == "" then
            title = format("Quest %d", questAt.questId)
        end
        zone.quests[#zone.quests + 1] = { questId = questAt.questId, title = title, zone = zoneTitle }
    end)
    if not tally then
        bump("logUnreadable")
        return nil
    end
    local hereKind, here = ClientRead.Call(_G.GetRealZoneText, "string")
    if hereKind == PLAIN then
        local wanted = lower(here)
        for index = 2, #zones do
            if lower(zones[index].title) == wanted then
                table.insert(zones, 1, remove(zones, index))
                break
            end
        end
    end
    return { zones = zones, shareable = shareable, notShareable = notShareable, collapsed = tally.collapsed }
end

local function questsInRun(run)
    local inRun = {}
    for index = 1, run and #run.items or 0 do
        inRun[run.items[index].quest.questId] = true
    end
    return inRun
end

-- What can be picked now: the survey's zones, less the quests already in the live run, and less
-- any zone that leaves with none. Pure.
local function offerableZones(survey, run)
    if not run then
        return survey.zones
    end
    local inRun, zones = questsInRun(run), {}
    for index = 1, #survey.zones do
        local zone, quests = survey.zones[index], {}
        for position = 1, #zone.quests do
            if not inRun[zone.quests[position].questId] then
                quests[#quests + 1] = zone.quests[position]
            end
        end
        if #quests > 0 then
            zones[#zones + 1] = { title = zone.title, quests = quests }
        end
    end
    return zones
end

-- Replies (section 4.4) ----------------------------------------------------------------------------

-- Whether a compiled string holds what its effect needs: the name and no other argument for one
-- that names a player, no argument for one that does not.
local function fitsEffect(compiled, entry)
    if entry.whole then
        return #compiled.order == 0
    end
    return #compiled.order == 1 and compiled.order[1] == 1
end

-- One matcher per result string that reads and fits, in the table's order, and the names of the
-- rest.
local function buildMatchers()
    local matchers, unavailable = {}, {}
    for index = 1, #ns.QUEST_SHARE_REPLIES do
        local entry = ns.QUEST_SHARE_REPLIES[index]
        local kind, text = ClientRead.Classify(_G[entry.global], "string")
        local compiled = kind == PLAIN and text ~= "" and ClientFormat.Compile(text, true) or nil
        if compiled and fitsEffect(compiled, entry) then
            matchers[#matchers + 1] = { compiled = compiled, entry = entry }
        else
            unavailable[#unavailable + 1] = entry.global
        end
    end
    return matchers, unavailable
end

-- What one system message says about a push: { effect, reason, whole, name }, or nil when no
-- matcher's whole pattern fits it. Pure.
local function readReply(text, matchers)
    for index = 1, #matchers do
        local matcher = matchers[index]
        local arguments = ClientFormat.Extract(text, matcher.compiled)
        if arguments then
            local entry = matcher.entry
            return { effect = entry.effect, reason = entry.reason, whole = entry.whole == true, name = arguments[1] }
        end
    end
    return nil
end

local function kindOn(item, name)
    local outcome = item and item.outcomes[name]
    return outcome and outcome.kind or nil
end

local function setOutcome(item, name, kind, reason)
    item.outcomes[name] = { kind = kind, reason = reason }
end

-- Whole names only: two characters can share a first name (Phase 26 D18), and a recipient's
-- string that fits a pattern captures a sentence.
local function isMember(run, name)
    for index = 1, #run.party do
        if run.party[index].name == name then
            return true
        end
    end
    return false
end

local finish

local function stopped(reason)
    return { kind = ENDING.STOPPED, reason = reason }
end

-- Applies a reply that names a player. Returns whether it changed anything.
--
-- The asked quest is run.asked's, settled or not, until the next push; before the first there is
-- none. An answer belongs to the offer the member has open, whichever quest the run has reached
-- (D10). Offered is taken over anything but a final answer: it is the only sign that a new offer
-- has replaced one still open.
local function applyNamed(run, reply)
    local name, effect = reply.name, reply.effect
    if not isMember(run, name) then
        return false
    end
    local asked = run.asked and run.asked.item
    local current = kindOn(asked, name)
    if effect == OUTCOME.TOOK or effect == OUTCOME.DECLINED then
        local offer = run.openOffers[name]
        if not offer and (current == OUTCOME.WAITING or current == OUTCOME.SILENT or current == OUTCOME.OFFERED
                or current == OUTCOME.NO_ANSWER) then
            offer = asked
        end
        if not offer then
            return false
        end
        setOutcome(offer, name, effect)
        run.openOffers[name] = nil
        return true
    end
    if effect == OUTCOME.OFFERED then
        if not current or current == OUTCOME.TOOK or current == OUTCOME.DECLINED or current == OUTCOME.HAS_IT
                or current == OUTCOME.DID_IT then
            return false
        end
        run.openOffers[name] = asked
        setOutcome(asked, name, run.asked.settled and OUTCOME.NO_ANSWER or OUTCOME.OFFERED)
        bump("offersOpened")
        return true
    end
    if current == OUTCOME.WAITING or current == OUTCOME.SILENT then
        setOutcome(asked, name, effect, reply.reason)
        return true
    end
    return false
end

-- Applies a reply that names nobody. Returns whether it changed anything.
local function applyWhole(run, reply)
    if reply.effect == WHOLE.PARTY_REFUSED then
        finish(run, stopped(reply.reason == "CrossFaction" and STOP.CROSS_FACTION or STOP.PARTY_GONE))
        return true
    end
    if reply.effect ~= WHOLE.QUEST_REFUSED or not run.asked then
        return false
    end
    local item = run.asked.item
    local changed = not item.refused
    item.refused = true
    for name, outcome in pairs(item.outcomes) do
        if outcome.kind == OUTCOME.WAITING then
            item.outcomes[name] = { kind = OUTCOME.CANNOT, reason = "NotEligible" }
            changed = true
        end
    end
    return changed
end

-- Reads and applies the oldest text in the inbox. One at a time, so what a reply that ends the
-- run leaves behind is still there for finish.
local function applyNextText(run)
    local reply = readReply(remove(run.inbox, 1), state.matchers)
    if not reply then
        return
    end
    bump("repliesRead")
    local changed
    if reply.whole then
        changed = applyWhole(run, reply)
    else
        changed = applyNamed(run, reply)
    end
    if not changed then
        bump("repliesUnmatched")
    end
end

-- Settling, repeating and counting (sections 4.6 to 4.8) ---------------------------------------------

-- What the asked quest's unanswered members become, by name; nil while it is still open: while a
-- member is Offered and answerSeconds have not passed since the push, or is Waiting and
-- QUEST_SHARE_REPLY_SECONDS have not. Pure.
local function settle(asked, now, answerSeconds)
    local elapsed, changes = now - asked.pushedAt, {}
    for name, outcome in pairs(asked.item.outcomes) do
        if outcome.kind == OUTCOME.OFFERED then
            if elapsed < answerSeconds then
                return nil
            end
            changes[name] = OUTCOME.NO_ANSWER
        elseif outcome.kind == OUTCOME.WAITING then
            if elapsed < ns.QUEST_SHARE_REPLY_SECONDS then
                return nil
            end
            changes[name] = OUTCOME.SILENT
        end
    end
    return changes
end

local function applyChanges(asked, changes)
    for name, kind in pairs(changes) do
        setOutcome(asked.item, name, kind)
    end
    asked.settled = true
end

local function leftToSend(item)
    return item.pushes == 0 and not item.skipped and not item.refused
end

-- Whether a quest is one to repeat (D9): pushed exactly once, not skipped, not refused, declined
-- by nobody, since a push goes to the whole party, and missed by some online member who has no
-- offer open. closing names a quest whose open offers count as closed already.
local function wantsRepeat(run, item, closing)
    if item.pushes ~= 1 or item.skipped or item.refused then
        return false
    end
    for _, outcome in pairs(item.outcomes) do
        if outcome.kind == OUTCOME.DECLINED then
            return false
        end
    end
    for index = 1, #run.party do
        local member = run.party[index]
        local kind = kindOn(item, member.name)
        local offer = run.openOffers[member.name]
        if member.online and (offer == nil or offer == closing)
                and (kind == OUTCOME.LATER or kind == OUTCOME.SILENT or kind == OUTCOME.NO_ANSWER) then
            return true
        end
    end
    return false
end

-- The next quest to push: the first never pushed, in run order, else the first to repeat, else nil.
-- New quests come first, so a zone added during the repeats is offered before they go on.
local function nextItem(run)
    for index = 1, #run.items do
        if leftToSend(run.items[index]) then
            return run.items[index]
        end
    end
    for index = 1, #run.items do
        if wantsRepeat(run, run.items[index]) then
            return run.items[index]
        end
    end
    return nil
end

-- The quest being asked: the asked quest until it is settled. After that it is a quest like any other.
local function beingAsked(run)
    if run.asked and not run.asked.settled then
        return run.asked.item
    end
    return nil
end

-- How many quests will be repeated as things stand, the one being asked aside. An offer open on that
-- one counts as closed: it is about to be, one way or another. Pure.
local function repeatsToCome(run)
    local asked, count = beingAsked(run), 0
    for index = 1, #run.items do
        local item = run.items[index]
        if item ~= asked and wantsRepeat(run, item, asked) then
            count = count + 1
        end
    end
    return count
end

-- How far the run is: { kind, done, total }. Again once some quest has been pushed twice and none is
-- left to push for the first time; Sending otherwise, so between the last first push and the first
-- repeat it reads "8 of 8", and a zone added during the repeats brings it back. Pure.
local function progress(run)
    local done, twice, left = 0, 0, 0
    for index = 1, #run.items do
        local item = run.items[index]
        if item.pushes > 0 or item.skipped then
            done = done + 1
        end
        if item.pushes == 2 then
            twice = twice + 1
        end
        if leftToSend(item) then
            left = left + 1
        end
    end
    if twice > 0 and left == 0 then
        return { kind = PROGRESS.AGAIN, done = twice, total = twice + repeatsToCome(run) }
    end
    return { kind = PROGRESS.SENDING, done = done, total = #run.items, left = left }
end

-- The longest the quests still to go can take, of the kind progress counts, or nil while nobody has
-- the asked quest's offer open (D13). Pure.
local function ceiling(run, now, answerSeconds)
    if run.phase ~= PHASE.ASKING then
        return nil
    end
    local offered = false
    for _, outcome in pairs(run.asked.item.outcomes) do
        offered = offered or outcome.kind == OUTCOME.OFFERED
    end
    if not offered then
        return nil
    end
    local far = progress(run)
    local toCome = far.kind == PROGRESS.SENDING and far.left or far.total - far.done
    return max(0, answerSeconds - (now - run.asked.pushedAt)) + answerSeconds * toCome
end

-- The summary (section 4.8) ----------------------------------------------------------------------------

local function takenText(count)
    return count == 0 and "none taken" or format("%d taken", count)
end

-- "A, B, C, +2 more": at most shown of the names, each neutralized.
local function listText(names, shown)
    local parts = {}
    for index = 1, min(#names, shown) do
        parts[index] = neutral(names[index])
    end
    if #names > shown then
        parts[#parts + 1] = format("+%d more", #names - shown)
    end
    return concat(parts, ", ")
end

local function titlesFor(run, name, kind, reason)
    local titles = {}
    for index = 1, #run.items do
        local item = run.items[index]
        local outcome = item.outcomes[name]
        if outcome and outcome.kind == kind and (reason == nil or outcome.reason == reason) then
            titles[#titles + 1] = item.quest.title
        end
    end
    return titles
end

-- The run as it ended. sent counts quests, not pushes; done is the box's own count, those pushed or
-- skipped; taken counts quests at least one member took; skipped, those never pushed.
local function summarize(run, ending)
    local summary = {
        zones = run.zones, total = #run.items, done = 0, sent = 0, taken = 0, skipped = 0, ending = ending, byMember = {},
    }
    for index = 1, #run.items do
        local item = run.items[index]
        if item.pushes > 0 then
            summary.sent = summary.sent + 1
        elseif item.skipped then
            summary.skipped = summary.skipped + 1
        end
        for _, outcome in pairs(item.outcomes) do
            if outcome.kind == OUTCOME.TOOK then
                summary.taken = summary.taken + 1
                break
            end
        end
    end
    summary.done = summary.sent + summary.skipped
    for index = 1, #run.seen do
        local name, groups = run.seen[index], {}
        for position = 1, #GROUPS do
            local group = GROUPS[position]
            local titles = titlesFor(run, name, group.kind, group.reason)
            if #titles > 0 then
                groups[#groups + 1] = { words = group.words, titles = titles }
            end
        end
        local had = #titlesFor(run, name, OUTCOME.HAS_IT) + #titlesFor(run, name, OUTCOME.DID_IT)
        if #groups > 0 or had > 0 then
            summary.byMember[#summary.byMember + 1] = { name = name, groups = groups, had = had }
        end
    end
    return summary
end

-- One line for the run, then one per member with an outcome, in the order they were first seen.
local function summaryLines(summary)
    local zones = listText(summary.zones, ZONES_NAMED)
    local line
    if summary.ending.kind == ENDING.COMPLETED then
        line = format("shared %s from %s: %s", countOf(summary.sent, "quest"), zones, takenText(summary.taken))
    else
        line = format("sharing stopped after %d of %s (%s): %s", summary.done, countOf(summary.total, "quest"),
            STOP_WORDS[summary.ending.reason], takenText(summary.taken))
    end
    if summary.skipped > 0 then
        line = line .. format("; %d not shared (handed in, or their header is collapsed)", summary.skipped)
    end
    local lines = { line }
    for index = 1, #summary.byMember do
        local member, parts = summary.byMember[index], {}
        for position = 1, #member.groups do
            local group = member.groups[position]
            parts[position] = format(group.words, listText(group.titles, ns.QUEST_SHARE_TITLES_SHOWN))
        end
        if member.had > 0 then
            local all = member.had == summary.sent and summary.sent > 1
            parts[#parts + 1] = format("has or did %s%d", all and "all " or "", member.had)
        end
        lines[#lines + 1] = format("  %s: %s", neutral(member.name), concat(parts, "; "))
    end
    return lines
end

local function saySummary(summary)
    for _, line in ipairs(summaryLines(summary)) do
        ns.Log.Info(line)
    end
end

local function countOutcomes(run)
    for index = 1, #run.items do
        for _, outcome in pairs(run.items[index].outcomes) do
            local name = OUTCOME_COUNTER[outcome.kind]
            if name then
                bump(name)
            end
        end
    end
end

-- The run's end ------------------------------------------------------------------------------------------

local render

local function stopTicker()
    if state.ticker and state.ticker.Cancel then
        state.ticker:Cancel()
    end
    state.ticker = nil
end

local function unsubscribeReplies()
    if state.replyToken then
        ns.Dispatch.Unsubscribe(state.replyToken)
        state.replyToken = nil
    end
end

-- Ends the run, whatever ended it. ended is set first, so nothing below can end it again. Texts still
-- in the inbox are applied, and a quest asked and not settled, whatever the phase, is settled as if
-- its time were up, so every outcome has words. Called from a tick, a Stop click or a command, never
-- from the event's handler: the event is not unsubscribed inside its own delivery.
finish = function(run, ending)
    if run.ended then
        return
    end
    run.ended = true
    stopTicker()
    unsubscribeReplies()
    while #run.inbox > 0 do
        applyNextText(run)
    end
    if run.asked and not run.asked.settled then
        applyChanges(run.asked, settle(run.asked, huge, 0))
    end
    state.run = nil
    local summary = summarize(run, ending)
    state.lastRun = summary
    bump(ending.kind == ENDING.COMPLETED and "runsCompleted" or "runsStopped")
    countOutcomes(run)
    saySummary(summary)
    if state.settings.endToast and summary.sent > 0 and ending.reason ~= STOP.USER and ns.Toasts then
        ns.Toasts.Post({
            kind = ns.Toasts.KIND.QUESTS_SHARED, taken = summary.taken, sent = summary.sent,
            stopped = ending.kind == ENDING.STOPPED,
        })
    end
end

-- Stands the feature down for this UI load (D19). The caller ends the run.
local function standDown(events)
    local shown = {}
    for index = 1, #events do
        shown[index] = neutral(tostring(events[index]))
    end
    state.standDown = concat(shown, ", ")
    bump("inlineDrift")
    ns.Log.OnceError("questshare:drift", format(
        "quest sharing stood down until /reload: the share call delivered %s inside it", state.standDown))
end

-- Pushing (section 4.3) -----------------------------------------------------------------------------------

-- Whether an online member is asked a quest that is about to be pushed: one with no outcome on it, an
-- offer open or not, since their "is busy" is what puts it on the list of repeats; one who may take it
-- now; and one who left it unanswered, once they have no offer open.
local function isAsked(run, item, name)
    local kind = kindOn(item, name)
    if kind == nil or kind == OUTCOME.LATER or kind == OUTCOME.SILENT or kind == OUTCOME.GONE then
        return true
    end
    return kind == OUTCOME.NO_ANSWER and run.openOffers[name] == nil
end

-- Offers one quest to the party.
--
-- pre:  every quest asked before is settled; not in combat; at least one member is online
-- post: Skipped and why, with nothing pushed, when the quest is not at the index the client gives for
--       it, or the game would not offer its Share. The entry at the index is asked which quest it is:
--       handing one in moves every index after it.
--       Otherwise everything a reply needs is set before the call: it may arrive inside. Raised puts
--       it all back, since nothing is taken to have gone out. StoodDown names the events the call
--       delivered; else Pushed
local function push(run, item, now)
    local questId = item.quest.questId
    local indexKind, logIndex = ClientRead.Call(questLogFunction("GetLogIndexForQuestID"), "number", questId)
    if indexKind ~= PLAIN or logIndex <= 0 then
        return PUSH.SKIPPED, SKIPPED.NOT_IN_LOG
    end
    local heldKind, heldId = ClientRead.Call(questLogFunction("GetQuestIDForLogIndex"), "number", logIndex)
    if heldKind ~= PLAIN or heldId ~= questId then
        return PUSH.SKIPPED, SKIPPED.NOT_IN_LOG
    end
    if not canBeShared(questId) then
        return PUSH.SKIPPED, SKIPPED.NOT_SHAREABLE
    end

    local pushesBefore, askedBefore, phaseBefore, outcomesBefore = item.pushes, run.asked, run.phase, {}
    for name, outcome in pairs(item.outcomes) do
        outcomesBefore[name] = outcome
    end
    item.pushes = item.pushes + 1
    run.asked = { item = item, pushedAt = now, settled = false }
    run.phase = PHASE.ASKING
    for index = 1, #run.party do
        local member = run.party[index]
        if member.online and isAsked(run, item, member.name) then
            setOutcome(item, member.name, OUTCOME.WAITING)
        end
    end

    local delivered, ran, failure = CallWindow.Capture(function()
        _G.QuestLogPushQuest(logIndex)
    end)
    if not ran then
        item.pushes, item.outcomes, run.asked, run.phase = pushesBefore, outcomesBefore, askedBefore, phaseBefore
        return PUSH.RAISED, failure
    end
    if #delivered > 0 then
        return PUSH.STOOD_DOWN, delivered
    end
    return PUSH.PUSHED
end

-- The tick (section 4.5) -----------------------------------------------------------------------------------

-- Keeps the run's memory of who is here. A new member goes at the end of seen. One who has left the
-- party or gone offline is not waited for: Waiting or Offered on the asked quest becomes Gone, and
-- their open offer is forgotten.
local function noteMembers(run)
    local online, known = {}, {}
    for index = 1, #run.seen do
        known[run.seen[index]] = true
    end
    for index = 1, #run.party do
        local member = run.party[index]
        online[member.name] = member.online
        if not known[member.name] then
            run.seen[#run.seen + 1] = member.name
        end
    end
    local asked = run.asked and run.asked.item
    for index = 1, #run.seen do
        local name = run.seen[index]
        if not online[name] then
            run.openOffers[name] = nil
            local kind = kindOn(asked, name)
            if kind == OUTCOME.WAITING or kind == OUTCOME.OFFERED then
                setOutcome(asked, name, OUTCOME.GONE)
            end
        end
    end
end

-- Whether the player is fighting. A read that is not plain is counted and answers false: holding on it
-- could hold for good.
local function inCombat()
    local kind, fighting = ClientRead.Call(_G.UnitAffectingCombat, "boolean", "player")
    if kind ~= PLAIN then
        bump("combatUnread")
        return false
    end
    return fighting == true
end

-- One step of the live run: at most one push. Every wait in it is bounded by settle's limits, but for a
-- fight, which holds the next push and not the asked quest's clock.
local function advance(run, now)
    if run.hiddenReply or repliesAreHidden() then
        if run.hiddenReply then
            bump("repliesHidden")
        end
        finish(run, stopped(STOP.REPLIES_HIDDEN))
        return
    end
    local reading = readAndNoteParty()
    if reading.kind == PARTY.NOT_A_PARTY then
        finish(run, stopped(STOP.PARTY_GONE))
        return
    end
    if reading.kind == PARTY.PARTY then
        run.party = reading.members
        noteMembers(run)
    end
    while #run.inbox > 0 do
        applyNextText(run)
        if run.ended then
            return
        end
    end
    if run.phase == PHASE.ASKING then
        local changes = settle(run.asked, now, state.settings.answerSeconds)
        if not changes then
            return
        end
        applyChanges(run.asked, changes)
        run.phase = PHASE.BETWEEN
    end
    local item = nextItem(run)
    if not item then
        finish(run, { kind = ENDING.COMPLETED })
        return
    end
    if nobodyOnline(run.party) then
        finish(run, stopped(STOP.NOBODY_ONLINE))
        return
    end
    if inCombat() then
        if run.phase ~= PHASE.HELD then
            bump("heldForCombat")
        end
        run.phase = PHASE.HELD
        return
    end
    run.phase = PHASE.BETWEEN
    if run.lastPushAt and now - run.lastPushAt < ns.QUEST_SHARE_SPACING_SECONDS then
        return
    end
    local outcome, detail = push(run, item, now)
    if outcome == PUSH.SKIPPED then
        item.skipped = detail
        bump("questsSkipped")
        return
    end
    if outcome == PUSH.RAISED then
        bump("callsRaised")
        ns.Log.OnceError("questshare:raised", "the share call raised: " .. neutral(tostring(detail)))
        finish(run, stopped(STOP.CALL_FAILED))
        return
    end
    bump(item.pushes == 1 and "questsPushed" or "questsRepeated")
    run.lastPushAt = now
    if outcome == PUSH.STOOD_DOWN then
        standDown(detail)
        finish(run, stopped(STOP.STOOD_DOWN))
    end
end

local function onTick()
    if state.run then
        advance(state.run, GetTime())
    end
    render()
end

local function startTicker()
    stopTicker()
    local generation = state.generation
    state.ticker = C_Timer.NewTicker(ns.QUEST_SHARE_TICK_SECONDS, function()
        if generation ~= state.generation or not state.run then
            return
        end
        local ok, err = ns.Isolation.Call(onTick)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised sharing quests", err)
        end
    end)
end

-- The whole handler (section 5). It may run inside somebody's call, so it stores the text, or that it
-- was hidden, and nothing else: no client call, no frame, no run state read.
local function onSystemMessage(text)
    local run = state.run
    if not run then
        return
    end
    local kind, plain = ClientRead.Classify(text, "string")
    if kind == PLAIN then
        if #run.inbox >= ns.QUEST_SHARE_INBOX_CAPACITY then
            bump("inboxDropped")
            return
        end
        run.inbox[#run.inbox + 1] = plain
    elseif kind == WITHHELD then
        run.hiddenReply = true
    end
end

-- Picking a zone (section 4.3) ------------------------------------------------------------------------------

-- Why every form of the command answers the same thing while sharing is off, or nil: switched off,
-- unavailable on this client, or faulted.
local function offLine()
    if state.enabled then
        return nil
    end
    local featureState, reason = ns.Registry.State(FEATURE_ID)
    if featureState == ns.FEATURE_STATE.DISABLED then
        return "quest sharing is off (/pa on questShare)"
    end
    return format("quest sharing is %s: %s", lower(tostring(featureState)), neutral(tostring(reason or "no reason given")))
end

local function standDownLine()
    return format("quest sharing stood down until /reload: %s arrived inside the share call", state.standDown)
end

local function refuse(reason, line)
    bump("sharesRefused")
    if reason == REFUSAL.DISABLED then
        line = offLine()
    elseif reason == REFUSAL.STOOD_DOWN then
        line = standDownLine()
    end
    ns.Log.Warn(line or REFUSAL_LINES[reason])
    return SHARE.REFUSED, reason
end

-- The two refusals that come before anything is read. Returns refuse's answer, or nil.
local function refusedOutright()
    if not state.enabled then
        return refuse(REFUSAL.DISABLED)
    end
    if state.standDown then
        return refuse(REFUSAL.STOOD_DOWN)
    end
    return nil
end

-- Why nothing can be picked now, or nil and the party's members.
local function whyNot(survey)
    local reading = readAndNoteParty()
    if reading.kind == PARTY.NOT_A_PARTY then
        return REFUSAL.NOT_A_PARTY
    end
    if reading.kind == PARTY.UNREAD then
        return REFUSAL.PARTY_UNREAD
    end
    if nobodyOnline(reading.members) then
        return REFUSAL.NOBODY_ONLINE
    end
    if repliesAreHidden() then
        return REFUSAL.REPLIES_HIDDEN
    end
    if not survey then
        return REFUSAL.LOG_UNREADABLE
    end
    if survey.shareable == 0 then
        return REFUSAL.NOTHING_TO_SHARE
    end
    return nil, reading.members
end

-- Surveys the log and keeps the survey; while the log does not read, the last one stays.
local function refreshSurvey()
    local survey = surveyLog()
    state.survey = survey or state.survey
    return survey
end

local function newRun(members)
    local run = {
        zones = {}, items = {}, asked = nil, openOffers = {}, party = members, seen = {}, inbox = {},
        hiddenReply = false, phase = PHASE.BETWEEN, lastPushAt = nil, ended = false,
    }
    noteMembers(run)
    return run
end

local function addZones(run, zones)
    local inRun, added = questsInRun(run), 0
    for index = 1, #zones do
        local zone, listed = zones[index], false
        for position = 1, #run.zones do
            listed = listed or run.zones[position] == zone.title
        end
        if not listed then
            run.zones[#run.zones + 1] = zone.title
        end
        for position = 1, #zone.quests do
            local quest = zone.quests[position]
            if not inRun[quest.questId] then
                run.items[#run.items + 1] = { quest = quest, outcomes = {}, pushes = 0, refused = false, skipped = nil }
                added = added + 1
            end
        end
    end
    return added
end

-- Shares one zone's quests, or every zone's: starts a run, or adds them to the live one. choice is
-- { title } or { all = true }. Returns Started or Added and how many quests, or Refused and why, said in
-- chat and counted. Nothing is pushed here: the first push is the first tick's.
--
-- pre:  from a click on a zone's row, or typed /pa share; never from a macro on a controller bar
local function shareZone(choice, origin)
    local refused, reason = refusedOutright()
    if refused then
        return refused, reason
    end
    local survey = refreshSurvey()
    local why, members = whyNot(survey)
    if why then
        return refuse(why)
    end
    local picked = {}
    for index = 1, #survey.zones do
        if choice.all or survey.zones[index].title == choice.title then
            picked[#picked + 1] = survey.zones[index]
        end
    end
    if #picked == 0 then
        return refuse(REFUSAL.NO_SUCH_ZONE)
    end

    local from = choice.all and "every zone" or neutral(choice.title)
    if state.run then
        if #offerableZones({ zones = picked }, state.run) == 0 then
            return refuse(REFUSAL.ALREADY_IN_RUN)
        end
        local added = addZones(state.run, picked)
        bump("zonesAdded")
        if origin == ORIGIN.COMMAND then
            ns.Log.Info(format("sharing %s more, from %s", countOf(added, "quest"), from))
        end
        return SHARE.ADDED, added
    end

    local token = ns.Dispatch.Subscribe(FEATURE_ID, "CHAT_MSG_SYSTEM", onSystemMessage)
    if not token then
        return refuse(REFUSAL.NO_REPLY_EVENT)
    end
    state.replyToken = token
    local run = newRun(members)
    local quests = addZones(run, picked)
    state.run = run
    bump("runsStarted")
    startTicker()
    if origin == ORIGIN.COMMAND then
        ns.Log.Info(format("sharing %s from %s; /pa share stop ends it", countOf(quests, "quest"), from))
    end
    return SHARE.STARTED, quests
end

-- The box and the zone list (section 6) -----------------------------------------------------------------------

local function combinedBagShown()
    local bag = _G.ContainerFrameCombinedBags
    if not bag then
        return false
    end
    local kind, shown = ClientRead.Call(bag.IsShown, "boolean", bag)
    return kind == PLAIN and shown == true
end

-- Minutes and seconds, rounded up, as a countdown reads. The hundredth absorbs the float error of a
-- time less the clock it was made from (Phase 27 section 21).
local function clockText(seconds)
    seconds = max(0, ceil(seconds - 0.01))
    return format("%d:%02d", floor(seconds / 60), seconds % 60)
end

local function progressText(run)
    local far = progress(run)
    return format("%s%d of %d", far.kind == PROGRESS.AGAIN and "Again " or "", far.done, far.total)
end

local function emptySurvey()
    return { zones = {}, shareable = 0, notShareable = 0, collapsed = 0 }
end

-- What the box shows: the first state that applies (section 6.3).
local function boxView()
    local survey, run = state.survey or emptySurvey(), state.run
    if state.standDown then
        return { share = false, stop = false, first = "Unavailable", second = "" }
    end
    if run then
        local second
        local longest = ceiling(run, GetTime(), state.settings.answerSeconds)
        if run.phase == PHASE.HELD then
            second = "In combat"
        elseif longest then
            second = "at most " .. clockText(longest)
        else
            second = run.asked and run.asked.item.quest.zone or ""
        end
        return { share = #offerableZones(survey, run) > 0, stop = true, first = progressText(run), second = second }
    end
    if repliesAreHidden() then
        return { share = false, stop = false, first = "Share outside", second = "" }
    end
    if survey.shareable == 0 then
        return {
            share = false, stop = false, first = "Nothing to share",
            second = survey.collapsed > 0 and format("%d collapsed", survey.collapsed) or "",
        }
    end
    return {
        share = true, stop = false, first = format("%d to share", survey.shareable),
        second = state.lastRun and "Last: " .. takenText(state.lastRun.taken) or "",
    }
end

local function colourTexture(texture, colour)
    if texture.SetColorTexture then
        texture:SetColorTexture(colour[1], colour[2], colour[3], colour[4])
    else
        texture:SetTexture(colour[1], colour[2], colour[3], colour[4])
    end
end

-- Lit is enabled and the lit look; dim, disabled and the dim look. What was drawn is remembered: an
-- OnClick on a button drawn dim does nothing.
local function drawButton(button, lit)
    ns.Look.Dress(button, lit and BUTTON.LIT or BUTTON.DIM)
    if lit then
        button:Enable()
    else
        button:Disable()
    end
    button.lit = lit
end

local function stopLeaveLooks()
    if state.leaveTicker and state.leaveTicker.Cancel then
        state.leaveTicker:Cancel()
    end
    state.leaveTicker = nil
end

local function closeList()
    state.listOpen = false
    stopLeaveLooks()
    if state.list then
        state.list.frame:Hide()
    end
end

-- Closes the open list once the mouse has left the box and it. By a timer of its own, because this box looks once a second;
-- whatever closes the list stops it.
local function startLeaveLooks()
    stopLeaveLooks()
    local leaving, ticker = ns.LeaveWatch.New(), nil
    ticker = C_Timer.NewTicker(ns.LIST_LEAVE_LOOK_SECONDS, function()
        if state.leaveTicker ~= ticker then
            return
        end
        local ok, err = ns.Isolation.Call(function()
            if ns.LeaveWatch.HasLeft(leaving, { state.box.frame, state.list.frame }, GetTime()) then
                bump("listsLeft")
                closeList()
            end
        end)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised looking whether the mouse has left the zone list", err)
        end
    end)
    state.leaveTicker = ticker
end

local function placeListItem(region, top)
    local frame, padding = state.list.frame, ns.QUEST_SHARE_PADDING
    region:ClearAllPoints()
    region:SetPoint("TOPLEFT", frame, "TOPLEFT", padding, -top)
    region:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -padding, -top)
end

-- Fills the rows with what can be picked now, "All zones" after them when there are two zones or more,
-- then the notes. A row keeps its zone's title, never its position: the log may move before a click.
local function fillList()
    local list, survey = state.list, state.survey or emptySurvey()
    local zones = offerableZones(survey, state.run)
    local shown, total = min(#zones, ns.QUEST_SHARE_ZONE_ROWS), 0
    for index = 1, #zones do
        total = total + #zones[index].quests
    end
    local top = ns.QUEST_SHARE_PADDING
    local function show(row, choice, title, count)
        row.choice = choice
        row.title:SetText(title)
        row.count:SetText(tostring(count))
        placeListItem(row, top)
        row:Show()
        top = top + ns.QUEST_SHARE_ROW_HEIGHT
    end
    for index = 1, ns.QUEST_SHARE_ZONE_ROWS do
        local zone = index <= shown and zones[index]
        if zone then
            show(list.rows[index], { title = zone.title }, zone.title, #zone.quests)
        else
            list.rows[index].choice = nil
            list.rows[index]:Hide()
        end
    end
    if #zones >= 2 then
        show(list.all, { all = true }, "All zones", total)
    else
        list.all.choice = nil
        list.all:Hide()
    end
    local notes = {}
    if survey.collapsed > 0 then
        notes[#notes + 1] = format("%d under collapsed headers", survey.collapsed)
    end
    if #zones > shown then
        notes[#notes + 1] = format("%d more zones: /pa share", #zones - shown)
    end
    for index = 1, #list.notes do
        local note = list.notes[index]
        note:SetText(notes[index] or "")
        if notes[index] then
            placeListItem(note, top)
            note:Show()
            top = top + ns.QUEST_SHARE_LINE_HEIGHT
        else
            note:Hide()
        end
    end
    list.frame:SetHeight(top + ns.QUEST_SHARE_PADDING)
end

-- What the box hangs under: the lowest frame of the group above it, or nothing. Nothing hangs under this box.
local function frameAbove()
    local scan = ns.AuctionScan
    return scan and scan.GroupBottom and scan.GroupBottom() or nil
end

-- Re-anchored only when the frame it hangs under changes. Two points give it that frame's width; with
-- nothing of the group above it, its own, at the bag's top left.
local function anchorBox(box)
    local above = frameAbove()
    local target = above or _G.ContainerFrameCombinedBags
    if box.anchoredTo == target then
        return
    end
    local frame = box.frame
    frame:ClearAllPoints()
    if above then
        frame:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -ns.WINDOW_GAP)
        frame:SetPoint("TOPRIGHT", above, "BOTTOMRIGHT", 0, -ns.WINDOW_GAP)
    elseif target then
        frame:SetWidth(ns.QUEST_SHARE_BOX_WIDTH)
        frame:SetPoint("TOPRIGHT", target, "TOPLEFT", ns.QUEST_SHARE_OFFSET_X, ns.QUEST_SHARE_OFFSET_Y)
    end
    box.anchoredTo = target
end

local function boxDue()
    return state.enabled and state.settings.showShareBox and state.bagShown and state.inParty
end

-- Draws the box from state, and the list while it is open. The list closes when the box hides and when
-- Share goes dim.
render = function()
    local box = state.box
    if not box then
        return
    end
    if not boxDue() then
        closeList()
        box.frame:Hide()
        box.visible = false
        return
    end
    anchorBox(box)
    local view = boxView()
    drawButton(box.share, view.share)
    drawButton(box.stop, view.stop)
    box.first:SetText(view.first)
    box.second:SetText(view.second)
    if not view.share then
        closeList()
    elseif state.listOpen then
        fillList()
    end
    box.frame:Show()
    box.visible = true
end

-- Reads the party and, when the box is due, the log; then redraws. The layout job's, the poll's and the
-- list's opening.
local function refresh()
    readAndNoteParty()
    if boxDue() then
        refreshSurvey()
    end
    render()
end

local function onShareClick()
    if not state.box.share.lit then
        return
    end
    if state.listOpen then
        closeList()
        return
    end
    state.listOpen = true
    refresh()
    if state.listOpen then
        state.list.frame:Show()
        startLeaveLooks()
    end
end

local function onStopClick()
    if not state.box.stop.lit or not state.run then
        return
    end
    finish(state.run, stopped(STOP.USER))
    render()
end

local function onRowClick(row)
    local choice = row.choice
    if not choice then
        return
    end
    closeList()
    shareZone(choice, ORIGIN.BOX)
    render()
end

-- The engine's dispatch of a click to our own button, isolated like a handler.
local function clickHandler(action)
    return function(button)
        local ok, err = ns.Isolation.Call(action, button)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised handling a share box click", err)
        end
    end
end

local function newText(parent, justify)
    local text = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

local function newButton(parent, height, action)
    local button = CreateFrame("Button", nil, parent)
    button:SetHeight(height)
    button:EnableMouse(true)
    button:RegisterForClicks("LeftButtonUp")
    button:SetScript("OnClick", clickHandler(action))
    return button
end

local function newBoxButton(parent, label, action)
    local button = newButton(parent, ns.QUEST_SHARE_BUTTON_HEIGHT, action)
    button.background = button:CreateTexture(nil, "BACKGROUND")
    button.background:SetAllPoints(button)
    button.label = newText(button, "CENTER")
    button.label:SetPoint("CENTER", button, "CENTER", 0, 0)
    button.label:SetText(label)
    button.lit = false
    button:Show()
    return button
end

-- A zone's row: its title, its count, and a texture in the HIGHLIGHT layer, which the engine shows under
-- the mouse with no script of ours.
local function newRow(parent)
    local row = newButton(parent, ns.QUEST_SHARE_ROW_HEIGHT, onRowClick)
    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints(row)
    colourTexture(highlight, ROW_HIGHLIGHT)
    row.count = newText(row, "RIGHT")
    row.count:SetPoint("RIGHT", row, "RIGHT", -ROW_TEXT_INSET, 0)
    row.title = newText(row, "LEFT")
    row.title:SetPoint("LEFT", row, "LEFT", ROW_TEXT_INSET, 0)
    row.title:SetPoint("RIGHT", row.count, "LEFT", -ROW_TEXT_INSET, 0)
    row:Hide()
    return row
end

-- Two panels, two buttons and 21 rows, made once at enable under UIParent and reused: nothing is created
-- while a bag is open (Patch 01 section 0.2).
local function ensureFrames()
    if state.box then
        return
    end
    local padding, gap = ns.QUEST_SHARE_PADDING, ns.QUEST_SHARE_GAP
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonQuestShare",
        width = ns.QUEST_SHARE_BOX_WIDTH,
        height = BOX_HEIGHT,
        strata = "MEDIUM",
        ownerKey = "questshare",
        ownerLabel = "the share box",
    })
    local frame = chrome.frame
    local share = newBoxButton(frame, "Share", onShareClick)
    share:SetPoint("TOPLEFT", frame, "TOPLEFT", padding, -padding)
    share:SetPoint("TOPRIGHT", frame, "TOP", -gap / 2, -padding)
    local stop = newBoxButton(frame, "Stop", onStopClick)
    stop:SetPoint("TOPLEFT", frame, "TOP", gap / 2, -padding)
    stop:SetPoint("TOPRIGHT", frame, "TOPRIGHT", -padding, -padding)
    local first = newText(frame, "LEFT")
    first:SetHeight(ns.QUEST_SHARE_LINE_HEIGHT)
    first:SetPoint("TOPLEFT", share, "BOTTOMLEFT", 0, -gap)
    first:SetPoint("TOPRIGHT", stop, "BOTTOMRIGHT", 0, -gap)
    local second = newText(frame, "LEFT")
    second:SetHeight(ns.QUEST_SHARE_LINE_HEIGHT)
    second:SetPoint("TOPLEFT", first, "BOTTOMLEFT", 0, -gap)
    second:SetPoint("TOPRIGHT", first, "BOTTOMRIGHT", 0, -gap)

    local listChrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonQuestShareZones",
        width = ns.QUEST_SHARE_LIST_WIDTH,
        height = padding * 2 + ns.QUEST_SHARE_ROW_HEIGHT,
        strata = ns.QUEST_SHARE_LIST_STRATA,
        ownerKey = "questsharezones",
        ownerLabel = "the zone list",
    })
    local list = { chrome = listChrome, frame = listChrome.frame, rows = {}, notes = {} }
    list.frame:SetClampedToScreen(true)
    list.frame:SetPoint("TOPRIGHT", frame, "TOPLEFT", -ns.WINDOW_GAP, 0)
    for index = 1, ns.QUEST_SHARE_ZONE_ROWS do
        list.rows[index] = newRow(list.frame)
    end
    list.all = newRow(list.frame)
    for index = 1, 2 do
        local note = newText(list.frame, "LEFT")
        note:SetHeight(ns.QUEST_SHARE_LINE_HEIGHT)
        note:Hide()
        list.notes[index] = note
    end

    state.box = { chrome = chrome, frame = frame, share = share, stop = stop, first = first, second = second }
    state.list = list
    state.builds = state.builds + 1
end

-- When the box shows (section 6.2): the scan box's way ------------------------------------------------------------

local function stopPoll()
    if state.poll and state.poll.Cancel then
        state.poll:Cancel()
    end
    state.poll = nil
end

local function startPoll()
    stopPoll()
    local generation = state.generation
    state.poll = C_Timer.NewTicker(ns.QUEST_SHARE_POLL_SECONDS, function()
        if generation ~= state.generation or not state.bagShown then
            return
        end
        local ok, err = ns.Isolation.Call(function()
            if not combinedBagShown() then
                state.bagShown = false
                stopPoll()
            end
            refresh()
        end)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised refreshing the share box", err)
        end
    end)
end

-- A frame after the bag's callbacks, which come in no fixed order, so the group above has settled
-- (Phase 23 section 4.2). If the queue refuses, the box draws at once and the poll corrects it.
local function scheduleLayout()
    if ns.WorkQueue.IsLive(state.layoutJob) then
        return
    end
    state.layoutJob = ns.WorkQueue.Start(FEATURE_ID, "share box layout", function()
        state.layoutJob = nil
        refresh()
        return STEP.DONE
    end)
    if not state.layoutJob then
        refresh()
    end
end

local function onBagSignal()
    if not state.enabled then
        return
    end
    local shown = combinedBagShown()
    if shown and not state.bagShown then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    elseif not shown and state.bagShown then
        state.bagShown = false
        stopPoll()
        render()
    end
end

-- /pa share (section 9) ---------------------------------------------------------------------------------------------

local function counterLine(values)
    local parts = {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, (values or {})[name] or 0)
    end
    return concat(parts, " ")
end

local function sayCounters()
    ns.Log.Info("  counters: " .. counterLine(counters()))
end

-- The state, each zone numbered, what cannot be shared, the last run and the counters.
local function report()
    if state.standDown then
        ns.Log.Warn(standDownLine())
        sayCounters()
        return
    end
    local survey = refreshSurvey()
    local run = state.run
    if run then
        local longest = ceiling(run, GetTime(), state.settings.answerSeconds)
        ns.Log.Info(format("quest sharing: %s%s%s", progressText(run), longest and ", at most " .. clockText(longest) or "",
            run.phase == PHASE.HELD and ", waiting for the fight to end" or ""))
    else
        local why = whyNot(survey)
        ns.Log.Info("quest sharing: " .. (why and REFUSAL_LINES[why] or "ready"))
    end
    if survey then
        local zones = offerableZones(survey, run)
        state.printed = {}
        for index = 1, #zones do
            state.printed[index] = zones[index].title
            ns.Log.Info(format("  %d. %s: %s", index, neutral(zones[index].title), countOf(#zones[index].quests, "quest")))
        end
        if survey.notShareable > 0 then
            ns.Log.Info(format("  %s cannot be shared", countOf(survey.notShareable, "quest")))
        end
        if survey.collapsed > 0 then
            ns.Log.Info(format("  %s under collapsed headers: expand them in the quest log",
                countOf(survey.collapsed, "quest")))
        end
    end
    if state.lastRun then
        for index, line in ipairs(summaryLines(state.lastRun)) do
            ns.Log.Info((index == 1 and "  last run: " or "  ") .. line)
        end
    end
    sayCounters()
end

-- A number is looked up in what was printed, then shared by its title: a log that has moved cannot send
-- another zone's quests.
local function shareByNumber(number)
    if not state.printed then
        ns.Log.Warn("type /pa share first: it numbers the zones")
        return
    end
    local title = state.printed[number]
    if not title then
        ns.Log.Warn(format("the list last printed has no number %d", number))
        return
    end
    shareZone({ title = title }, ORIGIN.COMMAND)
end

-- By title, case ignored: the whole title, else the one zone holding the text. What was typed is user
-- text: it is neutralized wherever it is echoed.
local function shareByText(text)
    local survey = refreshSurvey()
    if not survey then
        refuse(REFUSAL.LOG_UNREADABLE)
        return
    end
    local wanted, whole, holding = lower(text), nil, {}
    for index = 1, #survey.zones do
        local title = survey.zones[index].title
        if lower(title) == wanted then
            whole = whole or title
        elseif find(lower(title), wanted, 1, true) then
            holding[#holding + 1] = title
        end
    end
    if not whole and #holding > 1 then
        ns.Log.Warn(format("%d zones match %s: %s", #holding, neutral(text), listText(holding, #holding)))
        return
    end
    local title = whole or holding[1]
    if not title then
        refuse(REFUSAL.NO_SUCH_ZONE, format("no zone with a quest to share matches %s", neutral(text)))
        return
    end
    shareZone({ title = title }, ORIGIN.COMMAND)
end

local function command(text)
    local word = lower(text)
    if word == "" or word == "stop" then
        local off = offLine()
        if off then
            ns.Log.Warn(off)
        elseif word == "" then
            report()
        elseif state.standDown then
            ns.Log.Warn(standDownLine())
        elseif state.run then
            finish(state.run, stopped(STOP.USER))
        else
            ns.Log.Info("nothing is being shared")
        end
    elseif refusedOutright() then
        return
    elseif word == "all" then
        shareZone({ all = true }, ORIGIN.COMMAND)
    elseif match(text, "^%d+$") then
        shareByNumber(tonumber(text))
    else
        shareByText(text)
    end
    render()
end

-- Lifecycle -------------------------------------------------------------------------------------------------------------

local BAG_EVENTS = { "ContainerFrame.OpenBag", "ContainerFrame.CloseBag" }
local REQUIRED_LOG_API = {
    "IsPushableQuest", "GetInfo", "GetNumQuestLogEntries", "GetLogIndexForQuestID", "GetQuestIDForLogIndex",
}

local function readSettings(config)
    local settings, own = config and config.settings or {}, state.settings
    own.showShareBox = settings.showShareBox ~= false
    own.endToast = settings.endToast ~= false
    own.answerSeconds = type(settings.answerSeconds) == "number" and settings.answerSeconds or 20
end

-- What enable requires: any one missing leaves the feature Unavailable.
local function missingRequirement()
    for _, name in ipairs({ "QuestLogPushQuest", "IsInGroup", "IsInRaid" }) do
        if not ClientRead.Available(_G[name]) then
            return "this client has no " .. name
        end
    end
    for _, name in ipairs(REQUIRED_LOG_API) do
        if not ClientRead.Available(questLogFunction(name)) then
            return "this client has no C_QuestLog." .. name
        end
    end
    local timer = _G.C_Timer
    if type(timer) ~= "table" or not ClientRead.Available(timer.NewTicker) then
        return "this client has no C_Timer.NewTicker"
    end
    return nil
end

local function unavailable(reason)
    ns.Log.Once("questshare:api", "quest sharing is off: " .. reason)
    return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
end

local function enable(config)
    readSettings(config)
    local missing = missingRequirement()
    if missing then
        return unavailable(missing)
    end
    local matchers, withoutMatcher = buildMatchers()
    if #withoutMatcher > 0 then
        counters().repliesUnavailable = #withoutMatcher
    end
    if #matchers == 0 then
        return unavailable("this client has none of the strings that answer a shared quest")
    end
    if #withoutMatcher > 0 then
        ns.Log.Once("questshare:strings", format(
            "quest sharing cannot read %s; a member answered that way reads as no reply", concat(withoutMatcher, ", ")))
    end
    for index = 1, #BAG_EVENTS do
        local token, reason = ns.Dispatch.SubscribeCallback(FEATURE_ID, BAG_EVENTS[index], onBagSignal)
        if not token then
            return unavailable(format("cannot follow %s (%s)", BAG_EVENTS[index], tostring(reason)))
        end
    end
    ensureFrames()
    state.matchers = matchers
    state.enabled = true
    state.generation = state.generation + 1
    if combinedBagShown() then
        state.bagShown = true
        scheduleLayout()
        startPoll()
    end
    return true
end

-- Ends a live run without a summary. Registry releases the subscriptions and cancels the layout job after
-- this returns; the ticker and the poll are ours to cancel. A stand-down outlives it.
local function disable()
    if state.run then
        state.run.ended = true
        state.run = nil
        bump("runsCancelled")
    end
    state.enabled = false
    state.generation = state.generation + 1
    stopTicker()
    stopPoll()
    unsubscribeReplies()
    state.layoutJob = nil
    state.bagShown = false
    state.inParty = false
    render()
end

-- Every key applies live. A new answerSeconds counts from the next tick, for the quest already asked too.
local function onConfigChanged(config)
    readSettings(config)
    if state.bagShown then
        refresh()
    else
        render()
    end
    return ns.CONFIG_RESULT.APPLIED
end

local KIND, UNIT = ns.ConfigSchema.KIND, ns.ConfigSchema.UNIT

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Quest sharing",
    description = "Offers a quest log zone's quests to your party, one at a time, and says who took which. In a party only, and outside dungeons and raids, where the game hides the replies.",
    settingsPage = ns.SETTINGS_PAGE.QUESTS,
    settingsOrder = 40,
    settings = {
        showShareBox = true,
        answerSeconds = 20,
        endToast = true,
    },
    schema = {
        showShareBox = {
            kind = KIND.TOGGLE, label = "Show the share box by the bags", order = 1,
            description = "While you are in a party: Share lists your quest log's zones, and offers the one you pick to the party. Clicked with the mouse; /pa share does the same.",
        },
        answerSeconds = {
            kind = KIND.NUMBER, label = "Seconds to wait for an answer", order = 2, unit = UNIT.SECONDS,
            minimum = 5, maximum = 60, step = 5,
            description = "How long each quest waits for someone to accept or decline before the next is offered.",
        },
        endToast = { kind = KIND.TOGGLE, label = "Toast when sharing ends", order = 3 },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- What /pa share runs and the harness reads ------------------------------------------------------------------------------

ns.QuestShare = {
    COUNTER_NAMES = COUNTER_NAMES,
    ORIGIN = ORIGIN,
    OUTCOME = OUTCOME,
    PHASE = PHASE,
    REFUSAL = REFUSAL,
    SHARE = SHARE,

    -- Typed in chat only, never from a macro on a controller bar (Patch 03 section 6.3). Isolated like a
    -- handler: an error faults the feature instead of reaching the caller.
    Command = function(text)
        local ok, err = ns.Isolation.Call(command, text or "")
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised running /pa share", err)
        end
    end,

    CounterLine = counterLine,

    Inspect = function()
        local run, box = state.run, state.box
        return {
            enabled = state.enabled,
            settings = state.settings,
            standDown = state.standDown,
            run = run,
            progress = run and progress(run) or nil,
            ceiling = run and ceiling(run, GetTime(), state.settings.answerSeconds) or nil,
            lastRun = state.lastRun,
            survey = state.survey,
            offerable = state.survey and offerableZones(state.survey, run) or {},
            ticking = state.ticker ~= nil,
            polling = state.poll ~= nil,
            subscribed = state.replyToken ~= nil,
            matchers = #state.matchers,
            builds = state.builds,
            boxShown = box ~= nil and box.visible == true,
            listShown = state.listOpen,
            box = box,
            list = state.list,
            printed = state.printed,
            counters = counters(),
        }
    end,
}
