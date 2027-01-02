-- Core/PaladinKit.lua
-- A paladin's heals, hammers and shields, for the fight watch, the posture gauge and the fight log: whether the player is
-- low on mana, which tools are left, which of them gets the player away, whether Hammer of Wrath can finish the target,
-- and what a cast's mana went on (Architecture/20270101-Phase32.md section 5; 20270101-Phase33.md section 5).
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
-- as an ordinary one. Once the player is known to be low, an unread look leaves it so. A tool that does not read counts
-- as ready.
--
-- A TOOL IS SPENT AFTER TWO SECONDS. The client sometimes takes the global cooldown for a spell's own, and then every
-- tool would look spent at once. So one is spent only when it has read so for TOOL_SETTLE_SECONDS, or when its own cast
-- was just seen (D12). Nothing looks between two fights, so no such wait outlives one.
--
-- ONE SHIELD AT A TIME. Four spells bring Forbearance, under which none of them can be cast. The player's auras are
-- secret in a fight and the player's own casts are not, so its seconds are counted from the cast (D10).
--
-- Another class has none of these spells: it is never low, its tools are Absent, and every cast of its is Offence. The
-- distance alone is read for everybody.

local ADDON_NAME, ns = ...

local PaladinKit = {}
ns.PaladinKit = PaladinKit

local type, pairs, ipairs, format, concat, max = type, pairs, ipairs, string.format, table.concat, math.max

local ClientRead = ns.ClientRead
local PLAIN, ABSENT = ClientRead.PLAIN, ClientRead.ABSENT
local PRICE = ns.CastCost.PRICE
local MANA, TOOL, TOOL_STATE = ns.FightScore.MANA, ns.FightScore.TOOL, ns.FightScore.TOOL_STATE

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
    LAY_ON_HANDS = "LayOnHands",
    DIVINE_SHIELD = "DivineShield",
    BLESSING_OF_PROTECTION = "BlessingOfProtection",
    DIVINE_PROTECTION = "DivineProtection",
    TEMPLARS_BULWARK = "TemplarsBulwark",
    BLESSING_OF_FREEDOM = "BlessingOfFreedom",
}
PaladinKit.FAMILY = FAMILY
-- The order /pa gauge names them in.
local FAMILIES = {
    FAMILY.HOLY_LIGHT, FAMILY.FLASH_OF_LIGHT, FAMILY.HOLY_SHOCK, FAMILY.HAMMER_OF_JUSTICE, FAMILY.HAMMER_OF_WRATH,
    FAMILY.JUDGEMENT, FAMILY.LAY_ON_HANDS, FAMILY.DIVINE_SHIELD, FAMILY.BLESSING_OF_PROTECTION, FAMILY.DIVINE_PROTECTION,
    FAMILY.TEMPLARS_BULWARK, FAMILY.BLESSING_OF_FREEDOM,
}
-- The four that bring Forbearance, and cannot be cast under it.
local SHIELDS = {
    FAMILY.DIVINE_SHIELD, FAMILY.BLESSING_OF_PROTECTION, FAMILY.DIVINE_PROTECTION, FAMILY.TEMPLARS_BULWARK,
}
-- What gets the player away, the best first (D16).
local ESCAPES = {
    FAMILY.DIVINE_SHIELD, FAMILY.BLESSING_OF_PROTECTION, FAMILY.DIVINE_PROTECTION, FAMILY.TEMPLARS_BULWARK,
    FAMILY.BLESSING_OF_FREEDOM, FAMILY.HAMMER_OF_JUSTICE,
}
local IS_SHIELD, IS_TOOL = {}, { [FAMILY.LAY_ON_HANDS] = true }
for _, family in ipairs(SHIELDS) do
    IS_SHIELD[family] = true
end
for _, family in ipairs(ESCAPES) do
    IS_TOOL[family] = true
end
-- Which of the limit's tools a family is; the others get the player away, and hold no share.
local LIMIT_TOOL = { [FAMILY.LAY_ON_HANDS] = TOOL.LAY_ON_HANDS, [FAMILY.HAMMER_OF_JUSTICE] = TOOL.STUN }
for _, family in ipairs(SHIELDS) do
    LIMIT_TOOL[family] = TOOL.SHIELD
end

local USE = { OFFENCE = "Offence", HEAL = "Heal", HAMMER = "Hammer" }
PaladinKit.MANA = MANA
PaladinKit.USE = USE

local COUNTER_NAMES = { "bookUnread", "namesUnread", "manaUnread", "toolUnread", "executeUnread" }
PaladinKit.COUNTER_NAMES = COUNTER_NAMES

-- What a rank without a price is compared by: below a free one.
local NO_PRICE = -1

local state = {
    -- Whether the spellbook may have changed since it was last read.
    stale = true,
    -- By family: the costliest rank the player can cast, what it costs, or NO_PRICE, and the spell's name.
    costliest = {},
    cost = {},
    name = {},
    -- By spell id: the family of every rank the player can cast.
    familyOf = {},
    -- Low on mana, and since when the heal has been affordable again, nil while it is not.
    low = false,
    enoughSince = nil,
    -- By family, of the tools: since when it has read spent in this fight, and when its own cast was last seen.
    spentSince = {},
    castAt = {},
    -- Until when Forbearance runs.
    forbearanceUntil = 0,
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
    local costliest, cost, names, familyOf, complete = {}, {}, {}, {}, true
    for family, baseSpell in pairs(ns.PALADIN_SPELLS) do
        local name = readName(baseSpell)
        if name then
            for _, entry in ipairs(entries) do
                if entry.name == name then
                    local entryCost = costOf(entry.spellId)
                    familyOf[entry.spellId] = family
                    if not costliest[family] or entryCost > cost[family] then
                        costliest[family], cost[family], names[family] = entry.spellId, entryCost, name
                    end
                end
            end
        else
            complete = false
            bump("namesUnread")
        end
    end
    state.costliest, state.cost, state.name, state.familyOf = costliest, cost, names, familyOf
    state.stale = not complete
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

-- Whatever read spent at the last look of another fight may have recovered since, with nobody looking.
function PaladinKit.BeginFight()
    state.low, state.enoughSince = false, nil
    state.spentSince = {}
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

-- Whether a spell's own cooldown runs: true, false, or nil when the client does not say. It does when isActive is true and
-- isOnGCD is not; neither is ever secret (premise COOLDOWN-ACTIVE-NEVER-SECRET), and the cooldown's times always are. The
-- second can be nil under the global cooldown, which then looks like the spell's own (section 3.3 of Phase 33).
local function onOwnCooldown(spellId)
    local kind, cooldown = ClientRead.Call(apiFunction("C_Spell", "GetSpellCooldown"), "table", spellId)
    if kind ~= PLAIN then
        return nil
    end
    local activeKind, active = ClientRead.Field(cooldown, "isActive", "boolean")
    if activeKind ~= PLAIN then
        return nil
    end
    local globalKind, onGlobal = ClientRead.Field(cooldown, "isOnGCD", "boolean")
    return active and not (globalKind == PLAIN and onGlobal)
end

-- Whether a spell could be cast now but for its target: true, false, or nil when the client does not say.
local function isReady(spellId)
    local recovering = onOwnCooldown(spellId)
    if recovering == nil then
        return nil
    elseif recovering then
        return false
    end
    local lacks = lacksMana(spellId)
    if lacks == nil then
        return nil
    end
    return not lacks
end

-- The tools (20270101-Phase33.md section 5.2) ----------------------------------------------------------------------

-- Whether one family's spell can be had now.
-- pre:  asked once a look, after BeginFight
-- post: ABSENT when the player knows none of its spells. READY as soon as it reads so, which ends its wait. SPENT when it
--       has read spent at every look for TOOL_SETTLE_SECONDS, or reads so with its own cast seen within
--       TOOL_NOTED_SECONDS, which is sooner than any tool recovers; until then READY. UNREAD, counted, when the client
--       does not say, and a wait begins anew after it: that was no look at which the tool was spent
local function toolState(family, now)
    local spellId = state.costliest[family]
    if not spellId then
        return TOOL_STATE.ABSENT
    end
    local ready = isReady(spellId)
    if ready == nil then
        bump("toolUnread")
        state.spentSince[family] = nil
        return TOOL_STATE.UNREAD
    elseif ready then
        state.spentSince[family] = nil
        return TOOL_STATE.READY
    end
    local since, castAt = state.spentSince[family] or now, state.castAt[family]
    state.spentSince[family] = since
    local settled = now - since >= ns.TOOL_SETTLE_SECONDS
    local noted = castAt ~= nil and now - castAt < ns.TOOL_NOTED_SECONDS
    return (settled or noted) and TOOL_STATE.SPENT or TOOL_STATE.READY
end

-- The seconds Forbearance has left; 0 when it does not run.
function PaladinKit.ForbearanceLeft(now)
    return max(0, state.forbearanceUntil - now)
end

-- How the four shields stand as one: only one of them can be cast in Forbearance's time.
local function shieldState(standings, forbearing)
    local any, unread = false, false
    for _, family in ipairs(SHIELDS) do
        local standing = standings[family]
        if standing == TOOL_STATE.READY then
            return forbearing and TOOL_STATE.WAITING or standing
        end
        any, unread = any or standing ~= TOOL_STATE.ABSENT, unread or standing == TOOL_STATE.UNREAD
    end
    if unread then
        return TOOL_STATE.UNREAD
    end
    return any and TOOL_STATE.SPENT or TOOL_STATE.ABSENT
end

-- The name of the first escape that is ready, no shield under Forbearance; nil without one.
local function firstEscape(isStanding, forbearing)
    for _, family in ipairs(ESCAPES) do
        if not (forbearing and IS_SHIELD[family]) and isStanding(family) then
            return state.name[family]
        end
    end
    return nil
end

-- Everything that what the player can take, and RUN, hang on: { mana, tools, escape }, by FightScore.MANA, .TOOL and
-- .TOOL_STATE.
-- pre:  asked once a look, by the watch
function PaladinKit.Readiness(now)
    local standings, forbearing = {}, PaladinKit.ForbearanceLeft(now) > 0
    for family in pairs(IS_TOOL) do
        standings[family] = toolState(family, now)
    end
    return {
        mana = PaladinKit.Mana(now),
        tools = {
            [TOOL.LAY_ON_HANDS] = standings[FAMILY.LAY_ON_HANDS],
            [TOOL.SHIELD] = shieldState(standings, forbearing),
            [TOOL.POTION] = ns.HealingPotions.State(),
            [TOOL.STUN] = standings[FAMILY.HAMMER_OF_JUSTICE],
        },
        escape = firstEscape(function(family) return standings[family] == TOOL_STATE.READY end, forbearing),
    }
end

-- The escape that reads ready at this moment, for RUN's sample: no wait begins or ends by it, and no counter moves.
function PaladinKit.EscapeNow(now)
    return firstEscape(function(family)
        local spellId = state.costliest[family]
        return spellId ~= nil and isReady(spellId) == true
    end, PaladinKit.ForbearanceLeft(now) > 0)
end

-- Notes a cast of the player's own, in a fight or before one.
-- pre:  called inside UNIT_SPELLCAST_SUCCEEDED, with a spell id that read plain
function PaladinKit.NoteCast(spellId, now)
    local family = state.familyOf[spellId]
    if IS_TOOL[family] then
        state.castAt[family] = now
    end
    if IS_SHIELD[family] then
        state.forbearanceUntil = now + ns.FORBEARANCE_SECONDS
    end
end

-- Which of the limit's tools were spent since a moment, as a set by TOOL: those with a cast of their own seen then or later
-- (20270101-Patch09.md section 4.1). A potion is Core/HealingPotions.lua's to tell.
function PaladinKit.SpentSince(beganAt)
    local spent = {}
    for family, castAt in pairs(state.castAt) do
        if LIMIT_TOOL[family] and castAt >= beganAt then
            spent[LIMIT_TOOL[family]] = true
        end
    end
    return spent
end

-- What Hammer of Wrath says of the player's target (20270101-Phase33.md section 5.3): whether it can finish it, and
-- whether it can be cast on it now.
-- post: the first by IsSpellUsable's first answer, which is yes for a target with a fifth of its health or less while the
--       mana is there. The second too unless the spell's own cooldown runs or the range is a plain no: an answer that
--       does not come costs a tag too many, and not one too few. Neither without the spell, or when the first answer does
--       not read, counted
function PaladinKit.TargetState()
    local hammer = state.costliest[FAMILY.HAMMER_OF_WRATH]
    if not hammer then
        return false, false
    end
    local usableKind, usable = ClientRead.Call(apiFunction("C_Spell", "IsSpellUsable"), "boolean", hammer)
    if usableKind ~= PLAIN then
        bump("executeUnread")
        return false, false
    elseif not usable then
        return false, false
    end
    local rangeKind, inRange = ClientRead.Call(apiFunction("C_Spell", "IsSpellInRange"), "boolean", hammer, "target")
    return true, not onOwnCooldown(hammer) and not (rangeKind == PLAIN and not inRange)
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
        name = state.name,
        familyOf = state.familyOf,
        low = state.low,
        enoughSince = state.enoughSince,
        spentSince = state.spentSince,
        castAt = state.castAt,
        forbearanceUntil = state.forbearanceUntil,
        counters = ns.Diagnostics.CountersFor(OWNER),
    }
end
