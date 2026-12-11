-- Core/QuestOrigin.lua
-- Whether Forever added a quest, and the mark that says so (Architecture/20261210-Phase27.md
-- section 7.1). Core, not a feature: the quest list and the NPC tooltips both draw it.
--
-- THE RULE IS A SOURCE THE USER CHOSE (D13), not a fact about Forever: ForeverQuestLog's own,
-- restated in Core/Constants.lua with its provenance. A quest id above Classic's last, other than
-- Classic's event quests above it. A quest Forever took from a later expansion counts as new: it
-- is not in Classic 1.14. A review must not "correct" the numbers to other data; a wrong mark seen
-- in game is evidence, and goes to the user.
--
-- THE MARK IS OURS: a texture drawn by Tools/glyphs/make_quest_mark.py (D11), white so the
-- escape's colour tints it. Its text holds no third-party string, so a caller may append it
-- after neutralising whatever it follows.

local ADDON_NAME, ns = ...

local QuestOrigin = {}
ns.QuestOrigin = QuestOrigin

local type, floor, format = type, math.floor, string.format

local classicEvents = {}
for index = 1, #ns.QUEST_ORIGIN_CLASSIC_EVENTS do
    classicEvents[ns.QUEST_ORIGIN_CLASSIC_EVENTS[index]] = true
end

-- post: true when questId is a number above QUEST_ORIGIN_CLASSIC_LAST and not one of
--       QUEST_ORIGIN_CLASSIC_EVENTS; false otherwise, a non-number included
function QuestOrigin.IsNewInForever(questId)
    if type(questId) ~= "number" then
        return false
    end
    return questId > ns.QUEST_ORIGIN_CLASSIC_LAST and not classicEvents[questId]
end

-- The mark as a texture escape, square, heightPixels on a side (8 at least), in
-- QUEST_ORIGIN_MARK_COLOUR.
-- post: "|T<texture>:<h>:<h>:0:0:32:32:0:32:0:32:<r>:<g>:<b>|t"
function QuestOrigin.Mark(heightPixels)
    local size = type(heightPixels) == "number" and floor(heightPixels) or ns.QUEST_ORIGIN_TOOLTIP_MARK_SIZE
    if size < 8 then
        size = 8
    end
    local colour = ns.QUEST_ORIGIN_MARK_COLOUR
    return format("|T%s:%d:%d:0:0:32:32:0:32:0:32:%d:%d:%d|t", ns.QUEST_ORIGIN_MARK_TEXTURE, size, size,
        colour[1], colour[2], colour[3])
end
