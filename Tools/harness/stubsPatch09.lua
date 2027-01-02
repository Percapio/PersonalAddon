-- Offline stand-ins for Patch 09 (Architecture/20270101-Patch09.md section 10.1). Loaded after stubs33.lua for every session.
-- Everything here wraps or adds; no older stub answers differently.
--
-- Knobs, by subject:
--
--   HARNESS.fullHealth               UnitHealthMax("player"): 4,600, the user's, or "hidden", "nothing" or "raise"
--   HARNESS.groupWord                one of the same words instead of IsInGroup's answer, which is HARNESS.group (stubs9.lua)
--   HARNESS.done                     the meter's damage done: a number, or a word; nil for what the older stubs answer. Its
--                                    damage taken is HARNESS.taken (stubs32.lua)
--   HARNESS.itemCountWord            a word instead of every item's count
--
--   HARNESS.onFrame(frame)           the mouse on a frame, and so on all that it stands in; nil takes it off everything. It
--                                    has moved
--   HARNESS.mouseHeld                IsMouseButtonDown("LeftButton"): false, true, or a word
--   HARNESS.press(button)            the mouse goes down on a button that acts on that, and stays down
--
--   HARNESS.effectiveScale           UIParent's, 0.64 at the user's screen of 1,440 pixels (HARNESS.screen, stubs31.lua), or a
--                                    word
--   HARNESS.sides[frame]             { left, right } in the frame's own units, or a word, for GetLeft and GetRight. Without one
--                                    they follow from its first anchor, up to UIParent, as GetCenter does since stubs24.lua

local function answered(word)
    if word == "hidden" then
        return HARNESS.SECRET
    elseif word == "raise" then
        error("the client refused")
    end
    return nil
end

-- Fights -------------------------------------------------------------------------------------------------------------

HARNESS.fullHealth = 4600
local priorHealthMax = UnitHealthMax
function UnitHealthMax(token)
    if token ~= "player" then
        return priorHealthMax(token)
    elseif type(HARNESS.fullHealth) == "string" then
        return answered(HARNESS.fullHealth)
    end
    return HARNESS.fullHealth
end

local priorInGroup = IsInGroup
function IsInGroup(...)
    if HARNESS.groupWord then
        return answered(HARNESS.groupWord)
    end
    return priorInGroup(...)
end

local priorSource = C_DamageMeter.GetCombatSessionSourceFromType
C_DamageMeter.GetCombatSessionSourceFromType = function(sessionType, meterType, ...)
    if meterType ~= Enum.DamageMeterType.DamageDone or HARNESS.done == nil then
        return priorSource(sessionType, meterType, ...)
    elseif HARNESS.done == "hidden" then
        return { totalAmount = HARNESS.SECRET, combatSpells = {} }
    elseif type(HARNESS.done) == "string" then
        return answered(HARNESS.done)
    end
    return { totalAmount = HARNESS.done, combatSpells = {} }
end

local priorItemCount = C_Item.GetItemCount
C_Item.GetItemCount = function(...)
    if HARNESS.itemCountWord then
        return answered(HARNESS.itemCountWord)
    end
    return priorItemCount(...)
end

-- The mouse -----------------------------------------------------------------------------------------------------------

function HARNESS.onFrame(frame)
    HARNESS.mouseOver = {}
    while frame and frame ~= UIParent do
        HARNESS.mouseOver[frame] = true
        frame = frame.parent
    end
    HARNESS.pointer = { HARNESS.pointer[1] + 1, HARNESS.pointer[2] }
end

HARNESS.mouseHeld = false
function IsMouseButtonDown(buttonName)
    assert(buttonName == "LeftButton", "the left button alone is asked about")
    if type(HARNESS.mouseHeld) == "string" then
        return answered(HARNESS.mouseHeld)
    end
    return HARNESS.mouseHeld
end

function HARNESS.press(button)
    assert(button.clicksRegistered and button.clicksRegistered[1] == "LeftButtonDown" and #button.clicksRegistered == 1,
        "this button does not act as the mouse goes down")
    HARNESS.onFrame(button)
    HARNESS.mouseHeld = HARNESS.mouseHeld or true
    button.scripts.OnClick(button, "LeftButton", true)
end

-- Where frames are --------------------------------------------------------------------------------------------------------

HARNESS.effectiveScale = 0.64
rawset(UIParent, "GetEffectiveScale", function()
    if type(HARNESS.effectiveScale) == "string" then
        return answered(HARNESS.effectiveScale)
    end
    return HARNESS.effectiveScale
end)

HARNESS.sides = setmetatable({}, { __mode = "k" })

-- How far along a frame's width a point is.
local function along(point)
    return point:find("LEFT", 1, true) and 0 or point:find("RIGHT", 1, true) and 1 or 0.5
end

-- A frame's left side and its width, in the screen's units; nothing for one that stands nowhere. The scale is the frame's
-- own: every window that is asked about stands under UIParent.
local function spanOf(frame)
    if frame == UIParent then
        return 0, HARNESS.screenWidth
    end
    local scale, known = frame.scale or 1, HARNESS.sides[frame]
    if type(known) == "table" then
        return known[1] * scale, (known[2] - known[1]) * scale
    end
    local point = frame.points and frame.points[1]
    if not point or type(point[2]) ~= "table" then
        return nil
    end
    local left, width = spanOf(point[2])
    if not left then
        return nil
    end
    local own = (frame.width or 0) * scale
    return left + along(point[3] or point[1]) * width + (point[4] or 0) * scale - along(point[1]) * own, own
end

local function sideOf(frame, isRight)
    local known = HARNESS.sides[frame]
    if type(known) == "string" then
        return answered(known)
    end
    local left, width = spanOf(frame)
    if not left then
        return nil
    end
    return (isRight and left + width or left) / (frame.scale or 1)
end

local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    rawset(frame, "GetLeft", function(self) return sideOf(self, false) end)
    rawset(frame, "GetRight", function(self) return sideOf(self, true) end)
    return frame
end

-- The player's frame stands where the user has it: its left side a fifth of the way across.
HARNESS.sides[PlayerFrame] = { 384, 616 }
