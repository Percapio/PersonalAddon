-- Offline stand-ins for Phase 33 (Architecture/20270101-Phase33.md section 18.1). Loaded after stubs32.lua for every
-- session. Everything here wraps or adds, and one older answer changes: IsSpellUsable's first, of Hammer of Wrath, is yes
-- only for a target with a fifth of its health or less, as the client's is. Nothing before Phase 33 asks for it.
--
-- Knobs, by subject:
--
--   HARNESS.paladin()                 learns the tools too, with the user's ranks, and is level 55, the user's
--   C_Spell.GetSpellInfo              names a base spell whether or not it is in the book, as the client does
--
--   unit.power                        a mob's kind of power: 1 when it has none, 0 with mana. unit.pool: the most mana it
--                                     can have, 1000 for one with mana unless it says otherwise
--   unit.rankWord, .levelWord, .powerWord, .poolWord    "hidden", "nothing" or "raise" instead of an answer, for that mob
--   HARNESS.powerWord, .poolWord      the same for every mob
--   HARNESS.ownLevelWord              for the player's level, which is HARNESS.playerLevel (stubs16.lua)
--   HARNESS.units.player.health       the player's, 0 to 1
--
--   HARNESS.potion(bag, slot, id, standing)   a healing potion in the bags. standing is its cooldown: nil for the client's
--                                     nothing, "over", "own", "hold", "hidden" or "raise"
--   HARNESS.itemCooldowns[id]         the same, to change it. HARNESS.itemCounts[id] is stubs21.lua's
--   HARNESS.item(bag, slot, id, use)  another item, with a Use of that name or none
--   HARNESS.bagsWord, .usesWord       what the bags' size, and an item's Use, answer instead
--   HARNESS.bagWalks                  how often the backpack's size was asked for
--
--   HARNESS.tips[itemId]              the client's lines for an item: a list, "hidden", "raise", or nil for nothing
--   HARNESS.tipReads                  how often any were asked for
--   HARNESS.pointer, .pointerWord     GetCursorPosition's two answers, or a word
--   HARNESS.covering                  a frame that lies over what the mouse is over; HARNESS.fociWord a word instead
--
--   HARNESS.animationGroups           every group made: { owner, looping, playing, plays, animations }
--   HARNESS.withoutAnimations         a client whose textures have none

local function answered(word)
    if word == "hidden" then
        return HARNESS.SECRET
    elseif word == "raise" then
        error("the client refused")
    end
    return nil
end

-- Spells -----------------------------------------------------------------------------------------------------------

-- The tools' ranks as they stand in the user's spellbook: id, name, mana, yards.
local TOOL_RANKS = {
    { 10310, "Lay on Hands", 0, 40 }, { 642, "Divine Shield", 68, 0 }, { 1020, "Divine Shield", 99, 0 },
    { 1022, "Blessing of Protection", 20, 30 }, { 5599, "Blessing of Protection", 36, 30 },
    { 10278, "Blessing of Protection", 79, 30 }, { 498, "Divine Protection", 14, 0 }, { 5573, "Divine Protection", 32, 0 },
    { 1311015, "Templar's Bulwark", 99, 0 }, { 1044, "Blessing of Freedom", 113, 30 },
}
local BASE_NAMES = {}
for _, rank in ipairs(TOOL_RANKS) do
    BASE_NAMES[rank[1]] = rank[2]
end

local priorPaladin = HARNESS.paladin
function HARNESS.paladin()
    priorPaladin()
    HARNESS.playerLevel = 55
    for _, rank in ipairs(TOOL_RANKS) do
        HARNESS.learn(rank[1], rank[2], rank[3], rank[4])
    end
end

local priorSpellInfo = C_Spell.GetSpellInfo
C_Spell.GetSpellInfo = function(id)
    return priorSpellInfo(id) or BASE_NAMES[id] and { name = BASE_NAMES[id], spellID = id } or nil
end

local HAMMERS_OF_WRATH = { [24275] = true, [24274] = true }
local priorUsable = C_Spell.IsSpellUsable
HARNESS.hammerAsked = 0
C_Spell.IsSpellUsable = function(id)
    local usable, lacks = priorUsable(id)
    if HAMMERS_OF_WRATH[id] then
        HARNESS.hammerAsked = HARNESS.hammerAsked + 1
        local target = HARNESS.resolve("target")
        if usable == true and not (target and (target.health or 1) <= 0.20) then
            usable = false
        end
    end
    return usable, lacks
end

-- A mob's strength ------------------------------------------------------------------------------------------------

local function mobOf(token)
    return token ~= "player" and HARNESS.resolve(token) or nil
end

local priorPowerType = UnitPowerType
function UnitPowerType(token)
    local unit = mobOf(token)
    if not unit then
        return priorPowerType(token)
    end
    local word = unit.powerWord or HARNESS.powerWord
    if word then
        return answered(word)
    end
    return unit.power or 1, unit.power == 0 and "MANA" or "RAGE"
end

function UnitPowerMax(token, powerType)
    local unit = mobOf(token)
    if not unit then
        return 3047
    end
    local word = unit.poolWord or HARNESS.poolWord
    if word then
        return answered(word)
    end
    return unit.pool or unit.power == 0 and powerType == 0 and 1000 or 0
end

local priorLevel = UnitLevel
function UnitLevel(token)
    local unit = mobOf(token)
    if unit and unit.levelWord then
        return answered(unit.levelWord)
    elseif token == "player" and HARNESS.ownLevelWord then
        return answered(HARNESS.ownLevelWord)
    end
    return priorLevel(token)
end

local priorClassification = UnitClassification
function UnitClassification(token)
    local unit = mobOf(token)
    if unit and unit.rankWord then
        return answered(unit.rankWord)
    end
    return priorClassification(token)
end

-- Potions -----------------------------------------------------------------------------------------------------------

HARNESS.itemCooldowns, HARNESS.bagWalks = {}, 0

function HARNESS.item(bag, slot, id, use)
    local entry = HARNESS.bags[bag]
    entry.items = entry.items or {}
    entry.items[slot] = id
    entry.size = math.max(entry.size, slot)
    HARNESS.addConsumable(id, { spell = use })
    HARNESS.itemCounts[id] = 1
end

function HARNESS.potion(bag, slot, id, standing)
    HARNESS.item(bag, slot, id, "Healing Potion")
    HARNESS.itemCooldowns[id] = standing
end

local COOLDOWN_INFO = {
    over = { isActive = false, isEnabled = true }, own = { isActive = true, isEnabled = true },
    hold = { isActive = false, isEnabled = false },
}
C_Spell.GetItemCooldown = function(id)
    local standing = HARNESS.itemCooldowns[id]
    local info = COOLDOWN_INFO[standing]
    if not info then
        return answered(standing)
    end
    return { isActive = info.isActive, isEnabled = info.isEnabled, startTime = HARNESS.SECRET, duration = HARNESS.SECRET }
end

local priorNumSlots = C_Container.GetContainerNumSlots
C_Container.GetContainerNumSlots = function(bag)
    if bag == 0 then
        HARNESS.bagWalks = HARNESS.bagWalks + 1
    end
    if HARNESS.bagsWord then
        return answered(HARNESS.bagsWord)
    end
    return priorNumSlots(bag)
end

local priorItemUse = C_Item.GetItemSpell
C_Item.GetItemSpell = function(id)
    if HARNESS.usesWord and HARNESS.consumables[id] then
        return answered(HARNESS.usesWord)
    end
    return priorItemUse(id)
end

-- An item's tooltip ---------------------------------------------------------------------------------------------------

HARNESS.tips, HARNESS.tipReads = {}, 0

local function tipOf(itemId)
    HARNESS.tipReads = HARNESS.tipReads + 1
    local lines = itemId and HARNESS.tips[itemId]
    if type(lines) ~= "table" then
        return answered(lines)
    end
    return { lines = lines }
end

C_TooltipInfo.GetInventoryItem = function(unit, slot)
    assert(unit == "player", "only the player's own are asked for")
    return tipOf(HARNESS.equipped[slot])
end
C_TooltipInfo.GetBagItem = function(bag, slot)
    return tipOf(HARNESS.carried[bag] and HARNESS.carried[bag][slot])
end

HARNESS.pointer = { 100, 100 }
function GetCursorPosition()
    if HARNESS.pointerWord then
        return answered(HARNESS.pointerWord)
    end
    return HARNESS.pointer[1], HARNESS.pointer[2]
end

WorldFrame = WorldFrame or CreateFrame("Frame", "WorldFrame")

-- What the mouse is on: what lies on top, or else every frame under it that takes the mouse, or else the world.
function GetMouseFoci()
    if HARNESS.fociWord then
        return answered(HARNESS.fociWord)
    elseif HARNESS.covering then
        return { HARNESS.covering }
    end
    local foci = {}
    for frame, over in pairs(HARNESS.mouseOver) do
        if over and frame.mouse then
            foci[#foci + 1] = frame
        end
    end
    return #foci > 0 and foci or { WorldFrame }
end

-- Animation ---------------------------------------------------------------------------------------------------------------

HARNESS.animationGroups = {}

local function newAnimation(kind)
    local animation = { kind = kind }
    function animation:SetFromAlpha(alpha) self.from = alpha end
    function animation:SetToAlpha(alpha) self.to = alpha end
    function animation:SetDuration(seconds) self.seconds = seconds end
    return animation
end

local function newGroup(owner)
    local group = { owner = owner, playing = false, plays = 0, animations = {} }
    function group:SetLooping(looping) self.looping = looping end
    function group:CreateAnimation(kind)
        local animation = newAnimation(kind)
        self.animations[#self.animations + 1] = animation
        return animation
    end
    function group:Play()
        self.playing, self.plays = true, self.plays + 1
    end
    function group:Stop() self.playing = false end
    HARNESS.animationGroups[#HARNESS.animationGroups + 1] = group
    return group
end

local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    local priorCreateTexture = frame.CreateTexture
    rawset(frame, "CreateAnimationGroup", newGroup)
    rawset(frame, "CreateTexture", function(self, ...)
        local texture = priorCreateTexture(self, ...)
        if not HARNESS.withoutAnimations then
            rawset(texture, "CreateAnimationGroup", newGroup)
        end
        return texture
    end)
    return frame
end
