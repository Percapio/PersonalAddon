-- Core/CastCost.lua
-- What a cast of the player's costs: an amount of mana, nothing, or that the client will not say
-- (Architecture/20261021-Phase20.md section 2.3).
--
-- Moved out of Features/FiveSecondRule.lua when the fight log and the paladin's kit came to ask it too
-- (Architecture/20270101-Phase32.md section 4.1). The amount is new: the five-second rule needs the kind alone.
-- Nothing is counted or kept here. What an Unknown means is each caller's to say.

local ADDON_NAME, ns = ...

local CastCost = {}
ns.CastCost = CastCost

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD
local MANA = ns.POWER_TYPE_MANA

local PRICE = { COSTS_MANA = "CostsMana", FREE = "Free", UNKNOWN = "Unknown" }
CastCost.PRICE = PRICE

-- Why a price is Unknown.
local REASON = {
    API_MISSING = "ApiMissing",
    CALL_FAILED = "CallFailed",
    WITHHELD = "Withheld",
    ENTRY_UNREADABLE = "EntryUnreadable",
}
CastCost.REASON = REASON

local MANA_ENTRY = { NOT_MANA = "NotMana", MANA = "Mana", UNREADABLE = "Unreadable" }

-- No real cost answer has more than a handful of entries; this only bounds the walk
-- if a client table answers every index.
local COST_ENTRY_LIMIT = 16

local function costLookup()
    return (C_Spell and C_Spell.GetSpellPowerCost) or _G.GetSpellPowerCost
end

-- One cost entry, field by field through ClientRead. Returns the kind and, for MANA,
-- whether any of its cost is above zero, whether it applies, and its cost, 0 when only
-- its cost per second is known. Applicability is part of the MANA test, so a hidden
-- aura field is "could not tell", never "free" (Phase 20 audit, finding 3): a non-zero
-- requiredAuraID needs hasRequiredAura to read Plain.
local function readManaEntry(entry)
    local typeKind, powerType = ClientRead.Field(entry, "type", "number")
    if typeKind == WITHHELD then
        return MANA_ENTRY.UNREADABLE
    end
    if typeKind ~= PLAIN or powerType ~= MANA then
        return MANA_ENTRY.NOT_MANA
    end
    local costKind, cost = ClientRead.Field(entry, "cost", "number")
    local perSecondKind, perSecond = ClientRead.Field(entry, "costPerSec", "number")
    local auraKind, auraId = ClientRead.Field(entry, "requiredAuraID", "number")
    if costKind == WITHHELD or perSecondKind == WITHHELD or auraKind == WITHHELD then
        return MANA_ENTRY.UNREADABLE
    end
    local applies = true
    if auraKind == PLAIN and auraId ~= 0 then
        local hasKind, has = ClientRead.Field(entry, "hasRequiredAura", "boolean")
        if hasKind ~= PLAIN then
            return MANA_ENTRY.UNREADABLE
        end
        applies = (has == true)
    end
    local positive = ((costKind == PLAIN) and cost > 0)
        or ((perSecondKind == PLAIN) and perSecond > 0)
    return MANA_ENTRY.MANA, positive, applies, costKind == PLAIN and cost or 0
end

-- What one successful cast of the player's cost.
-- pre:  spellId read Plain
-- post: FREE when the client answers nothing, its documented answer for no cost, or when no entry is mana above 0
--       that applies; COSTS_MANA and the amount when one is; UNKNOWN and one of REASON otherwise
function CastCost.Price(spellId)
    local kind, costs = ClientRead.Call(costLookup(), "table", spellId)
    if kind == ABSENT then
        return PRICE.FREE
    end
    if kind ~= PLAIN then
        if costs == ClientRead.UNAVAILABLE then
            return PRICE.UNKNOWN, REASON.API_MISSING
        end
        if costs == ClientRead.CALL_FAILED then
            return PRICE.UNKNOWN, REASON.CALL_FAILED
        end
        return PRICE.UNKNOWN, REASON.WITHHELD
    end

    -- A table carrying type or cost at its top level is one entry, the shape the
    -- pre-Phase-20 code already tolerated; otherwise its array part.
    local topType = ClientRead.Field(costs, "type", "number")
    local topCost = ClientRead.Field(costs, "cost", "number")
    if topType ~= ABSENT or topCost ~= ABSENT then
        local entryKind, positive, applies, amount = readManaEntry(costs)
        if entryKind == MANA_ENTRY.UNREADABLE then
            return PRICE.UNKNOWN, REASON.ENTRY_UNREADABLE
        end
        if entryKind == MANA_ENTRY.MANA and positive and applies then
            return PRICE.COSTS_MANA, amount
        end
        return PRICE.FREE
    end

    for index = 1, COST_ENTRY_LIMIT do
        local slotKind, entry = ClientRead.Field(costs, index, "table")
        if slotKind == ABSENT then
            break
        end
        if slotKind ~= PLAIN then
            return PRICE.UNKNOWN, REASON.ENTRY_UNREADABLE
        end
        local entryKind, positive, applies, amount = readManaEntry(entry)
        if entryKind == MANA_ENTRY.UNREADABLE then
            return PRICE.UNKNOWN, REASON.ENTRY_UNREADABLE
        end
        if entryKind == MANA_ENTRY.MANA and positive and applies then
            return PRICE.COSTS_MANA, amount
        end
    end
    return PRICE.FREE
end
