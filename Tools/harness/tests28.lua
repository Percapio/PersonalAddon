-- Phase 28 offline checks (Architecture/20261225-Phase28.md section 14.1). Sessions: "phase28" and
-- "phase28-noapi" (no QuestLogPushQuest). Groups: M the moves to Core, G the gate, Z zones, R replies,
-- A the run, I inside the call, S the summary, B the box, K commands, C lifecycle, F failures (section
-- 16's that no other group reaches), X never, V the version. The members are invented.

local ns = HARNESS_NS
local SESSION = HARNESS_SESSION
local format = string.format
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function slash(text)
    SlashCmdList.PERSONALADDON_DEBUG(text)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return table.concat(lines, "\n")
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

local function frames(count)
    for _ = 1, count or 1 do
        HARNESS.frame()
    end
end

local function counter(name)
    return ns.Diagnostics.CountersFor("questShare")[name] or 0
end

if SESSION == "phase28-noapi" then
    QuestLogPushQuest = nil
end

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

local QS = ns.QuestShare
local CR = ns.ClientRead
local STATE = ns.FEATURE_STATE
local function view()
    return QS.Inspect()
end
local function featureState()
    return (ns.Registry.State("questShare"))
end

-- The party and the log ------------------------------------------------------------------------------

local ANNA = { name = "Anna", surname = "Ash" }
local BRAM = { name = "Bram", surname = "Birch" }
local CORA = { name = "Cora", surname = "Cedar" }
local DIRK = { name = "Dirk", surname = "Dale" }

local function full(member)
    return member.name .. " " .. member.surname
end

local function offline(member)
    return { name = member.name, surname = member.surname, online = false }
end

local function quest(questId, title)
    return { questId = questId, title = title or ("Title " .. questId), level = 10 }
end

local function header(title, collapsed)
    return { header = title, collapsed = collapsed == true }
end

-- One zone, "Zul'Farrak", of quests first to last.
local function zoneOf(first, last)
    local entries = { header("Zul'Farrak") }
    for questId = first, last do
        entries[#entries + 1] = quest(questId)
    end
    return entries
end

-- Every scenario starts here: nothing running, the feature on, every knob at its default.
local function fresh(party, log)
    if view().run then
        slash("share stop")
    end
    if featureState() ~= STATE.ENABLED then
        slash("off questShare")
        slash("on questShare")
    end
    HARNESS.resetSharing()
    HARNESS.group = "Party"
    HARNESS.setParty(party or { ANNA, BRAM, CORA, DIRK })
    HARNESS.restrictedMap, HARNESS.restrictionReadable = false, true
    HARNESS.playerInCombat, HARNESS.combatSecret = false, false
    HARNESS.infoWithheld, HARNESS.questLogReadable = {}, true
    HARNESS.setLog(log or zoneOf(1, 4))
end

local function script(questId, ...)
    HARNESS.shareScript[questId] = { ... }
end

-- The same answer from every member given, a tenth of a second after the push.
local function all(name, ...)
    local replies = {}
    for index, member in ipairs({ ... }) do
        replies[index] = { 0.1, name, full(member) }
    end
    return replies
end

local function start(what)
    slash("share " .. (what or "all"))
    return view().run
end

-- Steps until the run ends or seconds have passed. Returns whether it ended.
local function toEnd(seconds)
    local limit = HARNESS.now + (seconds or 200)
    while view().run and HARNESS.now < limit do
        HARNESS.frame(0.05)
    end
    return view().run == nil
end

local function toPush(count, seconds)
    local limit = HARNESS.now + (seconds or 60)
    while #HARNESS.pushes < count and HARNESS.now < limit do
        HARNESS.frame(0.05)
    end
    return #HARNESS.pushes >= count
end

local function pushed()
    local ids = {}
    for index, push in ipairs(HARNESS.pushes) do
        ids[index] = tostring(push.questId)
    end
    return table.concat(ids, ",")
end

local function itemOf(run, questId)
    for _, item in ipairs(run.items) do
        if item.quest.questId == questId then
            return item
        end
    end
    return nil
end

local function outcome(run, questId, member)
    local item = itemOf(run, questId)
    local found = item and item.outcomes[full(member)]
    if not found then
        return "-"
    end
    return found.reason and format("%s(%s)", found.kind, found.reason) or found.kind
end

-- The box --------------------------------------------------------------------------------------------

local function openBag()
    ContainerFrameCombinedBags:Show()
    frames(3)
end

local function closeBag()
    ContainerFrameCombinedBags:Hide()
    frames(3)
end

local function boxLines()
    local box = view().box
    return box.first.text .. " | " .. box.second.text
end

local function shareLit()
    return view().box.share.lit
end

local function stopLit()
    return view().box.stop.lit
end

-- The rows on screen, top to bottom, as "title:count".
local function rowTexts()
    local list, parts = view().list, {}
    for _, row in ipairs(list.rows) do
        if row.shown then
            parts[#parts + 1] = row.title.text .. ":" .. row.count.text
        end
    end
    if list.all.shown then
        parts[#parts + 1] = list.all.title.text .. ":" .. list.all.count.text
    end
    return table.concat(parts, ", ")
end

local function noteTexts()
    local parts = {}
    for _, note in ipairs(view().list.notes) do
        if note.shown then
            parts[#parts + 1] = note.text
        end
    end
    return table.concat(parts, ", ")
end

local function rowNamed(title)
    local list = view().list
    for _, row in ipairs(list.rows) do
        if row.shown and row.title.text == title then
            return row
        end
    end
    return list.all.shown and title == "All zones" and list.all or nil
end

local function poll()
    HARNESS.advance(1.1)
end

-- Toasts the feature posts, recorded on their way through.
local posted = {}
if ns.Toasts then
    local realPost = ns.Toasts.Post
    ns.Toasts.Post = function(request)
        posted[#posted + 1] = request
        return realPost(request)
    end
end

-- X: the spies, as a delta around every group.
local function spies()
    local total = 0
    for _, name in ipairs({ "AddQuestWatch", "RemoveQuestWatch", "SortQuestWatches", "SetSuperTrackedQuestID",
        "ClearAllSuperTracked", "ExpandQuestHeader", "CollapseQuestHeader", "SelectQuestLogEntry",
        "RequestLoadQuestByID", "ShowUIPanel", "HideUIPanel", "SetCVar", "QuestMapFrame_", "MenuUtil",
        "GameTooltip" }) do
        total = total + (HARNESS.spies27[name] or 0)
    end
    for _, calls in pairs(HARNESS.spies28) do
        total = total + calls
    end
    return total
end
local spiesBefore = spies()

-- M: the moves to Core ----------------------------------------------------------------------------------

local function moveChecks()
    local Format = ns.ClientFormat
    local two = Format.Compile("%s has %d left.", true)
    local read = Format.Extract("Anna Ash has 3 left.", two)
    check("M1 %s and %d, in order", read and read[1] == "Anna Ash" and read[2] == "3", read and read[1])
    check("M1 anchored: the whole text or nothing", Format.Extract("So Anna Ash has 3 left. Yes", two) == nil)
    local swapped = Format.Compile("%2$s gave it to %1$s", true)
    read = Format.Extract("Bram gave it to Anna", swapped)
    check("M1 numbered arguments by their number", read and read[1] == "Anna" and read[2] == "Bram", read and read[1])
    read = Format.Extract("50% of it", Format.Compile("%d%% of %s", true))
    check("M1 %% is a percent sign", read and read[1] == "50" and read[2] == "it", read and read[1])
    local none = Format.Compile("That quest cannot be shared.", true)
    read = Format.Extract("That quest cannot be shared.", none)
    check("M1 no placeholder: an empty list when it fits", read ~= nil and next(read) == nil)
    check("M1 and nothing when it does not", Format.Extract("That quest cannot be shared!", none) == nil)
    check("M1 an unsupported placeholder is refused", Format.Compile("%5.2f", true) == nil
        and Format.Compile("half of %", true) == nil)

    local FullName = ns.UnitIdentity.FullNameFor
    local function nameOf(member)
        HARNESS.setParty({ member })
        local kind, name = FullName("party1")
        return kind, name
    end
    local kind, name = nameOf(ANNA)
    check("M2 a first name and a surname, joined", kind == CR.PLAIN and name == "Anna Ash", name)
    kind, name = nameOf({ name = "Anna" })
    check("M2 no surname", kind == CR.PLAIN and name == "Anna", name)
    kind, name = nameOf({ name = "Anna", surname = "" })
    check("M2 an empty surname", kind == CR.PLAIN and name == "Anna", name)
    kind, name = nameOf({ name = "Anna", surname = HARNESS.SECRET })
    check("M2 a withheld surname is Withheld", kind == CR.WITHHELD and name == CR.SECRET_VALUE, tostring(kind))
    HARNESS.setParty({})
    kind = FullName("party1")
    check("M2 no unit is Absent", kind == CR.ABSENT, tostring(kind))
    kind = nameOf({ name = "", surname = "Ash" })
    check("M2 an empty first name is Absent", kind == CR.ABSENT, tostring(kind))
    kind = nameOf({ name = "Unknown" })
    check("M2 \"Unknown\" is Absent", kind == CR.ABSENT, tostring(kind))
    kind = nameOf({ name = "Unknown", surname = "Ash" })
    check("M2 and with a surname too", kind == CR.ABSENT, tostring(kind))

    HARNESS.setLog({
        quest(10), header("One"), quest(11), { header = "Two", titleWithheld = true }, quest(12), header("Three"),
        quest(13), header(""), quest(14), { questId = 15, title = "Hidden", hidden = true },
        { questId = 16, title = "Task", task = true }, { questId = 17, title = "Bounty", bounty = true },
        quest(18), header("Four", true), quest(19), quest(20),
    })
    HARNESS.infoWithheld[13] = true
    local visited = {}
    local tally = ns.QuestLog.Walk(function(questAt)
        visited[#visited + 1] = format("%d@%d=%s", questAt.questId, questAt.logIndex, tostring(questAt.header))
    end)
    check("M3 each quest at its index, under its header; an unreadable header and an empty one clear the one before",
        table.concat(visited, " ") == "10@1=nil 11@3=One 12@5=nil 13@7=Three 14@9=nil", table.concat(visited, " "))
    check("M3 hidden, task and bounty entries are skipped", tally.skipped == 3, tally.skipped)
    check("M3 an unreadable entry is counted, not visited", tally.unreadable == 1, tally.unreadable)
    check("M3 the quests under a collapsed header are counted", tally.collapsed == 2 and tally.inLog == 11,
        tally.collapsed .. " of " .. tally.inLog)
    HARNESS.infoWithheld = {}
    HARNESS.questLogReadable = false
    local calls = 0
    check("M3 an unreadable count answers nothing and visits nothing",
        ns.QuestLog.Walk(function() calls = calls + 1 end) == nil and calls == 0, calls)
    HARNESS.questLogReadable = true
end

-- G: the gate ----------------------------------------------------------------------------------------------

local function gateChecks()
    fresh()
    openBag()
    check("G1 in a party the box shows with the bag", view().boxShown and view().box.frame.shown)
    HARNESS.group = "Solo"
    poll()
    check("G1 alone: hidden", not view().boxShown and not view().box.frame.shown)
    HARNESS.group = "Raid"
    poll()
    check("G1 in a raid: hidden", not view().boxShown and not view().box.frame.shown)
    local mark = #HARNESS.chat
    slash("share all")
    check("G1 and a pick is refused in words", has(chatSince(mark), "quests are shared with a party") and not view().run,
        chatSince(mark))
    HARNESS.group = "Party"
    poll()
    check("G1 in a party again: shown", view().boxShown)

    for _, shut in ipairs({ "restrictedMap", "chatLockdown" }) do
        fresh()
        HARNESS[shut] = true
        poll()
        check("G2 " .. shut .. " alone: \"Share outside\", Share dim", boxLines() == "Share outside | " and not shareLit(),
            boxLines())
        mark = #HARNESS.chat
        slash("share all")
        check("G2 " .. shut .. " alone: /pa share all is refused in words",
            view().run == nil and has(chatSince(mark), "the game hides the replies here"), chatSince(mark))
        if view().run then
            slash("share stop")
        end
        HARNESS[shut] = false
    end

    fresh()
    HARNESS.chatLockdown = HARNESS.SECRET
    local before = counter("lockdownUnread")
    start()
    check("G3 a secret lockdown read is counted and refuses nothing", view().run ~= nil
        and counter("lockdownUnread") > before, counter("lockdownUnread") - before)
    fresh()
    local real = C_ChatInfo.InChatMessagingLockdown
    C_ChatInfo.InChatMessagingLockdown = nil
    before = counter("lockdownUnread")
    start()
    check("G3 and so is a missing one", view().run ~= nil and counter("lockdownUnread") > before,
        counter("lockdownUnread") - before)
    slash("share stop")
    C_ChatInfo.InChatMessagingLockdown = real
    fresh()
    HARNESS.restrictionReadable = false
    before = counter("mapUnread")
    start()
    check("G3 an unreadable map is counted and refuses nothing", view().run ~= nil and counter("mapUnread") > before,
        counter("mapUnread") - before)

    fresh({ offline(ANNA), offline(BRAM) })
    mark = #HARNESS.chat
    slash("share all")
    check("G4 nobody online: refused", view().run == nil and has(chatSince(mark), "nobody else in your party is online"),
        chatSince(mark))

    fresh({ ANNA })
    HARNESS.playerInCombat = true
    local run = start()
    HARNESS.advance(5)
    check("G5 a pick in combat starts Held and pushes nothing", run ~= nil and view().run == run and run.phase == "Held"
        and #HARNESS.pushes == 0, run and run.phase)
    HARNESS.playerInCombat = false
    HARNESS.advance(0.5)
    check("G5 until the fight ends", #HARNESS.pushes == 1, #HARNESS.pushes)
    closeBag()
end

-- Z: zones ---------------------------------------------------------------------------------------------------

local function zoneChecks()
    local function open()
        if view().listShown then
            HARNESS.click(view().box.share)
        end
        HARNESS.click(view().box.share)
    end
    fresh(nil, { header("Tanaris"), quest(1), quest(2), header("Felwood"), quest(3), quest(4), quest(5),
        header("Winterspring"), quest(6) })
    HARNESS.unshareable[4] = true
    HARNESS.sessionDisabled[5] = true
    HARNESS.unshareable[6] = true
    openBag()
    open()
    check("Z1 zones and their quests in log order, with their counts; a zone with none is left out",
        rowTexts() == "Tanaris:2, Felwood:1, All zones:3", rowTexts())
    check("Z1 a quest that cannot be shared, or that a session disables, is counted", view().survey.notShareable == 3
        and view().survey.shareable == 3, view().survey.notShareable)
    check("Z3 \"All zones\" last", rowTexts():match("All zones:3$") ~= nil, rowTexts())

    HARNESS.zoneText = "FELWOOD"
    open()
    check("Z2 the zone you are in first, case ignored", rowTexts() == "Felwood:1, Tanaris:2, All zones:3", rowTexts())
    HARNESS.zoneText = "Elwynn Forest"
    open()
    check("Z2 none matching: log order", rowTexts() == "Tanaris:2, Felwood:1, All zones:3", rowTexts())

    HARNESS.resetSharing()
    HARNESS.setLog(zoneOf(1, 3))
    open()
    check("Z3 no \"All zones\" for one zone", rowTexts() == "Zul'Farrak:3", rowTexts())

    HARNESS.setLog({ header("Tanaris"), quest(1), header("Felwood", true), quest(2), quest(3) })
    open()
    check("Z4 collapsed quests are counted in the note", noteTexts() == "2 under collapsed headers", noteTexts())

    local many = {}
    for index = 1, ns.QUEST_SHARE_ZONE_ROWS + 5 do
        many[#many + 1] = header("Zone " .. index)
        many[#many + 1] = quest(100 + index)
    end
    HARNESS.setLog(many)
    open()
    local rows = 0
    for _, row in ipairs(view().list.rows) do
        rows = rows + (row.shown and 1 or 0)
    end
    check("Z5 more zones than rows: the note says how many", rows == ns.QUEST_SHARE_ZONE_ROWS
        and noteTexts() == "5 more zones: /pa share", rows .. " / " .. noteTexts())

    HARNESS.setLog({ header("Tanaris"), quest(1), { header = "Felwood", titleWithheld = true }, quest(2) })
    open()
    check("Z6 a quest whose header does not read is under \"Other quests\"",
        rowTexts() == "Tanaris:1, Other quests:1, All zones:2", rowTexts())

    HARNESS.setLog({ quest(1), header("Tanaris"), quest(2), { header = "Felwood", titleWithheld = true }, quest(3),
        header("Tanaris"), quest(4) })
    open()
    check("Z7 two headers with one title are one zone, and quests with no header are one zone",
        rowTexts() == "Other quests:2, Tanaris:2, All zones:4", rowTexts())
    closeBag()
    local run = start("tanaris")
    slash("share all")
    check("Z7 a run lists each zone once", table.concat(run.zones, ",") == "Tanaris,Other quests", table.concat(run.zones, ","))
end

-- R: replies --------------------------------------------------------------------------------------------------

-- What each one-name string means, written out again here: the check is that the build's table agrees.
local MEANING = {
    SUCCESS_S = "Offered", ACCEPTED_S = "Took", DECLINED_S = "Declined", ONQUEST_S = "HasIt", ALREADY_DONE_S = "DidIt",
    BUSY_S = "Later(Busy)", DEAD_S = "Later(Dead)", TOO_FAR_S = "Later(TooFar)",
    LOW_LEVEL_S = "Cannot(LowLevel)", HIGH_LEVEL_S = "Cannot(HighLevel)", PREREQUISITE_S = "Cannot(Prerequisite)",
    CLASS_S = "Cannot(Class)", RACE_S = "Cannot(Race)", LOW_FACTION_S = "Cannot(Reputation)",
    HIGH_FACTION_S = "Cannot(Reputation)", WRONG_FACTION_S = "Cannot(Faction)", LOG_FULL_S = "Cannot(LogFull)",
    INVALID_S = "Cannot(NotEligible)", DIFFERENT_SERVER_DAILY_S = "Cannot(NotEligible)",
    EXPANSION_S = "Cannot(NotEligible)", NEW_PLAYER_EXPERIENCE_S = "Cannot(NotEligible)",
    NOT_GARRISON_OWNER_S = "Cannot(NotEligible)", WRONG_COVENANT_S = "Cannot(NotEligible)",
}

-- The stub's strings by how many arguments they take: names, whole and recipient's, each sorted.
local function stringsByArguments()
    local kinds = { [0] = {}, [1] = {}, [2] = {} }
    for name, text in pairs(HARNESS.pushStrings) do
        local list = kinds[occurrences(text, "%s")]
        list[#list + 1] = name
    end
    for _, list in pairs(kinds) do
        table.sort(list)
    end
    return kinds[1], kinds[0], kinds[2]
end

local function replyChecks()
    local named, whole, recipient = stringsByArguments()
    check("R1 (the stub holds the build's 46: 23, 5 and 18)", #named == 23 and #whole == 5 and #recipient == 18,
        format("%d %d %d", #named, #whole, #recipient))

    local wrong = {}
    for _, name in ipairs(named) do
        fresh({ ANNA }, zoneOf(1, 1))
        script(1, { { 0.1, name, full(ANNA) } })
        local run = start()
        toPush(1)
        HARNESS.frame(0.1)
        HARNESS.advance(0.25)
        if outcome(run, 1, ANNA) ~= MEANING[name] then
            wrong[#wrong + 1] = format("%s reads %s", name, outcome(run, 1, ANNA))
        end
    end
    check("R1 every one-name string maps to its effect, and reads as it with \"Anna Ash\"", #wrong == 0,
        table.concat(wrong, ", "))

    fresh({ ANNA })
    local run = start()
    toPush(1)
    local read, unmatched = counter("repliesRead"), counter("repliesUnmatched")
    HARNESS.systemMessage(HARNESS.pushLine("BUSY_S", "Anna"))
    HARNESS.systemMessage(HARNESS.pushLine("BUSY_S", "Zed Zimmer"))
    HARNESS.advance(0.3)
    check("R2 a first name alone, and a name not in the party, change nothing", outcome(run, 1, ANNA) == "Waiting",
        outcome(run, 1, ANNA))
    check("R2 and are counted", counter("repliesRead") - read == 2 and counter("repliesUnmatched") - unmatched == 2,
        counter("repliesUnmatched") - unmatched)

    fresh({ ANNA })
    run = start()
    toPush(1)
    for _, name in ipairs(recipient) do
        HARNESS.systemMessage(HARNESS.pushLine(name, full(ANNA)))
    end
    HARNESS.advance(0.3)
    check("R3 the 18 recipient strings, in a member's name, change nothing", outcome(run, 1, ANNA) == "Waiting"
        and itemOf(run, 1).refused == false, outcome(run, 1, ANNA))

    fresh({ ANNA })
    start()
    toPush(1)
    local hidden, mark = counter("repliesHidden"), #HARNESS.chat
    HARNESS.systemMessage(HARNESS.SECRET)
    HARNESS.advance(0.3)
    check("R4 a hidden text ends the run", view().run == nil and has(chatSince(mark), "the game hides the replies here"),
        chatSince(mark))
    check("R4 and is counted", counter("repliesHidden") - hidden == 1, counter("repliesHidden") - hidden)
    if view().run then
        slash("share stop")
    end

    fresh({ ANNA, BRAM })
    script(1, { { 0.1, "ONQUEST_S", full(BRAM) }, { 0.2, "NOT_ALLOWED_S" } })
    run = start()
    toPush(2)
    check("R5 a refused quest: each still Waiting cannot take it, and it is not repeated",
        outcome(run, 1, ANNA) == "Cannot(NotEligible)" and outcome(run, 1, BRAM) == "HasIt" and itemOf(run, 1).refused
        and HARNESS.pushes[2].questId == 2 and HARNESS.pushes[2].at - HARNESS.pushes[1].at < 1.5,
        outcome(run, 1, ANNA) .. " " .. pushed())
    toEnd()
    check("R5 (each quest once but the silent ones)", occurrences(pushed() .. ",", "1,") == 1, pushed())
    for name, words in pairs({ NOT_IN_PARTY_S = "you left the party",
        CROSS_FACTION_RESTRICTED_S = "the game does not share quests in cross-faction groups" }) do
        fresh({ ANNA })
        run = start()
        toPush(1)
        mark = #HARNESS.chat
        HARNESS.systemMessage(HARNESS.pushStrings[name])
        HARNESS.systemMessage(HARNESS.pushLine("ACCEPTED_S", full(ANNA)))
        HARNESS.advance(0.3)
        check("R5 " .. name .. " ends the run and says why", view().run == nil and has(chatSince(mark), words), chatSince(mark))
        check("R5 " .. name .. ": a text queued behind it is still applied", outcome(run, 1, ANNA) == "Took"
            and has(chatSince(mark), "1 taken"), outcome(run, 1, ANNA))
    end
    fresh({ ANNA })
    run = start()
    toPush(1)
    unmatched = counter("repliesUnmatched")
    HARNESS.systemMessage(HARNESS.pushStrings.TIMER_EXPIRED_S)
    HARNESS.advance(0.3)
    check("R5 Expired changes nothing, counted", view().run == run and outcome(run, 1, ANNA) == "Waiting"
        and counter("repliesUnmatched") - unmatched == 1, outcome(run, 1, ANNA))

    -- R6: one string at a time put out of use, and the feature enabled again over it.
    local function matchersWith(name, text)
        local global = "ERR_QUEST_PUSH_" .. name
        local original = _G[global]
        _G[global] = text
        slash("off questShare")
        slash("on questShare")
        local count, unavailable = view().matchers, counter("repliesUnavailable")
        _G[global] = original
        return count, unavailable
    end
    fresh({ ANNA })
    mark = #HARNESS.chat
    local count, unavailable = matchersWith("BUSY_S", nil)
    check("R6 a missing string: 27 matchers, counted, and said by name", count == 27 and unavailable == 1
        and occurrences(chatSince(mark), "cannot read ERR_QUEST_PUSH_BUSY_S") == 1, count .. " " .. chatSince(mark))
    mark = #HARNESS.chat
    matchersWith("BUSY_S", nil)
    check("R6 said once", not has(chatSince(mark), "cannot read"), chatSince(mark))
    fresh({ ANNA }, zoneOf(1, 1))
    matchersWith("BUSY_S", nil)
    script(1, { { 0.1, "DEAD_S", full(ANNA) } })
    run = start()
    toPush(1)
    HARNESS.advance(0.4)
    check("R6 the others still read", outcome(run, 1, ANNA) == "Later(Dead)", outcome(run, 1, ANNA))
    local bad = {
        { "BUSY_S", "" }, { "BUSY_S", "That player is busy." }, { "BUSY_S", "%s and %s are busy." },
        { "BUSY_S", "%2$s is busy." }, { "BUSY_S", "%0$s is busy." }, { "NOT_ALLOWED_S", "%s cannot be shared." },
        { "NOT_IN_PARTY_S", "" },
    }
    for _, case in ipairs(bad) do
        fresh({ ANNA })
        count = matchersWith(case[1], case[2])
        check(format("R6 %s as %q has no matcher", case[1], case[2]), count == 27, count)
    end
    slash("off questShare")
    slash("on questShare")
    check("R6 (every string back: 28 matchers)", view().matchers == 28, view().matchers)

    fresh({ ANNA })
    read = counter("repliesRead")
    HARNESS.systemMessage(HARNESS.pushLine("BUSY_S", full(ANNA)))
    HARNESS.advance(0.5)
    check("R7 a text while no run is live is not heard", counter("repliesRead") == read and not view().subscribed,
        counter("repliesRead") - read)

    -- R8: the two that end a run need no asked quest (section 4.4), so they are not among these.
    fresh({ ANNA }, zoneOf(1, 2))
    HARNESS.playerInCombat = true
    run = start()
    HARNESS.advance(0.5)
    read, unmatched = counter("repliesRead"), counter("repliesUnmatched")
    local sent = 0
    for _, name in ipairs(named) do
        HARNESS.systemMessage(HARNESS.pushLine(name, full(ANNA)))
        sent = sent + 1
    end
    for _, name in ipairs({ "NOT_ALLOWED_S", "NOT_DAILY_S", "TIMER_EXPIRED_S" }) do
        HARNESS.systemMessage(HARNESS.pushStrings[name])
        sent = sent + 1
    end
    HARNESS.advance(0.5)
    check("R8 every reply that needs an asked quest, before the first push, changes nothing", view().run == run
        and outcome(run, 1, ANNA) == "-" and outcome(run, 2, ANNA) == "-" and not itemOf(run, 1).refused
        and next(run.openOffers) == nil, outcome(run, 1, ANNA))
    check("R8 each counted", counter("repliesRead") - read == sent and counter("repliesUnmatched") - unmatched == sent,
        counter("repliesUnmatched") - unmatched)
    HARNESS.playerInCombat = false
    toPush(1)
    check("R8 and the first quest is asked as ever", outcome(run, 1, ANNA) == "Waiting", outcome(run, 1, ANNA))
end

-- A: the run --------------------------------------------------------------------------------------------------

-- Appendix A.2, with its delays: the slowest of each four is the plan's, the rest come before it.
local LOW, NEEDS, DID, HAS = "LOW_LEVEL_S", "PREREQUISITE_S", "ALREADY_DONE_S", "ONQUEST_S"
local RECORDED = {
    { "Scarab Shells", { LOW, DID, HAS, DID }, 0.271 },
    { "The Spider God", { NEEDS, NEEDS, NEEDS, DID }, 0.389 },
    { "Troll Temper", { LOW, DID, HAS, DID }, 0.173 },
    { "Tiara of the Deep", { LOW, DID, HAS, DID }, 0.285 },
    { "Zum'rah's Head", { LOW, HAS, HAS, DID }, 0.257 },
    { "Divino-matic Rod", { LOW, DID, HAS, DID }, 0.334 },
    { "The Prophecy of Mosh'aru", { NEEDS, HAS, NEEDS, HAS }, 0.251 },
    { "Gahz'rilla", { LOW, HAS, HAS, HAS }, 0.250 },
}

local function recordedRun()
    local entries, party = { header("Zul'Farrak") }, { ANNA, BRAM, CORA, DIRK }
    for index, row in ipairs(RECORDED) do
        entries[#entries + 1] = quest(200 + index, row[1])
    end
    fresh(party, entries)
    for index, row in ipairs(RECORDED) do
        local replies = {}
        for position, name in ipairs(row[2]) do
            replies[position] = { position == 4 and row[3] or 0.03 + position * 0.03, name, full(party[position]) }
        end
        script(200 + index, replies)
    end
    return party
end

local function runChecks()
    local party = recordedRun()
    local mark, began = #HARNESS.chat, HARNESS.now
    local run = start("zul'farrak")
    toEnd(30)
    check("A1 the recorded run: eight pushes, in log order", pushed() == "201,202,203,204,205,206,207,208", pushed())
    check("A1 done within 10 s", view().run == nil and HARNESS.now - began <= 10, HARNESS.now - began)
    local wrong = {}
    for index, row in ipairs(RECORDED) do
        for position, name in ipairs(row[2]) do
            if outcome(run, 200 + index, party[position]) ~= MEANING[name] then
                wrong[#wrong + 1] = format("%d %s", 200 + index, outcome(run, 200 + index, party[position]))
            end
        end
    end
    check("A1 every outcome as recorded", #wrong == 0, table.concat(wrong, ", "))
    check("A1 and the summary", has(chatSince(mark), "shared 8 quests from Zul'Farrak: none taken")
        and has(chatSince(mark), "Dirk Dale: has or did all 8"), chatSince(mark))

    fresh({ ANNA, BRAM })
    script(1, all("ONQUEST_S", ANNA, BRAM), all("ONQUEST_S", ANNA, BRAM))
    script(2, { { 0.1, "SUCCESS_S", full(ANNA) }, { 5, "ACCEPTED_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
    script(3, all("ONQUEST_S", ANNA))
    script(4, all("ONQUEST_S", ANNA, BRAM))
    local open = 0
    HARNESS.onPush = function(questId)
        for _, item in ipairs(view().run.items) do
            for _, found in pairs(item.outcomes) do
                if item.quest.questId ~= questId and (found.kind == "Waiting" or found.kind == "Offered") then
                    open = open + 1
                end
            end
        end
    end
    start()
    toEnd()
    local closest = math.huge
    for index = 2, #HARNESS.pushes do
        closest = math.min(closest, HARNESS.pushes[index].at - HARNESS.pushes[index - 1].at)
    end
    check("A2 never two quests asked at once", open == 0 and #HARNESS.pushes >= 4, open)
    check("A2 pushes at least a second apart", closest > 0.999, closest)

    local named = stringsByArguments()
    local cases = { { label = "a line no string fits", replies = { { 0.1, text = "Anna Ash does something unheard of." } } },
        { label = "silence", replies = {} } }
    for _, name in ipairs(named) do
        cases[#cases + 1] = { label = name, replies = { { 0.1, name, full(ANNA) } } }
    end
    local held = {}
    for _, case in ipairs(cases) do
        fresh({ ANNA })
        for _, questId in ipairs({ 1, 3, 4 }) do
            script(questId, all("ONQUEST_S", ANNA))
        end
        script(2, case.replies, case.replies)
        start()
        local ended = toEnd(120)
        for questId = 1, 4 do
            if not has("," .. pushed() .. ",", "," .. questId .. ",") or not ended then
                held[#held + 1] = case.label .. " " .. pushed()
                break
            end
        end
    end
    check(format("A3 on the second of four quests, for %d answers: all four go out", #cases), #cases == 25 and #held == 0,
        table.concat(held, "; "))

    fresh({ ANNA, BRAM })
    for questId = 1, 4 do
        script(questId, all("ONQUEST_S", ANNA, BRAM))
    end
    script(2, { { 0.1, "ONQUEST_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } },
        { { 0.1, "SUCCESS_S", full(BRAM) }, { 1, "ACCEPTED_S", full(BRAM) } })
    run = start()
    toEnd()
    check("A4 busy on the second: the run goes on, and the quest is repeated once at the end", pushed() == "1,2,3,4,2",
        pushed())
    check("A4 and the second offer counts", outcome(run, 2, BRAM) == "Took", outcome(run, 2, BRAM))

    fresh({ ANNA }, zoneOf(1, 2))
    script(2, all("ONQUEST_S", ANNA))
    run = start()
    toPush(2)
    local waited = HARNESS.pushes[2].at - HARNESS.pushes[1].at
    check("A5 silence: on after 3 s", waited >= 3 and waited < 3.5, waited)
    check("A5 Silent", outcome(run, 1, ANNA) == "Silent", outcome(run, 1, ANNA))

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, { { 0.2, "SUCCESS_S", full(ANNA) }, { 6, "ACCEPTED_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
    run = start()
    toPush(1)
    HARNESS.advance(5.5)
    check("A6 an offer: the run waits", #HARNESS.pushes == 1 and outcome(run, 1, ANNA) == "Offered", pushed())
    HARNESS.advance(0.9)
    check("A6 accepted, it goes on at the next tick", #HARNESS.pushes == 2
        and HARNESS.pushes[2].at - HARNESS.pushes[1].at < 6.45, #HARNESS.pushes)
    check("A6 Took", outcome(run, 1, ANNA) == "Took", outcome(run, 1, ANNA))

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.2, "SUCCESS_S", full(ANNA) } })
    script(2, all("ONQUEST_S", ANNA))
    run = start()
    toPush(2)
    waited = #HARNESS.pushes == 2 and HARNESS.pushes[2].at - HARNESS.pushes[1].at or -1
    check("A7 no answer: on after answerSeconds", waited >= 20 and waited < 20.6, waited)
    check("A7 NoAnswer", outcome(run, 1, ANNA) == "NoAnswer", outcome(run, 1, ANNA))

    fresh({ ANNA })
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 21.9, "ACCEPTED_S", full(ANNA) } })
    for questId = 2, 4 do
        script(questId, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    end
    run = start()
    toPush(4)
    check("A8 an accept two quests late is credited to the quest offered", outcome(run, 1, ANNA) == "Took"
        and outcome(run, 3, ANNA) == "Later(Busy)", outcome(run, 1, ANNA) .. " " .. outcome(run, 3, ANNA))

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.5, "DECLINED_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } })
    script(2, all("ONQUEST_S", ANNA, BRAM))
    run = start()
    toEnd()
    check("A9 a declined quest is not repeated, though another member was busy", pushed() == "1,2"
        and outcome(run, 1, ANNA) == "Declined" and outcome(run, 1, BRAM) == "Later(Busy)", pushed())

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) } }, all("ONQUEST_S", ANNA))
    script(2, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    start()
    toEnd()
    check("A10 a member with an offer open is no reason to repeat", pushed() == "1,2", pushed())

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, all("BUSY_S", ANNA), all("BUSY_S", ANNA), all("BUSY_S", ANNA))
    start()
    local ended = toEnd(60)
    check("A11 no quest is pushed three times", ended and pushed() == "1,2,1,2", pushed())

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
    script(2, all("ONQUEST_S", BRAM))
    run = start()
    toPush(1)
    HARNESS.advance(2)
    mark = #HARNESS.chat
    HARNESS.setParty({ BRAM })
    HARNESS.advance(0.6)
    check("A12 a member who leaves is not waited for", #HARNESS.pushes == 2 and outcome(run, 1, ANNA) == "Gone",
        #HARNESS.pushes .. " " .. outcome(run, 1, ANNA))
    toEnd()
    check("A12 and reads \"gone before answering\"", has(chatSince(mark), "Anna Ash: gone before answering Title 1"),
        chatSince(mark))
    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, all("ONQUEST_S", BRAM))
    run = start()
    toPush(1)
    HARNESS.advance(0.5)
    HARNESS.setParty({ offline(ANNA), BRAM })
    HARNESS.advance(0.8)
    check("A12 nor one who goes offline", #HARNESS.pushes == 2 and outcome(run, 1, ANNA) == "Gone",
        #HARNESS.pushes .. " " .. outcome(run, 1, ANNA))
    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, all("ONQUEST_S", ANNA, BRAM))
    run = start()
    toPush(1)
    HARNESS.advance(0.5)
    HARNESS.setParty({ BRAM })
    toPush(2)
    check("A12 one who leaves between two quests has no outcome on the next", outcome(run, 1, ANNA) == "HasIt"
        and outcome(run, 2, ANNA) == "-" and outcome(run, 2, BRAM) == "Waiting", outcome(run, 2, ANNA))

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 3.5, "ACCEPTED_S", full(ANNA) } })
    script(2, all("ONQUEST_S", ANNA, BRAM))
    run = start()
    toPush(1)
    HARNESS.advance(1.5)
    HARNESS.setParty({ ANNA, BRAM })
    toPush(2)
    check("A13 one who joins counts from the next quest", outcome(run, 1, BRAM) == "-"
        and outcome(run, 2, BRAM) == "Waiting", outcome(run, 1, BRAM))

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) } })
    run = start()
    toPush(1)
    HARNESS.advance(5)
    HARNESS.playerInCombat = true
    HARNESS.advance(16)
    check("A14 a fight does not hold the answer clock", outcome(run, 1, ANNA) == "NoAnswer" and run.phase == "Held",
        outcome(run, 1, ANNA) .. " " .. run.phase)
    HARNESS.advance(4)
    check("A14 but holds the next push", #HARNESS.pushes == 1, #HARNESS.pushes)
    HARNESS.playerInCombat = false
    HARNESS.advance(0.5)
    check("A14 and the run goes on after", #HARNESS.pushes == 2, #HARNESS.pushes)
end

local function skipChecks()
    local function answerAll(first, last)
        for questId = first, last do
            script(questId, all("ONQUEST_S", ANNA), all("ONQUEST_S", ANNA))
        end
    end
    fresh({ ANNA })
    answerAll(1, 4)
    local run = start()
    toPush(2)
    HARNESS.setLog({ header("Zul'Farrak"), quest(1), quest(2), quest(4) })
    local mark = #HARNESS.chat
    local ended = toEnd(30)
    check("A15 a quest that left the log is skipped, and the run ends", ended and pushed() == "1,2,4"
        and itemOf(run, 3).skipped == "NotInLog", pushed())
    check("A15 and said", has(chatSince(mark), "; 1 not shared (handed in, or their header is collapsed)"), chatSince(mark))

    fresh({ ANNA })
    answerAll(1, 4)
    start()
    toPush(1)
    local collapsed = zoneOf(1, 4)
    collapsed[1].collapsed = true
    HARNESS.setLog(collapsed)
    ended = toEnd(30)
    check("A15 nor is one whose header was collapsed pushed", ended and pushed() == "1", pushed())

    fresh({ ANNA }, zoneOf(1, 2))
    answerAll(2, 2)
    script(1, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    run = start()
    toPush(2)
    HARNESS.setLog(zoneOf(2, 2))
    ended = toEnd(30)
    check("A15 a repeat whose quest has gone is skipped too: the run ends", ended and pushed() == "1,2"
        and itemOf(run, 1).skipped == "NotInLog", pushed())

    for _, stray in ipairs({ 2, 0 }) do
        fresh({ ANNA })
        answerAll(1, 4)
        HARNESS.strayIndex[3] = stray
        run = start()
        ended = toEnd(30)
        check(format("A15 a quest whose index is %d, not its own, is skipped and nothing is pushed for it", stray),
            ended and pushed() == "1,2,4" and #HARNESS.pushes == 3 and itemOf(run, 3).skipped == "NotInLog", pushed())
    end

    local twoZones = { header("Tanaris"), quest(1), quest(2), header("Felwood"), quest(3), quest(4) }
    fresh({ ANNA }, twoZones)
    answerAll(2, 4)
    script(1, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    run = start("tanaris")
    toPush(2)
    slash("share felwood")
    check("A16 a zone added joins the live run", view().run == run and #run.items == 4, #run.items)
    mark = #HARNESS.chat
    slash("share tanaris")
    check("A16 one wholly in the run is refused", has(chatSince(mark), "already being shared") and #run.items == 4,
        chatSince(mark))
    toEnd(30)
    check("A16 its quests go after the last quest and before the repeats", pushed() == "1,2,3,4,1", pushed())
    fresh({ ANNA }, twoZones)
    answerAll(1, 4)
    run = start("tanaris")
    toPush(1)
    slash("share all")
    check("A16 all of them, without duplicates", #run.items == 4, #run.items)
    toEnd(30)
    check("A16 each pushed once", pushed() == "1,2,3,4", pushed())

    for _, group in ipairs({ "Solo", "Raid" }) do
        fresh({ ANNA })
        start()
        toPush(1)
        mark = #HARNESS.chat
        HARNESS.group = group
        HARNESS.advance(0.5)
        check(format("A17 the group now %s: stopped", group), view().run == nil
            and has(chatSince(mark), "(you left the party)"), chatSince(mark))
        HARNESS.advance(3)
        check(format("A17 the group now %s: nothing more is pushed", group), #HARNESS.pushes == 1, #HARNESS.pushes)
    end

    for _, shut in ipairs({ "restrictedMap", "chatLockdown" }) do
        fresh({ ANNA, BRAM })
        script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
        start()
        toPush(1)
        HARNESS.advance(1)
        mark = #HARNESS.chat
        HARNESS[shut] = true
        HARNESS.advance(0.5)
        check(format("A18 %s begins mid-run: stopped", shut), view().run == nil
            and has(chatSince(mark), "(the game hides the replies here)"), chatSince(mark))
        check(format("A18 %s: an offer then open reads \"no answer on\"", shut),
            has(chatSince(mark), "Anna Ash: no answer on Title 1") and not has(chatSince(mark), "gone before"), chatSince(mark))
        if view().run then
            slash("share stop")
        end
        HARNESS[shut] = false
    end

    fresh({ ANNA })
    answerAll(1, 4)
    start()
    toPush(1)
    HARNESS.setLog(zoneOf(2, 4))
    toEnd(30)
    check("A19 a quest handed in mid-run moves the indexes: the right quests still go out", pushed() == "1,2,3,4", pushed())

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) } })
    start()
    toPush(1)
    HARNESS.advance(6)
    local before = #HARNESS.pushes
    slash("set questShare answerSeconds 5")
    HARNESS.advance(0.5)
    check("A20 answerSeconds changed mid-wait counts at the next tick", before == 1 and #HARNESS.pushes == 2, #HARNESS.pushes)
    slash("set questShare answerSeconds 20")
end

local function memberChecks()
    fresh({ ANNA, BRAM })
    local run = start()
    HARNESS.existsSecret.party2 = true
    local unread = counter("partyUnread")
    toPush(1, 3)
    check("A21 the run's first party tick unread: it goes on, with the party its pick read", view().run == run
        and outcome(run, 1, ANNA) == "Waiting" and outcome(run, 1, BRAM) == "Waiting", outcome(run, 1, ANNA))
    check("A21 and is counted", counter("partyUnread") > unread)

    local unreadParties = {
        ["a withheld UnitExists"] = function() HARNESS.existsSecret.party1 = true end,
        ["a withheld UnitIsConnected"] = function()
            HARNESS.setParty({ { name = "Anna", surname = "Ash", online = HARNESS.SECRET }, BRAM })
        end,
        ["a name still \"Unknown\""] = function() HARNESS.setParty({ { name = "Unknown" }, BRAM }) end,
    }
    for label, hide in pairs(unreadParties) do
        fresh({ ANNA, BRAM })
        script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
        run = start()
        toPush(1)
        HARNESS.advance(1)
        hide()
        HARNESS.advance(0.3)
        check(format("A21 %s for a tick ends nothing and marks nobody gone", label), view().run == run
            and outcome(run, 1, ANNA) == "Offered" and #run.party == 2, outcome(run, 1, ANNA))
        HARNESS.existsSecret = {}
        HARNESS.setParty({ ANNA, BRAM })
    end

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, all("BUSY_S", BRAM), all("ONQUEST_S", ANNA, BRAM))
    script(2, all("ONQUEST_S", ANNA, BRAM))
    run = start()
    toPush(1)
    HARNESS.advance(0.5)
    HARNESS.setParty({ offline(ANNA), BRAM })
    HARNESS.advance(0.5)
    local gone = outcome(run, 1, ANNA)
    HARNESS.setParty({ ANNA, BRAM })
    toEnd(30)
    check("A22 a member back online is asked again when a quest is repeated for someone else", gone == "Gone"
        and pushed() == "1,2,1" and outcome(run, 1, ANNA) == "HasIt", gone .. " then " .. outcome(run, 1, ANNA))

    fresh({ ANNA, BRAM }, zoneOf(1, 1))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.3, "ACCEPTED_S", full(ANNA) }, { 0.6, "SUCCESS_S", full(ANNA) } })
    run = start()
    toPush(1)
    HARNESS.advance(1)
    check("A23 a second \"Sharing quest with\" does not undo a Took", outcome(run, 1, ANNA) == "Took"
        and run.openOffers[full(ANNA)] == nil, outcome(run, 1, ANNA))

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } },
        { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) }, { 2, "ACCEPTED_S", full(ANNA) } })
    script(2, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } }, all("ONQUEST_S", ANNA, BRAM))
    run = start()
    toPush(2)
    HARNESS.advance(0.5)
    local moved = run.openOffers[full(ANNA)] == itemOf(run, 2)
    toPush(3)
    HARNESS.advance(0.5)
    moved = moved and run.openOffers[full(ANNA)] == itemOf(run, 1) and outcome(run, 2, ANNA) == "NoAnswer"
    toEnd(60)
    -- The quest whose offer was replaced is itself repeated, once the accept has closed the last one (N2).
    check("A23 a new offer moves the open one, and the accept goes to the repeated quest", moved and pushed() == "1,2,1,2"
        and outcome(run, 1, ANNA) == "Took" and outcome(run, 2, ANNA) == "HasIt",
        outcome(run, 1, ANNA) .. " " .. outcome(run, 2, ANNA) .. " " .. pushed())

    fresh({ ANNA })
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 21.9, "ACCEPTED_S", full(ANNA) } })
    script(2, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    script(3, all("ONQUEST_S", ANNA))
    script(4, all("ONQUEST_S", ANNA))
    run = start()
    toPush(2)
    HARNESS.advance(0.4)
    check("A24 a member with an offer open is still asked the next quest, and \"is busy\" counts",
        outcome(run, 2, ANNA) == "Later(Busy)", outcome(run, 2, ANNA))
    toEnd(60)
    check("A24 it is repeated once the offer is closed", pushed() == "1,2,3,4,2", pushed())
end

-- I: inside the call ------------------------------------------------------------------------------------------

local function insideChecks()
    fresh({ ANNA }, zoneOf(1, 3))
    script(1, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    start()
    toEnd(60)
    local captured = 0
    for _, push in ipairs(HARNESS.pushes) do
        captured = captured + (push.captured and 1 or 0)
    end
    check("I1 every push runs with the recorder on", captured == #HARNESS.pushes and #HARNESS.pushes >= 4,
        captured .. " of " .. #HARNESS.pushes)

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "the share call raised"
    fresh({ ANNA }, zoneOf(1, 3))
    local mark, raised, toasts = #HARNESS.chat, counter("callsRaised"), #posted
    HARNESS.pushRaises = true
    start()
    HARNESS.advance(0.5)
    check("I3 a raising call: stopped, counted, the feature not faulted", view().run == nil
        and counter("callsRaised") - raised == 1 and featureState() == STATE.ENABLED, featureState())
    check("I3 the quest is not counted as sent", has(chatSince(mark), "sharing stopped after 0 of 3 quests "
        .. "(the share call failed): none taken"), chatSince(mark))
    check("I3 a first push that raises shows no toast", #posted == toasts, #posted - toasts)

    fresh({ ANNA }, zoneOf(1, 1))
    script(1, all("BUSY_S", ANNA))
    local run = start()
    toPush(1)
    HARNESS.pushRaises = true
    mark = #HARNESS.chat
    HARNESS.advance(2)
    check("I3 a repeat keeps its earlier outcomes", view().run == nil and outcome(run, 1, ANNA) == "Later(Busy)"
        and itemOf(run, 1).pushes == 1 and has(chatSince(mark), "busy for Title 1"), outcome(run, 1, ANNA))
end

-- Last: a stand-down lasts until /reload.
local function standDownChecks()
    fresh({ ANNA, BRAM })
    script(1, { { nil, "ACCEPTED_S", full(ANNA) } })
    openBag()
    local mark, drift = #HARNESS.chat, counter("inlineDrift")
    HARNESS.pushInline = "QUEST_DETAIL"
    start()
    HARNESS.advance(0.5)
    local said = chatSince(mark)
    check("I2 an event inside: the run ends", view().run == nil and #HARNESS.pushes == 1, #HARNESS.pushes)
    check("I2 said once, naming it, and counted", occurrences(said, "stood down until /reload") == 1
        and has(said, "QUEST_DETAIL") and counter("inlineDrift") - drift == 1, said)
    check("I2 a reply that came inside is in the summary", has(said, "Anna Ash: took Title 1"), said)
    check("I2 a member with none reads \"no reply on\"", has(said, "Bram Birch: no reply on Title 1"), said)
    poll()
    check("I2 the box reads \"Unavailable\"", boxLines() == "Unavailable | " and not shareLit() and not stopLit(), boxLines())
    HARNESS.pushInline = nil
    mark = #HARNESS.chat
    slash("share all")
    check("I2 the next pick is refused", view().run == nil and has(chatSince(mark), "stood down until /reload"),
        chatSince(mark))
    slash("off questShare")
    slash("on questShare")
    slash("share all")
    check("I2 and after turning the feature off and on too", featureState() == STATE.ENABLED and view().run == nil,
        featureState())
    if view().run then
        slash("share stop")
    end

    mark = #HARNESS.chat
    slash("share")
    said = chatSince(mark)
    check("K6 stood down, /pa share prints why and the counters, and no zone", has(said, "QUEST_DETAIL")
        and has(said, "counters: ") and not has(said, "Zul'Farrak"), said)
    for _, form in ipairs({ "share 1", "share zul", "share stop" }) do
        mark = #HARNESS.chat
        slash(form)
        check(format("K6 stood down, /pa %s is refused", form), has(chatSince(mark), "stood down until /reload"), chatSince(mark))
    end
    closeBag()
end

-- S: the summary ------------------------------------------------------------------------------------------------

local function summaryChecks()
    fresh({ ANNA }, zoneOf(1, 3))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.3, "ACCEPTED_S", full(ANNA) } })
    script(2, all("ONQUEST_S", ANNA))
    script(3, all("LOW_LEVEL_S", ANNA))
    local mark, toasts = #HARNESS.chat, #posted
    start()
    toEnd(30)
    check("S1 taken", has(chatSince(mark), "shared 3 quests from Zul'Farrak: 1 taken"), chatSince(mark))
    local request = posted[#posted]
    check("S3 one toast, of its kind", #posted - toasts == 1 and request.kind == ns.Toasts.KIND.QUESTS_SHARED
        and request.taken == 1 and request.sent == 3 and request.stopped == false, #posted - toasts)

    fresh({ ANNA }, zoneOf(1, 8))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.3, "ACCEPTED_S", full(ANNA) } })
    script(3, all("ONQUEST_S", ANNA))
    start()
    toPush(1)
    local log = zoneOf(1, 8)
    table.remove(log, 3)
    HARNESS.setLog(log)
    toPush(2)
    HARNESS.advance(0.4)
    openBag()
    local count = view().box.first.text
    mark, toasts = #HARNESS.chat, #posted
    HARNESS.click(view().box.stop)
    check("S1 stopped, with the box's own count, and what was not shared", count == "3 of 8"
        and has(chatSince(mark), "sharing stopped after 3 of 8 quests (you stopped it): 1 taken; 1 not shared "
            .. "(handed in, or their header is collapsed)"), count .. " / " .. chatSince(mark))
    check("S3 no toast after Stop", #posted == toasts, #posted - toasts)
    closeBag()

    local zones = {}
    for index = 1, 5 do
        zones[#zones + 1] = header("Zone " .. index)
        zones[#zones + 1] = quest(index)
    end
    fresh({ ANNA }, zones)
    for index = 1, 5 do
        script(index, all("ONQUEST_S", ANNA))
    end
    mark = #HARNESS.chat
    start()
    toEnd(30)
    check("S1 more than three zones", has(chatSince(mark), "shared 5 quests from Zone 1, Zone 2, Zone 3, +2 more: none taken"),
        chatSince(mark))

    -- S2: every outcome's words. The two answered offers come before the unanswered one, whose offer stays
    -- open; the quest she goes offline on comes last.
    local answers = {
        "ACCEPTED_S", "DECLINED_S", "SUCCESS_S", false, "BUSY_S", "DEAD_S", "TOO_FAR_S", "LOW_LEVEL_S", "HIGH_LEVEL_S",
        "PREREQUISITE_S", "CLASS_S", "RACE_S", "LOW_FACTION_S", "WRONG_FACTION_S", "LOG_FULL_S", "INVALID_S", "ONQUEST_S",
        "ALREADY_DONE_S",
    }
    local last = #answers + 1
    fresh({ CORA, ANNA, BRAM }, zoneOf(1, last))
    for index, name in ipairs(answers) do
        script(index, name and { { 0.1, name, full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) }, { 0.1, "BUSY_S", full(CORA) } }
            or all("ONQUEST_S", BRAM))
    end
    script(last, all("ONQUEST_S", BRAM))
    mark = #HARNESS.chat
    local run = start()
    toPush(1)
    HARNESS.advance(0.4)
    HARNESS.setParty({ ANNA, BRAM })
    toPush(last, 120)
    HARNESS.advance(0.5)
    HARNESS.setParty({ offline(ANNA), BRAM })
    toEnd(60)
    local said = chatSince(mark)
    local anna = "Anna Ash: took Title 1; declined Title 2; no answer on Title 3; no reply on Title 4; busy for Title 5; "
        .. "dead for Title 6; too far away for Title 7; too low level for Title 8; too high level for Title 9; "
        .. "missing a prerequisite for Title 10; wrong class for Title 11; wrong race for Title 12; "
        .. "wrong reputation for Title 13; wrong faction for Title 14; quest log full for Title 15; can't take Title 16; "
        .. "gone before answering Title 19; has or did 2"
    check("S2 each outcome's words, in order", has(said, anna), said)
    check("S2 \"has or did all\" for every quest sent", has(said, "Bram Birch: has or did all 19"), said)
    local cora, annaAt, bram = said:find("Cora Cedar:", 1, true), said:find("Anna Ash:", 1, true), said:find("Bram Birch:", 1, true)
    check("S2 members in the order first seen, one who left among them", cora and annaAt and bram and cora < annaAt
        and annaAt < bram, tostring(cora) .. " " .. tostring(annaAt) .. " " .. tostring(bram))
    check("S2 (the run ended)", view().run == nil and #run.items == last)

    fresh({ ANNA, BRAM }, zoneOf(1, 7))
    for index = 1, 7 do
        script(index, { { 0.1, "LOW_LEVEL_S", full(ANNA) }, { 0.1, index < 7 and "ONQUEST_S" or "RACE_S", full(BRAM) } })
    end
    mark = #HARNESS.chat
    start()
    toEnd(30)
    said = chatSince(mark)
    check("S2 five titles a group, then \"+n more\"",
        has(said, "Anna Ash: too low level for Title 1, Title 2, Title 3, Title 4, Title 5, +2 more"), said)
    check("S2 \"has or did 6\", not \"all\", when it is not every quest", has(said, "Bram Birch: wrong race for Title 7; has or did 6"),
        said)

    slash("set questShare endToast false")
    fresh({ ANNA }, zoneOf(1, 1))
    script(1, all("ONQUEST_S", ANNA))
    toasts = #posted
    start()
    toEnd(30)
    check("S3 none with endToast off", view().run == nil and #posted == toasts, #posted - toasts)
    slash("set questShare endToast true")
    fresh({ ANNA }, zoneOf(1, 2))
    HARNESS.strayIndex[1], HARNESS.strayIndex[2] = 0, 0
    toasts = #posted
    start()
    toEnd(30)
    check("S3 none when nothing was pushed", view().run == nil and #posted == toasts and #HARNESS.pushes == 0,
        #posted - toasts)
    fresh({ ANNA }, zoneOf(1, 2))
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.2, "ACCEPTED_S", full(ANNA) } })
    start()
    toPush(1)
    HARNESS.advance(0.4)
    HARNESS.group = "Solo"
    HARNESS.advance(0.5)
    request = posted[#posted]
    check("S3 stopped by the party's end: \"Sharing stopped\"", request.stopped == true and request.taken == 1
        and request.sent == 1, tostring(request.stopped))

    local function toastWith(label)
        for _, frame in ipairs(HARNESS.createdFrames) do
            if frame.parent == _G.PersonalAddonToasts and frame.shown and rawget(frame, "label")
                    and frame.label.text == label then
                return frame
            end
        end
        return nil
    end
    local function show(taken, sent, stopped)
        HARNESS.advance(15)
        ns.Toasts.Post({ kind = ns.Toasts.KIND.QUESTS_SHARED, taken = taken, sent = sent, stopped = stopped })
        return toastWith(stopped and "Sharing stopped" or "Quests shared")
    end
    local shown = show(3, 8, false)
    check("S3 its label, text and icon", shown and shown.text.text == "3 of 8 taken"
        and shown.icon.texture == ns.QUEST_MARKER_TEXTURE, shown and shown.text.text)
    shown = show(0, 8, true)
    check("S3 \"None of 8 taken\"", shown and shown.text.text == "None of 8 taken", shown and shown.text.text)
    HARNESS.badTextures[ns.QUEST_MARKER_TEXTURE] = true
    shown = show(1, 8, false)
    check("S3 an icon that fails falls back to the question mark",
        shown and shown.icon.texture == "Interface\\Icons\\INV_Misc_QuestionMark", shown and tostring(shown.icon.texture))
    HARNESS.badTextures[ns.QUEST_MARKER_TEXTURE] = nil

    local evil = { name = "An|cffff0000na", surname = "Ash" }
    fresh({ evil }, { header("Zul|TFarrak"), quest(1, "|cff00ff00Green|r quest") })
    script(1, all("LOW_LEVEL_S", evil))
    mark = #HARNESS.chat
    start()
    toEnd(30)
    said = chatSince(mark)
    check("S4 a name, a title and a zone carrying an escape code are neutralised",
        has(said, "An||cffff0000na Ash: too low level for ||cff00ff00Green||r quest") and has(said, "from Zul||TFarrak")
        and not said:find("[^|]|cffff0000na") and not said:find("[^|]|cff00ff00Green"), said)
end

-- Every string in every saved variable, keys included, against the members' names.
local function savedNames()
    local found, seen = {}, {}
    local function walk(value, path)
        if type(value) == "string" then
            for _, member in ipairs({ ANNA, BRAM, CORA, DIRK }) do
                if has(value, member.name) or has(value, member.surname .. " ") or has(value, full(member)) then
                    found[#found + 1] = path .. "=" .. value
                end
            end
        elseif type(value) == "table" and not seen[value] then
            seen[value] = true
            for key, inner in pairs(value) do
                walk(key, path .. ".key")
                walk(inner, path .. "." .. tostring(key))
            end
        end
    end
    for _, name in ipairs({ "PersonalAddonDB", "PersonalAddonBlockLog", "PersonalAddonDiagnostics",
        "PersonalAddonPrices", "PersonalAddonRecipes" }) do
        walk(_G[name], name)
    end
    return found
end

-- B: the box ------------------------------------------------------------------------------------------------------

local function under(frame, root)
    local steps = 0
    while type(frame) == "table" and steps < 50 do
        if frame == root then
            return true
        end
        frame, steps = rawget(frame, "parent"), steps + 1
    end
    return false
end

local function placeChecks()
    fresh({ ANNA }, { header("Tanaris"), quest(1), header("Felwood"), quest(2) })
    local made = #HARNESS.createdFrames
    check("B1 both panels are made at enable", _G.PersonalAddonQuestShare == view().box.frame
        and _G.PersonalAddonQuestShareZones == view().list.frame and view().builds == 1)
    local box, zoneList = view().box.frame, view().list.frame
    check("B1 the box 96 by 52 on MEDIUM; the list 180 wide on HIGH, clamped", box.width == 96 and box.height == 52
        and box.strata == "MEDIUM" and zoneList.width == 180 and zoneList.strata == "HIGH" and zoneList.clamped == true,
        format("%s by %s", tostring(box.width), tostring(box.height)))
    openBag()
    HARNESS.click(view().box.share)
    HARNESS.click(rowNamed("Tanaris"))
    HARNESS.advance(0.5)
    check("B1 and nothing by a bag, Share or a pick", view().run ~= nil and #HARNESS.createdFrames == made
        and view().builds == 1, #HARNESS.createdFrames - made)
    slash("share stop")

    local frame = view().box.frame
    local function hangsUnder()
        return frame.points[1] and frame.points[1][2]
    end
    local scanBox = ns.AuctionScan.Inspect().boxFrame
    check("B2 under the scan box, at its width", hangsUnder() == scanBox and frame.points[1][1] == "TOPLEFT"
        and frame.points[1][3] == "BOTTOMLEFT" and frame.points[2] and frame.points[2][1] == "TOPRIGHT"
        and frame.points[2][3] == "BOTTOMRIGHT", tostring(hangsUnder() and hangsUnder().name))
    slash("set auctionScan showScanBox false")
    poll()
    check("B2 that off, the role box", hangsUnder() == ns.EquippedSkills.Inspect().roleBox.frame,
        tostring(hangsUnder() and hangsUnder().name))
    slash("off equippedSkills")
    poll()
    check("B2 the skills window off, the Options button", hangsUnder() == ns.SettingsWindow.LauncherFrame()
        and hangsUnder() ~= nil, tostring(hangsUnder() and hangsUnder().name))
    slash("set settingsWindow showLauncher false")
    poll()
    check("B2 that off too, the bag", hangsUnder() == ContainerFrameCombinedBags and frame.points[1][1] == "TOPRIGHT"
        and frame.points[1][3] == "TOPLEFT" and frame.points[1][4] == ns.QUEST_SHARE_OFFSET_X
        and frame.width == ns.QUEST_SHARE_BOX_WIDTH, tostring(hangsUnder() and hangsUnder().name))
    slash("set settingsWindow showLauncher true")
    slash("on equippedSkills")
    slash("set auctionScan showScanBox true")
    poll()

    local wrong, buttons = {}, 0
    for _, panel in ipairs({ view().box.frame, view().list.frame }) do
        for _, candidate in ipairs(HARNESS.createdFrames) do
            if under(candidate, panel) then
                if candidate.frameType == "Button" then
                    buttons = buttons + 1
                    for name in pairs(candidate.scripts) do
                        if name ~= "OnClick" then
                            wrong[#wrong + 1] = name
                        end
                    end
                    if not candidate.scripts.OnClick or not candidate.clicksRegistered
                            or table.concat(candidate.clicksRegistered, ",") ~= "LeftButtonUp" then
                        wrong[#wrong + 1] = "no LeftButtonUp"
                    end
                elseif candidate.mouse or next(candidate.scripts) then
                    wrong[#wrong + 1] = "panel takes the mouse"
                end
            end
        end
        if panel.parent ~= UIParent or under(panel, ContainerFrameCombinedBags) then
            wrong[#wrong + 1] = "parent"
        end
    end
    check("B3 two buttons and 21 rows with an OnClick and no other script; every parent chain reaches UIParent through ours",
        #wrong == 0 and buttons == 2 + ns.QUEST_SHARE_ZONE_ROWS + 1, buttons .. " " .. table.concat(wrong, " "))
    closeBag()
end

local function stateChecks()
    local enabled = {}
    for _, name in ipairs({ "share", "stop" }) do
        local button = view().box[name]
        rawset(button, "Enable", function() enabled[name] = true end)
        rawset(button, "Disable", function() enabled[name] = false end)
    end
    local function state(lines, share, stop)
        return boxLines() == lines and shareLit() == share and stopLit() == stop and enabled.share == share
            and enabled.stop == stop
    end
    fresh({ ANNA, BRAM }, { header("Tanaris"), quest(1), quest(2), header("Old", true), quest(9), quest(10) })
    for questId = 1, 2 do
        HARNESS.unshareable[questId] = true
    end
    openBag()
    check("B4 nothing to share", state("Nothing to share | 2 collapsed", false, false), boxLines())
    HARNESS.setLog(zoneOf(1, 2))
    poll()
    check("B4 nothing collapsed: an empty line", state("Nothing to share | ", false, false), boxLines())
    HARNESS.unshareable = {}
    HARNESS.setLog(zoneOf(1, 12))
    poll()
    check("B4 ready", boxLines():find("^12 to share | ") ~= nil and shareLit() and not stopLit(), boxLines())

    HARNESS.setLog(zoneOf(1, 8))
    for questId = 1, 8 do
        script(questId, all("ONQUEST_S", ANNA, BRAM), all("ONQUEST_S", ANNA, BRAM))
    end
    script(1, all("BUSY_S", ANNA, BRAM), { { 0.1, "SUCCESS_S", full(ANNA) }, { 2, "ACCEPTED_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) } })
    script(3, all("BUSY_S", ANNA, BRAM), all("ONQUEST_S", ANNA, BRAM))
    start()
    frames(1)
    check("B4 running, before the first push", state("0 of 8 | ", false, true), boxLines())
    toPush(3)
    check("B4 running: \"3 of 8\", and the asked quest's zone", state("3 of 8 | Zul'Farrak", false, true), boxLines())
    HARNESS.playerInCombat = true
    HARNESS.advance(1.5)
    check("B4 held: \"In combat\"", state("3 of 8 | In combat", false, true), boxLines())
    HARNESS.playerInCombat = false
    toPush(8)
    HARNESS.advance(0.5)
    check("B4 \"8 of 8\" until the first repeat goes out", view().box.first.text == "8 of 8", boxLines())
    toPush(9)
    check("B4 then \"Again 1 of 2\"", view().box.first.text == "Again 1 of 2", boxLines())
    toPush(10)
    check("B4 \"Again 2 of 2\"", view().box.first.text == "Again 2 of 2", boxLines())
    toEnd(30)
    poll()
    check("B4 ready after a run: \"Last: 1 taken\"", state("8 to share | Last: 1 taken", true, false), boxLines())

    -- A click the client would not deliver: the harness runs OnClick on a disabled button too.
    HARNESS.unshareable = {}
    HARNESS.chatLockdown = true
    poll()
    local dim = not shareLit()
    HARNESS.chatLockdown = false
    HARNESS.click(view().box.share)
    check("B4 a click on a Share drawn dim does nothing, though it would light now", dim and not shareLit()
        and not view().listShown and not view().list.frame.shown, boxLines())
    poll()
    HARNESS.click(view().box.stop)
    check("B4 nor one on a dim Stop", not stopLit() and view().run == nil)
    HARNESS.questLogReadable = false
    poll()
    check("B4 while the log does not read, the last count stays", view().box.first.text == "8 to share", boxLines())
    HARNESS.questLogReadable = true
    closeBag()
end

local function ceilingChecks()
    fresh({ ANNA }, zoneOf(1, 6))
    script(1, { { 0.3, "SUCCESS_S", full(ANNA) } })
    openBag()
    start()
    toPush(1)
    local early = view().box.second.text
    check("B5 none with no offer open", early == "Zul'Farrak" and view().ceiling == nil, early)
    -- A fifth past each whole second: the box was last drawn up to a tick ago.
    HARNESS.advance(15.2)
    check("B5 5 s left and five quests to go, at 20 s: 1:45", view().box.second.text == "at most 1:45", boxLines())

    fresh({ ANNA, BRAM }, zoneOf(1, 2))
    script(1, { { 0.1, "ONQUEST_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } })
    script(2, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } })
    start()
    toPush(2)
    HARNESS.advance(5.2)
    check("B5 on the last first push, its own time alone, whatever waits to be repeated",
        view().box.second.text == "at most 0:15", boxLines())
    HARNESS.playerInCombat = true
    HARNESS.advance(1)
    check("B5 a fight does not hide it while the offer is open", has(view().box.second.text, "at most 0:14"), boxLines())
    HARNESS.advance(15)
    check("B5 \"In combat\" instead while Held", view().run.phase == "Held" and view().box.second.text == "In combat", boxLines())

    fresh({ ANNA }, zoneOf(1, 2))
    script(1, all("BUSY_S", ANNA), { { 0.1, "SUCCESS_S", full(ANNA) } })
    script(2, all("BUSY_S", ANNA), all("ONQUEST_S", ANNA))
    start()
    toPush(3)
    HARNESS.advance(5.2)
    check("B5 in the repeats, a member owed two counts both", boxLines() == "Again 1 of 2 | at most 0:35", boxLines())
    closeBag()
end

local function listChecks()
    local function list()
        return view().list
    end
    fresh({ ANNA }, { header("Tanaris"), quest(1), quest(2), header("Felwood"), quest(3) })
    openBag()
    HARNESS.click(view().box.share)
    check("B6 Share opens the list, beside the box", view().listShown and list().frame.shown
        and list().frame.points[1][1] == "TOPRIGHT" and list().frame.points[1][2] == view().box.frame
        and list().frame.points[1][3] == "TOPLEFT")
    check("B10 as tall as its rows and notes", list().frame.height == 2 * 4 + 3 * 16, list().frame.height)
    HARNESS.click(view().box.share)
    check("B6 and closes it", not view().listShown and not list().frame.shown)
    HARNESS.click(view().box.share)
    HARNESS.click(rowNamed("Felwood"))
    check("B6 a pick closes it and starts the run", not list().frame.shown and view().run ~= nil and #view().run.items == 1)
    HARNESS.click(view().box.share)
    check("B10 in a run, the list holds only quests not in it", rowTexts() == "Tanaris:2", rowTexts())
    check("B10 one row, and no note", list().frame.height == 2 * 4 + 16, list().frame.height)
    closeBag()
    check("B6 the bag closing hides both", not view().box.frame.shown and not list().frame.shown and not view().listShown)
    check("B6 and the run goes on", view().run ~= nil)
    toPush(1)
    check("B6 (and pushes)", pushed() == "3", pushed())
    slash("share stop")

    openBag()
    HARNESS.click(view().box.share)
    local row = rowNamed("Felwood")
    HARNESS.setLog({ header("Azshara"), quest(7), header("Tanaris"), quest(1), quest(2), header("Felwood"), quest(3) })
    HARNESS.click(row)
    check("B7 a row picks by title when the log has moved", view().run ~= nil and view().run.zones[1] == "Felwood"
        and view().run.items[1].quest.questId == 3, view().run and view().run.zones[1])
    slash("share stop")
    HARNESS.click(view().box.share)
    row = rowNamed("Azshara")
    HARNESS.setLog(zoneOf(1, 2))
    local mark = #HARNESS.chat
    HARNESS.click(row)
    check("B7 a title that has gone is refused", view().run == nil and has(chatSince(mark), "that zone has no quest to share now"),
        chatSince(mark))

    slash("set equippedSkills panelAlpha 0.5")
    poll()
    check("B8 it takes the skills window's opacity", view().box.alpha == 0.5 and view().box.chrome.background.alpha == 0.5,
        view().box.alpha)
    slash("set equippedSkills panelAlpha 0.8")

    mark = #HARNESS.chat
    slash("set questShare showShareBox false")
    local hidden = not view().boxShown and not view().box.frame.shown
    slash("set questShare showShareBox true")
    check("B9 showShareBox hides and shows it live", hidden and view().boxShown and view().box.frame.shown
        and not chatSince(mark):lower():find("reload", 1, true), chatSince(mark))

    HARNESS.setLog({ header("Tanaris"), quest(1), header("Felwood"), quest(3), header("Old", true), quest(8) })
    HARNESS.click(view().box.share)
    check("B10 a note adds its height", list().frame.height == 2 * 4 + 3 * 16 + 12, list().frame.height)
    HARNESS.click(rowNamed("All zones"))
    check("B10 Share goes dim when nothing is left to add", view().run ~= nil and not shareLit() and not list().frame.shown,
        rowTexts())
    slash("share stop")
    closeBag()

    HARNESS.setLog({ header("Tanaris"), quest(1), header("Azshara"), quest(7) })
    slash("share tanaris")
    openBag()
    check("B11 a bag opened during a run started by command: Share is lit at once", view().run ~= nil and shareLit(), boxLines())
    HARNESS.click(view().box.share)
    check("B11 and its list is filled", rowTexts() == "Azshara:1", rowTexts())
    closeBag()
    slash("share stop")
end

-- K: commands -------------------------------------------------------------------------------------------------------

local function commandChecks()
    fresh({ ANNA }, { header("Tanaris"), quest(1), quest(2), header("Felwood"), quest(3), header("Fellow Plains"), quest(4),
        header("Old", true), quest(8), quest(9) })
    local mark = #HARNESS.chat
    slash("share 1")
    -- The list is printed for the first time below: nothing before this group typed a bare /pa share.
    check("K2 a number with nothing printed yet", has(chatSince(mark), "type /pa share first") and view().run == nil,
        chatSince(mark))
    HARNESS.unshareable[2] = true
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.2, "ACCEPTED_S", full(ANNA) } })
    start("tanaris")
    toEnd(30)
    mark = #HARNESS.chat
    slash("share")
    local said = chatSince(mark)
    check("K1 the state", has(said, "quest sharing: ready"), said)
    check("K1 each zone, numbered, with its count", has(said, "1. Tanaris: 1 quest") and has(said, "2. Felwood: 1 quest")
        and has(said, "3. Fellow Plains: 1 quest"), said)
    check("K1 what cannot be shared, and what is under collapsed headers", has(said, "1 quest cannot be shared")
        and has(said, "2 quests under collapsed headers"), said)
    check("K1 the last run and the counters", has(said, "last run: shared 1 quest from Tanaris: 1 taken")
        and has(said, "Anna Ash: took Title 1") and has(said, "counters: runsStarted="), said)

    HARNESS.setLog({ header("Azshara"), quest(7), header("Tanaris"), quest(1), header("Felwood"), quest(3) })
    slash("share 2")
    check("K2 a number is the printed list's, after the log has moved", view().run ~= nil and view().run.zones[1] == "Felwood",
        view().run and view().run.zones[1])
    mark = #HARNESS.chat
    slash("share")
    check("K1 running, with its progress", has(chatSince(mark), "quest sharing: 0 of 1"), chatSince(mark))
    slash("share stop")

    HARNESS.setLog({ header("Tanaris"), quest(1), header("Felwood"), quest(3), header("Fellow Plains"), quest(4) })
    slash("share TANARIS")
    check("K3 by title, case ignored", view().run ~= nil and view().run.zones[1] == "Tanaris")
    slash("share stop")
    slash("share plains")
    check("K3 by a part", view().run ~= nil and view().run.zones[1] == "Fellow Plains")
    slash("share stop")
    mark = #HARNESS.chat
    slash("share fel")
    check("K3 by a part two zones share: names them and shares none", view().run == nil
        and has(chatSince(mark), "2 zones match fel: Felwood, Fellow Plains"), chatSince(mark))
    mark = #HARNESS.chat
    slash("share stormwind")
    check("K3 by none", view().run == nil and has(chatSince(mark), "no zone with a quest to share matches stormwind"),
        chatSince(mark))

    slash("share all")
    check("K4 all", view().run ~= nil and #view().run.items == 3)
    mark = #HARNESS.chat
    slash("share stop")
    check("K4 stop", view().run == nil and has(chatSince(mark), "(you stopped it)"), chatSince(mark))
    mark = #HARNESS.chat
    slash("share stop")
    check("K4 stop with no run", has(chatSince(mark), "nothing is being shared"), chatSince(mark))

    mark = #HARNESS.chat
    slash("help")
    check("K5 the help line", has(chatSince(mark), "/pa share"), "")

    mark = #HARNESS.chat
    slash("share 9")
    check("K6 a number past the list's end", view().run == nil and has(chatSince(mark), "has no number 9"), chatSince(mark))
    mark = #HARNESS.chat
    slash("share Bad|cffff0000Zone")
    check("K6 a typed zone with an escape code is neutralised where it is echoed",
        has(chatSince(mark), "Bad||cffff0000Zone") and not chatSince(mark):find("[^|]|cffff0000Zone"), chatSince(mark))
    slash("off questShare")
    for _, form in ipairs({ "share", "share all", "share 1", "share tanaris", "share stop" }) do
        mark = #HARNESS.chat
        slash(form)
        check(format("K6 off: /pa %s says so", form), view().run == nil and has(chatSince(mark), "quest sharing is off")
            and not has(chatSince(mark), "Tanaris"), chatSince(mark))
    end
    slash("on questShare")

    -- K7: Anna takes 1, declines 3 and never answers 4; Bram is busy on 1, has 3, is too low for 4, and leaves
    -- the second offer of 1 open. 2 is handed in before its turn.
    fresh({ ANNA, BRAM })
    script(1, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.3, "ACCEPTED_S", full(ANNA) }, { 0.1, "BUSY_S", full(BRAM) } },
        { { 0.1, "SUCCESS_S", full(BRAM) } })
    script(3, { { 0.1, "SUCCESS_S", full(ANNA) }, { 0.3, "DECLINED_S", full(ANNA) }, { 0.1, "ONQUEST_S", full(BRAM) },
        { 0.2, "TIMER_EXPIRED_S" } })
    script(4, all("LOW_LEVEL_S", BRAM))
    local before = {}
    for _, name in ipairs(QS.COUNTER_NAMES) do
        before[name] = counter(name)
    end
    start()
    toPush(1)
    HARNESS.setLog({ header("Zul'Farrak"), quest(1), quest(3), quest(4) })
    HARNESS.systemMessage("Zul'Farrak has been reset.")
    HARNESS.playerInCombat = true
    HARNESS.advance(3)
    HARNESS.playerInCombat = false
    toEnd(60)
    local expected = {
        runsStarted = 1, runsCompleted = 1, questsPushed = 3, questsRepeated = 2, questsSkipped = 1, heldForCombat = 1,
        repliesRead = 9, repliesUnmatched = 1, offersOpened = 3, offersTaken = 1, offersDeclined = 1, offersUnanswered = 1,
        membersSilent = 1, membersRefused = 1,
    }
    local wrong = {}
    for _, name in ipairs(QS.COUNTER_NAMES) do
        if counter(name) - before[name] ~= (expected[name] or 0) then
            wrong[#wrong + 1] = format("%s=%d", name, counter(name) - before[name])
        end
    end
    check("K7 one run gives exactly section 9's counts", pushed() == "1,3,4,1,4" and #wrong == 0,
        pushed() .. " " .. table.concat(wrong, " "))
end

-- C: lifecycle ---------------------------------------------------------------------------------------------------------

-- Tickers at the run's rhythm. The nameplate sweep has the same one, so a check compares two counts.
local function liveTimers()
    local count = 0
    for _, timer in ipairs(HARNESS.timers) do
        if not timer.cancelled and timer.interval == ns.QUEST_SHARE_TICK_SECONDS then
            count = count + 1
        end
    end
    return count
end

local function subscribers()
    local count = 0
    for _, frame in ipairs(HARNESS.frames) do
        count = count + (frame.events.CHAT_MSG_SYSTEM and 1 or 0)
    end
    return count
end

local function lifecycleChecks()
    fresh({ ANNA }, zoneOf(1, 1))
    script(1, all("ONQUEST_S", ANNA))
    local idle, idleTimers = subscribers(), liveTimers()
    start()
    local during, duringTimers = subscribers(), liveTimers()
    toEnd(30)
    check("C1 CHAT_MSG_SYSTEM is subscribed only while a run is live", idle == 0 and during == 1 and subscribers() == 0
        and not view().subscribed, format("%d %d %d", idle, during, subscribers()))
    check("C1 and the ticker runs only then", duringTimers == idleTimers + 1 and liveTimers() == idleTimers
        and not view().ticking, format("%d %d %d", idleTimers, duringTimers, liveTimers()))

    fresh({ ANNA })
    openBag()
    local cancelled = counter("runsCancelled")
    start()
    toPush(1)
    local mark = #HARNESS.chat
    slash("off questShare")
    HARNESS.advance(5)
    check("C2 disable mid-run: no later push", #HARNESS.pushes == 1, #HARNESS.pushes)
    check("C2 no summary, and counted", not has(chatSince(mark), "sharing stopped") and counter("runsCancelled") - cancelled == 1,
        chatSince(mark))
    check("C2 both panels hidden", not view().box.frame.shown and not view().list.frame.shown)
    check("C2 no timer left", liveTimers() == idleTimers and not view().ticking and not view().polling and subscribers() == 0,
        liveTimers())
    slash("on questShare")
    frames(3)
    check("C2 on again, the box is back", view().boxShown and view().run == nil)
    closeBag()

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "raised sharing quests"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "deliberate tick fault"
    fresh({ ANNA })
    start()
    toPush(1)
    local realRead = ns.MapRestriction.Read
    ns.MapRestriction.Read = function() error("deliberate tick fault") end
    HARNESS.advance(0.5)
    ns.MapRestriction.Read = realRead
    HARNESS.advance(3)
    check("C3 an error in a tick faults the feature", featureState() == STATE.FAULTED, featureState())
    check("C3 and leaves no timer", liveTimers() == idleTimers and not view().ticking and subscribers() == 0 and #HARNESS.pushes == 1,
        liveTimers())
    slash("off questShare")
    slash("on questShare")
end

-- F: failures (section 16) -------------------------------------------------------------------------------------------------

local function failureChecks()
    local function refused(label, words, name)
        local mark, before, counted = #HARNESS.chat, counter("sharesRefused"), name and counter(name)
        slash("share all")
        check(format("F %s: the pick is refused, and says so", label), view().run == nil and has(chatSince(mark), words)
            and counter("sharesRefused") - before == 1 and (not name or counter(name) > counted), chatSince(mark))
        if view().run then
            slash("share stop")
        end
    end
    fresh({ ANNA })
    HARNESS.questLogReadable = false
    refused("the log does not read", "could not read your quest log", "logUnreadable")
    fresh({ ANNA })
    HARNESS.existsSecret.party1 = true
    refused("the party does not read", "could not read your party; try again", "partyUnread")
    fresh({ ANNA })
    for questId = 1, 4 do
        HARNESS.unshareable[questId] = true
    end
    refused("nothing can be shared", "no quest in your log can be shared")

    fresh({ ANNA })
    local host
    for _, frame in ipairs(HARNESS.frames) do
        host = ns.Dispatch.OwnsFrame(frame) and frame or host
    end
    local register = host.RegisterEvent
    rawset(host, "RegisterEvent", function(self, eventName)
        if eventName == "CHAT_MSG_SYSTEM" then
            return false
        end
        return register(self, eventName)
    end)
    refused("CHAT_MSG_SYSTEM cannot be subscribed", "no reply could be read")
    check("F and nothing is left running", not view().ticking and not view().subscribed)
    rawset(host, "RegisterEvent", nil)

    fresh({ ANNA }, zoneOf(1, 3))
    for questId = 1, 3 do
        script(questId, all("ONQUEST_S", ANNA))
    end
    local run = start()
    toPush(1)
    HARNESS.unshareable[2] = true
    toEnd(30)
    check("F a quest the game stops sharing mid-run is skipped", pushed() == "1,3" and itemOf(run, 2).skipped == "NotShareable",
        pushed())

    fresh({ ANNA })
    start()
    toPush(1)
    local fighting = counter("combatUnread")
    HARNESS.combatSecret = true
    HARNESS.advance(4)
    check("F an unread fight holds nothing, counted", #HARNESS.pushes == 2 and counter("combatUnread") > fighting, #HARNESS.pushes)

    fresh({ ANNA })
    run = start()
    toPush(1)
    local dropped = counter("inboxDropped")
    for index = 1, ns.QUEST_SHARE_INBOX_CAPACITY + 5 do
        HARNESS.systemMessage("Unrelated line " .. index)
    end
    HARNESS.advance(0.3)
    check("F texts past the inbox are dropped, counted, and the run goes on", counter("inboxDropped") - dropped == 5
        and view().run == run and #run.inbox == 0, counter("inboxDropped") - dropped)
end

-- The sessions ------------------------------------------------------------------------------------------------------------

-- Each group under pcall, so a breakage that raises in one still leaves the others their checks.
local function group(name, body)
    local ok, err = pcall(body)
    if not ok then
        failures[#failures + 1] = format("%s: the group raised -- %s", name, tostring(err))
    end
end

check("V1 the version is Phase 28's", ns.VERSION == "1.18.0-phase28", ns.VERSION)

if SESSION == "phase28-noapi" then
    check("C4 without QuestLogPushQuest: Unavailable, not faulted", featureState() == STATE.UNAVAILABLE, featureState())
    check("C4 said once", occurrences(chatSince(0), "quest sharing is off: this client has no QuestLogPushQuest") == 1)
    openBag()
    check("C4 no box", view().box == nil and _G.PersonalAddonQuestShare == nil and view().builds == 0)
    local mark = #HARNESS.chat
    slash("share")
    check("C4 /pa share says why", has(chatSince(mark), "quest sharing is unavailable: this client has no QuestLogPushQuest"),
        chatSince(mark))
    mark = #HARNESS.chat
    slash("share all")
    check("C4 and a pick is refused with it", has(chatSince(mark), "no QuestLogPushQuest") and view().run == nil, chatSince(mark))
else
    check("V1 the feature enables", featureState() == STATE.ENABLED, featureState())
    group("M", moveChecks)
    group("G", gateChecks)
    group("Z", zoneChecks)
    group("K", commandChecks)
    group("R", replyChecks)
    group("A run", runChecks)
    group("A skip", skipChecks)
    group("A members", memberChecks)
    group("I", insideChecks)
    group("S", summaryChecks)
    group("B place", placeChecks)
    group("B states", stateChecks)
    group("B ceiling", ceilingChecks)
    group("B list", listChecks)
    group("C", lifecycleChecks)
    group("F", failureChecks)
    group("I2", standDownChecks)
    local names = savedNames()
    check("S5 after every run, no member's name is in any saved variable", #names == 0, table.concat(names, " "))
    check("X1 no group raises any spy's count", spies() == spiesBefore, spies() - spiesBefore)
end

-- Report ---------------------------------------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(index)
    for _, needle in ipairs(HARNESS.expectedFaults or {}) do
        local line, nextLine = HARNESS.chat[index], HARNESS.chat[index + 1] or ""
        if line:find(needle, 1, true) or nextLine:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for index, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(index) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
