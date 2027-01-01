-- Offline stand-ins for Phase 32 (Architecture/20270101-Phase32.md section 16.1). Loaded after stubs31.lua for every
-- session. Everything here wraps or adds; no older stub answers differently. The player stays the warlock of
-- stubs17.lua, so in an older session the posture gauge and the fight log are unavailable, and the runner markers run.
--
-- Knobs, by subject:
--
--   HARNESS.hidden(value)            a hidden value of its own: it raises on every use Lua can trap, and the client's
--                                    predicates know it. HARNESS.SECRET is one value, and a check here must know what
--                                    a frame was lit with; HARNESS.revealed(value) tells
--   HARNESS.drawRefused              UnitHealthPercent raises
--
--   HARNESS.learn(id, name, cost, range, entry)   a spell in the book, its mana and its yards. entry overrides fields of
--                                    its spellbook entry: { itemType, isPassive, isOffSpec }
--   HARNESS.paladin()                the player a paladin with the user's ranks; before the addon loads
--   HARNESS.bookHidden               the spellbook's three functions answer a hidden value
--   HARNESS.manaNow                  what the player has; IsSpellUsable's second answer follows from it
--   HARNESS.usable                   IsSpellUsable's answers instead: "hidden", "nothing" or "raise"
--   HARNESS.cooldowns[id]            "own", "gcd", "hidden", "nothing" or "raise"; nil for a spell that is ready
--   HARNESS.itemsLoaded              whether the two range items answer
--   HARNESS.spellRange               IsSpellInRange's answers instead, by spell id: "nothing", "hidden" or "raise"
--
--   HARNESS.mob(token, fields)       a mob with a nameplate that attacks the player. fields overrides any of its unit's:
--                                    health (0 to 1), distance (yards), creatureType, npcId, spawn, guid, targetId, threat
--   HARNESS.kill(token)              its death and the end of its plate
--   HARNESS.flee(name)               the message that a mob of that name runs, as the client sends it
--   HARNESS.combat(on)               the player's combat, with its event
--   HARNESS.cast(id, aim)            a cast of the player's that is sent and succeeds, and its mana
--   HARNESS.instance, .locale, .playerDead        what IsInInstance, GetLocale and UnitIsDeadOrGhost answer
--   HARNESS.taken                    the meter's damage taken: a number, "hidden", "raise", or nil for nothing
--   HARNESS.realDates                date() reads the clock; else it is the one date of stubs.lua

-- Hidden values -------------------------------------------------------------------------------------------------

local hiddenValues = setmetatable({}, { __mode = "k" })

local function used()
    error("a hidden value was used", 2)
end

function HARNESS.hidden(value)
    local proxy = newproxy(true)
    local meta = getmetatable(proxy)
    for _, event in ipairs({ "__add", "__sub", "__mul", "__div", "__mod", "__pow", "__unm", "__concat", "__len", "__lt",
            "__le", "__index", "__newindex", "__call" }) do
        meta[event] = used
    end
    hiddenValues[proxy] = { value }
    return proxy
end

local function isHidden(value)
    return type(value) == "userdata" and hiddenValues[value] ~= nil
end

function HARNESS.revealed(value)
    if isHidden(value) then
        return hiddenValues[value][1]
    end
    return value
end
HARNESS.isHidden = isHidden

local priorIsSecret, priorCanAccess = issecretvalue, canaccessvalue
function issecretvalue(value)
    return priorIsSecret(value) or isHidden(value)
end
function canaccessvalue(value)
    return priorCanAccess(value) and not isHidden(value)
end

-- A knob's word as the client's answer.
local function answered(word)
    if word == "hidden" then
        return HARNESS.SECRET
    elseif word == "raise" then
        error("the client refused")
    end
    return nil
end

-- Curves ----------------------------------------------------------------------------------------------------------

Enum.LuaCurveType = { Linear = 0, Step = 1, Cosine = 2, Cubic = 3 }
HARNESS.curvesMade = 0

C_CurveUtil = {
    CreateCurve = function()
        HARNESS.curvesMade = HARNESS.curvesMade + 1
        local curve = { points = {} }
        function curve:SetType(curveType) self.type = curveType end
        function curve:AddPoint(x, y) self.points[#self.points + 1] = { x, y } end
        return curve
    end,
}

local function evaluate(curve, x)
    assert(curve.type == Enum.LuaCurveType.Linear, "the stub knows the type Linear alone")
    local points = curve.points
    if x <= points[1][1] then
        return points[1][2]
    end
    for index = 2, #points do
        local left, right = points[index - 1], points[index]
        if x <= right[1] then
            return left[2] + (right[2] - left[2]) * (x - left[1]) / (right[1] - left[1])
        end
    end
    return points[#points][2]
end

HARNESS.drawRefused = false
HARNESS.predictedAsked = {}
function UnitHealthPercent(token, usePredicted, curve)
    if HARNESS.drawRefused then
        error("the client refused")
    end
    HARNESS.predictedAsked[tostring(usePredicted)] = true
    local unit = HARNESS.resolve(token)
    return HARNESS.hidden(evaluate(curve, unit and unit.health or 1))
end

-- Units -----------------------------------------------------------------------------------------------------------

function UnitCreatureType(token)
    local unit = HARNESS.resolve(token)
    return unit and unit.creatureType or nil
end

HARNESS.instance, HARNESS.locale, HARNESS.playerDead = false, "enUS", false
function IsInInstance()
    return HARNESS.instance, HARNESS.instance and "party" or "none"
end
function GetLocale()
    return HARNESS.locale
end
function UnitIsDeadOrGhost()
    return HARNESS.playerDead
end

-- Spells ----------------------------------------------------------------------------------------------------------

HARNESS.spells, HARNESS.bookOrder = {}, {}
HARNESS.manaNow, HARNESS.cooldowns, HARNESS.spellRange = 2582, {}, {}
HARNESS.itemsLoaded = true

function HARNESS.learn(id, name, cost, range, entry)
    if not HARNESS.spells[id] then
        HARNESS.bookOrder[#HARNESS.bookOrder + 1] = id
    end
    HARNESS.spells[id] = { name = name, cost = cost, range = range, entry = entry or {} }
    HARNESS.spellCosts[id] = cost > 0 and { { type = 0, cost = cost, costPerSec = 0, requiredAuraID = 0 } } or nil
end

-- The user's ranks (Appendix A.2): id, name, mana, yards.
local PALADIN_RANKS = {
    { 635, "Holy Light", 35, 40 }, { 10329, "Holy Light", 580, 40 }, { 10328, "Holy Light", 465, 40 },
    { 19750, "Flash of Light", 35, 40 }, { 19942, "Flash of Light", 115, 40 }, { 1311606, "Holy Shock", 144, 20 },
    { 20929, "Holy Shock", 248, 20 }, { 853, "Hammer of Justice", 27, 10 }, { 10308, "Hammer of Justice", 90, 10 },
    { 24275, "Hammer of Wrath", 177, 30 }, { 24274, "Hammer of Wrath", 216, 30 }, { 20271, "Judgement", 76, 10 },
    { 20923, "Consecration", 235, 0 }, { 19746, "Concentration Aura", 0, 0 },
}
function HARNESS.paladin()
    HARNESS.playerClassFile = "PALADIN"
    for _, rank in ipairs(PALADIN_RANKS) do
        HARNESS.learn(rank[1], rank[2], rank[3], rank[4])
    end
end

C_Spell.GetSpellInfo = function(id)
    local spell = HARNESS.spells[id]
    return spell and { name = spell.name, spellID = id } or nil
end
C_Spell.IsSpellUsable = function(id)
    if HARNESS.usable then
        local answer = answered(HARNESS.usable)
        return answer, answer
    end
    local spell = HARNESS.spells[id]
    local lacks = spell ~= nil and HARNESS.manaNow < spell.cost
    return spell ~= nil and not lacks, lacks
end
C_Spell.GetSpellCooldown = function(id)
    local cooldown = HARNESS.cooldowns[id]
    if cooldown and cooldown ~= "own" and cooldown ~= "gcd" then
        return answered(cooldown)
    end
    return {
        isActive = cooldown ~= nil, isOnGCD = cooldown ~= nil and cooldown == "gcd" or nil, isEnabled = true,
        startTime = HARNESS.SECRET, duration = HARNESS.SECRET,
    }
end
C_Spell.IsSpellInRange = function(id, token)
    local unit, spell, word = HARNESS.resolve(token), HARNESS.spells[id], HARNESS.spellRange[id]
    if word then
        return answered(word)
    end
    if not unit or not spell then
        return nil
    end
    return (unit.distance or 3) <= spell.range
end

local RANGE_ITEMS = { [8149] = 5, [9606] = 10 }
C_Item = C_Item or {}
C_Item.IsItemInRange = function(id, token)
    local unit, range = HARNESS.resolve(token), RANGE_ITEMS[id]
    if not HARNESS.itemsLoaded or not unit or not range then
        return nil
    end
    return (unit.distance or 3) <= range
end

Enum.SpellBookSpellBank = { Player = 0, Pet = 1 }
Enum.SpellBookItemType = { None = 0, Spell = 1, FutureSpell = 2, PetAction = 3, Flyout = 4 }
HARNESS.bookReads = 0

-- Two lines, as the client's general and class lines are, so that an offset is used.
local function lineLength(line)
    local first = math.min(3, #HARNESS.bookOrder)
    return line == 1 and first or #HARNESS.bookOrder - first
end
C_SpellBook.GetNumSpellBookSkillLines = function()
    HARNESS.bookReads = HARNESS.bookReads + 1
    return HARNESS.bookHidden and HARNESS.SECRET or 2
end
C_SpellBook.GetSpellBookSkillLineInfo = function(line)
    return { name = "line " .. line, itemIndexOffset = line == 1 and 0 or lineLength(1), numSpellBookItems = lineLength(line) }
end
C_SpellBook.GetSpellBookItemInfo = function(slot, bank)
    local id = bank == Enum.SpellBookSpellBank.Player and HARNESS.bookOrder[slot]
    if not id then
        return nil
    end
    local spell = HARNESS.spells[id]
    local info = { spellID = id, actionID = id, name = spell.name, itemType = Enum.SpellBookItemType.Spell, isPassive = false,
        isOffSpec = false }
    for field, value in pairs(spell.entry) do
        info[field] = value
    end
    return info
end

-- Mobs and fights ---------------------------------------------------------------------------------------------------

local spawned = 0

function HARNESS.mob(token, fields)
    spawned = spawned + 1
    local unit = {
        canAttack = true, inCombat = true, reaction = 2, targetId = "player", name = "Vilebranch Soul Eater", level = 50,
        classification = "elite", creatureType = "Humanoid", health = 1, distance = 3, npcId = 2644, spawn = spawned,
    }
    for field, value in pairs(fields or {}) do
        unit[field] = value
    end
    if unit.guid == nil then
        unit.guid = HARNESS.creatureGuid(unit.npcId, unit.spawn)
    end
    HARNESS.guids[token] = unit.guid
    HARNESS.addPlate(token, unit, { 1, 0, 0 })
    return unit
end

function HARNESS.kill(token)
    local unit = HARNESS.units[token]
    unit.dead = true
    HARNESS.fire("UNIT_DIED", unit.guid)
    HARNESS.removePlate(token)
    HARNESS.guids[token] = nil
end

function HARNESS.flee(name)
    HARNESS.fire("CHAT_MSG_MONSTER_EMOTE", "%s attempts to run away in fear!", name, "", "", "", "", 0, 0, "", 0, 1, nil)
end

function HARNESS.combat(on)
    HARNESS.playerInCombat = on
    HARNESS.fire(on and "PLAYER_REGEN_DISABLED" or "PLAYER_REGEN_ENABLED")
end

function HARNESS.cast(id, aim)
    HARNESS.fire("UNIT_SPELLCAST_SENT", "player", aim, "cast", id)
    HARNESS.manaNow = HARNESS.manaNow - HARNESS.spells[id].cost
    HARNESS.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast", id)
end

-- The meter and the calendar -----------------------------------------------------------------------------------------

Enum.DamageMeterType.DamageTaken = 7
HARNESS.takenAsked = 0
local priorSessionSource = C_DamageMeter.GetCombatSessionSourceFromType
C_DamageMeter.GetCombatSessionSourceFromType = function(sessionType, meterType, ...)
    if meterType ~= Enum.DamageMeterType.DamageTaken then
        return priorSessionSource(sessionType, meterType, ...)
    end
    HARNESS.takenAsked = HARNESS.takenAsked + 1
    local taken = HARNESS.taken
    if taken == "raise" then
        error("the client refused")
    elseif taken == nil then
        return nil
    end
    return { totalAmount = taken == "hidden" and HARNESS.hidden(1) or taken, combatSpells = {} }
end

-- UTC, so that a check says the same everywhere.
local priorDate = date
function date(wanted, at)
    if not HARNESS.realDates then
        return priorDate(wanted, at)
    end
    return os.date("!" .. wanted, at or time())
end

-- A scaled frame gives its centre in units of its own, as the client does (premise SCALED-FRAME-CENTRE); and any frame
-- may take the wheel.
local priorCreateFrame = CreateFrame
function CreateFrame(...)
    local frame = priorCreateFrame(...)
    local centreOnScreen = frame.GetCenter
    rawset(frame, "GetCenter", function(self)
        local x, y = centreOnScreen(self)
        local scale = self.scale or 1
        if type(x) ~= "number" or not self.dragCenter then
            return x, y
        end
        return x / scale, y / scale
    end)
    rawset(frame, "EnableMouseWheel", function(self, value) self.mouseWheel = value end)
    return frame
end
