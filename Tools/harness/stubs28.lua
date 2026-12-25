-- Phase 28 additions to the offline stand-ins (Architecture/20261225-Phase28.md section 14.1).
-- Loaded after stubs27.lua for every session.
--
-- It EXTENDS the stubs before it and replaces none of their behaviour. Quest sharing is on by
-- default, so every session enables it. The quest log stays stubs27's HARNESS.setLog, a log
-- index's quest id stubs17's GetQuestIDForLogIndex, the group stubs9's HARNESS.group, and the
-- map stubs9's HARNESS.restrictedMap and stubs19's HARNESS.restrictionReadable.
--
--   HARNESS.setParty(members)      party1 to party4, each { name, surname, online }; the rest go
--   HARNESS.existsSecret[token]    UnitExists answers the secret; a member's online or surname
--                                  may be HARNESS.SECRET
--   HARNESS.chatLockdown           C_ChatInfo.InChatMessagingLockdown: true, false or the secret
--   HARNESS.unshareable[questId], HARNESS.sessionDisabled[questId]
--   HARNESS.strayIndex[questId]    the log index the client gives for it, whatever is there
--   HARNESS.zoneText               GetRealZoneText
--   HARNESS.shareScript[questId]   [n] is what its nth push draws: a list of { delay, string,
--                                  member }, string the name after ERR_QUEST_PUSH_, or of
--                                  { delay, text = line }. A delay of nil arrives inside the call
--   HARNESS.pushes                 every push: { questId, at, captured }
--   HARNESS.pushRaises, HARNESS.pushInline, HARNESS.onPush
--   HARNESS.resetSharing()         every knob above back to its default, and the replies still on
--                                  their way dropped, so one scenario's cannot reach the next

-- The party ---------------------------------------------------------------------------------------

UNKNOWNOBJECT = "Unknown"

-- stubs.lua's party1 has no name, so the party would read Unread in every earlier session.
HARNESS.units.party1.name = "Pat"
HARNESS.units.party1.surname = "Partner"

function HARNESS.setParty(members)
    for slot = 1, 4 do
        local token, member = "party" .. slot, members[slot]
        HARNESS.units[token] = member and {
            id = token, inParty = true, name = member.name, surname = member.surname, online = member.online,
        } or nil
    end
end

function UnitIsConnected(token)
    local unit = HARNESS.resolve(token)
    if unit and unit.online == HARNESS.SECRET then
        return HARNESS.SECRET
    end
    return unit ~= nil and unit.online ~= false
end

local priorUnitExists = UnitExists
function UnitExists(token)
    if HARNESS.existsSecret[token] then
        return HARNESS.SECRET
    end
    return priorUnitExists(token)
end

-- Shut ----------------------------------------------------------------------------------------------

C_ChatInfo = C_ChatInfo or {}
function C_ChatInfo.InChatMessagingLockdown()
    return HARNESS.chatLockdown
end

-- The log -------------------------------------------------------------------------------------------

function C_QuestLog.IsPushableQuest(questId)
    return not HARNESS.unshareable[questId]
end

function C_QuestLog.IsQuestDisabledForSession(questId)
    return HARNESS.sessionDisabled[questId] == true
end

local priorLogIndex = C_QuestLog.GetLogIndexForQuestID
function C_QuestLog.GetLogIndexForQuestID(questId)
    if HARNESS.strayIndex[questId] ~= nil then
        return HARNESS.strayIndex[questId]
    end
    return priorLogIndex(questId)
end

function GetRealZoneText()
    return HARNESS.zoneText
end

-- The strings ---------------------------------------------------------------------------------------
--
-- Every ERR_QUEST_PUSH_ string of build 1.60.1.71619, in English, from its GlobalStrings table on
-- wago.tools (read 2026-12-25): 23 that name one player, 5 that name nobody, and the 18 a quest's
-- recipient sees, which name a quest too.

HARNESS.pushStrings = {
    ACCEPTED_S = "%s has accepted your quest.",
    ALREADY_DONE_S = "%s has completed that quest.",
    BUSY_S = "%s is busy.",
    CLASS_S = "%s is the wrong class for that quest.",
    DEAD_S = "%s is dead.",
    DECLINED_S = "%s has declined your quest.",
    DIFFERENT_SERVER_DAILY_S = "%s is not eligible for that quest today.",
    EXPANSION_S = "%s doesn't own the required expansion for that quest.",
    HIGH_FACTION_S = "%s's reputation is too high for that quest.",
    HIGH_LEVEL_S = "%s is too high level for that quest.",
    INVALID_S = "%s is not eligible for that quest.",
    LOG_FULL_S = "%s's quest log is full.",
    LOW_FACTION_S = "%s's reputation is too low for that quest.",
    LOW_LEVEL_S = "%s is too low level for that quest.",
    NEW_PLAYER_EXPERIENCE_S = "%s must complete Exile's Reach to accept that quest.",
    NOT_GARRISON_OWNER_S = "%s must own a garrison to accept that quest.",
    ONQUEST_S = "%s is already on that quest.",
    PREREQUISITE_S = "%s hasn't completed all of the prerequisite quests required for that quest.",
    RACE_S = "%s is the wrong race for that quest.",
    SUCCESS_S = "Sharing quest with %s...",
    TOO_FAR_S = "%s is too far away to accept that quest.",
    WRONG_COVENANT_S = "%s is in the wrong covenant for that quest.",
    WRONG_FACTION_S = "%s is the wrong faction for that quest.",

    CROSS_FACTION_RESTRICTED_S = "Quests can't be shared in cross-faction groups.",
    NOT_ALLOWED_S = "That quest cannot be shared.",
    NOT_DAILY_S = "That quest cannot be shared today.",
    NOT_IN_PARTY_S = "You are not in a party.",
    TIMER_EXPIRED_S = "Quest sharing timer has expired.",

    ALREADY_DONE_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You have completed that quest.",
    CLASS_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are the wrong class for that quest.",
    DEAD_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are dead.",
    DIFFERENT_SERVER_DAILY_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You are not eligible for that quest today.",
    EXPANSION_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You do not own the required expansion for that quest.",
    HIGH_FACTION_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. Your reputation is too high for that quest.",
    HIGH_LEVEL_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are too high level for that quest.",
    INVALID_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are not eligible for that quest.",
    LOG_FULL_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. Your quest log is full.",
    LOW_FACTION_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. Your reputation is too low for that quest.",
    LOW_LEVEL_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are too low level for that quest.",
    NEW_PLAYER_EXPERIENCE_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You must complete Exile's Reach to accept that quest.",
    NOT_GARRISON_OWNER_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You must own a garrison to accept that quest.",
    ONQUEST_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are already on that quest.",
    PREREQUISITE_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You must complete all of the prerequisite quests first.",
    RACE_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are the wrong race for that quest.",
    WRONG_COVENANT_TO_RECIPIENT_S =
        "%s's attempt to share quest \"%s\" failed. You are in the wrong covenant for that quest.",
    WRONG_FACTION_TO_RECIPIENT_S = "%s's attempt to share quest \"%s\" failed. You are the wrong faction for that quest.",
}
for name, text in pairs(HARNESS.pushStrings) do
    _G["ERR_QUEST_PUSH_" .. name] = text
end

-- The line a string makes in the client's chat, for a member's full name.
function HARNESS.pushLine(name, member)
    return HARNESS.pushStrings[name]:format(member, "A shared quest")
end

function HARNESS.systemMessage(text)
    HARNESS.fire("CHAT_MSG_SYSTEM", text, "", "", "", "", "", 0, 0, "", 0, 1, "")
end

-- The push ------------------------------------------------------------------------------------------

HARNESS.shareGeneration = 0

function HARNESS.resetSharing()
    HARNESS.shareGeneration = HARNESS.shareGeneration + 1
    HARNESS.existsSecret = {}
    HARNESS.chatLockdown = false
    HARNESS.unshareable, HARNESS.sessionDisabled, HARNESS.strayIndex = {}, {}, {}
    HARNESS.zoneText = "Nowhere"
    HARNESS.shareScript, HARNESS.pushes = {}, {}
    HARNESS.pushRaises, HARNESS.pushInline, HARNESS.onPush = false, nil, nil
end
HARNESS.resetSharing()

local function recorderOpen()
    for _, frame in ipairs(HARNESS.frames) do
        if frame.allEvents then
            return true
        end
    end
    return false
end

function QuestLogPushQuest(logIndex)
    if HARNESS.pushRaises then
        error("QuestLogPushQuest refused")
    end
    local questId = C_QuestLog.GetQuestIDForLogIndex(logIndex)
    local pushed = 1
    for _, push in ipairs(HARNESS.pushes) do
        if push.questId == questId then
            pushed = pushed + 1
        end
    end
    HARNESS.pushes[#HARNESS.pushes + 1] = { questId = questId, at = HARNESS.now, captured = recorderOpen() }
    if HARNESS.onPush then
        HARNESS.onPush(questId)
    end
    if HARNESS.pushInline then
        HARNESS.fire(HARNESS.pushInline)
    end
    local script, generation = HARNESS.shareScript[questId], HARNESS.shareGeneration
    for _, reply in ipairs(script and script[pushed] or {}) do
        local line = reply.text or HARNESS.pushLine(reply[2], reply[3])
        if reply[1] == nil then
            HARNESS.systemMessage(line)
        else
            C_Timer.After(reply[1], function()
                if generation == HARNESS.shareGeneration then
                    HARNESS.systemMessage(line)
                end
            end)
        end
    end
end

-- The never-call list, over stubs27's: each a spy -------------------------------------------------------

HARNESS.spies28 = {}

local function spy(container, field)
    local prior = container[field]
    container[field] = function(...)
        HARNESS.spies28[field] = (HARNESS.spies28[field] or 0) + 1
        if type(prior) == "function" then
            return prior(...)
        end
    end
end
spy(C_QuestLog, "IsUnitOnQuest")
spy(C_QuestLog, "SetSelectedQuest")

local priorHook = hooksecurefunc
function hooksecurefunc(first, second, third)
    if first == "QuestLogPushQuest" or second == "QuestLogPushQuest" then
        HARNESS.spies28.hookOnPush = (HARNESS.spies28.hookOnPush or 0) + 1
    end
    return priorHook(first, second, third)
end
