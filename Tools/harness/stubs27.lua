-- Phase 27 additions to the offline stand-ins (Architecture/20261210-Phase27.md section 14.1).
-- Loaded after stubs26.lua for every session.
--
-- It EXTENDS the stubs before it and replaces none of their behaviour (audit finding 14): with no
-- Phase 27 log set, every earlier session sees what it saw. The quest log's ids stay stubs17's
-- HARNESS.questLog, its objectives and completion stubs19's, its ScrollFrame methods stubs24's,
-- and QuestDB.extraObjectives stubs17's.

HARNESS.log27 = nil
HARNESS.questInfo = {}
HARNESS.collapsedQuestCount = 0
HARNESS.infoWithheld = {}
HARNESS.headerTitleWithheld = false
HARNESS.tagWithheld = {}
HARNESS.difficultyWithheld = {}
HARNESS.colourCalls = 0
HARNESS.capacityAbsent = false
HARNESS.instance = nil
HARNESS.instanceWithheld = false
HARNESS.mouseOver = {}
HARNESS.mouseOverWithheld = false
HARNESS.measureWithheld = false
HARNESS.screenWidth = 1920
HARNESS.screenWidthWithheld = false
HARNESS.spies27 = {}
HARNESS.questTextCalls = 0
HARNESS.logIndexCalls = 0

-- The never-call list (section 3.3): each a spy -------------------------------------------------

local function count(name)
    HARNESS.spies27[name] = (HARNESS.spies27[name] or 0) + 1
end

-- A name an earlier stub defines is wrapped, so it keeps its behaviour. A name no stub and no
-- feature uses is defined as a bare spy. C_CVar is left alone: stubs11 has a test install it
-- before login, so a table here would change sessions that run without one; tests27 installs
-- its own, with a spy.
local function spy(container, field, name)
    local prior = container[field]
    container[field] = function(...)
        count(name)
        if type(prior) == "function" then
            return prior(...)
        end
    end
end

local function spyExisting(container, field, name)
    if type(container) == "table" and type(container[field]) == "function" then
        spy(container, field, name)
    end
end

spyExisting(C_QuestLog, "AddQuestWatch", "AddQuestWatch")
spyExisting(C_QuestLog, "RemoveQuestWatch", "RemoveQuestWatch")
spyExisting(C_QuestLog, "SortQuestWatches", "SortQuestWatches")
spyExisting(C_SuperTrack, "SetSuperTrackedQuestID", "SetSuperTrackedQuestID")
spyExisting(_G, "ShowUIPanel", "ShowUIPanel")
spyExisting(_G, "HideUIPanel", "HideUIPanel")
spyExisting(_G, "SetCVar", "SetCVar")
spy(C_QuestLog, "RequestLoadQuestByID", "RequestLoadQuestByID")
if type(C_SuperTrack) == "table" then
    spy(C_SuperTrack, "ClearAllSuperTracked", "ClearAllSuperTracked")
end
spy(_G, "ExpandQuestHeader", "ExpandQuestHeader")
spy(_G, "CollapseQuestHeader", "CollapseQuestHeader")
spy(_G, "SelectQuestLogEntry", "SelectQuestLogEntry")
for _, name in ipairs({ "QuestMapFrame_OpenToQuestDetails", "QuestMapFrame_ShowQuestDetails",
    "QuestMapFrame_UpdateAll", "QuestMapFrame_ToggleShowDestination" }) do
    spy(_G, name, "QuestMapFrame_")
end
MenuUtil = MenuUtil or {}
for _, name in ipairs({ "CreateContextMenu", "CreateButtonMenu", "CreateCheckboxContextMenu" }) do
    spy(MenuUtil, name, "MenuUtil")
end
-- Every GameTooltip method: the hover is our own frame (D17).
if type(GameTooltip) == "table" then
    for key, value in pairs(GameTooltip) do
        if type(value) == "function" then
            spy(GameTooltip, key, "GameTooltip")
        end
    end
end

function HARNESS.spyTotal()
    local total = 0
    for _, calls in pairs(HARNESS.spies27) do
        total = total + calls
    end
    return total
end

-- The log -----------------------------------------------------------------------------------------
--
-- HARNESS.setLog(entries): each entry { header = "Title", collapsed = bool } or a quest
-- { questId, title, level, difficultyLevel, elite, tag, complete, failed, autoComplete, hidden, task,
-- bounty, objectives, timeAllowed = { total, elapsed }, money, overview, completionText, waypoint,
-- progressPercent, difficulty, titleById }. A collapsed header's quests are left out of the walk and
-- counted in the count's second return, as the client does.

function HARNESS.setLog(entries)
    HARNESS.log27 = {}
    HARNESS.questInfo = {}
    HARNESS.collapsedQuestCount = 0
    local ids, collapsed = {}, false
    for _, entry in ipairs(entries) do
        if entry.header then
            collapsed = entry.collapsed == true
            HARNESS.log27[#HARNESS.log27 + 1] = { header = entry.header, titleWithheld = entry.titleWithheld }
            ids[#ids + 1] = false
        else
            HARNESS.questInfo[entry.questId] = entry
            -- false stands for "the client answers nothing" (MayReturnNothing): a nil in a table
            -- constructor cannot override a fixture's default.
            HARNESS.clientObjectives[entry.questId] = entry.objectives or nil
            HARNESS.questComplete[entry.questId] = entry.complete == true or entry.autoComplete == true
            if collapsed then
                HARNESS.collapsedQuestCount = HARNESS.collapsedQuestCount + 1
            else
                HARNESS.log27[#HARNESS.log27 + 1] = { quest = entry }
                ids[#ids + 1] = entry.questId
            end
        end
    end
    HARNESS.questLog = ids
    HARNESS.questLogShownLimit = nil
end

local priorCount = C_QuestLog.GetNumQuestLogEntries
function C_QuestLog.GetNumQuestLogEntries()
    local shown, quests = priorCount()
    if HARNESS.log27 and HARNESS.questLogReadable then
        quests = quests + HARNESS.collapsedQuestCount
    end
    return shown, quests
end

local function questAt(logIndex)
    local slot = HARNESS.log27 and HARNESS.log27[logIndex]
    return slot and slot.quest
end

local priorGetInfo = C_QuestLog.GetInfo
function C_QuestLog.GetInfo(index)
    if not HARNESS.log27 then
        return priorGetInfo(index)
    end
    if HARNESS.infoWithheld[index] then
        return HARNESS.SECRET
    end
    local slot = HARNESS.log27[index]
    if not slot then
        return nil
    end
    if slot.header then
        return {
            title = (HARNESS.headerTitleWithheld or slot.titleWithheld) and HARNESS.SECRET or slot.header,
            questLogIndex = index,
            questID = 0, isHeader = true, isHidden = false, isTask = false, isBounty = false,
            isAutoComplete = false, isCollapsed = false, difficultyLevel = 0, level = 0,
        }
    end
    local quest = slot.quest
    return {
        title = quest.title, questLogIndex = index, questID = quest.questId, isHeader = false,
        isHidden = quest.hidden == true, isTask = quest.task == true, isBounty = quest.bounty == true,
        isAutoComplete = quest.autoComplete == true, isCollapsed = false,
        difficultyLevel = quest.difficultyLevel or quest.level or 0, level = quest.level or 0,
    }
end

local function wrapByQuest(field, answer)
    local prior = C_QuestLog[field]
    C_QuestLog[field] = function(questId, ...)
        local quest = HARNESS.questInfo[questId]
        if quest then
            return answer(quest, questId)
        end
        if type(prior) == "function" then
            return prior(questId, ...)
        end
        return nil
    end
end

wrapByQuest("GetQuestDifficultyLevel", function(quest)
    return quest.difficultyLevelSecret and HARNESS.SECRET or (quest.level or 0)
end)
wrapByQuest("GetTitleForQuestID", function(quest) return quest.titleById end)
wrapByQuest("IsEliteQuest", function(quest) return quest.elite == true end)
wrapByQuest("IsFailed", function(quest) return quest.failed == true end)
wrapByQuest("GetNextWaypointText", function(quest) return quest.waypoint end)
wrapByQuest("GetRequiredMoney", function(quest) return quest.money or 0 end)
wrapByQuest("GetTimeAllowed", function(quest)
    if quest.timeAllowed then
        return quest.timeAllowed[1], quest.timeAllowed[2]
    end
    return nil, nil
end)
wrapByQuest("GetQuestTagInfo", function(quest, questId)
    if HARNESS.tagWithheld[questId] then
        return HARNESS.SECRET
    end
    if quest.tag then
        return { tagName = quest.tag, tagID = 1 }
    end
    return nil
end)

function C_QuestLog.GetMaxNumQuestsCanAccept()
    if HARNESS.capacityAbsent then
        return nil
    end
    return 40
end

Constants = Constants or {}
Constants.QuestLogConsts = { MAXIMUM_NUM_QUESTS_LOG_CAN_ACCEPT = 40 }
Constants.QuestWatchConsts = { MAX_QUEST_WATCHES = 25 }

function GetQuestProgressBarPercent(questId)
    local quest = HARNESS.questInfo[questId]
    return quest and quest.progressPercent or 0
end

function GetQuestLogCompletionText(logIndex)
    local quest = questAt(logIndex)
    return quest and quest.completionText or nil
end

-- The description, then the objective summary: the second return is what the list reads (162).
function GetQuestLogQuestText(logIndex)
    HARNESS.questTextCalls = HARNESS.questTextCalls + 1
    local quest = questAt(logIndex)
    if not quest then
        return nil, nil
    end
    return "A description", quest.overview
end

local priorLogIndex = C_QuestLog.GetLogIndexForQuestID
function C_QuestLog.GetLogIndexForQuestID(questId)
    HARNESS.logIndexCalls = HARNESS.logIndexCalls + 1
    if HARNESS.log27 then
        for index, slot in ipairs(HARNESS.log27) do
            if slot.quest and slot.quest.questId == questId then
                return index
            end
        end
        return nil
    end
    return priorLogIndex(questId)
end

QUEST_WATCH_QUEST_READY = "Ready for turn-in"
QUEST_WATCH_QUEST_COMPLETE = "Quest complete"
FAILED = "Failed"
STANDARD_TEXT_FONT = "Fonts\\FRIZQT__.TTF"

-- Colours -----------------------------------------------------------------------------------------

Enum = Enum or {}
Enum.RelativeContentDifficulty = { Trivial = 0, Easy = 1, Fair = 2, Difficult = 3, Impossible = 4 }

C_PlayerInfo = C_PlayerInfo or {}
function C_PlayerInfo.GetContentDifficultyQuestForPlayer(questId)
    if HARNESS.difficultyWithheld[questId] then
        return HARNESS.SECRET
    end
    local quest = HARNESS.questInfo[questId]
    return quest and quest.difficulty or nil
end

local BY_DIFFICULTY = { [0] = "trivial", [1] = "standard", [2] = "difficult", [3] = "verydifficult", [4] = "impossible" }
function GetDifficultyColor(difficulty)
    HARNESS.colourCalls = HARNESS.colourCalls + 1
    return QuestDifficultyColors[BY_DIFFICULTY[difficulty] or "difficult"]
end

-- The place ---------------------------------------------------------------------------------------

function GetInstanceInfo()
    if HARNESS.instanceWithheld then
        return HARNESS.SECRET, HARNESS.SECRET, 0, "", 0, 0, false, HARNESS.SECRET
    end
    local instance = HARNESS.instance
    if not instance then
        return "Elwynn Forest", "none", 0, "", 0, 0, false, 0
    end
    return instance.name, instance.instanceType or "party", 1, "Normal", 5, 0, false, instance.instanceId
end

-- Frames: IsMouseOver, measures, SetMaxLines, UIParent's width --------------------------------------

local function visibleLength(text)
    text = tostring(text or "")
    text = text:gsub("|T.-|t", "WW"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    return #text
end

-- As strict as the client: a font string with no font raises on SetText. A font comes from the
-- template it was made from, a SetFont that worked (stubs18 records fontFile), or SetFontObject.
-- Phase 27's in-game check 1 found a SetText on a font string made without one, which every
-- earlier stub accepted.
local function fontSet(self)
    return self.fontTemplate ~= nil or self.fontFile ~= nil or self.fontObject ~= nil
end

local function wrapFontString(region)
    rawset(region, "SetFontObject", function(self, object) self.fontObject = object end)
    local setText = region.SetText
    rawset(region, "SetText", function(self, text)
        if not fontSet(self) then
            error("FontString:SetText(): Font not set", 2)
        end
        return setText(self, text)
    end)
    local setFormattedText = rawget(region, "SetFormattedText")
    if setFormattedText then
        rawset(region, "SetFormattedText", function(self, ...)
            if not fontSet(self) then
                error("FontString:SetFormattedText(): Font not set", 2)
            end
            return setFormattedText(self, ...)
        end)
    end
    rawset(region, "SetMaxLines", function(self, value) self.maxLines = value end)
    rawset(region, "GetStringWidth", function(self)
        if HARNESS.measureWithheld then
            return HARNESS.SECRET
        end
        return math.ceil(visibleLength(self.text) * (self.fontHeight or 12) * 0.55)
    end)
    rawset(region, "GetStringHeight", function(self)
        if HARNESS.measureWithheld then
            return HARNESS.SECRET
        end
        local size = self.fontHeight or 12
        local lines = 1
        if self.width and self.width > 0 then
            local perLine = math.max(1, math.floor(self.width / (size * 0.55)))
            lines = math.max(1, math.ceil(visibleLength(self.text) / perLine))
        end
        if self.maxLines and self.maxLines > 0 then
            lines = math.min(lines, self.maxLines)
        end
        return lines * (size + 2)
    end)
    return region
end

local function install(frame)
    rawset(frame, "IsMouseOver", function(self)
        if HARNESS.mouseOverWithheld then
            return HARNESS.SECRET
        end
        return HARNESS.mouseOver[self] == true
    end)
    local inner = frame.CreateFontString
    rawset(frame, "CreateFontString", function(self, name, layer, template, ...)
        local region = wrapFontString(inner(self, name, layer, template, ...))
        region.fontTemplate = template
        return region
    end)
end

local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    install(frame)
    return frame
end

rawset(UIParent, "GetWidth", function()
    if HARNESS.screenWidthWithheld then
        return HARNESS.SECRET
    end
    return HARNESS.screenWidth
end)

-- QuestieDB: where quests, creatures and objects are, and the instances' areas --------------------

HARNESS.zoneDB = nil
HARNESS.supportAbsent = false
HARNESS.supportGetRaises = false
HARNESS.objectDBAbsent = false
HARNESS.npcSpawns = {}
HARNESS.objectSpawns = {}
HARNESS.itemObjectDrops = {}

local function deepCopy(value)
    if type(value) ~= "table" then
        return value
    end
    local out = {}
    for key, inner in pairs(value) do
        out[key] = deepCopy(inner)
    end
    return out
end

local function fieldGetter(field)
    return function(questId)
        HARNESS.questieReads = HARNESS.questieReads + 1
        if HARNESS.questieRaises then
            error("QuestieDB getter raised")
        end
        local entry = HARNESS.quests[questId]
        return entry and deepCopy(entry[field]) or nil
    end
end

local function storeGetter(storeName)
    return function(id)
        HARNESS.questieReads = HARNESS.questieReads + 1
        if HARNESS.questieRaises then
            error("QuestieDB getter raised")
        end
        return deepCopy(HARNESS[storeName][id])
    end
end

local priorBuildQuestie = HARNESS.buildQuestie
HARNESS.buildQuestie = function()
    priorBuildQuestie()
    if not LibQuestieDB then
        ObjectDB = nil
        return
    end
    if not HARNESS.supportAbsent then
        LibQuestieDB.Support = {
            Get = function(name)
                if HARNESS.supportGetRaises then
                    error("Support.Get raised")
                end
                if name == "ZoneDB" then
                    return HARNESS.zoneDB
                end
                return nil
            end,
        }
    end
    QuestDB.zoneOrSort = fieldGetter("zoneOrSort")
    QuestDB.finishedBy = fieldGetter("finishedBy")
    QuestDB.triggerEnd = fieldGetter("triggerEnd")
    NpcDB.spawns = storeGetter("npcSpawns")
    ItemDB.objectDrops = storeGetter("itemObjectDrops")
    if HARNESS.objectDBAbsent then
        ObjectDB = nil
    else
        ObjectDB = { spawns = storeGetter("objectSpawns") }
    end
end
HARNESS.buildQuestie()
