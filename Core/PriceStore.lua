-- Core/PriceStore.lua
-- The auction prices of the last full scan, kept in PersonalAddonPrices across sessions
-- (Architecture/20261205-Phase23.md section 7.3). One snapshot, replaced whole: a
-- /reload, a crash or a disable before the swap leaves the previous one intact.
--
-- The saved file is user-editable, so nothing in it is taken on faith (Phase 9
-- section 3.5). Bind checks the top level, the snapshot's fields and the request time;
-- an entry is checked when it is read. A first load, with no saved table at all, binds
-- an empty store silently, as Diagnostics.OpenSession does (audit finding 10).
--
-- Step A of Phase 23 writes nothing here but Clear: the scan that fills it is step B.
-- UnitPrice is on the tooltip path, so it builds no table.

local ADDON_NAME, ns = ...

local PriceStore = {}
ns.PriceStore = PriceStore

local type, format, tostring, floor = type, string.format, tostring, math.floor

local SAVED_VARIABLE = "PersonalAddonPrices"
local COUNTER_OWNER = "priceStore"

local PRICED, UNPRICED = "Priced", "Unpriced"
PriceStore.PRICED = PRICED
PriceStore.UNPRICED = UNPRICED

local BIND = { FRESH = "Fresh", KEPT = "Kept", RESET = "Reset" }
PriceStore.BIND = BIND

PriceStore.COUNTER_NAMES = { "resetsOnBind", "snapshotsDropped", "requestTimesCleared", "malformedEntries" }

local state = {
    store = nil,
    generation = 0,
}

local function counters()
    return ns.Diagnostics.CountersFor(COUNTER_OWNER)
end

local function bump(name)
    ns.Diagnostics.Bump(counters(), name)
end

local function newStore()
    return { formatVersion = ns.PRICES_FORMAT_VERSION }
end

local function isWhole(value, minimum)
    return type(value) == "number" and value == floor(value) and value >= minimum
end

local function validSnapshot(snapshot)
    return type(snapshot) == "table"
        and type(snapshot.scannedAt) == "number"
        and type(snapshot.rowsRead) == "number"
        and type(snapshot.itemsPriced) == "number"
        and type(snapshot.partial) == "boolean"
        and type(snapshot.entries) == "table"
end

-- Binds PersonalAddonPrices once per UI load, from Registry's ADDON_LOADED.
-- post: Fresh (no saved table: an empty store, silently); Reset (a bad top level or
--       format version: an empty store, one line, resetsOnBind); Kept, with a malformed
--       snapshot dropped and a bad or future request time cleared, each with a line and
--       its counter
function PriceStore.Bind()
    if state.store then
        return BIND.KEPT
    end
    local persisted = _G[SAVED_VARIABLE]
    local outcome
    if persisted == nil then
        state.store, outcome = newStore(), BIND.FRESH
    elseif type(persisted) ~= "table" or persisted.formatVersion ~= ns.PRICES_FORMAT_VERSION then
        local reason = type(persisted) ~= "table" and "WrongShape" or "UnknownFormatVersion"
        state.store, outcome = newStore(), BIND.RESET
        bump("resetsOnBind")
        ns.Log.OnceError("prices:reset", format(
            "the saved auction prices were unreadable (%s), so they were cleared", reason))
    else
        state.store, outcome = persisted, BIND.KEPT
        if persisted.snapshot ~= nil and not validSnapshot(persisted.snapshot) then
            persisted.snapshot = nil
            bump("snapshotsDropped")
            ns.Log.Once("prices:snapshot", "the saved auction prices were malformed, so they were dropped")
        end
        local requested = persisted.lastRequestAt
        if requested ~= nil and (type(requested) ~= "number"
                or requested > time() + ns.PRICE_REQUEST_CLOCK_LEEWAY_SECONDS) then
            persisted.lastRequestAt = nil
            bump("requestTimesCleared")
            ns.Log.Once("prices:requestat",
                "the saved time of the last auction scan request was unreadable or in the future, so it was cleared")
        end
    end
    _G[SAVED_VARIABLE] = state.store
    return outcome
end

function PriceStore.Generation()
    return state.generation
end

function PriceStore.HasSnapshot()
    return state.store ~= nil and state.store.snapshot ~= nil
end

-- All or nothing.
-- pre:  snapshot = { scannedAt, rowsRead, itemsPriced, partial, entries }, entries holding
--       { unitBuyout, listings, quantity } arrays by item id, 1 <= itemsPriced <= capacity
-- post: UnitPrice answers from snapshot; the generation advanced
function PriceStore.Replace(snapshot)
    if not state.store then
        state.store = newStore()
        _G[SAVED_VARIABLE] = state.store
    end
    state.store.snapshot = snapshot
    state.generation = state.generation + 1
end

-- O(1); builds no table.
-- post: Priced, unitBuyout, listings, quantity, ageSeconds when the snapshot holds a
--       well-formed entry for itemId; Unpriced otherwise. A malformed entry counts
function PriceStore.UnitPrice(itemId, now)
    local snapshot = state.store and state.store.snapshot
    if not snapshot then
        return UNPRICED
    end
    local entry = snapshot.entries[itemId]
    if entry == nil then
        return UNPRICED
    end
    if type(entry) ~= "table" or not isWhole(entry[1], 1) or not isWhole(entry[2], 1)
            or not isWhole(entry[3], 1) then
        bump("malformedEntries")
        return UNPRICED
    end
    local age = (now or time()) - snapshot.scannedAt
    if age < 0 then
        age = 0
    end
    return PRICED, entry[1], entry[2], entry[3], age
end

-- post: the last snapshot's summary, or nil
function PriceStore.Summary()
    local snapshot = state.store and state.store.snapshot
    if not snapshot then
        return nil
    end
    return {
        scannedAt = snapshot.scannedAt,
        rowsRead = snapshot.rowsRead,
        itemsPriced = snapshot.itemsPriced,
        partial = snapshot.partial,
    }
end

function PriceStore.LastRequestAt()
    return state.store and state.store.lastRequestAt or nil
end

function PriceStore.NoteRequest(at)
    if not state.store then
        state.store = newStore()
        _G[SAVED_VARIABLE] = state.store
    end
    state.store.lastRequestAt = at
end

-- post: the snapshot dropped and the generation advanced; lastRequestAt kept, since the
--       client's limit is not ours to reset. Returns how many items it held
function PriceStore.Clear()
    local snapshot = state.store and state.store.snapshot
    local held = 0
    if snapshot then
        held = type(snapshot.itemsPriced) == "number" and snapshot.itemsPriced or 0
        state.store.snapshot = nil
    end
    state.generation = state.generation + 1
    return held
end

function PriceStore.CounterLine()
    local values = counters()
    local parts = {}
    for index, name in ipairs(PriceStore.COUNTER_NAMES) do
        parts[index] = format("%s=%s", name, tostring(values[name] or 0))
    end
    return table.concat(parts, " ")
end
