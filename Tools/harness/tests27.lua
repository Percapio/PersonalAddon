-- Phase 27 offline checks (Architecture/20261210-Phase27.md section 14.1). Sessions: "phase27",
-- "phase27-noquestie" (QuestieDB absent) and "phase27-nosupport" (QuestieDB without Support).
-- Groups: L the log, O order, R rows, D dungeons, B the bridge, H hover, K look and settings,
-- S structure, P preview, C lifecycle, N NPC tooltips, V the feature enables and nothing faults it.

local ns = HARNESS_NS
local SESSION = HARNESS_SESSION
local format, floor = string.format, math.floor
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

local function saidTimes(needle)
    local count = 0
    for _, line in ipairs(HARNESS.chat) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function frames(count)
    for _ = 1, count or 1 do
        HARNESS.frame()
    end
end

local function counter(name)
    return ns.Diagnostics.CountersFor("questList")[name] or 0
end

local function bridgeCounter(name)
    return ns.Diagnostics.CountersFor("questieBridge")[name] or 0
end

local function code(colour)
    return format("|cff%02x%02x%02x", floor(colour[1] * 255 + 0.5), floor(colour[2] * 255 + 0.5),
        floor(colour[3] * 255 + 0.5))
end

local function sameColour(actual, expected)
    return actual ~= nil and math.abs(actual[1] - expected[1]) < 0.001 and math.abs(actual[2] - expected[2]) < 0.001
        and math.abs(actual[3] - expected[3]) < 0.001
end

-- Before login ----------------------------------------------------------------------------------

if SESSION == "phase27-noquestie" then
    HARNESS.questiePresent = false
    HARNESS.buildQuestie()
elseif SESSION == "phase27-nosupport" then
    HARNESS.supportAbsent = true
    HARNESS.buildQuestie()
end

local RFK, WC, DM = 47, 43, 429
HARNESS.zoneDB = {
    instanceIdToAreaId = { [RFK] = 491, [WC] = 718, [DM] = 2557 },
    private = {
        dungeons = {
            [491] = { "Razorfen Kraul", { 1717 }, 17, {} },
            [718] = { "Wailing Caverns", nil, 17, {} },
            [2557] = { "Dire Maul", nil, 357, {} },
            [10022] = { "Dire Maul", nil, 357, {} },
            [10023] = { "Dire Maul", { 10024 }, 357, {} },
        },
    },
}

-- Bridge calls the list makes, in all and in the worst step (D11).
local Bridge = ns.QuestieDBBridge
local calls = { total = 0, step = 0, worstStep = 0, places = 0 }
for _, name in ipairs({ "QuestPlaces", "NpcAreas", "ObjectAreas", "ItemSources" }) do
    local inner = Bridge[name]
    Bridge[name] = function(...)
        calls.total = calls.total + 1
        calls.step = calls.step + 1
        if name == "QuestPlaces" then
            calls.places = calls.places + 1
        end
        return inner(...)
    end
end
local startJob = ns.WorkQueue.Start
ns.WorkQueue.Start = function(ownerId, label, run)
    return startJob(ownerId, label, function(job)
        calls.step = 0
        local outcome, reason = run(job)
        if ownerId == "questList" then
            calls.worstStep = math.max(calls.worstStep, calls.step)
        end
        return outcome, reason
    end)
end

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

local QL = ns.QuestList
local function view()
    return QL.Inspect()
end
local function ui()
    return view().ui
end
local function rows()
    return ui().rows
end
local function update()
    HARNESS.fire("QUEST_LOG_UPDATE")
    frames(2)
end
local function enter(instance)
    HARNESS.instance = instance
    HARNESS.fire("PLAYER_ENTERING_WORLD")
    frames(1)
end
local function settle()
    frames(30)
end
local function setting(key, value)
    slash(format("set questList %s %s", key, tostring(value)))
end
local function drawnIds()
    local ids = {}
    for index = 1, view().drawnCount do
        ids[index] = tostring(view().drawn[index].questId)
    end
    return table.concat(ids, ",")
end
local function lineTexts(index)
    local row, out = rows()[index], {}
    for position = 1, row.lineCount do
        out[position] = row.lines[position].words.text
    end
    return out
end
local function rowOf(questId)
    for index = 1, view().drawnCount do
        if view().drawn[index].questId == questId then
            return rows()[index], index
        end
    end
    return nil
end
local function notes()
    local texts = {}
    for index = 1, 2 do
        local note = ui().notes[index]
        texts[index] = note.shown and note.text or nil
    end
    return texts
end
local function verdict(questId)
    local visit = view().visit
    local found = visit and visit.verdicts[questId]
    if not found then
        return "-"
    end
    return found.reason and (found.kind .. "(" .. found.reason .. ")") or found.kind
end

local function quest(questId, fields)
    local entry = { questId = questId, title = "Quest title " .. questId, level = 10, difficulty = 2, objectives = {} }
    for key, value in pairs(fields or {}) do
        entry[key] = value
    end
    return entry
end
local function objective(text, fulfilled, required, finished, objectiveType)
    return {
        text = text, type = objectiveType or "monster", finished = finished == true,
        numFulfilled = fulfilled or 0, numRequired = required or 1,
    }
end
local function spawnsIn(areaId)
    return { [areaId] = { { 50, 50 } } }
end

-- The never-call spies (section 3.3), read as deltas around the list's groups.
local QUEST_SPIES = {
    "AddQuestWatch", "RemoveQuestWatch", "SortQuestWatches", "SetSuperTrackedQuestID", "ClearAllSuperTracked",
    "ExpandQuestHeader", "CollapseQuestHeader", "SelectQuestLogEntry", "RequestLoadQuestByID", "ShowUIPanel",
    "HideUIPanel", "QuestMapFrame_", "MenuUtil", "GameTooltip",
}
local function spySnapshot()
    local copy = {}
    for _, name in ipairs(QUEST_SPIES) do
        copy[name] = HARNESS.spies27[name] or 0
    end
    return copy
end
local function spyDelta(before)
    local moved = {}
    for _, name in ipairs(QUEST_SPIES) do
        local delta = (HARNESS.spies27[name] or 0) - before[name]
        if delta ~= 0 then
            moved[#moved + 1] = name .. "=" .. delta
        end
    end
    return table.concat(moved, " ")
end

-- The feature off by default ----------------------------------------------------------------------

-- V1 moved to tests28.lua when Phase 28 bumped the version.
check("D9 the quest list is off by default", (ns.Registry.State("questList")) == ns.FEATURE_STATE.DISABLED,
    ns.Registry.State("questList"))

local spiesBefore = spySnapshot()

local function enableList()
    slash("on questList")
    frames(2)
end

-- L: the log --------------------------------------------------------------------------------------

local function logChecks()
    HARNESS.setLog({
        { header = "Elwynn Forest" },
        quest(100, { title = "Kobold Camp", level = 5 }),
        quest(101, { title = "Hidden one", hidden = true }),
        quest(102, { title = "A task", task = true }),
        quest(103, { title = "A bounty", bounty = true }),
        { header = "Westfall" },
        quest(104, { title = "Westfall Stew", level = 12 }),
        { header = "Duskwood", collapsed = true },
        quest(105, { title = "Collapsed one", level = 20 }),
        quest(106, { title = "Collapsed two", level = 21 }),
    })
    local skipped = counter("entriesSkipped")
    update()
    local v = view()
    check("L1 headers and quests read", drawnIds() == "100,104", drawnIds())
    check("L1 each quest keeps its header", v.snapshot.entries[1].header == "Elwynn Forest"
        and v.snapshot.entries[2].header == "Westfall")
    check("L1 hidden, task and bounty entries are skipped and counted", counter("entriesSkipped") - skipped == 3,
        counter("entriesSkipped") - skipped)
    check("L2 a collapsed header's quests are not listed", v.snapshot.collapsedUnseen == 2, v.snapshot.collapsedUnseen)
    check("L2 and a line counts them", notes()[1] == "2 quests under collapsed headers", notes()[1])

    local unreadable = counter("logUnreadable")
    HARNESS.questLogReadable = false
    HARNESS.setLog({ quest(110, { title = "Gone" }) })
    HARNESS.questLogReadable = false
    update()
    check("L3 an unreadable count keeps the last list", view().shown and #view().snapshot.entries == 2
        and view().snapshot.entries[1].questId == 100, #view().snapshot.entries)
    check("L3 and is counted", counter("logUnreadable") - unreadable == 1, counter("logUnreadable") - unreadable)
    HARNESS.questLogReadable = true

    local entriesUnreadable = counter("entriesUnreadable")
    HARNESS.setLog({ quest(111, { level = 3 }), quest(112, { level = 4 }) })
    HARNESS.infoWithheld[1] = true
    update()
    check("L4 an unreadable entry is skipped", drawnIds() == "112", drawnIds())
    check("L4 and counted", counter("entriesUnreadable") - entriesUnreadable == 1)
    check("L4 and makes no collapsed line", view().snapshot.collapsedUnseen == 0, view().snapshot.collapsedUnseen)
    HARNESS.infoWithheld = {}

    local missing = counter("titleMissing")
    HARNESS.setLog({ quest(113, { title = "", titleById = "Title by id", level = 1 }), quest(114, { title = "", level = 2 }) })
    update()
    check("L5 a missing title reads GetTitleForQuestID", rows()[1].title.text:find("Title by id", 1, true) ~= nil,
        rows()[1].title.text)
    check("L5 then \"Quest <id>\"", rows()[2].title.text:find("Quest 114", 1, true) ~= nil, rows()[2].title.text)
    check("L5 counted", counter("titleMissing") - missing == 2)
    check("L5 nothing is requested", (HARNESS.spies27.RequestLoadQuestByID or 0) == 0)

    local many = {}
    for index = 1, ns.QUEST_LIST_ROW_CAPACITY + 2 do
        many[index] = quest(1000 + index, { level = 10 })
    end
    local capped = counter("rowsCapped")
    HARNESS.setLog(many)
    update()
    check("L6 entries past the row cap are not built", view().drawnCount == ns.QUEST_LIST_ROW_CAPACITY, view().drawnCount)
    check("L6 they are counted", counter("rowsCapped") - capped == 2, counter("rowsCapped") - capped)
    check("L6 and make no collapsed line", view().snapshot.collapsedUnseen == 0 and notes()[1] == nil,
        view().snapshot.collapsedUnseen)

    HARNESS.setLog({ { header = "Westfall" }, quest(120), { header = "Razorfen Kraul", titleWithheld = true },
        quest(121) })
    update()
    local entries = view().snapshot.entries
    check("L7 a withheld header title leaves the quests after it with no header",
        entries[1].header == "Westfall" and entries[2].header == nil, tostring(entries[2].header))
end

-- O: order ----------------------------------------------------------------------------------------

local function orderChecks()
    HARNESS.setLog({
        quest(200, { level = 10 }), quest(201, { level = 5 }), quest(202, { level = false }),
        quest(203, { level = 10 }), quest(204, { level = 5 }),
    })
    update()
    check("O1 ascending level, no level last, ties in log order", drawnIds() == "201,204,200,203,202", drawnIds())
    setting("sortByLevel", false)
    check("O2 sortByLevel off: log order", drawnIds() == "200,201,202,203,204", drawnIds())
    setting("sortByLevel", true)
end

-- R: rows -----------------------------------------------------------------------------------------

local function rowChecks()
    local colours = QuestDifficultyColors
    HARNESS.setLog({
        quest(300, { title = "Elite one", level = 34, elite = true, tag = "Elite", difficulty = 3 }),
        quest(301, { title = "Plain one", level = 35, difficulty = 1 }),
    })
    local tagUnread = counter("tagUnread")
    update()
    local elite, plain = rowOf(300), rowOf(301)
    check("R1 \"[34+] \" for an elite quest", elite.title.text:find("[34+]|r Elite one", 1, true) ~= nil, elite.title.text)
    check("R1 \"[35] \" otherwise", plain.title.text:find("[35]|r Plain one", 1, true) ~= nil, plain.title.text)
    check("R2 the level colour is Camelot's", elite.title.text:find(code({ colours.verydifficult.r,
        colours.verydifficult.g, colours.verydifficult.b }), 1, true) == 1, elite.title.text)
    check("R2 read through GetContentDifficultyQuestForPlayer", view().snapshot.entries[1].levelColourSource == "client")
    check("R3 the tag's name in its box", elite.tagShown and elite.tagText.text == "Elite" and elite.tagEdges[1].shown)
    check("R3 an untagged quest counts nothing", counter("tagUnread") == tagUnread, counter("tagUnread") - tagUnread)
    setting("showLevel", false)
    check("R1 showLevel off: no prefix", rowOf(300).title.text == "Elite one", rowOf(300).title.text)
    setting("showLevel", true)
    setting("showTags", false)
    check("R3 showTags off: none", not rowOf(300).tagShown and not rowOf(300).tagText.shown)
    setting("showTags", true)

    local fallback, unread = counter("levelColourFallback"), counter("levelColourUnread")
    HARNESS.difficultyWithheld[300] = true
    HARNESS.tagWithheld[301] = true
    update()
    check("R2 withheld: GetQuestDifficultyColor, counted", counter("levelColourFallback") - fallback == 1
        and view().snapshot.entries[1].levelColourSource == "fallback", counter("levelColourFallback") - fallback)
    check("R3 a withheld tag counts tagUnread", counter("tagUnread") - tagUnread == 1, counter("tagUnread") - tagUnread)
    HARNESS.tagWithheld = {}
    local realFallback = GetQuestDifficultyColor
    GetQuestDifficultyColor = function() return HARNESS.SECRET end
    update()
    check("R2 both withheld: the title's gold, counted", counter("levelColourUnread") - unread == 1
        and rowOf(300).title.text:find(code(ns.QUEST_LIST_COLOURS.title), 1, true) == 1, rowOf(300).title.text)
    GetQuestDifficultyColor = realFallback
    HARNESS.difficultyWithheld = {}
    update()
    setting("levelColours", false)
    check("R2 levelColours off: gold", rowOf(300).title.text:find(code(ns.QUEST_LIST_COLOURS.title), 1, true) == 1)
    setting("levelColours", true)

    HARNESS.setLog({
        quest(9666, { level = 1 }), quest(70000, { level = 2 }), quest(9665, { level = 3 }),
        quest(60860, { level = 4 }), quest(63769, { level = 5 }),
    })
    update()
    local function marked(questId)
        return rowOf(questId).title.text:find("NewQuestMark", 1, true) ~= nil
    end
    check("R4 the mark for 9666 and 70000", marked(9666) and marked(70000))
    check("R4 none for 9665, 60860 or 63769", not marked(9665) and not marked(60860) and not marked(63769))
    check("R4 the rule itself", ns.QuestOrigin.IsNewInForever(9666) and not ns.QuestOrigin.IsNewInForever(9665)
        and not ns.QuestOrigin.IsNewInForever("9666"))
    setting("markNewQuests", false)
    check("R4 markNewQuests off: none", not marked(9666) and not marked(70000))
    setting("markNewQuests", true)

    local split = QL.SplitObjective
    local first = split("Kobold slain: 3/10", {})
    local second = split("3/10 Kobolds", {})
    local whole = split("Talk to Marshal Dughan", {})
    local counted = split("Kobold slain: 3/10", { fulfilled = 4, required = 10 })
    check("R5 \"Kobold slain: 3/10\" splits", first.words == "Kobold slain" and first.count == "3/10", first.words)
    check("R5 \"3/10 Kobolds\" splits", second.words == "Kobolds" and second.count == "3/10", second.words)
    check("R5 other text stays whole", whole.words == "Talk to Marshal Dughan" and whole.count == nil)
    check("R5 the client's counts win", counted.count == "4/10", counted.count)

    HARNESS.setLog({
        quest(310, { level = 1, objectives = {
            objective("Kobold slain: 3/10", 3, 10),
            objective("Talk to Dughan", 0, 1),
            objective("Wolves: 10/10", 10, 10, true),
            objective("Gather the essence", 40, 100, false, "progressbar"),
        }, progressPercent = 40 }),
    })
    update()
    local row = rowOf(310)
    local lines = row.lines
    check("R5 a progress bar reads \"40%\"", lines[4].count.text == "40%", lines[4].count.text)
    check("R6 a bar for a count above 1", lines[1].barEmpty.shown and lines[1].barFill.shown)
    local lineWidth = (288 - 2 * 8 - 4) - 8
    check("R6 its fill is in proportion", lines[1].barFill.width == floor(lineWidth * 0.3), lines[1].barFill.width)
    check("R6 none for a single count", not lines[2].barEmpty.shown)
    check("R6 none for a finished objective", not lines[3].barEmpty.shown)
    check("R6 a bar for a percent", lines[4].barEmpty.shown and lines[4].barFill.width == floor(lineWidth * 0.4),
        lines[4].barFill.width)
    check("R6 a finished objective is greyed", sameColour(lines[3].words.textColor, ns.QUEST_LIST_COLOURS.finished))
    setting("showBars", false)
    check("R6 showBars off: none", not rowOf(310).lines[1].barEmpty.shown)
    setting("showBars", true)

    HARNESS.setLog({
        quest(320, { level = 1, complete = true, completionText = "Return to Marshal McBride." }),
        quest(321, { level = 2, complete = true, waypoint = "Go to the road" }),
        quest(322, { level = 3, complete = true }),
        quest(323, { level = 4, autoComplete = true }),
        quest(324, { level = 5, failed = true, objectives = { objective("Kobold slain: 3/10", 3, 10) } }),
    })
    update()
    check("R7 complete: the completion text", lineTexts(1)[1] == "Return to Marshal McBride.", lineTexts(1)[1])
    check("R7 else the waypoint's", lineTexts(2)[1] == "Go to the road", lineTexts(2)[1])
    check("R7 else \"Ready for turn-in\"", lineTexts(3)[1] == "Ready for turn-in", lineTexts(3)[1])
    check("R7 auto-complete: \"Quest complete\"", lineTexts(4)[1] == "Quest complete", lineTexts(4)[1])
    check("R13 \"Quest complete\" in the turn-in green",
        sameColour(rows()[4].lines[1].words.textColor, ns.QUEST_LIST_COLOURS.turnIn))
    check("R7 the completion text in green", sameColour(rows()[1].lines[1].words.textColor, ns.QUEST_LIST_COLOURS.turnIn))
    check("R8 failed: \"Failed\" in red, no objectives", lineTexts(5)[1] == "Failed" and rows()[5].lineCount == 1
        and sameColour(rows()[5].lines[1].words.textColor, ns.QUEST_LIST_COLOURS.failed), rows()[5].lineCount)

    HARNESS.setLog({ quest(330, { level = 1, timeAllowed = { 300, 235 }, objectives = { objective("Escort", 0, 1) } }) })
    update()
    check("R9 a timed quest: \"Time left 1:05\"", lineTexts(1)[1] == "Time left 1:05", lineTexts(1)[1])
    check("R13 time left from a minute up in the objective colour",
        sameColour(rows()[1].lines[1].words.textColor, ns.QUEST_LIST_COLOURS.objective))
    check("R9 the countdown runs", view().counting)
    HARNESS.advance(1.0)
    check("R9 a second later \"1:04\"", lineTexts(1)[1] == "Time left 1:04", lineTexts(1)[1])
    HARNESS.advance(5.0)
    check("R9 red under a minute", sameColour(rows()[1].lines[1].words.textColor, ns.QUEST_LIST_COLOURS.failed),
        lineTexts(1)[1])
    HARNESS.setLog({ quest(331, { level = 1 }) })
    update()
    HARNESS.advance(1.5)
    check("R9 the ticker stops when no deadline is listed", not view().counting)

    HARNESS.money = 1000
    HARNESS.setLog({
        quest(340, { level = 1, money = 5000, objectives = { objective("Bring the gold", 0, 1) } }),
        quest(341, { level = 2, overview = "Speak to the innkeeper." }),
        quest(342, { level = 3, objectives = false, overview = "Nothing answered." }),
        quest(343, { level = 4, overview = "Withheld." }),
    })
    HARNESS.objectivesSecret[343] = true
    local objectivesUnreadable = counter("objectivesUnreadable")
    update()
    local moneyLine = lineTexts(1)[2]
    check("R10 money while short, \"have / need\"", moneyLine == ns.Money.CoinText(1000) .. " / " .. ns.Money.CoinText(5000),
        moneyLine)
    check("R10 in the objective colour", sameColour(rows()[1].lines[2].words.textColor, ns.QUEST_LIST_COLOURS.objective))
    check("R11 an active quest with no objective shows its short text", lineTexts(2)[1] == "Speak to the innkeeper.",
        lineTexts(2)[1])
    check("R12 objectives that answer nothing: the short text", lineTexts(3)[1] == "Nothing answered.", lineTexts(3)[1])
    check("R12 withheld: no lines, no short text", rows()[4].lineCount == 0, rows()[4].lineCount)
    check("R12 only the withheld list is counted", counter("objectivesUnreadable") - objectivesUnreadable == 1,
        counter("objectivesUnreadable") - objectivesUnreadable)
    HARNESS.objectivesSecret[343] = nil
    HARNESS.money = 10000
end

-- D: dungeons -------------------------------------------------------------------------------------

local function razorfenLog()
    return {
        { header = "razorfen kraul" }, quest(410, { level = 25 }),
        { header = "The Barrens" },
        quest(411, { level = 26 }), quest(412, { level = 27 }), quest(413, { level = 28 }),
        quest(414, { level = 29 }), quest(415, { level = 30 }), quest(416, { level = 31 }),
    }
end

local function dungeonData()
    HARNESS.addQuest(411, { zoneOrSort = 1717 })
    HARNESS.setObjectives(412, { 5001 })
    HARNESS.npcSpawns[5001] = spawnsIn(491)
    HARNESS.setObjectives(413, nil, nil, { [3] = { { 7001, "Tusk", 5 } } })
    HARNESS.setItemDrops(7001, 5002)
    HARNESS.npcSpawns[5002] = spawnsIn(1717)
    HARNESS.addQuest(414, { finishedBy = { { 5003 } } })
    HARNESS.npcSpawns[5003] = spawnsIn(491)
    HARNESS.setObjectives(415, { 5004 })
    HARNESS.npcSpawns[5004] = spawnsIn(40)
    HARNESS.setObjectives(417, { 5004 })
end

local RAZORFEN = { name = "Razorfen Kraul", instanceType = "party", instanceId = RFK }
local CAVERNS = { name = "Wailing Caverns", instanceType = "party", instanceId = WC }
local DIRE_MAUL = { name = "Dire Maul", instanceType = "party", instanceId = DM }

local function dungeonChecks()
    dungeonData()
    Bridge.Reset()
    HARNESS.setLog(razorfenLog())
    update()
    check("D1 outside: every quest", view().drawnCount == 7 and notes()[1] == nil, view().drawnCount)

    enter(RAZORFEN)
    check("D16 while deciding: every quest", view().drawnCount == 7, view().drawnCount)
    check("D16 and \"Finding …'s quests...\"", notes()[1] == "Finding Razorfen Kraul's quests...", notes()[1])
    settle()
    check("D2 a header named like the instance, in another case: Inside(Header)", verdict(410) == "Inside(Header)",
        verdict(410))
    check("D3 zoneOrSort an alternative area: Inside(ZoneOrSort)", verdict(411) == "Inside(ZoneOrSort)", verdict(411))
    check("D4 a creature that spawns inside: Inside(Creature)", verdict(412) == "Inside(Creature)", verdict(412))
    check("D5 an item dropped inside: Inside(Drop)", verdict(413) == "Inside(Drop)", verdict(413))
    check("D6 a finisher inside: Inside(Finisher)", verdict(414) == "Inside(Finisher)", verdict(414))
    check("D4 a creature outside: Outside", verdict(415) == "Outside" and verdict(416) == "Outside",
        verdict(415) .. " " .. verdict(416))
    check("D2 only the instance's quests are listed", drawnIds() == "410,411,412,413,414", drawnIds())
    check("D2 with \"<name>: n of m quests\"", notes()[1] == "Razorfen Kraul: 5 of 7 quests", notes()[1])
    check("D11 no step makes more than the reads per step",
        calls.worstStep <= ns.QUEST_LIST_MEMBERSHIP_READS_PER_STEP, calls.worstStep)

    local log = razorfenLog()
    log[#log + 1] = quest(417, { level = 32 })
    HARNESS.setLog(log)
    local placesBefore = calls.places
    update()
    settle()
    check("D14 a quest accepted inside: only it is read", calls.places - placesBefore == 1, calls.places - placesBefore)
    check("D14 and decided", verdict(417) == "Outside", verdict(417))

    setting("dungeonOnly", false)
    check("D15 dungeonOnly off: every quest", view().drawnCount == 8 and notes()[1] == nil, view().drawnCount)
    local before = calls.total
    setting("dungeonOnly", true)
    settle()
    check("D21 on again in the same instance: no bridge call for a decided quest", calls.total == before,
        calls.total - before)
    check("D21 and the filter is back", drawnIds() == "410,411,412,413,414", drawnIds())

    enter(CAVERNS)
    check("D22 one instance to another: a new visit", view().visit.place.instanceId == WC
        and view().visit.verdicts[411] == nil or verdict(411) == "Pending", verdict(411))
    settle()
    check("D8 none inside: every quest", view().drawnCount == 8, view().drawnCount)
    check("D8 and \"No quests for …: showing all\"", notes()[1] == "No quests for Wailing Caverns: showing all",
        notes()[1])

    enter(nil)
    check("D13 leaving: every quest", view().drawnCount == 8 and notes()[1] == nil, notes()[1])
    check("D13 the verdicts dropped", view().visit == nil)

    HARNESS.addQuest(420, { zoneOrSort = 10024 })
    HARNESS.setObjectives(421, { 5020 })
    HARNESS.npcSpawns[5020] = spawnsIn(10022)
    HARNESS.setLog({ quest(420, { level = 55 }), quest(421, { level = 56 }), quest(422, { level = 57 }) })
    update()
    enter(DIRE_MAUL)
    settle()
    check("D7 a same-named entry's area (a Dire Maul wing): inside",
        verdict(420) == "Inside(ZoneOrSort)" and verdict(421) == "Inside(Creature)", verdict(420) .. " " .. verdict(421))
    enter(nil)

    -- Caps and non-answers, in one visit to the caverns.
    local items = {}
    for index = 1, 10 do
        local itemId = 7100 + index
        items[index] = { itemId, "Item", 1 }
        local droppers = {}
        for position = 1, 10 do
            local npcId = 51000 + index * 100 + position
            droppers[position] = npcId
            HARNESS.npcSpawns[npcId] = spawnsIn(40)
        end
        HARNESS.setItemDrops(itemId, unpack(droppers))
    end
    HARNESS.setObjectives(440, nil, nil, { [3] = items })
    HARNESS.setObjectives(441, { 5110 })
    HARNESS.npcSpawns[5110] = "junk"
    local zones = {}
    for index = 1, 70 do
        zones[20000 + index] = { { 1, 1 } }
    end
    HARNESS.questExtras[442] = { { zones, 0, "special", 0, nil } }
    local manyDroppers = {}
    for index = 1, 70 do
        manyDroppers[index] = 52000 + index
        HARNESS.npcSpawns[52000 + index] = spawnsIn(40)
    end
    HARNESS.setObjectives(443, nil, nil, { [3] = { { 7200, "Item", 1 } } })
    HARNESS.setItemDrops(7200, unpack(manyDroppers))
    HARNESS.addQuest(444, { triggerEnd = "junk" })
    HARNESS.setObjectives(445, { 5004 })
    HARNESS.setLog({
        quest(440, { level = 20 }), quest(441, { level = 21 }), quest(442, { level = 22 }), quest(443, { level = 23 }),
        quest(444, { level = 24 }), quest(445, { level = 25 }),
    })
    update()
    calls.worstStep = 0
    local capped, unknown = counter("membershipCapped"), counter("membershipUnknown")
    enter(CAVERNS)
    settle()
    settle()
    check("D11 a quest past the per-quest cap is Unknown(Capped)", verdict(440) == "Unknown(Capped)", verdict(440))
    check("D11 no step makes more than the reads per step",
        calls.worstStep <= ns.QUEST_LIST_MEMBERSHIP_READS_PER_STEP, calls.worstStep)
    check("D12 a source that does not answer: Unknown(NotAnswered)", verdict(441) == "Unknown(NotAnswered)", verdict(441))
    check("D17 places capped, none inside: Unknown(Capped)", verdict(442) == "Unknown(Capped)", verdict(442))
    check("D18 an item's sources capped, none inside: Unknown(Capped)", verdict(443) == "Unknown(Capped)", verdict(443))
    check("D19 places not answered, none inside: Unknown(NotAnswered)", verdict(444) == "Unknown(NotAnswered)",
        verdict(444))
    check("D12 the unknown quests are shown, the outside one not", drawnIds() == "440,441,442,443,444", drawnIds())
    check("D11 counted", counter("membershipCapped") - capped == 3 and counter("membershipUnknown") - unknown == 2,
        (counter("membershipCapped") - capped) .. "/" .. (counter("membershipUnknown") - unknown))
    enter(nil)

    -- D20: a rebuild between two steps removes the quest being decided and reorders the rest.
    local function creatures(base, insideAt)
        local ids = {}
        for index = 1, 30 do
            ids[index] = base + index
            HARNESS.npcSpawns[base + index] = spawnsIn(index == insideAt and 491 or 40)
        end
        return ids
    end
    HARNESS.setObjectives(450, creatures(53000, 26))
    HARNESS.setObjectives(451, creatures(54000, 28))
    HARNESS.setObjectives(452, creatures(55000, nil))
    Bridge.Reset()
    HARNESS.setLog({ quest(450, { level = 30 }), quest(451, { level = 31 }), quest(452, { level = 32 }) })
    update()
    HARNESS.instance = RAZORFEN
    HARNESS.fire("PLAYER_ENTERING_WORLD")
    frames(1)
    HARNESS.setLog({ quest(452, { level = 30 }), quest(451, { level = 31 }) })
    HARNESS.fire("QUEST_LOG_UPDATE")
    frames(1)
    check("D20 the first step stopped half-way through the removed quest", view().visit.progress[450] == nil
        and view().snapshot.entries[1].questId == 452, tostring(view().snapshot.entries[1].questId))
    settle()
    check("D20 every verdict is its own quest's", verdict(452) == "Outside" and verdict(451) == "Inside(Creature)"
        and verdict(450) == "-", verdict(452) .. " " .. verdict(451) .. " " .. verdict(450))

    -- D21: off during a live job cancels it.
    HARNESS.setObjectives(453, creatures(56000, nil))
    HARNESS.setLog({ quest(452, { level = 30 }), quest(451, { level = 31 }), quest(453, { level = 33 }) })
    update()
    check("D21 a new quest is being decided", view().deciding, verdict(453))
    setting("dungeonOnly", false)
    check("D21 dungeonOnly off cancels the job", not view().deciding)
    setting("dungeonOnly", true)
    settle()
    check("D21 on again resumes it", verdict(453) == "Outside", verdict(453))
    enter(nil)
end

-- The variants: QuestieDB absent, or without Support (D9, D10).
local function headerOnlyChecks(name)
    HARNESS.setLog({ { header = "Razorfen Kraul" }, quest(460, { level = 25 }), { header = "The Barrens" },
        quest(461, { level = 26 }) })
    HARNESS.addQuest(461, { zoneOrSort = 1717 })
    update()
    local headerOnly = counter("focusHeaderOnly")
    enter(RAZORFEN)
    settle()
    check(name .. " the header rule alone", drawnIds() == "460" and view().focus == "HeaderOnly", drawnIds())
    check(name .. " with \"<name>: n of m quests\"", notes()[1] == "Razorfen Kraul: 1 of 2 quests", notes()[1])
    check(name .. " one chat line", saidTimes("by their quest log header alone") == 1,
        saidTimes("by their quest log header alone"))
    check(name .. " counted", counter("focusHeaderOnly") - headerOnly == 1)
    check(name .. " no bridge call", calls.total == 0, calls.total)
    enter(nil)
    enter(RAZORFEN)
    settle()
    check(name .. " said once a session", saidTimes("by their quest log header alone") == 1)
    enter(nil)
end

-- B: the bridge -------------------------------------------------------------------------------------

local function bridgeChecks()
    Bridge.Reset()
    local razorfen = Bridge.InstanceAreas(RFK)
    check("B1 the main area and its alternatives", razorfen.kind == "Listed" and razorfen.set[491] and razorfen.set[1717]
        and #razorfen.areas == 2, #razorfen.areas)
    local direMaul = Bridge.InstanceAreas(DM)
    check("B1 same-named entries and their alternatives", direMaul.set[2557] and direMaul.set[10022]
        and direMaul.set[10023] and direMaul.set[10024], #direMaul.areas)
    local wide = {}
    for index = 1, 40 do
        wide[index] = 30000 + index
    end
    HARNESS.zoneDB.instanceIdToAreaId[900] = 900
    HARNESS.zoneDB.private.dungeons[900] = { "Wide", wide, 1, {} }
    local areasCapped = bridgeCounter("areasCapped")
    local wideAnswer = Bridge.InstanceAreas(900)
    check("B1 the cap", #wideAnswer.areas == ns.QUEST_LIST_INSTANCE_AREAS_MAXIMUM
        and bridgeCounter("areasCapped") - areasCapped == 1, #wideAnswer.areas)
    local unlisted = Bridge.InstanceAreas(901)
    check("B1 an instance not in the map is Unlisted", unlisted.kind == "Unlisted")

    HARNESS.npcSpawns[5900] = "junk"
    local reads = bridgeCounter("bridgeReads")
    local first = Bridge.NpcAreas(5900)
    Bridge.NpcAreas(5900)
    check("B2 a non-answer is not cached", not first.answered and bridgeCounter("bridgeReads") - reads == 2)
    HARNESS.npcSpawns[5901] = spawnsIn(491)
    local hits = bridgeCounter("cacheHits")
    Bridge.NpcAreas(5901)
    local again = Bridge.NpcAreas(5901)
    check("B2 an answer is cached", again.answered and again.set[491] and bridgeCounter("cacheHits") - hits == 1)
    local none = Bridge.NpcAreas(5902)
    Bridge.NpcAreas(5902)
    check("B2 a nil answer is cached as none", none.answered and #none.areas == 0
        and bridgeCounter("cacheHits") - hits == 2)
    local objects = Bridge.ObjectAreas(5903)
    check("B2 ObjectDB answers too", objects.answered)

    HARNESS.supportGetRaises = true
    local missing = bridgeCounter("supportMissing")
    local raised = Bridge.InstanceAreas(902)
    check("B3 Get raising: Unavailable", raised.kind == "Unavailable" and bridgeCounter("supportMissing") - missing == 1,
        raised.kind)
    HARNESS.supportGetRaises = false

    HARNESS.addQuest(470, { zoneOrSort = 12, finishedBy = { { 5910 }, { 8910 } }, triggerEnd = { "Trigger", spawnsIn(14) } })
    HARNESS.questExtras[470] = { { spawnsIn(15), 0, "special", 0, nil } }
    HARNESS.setObjectives(470, { 5911 }, { { { 5912, 5913 }, 5914, "credit", 1 } },
        { [2] = { { 8911, "object", 1 } }, [3] = { { 7911, "item", 1 } } })
    local places = Bridge.QuestPlaces(470)
    local function has(list, id)
        for index = 1, #list do
            if list[index] == id then
                return true
            end
        end
        return false
    end
    check("B4 QuestPlaces reads every source", places.answered and places.zoneOrSort == 12 and has(places.zones, 14)
        and has(places.zones, 15) and has(places.creatures, 5911) and has(places.creatures, 5912)
        and has(places.creatures, 5914) and has(places.objects, 8911) and has(places.items, 7911)
        and has(places.finisherNpcs, 5910) and has(places.finisherObjects, 8910))
    local many = {}
    for index = 1, 70 do
        many[index] = 57000 + index
    end
    HARNESS.setObjectives(471, many)
    local cappedPlaces = Bridge.QuestPlaces(471)
    check("B4 the cap", cappedPlaces.capped and #cappedPlaces.creatures == ns.QUEST_TARGETS_PER_QUEST_MAXIMUM,
        #cappedPlaces.creatures)

    local emptied = bridgeCounter("cacheEmptied")
    for questId = 80001, 80001 + ns.QUEST_BRIDGE_CACHE_CAPACITY do
        Bridge.QuestPlaces(questId)
    end
    check("B5 the caches empty when full", bridgeCounter("cacheEmptied") - emptied >= 1)

    HARNESS.addQuest(472, { name = "QDB-STRING", zoneOrSort = 12 })
    HARNESS.zoneDB.private.dungeons[491][1] = "Razorfen Kraul"
    local stringsFound = {}
    local function walk(value, path)
        if type(value) == "string" then
            if value:find("QDB", 1, true) or value:find("Razorfen", 1, true) then
                stringsFound[#stringsFound + 1] = path
            end
        elseif type(value) == "table" then
            for key, inner in pairs(value) do
                walk(inner, path .. "." .. tostring(key))
            end
        end
    end
    Bridge.Reset()
    walk(Bridge.QuestPlaces(472), "places")
    walk(Bridge.InstanceAreas(RFK), "areas")
    walk(Bridge.NpcAreas(5901), "npc")
    walk(Bridge.ItemSources(7001), "item")
    check("B6 no QuestieDB string leaves the new reads", #stringsFound == 0, table.concat(stringsFound, " "))
end

-- H: the hover --------------------------------------------------------------------------------------

local function hoverChecks()
    HARNESS.setLog({
        quest(500, { title = "First", level = 1, overview = "First text." }),
        quest(501, { title = "Second", level = 2, overview = "Second text." }),
        quest(502, { title = "Third", level = 3, overview = "Third text." }),
    })
    update()
    local tooltipCalls = HARNESS.spies27.GameTooltip or 0
    local list, scroll = ui().list, ui().scroll
    HARNESS.mouseOver[list], HARNESS.mouseOver[scroll] = true, true
    HARNESS.mouseOver[rows()[1].frame] = true
    HARNESS.advance(0.15)
    local tip = view().tip
    check("H1 over a row, our tooltip shows", tip ~= nil and tip.frame.shown)
    check("H1 its title and text", tip and tip.title.text:find("First", 1, true) ~= nil and tip.summary == "First text.",
        tip and tip.summary)
    check("H5 the index is read at the hover", HARNESS.logIndexCalls > 0)

    HARNESS.mouseOver[list] = false
    HARNESS.advance(0.15)
    check("H2 off the list, it hides", not tip.frame.shown)

    HARNESS.mouseOver[list] = true
    HARNESS.mouseOver[rows()[1].frame] = false
    HARNESS.setLog({
        quest(502, { title = "Third", level = 3, overview = "Third text." }),
        quest(500, { title = "First", level = 1, overview = "First text." }),
        quest(501, { title = "Second", level = 2, overview = "Second text." }),
    })
    HARNESS.mouseOver[rows()[2].frame] = true
    HARNESS.advance(0.15)
    check("H5 the text follows the quest, not the snapshot's index", tip.frame.shown and tip.summary == "Second text.",
        tip.summary)
    update()

    HARNESS.mouseOver[rows()[2].frame] = false
    HARNESS.mouseOver[rows()[1].frame] = true
    HARNESS.advance(0.15)
    local shownFor = view().hoverKey and view().hoverKey.questId
    HARNESS.setLog({
        quest(500, { title = "First", level = 9, overview = "First text." }),
        quest(501, { title = "Second", level = 2, overview = "Second text." }),
        quest(502, { title = "Third", level = 3, overview = "Third text." }),
    })
    update()
    check("H8 a rebuild that puts another quest under a still cursor shows that quest's text",
        shownFor == 500 and view().hoverKey and view().hoverKey.questId == 501 and tip.summary == "Second text.",
        tostring(shownFor) .. " " .. tostring(view().hoverKey and view().hoverKey.questId))

    HARNESS.mouseOver[rows()[1].frame] = false
    HARNESS.fire("QUEST_LOG_UPDATE")
    frames(1)
    check("H7 the tooltip hides when a rebuild redraws", not tip.frame.shown and view().hoverKey == nil)

    HARNESS.mouseOver[rows()[1].frame] = true
    HARNESS.advance(0.15)
    setting("questTextHover", false)
    check("H7 the tooltip hides when questTextHover turns off", not tip.frame.shown)
    check("H3 questTextHover off: no poll", not view().hovering)
    HARNESS.advance(0.3)
    check("H3 and no tooltip", not tip.frame.shown)
    setting("questTextHover", true)
    HARNESS.advance(0.15)
    check("H3 on again: the poll runs", view().hovering and tip.frame.shown)

    local hoverUnread = counter("hoverUnread")
    HARNESS.mouseOverWithheld = true
    HARNESS.advance(0.15)
    check("H6 IsMouseOver withheld: hidden", not tip.frame.shown)
    check("H6 counted", counter("hoverUnread") > hoverUnread)
    HARNESS.mouseOverWithheld = false
    HARNESS.advance(0.15)

    check("H9 the tooltip goes left when there is room", tip.side == "Left", tip.side)
    setting("offsetX", -1700)
    HARNESS.advance(0.15)
    check("H9 right of a list with no room on its left", tip.side == "Right", tip.side)
    HARNESS.screenWidthWithheld = true
    setting("offsetX", -1690)
    HARNESS.advance(0.15)
    check("H9 left when UIParent's width is withheld", tip.side == "Left", tip.side)
    HARNESS.screenWidthWithheld = false
    setting("offsetX", -30)

    ns.Preview.SetEnabled(true)
    frames(1)
    check("H7 the tooltip hides when the preview shows", not tip.frame.shown)
    ns.Preview.SetEnabled(false)
    frames(1)
    HARNESS.advance(0.15)
    check("H7 (the tooltip back after the preview)", tip.frame.shown)
    HARNESS.setLog({})
    update()
    check("H7 the tooltip hides when the list hides", not tip.frame.shown and not view().shown)
    check("H4 GameTooltip untouched", (HARNESS.spies27.GameTooltip or 0) == tooltipCalls)

    HARNESS.setLog({ quest(503, { title = "Silent", level = 1 }) })
    update()
    HARNESS.mouseOver[ui().list], HARNESS.mouseOver[ui().scroll] = true, true
    HARNESS.mouseOver[rows()[1].frame] = true
    HARNESS.advance(0.15)
    check("H10 a quest with no text shows the title alone", tip.frame.shown and tip.summary == nil
        and not tip.text.shown and tip.title.text:find("Silent", 1, true) ~= nil, tip.summary)
    HARNESS.mouseOver = {}
end

-- K: look and settings ------------------------------------------------------------------------------

local function lookChecks()
    local log = {}
    for index = 1, 16 do
        log[index] = quest(600 + index, { level = index })
    end
    HARNESS.setLog(log)
    update()
    check("K1 \"Quests  16 / 40\"", ui().headerTitle.text == "Quests" and ui().headerCount.text == "16 / 40",
        ui().headerCount.text)
    check("K1 in the count's colour", sameColour(ui().headerCount.textColor, ns.QUEST_LIST_COLOURS.count))
    local full = {}
    for index = 1, 40 do
        full[index] = quest(700 + index, { level = 1 })
    end
    HARNESS.setLog(full)
    update()
    check("K1 red when full", sameColour(ui().headerCount.textColor, ns.QUEST_LIST_COLOURS.countFull))
    local constants = Constants.QuestLogConsts
    Constants.QuestLogConsts = nil
    HARNESS.capacityAbsent = true
    HARNESS.setLog(log)
    update()
    check("K1 with no capacity, \"Quests  16\", never red", ui().headerCount.text == "16"
        and sameColour(ui().headerCount.textColor, ns.QUEST_LIST_COLOURS.count), ui().headerCount.text)
    Constants.QuestLogConsts = constants
    HARNESS.capacityAbsent = false
    update()

    check("K2 the line and the gradient show", ui().headerLine.shown and ui().gradient.shown)
    setting("headerLine", false)
    setting("headerGradient", false)
    check("K2 and hide", not ui().headerLine.shown and not ui().gradient.shown)
    setting("headerLine", true)
    setting("headerGradient", true)

    check("K3 the background at opacity 0 by default", ui().background.alpha == 0, ui().background.alpha)
    setting("backgroundOpacity", 0.5)
    check("K3 backgroundOpacity sets the background's alpha", ui().background.alpha == 0.5, ui().background.alpha)
    setting("backgroundOpacity", 0)

    HARNESS.setFontCalls = {}
    setting("textSize", 13)
    local last = HARNESS.setFontCalls[#HARNESS.setFontCalls]
    check("K4 SetFont takes STANDARD_TEXT_FONT, textSize and OUTLINE", last and last.file == STANDARD_TEXT_FONT
        and last.flags == "OUTLINE", last and (tostring(last.file) .. " " .. tostring(last.height)))
    local sized = false
    for _, call in ipairs(HARNESS.setFontCalls) do
        if call.region == rows()[1].title and call.height == 13 then
            sized = true
        end
    end
    check("K4 at textSize", sized)
    setting("outline", false)
    last = HARNESS.setFontCalls[#HARNESS.setFontCalls]
    check("K4 outline off: no flags", last and last.flags == "", last and last.flags)
    setting("outline", true)
    local refused = counter("fontRefused")
    HARNESS.setFontResult = false
    setting("textSize", 14)
    HARNESS.setFontResult = true
    local fellBack = false
    for _, call in ipairs(HARNESS.setFontCalls) do
        if call.file == ns.QUEST_LIST_FALLBACK_FONT and call.height == 14 then
            fellBack = true
        end
    end
    check("K4 a refused one falls back, counted", fellBack and counter("fontRefused") > refused)
    setting("textSize", 12)

    local mark = #HARNESS.chat
    setting("width", 300)
    setting("padding", 10)
    setting("questSpacing", 6)
    setting("maximumHeight", 400)
    check("K5 every setting applies live, with no reload line", not chatSince(mark):lower():find("reload", 1, true)
        and ui().list.width == 300, chatSince(mark))
    setting("width", 288)
    setting("padding", 8)
    setting("questSpacing", 12)
    setting("maximumHeight", 560)

    HARNESS.setLog({ quest(800, { level = 1, objectives = { objective("Kobold slain: 3/10", 3, 10) } }) })
    update()
    setting("barHeight", 4)
    setting("barColour", "ff0000")
    setting("barEmptyOpacity", 0.5)
    local line = rows()[1].lines[1]
    check("K6 barHeight, barColour and barEmptyOpacity reach the bars", line.barEmpty.height == 4
        and line.barFill.colorTexture[1] == 1 and line.barFill.colorTexture[2] == 0
        and line.barEmpty.colorTexture[4] == 0.5, tostring(line.barEmpty.height))
    setting("barHeight", 2)
    setting("barColour", "74ff78")
    setting("barEmptyOpacity", 0.09)

    local v = view()
    check("K7 the frame is as tall as its content", ui().list.height == ui().viewTop + v.contentHeight + 8,
        ui().list.height)
    HARNESS.setLog(full)
    update()
    check("K7 up to maximumHeight", ui().list.height == 560 and view().viewHeight < view().contentHeight,
        ui().list.height)

    local measureUnread = counter("measureUnread")
    HARNESS.measureWithheld = true
    HARNESS.setLog(log)
    update()
    check("K8 a withheld measure gives the estimate, counted", counter("measureUnread") > measureUnread
        and view().extents[1].height > 0, view().extents[1] and view().extents[1].height)
    HARNESS.measureWithheld = false

    HARNESS.setLog({ { header = "Razorfen Kraul" }, quest(810, { level = 1 }), { header = "Old", collapsed = true },
        quest(811, { level = 2 }) })
    update()
    check("K9 the collapsed line alone takes the first place", notes()[1] == "1 quest under a collapsed header"
        and notes()[2] == nil, notes()[1])
    if Bridge.IsAvailable() then
        HARNESS.setObjectives(812, { 5004 })
        HARNESS.setLog({ { header = "The Barrens" }, quest(812, { level = 1 }), { header = "Old", collapsed = true },
            quest(811, { level = 2 }) })
        update()
        enter(RAZORFEN)
        check("K9 the focus line first, the collapsed line second", notes()[1] == "Finding Razorfen Kraul's quests..."
            and notes()[2] == "1 quest under a collapsed header", tostring(notes()[1]) .. " / " .. tostring(notes()[2]))
        settle()
        enter(nil)
    end
end

-- S: structure --------------------------------------------------------------------------------------

local function under(frame, root)
    local seen = 0
    while frame and seen < 50 do
        if frame == root then
            return true
        end
        frame = frame.parent
        seen = seen + 1
    end
    return false
end

-- In-game check 1, 2026-12-10: a note line laid out empty raised "Font not set" in game, because
-- its font string was made with no font. Returns the font strings without one, and all of them.
local function fontlessStrings()
    local list, tip = ui().list, view().tip
    local fontless, strings = 0, 0
    for _, frame in ipairs(HARNESS.createdFrames) do
        if under(frame, list) or (tip and under(frame, tip.frame)) then
            for _, region in ipairs(frame.regions) do
                if region.kind == "FontString" then
                    strings = strings + 1
                    if region.fontTemplate == nil then
                        fontless = fontless + 1
                    end
                end
            end
        end
    end
    return fontless, strings
end

local function structureChecks()
    local list, tip = ui().list, view().tip
    local bad, chains = {}, {}
    for _, frame in ipairs(HARNESS.createdFrames) do
        if under(frame, list) or (tip and under(frame, tip.frame)) then
            if frame.frameType == "Button" or frame.frameType == "CheckButton" then
                bad[#bad + 1] = "button"
            end
            if frame.mouse then
                bad[#bad + 1] = "mouse:" .. tostring(frame.name)
            end
            for _, script in ipairs({ "OnClick", "OnEnter", "OnLeave" }) do
                if frame.scripts[script] then
                    bad[#bad + 1] = script
                end
            end
            if frame.scripts.OnMouseWheel and frame ~= ui().scroll then
                bad[#bad + 1] = "wheel"
            end
            if not under(frame, UIParent) then
                chains[#chains + 1] = tostring(frame.name)
            end
        end
    end
    check("S1 no button, no mouse, no click or enter script; the wheel only on the scroll frame", #bad == 0,
        table.concat(bad, " "))
    check("S1 the scroll frame takes the wheel", ui().scroll.mouseWheel == true and ui().scroll.scripts.OnMouseWheel ~= nil)
    check("S1 the tooltip's border frame takes no mouse", not (tip and tip.frame.borderFrame and tip.frame.borderFrame.mouse))
    check("S2 every frame's parent chain reaches UIParent through ours", #chains == 0 and list.parent == UIParent
        and (not tip or tip.frame.parent == UIParent), table.concat(chains, " "))
    local fontless, strings = fontlessStrings()
    check("S8 every font string of the list, its rows and its tooltip has a font from the start",
        strings > 0 and fontless == 0, fontless .. " of " .. strings)
    check("S4 the subscriptions are two", ns.Dispatch.SubscriptionCount("questList") == 2,
        ns.Dispatch.SubscriptionCount("questList"))
    local point = list.points[1]
    check("S6 the anchor is TOPRIGHT to UIParent at the offsets", point and point[1] == "TOPRIGHT" and point[2] == UIParent
        and point[3] == "TOPRIGHT" and point[4] == -30 and point[5] == -260, point and tostring(point[4]))
    local source = HARNESS_SOURCES["Features/QuestList.lua"]:gsub("%-%-[^\n]*", "")
    check("S7 IsShown and GetVerticalScroll are never called", not source:find("IsShown", 1, true)
        and not source:find("GetVerticalScroll", 1, true))
    check("S3 the source names no GameTooltip method, no CVar write", not source:find("GameTooltip:", 1, true)
        and not source:find("GameTooltip%.") and not source:find("SetCVar", 1, true))

    local log = {}
    for index = 1, 40 do
        log[index] = quest(900 + index, { level = 1, objectives = { objective("Kobold slain: 3/10", 3, 10) } })
    end
    HARNESS.setLog(log)
    update()
    local wheel = ui().scroll.scripts.OnMouseWheel
    local maximum = view().contentHeight - view().viewHeight
    wheel(ui().scroll, -1)
    check("S5 the wheel scrolls down a step", view().scrollOffset == ns.QUEST_LIST_SCROLL_STEP, view().scrollOffset)
    for _ = 1, 200 do
        wheel(ui().scroll, -1)
    end
    check("S5 clamped at the end", view().scrollOffset == maximum, view().scrollOffset)
    for _ = 1, 200 do
        wheel(ui().scroll, 1)
    end
    check("S5 clamped at the top", view().scrollOffset == 0, view().scrollOffset)
    HARNESS.setLog({ quest(950, { level = 1 }) })
    update()
    wheel(ui().scroll, -1)
    check("S5 nothing to scroll: nothing moves", view().scrollOffset == 0, view().scrollOffset)
end

-- P: the preview ------------------------------------------------------------------------------------

local function previewChecks()
    HARNESS.setLog({ quest(960, { title = "Live one", level = 7 }) })
    update()
    ns.Preview.SetEnabled(true)
    frames(1)
    local v = view()
    check("P1 the samples show in the list's place", v.previewing and v.drawnCount == 3
        and rows()[1].title.text:find("A sample quest", 1, true) ~= nil and ui().list.shown, rows()[1].title.text)
    check("P1 with the mark, the Elite tag and a bar", rows()[1].title.text:find("NewQuestMark", 1, true) ~= nil
        and rows()[1].tagText.text == "Elite" and rows()[1].lines[1].barEmpty.shown)
    check("P1 the header reads 3 / 40", ui().headerCount.text == "3 / 40", ui().headerCount.text)
    check("P1 \"Ready for turn-in\" and \"Time left 4:59\"", lineTexts(2)[1] == "Ready for turn-in"
        and lineTexts(3)[1] == "Time left 4:59", lineTexts(3)[1])

    setting("textSize", 14)
    check("P3 a setting changed during the preview redraws the samples", view().previewing
        and rows()[1].title.fontHeight == 14 and view().drawnCount == 3, rows()[1].title.fontHeight)
    setting("textSize", 12)

    HARNESS.setLog({ quest(961, { title = "Newer one", level = 8 }), quest(962, { title = "Newest", level = 9 }) })
    update()
    check("P4 a rebuild during the preview keeps the samples", view().drawnCount == 3
        and rows()[1].title.text:find("A sample quest", 1, true) ~= nil, rows()[1].title.text)
    check("P4 and the snapshot is the new log", #view().snapshot.entries == 2)
    HARNESS.advance(2)
    check("P6 the countdown during the preview leaves \"Time left 4:59\"", lineTexts(3)[1] == "Time left 4:59",
        lineTexts(3)[1])
    ns.Preview.SetEnabled(false)
    frames(1)
    check("P2 off, the live list returns", not view().previewing and drawnIds() == "961,962", drawnIds())
    check("P4 clear draws the latest snapshot", rows()[1].title.text:find("Newer one", 1, true) ~= nil)

    slash("off questList")
    ns.Preview.SetEnabled(true)
    frames(1)
    slash("on questList")
    check("P5 enabling with the preview on: the samples", view().previewing and view().drawnCount == 3)
    frames(3)
    check("P5 the samples stay after the first rebuild", view().previewing and view().drawnCount == 3
        and rows()[1].title.text:find("A sample quest", 1, true) ~= nil, rows()[1].title.text)
    ns.Preview.SetEnabled(false)
    frames(2)
end

-- C: lifecycle --------------------------------------------------------------------------------------

local function lifecycleChecks()
    HARNESS.setLog({ quest(970, { level = 1, timeAllowed = { 300, 0 } }) })
    update()
    local list = ui().list
    HARNESS.mouseOver[list], HARNESS.mouseOver[ui().scroll], HARNESS.mouseOver[rows()[1].frame] = true, true, true
    HARNESS.advance(0.2)
    check("C1 (both tickers run before)", view().counting and view().hovering)
    slash("off questList")
    local v = view()
    check("C1 disable hides everything", not list.shown and not v.shown and not (v.tip and v.tip.frame.shown))
    check("C1 cancels both tickers and every job", not v.counting and not v.hovering and not v.rebuilding
        and not v.deciding)
    local text = rows()[1].lines[1].words.text
    HARNESS.advance(3)
    check("C1 no later tick runs", rows()[1].lines[1].words.text == text and not list.shown)
    HARNESS.mouseOver = {}
    slash("on questList")
    frames(2)
    check("C2 enable again reuses the frames", ui().list == list and list.shown)
    HARNESS.setLog({})
    update()
    check("C3 an empty log hides the list", not list.shown and not view().shown)
end

-- N: NPC tooltips -----------------------------------------------------------------------------------

local function hoverNpc(npcId)
    HARNESS.guids.mouseover = HARNESS.creatureGuid(npcId)
    HARNESS.hoverUnit("mouseover")
    return HARNESS.tooltipText()
end

local function npcChecks()
    HARNESS.addQuest(9666, { name = "Forever quest", questLevel = 10 })
    HARNESS.addQuest(500, { name = "Classic quest", questLevel = 10 })
    HARNESS.startQuestsAt(6001, 9666, 500)
    Bridge.Reset()
    local text = hoverNpc(6001)
    local forever = text:match("Forever quest[^|]*|T[^|]*|t") ~= nil or text:find("Forever quest |TInterface", 1, true) ~= nil
    check("N1 the mark after the name of a new quest", forever, text)
    check("N2 none for an old one", not text:find("Classic quest |T", 1, true), text)
    slash("set npcQuests markNewQuests false")
    text = hoverNpc(6001)
    check("N3 markNewQuests off: none", not text:find("NewQuestMark", 1, true), text)
    slash("set npcQuests markNewQuests true")

    HARNESS.addQuest(9700, { name = "|cffff0000Evil|r |TInterface\\Icons\\x:0|t", questLevel = 10 })
    HARNESS.startQuestsAt(6002, 9700)
    Bridge.Reset()
    text = hoverNpc(6002)
    local _, marks = text:gsub("NewQuestMark", "")
    local line
    for _, entry in ipairs(GameTooltip.lines) do
        if entry.text:find("Evil", 1, true) then
            line = entry.text
        end
    end
    check("N4 a QuestieDB name carrying an escape code is neutralised", line ~= nil
        and line:find("||cffff0000Evil||r ||TInterface", 1, true) ~= nil, line)
    check("N4 and the mark appears once, after it", marks == 1 and line and line:find("|T[^|]*NewQuestMark[^|]*|t$") ~= nil,
        line)

    slash("off npcQuests")
    slash("set npcQuests markNewQuests false")
    slash("on npcQuests")
    Bridge.Reset()
    text = hoverNpc(6001)
    check("N5 markNewQuests saved off before enable: no mark", not text:find("NewQuestMark", 1, true), text)
    slash("set npcQuests markNewQuests true")
end

-- The session ---------------------------------------------------------------------------------------

local function body()
    enableList()
    check("V1 the feature enables", (ns.Registry.State("questList")) == ns.FEATURE_STATE.ENABLED,
        ns.Registry.State("questList"))
    check("C3 an empty log leaves the list hidden", not view().shown)
    local fontless, strings = fontlessStrings()
    check("S8 the font strings made at enable have a font from the start", strings > 0 and fontless == 0,
        fontless .. " of " .. strings)
    logChecks()
    if SESSION == "phase27" then
        orderChecks()
        rowChecks()
        dungeonChecks()
        bridgeChecks()
        hoverChecks()
        lookChecks()
        structureChecks()
        previewChecks()
        lifecycleChecks()
    else
        headerOnlyChecks(SESSION == "phase27-noquestie" and "D9" or "D10")
        structureChecks()
    end
    local moved = spyDelta(spiesBefore)
    check("S3 every spy in section 3.3 reads 0", moved == "", moved)
    if SESSION == "phase27" then
        npcChecks()
    end
    check("V1 and nothing faulted the feature", (ns.Registry.State("questList")) == ns.FEATURE_STATE.ENABLED,
        select(2, ns.Registry.State("questList")))
end
local bodyOk, bodyError = pcall(body)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ---------------------------------------------------------------------------------------------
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
