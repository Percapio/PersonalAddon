-- Core/HealingPotions.lua
-- The healing potions the player carries, and whether one can be drunk now (Architecture/20270101-Phase33.md section
-- 5.4). For the fight watch, which counts a ready one in what the player can take.
--
-- TOLD BY ITS USE. A healing potion's Use has the name of the client's own spell of that name, so this works in any
-- language, as the consumable macros tell one (Architecture/20261011-Phase16.md section 4.1).
--
-- IT ASKS THE SERVER FOR NOTHING. Both item-data events are synchronous, and Blizzard's listeners would run inside our
-- call (Architecture/PROJECT.md, Hazards). So an item whose data is not loaded is not asked about: it is looked at again
-- as the next fight opens.
--
-- "COULD NOT TELL" IS NEVER "HAS NONE" (README rule 10). Bags, a name or a Use that does not read leave it unknown
-- whether a potion is carried, and an unknown one counts as ready.
--
-- ONE THAT WAS DRUNK IS ONE LESS. The fight log asks that at the fight's end (20270101-Patch09.md section 4.1).

local ADDON_NAME, ns = ...

local HealingPotions = {}
ns.HealingPotions = HealingPotions

local type, pairs, ipairs, format, concat = type, pairs, ipairs, string.format, table.concat

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD
local TOOL_STATE = ns.FightScore.TOOL_STATE

local OWNER = "healingPotions"

-- bagsUnread counts a fight at whose opening it could not be told what is carried; potionUnread, a look at which none was
-- ready and one did not say.
local COUNTER_NAMES = { "bagsUnread", "potionUnread" }
HealingPotions.COUNTER_NAMES = COUNTER_NAMES

-- The bags beside the backpack, on a client that does not say how many.
local BAGS = 4

local state = {
    -- By item id: whether its Use is a healing potion's. Only answers are kept, and how many.
    isPotion = {},
    answers = 0,
    -- The ids of the potions that were in the bags as the fight opened, and whether something there could not be told.
    carried = {},
    unsure = false,
    -- By the same ids, how many there were of each, of those whose count read.
    opening = {},
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(OWNER), name)
end

local function apiFunction(namespace, name)
    local api = _G[namespace]
    return type(api) == "table" and api[name] or nil
end

local function bagCount()
    local inventory = type(_G.Constants) == "table" and _G.Constants.InventoryConstants
    return type(inventory) == "table" and inventory.NumBagSlots or BAGS
end

-- Whether an item is a healing potion: true, false, or nil while its data is not loaded or its Use is withheld.
-- post: an answer is kept for the UI load. At CLASSIFICATION_CACHE_CAPACITY answers all are forgotten and asked again, as
--       the consumable macros do
local function tell(itemId, potionUse)
    local known = state.isPotion[itemId]
    if known ~= nil then
        return known
    end
    local loadedKind, loaded = ClientRead.Call(apiFunction("C_Item", "IsItemDataCachedByID"), "boolean", itemId)
    if loadedKind ~= PLAIN or not loaded then
        return nil
    end
    -- The name of its Use is the first answer; an item that is loaded and has no Use answers nothing (premise
    -- ITEM-SPELL-RETURN-ORDER).
    local useKind, use = ClientRead.Call(apiFunction("C_Item", "GetItemSpell"), "string", itemId)
    if useKind == WITHHELD then
        return nil
    end
    if state.answers >= ns.CLASSIFICATION_CACHE_CAPACITY then
        state.isPotion, state.answers = {}, 0
    end
    local potion = useKind == PLAIN and use == potionUse
    state.isPotion[itemId], state.answers = potion, state.answers + 1
    return potion
end

local function readCount(itemId)
    return ClientRead.Call(apiFunction("C_Item", "GetItemCount"), "number", itemId)
end

-- Finds the healing potions the player carries, and counts them.
-- pre:  called as a fight opens, and only then
function HealingPotions.Refresh()
    local carried, unsure = {}, false
    local nameKind, potionUse = ClientRead.Call(apiFunction("C_Spell", "GetSpellName"), "string",
        ns.CONSUMABLE_REFERENCE_SPELLS.healingPotion)
    if nameKind ~= PLAIN then
        unsure = true
    else
        for bag = 0, bagCount() do
            local slotsKind, slots = ClientRead.Call(apiFunction("C_Container", "GetContainerNumSlots"), "number", bag)
            unsure = unsure or slotsKind ~= PLAIN
            for slot = 1, slotsKind == PLAIN and slots or 0 do
                -- An empty slot answers nothing.
                local idKind, itemId = ClientRead.Call(apiFunction("C_Container", "GetContainerItemID"), "number", bag, slot)
                local potion = idKind == PLAIN and tell(itemId, potionUse)
                if potion then
                    carried[itemId] = true
                end
                unsure = unsure or idKind == WITHHELD or potion == nil
            end
        end
    end
    local opening = {}
    for itemId in pairs(carried) do
        local countKind, count = readCount(itemId)
        opening[itemId] = countKind == PLAIN and count or nil
    end
    state.carried, state.unsure, state.opening = carried, unsure, opening
    if unsure then
        bump("bagsUnread")
    end
end

-- Whether a healing potion was drunk since the fight opened: fewer of one are carried than then. A count that does not read
-- is no fewer.
function HealingPotions.Drunk()
    for itemId, count in pairs(state.opening) do
        local kind, left = readCount(itemId)
        if kind == PLAIN and left < count then
            return true
        end
    end
    return false
end

-- How one kind of potion stands: ABSENT once the last is drunk.
local function standingOf(itemId)
    local countKind, count = readCount(itemId)
    if countKind ~= PLAIN then
        return TOOL_STATE.UNREAD
    elseif count <= 0 then
        return TOOL_STATE.ABSENT
    end
    -- Nothing, for an item that has no cooldown running (premise ITEM-COOLDOWN-INFO).
    local infoKind, info = ClientRead.Call(apiFunction("C_Spell", "GetItemCooldown"), "table", itemId)
    if infoKind == ABSENT then
        return TOOL_STATE.READY
    end
    local activeKind, active = ClientRead.Field(info, "isActive", "boolean")
    local enabledKind, enabled = ClientRead.Field(info, "isEnabled", "boolean")
    if infoKind ~= PLAIN or activeKind ~= PLAIN or enabledKind ~= PLAIN then
        return TOOL_STATE.UNREAD
    end
    -- One on hold until the fight ends is active no more than it is ready.
    return (active or not enabled) and TOOL_STATE.SPENT or TOOL_STATE.READY
end

-- Whether one can be drunk now.
-- post: READY when one of them can. Otherwise UNREAD when one did not say, counted, or when it could not be told at the
--       fight's opening what is carried, which was counted then; ABSENT when none is carried any more; and else SPENT
function HealingPotions.State()
    local unread, spent = false, false
    for itemId in pairs(state.carried) do
        local standing = standingOf(itemId)
        if standing == TOOL_STATE.READY then
            return standing
        end
        unread, spent = unread or standing == TOOL_STATE.UNREAD, spent or standing == TOOL_STATE.SPENT
    end
    if unread then
        bump("potionUnread")
    end
    if unread or state.unsure then
        return TOOL_STATE.UNREAD
    end
    return spent and TOOL_STATE.SPENT or TOOL_STATE.ABSENT
end

function HealingPotions.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

function HealingPotions.Inspect()
    return {
        carried = state.carried,
        unsure = state.unsure,
        answers = state.answers,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
