-- Features/QuestList.lua
-- Every quest in the log, in a list of our own, in ForeverQuestLog's Classic look as the user ran
-- it (Architecture/20261210-Phase27.md). Blizzard's objective tracker is left alone (D1): it is
-- the gamepad's quest surface, it shows what the user tracks, and it hides itself when that is
-- nothing.
--
-- READ-ONLY, AND CLICKS PASS THROUGH (D2). No frame here is a Button, none has mouse clicks
-- enabled, and none has an OnClick, OnEnter or OnLeave script: the scroll frame takes the mouse
-- wheel and nothing else. The hover is a poll of IsMouseOver (D17), and its tooltip is our own
-- frame, never GameTooltip.
--
-- READS ONLY (D19). Nothing here adds or removes a watch, sorts watches, super-tracks, expands or
-- collapses a header, selects an entry, requests quest data, opens a panel, builds a menu, touches
-- GameTooltip or writes a CVar. A collapsed header's quests do not enumerate, so they are counted
-- and not listed (D16).
--
-- TWO EVENTS, AND WORKQUEUE. QUEST_LOG_UPDATE is a UniqueEvent and PLAYER_ENTERING_WORLD is the
-- engine's: both only ask for a rebuild, which runs as a WorkQueue job (README rule 5). The
-- dungeon rule's QuestieDB reads are a second job, bounded per frame (D15).
--
-- SECRET-CAPABLE WIDGET READS go through ClientRead (README rule 10): IsMouseOver,
-- GetStringHeight, GetStringWidth and UIParent's width, each with a withheld branch. Whether the
-- list is shown, and its scroll offset, are our own state and are never read back.

local ADDON_NAME, ns = ...

local FEATURE_ID = "questList"

local format, lower, gsub, match = string.format, string.lower, string.gsub, string.match
local floor, ceil, max, min = math.floor, math.ceil, math.max, math.min
local type, pairs, ipairs, tostring, next, sort, concat = type, pairs, ipairs, tostring, next, table.sort, table.concat

local ClientRead = ns.ClientRead
local PLAIN, ABSENT = ClientRead.PLAIN, ClientRead.ABSENT
local WorkQueue = ns.WorkQueue
local STEP = WorkQueue.STEP
local Bridge = ns.QuestieDBBridge
local QuestOrigin = ns.QuestOrigin
local COLOURS = ns.QUEST_LIST_COLOURS

local QUEST_STATE = { ACTIVE = "Active", COMPLETE = "Complete", AUTO_COMPLETE = "AutoComplete", FAILED = "Failed" }
local PLACE = { OUTSIDE = "Outside", INSTANCE = "Instance" }
local FOCUS = { OFF = "Off", OUTSIDE = "Outside", HEADER_ONLY = "HeaderOnly", DECIDING = "Deciding", DECIDED = "Decided" }
local VERDICT = { INSIDE = "Inside", OUTSIDE = "Outside", UNKNOWN = "Unknown", PENDING = "Pending" }
local REASON = {
    HEADER = "Header", ZONE_OR_SORT = "ZoneOrSort", ZONE = "Zone", CREATURE = "Creature", OBJECT = "Object",
    FINISHER = "Finisher", DROP = "Drop", NOT_ANSWERED = "NotAnswered", CAPPED = "Capped",
}
local TARGET = { NPC = "Npc", OBJECT = "Object", ITEM = "Item" }
local SIDE = { LEFT = "Left", RIGHT = "Right" }
local ASPECT = { HEIGHT = "Height", WIDTH = "Width" }
local COLOUR_SOURCE = { CLIENT = "client", FALLBACK = "fallback", NONE = "none" }

local COUNTER_NAMES = {
    "rebuilds", "rebuildsCoalesced", "logUnreadable", "entriesUnreadable", "entriesSkipped", "titleMissing",
    "levelColourFallback", "levelColourUnread", "tagUnread", "objectivesUnreadable", "rowsCapped", "linesCapped",
    "collapsedSeen", "instanceUnread", "membershipJobs", "membershipReads", "membershipCapped", "membershipUnknown",
    "focusHeaderOnly", "hoverShown", "hoverUnread", "measureUnread", "fontRefused", "queueRefused",
}

-- Placement of things inside a row, and the gap between a count and its words.
local OBJECTIVE_INDENT = 8
local COUNT_GAP = 6
local THUMB_WIDTH = 2
local THUMB_ROOM = 4
local THUMB_MINIMUM = 12
local TOOLTIP_PADDING = 8
local TOOLTIP_GAP = 8
local EDGE = 1

local DEFAULTS = {
    sortByLevel = true, showLevel = true, levelColours = true, showTags = true, markNewQuests = true,
    questTextHover = true, dungeonOnly = true, showBars = true,
    barHeight = 2, barColour = "74ff78", barEmptyOpacity = 0.09, backgroundOpacity = 0,
    headerLine = true, headerGradient = true, textSize = 12, outline = true,
    width = 288, maximumHeight = 560, offsetX = -30, offsetY = -260, padding = 8, questSpacing = 12,
}

local BOOLEAN_KEYS = {
    "sortByLevel", "showLevel", "levelColours", "showTags", "markNewQuests", "questTextHover", "dungeonOnly",
    "showBars", "headerLine", "headerGradient", "outline",
}
local NUMBER_KEYS = {
    "barHeight", "barEmptyOpacity", "backgroundOpacity", "textSize", "width", "maximumHeight", "offsetX", "offsetY",
    "padding", "questSpacing",
}

local state = {
    enabled = false,
    -- Bumped on enable and disable: a step or tick from before does nothing.
    generation = 0,
    counters = {},
    settings = {},
    ui = nil,
    tip = nil,
    -- The last read of the log (section 4.1): { entries, inLog, capacity, collapsedUnseen }.
    snapshot = nil,
    place = { kind = PLACE.OUTSIDE },
    -- One instance's visit (section 5.1): { place, areas, verdicts, progress }.
    visit = nil,
    rebuildJob = nil,
    membershipJob = nil,
    countdown = nil,
    hoverPoll = nil,
    hoverKey = nil,
    previewing = false,
    registered = false,
    shown = false,
    scrollOffset = 0,
    contentHeight = 0,
    viewHeight = 0,
    -- What the rows show now: the entries, and each row's extent in the scroll child.
    drawn = {},
    drawnCount = 0,
    extents = {},
    focusNote = nil,
    font = { path = ns.QUEST_LIST_FALLBACK_FONT, flags = "OUTLINE" },
}

for key, value in pairs(DEFAULTS) do
    state.settings[key] = value
end

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

local function clientString(name, fallback)
    local kind, value = ClientRead.Classify(_G[name], "string")
    if kind == PLAIN and value ~= "" then
        return value
    end
    return fallback
end

local function hexColour(hex)
    if type(hex) ~= "string" or not match(hex, "^%x%x%x%x%x%x$") then
        hex = DEFAULTS.barColour
    end
    return tonumber(hex:sub(1, 2), 16) / 255, tonumber(hex:sub(3, 4), 16) / 255, tonumber(hex:sub(5, 6), 16) / 255
end

local function colourCode(colour)
    return format("|cff%02x%02x%02x", floor(colour[1] * 255 + 0.5), floor(colour[2] * 255 + 0.5),
        floor(colour[3] * 255 + 0.5))
end

-- Reading the log (section 4) ------------------------------------------------------------------

local function flagTrue(info, field)
    local kind, value = ClientRead.Field(info, field, "boolean")
    return kind == PLAIN and value == true
end

-- The colour of a quest's level, as Camelot's own quest log picks it (premises 166, 167).
-- Returns the colour or nil, and where it came from.
local function colourOf(colour)
    local rKind, r = ClientRead.Field(colour, "r", "number")
    local gKind, g = ClientRead.Field(colour, "g", "number")
    local bKind, b = ClientRead.Field(colour, "b", "number")
    if rKind == PLAIN and gKind == PLAIN and bKind == PLAIN then
        return { r, g, b }
    end
    return nil
end

local function readLevelColour(questId, level)
    local playerInfo = _G.C_PlayerInfo
    local difficultyKind, difficulty = ClientRead.Call(playerInfo and playerInfo.GetContentDifficultyQuestForPlayer,
        "number", questId)
    if difficultyKind == PLAIN then
        local kind, colour = ClientRead.Call(_G.GetDifficultyColor, "table", difficulty)
        local read = kind == PLAIN and colourOf(colour)
        if read then
            return read, COLOUR_SOURCE.CLIENT
        end
    end
    if level then
        local kind, colour = ClientRead.Call(_G.GetQuestDifficultyColor, "table", level)
        local read = kind == PLAIN and colourOf(colour)
        if read then
            bump("levelColourFallback")
            return read, COLOUR_SOURCE.FALLBACK
        end
    end
    bump("levelColourUnread")
    return nil, COLOUR_SOURCE.NONE
end

-- A tag's name. Nothing (the return is Nilable) is no tag; only a withheld read or a tag that
-- is not a plain string counts as unread (audit finding 2).
local function readTag(api, questId)
    local kind, info = ClientRead.Call(api.GetQuestTagInfo, "table", questId)
    if kind == ABSENT then
        return nil
    end
    if kind ~= PLAIN then
        bump("tagUnread")
        return nil
    end
    local nameKind, name = ClientRead.Field(info, "tagName", "string")
    if nameKind == PLAIN then
        return name ~= "" and name or nil
    end
    bump("tagUnread")
    return nil
end

-- Splits an objective's text into its words and its count (section 4.3).
local function splitObjective(text, row)
    local words, count = match(text, "^(.-):%s*(%d+%s*/%s*%d+)%s*$")
    if not words then
        count, words = match(text, "^%s*(%d+%s*/%s*%d+)%s+(.+)$")
    end
    if not words then
        words, count = text, nil
    end
    if row.percent then
        count = format("%d%%", floor(row.percent + 0.5))
    elseif row.required and row.required > 1 and row.fulfilled then
        count = format("%d/%d", row.fulfilled, row.required)
    end
    return {
        words = words, count = count, fulfilled = row.fulfilled, required = row.required, percent = row.percent,
        finished = row.finished,
    }
end

-- A quest's objectives (section 4.3). Returns the lines, and whether the list was unread:
-- nothing (MayReturnNothing) is an empty list, so the short text shows (audit finding 3).
local function readObjectives(api, questId)
    local kind, objectives = ClientRead.Call(api.GetQuestObjectives, "table", questId)
    if kind == ABSENT then
        return {}, false
    end
    if kind ~= PLAIN then
        bump("objectivesUnreadable")
        return {}, true
    end
    local lines = {}
    for index = 1, #objectives do
        if #lines >= ns.QUEST_LIST_LINES_PER_QUEST then
            bump("linesCapped")
            break
        end
        local row = objectives[index]
        local textKind, text = ClientRead.Field(row, "text", "string")
        local typeKind, objectiveType = ClientRead.Field(row, "type", "string")
        local finishedKind, finished = ClientRead.Field(row, "finished", "boolean")
        if textKind == PLAIN and typeKind == PLAIN and finishedKind == PLAIN then
            local read = { finished = finished }
            local fulfilledKind, fulfilled = ClientRead.Field(row, "numFulfilled", "number")
            local requiredKind, required = ClientRead.Field(row, "numRequired", "number")
            if fulfilledKind == PLAIN and requiredKind == PLAIN then
                read.fulfilled, read.required = fulfilled, required
            end
            if objectiveType == "progressbar" then
                local percentKind, percent = ClientRead.Call(_G.GetQuestProgressBarPercent, "number", questId)
                if percentKind == PLAIN then
                    read.percent = percent
                end
            end
            lines[#lines + 1] = splitObjective(text, read)
        end
    end
    return lines, false
end

-- One quest, read field by field (section 4.2). Quest data is never requested.
local function readEntry(api, info, logIndex, header, questId, now)
    local entry = { questId = questId, logIndex = logIndex, header = header }

    local titleKind, title = ClientRead.Field(info, "title", "string")
    if titleKind ~= PLAIN or title == "" then
        bump("titleMissing")
        local byIdKind, byId = ClientRead.Call(api.GetTitleForQuestID, "string", questId)
        title = (byIdKind == PLAIN and byId ~= "") and byId or format("Quest %d", questId)
    end
    entry.title = title

    local levelKind, level = ClientRead.Call(api.GetQuestDifficultyLevel, "number", questId)
    if levelKind ~= PLAIN or level <= 0 then
        levelKind, level = ClientRead.Field(info, "difficultyLevel", "number")
        if levelKind ~= PLAIN or level <= 0 then
            levelKind, level = ClientRead.Field(info, "level", "number")
        end
    end
    entry.level = (levelKind == PLAIN and level > 0) and floor(level) or nil

    local eliteKind, elite = ClientRead.Call(api.IsEliteQuest, "boolean", questId)
    entry.elite = eliteKind == PLAIN and elite == true
    entry.levelColour, entry.levelColourSource = readLevelColour(questId, entry.level)
    entry.tag = readTag(api, questId)
    entry.newInForever = QuestOrigin.IsNewInForever(questId)

    local failedKind, failed = ClientRead.Call(api.IsFailed, "boolean", questId)
    local completeKind, complete = ClientRead.Call(api.IsComplete, "boolean", questId)
    if failedKind == PLAIN and failed == true then
        entry.state = QUEST_STATE.FAILED
    elseif completeKind == PLAIN and complete == true then
        entry.state = flagTrue(info, "isAutoComplete") and QUEST_STATE.AUTO_COMPLETE or QUEST_STATE.COMPLETE
    else
        entry.state = QUEST_STATE.ACTIVE
    end

    entry.objectives, entry.objectivesUnread = readObjectives(api, questId)

    if entry.state == QUEST_STATE.COMPLETE then
        local textKind, text = ClientRead.Call(_G.GetQuestLogCompletionText, "string", logIndex)
        if textKind == PLAIN and text ~= "" then
            entry.turnIn = text
        else
            local waypointKind, waypoint = ClientRead.Call(api.GetNextWaypointText, "string", questId)
            if waypointKind == PLAIN and waypoint ~= "" then
                entry.turnIn = waypoint
            end
        end
    end

    if entry.state ~= QUEST_STATE.FAILED then
        local timeKind, total, elapsed = ClientRead.CallMany(api.GetTimeAllowed, 2, "number", questId)
        if timeKind == PLAIN and total > 0 and elapsed < total then
            entry.deadline = now + total - elapsed
        end
    end

    if entry.state == QUEST_STATE.ACTIVE then
        local needKind, need = ClientRead.Call(api.GetRequiredMoney, "number", questId)
        if needKind == PLAIN and need > 0 then
            local haveKind, have = ClientRead.Call(_G.GetMoney, "number")
            if haveKind == PLAIN and need > have then
                entry.money = { have = have, need = need }
            end
        end
        if not entry.objectivesUnread and #entry.objectives == 0 then
            local overviewKind, overview = ClientRead.CallNth(_G.GetQuestLogQuestText, 2, "string", logIndex)
            if overviewKind == PLAIN and overview ~= "" then
                entry.overview = overview
            end
        end
    end
    return entry
end

-- The log's capacity: the constant when it reads plain, else the client's answer, else none.
local function readCapacity(api)
    local constantsKind, constants = ClientRead.Classify(_G.Constants, "table")
    if constantsKind == PLAIN then
        local logKind, logConstants = ClientRead.Field(constants, "QuestLogConsts", "table")
        if logKind == PLAIN then
            local kind, capacity = ClientRead.Field(logConstants, "MAXIMUM_NUM_QUESTS_LOG_CAN_ACCEPT", "number")
            if kind == PLAIN and capacity > 0 then
                return capacity
            end
        end
    end
    local kind, capacity = ClientRead.Call(api.GetMaxNumQuestsCanAccept, "number")
    if kind == PLAIN and capacity > 0 then
        return capacity
    end
    return nil
end

-- Every quest the log enumerates, in log order (section 4.1). Nil when the count does not read:
-- the caller keeps its last snapshot.
local function readLog(now)
    local api = _G.C_QuestLog
    local countKind, entriesShown, inLog = ClientRead.CallMany(api and api.GetNumQuestLogEntries, 2, "number")
    if countKind ~= PLAIN then
        bump("logUnreadable")
        return nil
    end
    local entries, seen, header = {}, 0, nil
    local last = min(entriesShown, ns.QUEST_LOG_INDEX_MAXIMUM)
    for index = 1, last do
        local infoKind, info = ClientRead.Call(api.GetInfo, "table", index)
        if infoKind ~= PLAIN then
            seen = seen + 1
            bump("entriesUnreadable")
        elseif flagTrue(info, "isHeader") then
            local titleKind, title = ClientRead.Field(info, "title", "string")
            header = titleKind == PLAIN and title or nil
        else
            seen = seen + 1
            if flagTrue(info, "isHidden") or flagTrue(info, "isTask") or flagTrue(info, "isBounty") then
                bump("entriesSkipped")
            else
                local idKind, questId = ClientRead.Field(info, "questID", "number")
                if idKind ~= PLAIN or questId <= 0 then
                    bump("entriesUnreadable")
                elseif #entries >= ns.QUEST_LIST_ROW_CAPACITY then
                    bump("rowsCapped")
                else
                    entries[#entries + 1] = readEntry(api, info, index, header, questId, now)
                end
            end
        end
    end
    local collapsedUnseen = max(0, inLog - seen)
    if collapsedUnseen > 0 then
        bump("collapsedSeen")
    end
    return { entries = entries, inLog = inLog, capacity = readCapacity(api), collapsedUnseen = collapsedUnseen }
end

-- Ascending level; an entry without one after every entry with one; ties in log order. Pure.
local function orderEntries(entries, sortByLevel)
    local ordered = {}
    for index = 1, #entries do
        ordered[index] = entries[index]
    end
    if not sortByLevel then
        return ordered
    end
    sort(ordered, function(first, second)
        if first.level ~= second.level then
            if first.level == nil or second.level == nil then
                return second.level == nil
            end
            return first.level < second.level
        end
        return first.logIndex < second.logIndex
    end)
    return ordered
end

-- Where the player is (section 5.1).
local INSTANCE_SELECTION = { 1, "string", 2, "string", 8, "number" }

local function readInstance()
    local kind, name, instanceType, instanceId = ClientRead.CallSelected(_G.GetInstanceInfo, INSTANCE_SELECTION)
    if kind ~= PLAIN then
        bump("instanceUnread")
        return { kind = PLACE.OUTSIDE }
    end
    if instanceType ~= "party" and instanceType ~= "raid" then
        return { kind = PLACE.OUTSIDE }
    end
    return {
        kind = PLACE.INSTANCE, name = name, instanceId = instanceId,
        dungeonKind = instanceType == "raid" and "Raid" or "Dungeon",
    }
end

-- The dungeon rule (section 5) -----------------------------------------------------------------

local function verdictOf(kind, reason)
    return { kind = kind, reason = reason }
end

local function cancelMembership()
    WorkQueue.Cancel(state.membershipJob)
    state.membershipJob = nil
end

local function endVisit()
    cancelMembership()
    state.visit = nil
end

local function updatePlace()
    local place = readInstance()
    state.place = place
    if place.kind ~= PLACE.INSTANCE then
        if state.visit then
            endVisit()
        end
        return
    end
    if not state.visit or state.visit.place.instanceId ~= place.instanceId then
        endVisit()
        state.visit = { place = place, areas = nil, verdicts = {}, progress = {} }
    end
end

-- Verdicts and progress of quests that left the log are dropped (section 5.4).
local function pruneVisit()
    local visit, snapshot = state.visit, state.snapshot
    if not visit or not snapshot then
        return
    end
    local present = {}
    for index = 1, #snapshot.entries do
        present[snapshot.entries[index].questId] = true
    end
    for questId in pairs(visit.verdicts) do
        if not present[questId] then
            visit.verdicts[questId] = nil
        end
    end
    for questId in pairs(visit.progress) do
        if not present[questId] then
            visit.progress[questId] = nil
        end
    end
end

local function areasListed(visit)
    local areas = visit and visit.areas
    return areas ~= nil and areas.kind == Bridge.AREAS.LISTED and next(areas.set) ~= nil
end

-- The instance's areas, read once per visit, when the focus first needs them.
local function ensureAreas(visit)
    if visit.areas then
        return visit.areas
    end
    visit.areas = Bridge.InstanceAreas(visit.place.instanceId)
    if not areasListed(visit) then
        bump("focusHeaderOnly")
        local reason = visit.areas.kind == Bridge.AREAS.UNAVAILABLE and tostring(visit.areas.reason)
            or "QuestieDB does not list this instance"
        ns.Log.Once("questlist:headeronly", format(
            "in a dungeon the quest list matches quests by their quest log header alone: %s",
            ns.EscapeGuard.Neutralize(reason)))
    end
    return visit.areas
end

local function anyPending(visit)
    local entries = state.snapshot and state.snapshot.entries or ns.EMPTY_LIST
    for index = 1, #entries do
        local verdict = visit.verdicts[entries[index].questId]
        if verdict and verdict.kind == VERDICT.PENDING then
            return true
        end
    end
    return false
end

local function conclude(visit, questId, progress)
    local verdict
    if progress.unanswered then
        bump("membershipUnknown")
        verdict = verdictOf(VERDICT.UNKNOWN, REASON.NOT_ANSWERED)
    elseif progress.capped then
        bump("membershipCapped")
        verdict = verdictOf(VERDICT.UNKNOWN, REASON.CAPPED)
    else
        verdict = verdictOf(VERDICT.OUTSIDE, nil)
    end
    visit.verdicts[questId] = verdict
    visit.progress[questId] = nil
end

local function inside(visit, questId, reason)
    visit.verdicts[questId] = verdictOf(VERDICT.INSIDE, reason)
    visit.progress[questId] = nil
end

local function anyInSet(areas, set)
    for index = 1, #areas do
        if set[areas[index]] then
            return true
        end
    end
    return false
end

-- A quest's first read: its places. Returns its progress, or nil when they decided it.
local function beginProgress(visit, questId)
    bump("membershipReads")
    local places = Bridge.QuestPlaces(questId)
    local set = visit.areas.set
    if places.zoneOrSort and set[places.zoneOrSort] then
        inside(visit, questId, REASON.ZONE_OR_SORT)
        return nil
    end
    if anyInSet(places.zones, set) then
        inside(visit, questId, REASON.ZONE)
        return nil
    end
    local targets = {}
    local function add(list, kind, reason)
        for index = 1, #list do
            targets[#targets + 1] = { kind = kind, id = list[index], reason = reason }
        end
    end
    add(places.creatures, TARGET.NPC, REASON.CREATURE)
    add(places.objects, TARGET.OBJECT, REASON.OBJECT)
    add(places.finisherNpcs, TARGET.NPC, REASON.FINISHER)
    add(places.finisherObjects, TARGET.OBJECT, REASON.FINISHER)
    add(places.items, TARGET.ITEM, nil)
    local progress = {
        targets = targets, cursor = 1, calls = 1, unanswered = not places.answered, capped = places.capped == true,
    }
    visit.progress[questId] = progress
    return progress
end

-- Works on one Pending quest within budget bridge calls. Returns the calls left.
local function decideSome(visit, questId, budget)
    local progress = visit.progress[questId]
    if not progress then
        budget = budget - 1
        progress = beginProgress(visit, questId)
        if not progress then
            return budget
        end
    end
    local set = visit.areas.set
    while budget > 0 do
        if progress.cursor > #progress.targets then
            conclude(visit, questId, progress)
            return budget
        end
        if progress.calls >= ns.QUEST_TARGETS_PER_QUEST_MAXIMUM then
            progress.capped = true
            conclude(visit, questId, progress)
            return budget
        end
        local target = progress.targets[progress.cursor]
        progress.cursor = progress.cursor + 1
        progress.calls = progress.calls + 1
        budget = budget - 1
        bump("membershipReads")
        if target.kind == TARGET.ITEM then
            local sources = Bridge.ItemSources(target.id)
            progress.unanswered = progress.unanswered or not sources.answered
            progress.capped = progress.capped or sources.capped
            local room = ns.QUEST_TARGETS_PER_QUEST_MAXIMUM - #progress.targets
            for _, pair in ipairs({ { sources.npcs, TARGET.NPC }, { sources.objects, TARGET.OBJECT } }) do
                local ids = pair[1]
                for index = 1, #ids do
                    if room <= 0 then
                        progress.capped = true
                        break
                    end
                    progress.targets[#progress.targets + 1] = { kind = pair[2], id = ids[index], reason = REASON.DROP }
                    room = room - 1
                end
            end
        else
            local areas = target.kind == TARGET.NPC and Bridge.NpcAreas(target.id) or Bridge.ObjectAreas(target.id)
            progress.unanswered = progress.unanswered or not areas.answered
            progress.capped = progress.capped or areas.capped
            if anyInSet(areas.areas, set) then
                inside(visit, questId, target.reason)
                return budget
            end
        end
    end
    return budget
end

local draw

-- One step of a visit's membership job (section 5.4). It works on the snapshot live when it
-- runs, by quest id, and never resumes by position.
local function membershipStep(visit, generation)
    if visit ~= state.visit or generation ~= state.generation or not state.enabled
        or not state.settings.dungeonOnly or not areasListed(visit) then
        return STEP.ABANDON, "Stale"
    end
    local budget = ns.QUEST_LIST_MEMBERSHIP_READS_PER_STEP
    local entries = state.snapshot and state.snapshot.entries or ns.EMPTY_LIST
    for index = 1, #entries do
        if budget <= 0 then
            break
        end
        local questId = entries[index].questId
        local verdict = visit.verdicts[questId]
        if verdict and verdict.kind == VERDICT.PENDING then
            budget = decideSome(visit, questId, budget)
        end
    end
    if anyPending(visit) then
        return STEP.CONTINUE
    end
    state.membershipJob = nil
    draw()
    return STEP.DONE
end

local function startMembership()
    if WorkQueue.IsLive(state.membershipJob) then
        return
    end
    local visit, generation = state.visit, state.generation
    local job, refusal = WorkQueue.Start(FEATURE_ID, "quest membership", function()
        return membershipStep(visit, generation)
    end)
    if not job then
        bump("queueRefused")
        ns.Log.Once("questlist:queue:membership", format(
            "the quest list could not look up this instance's quests yet (%s); it tries again at the next update",
            tostring(refusal)))
        return
    end
    bump("membershipJobs")
    state.membershipJob = job
end

-- Gives every quest without a verdict one: the header rule at once, Pending for the job.
local function evaluateFocus()
    local visit, snapshot = state.visit, state.snapshot
    if not state.settings.dungeonOnly or not visit or not snapshot then
        return
    end
    ensureAreas(visit)
    local listed = areasListed(visit)
    local name = lower(visit.place.name or "")
    for index = 1, #snapshot.entries do
        local entry = snapshot.entries[index]
        if visit.verdicts[entry.questId] == nil then
            if entry.header and lower(entry.header) == name then
                visit.verdicts[entry.questId] = verdictOf(VERDICT.INSIDE, REASON.HEADER)
            elseif listed then
                visit.verdicts[entry.questId] = verdictOf(VERDICT.PENDING, nil)
            end
        end
    end
    if listed and anyPending(visit) then
        startMembership()
    end
end

-- The focus, derived at each draw (section 5.5).
local function focusOf(entries)
    if not state.settings.dungeonOnly then
        return FOCUS.OFF
    end
    local visit = state.visit
    if not visit then
        return FOCUS.OUTSIDE
    end
    if not areasListed(visit) then
        return FOCUS.HEADER_ONLY
    end
    for index = 1, #entries do
        local verdict = visit.verdicts[entries[index].questId]
        if not verdict or verdict.kind == VERDICT.PENDING then
            return FOCUS.DECIDING
        end
    end
    return FOCUS.DECIDED
end

-- What the list shows, and the line above it.
local function focusFilter(entries)
    local focus = focusOf(entries)
    if focus == FOCUS.OFF or focus == FOCUS.OUTSIDE then
        return entries, nil, focus
    end
    local visit = state.visit
    local name = visit.place.name or "this instance"
    if focus == FOCUS.DECIDING then
        return entries, format("Finding %s's quests...", name), focus
    end
    local members = {}
    for index = 1, #entries do
        local verdict = visit.verdicts[entries[index].questId]
        if verdict and (verdict.kind == VERDICT.INSIDE or verdict.kind == VERDICT.UNKNOWN) then
            members[#members + 1] = entries[index]
        end
    end
    if #members == 0 then
        return entries, format("No quests for %s: showing all", name), focus
    end
    return members, format("%s: %d of %d quests", name, #members, #entries), focus
end

-- Lines (section 4.3) --------------------------------------------------------------------------

-- Rounded up, as a countdown reads: 64.98 seconds left is "1:05" until a whole second has gone.
-- The hundredth absorbs the float error of a deadline less the clock it was made from.
local function clockText(seconds)
    seconds = max(0, ceil(seconds - 0.01))
    local hours, minutes = floor(seconds / 3600), floor((seconds % 3600) / 60)
    if hours > 0 then
        return format("%d:%02d:%02d", hours, minutes, seconds % 60)
    end
    return format("%d:%02d", minutes, seconds % 60)
end

local function timeLine(deadline, now)
    local remaining = max(0, deadline - now)
    return {
        text = "Time left " .. clockText(remaining),
        colour = remaining < ns.QUEST_LIST_TIME_WARNING_SECONDS and COLOURS.failed or COLOURS.objective,
        isTime = true,
    }
end

-- The lines under a quest's title: time left first, then the tracker's order.
local function linesFor(entry, now)
    local lines = {}
    if entry.deadline then
        lines[#lines + 1] = timeLine(entry.deadline, now)
    end
    if entry.state == QUEST_STATE.AUTO_COMPLETE then
        lines[#lines + 1] = { text = clientString("QUEST_WATCH_QUEST_COMPLETE", "Quest complete"), colour = COLOURS.turnIn }
    elseif entry.state == QUEST_STATE.COMPLETE then
        lines[#lines + 1] = {
            text = entry.turnIn or clientString("QUEST_WATCH_QUEST_READY", "Ready for turn-in"), colour = COLOURS.turnIn,
        }
    elseif entry.state == QUEST_STATE.FAILED then
        lines[#lines + 1] = { text = clientString("FAILED", "Failed"), colour = COLOURS.failed }
    else
        for index = 1, #entry.objectives do
            local objective = entry.objectives[index]
            local fill
            if state.settings.showBars and not objective.finished then
                if objective.percent then
                    fill = max(0, min(1, objective.percent / 100))
                elseif objective.required and objective.required > 1 and objective.fulfilled then
                    fill = max(0, min(1, objective.fulfilled / objective.required))
                end
            end
            lines[#lines + 1] = {
                text = objective.words, count = objective.count, barFill = fill,
                colour = objective.finished and COLOURS.finished or COLOURS.objective,
            }
        end
        if entry.money then
            lines[#lines + 1] = {
                text = ns.Money.CoinText(entry.money.have) .. " / " .. ns.Money.CoinText(entry.money.need),
                colour = COLOURS.objective,
            }
        end
        if entry.overview then
            lines[#lines + 1] = { text = entry.overview, colour = COLOURS.objective }
        end
    end
    while #lines > ns.QUEST_LIST_LINES_PER_QUEST do
        lines[#lines] = nil
    end
    return lines
end

-- The title line: "[34+] " in the level colour, the title, then the mark (section 6.2).
local function titleText(entry)
    local settings = state.settings
    local parts = {}
    if settings.showLevel and entry.level then
        local colour = settings.levelColours and entry.levelColour or COLOURS.title
        parts[#parts + 1] = format("%s[%d%s]|r ", colourCode(colour), entry.level, entry.elite and "+" or "")
    end
    parts[#parts + 1] = entry.title
    if settings.markNewQuests and entry.newInForever then
        parts[#parts + 1] = " " .. QuestOrigin.Mark(settings.textSize)
    end
    return concat(parts)
end

-- Frames (section 6.1) -------------------------------------------------------------------------

local function textureColour(texture, r, g, b, a)
    if texture.SetColorTexture then
        texture:SetColorTexture(r, g, b, a or 1)
    else
        texture:SetTexture(r, g, b, a or 1)
    end
end

-- The font: STANDARD_TEXT_FONT when it reads plain (premise 174), else the fallback path.
local function readFont()
    state.font.path = clientString("STANDARD_TEXT_FONT", ns.QUEST_LIST_FALLBACK_FONT)
    state.font.flags = state.settings.outline and "OUTLINE" or ""
end

-- A refused SetFont tries the fallback path, then GameFontHighlightSmall's object.
local function applyFont(fontString, size)
    size = max(8, size)
    local key = state.font.path .. "|" .. size .. "|" .. state.font.flags
    if fontString.questListFont == key then
        return
    end
    local ok, accepted = pcall(fontString.SetFont, fontString, state.font.path, size, state.font.flags)
    if not ok or accepted == false then
        bump("fontRefused")
        ok, accepted = pcall(fontString.SetFont, fontString, ns.QUEST_LIST_FALLBACK_FONT, size, state.font.flags)
        if not ok or accepted == false then
            local fontObject = _G.GameFontHighlightSmall
            if fontObject then
                pcall(fontString.SetFontObject, fontString, fontObject)
            end
        end
    end
    fontString.questListFont = key
end

-- From a font template, as every other feature's are (GUILD-LABEL-FONT-TEMPLATE): a font string
-- with no font raises "Font not set" on SetText, and a line laid out empty, or a tooltip with no
-- text, is never given ours (in-game check 1, 2026-12-10). applyFont sets ours over it.
local function newText(parent, layer)
    local text = parent:CreateFontString(nil, layer or "OVERLAY", "GameFontHighlightSmall")
    text:SetJustifyH("LEFT")
    text:SetJustifyV("TOP")
    text:SetWordWrap(true)
    return text
end

-- How tall a FontString's text is, or how wide, through ClientRead; an estimate when withheld.
local function measure(fontString, aspect, text, size, width, maxLines)
    local kind, value
    if aspect == ASPECT.HEIGHT then
        kind, value = ClientRead.Call(fontString.GetStringHeight, "number", fontString)
    else
        kind, value = ClientRead.Call(fontString.GetStringWidth, "number", fontString)
    end
    -- A zero for text that is not empty is no measure either: rows laid out on it would overlap.
    if kind == PLAIN and (value > 0 or (text or "") == "") then
        return value
    end
    bump("measureUnread")
    local visible = gsub(gsub(gsub(text or "", "|T.-|t", "WW"), "|c%x%x%x%x%x%x%x%x", ""), "|r", "")
    local glyph = size * ns.QUEST_LIST_GLYPH_RATIO
    if aspect == ASPECT.WIDTH then
        return ceil(#visible * glyph)
    end
    local perLine = max(1, floor((width or 1) / glyph))
    local lines = min(maxLines or 1, max(1, ceil(#visible / perLine)))
    return lines * (size + 2)
end

local function newRow(index)
    local ui = state.ui
    local frame = CreateFrame("Frame", nil, ui.child)
    local row = { frame = frame, lines = {}, index = index }
    row.title = newText(frame)
    row.title:SetPoint("TOPLEFT", frame, "TOPLEFT", 0, 0)
    pcall(row.title.SetMaxLines, row.title, ns.QUEST_LIST_TITLE_LINES)
    row.tagText = newText(frame)
    row.tagText:SetWordWrap(false)
    row.tagEdges = {}
    for side = 1, 4 do
        row.tagEdges[side] = frame:CreateTexture(nil, "ARTWORK")
    end
    frame:Hide()
    return row
end

local function newLine(row)
    local frame = row.frame
    local line = {
        words = newText(frame),
        count = newText(frame),
        barEmpty = frame:CreateTexture(nil, "ARTWORK"),
        barFill = frame:CreateTexture(nil, "OVERLAY"),
    }
    pcall(line.words.SetMaxLines, line.words, ns.QUEST_LIST_OBJECTIVE_LINES)
    line.count:SetJustifyH("RIGHT")
    line.count:SetWordWrap(false)
    return line
end

local onWheel

-- Built once, at the first enable, and reused (section 6.1).
local function ensureFrames()
    if state.ui then
        return
    end
    local list = CreateFrame("Frame", "PersonalAddonQuestList", _G.UIParent)
    list:SetFrameStrata(ns.QUEST_LIST_STRATA)
    list:SetClampedToScreen(true)
    list:Hide()

    local ui = { list = list, rows = {} }
    ui.background = list:CreateTexture(nil, "BACKGROUND", nil, 0)
    ui.background:SetAllPoints(list)
    ui.gradient = list:CreateTexture(nil, "BACKGROUND", nil, 1)
    ui.headerLine = list:CreateTexture(nil, "ARTWORK")
    ui.headerTitle = newText(list)
    ui.headerTitle:SetWordWrap(false)
    ui.headerCount = newText(list)
    ui.headerCount:SetWordWrap(false)
    ui.notes = { newText(list), newText(list) }
    for index = 1, #ui.notes do
        pcall(ui.notes[index].SetMaxLines, ui.notes[index], 2)
    end
    ui.thumb = list:CreateTexture(nil, "OVERLAY")

    local scroll = CreateFrame("ScrollFrame", nil, list)
    local child = CreateFrame("Frame", nil, scroll)
    scroll:SetScrollChild(child)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(_, delta)
        local ok, err = ns.Isolation.Call(onWheel, delta)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised scrolling the quest list", err)
        end
    end)
    ui.scroll, ui.child = scroll, child
    state.ui = ui
end

-- The hover's tooltip: our own panel, never GameTooltip (D17; audit finding 10).
local function ensureTooltip()
    if state.tip then
        return state.tip
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonQuestListTip",
        width = ns.QUEST_LIST_TOOLTIP_WIDTH,
        height = ns.QUEST_LIST_TOOLTIP_HEIGHT,
        alpha = ns.QUEST_LIST_TOOLTIP_ALPHA,
        strata = ns.QUEST_LIST_TOOLTIP_STRATA,
        ownerKey = "questList",
        ownerLabel = "the quest list's tooltip",
    })
    local frame = chrome.frame
    if frame.borderFrame then
        frame.borderFrame:EnableMouse(false)
    end
    frame:SetClampedToScreen(true)
    local tip = { chrome = chrome, frame = frame }
    tip.title = newText(frame)
    tip.title:SetPoint("TOPLEFT", frame, "TOPLEFT", TOOLTIP_PADDING, -TOOLTIP_PADDING)
    tip.title:SetWidth(ns.QUEST_LIST_TOOLTIP_WIDTH - 2 * TOOLTIP_PADDING)
    tip.text = newText(frame)
    tip.text:SetWidth(ns.QUEST_LIST_TOOLTIP_WIDTH - 2 * TOOLTIP_PADDING)
    pcall(tip.text.SetMaxLines, tip.text, ns.QUEST_LIST_TOOLTIP_LINES)
    state.tip = tip
    return tip
end

local function hideTooltip()
    state.hoverKey = nil
    if state.tip then
        state.tip.frame:Hide()
    end
end

local function hideList()
    hideTooltip()
    state.shown = false
    state.drawn, state.drawnCount, state.extents = {}, 0, {}
    if state.ui then
        state.ui.list:Hide()
    end
end

-- Layout (section 6.2) -------------------------------------------------------------------------

local function placeList()
    local list = state.ui.list
    list:ClearAllPoints()
    list:SetPoint("TOPRIGHT", _G.UIParent, "TOPRIGHT", state.settings.offsetX, state.settings.offsetY)
end

local function placeThumb()
    local ui, settings = state.ui, state.settings
    local scrollable = state.contentHeight - state.viewHeight
    if scrollable <= 0 or state.viewHeight <= 0 then
        ui.thumb:Hide()
        return
    end
    local height = max(THUMB_MINIMUM, floor(state.viewHeight * state.viewHeight / state.contentHeight))
    local travel = state.viewHeight - height
    local top = ui.viewTop + floor(travel * state.scrollOffset / scrollable)
    ui.thumb:ClearAllPoints()
    ui.thumb:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", -max(1, floor(settings.padding / 2)), -top)
    ui.thumb:SetWidth(THUMB_WIDTH)
    ui.thumb:SetHeight(height)
    ui.thumb:Show()
end

local function hideLine(line)
    line.words:Hide()
    line.count:Hide()
    line.barEmpty:Hide()
    line.barFill:Hide()
end

-- One line under a title, at depth y in its row. Returns the depth after it.
local function layLine(row, line, drawLine, y, rowWidth)
    local settings = state.settings
    local size = settings.textSize
    local lineWidth = rowWidth - OBJECTIVE_INDENT
    applyFont(line.words, size)
    applyFont(line.count, size)
    local countWidth = 0
    if drawLine.count then
        line.count:SetText(drawLine.count)
        line.count:SetTextColor(drawLine.colour[1], drawLine.colour[2], drawLine.colour[3])
        line.count:ClearAllPoints()
        line.count:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", 0, -y)
        line.count:Show()
        countWidth = measure(line.count, ASPECT.WIDTH, drawLine.count, size) + COUNT_GAP
    else
        line.count:Hide()
    end
    local wordsWidth = max(1, lineWidth - countWidth)
    line.words:ClearAllPoints()
    line.words:SetPoint("TOPLEFT", row.frame, "TOPLEFT", OBJECTIVE_INDENT, -y)
    line.words:SetWidth(wordsWidth)
    line.words:SetText(drawLine.text)
    line.words:SetTextColor(drawLine.colour[1], drawLine.colour[2], drawLine.colour[3])
    line.words:Show()
    local height = measure(line.words, ASPECT.HEIGHT, drawLine.text, size, wordsWidth, ns.QUEST_LIST_OBJECTIVE_LINES)
    y = y + height
    if drawLine.barFill then
        local barTop = y + ns.QUEST_LIST_BAR_GAP
        line.barEmpty:ClearAllPoints()
        line.barEmpty:SetPoint("TOPLEFT", row.frame, "TOPLEFT", OBJECTIVE_INDENT, -barTop)
        line.barEmpty:SetWidth(lineWidth)
        line.barEmpty:SetHeight(settings.barHeight)
        textureColour(line.barEmpty, 1, 1, 1, settings.barEmptyOpacity)
        line.barEmpty:Show()
        if drawLine.barFill > 0 then
            local r, g, b = hexColour(settings.barColour)
            line.barFill:ClearAllPoints()
            line.barFill:SetPoint("TOPLEFT", row.frame, "TOPLEFT", OBJECTIVE_INDENT, -barTop)
            line.barFill:SetWidth(max(1, floor(lineWidth * drawLine.barFill)))
            line.barFill:SetHeight(settings.barHeight)
            textureColour(line.barFill, r, g, b, 1)
            line.barFill:Show()
        else
            line.barFill:Hide()
        end
        y = barTop + settings.barHeight
    else
        line.barEmpty:Hide()
        line.barFill:Hide()
    end
    line.isTime = drawLine.isTime
    return y
end

-- One quest's row. Returns its height.
local function layRow(row, entry, rowWidth, now)
    local settings = state.settings
    local size = settings.textSize
    local tagWidth = 0
    if settings.showTags and entry.tag then
        local tagSize = max(8, size - 4)
        applyFont(row.tagText, tagSize)
        row.tagText:SetText(entry.tag)
        row.tagText:SetTextColor(COLOURS.tag[1], COLOURS.tag[2], COLOURS.tag[3])
        local textWidth = measure(row.tagText, ASPECT.WIDTH, entry.tag, tagSize)
        tagWidth = ceil(textWidth) + 2 * ns.QUEST_LIST_TAG_PAD
        local tagHeight = tagSize + 2 * EDGE + 2
        row.tagText:ClearAllPoints()
        row.tagText:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", -ns.QUEST_LIST_TAG_PAD, -(EDGE + 1))
        row.tagText:Show()
        local edges = row.tagEdges
        local edge = COLOURS.tagEdge
        for side = 1, 4 do
            edges[side]:ClearAllPoints()
            textureColour(edges[side], edge[1], edge[2], edge[3], edge[4])
            edges[side]:Show()
        end
        edges[1]:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", 0, 0)
        edges[1]:SetWidth(tagWidth)
        edges[1]:SetHeight(EDGE)
        edges[2]:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", 0, -(tagHeight - EDGE))
        edges[2]:SetWidth(tagWidth)
        edges[2]:SetHeight(EDGE)
        edges[3]:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", -(tagWidth - EDGE), 0)
        edges[3]:SetWidth(EDGE)
        edges[3]:SetHeight(tagHeight)
        edges[4]:SetPoint("TOPRIGHT", row.frame, "TOPRIGHT", 0, 0)
        edges[4]:SetWidth(EDGE)
        edges[4]:SetHeight(tagHeight)
        row.tagShown = true
    else
        row.tagText:Hide()
        for side = 1, 4 do
            row.tagEdges[side]:Hide()
        end
        row.tagShown = false
    end

    local text = titleText(entry)
    local titleWidth = max(1, rowWidth - (tagWidth > 0 and tagWidth + ns.QUEST_LIST_TAG_PAD or 0))
    applyFont(row.title, size)
    row.title:SetWidth(titleWidth)
    row.title:SetText(text)
    row.title:SetTextColor(COLOURS.title[1], COLOURS.title[2], COLOURS.title[3])
    row.title:Show()
    local y = measure(row.title, ASPECT.HEIGHT, text, size, titleWidth, ns.QUEST_LIST_TITLE_LINES)
    if tagWidth > 0 then
        y = max(y, size + 2 * EDGE + 2)
    end

    local lines = linesFor(entry, now)
    for index = 1, #lines do
        local line = row.lines[index]
        if not line then
            line = newLine(row)
            row.lines[index] = line
        end
        y = layLine(row, line, lines[index], y + ns.QUEST_LIST_LINE_GAP, rowWidth)
    end
    for index = #lines + 1, #row.lines do
        hideLine(row.lines[index])
    end
    row.lineCount = #lines
    row.entry = entry
    return y
end

-- Lays the shown entries out (section 6.2). Returns the content and view heights.
local function layout(shown, notes, countText, countFull)
    local ui, settings = state.ui, state.settings
    local size, padding = settings.textSize, settings.padding
    local innerWidth = settings.width - 2 * padding
    local now = GetTime()

    ui.list:SetWidth(settings.width)
    ui.background:SetAlpha(settings.backgroundOpacity)
    textureColour(ui.background, COLOURS.background[1], COLOURS.background[2], COLOURS.background[3], 1)

    applyFont(ui.headerTitle, size)
    ui.headerTitle:ClearAllPoints()
    ui.headerTitle:SetPoint("TOPLEFT", ui.list, "TOPLEFT", padding, -(padding + floor((ns.QUEST_LIST_HEADER_HEIGHT - size) / 2)))
    ui.headerTitle:SetText("Quests")
    ui.headerTitle:SetTextColor(COLOURS.headerTitle[1], COLOURS.headerTitle[2], COLOURS.headerTitle[3])
    applyFont(ui.headerCount, max(8, size - 2))
    ui.headerCount:ClearAllPoints()
    ui.headerCount:SetPoint("BOTTOMLEFT", ui.headerTitle, "BOTTOMRIGHT", 8, 0)
    ui.headerCount:SetText(countText)
    local countColour = countFull and COLOURS.countFull or COLOURS.count
    ui.headerCount:SetTextColor(countColour[1], countColour[2], countColour[3])

    local headerBottom = padding + ns.QUEST_LIST_HEADER_HEIGHT
    ui.headerLine:ClearAllPoints()
    ui.headerLine:SetPoint("TOPLEFT", ui.list, "TOPLEFT", padding, -headerBottom)
    ui.headerLine:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", -padding, -headerBottom)
    ui.headerLine:SetHeight(1)
    textureColour(ui.headerLine, COLOURS.headerLine[1], COLOURS.headerLine[2], COLOURS.headerLine[3], COLOURS.headerLine[4])
    if settings.headerLine then ui.headerLine:Show() else ui.headerLine:Hide() end

    ui.gradient:ClearAllPoints()
    ui.gradient:SetPoint("TOPLEFT", ui.list, "TOPLEFT", 0, 0)
    ui.gradient:SetPoint("TOPRIGHT", ui.list, "TOPRIGHT", 0, 0)
    ui.gradient:SetHeight(headerBottom)
    local gradient = COLOURS.headerGradient
    textureColour(ui.gradient, 1, 1, 1, 1)
    local create = _G.CreateColor
    local graded = type(create) == "function" and pcall(ui.gradient.SetGradient, ui.gradient, "VERTICAL",
        create(gradient[1], gradient[2], gradient[3], 0), create(gradient[1], gradient[2], gradient[3], gradient[4]))
    if not graded then
        textureColour(ui.gradient, gradient[1], gradient[2], gradient[3], gradient[4] / 2)
    end
    if settings.headerGradient then ui.gradient:Show() else ui.gradient:Hide() end

    local top = headerBottom + 1 + ns.QUEST_LIST_LINE_GAP
    for index = 1, #ui.notes do
        local note, text = ui.notes[index], notes[index]
        if text then
            applyFont(note, size)
            note:ClearAllPoints()
            note:SetPoint("TOPLEFT", ui.list, "TOPLEFT", padding, -top)
            note:SetWidth(innerWidth)
            note:SetText(text)
            note:SetTextColor(COLOURS.note[1], COLOURS.note[2], COLOURS.note[3])
            note:Show()
            top = top + measure(note, ASPECT.HEIGHT, text, size, innerWidth, 2) + ns.QUEST_LIST_LINE_GAP
        else
            note:SetText("")
            note:Hide()
        end
    end

    local rowWidth = innerWidth - THUMB_ROOM
    local y = 0
    for index = 1, #shown do
        local row = ui.rows[index]
        if not row then
            row = newRow(index)
            ui.rows[index] = row
        end
        row.frame:ClearAllPoints()
        row.frame:SetPoint("TOPLEFT", ui.child, "TOPLEFT", 0, -y)
        row.frame:SetWidth(rowWidth)
        local height = layRow(row, shown[index], rowWidth, now)
        row.frame:SetHeight(max(1, height))
        row.frame:Show()
        state.extents[index] = { top = y, height = height, questId = shown[index].questId }
        y = y + height + settings.questSpacing
    end
    for index = #shown + 1, #ui.rows do
        ui.rows[index].frame:Hide()
        ui.rows[index].entry = nil
        state.extents[index] = nil
    end
    local content = #shown > 0 and (y - settings.questSpacing) or 0
    local view = max(0, min(content, settings.maximumHeight - top - padding))
    state.drawn, state.drawnCount = shown, #shown
    state.contentHeight, state.viewHeight = content, view

    ui.viewTop = top
    ui.scroll:ClearAllPoints()
    ui.scroll:SetPoint("TOPLEFT", ui.list, "TOPLEFT", padding, -top)
    ui.scroll:SetWidth(innerWidth)
    ui.scroll:SetHeight(max(1, view))
    ui.child:SetWidth(innerWidth)
    ui.child:SetHeight(max(1, content))
    ui.list:SetHeight(top + view + padding)

    state.scrollOffset = max(0, min(state.scrollOffset, content - view))
    ui.scroll:SetVerticalScroll(state.scrollOffset)
    placeThumb()
    textureColour(ui.thumb, COLOURS.thumb[1], COLOURS.thumb[2], COLOURS.thumb[3], COLOURS.thumb[4])
    return { contentHeight = content, viewHeight = view }
end

local function collapsedText(count)
    if count == 1 then
        return "1 quest under a collapsed header"
    end
    return format("%d quests under collapsed headers", count)
end

local function countText(inLog, capacity)
    if capacity then
        return format("%d / %d", inLog, capacity), inLog >= capacity
    end
    return format("%d", inLog), false
end

-- The countdown and the hover (sections 4.5, 6.5) ----------------------------------------------

local function stopTicker(field)
    local ticker = state[field]
    if ticker and ticker.Cancel then
        ticker:Cancel()
    end
    state[field] = nil
end

local function startTicker(field, seconds, tick, label)
    if state[field] then
        return
    end
    local generation = state.generation
    state[field] = C_Timer.NewTicker(seconds, function()
        if not state.enabled or generation ~= state.generation then
            return
        end
        local ok, err = ns.Isolation.Call(tick)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised " .. label, err)
        end
    end)
end

-- Rewrites the time-left lines from the deadlines; reads nothing.
local function countdownTick()
    if state.previewing or not state.shown then
        return
    end
    local now, any = GetTime(), false
    for index = 1, state.drawnCount do
        local row = state.ui.rows[index]
        local entry = row and row.entry
        if entry and entry.deadline then
            any = true
            local line = row.lines[1]
            if line and line.isTime then
                local fresh = timeLine(entry.deadline, now)
                line.words:SetText(fresh.text)
                line.words:SetTextColor(fresh.colour[1], fresh.colour[2], fresh.colour[3])
            end
        end
    end
    if not any then
        stopTicker("countdown")
    end
end

local function settleCountdown()
    local any = false
    if state.shown and not state.previewing then
        for index = 1, state.drawnCount do
            if state.drawn[index].deadline then
                any = true
                break
            end
        end
    end
    if any then
        startTicker("countdown", ns.QUEST_LIST_TIMER_SECONDS, countdownTick, "counting down the quest list")
    else
        stopTicker("countdown")
    end
end

-- Whether the mouse is over one of our frames: true, false, or nil when it did not read.
local function mouseOver(frame)
    local kind, over = ClientRead.Call(frame.IsMouseOver, "boolean", frame)
    if kind == PLAIN then
        return over
    end
    bump("hoverUnread")
    return nil
end

-- Which side of the list the tooltip goes (section 6.5).
local function tooltipSide()
    local parent = _G.UIParent
    local kind, width = ClientRead.Call(parent.GetWidth, "number", parent)
    if kind ~= PLAIN then
        bump("measureUnread")
        return SIDE.LEFT
    end
    local settings = state.settings
    if width + settings.offsetX - settings.width >= ns.QUEST_LIST_TOOLTIP_WIDTH + TOOLTIP_GAP then
        return SIDE.LEFT
    end
    return SIDE.RIGHT
end

local function showTooltip(key, row)
    local tip = ensureTooltip()
    local entry, settings = row.entry, state.settings
    local size = settings.textSize
    local innerWidth = ns.QUEST_LIST_TOOLTIP_WIDTH - 2 * TOOLTIP_PADDING
    local heading = titleText(entry)
    applyFont(tip.title, size)
    tip.title:SetText(heading)
    tip.title:SetTextColor(COLOURS.title[1], COLOURS.title[2], COLOURS.title[3])
    local height = TOOLTIP_PADDING + measure(tip.title, ASPECT.HEIGHT, heading, size, innerWidth, 2)

    local summary
    local api = _G.C_QuestLog
    local indexKind, logIndex = ClientRead.Call(api and api.GetLogIndexForQuestID, "number", entry.questId)
    if indexKind == PLAIN and logIndex > 0 then
        local textKind, text = ClientRead.CallNth(_G.GetQuestLogQuestText, 2, "string", logIndex)
        if textKind == PLAIN and text ~= "" then
            summary = text
        end
    end
    if summary then
        applyFont(tip.text, size)
        tip.text:ClearAllPoints()
        tip.text:SetPoint("TOPLEFT", tip.frame, "TOPLEFT", TOOLTIP_PADDING, -(height + ns.QUEST_LIST_LINE_GAP))
        tip.text:SetText(summary)
        tip.text:SetTextColor(COLOURS.objective[1], COLOURS.objective[2], COLOURS.objective[3])
        tip.text:Show()
        height = height + ns.QUEST_LIST_LINE_GAP
            + measure(tip.text, ASPECT.HEIGHT, summary, size, innerWidth, ns.QUEST_LIST_TOOLTIP_LINES)
    else
        tip.text:SetText("")
        tip.text:Hide()
    end
    tip.frame:SetHeight(height + TOOLTIP_PADDING)

    tip.side = tooltipSide()
    tip.frame:ClearAllPoints()
    if tip.side == SIDE.LEFT then
        tip.frame:SetPoint("TOPRIGHT", row.frame, "TOPLEFT", -(settings.padding + TOOLTIP_GAP), 0)
    else
        tip.frame:SetPoint("TOPLEFT", row.frame, "TOPRIGHT", settings.padding + THUMB_ROOM + TOOLTIP_GAP, 0)
    end
    tip.frame:Show()
    tip.questId, tip.summary = entry.questId, summary
    state.hoverKey = key
    bump("hoverShown")
end

-- One tick of the hover poll (section 6.5).
local function hoverTick()
    if not state.shown or state.previewing or not state.settings.questTextHover then
        hideTooltip()
        return
    end
    local ui = state.ui
    if mouseOver(ui.list) ~= true or mouseOver(ui.scroll) ~= true then
        hideTooltip()
        return
    end
    local top, bottom = state.scrollOffset, state.scrollOffset + state.viewHeight
    for index = 1, state.drawnCount do
        local extent = state.extents[index]
        if extent and extent.top < bottom and extent.top + extent.height > top then
            local row = ui.rows[index]
            if mouseOver(row.frame) == true then
                local key = state.hoverKey
                if key and key.row == index and key.questId == extent.questId then
                    return
                end
                showTooltip({ row = index, questId = extent.questId }, row)
                return
            end
        end
    end
    hideTooltip()
end

local function settleHover()
    if state.enabled and state.shown and not state.previewing and state.settings.questTextHover then
        startTicker("hoverPoll", ns.QUEST_LIST_HOVER_SECONDS, hoverTick, "following the mouse over the quest list")
    else
        stopTicker("hoverPoll")
        hideTooltip()
    end
end

-- Drawing ------------------------------------------------------------------------------------------

local function showList()
    placeList()
    state.ui.list:Show()
    state.shown = true
end

local function sampleEntries(now)
    return {
        {
            questId = 0, logIndex = 1, title = "A sample quest", level = 12, elite = true, tag = "Elite",
            levelColour = { 1, 0.82, 0 }, newInForever = true, state = QUEST_STATE.ACTIVE,
            objectives = { { words = "Sample creatures slain", count = "3/8", fulfilled = 3, required = 8, finished = false } },
        },
        {
            questId = 0, logIndex = 2, title = "A finished sample", level = 10, levelColour = { 0.25, 0.75, 0.25 },
            newInForever = false, state = QUEST_STATE.COMPLETE, objectives = {},
        },
        {
            questId = 0, logIndex = 3, title = "A timed sample", level = 14, levelColour = { 1, 0.5, 0.25 },
            newInForever = false, state = QUEST_STATE.ACTIVE, deadline = now + 299,
            objectives = { { words = "Escort the sample", finished = false } },
        },
    }
end

local function drawSamples()
    local now = GetTime()
    local samples = sampleEntries(now)
    showList()
    layout(samples, {}, "3 / 40", false)
    return #samples
end

-- The last snapshot, through the focus. While the preview shows its samples nothing else draws:
-- the rebuild, the membership job and the countdown keep the state, and clear() draws it
-- (section 4.5; audit finding 6).
draw = function()
    if not state.enabled or not state.ui or state.previewing then
        return
    end
    hideTooltip()
    local snapshot = state.snapshot
    if not snapshot or (snapshot.inLog == 0 and #snapshot.entries == 0) then
        hideList()
        settleCountdown()
        settleHover()
        return
    end
    local ordered = orderEntries(snapshot.entries, state.settings.sortByLevel)
    local shown, focusNote = focusFilter(ordered)
    state.focusNote = focusNote
    local notes = {}
    if focusNote then
        notes[#notes + 1] = focusNote
    end
    if snapshot.collapsedUnseen > 0 then
        notes[#notes + 1] = collapsedText(snapshot.collapsedUnseen)
    end
    local count, full = countText(snapshot.inLog, snapshot.capacity)
    -- Shown first, so every measure is of a string on a shown frame.
    showList()
    layout(shown, notes, count, full)
    settleCountdown()
    settleHover()
    if state.hoverPoll then
        hoverTick()
    end
end

-- The rebuild ------------------------------------------------------------------------------------

local function rebuild()
    bump("rebuilds")
    updatePlace()
    local snapshot = readLog(GetTime())
    if snapshot then
        state.snapshot = snapshot
        pruneVisit()
    end
    evaluateFocus()
    draw()
end

-- A request while one is queued joins it: a burst costs one rebuild a frame at most.
local function requestRebuild()
    if not state.enabled then
        return
    end
    if WorkQueue.IsLive(state.rebuildJob) then
        bump("rebuildsCoalesced")
        return
    end
    local generation = state.generation
    local job, refusal = WorkQueue.Start(FEATURE_ID, "quest list", function()
        if generation ~= state.generation or not state.enabled then
            return STEP.ABANDON, "Stale"
        end
        rebuild()
        return STEP.DONE
    end)
    if not job then
        bump("queueRefused")
        ns.Log.Once("questlist:queue", format(
            "the quest list could not update yet (%s); it tries again at the next quest log update", tostring(refusal)))
        return
    end
    state.rebuildJob = job
end

onWheel = function(delta)
    local scrollable = state.contentHeight - state.viewHeight
    if scrollable <= 0 or type(delta) ~= "number" then
        return
    end
    local offset = max(0, min(scrollable, state.scrollOffset - delta * ns.QUEST_LIST_SCROLL_STEP))
    if offset == state.scrollOffset then
        return
    end
    state.scrollOffset = offset
    state.ui.scroll:SetVerticalScroll(offset)
    placeThumb()
end

-- The preview (section 6.6) ------------------------------------------------------------------------

local function showSamples()
    state.previewing = true
    hideTooltip()
    stopTicker("countdown")
    stopTicker("hoverPoll")
    return drawSamples()
end

local function clearSamples()
    state.previewing = false
    if state.enabled then
        draw()
    else
        hideList()
    end
end

local function registerPreview()
    state.registered = true
    ns.Preview.Register({
        panelId = ns.PREVIEW_PANEL.QUEST_LIST,
        raiseTarget = state.ui.list,
        baseStrata = ns.QUEST_LIST_STRATA,
        show = showSamples,
        clear = clearSamples,
    })
end

-- Lifecycle ----------------------------------------------------------------------------------------

local function readSettings(config)
    local settings, own = config and config.settings or {}, state.settings
    for index = 1, #BOOLEAN_KEYS do
        local key = BOOLEAN_KEYS[index]
        if type(settings[key]) == "boolean" then
            own[key] = settings[key]
        else
            own[key] = DEFAULTS[key]
        end
    end
    for index = 1, #NUMBER_KEYS do
        local key = NUMBER_KEYS[index]
        own[key] = type(settings[key]) == "number" and settings[key] or DEFAULTS[key]
    end
    own.barColour = type(settings.barColour) == "string" and settings.barColour or DEFAULTS.barColour
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local timer, api = _G.C_Timer, _G.C_QuestLog
    local missing
    if type(timer) ~= "table" or not ClientRead.Available(timer.NewTicker) then
        missing = "this client has no C_Timer.NewTicker"
    elseif type(api) ~= "table" or not ClientRead.Available(api.GetInfo) then
        missing = "this client has no C_QuestLog.GetInfo"
    end
    if missing then
        ns.Log.Once("questlist:api", "the quest list is off: " .. missing)
        return nil, missing, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    ensureFrames()
    for _, eventName in ipairs({ "QUEST_LOG_UPDATE", "PLAYER_ENTERING_WORLD" }) do
        local token, reason = ns.Dispatch.Subscribe(FEATURE_ID, eventName, requestRebuild)
        if not token then
            return nil, format("cannot follow %s (%s)", eventName, tostring(reason))
        end
    end
    state.enabled = true
    state.generation = state.generation + 1
    readFont()
    registerPreview()
    requestRebuild()
    return true
end

-- Registry releases the subscriptions and cancels the jobs after this returns (releaseFeature);
-- the tickers are ours to cancel.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    stopTicker("countdown")
    stopTicker("hoverPoll")
    WorkQueue.Cancel(state.rebuildJob)
    state.rebuildJob = nil
    cancelMembership()
    if state.registered then
        state.registered = false
        ns.Preview.Unregister(ns.PREVIEW_PANEL.QUEST_LIST)
    end
    state.previewing = false
    hideList()
    state.visit = nil
    state.snapshot = nil
    state.scrollOffset = 0
end

-- Every key applies live (section 8.2).
local function onConfigChanged(config, key)
    readSettings(config)
    readFont()
    if key == "dungeonOnly" then
        if state.settings.dungeonOnly then
            evaluateFocus()
        else
            cancelMembership()
        end
    end
    if state.previewing then
        drawSamples()
    else
        draw()
    end
    if key == "questTextHover" then
        settleHover()
    end
    return ns.CONFIG_RESULT.APPLIED
end

local NUMBER = ns.ConfigSchema.KIND.NUMBER
local TOGGLE = ns.ConfigSchema.KIND.TOGGLE
local UNIT = ns.ConfigSchema.UNIT

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = false,
    label = "Quest list",
    description = "Every quest in your log, sorted by level, beside the minimap: levels in difficulty colours, tags, objectives with bars, and the quest's text under the mouse. In a dungeon or raid, only its quests. Read-only: clicks pass through it. To leave Blizzard's quest tracker empty, type /console autoQuestWatch 0 once and choose Untrack All on each header in the quest log.",
    settingsPage = ns.SETTINGS_PAGE.QUESTS,
    settingsOrder = 30,
    settings = {
        sortByLevel = true, showLevel = true, levelColours = true, showTags = true, markNewQuests = true,
        questTextHover = true, dungeonOnly = true, showBars = true,
        barHeight = 2, barColour = "74ff78", barEmptyOpacity = 0.09, backgroundOpacity = 0,
        headerLine = true, headerGradient = true, textSize = 12, outline = true,
        width = 288, maximumHeight = 560, offsetX = -30, offsetY = -260, padding = 8, questSpacing = 12,
    },
    schema = {
        sortByLevel = { kind = TOGGLE, label = "Sort by level", order = 1 },
        showLevel = { kind = TOGGLE, label = "Show quest levels", order = 2 },
        levelColours = { kind = TOGGLE, label = "Levels in difficulty colours", order = 3 },
        showTags = { kind = TOGGLE, label = "Show tags such as Elite or Dungeon", order = 4 },
        markNewQuests = {
            kind = TOGGLE, label = "Mark quests new in Forever", order = 5,
            description = "Quests Classic 1.14 did not have, by Forever Quest Log's list.",
        },
        questTextHover = { kind = TOGGLE, label = "Quest text on hover", order = 6 },
        dungeonOnly = {
            kind = TOGGLE, label = "In a dungeon or raid, only its quests", order = 7,
            description = "Quests filed under the instance's name, or that QuestieDB places inside it.",
        },
        showBars = { kind = TOGGLE, label = "Bars under counted objectives", order = 8 },
        barHeight = {
            kind = NUMBER, label = "Bar height", order = 9, unit = UNIT.PIXELS, minimum = 1, maximum = 8, step = 1,
        },
        barColour = { kind = ns.ConfigSchema.KIND.COLOUR, label = "Bar colour", order = 10 },
        barEmptyOpacity = {
            kind = NUMBER, label = "Empty part of a bar", order = 11, unit = UNIT.FRACTION,
            minimum = 0, maximum = 1, step = 0.01,
        },
        backgroundOpacity = {
            kind = NUMBER, label = "Background opacity", order = 12, unit = UNIT.FRACTION,
            minimum = 0, maximum = 1, step = 0.05,
        },
        headerLine = { kind = TOGGLE, label = "Gold line under the header", order = 13 },
        headerGradient = { kind = TOGGLE, label = "Gold gradient behind the header", order = 14 },
        textSize = { kind = NUMBER, label = "Text size", order = 15, unit = UNIT.PLAIN, minimum = 8, maximum = 20, step = 1 },
        outline = { kind = TOGGLE, label = "Outlined text", order = 16 },
        width = {
            kind = NUMBER, label = "Width", order = 17, unit = UNIT.PIXELS, minimum = 180, maximum = 480, step = 2,
        },
        maximumHeight = {
            kind = NUMBER, label = "Tallest it grows", order = 18, unit = UNIT.PIXELS,
            minimum = 120, maximum = 1200, step = 10,
        },
        offsetX = {
            kind = NUMBER, label = "From the screen's right edge", order = 19, unit = UNIT.PIXELS,
            minimum = -2400, maximum = 0, step = 1,
        },
        offsetY = {
            kind = NUMBER, label = "From the screen's top", order = 20, unit = UNIT.PIXELS,
            minimum = -1200, maximum = 0, step = 1,
        },
        padding = {
            kind = NUMBER, label = "Padding", order = 21, unit = UNIT.PIXELS, minimum = 0, maximum = 24, step = 1,
        },
        questSpacing = {
            kind = NUMBER, label = "Space between quests", order = 22, unit = UNIT.PIXELS,
            minimum = 0, maximum = 30, step = 1,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- What /pa questlist runs and the harness reads ------------------------------------------------

ns.QuestList = {
    COUNTER_NAMES = COUNTER_NAMES,
    QUEST_STATE = QUEST_STATE,
    FOCUS = FOCUS,
    VERDICT = VERDICT,
    REASON = REASON,
    SIDE = SIDE,
    OrderEntries = orderEntries,
    SplitObjective = splitObjective,

    Inspect = function()
        local entries = state.snapshot and state.snapshot.entries or ns.EMPTY_LIST
        local _, _, focus = focusFilter(orderEntries(entries, state.settings.sortByLevel))
        local visit = state.visit
        return {
            enabled = state.enabled,
            shown = state.shown,
            previewing = state.previewing,
            snapshot = state.snapshot,
            place = state.place,
            visit = visit,
            focus = focus,
            focusNote = state.focusNote,
            drawn = state.drawn,
            drawnCount = state.drawnCount,
            extents = state.extents,
            scrollOffset = state.scrollOffset,
            contentHeight = state.contentHeight,
            viewHeight = state.viewHeight,
            hoverKey = state.hoverKey,
            counting = state.countdown ~= nil,
            hovering = state.hoverPoll ~= nil,
            rebuilding = WorkQueue.IsLive(state.rebuildJob),
            deciding = WorkQueue.IsLive(state.membershipJob),
            ui = state.ui,
            tip = state.tip,
            settings = state.settings,
            counters = state.counters,
        }
    end,

    CounterLine = function(counters)
        local parts = {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, (counters or {})[name] or 0)
        end
        return concat(parts, " ")
    end,
}
