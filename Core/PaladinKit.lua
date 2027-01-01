-- Core/PaladinKit.lua
-- A paladin's heals and hammers, for the fight watch, the posture gauge and the fight log: whether the player is low
-- on mana, whether an answer to a runner is ready, and what a cast's mana went on
-- (Architecture/20270101-Phase32.md section 5).
--
-- LOW ON MANA, WITHOUT READING MANA. The player's mana is secret, in a fight and out of one. But the client says in the
-- open whether a spell lacks nothing but its power (premise USABLE-SAYS-SHORT-OF-POWER). Asked of the costliest Holy
-- Light, that is one line drawn across the hidden bar (D5).
--
-- A FAMILY, NOT A RANK. A spell is known by one id of the client's and its ranks by name, so a rank learned later needs
-- no change here. The book also lists ranks that are not learned yet: those are of another kind, and are no ranks of
-- the player's (premise SPELLBOOK-KINDS).
--
-- UNREAD RAISES NO ALARM, AND ENDS NONE. A look at which the client hides its answer is Unread, which the gauge draws
-- as an ordinary one. Once the player is known to be low, an unread look leaves it so.
--
-- Another class has none of these spells: it is never low, has no answer, and every cast of its is Offence. The
-- distance alone is read for everybody.

local ADDON_NAME, ns = ...

local PaladinKit = {}
ns.PaladinKit = PaladinKit

local type, pairs, ipairs, format, concat = type, pairs, ipairs, string.format, table.concat

local ClientRead = ns.ClientRead
local PLAIN, ABSENT = ClientRead.PLAIN, ClientRead.ABSENT
local PRICE = ns.CastCost.PRICE

local OWNER = "paladinKit"
local CLASS = "PALADIN"

-- The keys of ns.PALADIN_SPELLS.
local FAMILY = {
    HOLY_LIGHT = "HolyLight",
    FLASH_OF_LIGHT = "FlashOfLight",
    HOLY_SHOCK = "HolyShock",
    HAMMER_OF_JUSTICE = "HammerOfJustice",
    HAMMER_OF_WRATH = "HammerOfWrath",
    JUDGEMENT = "Judgement",
}
PaladinKit.FAMILY = FAMILY
-- The order /pa gauge names them in.
local FAMILIES = {
    FAMILY.HOLY_LIGHT, FAMILY.FLASH_OF_LIGHT, FAMILY.HOLY_SHOCK, FAMILY.HAMMER_OF_JUSTICE, FAMILY.HAMMER_OF_WRATH,
    FAMILY.JUDGEMENT,
}

local MANA = { ENOUGH = "Enough", LOW = "Low", UNREAD = "Unread" }
local ANSWER = { READY = "Ready", NONE = "None", UNREAD = "Unread" }
local USE = { OFFENCE = "Offence", HEAL = "Heal", HAMMER = "Hammer" }
PaladinKit.MANA = MANA
PaladinKit.ANSWER = ANSWER
PaladinKit.USE = USE

local COUNTER_NAMES = { "bookUnread", "namesUnread", "manaUnread", "answerUnread" }
PaladinKit.COUNTER_NAMES = COUNTER_NAMES

-- What a rank without a price is compared by: below a free one.
local NO_PRICE = -1

local state = {
    -- Whether the spellbook may have changed since it was last read.
    stale = true,
    -- By family: the costliest rank the player can cast, and what it costs, or NO_PRICE.
    costliest = {},
    cost = {},
    -- By spell id: the family of every rank the player can cast.
    familyOf = {},
    -- Low on mana, and since when the heal has been affordable again, nil while it is not.
    low = false,
    enoughSince = nil,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(OWNER), name)
end

local function apiFunction(namespace, name)
    local api = _G[namespace]
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- Whose it is (section 5.1) -----------------------------------------------------------------------------------

-- Whether the player is a paladin; with a no, why. The class's file name is UnitClass's second answer (premise
-- UNIT-CLASS-ORDER).
function PaladinKit.IsPaladin()
    local kind, class = ClientRead.CallNth(_G.UnitClass, 2, "string", "player")
    if kind ~= PLAIN then
        return false, "this client does not say your class"
    end
    if class ~= CLASS then
        return false, "for paladins only, for now"
    end
    return true
end

-- The spellbook (section 5.2) -----------------------------------------------------------------------------------

-- A spell's name, without its rank; nil when it does not read (premise SPELL-INFO-NAME).
local function readName(spellId)
    local infoKind, info = ClientRead.Call(apiFunction("C_Spell", "GetSpellInfo"), "table", spellId)
    if infoKind ~= PLAIN then
        return nil
    end
    local nameKind, name = ClientRead.Field(info, "name", "string")
    return nameKind == PLAIN and name or nil
end

-- The spell of an entry the player can cast, as { spellId, name }, or nil (premises SPELLBOOK-ITEM-FIELDS and
-- SPELLBOOK-KINDS). The name is the spell's own, as the live run read it, and not the entry's.
local function readEntry(slot, bank, spellKind)
    local itemKind, item = ClientRead.Call(apiFunction("C_SpellBook", "GetSpellBookItemInfo"), "table", slot, bank)
    if itemKind ~= PLAIN then
        return nil
    end
    local typeKind, itemType = ClientRead.Field(item, "itemType", "number")
    local passiveKind, passive = ClientRead.Field(item, "isPassive", "boolean")
    local elsewhereKind, elsewhere = ClientRead.Field(item, "isOffSpec", "boolean")
    if typeKind ~= PLAIN or itemType ~= spellKind or passiveKind ~= PLAIN or passive
            or elsewhereKind ~= PLAIN or elsewhere then
        return nil
    end
    local idKind, spellId = ClientRead.Field(item, "spellID", "number")
    local name = idKind == PLAIN and readName(spellId)
    return name and { spellId = spellId, name = name } or nil
end

-- Every entry the player can cast, in the book's order; nil when the book does not read.
local function readBook()
    local enum = type(_G.Enum) == "table" and _G.Enum or {}
    local bank = type(enum.SpellBookSpellBank) == "table" and enum.SpellBookSpellBank.Player
    local spellKind = type(enum.SpellBookItemType) == "table" and enum.SpellBookItemType.Spell
    local linesKind, lineCount = ClientRead.Call(apiFunction("C_SpellBook", "GetNumSpellBookSkillLines"), "number")
    if not bank or not spellKind or linesKind ~= PLAIN then
        return nil
    end
    local entries, read = {}, 0
    for line = 1, lineCount do
        local lineKind, info = ClientRead.Call(apiFunction("C_SpellBook", "GetSpellBookSkillLineInfo"), "table", line)
        local offsetKind, offset = ClientRead.Field(info, "itemIndexOffset", "number")
        local countKind, count = ClientRead.Field(info, "numSpellBookItems", "number")
        if lineKind == PLAIN and offsetKind == PLAIN and countKind == PLAIN then
            for slot = offset + 1, offset + count do
                if read >= ns.SPELLBOOK_ENTRIES_MAXIMUM then
                    return entries
                end
                read = read + 1
                entries[#entries + 1] = readEntry(slot, bank, spellKind)
            end
        end
    end
    return entries
end

-- What ranks are compared by: an amount of mana by its size, a free spell 0, one without a price below both.
local function costOf(spellId)
    local price, amount = ns.CastCost.Price(spellId)
    if price == PRICE.COSTS_MANA then
        return amount
    end
    return price == PRICE.FREE and 0 or NO_PRICE
end

-- Finds the player's ranks of each family.
-- post: a family's name is that of its base spell, and every entry of that name is a rank of it. The costliest is the
--       first in the book among equals, so a family without prices is known all the same. A name that does not read,
--       namesUnread, leaves the kit stale. A book that does not read, or is empty as it can be at login, bookUnread,
--       changes nothing and leaves it stale
local function resolve()
    local entries = readBook()
    if not entries or #entries == 0 then
        bump("bookUnread")
        return
    end
    local costliest, cost, familyOf, complete = {}, {}, {}, true
    for family, baseSpell in pairs(ns.PALADIN_SPELLS) do
        local name = readName(baseSpell)
        if name then
            for _, entry in ipairs(entries) do
                if entry.name == name then
                    local entryCost = costOf(entry.spellId)
                    familyOf[entry.spellId] = family
                    if not costliest[family] or entryCost > cost[family] then
                        costliest[family], cost[family] = entry.spellId, entryCost
                    end
                end
            end
        else
            complete = false
            bump("namesUnread")
        end
    end
    state.costliest, state.cost, state.familyOf, state.stale = costliest, cost, familyOf, not complete
end

-- From SPELLS_CHANGED, which reads nothing itself.
function PaladinKit.MarkStale()
    state.stale = true
end

-- Reads the book again when it may have changed: as the watch is first followed, at a fight's first look and at its
-- end, and never in between.
function PaladinKit.Refresh()
    if state.stale then
        resolve()
    end
end

-- What it answers (section 5.3) ---------------------------------------------------------------------------------

-- Whether a spell lacks its power: true, false, or nil when the client does not say.
local function lacksMana(spellId)
    local kind, lacks = ClientRead.CallNth(apiFunction("C_Spell", "IsSpellUsable"), 2, "boolean", spellId)
    if kind ~= PLAIN then
        return nil
    end
    return lacks
end

function PaladinKit.BeginFight()
    state.low, state.enoughSince = false, nil
end

-- Whether the player is low on mana.
-- pre:  asked once a look
-- post: LOW from the first look at which the costliest Holy Light lacks its power, until it has lacked it at no look
--       for LOW_MANA_OVER_SECONDS: without that the pips flickered in the recorded fights. An unread look is counted
--       and starts those seconds over; it answers LOW while the player is low, else UNREAD. UNREAD too, uncounted,
--       without a Holy Light that has a price: any other line would be a guess
function PaladinKit.Mana(now)
    local heal = state.costliest[FAMILY.HOLY_LIGHT]
    if not heal or state.cost[FAMILY.HOLY_LIGHT] == NO_PRICE then
        return MANA.UNREAD
    end
    local lacks = lacksMana(heal)
    if lacks == nil then
        bump("manaUnread")
        state.enoughSince = nil
        return state.low and MANA.LOW or MANA.UNREAD
    end
    if lacks then
        state.low, state.enoughSince = true, nil
    elseif state.low then
        state.enoughSince = state.enoughSince or now
        if now - state.enoughSince >= ns.LOW_MANA_OVER_SECONDS then
            state.low, state.enoughSince = false, nil
        end
    end
    return state.low and MANA.LOW or MANA.ENOUGH
end

-- Whether a hammer could be cast now but for its target: true, false, or nil when the client does not say. Its own
-- cooldown is running when isActive is true and isOnGCD is not; neither is ever secret (premise
-- COOLDOWN-ACTIVE-NEVER-SECRET), and the cooldown's times always are.
local function isReady(spellId)
    local kind, cooldown = ClientRead.Call(apiFunction("C_Spell", "GetSpellCooldown"), "table", spellId)
    if kind ~= PLAIN then
        return nil
    end
    local activeKind, active = ClientRead.Field(cooldown, "isActive", "boolean")
    if activeKind ~= PLAIN then
        return nil
    end
    if active then
        local globalKind, onGlobal = ClientRead.Field(cooldown, "isOnGCD", "boolean")
        if globalKind ~= PLAIN or not onGlobal then
            return false
        end
    end
    local lacks = lacksMana(spellId)
    if lacks == nil then
        return nil
    end
    return not lacks
end

-- Whether the player can answer a runner now: with Hammer of Wrath, or with Hammer of Justice while the runner is not
-- known to be out of its reach.
-- post: UNREAD when neither is ready and one that could have been did not read, counted; and uncounted for a player who
--       knows neither
function PaladinKit.Answer(runnerInReach)
    local stun, execute = state.costliest[FAMILY.HAMMER_OF_JUSTICE], state.costliest[FAMILY.HAMMER_OF_WRATH]
    if not stun and not execute then
        return ANSWER.UNREAD
    end
    local hammers, unread = { execute }, false
    if stun and runnerInReach ~= false then
        hammers[#hammers + 1] = stun
    end
    for _, hammer in ipairs(hammers) do
        local hammerReady = isReady(hammer)
        if hammerReady then
            return ANSWER.READY
        end
        unread = unread or hammerReady == nil
    end
    if unread then
        bump("answerUnread")
        return ANSWER.UNREAD
    end
    return ANSWER.NONE
end

-- Whether a mob is within the stun's reach of 10 yards, for every class, as a ClientRead reading.
--
-- Two items say it, of 5 and 10 yards, that nobody has to carry: what the live run asked, in its order, and it answered
-- every time (section 3.2). An item the client has not loaded may say nothing, and is not asked for (Phase 25 D16); the
-- player's own attacks of 10 yards stand in then. ABSENT when nothing says it.
function PaladinKit.InReach(unitToken)
    local isItemInRange, isSpellInRange = apiFunction("C_Item", "IsItemInRange"), apiFunction("C_Spell", "IsSpellInRange")
    local kind, within
    for _, itemId in ipairs(ns.REACH_ITEMS) do
        kind, within = ClientRead.Call(isItemInRange, "boolean", itemId, unitToken)
        if kind == PLAIN and within then
            return PLAIN, true
        end
    end
    if kind == PLAIN then
        return PLAIN, false
    end
    for _, family in ipairs({ FAMILY.HAMMER_OF_JUSTICE, FAMILY.JUDGEMENT }) do
        local spellId = state.costliest[family]
        if spellId then
            kind, within = ClientRead.Call(isSpellInRange, "boolean", spellId, unitToken)
            if kind == PLAIN then
                return PLAIN, within
            end
        end
    end
    return ABSENT
end

-- What a cast's mana went on. Any rank counts, not the costliest alone.
function PaladinKit.UseOf(spellId, aimedAtPlayer)
    local family = state.familyOf[spellId]
    if family == FAMILY.HOLY_LIGHT or family == FAMILY.FLASH_OF_LIGHT
            or (family == FAMILY.HOLY_SHOCK and aimedAtPlayer) then
        return USE.HEAL
    end
    if family == FAMILY.HAMMER_OF_JUSTICE or family == FAMILY.HAMMER_OF_WRATH then
        return USE.HAMMER
    end
    return USE.OFFENCE
end

-- Whether a spell is a Holy Shock, which heals or harms by whom it is aimed at.
function PaladinKit.IsShock(spellId)
    return state.familyOf[spellId] == FAMILY.HOLY_SHOCK
end

-- /pa gauge (section 12) ------------------------------------------------------------------------------------------

-- Each family's costliest rank and its cost, as the last read of the book left them. Asks the client nothing.
function PaladinKit.Describe()
    local parts = {}
    for index, family in ipairs(FAMILIES) do
        local spellId, cost = state.costliest[family], state.cost[family]
        parts[index] = format("%s %s", family, not spellId and "not known"
            or cost == NO_PRICE and format("%d, no price", spellId) or format("%d for %d", spellId, cost))
    end
    return concat(parts, "; ") .. (state.stale and " (to be read again)" or "")
end

function PaladinKit.CounterLine()
    local values, parts = ns.Diagnostics.CountersFor(OWNER), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

function PaladinKit.Inspect()
    return {
        stale = state.stale,
        costliest = state.costliest,
        cost = state.cost,
        familyOf = state.familyOf,
        low = state.low,
        enoughSince = state.enoughSince,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
