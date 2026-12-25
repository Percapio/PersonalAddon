-- Core/QuestLog.lua
-- One walk of the quest log, for the quest list and quest sharing (Architecture/20261225-
-- Phase28.md section 7.3). Moved out of Features/QuestList.lua when sharing became its second
-- caller: what a header is, which entries count and how collapsed quests are noticed is read
-- once (Architecture/20261210-Phase27.md section 4.1).
--
-- READS ONLY. No header is expanded, no entry selected, no quest data requested. The quests
-- under a collapsed header do not enumerate, so they are counted, never visited (premise
-- COLLAPSED-HEADERS-HIDE-QUESTS).
--
-- Stateless, and it counts nothing in the diagnostics: a caller bumps its own counters from
-- the tally.

local ADDON_NAME, ns = ...

local QuestLog = {}
ns.QuestLog = QuestLog

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local type, max, min = type, math.max, math.min

local function flagTrue(info, field)
    local kind, value = ClientRead.Field(info, field, "boolean")
    return kind == PLAIN and value == true
end

-- Walks the log once, in log order, calling visit for each quest with { questId, logIndex,
-- header, info }: header is the title of the header it is under, or nil, and info is the
-- client's own entry (premise QUEST-INFO-FIELDS).
--
-- pre:  called from our own execution, never from an event's handler
-- post: nil when the client's two counts do not both read plain; visit is not called.
--       Otherwise the tally: inLog, the quests the client says are in the log; unreadable and
--       skipped (hidden, task and bounty entries), which are not visited; and collapsed, the
--       quests that did not enumerate.
--       A header's title is the header of the quests after it. One that is "" or does not read
--       clears it, so no quest is filed under the header before.
-- raises: whatever visit raises
function QuestLog.Walk(visit)
    local api = _G.C_QuestLog
    if type(api) ~= "table" then
        return nil
    end
    local countKind, entriesShown, inLog = ClientRead.CallMany(api.GetNumQuestLogEntries, 2, "number")
    if countKind ~= PLAIN then
        return nil
    end
    local tally = { inLog = inLog, unreadable = 0, skipped = 0, collapsed = 0 }
    local seen, header = 0, nil
    for index = 1, min(entriesShown, ns.QUEST_LOG_INDEX_MAXIMUM) do
        local infoKind, info = ClientRead.Call(api.GetInfo, "table", index)
        if infoKind ~= PLAIN then
            seen = seen + 1
            tally.unreadable = tally.unreadable + 1
        elseif flagTrue(info, "isHeader") then
            local titleKind, title = ClientRead.Field(info, "title", "string")
            header = (titleKind == PLAIN and title ~= "") and title or nil
        else
            seen = seen + 1
            if flagTrue(info, "isHidden") or flagTrue(info, "isTask") or flagTrue(info, "isBounty") then
                tally.skipped = tally.skipped + 1
            else
                local idKind, questId = ClientRead.Field(info, "questID", "number")
                if idKind ~= PLAIN or questId <= 0 then
                    tally.unreadable = tally.unreadable + 1
                else
                    visit({ questId = questId, logIndex = index, header = header, info = info })
                end
            end
        end
    end
    tally.collapsed = max(0, inLog - seen)
    return tally
end
