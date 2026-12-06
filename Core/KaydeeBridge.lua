-- Core/KaydeeBridge.lua
-- Vendor prices for reagents, from Kaydee's Vendor Item Database when it is installed
-- (Architecture/20261206-Phase25.md section 4).
--
-- Kaydee has no API, version contract or stability promise (Phase 23 appendix D): it
-- publishes its private table. So the bridge asks it one question, VendorsFor, and checks
-- the shape of every answer. A raise, or the first answer of another shape, stands the
-- bridge down until /reload: one line, a counter, and everything after reads as sold nowhere.
--
-- VendorsFor builds an index and sorts, so only Resolve calls it, inside a WorkQueue step of
-- its caller's. Everything else reads the cache, which lasts until Kaydee's Generation(), a
-- counter, moves.
--
-- Its data is third-party, and friends share it over addon messages. No string of it is read,
-- and every field goes through ClientRead.Field, so nothing secret it might have stored from a
-- merchant is tested, compared or computed on (README rule 10).

local ADDON_NAME, ns = ...

local KaydeeBridge = {}
ns.KaydeeBridge = KaydeeBridge

local type, format, tostring, floor, concat = type, string.format, tostring, math.floor, table.concat

local ClientRead = ns.ClientRead
local PLAIN, ABSENT = ClientRead.PLAIN, ClientRead.ABSENT

local COUNTER_OWNER = "kaydeeBridge"

local STATE = { ABSENT = "Absent", READY = "Ready", STOOD_DOWN = "StoodDown" }
local PRICE = { KNOWN = "Known", NO_VENDOR = "NoVendor", PENDING = "Pending" }
local ROW = { COUNTED = "Counted", SKIPPED = "Skipped", MISMATCH = "Mismatch" }
KaydeeBridge.STATE = STATE
KaydeeBridge.PRICE = PRICE
KaydeeBridge.COUNTER_NAMES = {
    "lookups", "vendorsFound", "noVendor", "rowsSkipped", "standDowns", "cacheClears", "cacheFull",
}

local state = {
    status = STATE.ABSENT,
    reason = nil,
    -- Kaydee's two functions, taken at Attach.
    vendorsFor = nil,
    generationOf = nil,
    -- Unit prices by item id; false for one that no vendor sells.
    cache = {},
    cached = 0,
    -- Ours, which callers compare, and Kaydee's as last read.
    generation = 0,
    followed = nil,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(COUNTER_OWNER), name)
end

local function isWholeBetween(value, minimum, maximum)
    return value == floor(value) and value >= minimum and value <= maximum
end

-- Once per UI load. The detail can hold Kaydee's own error text, so it goes to the saved
-- fault notes, which neutralize it, and not to chat.
local function standDown(reason, detail)
    if state.status == STATE.STOOD_DOWN then
        return
    end
    state.status, state.reason = STATE.STOOD_DOWN, reason
    state.cache, state.cached = {}, 0
    state.generation = state.generation + 1
    bump("standDowns")
    ns.Log.Once("kaydee:standdown", "Kaydee's vendor prices are off until /reload: " .. reason)
    ns.Diagnostics.NoteFault(COUNTER_OWNER, reason .. (detail and (": " .. tostring(detail)) or ""))
end

-- Follows Kaydee's generation. A move empties the cache and advances ours only when answers
-- were cached: Kaydee's first build happens inside the first VendorsFor, and changes no answer
-- we gave. Returns whether the bridge is still Ready.
local function follow()
    local kind, current = ClientRead.Call(state.generationOf, "number")
    if kind ~= PLAIN then
        standDown("its data counter could not be read", current)
        return false
    end
    if current ~= state.followed then
        if state.cached > 0 then
            state.cache, state.cached = {}, 0
            state.generation = state.generation + 1
            bump("cacheClears")
        end
        state.followed = current
    end
    return true
end

-- Whether Kaydee set a mark on a row's vendor or listing. It writes true, a time or a name.
local function isMarked(container, key)
    local kind, value = ClientRead.Field(container, key, "boolean")
    return not (kind == ABSENT or (kind == PLAIN and value == false))
end

-- One vendor row (section 4, in its order): Counted and its unit price; Skipped; or Mismatch
-- and what was wrong.
local function judgeRow(row)
    local vendorKind, vendor = ClientRead.Field(row, "npc", "table")
    local listingKind, listing = ClientRead.Field(row, "L", "table")
    if vendorKind ~= PLAIN or listingKind ~= PLAIN then
        return ROW.MISMATCH, "a row with no vendor or no listing"
    end
    local friendlyKind, friendly = ClientRead.Field(row, "friendly", "boolean")
    if friendlyKind ~= PLAIN or friendly ~= true then
        return ROW.SKIPPED
    end
    -- A limited-time vendor, a listing the player found gone, stock that sells out (D20), and
    -- a special cost, whatever gold goes with it.
    if isMarked(vendor, "event") or isMarked(listing, "missing") or isMarked(listing, "limited")
            or isMarked(listing, "ext") then
        return ROW.SKIPPED
    end
    local priceKind, price = ClientRead.Field(listing, "price", "number")
    if priceKind == ABSENT or (priceKind == PLAIN and price == 0) then
        return ROW.SKIPPED
    end
    if priceKind ~= PLAIN or not isWholeBetween(price, 1, ns.KAYDEE_PRICE_MAXIMUM) then
        return ROW.MISMATCH, "a price that is not a whole number in range"
    end
    local countKind, stack = ClientRead.Field(listing, "count", "number")
    if countKind ~= PLAIN or not isWholeBetween(stack, 1, ns.KAYDEE_COUNT_MAXIMUM) then
        return ROW.MISMATCH, "a stack that is not a whole number in range"
    end
    return ROW.COUNTED, price / stack
end

-- Asks Kaydee about one item. Returns its lowest unit price, false when no row counts, or nil
-- once the bridge has stood down.
local function askAbout(itemId)
    bump("lookups")
    local ok, answer = ns.Isolation.Call(state.vendorsFor, itemId)
    if not ok then
        standDown("its vendor lookup raised an error", answer)
        return nil
    end
    local answerKind = ClientRead.Classify(answer, "table")
    if answerKind == ABSENT then
        return false
    end
    if answerKind ~= PLAIN then
        standDown("its vendor lookup answered something other than a list")
        return nil
    end
    local lowest = false
    local index = 1
    while true do
        local rowKind, row = ClientRead.Field(answer, index, "table")
        if rowKind == ABSENT then
            return lowest
        end
        local verdict, finding = ROW.MISMATCH, "a row that is not a table"
        if rowKind == PLAIN then
            verdict, finding = judgeRow(row)
        end
        if verdict == ROW.MISMATCH then
            standDown("its vendor list has a shape this addon does not know", finding)
            return nil
        elseif verdict == ROW.SKIPPED then
            bump("rowsSkipped")
        elseif lowest == false or finding < lowest then
            lowest = finding
        end
        index = index + 1
    end
end

-- Whether Kaydee can be asked. Idempotent; the first caller's enable runs it.
-- post: Ready when _G.KaydeesVID is a table whose VendorsFor and Generation are functions;
--       Absent otherwise. A stood-down bridge stays stood down until /reload
function KaydeeBridge.Attach()
    if state.status == STATE.ABSENT then
        local kaydee = _G.KaydeesVID
        if type(kaydee) == "table" and type(kaydee.VendorsFor) == "function"
                and type(kaydee.Generation) == "function" then
            state.vendorsFor, state.generationOf = kaydee.VendorsFor, kaydee.Generation
            state.status = STATE.READY
        end
    end
    return state.status
end

-- O(1): the cached answer, never a call into Kaydee.
-- post: Known and the unit price in copper, which may be a fraction; NoVendor once resolved,
--       when Absent or StoodDown, or when a full cache does not hold the item; Pending otherwise
function KaydeeBridge.UnitPrice(itemId)
    if state.status ~= STATE.READY then
        return PRICE.NO_VENDOR
    end
    local unit = state.cache[itemId]
    if unit then
        return PRICE.KNOWN, unit
    end
    if unit == nil and state.cached < ns.KAYDEE_CACHE_CAPACITY then
        return PRICE.PENDING
    end
    return PRICE.NO_VENDOR
end

-- Asks Kaydee about up to budget pending items. Called from a WorkQueue step only.
-- pre:  budget is at least 1
-- post: each item asked about is Known or NoVendor. A raise or a mismatch stands the bridge
--       down, and every answer becomes NoVendor. A full cache keeps its answers and takes no
--       more, so a caller that resolves until nothing is pending always ends
-- Returns how many of itemIds are still Pending, and how many were asked about.
function KaydeeBridge.Resolve(itemIds, budget)
    if state.status ~= STATE.READY or not follow() then
        return 0, 0
    end
    local asked = 0
    for index = 1, #itemIds do
        local itemId = itemIds[index]
        if state.cache[itemId] == nil then
            if state.cached >= ns.KAYDEE_CACHE_CAPACITY then
                bump("cacheFull")
                ns.Log.Once("kaydee:cachefull", format(
                    "the vendor price cache is full (%d items); other reagents use auction prices only",
                    ns.KAYDEE_CACHE_CAPACITY))
            elseif asked < budget then
                asked = asked + 1
                local lowest = askAbout(itemId)
                if lowest == nil or not follow() then
                    return 0, asked
                end
                state.cache[itemId] = lowest
                state.cached = state.cached + 1
                bump(lowest and "vendorsFound" or "noVendor")
            end
        end
    end
    -- Counted at the end: a move of Kaydee's generation part way through drops earlier answers.
    local pending = 0
    for index = 1, #itemIds do
        if KaydeeBridge.UnitPrice(itemIds[index]) == PRICE.PENDING then
            pending = pending + 1
        end
    end
    return pending, asked
end

-- Ours: advances when an answer already given may have changed, or the bridge stands down.
function KaydeeBridge.Generation()
    if state.status == STATE.READY then
        follow()
    end
    return state.generation
end

-- For /pa craft and the harness.
function KaydeeBridge.Inspect()
    return {
        status = state.status,
        reason = state.reason,
        cached = state.cached,
        generation = state.generation,
    }
end

function KaydeeBridge.CounterLine()
    local values = ns.Diagnostics.CountersFor(COUNTER_OWNER)
    local parts = {}
    for index, name in ipairs(KaydeeBridge.COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end
