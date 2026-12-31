-- Features/ItemAdvice.lua
-- Three lines on an item's tooltip: KEEP / VENDOR / AUCTION advice, the auction price
-- from the last scan, and which of your professions use it
-- (Architecture/20261205-Phase23.md section 6).
--
-- THE HOOK IS PHASE 17'S DOOR. TooltipDataProcessor.AddTooltipPostCall wraps an insecure
-- callback in forceinsecure and runs it under securecallfunction (premise
-- TOOLTIP-POSTCALL-ISOLATES), after the lines and before Show (TOOLTIP-POSTCALL-BEFORE-
-- SHOW). It runs inline in the tooltip build, which README's Known Exception names. There
-- is no Remove, so registration happens once per UI load and disable silences the handler.
--
-- O(1) ON THE TOOLTIP PATH. Every line is computed ahead of time or is a lookup: the
-- price store's entry, the reagent index's record, and at most six client calls (item
-- info, item location, bound, two coin strings, the clock). Nothing reads QuestieDB or
-- Kaydee, and no store is iterated.
--
-- WITHHELD IS NOT FALSE (rule 10). A bound read that is withheld, or an item GUID that
-- is, means "maybe bound", so no AUCTION advice (audit finding 12). A bind enum missing a
-- member means no AUCTION advice at all: a missing member must never compare unequal and
-- let a soulbound item through.

local ADDON_NAME, ns = ...

local FEATURE_ID = "itemAdvice"

local format, type, pcall, tostring, floor = string.format, type, pcall, tostring, math.floor

local ClientRead = ns.ClientRead
local PLAIN, ABSENT, WITHHELD = ClientRead.PLAIN, ClientRead.ABSENT, ClientRead.WITHHELD
local PriceStore = ns.PriceStore
local RecipeStore = ns.RecipeStore

local SECONDS_PER_HOUR = 3600
local SECONDS_PER_DAY = 86400

-- Returns 11 and 14 of C_Item.GetItemInfo: the sell price and the bind type (premise 122).
local ITEM_SELECTION = { 11, "number", 14, "number" }

-- The bind types that cannot go to the auction house, by Enum.ItemBind name (premise 132).
local UNAUCTIONABLE_BINDS = { "OnAcquire", "Quest", "ToWoWAccount", "ToBnetAccount", "ToBnetAccountUntilEquipped" }

local ADVICE = { KEEP = "Keep", AUCTION = "Auction", VENDOR = "Vendor", NONE = "None" }
local VENDOR_REASON = {
    AUCTION_NETS_LESS = "AuctionNetsLess",
    BOUND = "Bound",
    NO_RECENT_PRICE = "NoRecentPrice",
    NO_SCAN = "NoScan",
    -- The auction nets more than the vendor, but not by the margin the user set (D33).
    UNDER_MARGIN = "UnderMargin",
}
local NO_ADVICE = { ITEM_NOT_CACHED = "ItemNotCached", NO_BUYER = "NoBuyer" }

local COUNTER_NAMES = {
    "tooltips", "handlerRaises", "itemUnreadable", "itemNotCached", "boundWithheld",
    "bindEnumMissing", "advisedKeep", "advisedAuction", "advisedVendor",
}

-- At most once per UI load (Phase 17 section 3.1).
local registered = false

local state = {
    enabled = false,
    counters = {},
    -- The five unauctionable bind values, read at enable; nil when the enum is incomplete.
    unauctionable = nil,
    settings = {
        showAdvice = true,
        showAuctionPrice = true,
        showUsedIn = true,
        auctionCut = 0.05,
        -- D33: AUCTION whenever the auction nets more than the vendor; a margin is the user's to add.
        auctionMargin = 0,
        priceMaxAgeDays = 7,
    },
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

-- Item facts ---------------------------------------------------------------------------------

local function itemFunction(name)
    local api = _G.C_Item
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- Whether the item is bound, as a reading: every branch named (audit finding 12).
local function readBound(tooltipData)
    if tooltipData == nil then
        return ABSENT, nil
    end
    local guidKind, guid = ClientRead.Field(tooltipData, "guid", "string")
    if guidKind == WITHHELD then
        return WITHHELD, nil
    end
    if guidKind ~= PLAIN then
        return ABSENT, nil
    end
    local locationKind, location = ClientRead.Call(itemFunction("GetItemLocation"), "table", guid)
    if locationKind ~= PLAIN then
        return locationKind, nil
    end
    return ClientRead.Call(itemFunction("IsBound"), "boolean", location)
end

-- The item's facts, or nil when the client has none yet (not cached).
local function readFacts(itemId, tooltipData)
    local kind, sellPrice, bindType = ClientRead.CallSelected(itemFunction("GetItemInfo"), ITEM_SELECTION, itemId)
    if kind ~= PLAIN then
        return nil
    end
    local boundKind, bound = readBound(tooltipData)
    if boundKind == WITHHELD then
        bump("boundWithheld")
    end
    return { sellPrice = sellPrice, bindType = bindType, boundKind = boundKind, bound = bound }
end

-- The decision ------------------------------------------------------------------------------

-- post: false when bound reads true or Withheld, when the bind enum is incomplete, or when
--       the bind type is one of the five that cannot be auctioned; true otherwise
local function canAuction(facts)
    if facts.boundKind == WITHHELD then
        return false
    end
    if facts.boundKind == PLAIN and facts.bound == true then
        return false
    end
    local unauctionable = state.unauctionable
    if not unauctionable then
        return false
    end
    for index = 1, #unauctionable do
        if facts.bindType == unauctionable[index] then
            return false
        end
    end
    return true
end

-- KEEP first (D3), then AUCTION, then VENDOR (section 6.2).
-- price = { kind, unitBuyout, ageSeconds }; use is the reagent index's record or nil.
-- Returns the advice and its detail: Keep, text; Auction, net per unit; Vendor, reason,
-- the auction net or nil; None, reason.
local function decide(facts, price, use, settings, hasSnapshot)
    if use and use.keep then
        return ADVICE.KEEP, use.keepText
    end
    if not facts then
        return ADVICE.NONE, NO_ADVICE.ITEM_NOT_CACHED
    end
    local auctionable = canAuction(facts)
    local fresh = price.kind == PriceStore.PRICED
        and price.ageSeconds <= settings.priceMaxAgeDays * SECONDS_PER_DAY
    if auctionable and fresh then
        -- D34: a sale pays the auction house cut, a whole percent of the sale price rounded
        -- down as the sale mail rounds it. The deposit comes back on a sale, so it is not in
        -- the net; the margin covers a listing that does not sell.
        local cutPercent = floor(settings.auctionCut * 100 + 0.5)
        local cut = floor(price.unitBuyout * cutPercent / 100)
        local net = price.unitBuyout - cut
        if facts.sellPrice == 0 and net >= 1 then
            return ADVICE.AUCTION, net
        end
        if facts.sellPrice > 0 and net > facts.sellPrice * (1 + settings.auctionMargin) then
            return ADVICE.AUCTION, net
        end
        if facts.sellPrice > 0 then
            if net > facts.sellPrice then
                return ADVICE.VENDOR, VENDOR_REASON.UNDER_MARGIN, net
            end
            return ADVICE.VENDOR, VENDOR_REASON.AUCTION_NETS_LESS, net
        end
    end
    if facts.sellPrice > 0 then
        if not auctionable then
            return ADVICE.VENDOR, VENDOR_REASON.BOUND
        end
        return ADVICE.VENDOR, hasSnapshot and VENDOR_REASON.NO_RECENT_PRICE or VENDOR_REASON.NO_SCAN
    end
    return ADVICE.NONE, NO_ADVICE.NO_BUYER
end

-- Lines ---------------------------------------------------------------------------------------

local function ageText(seconds)
    if seconds < SECONDS_PER_HOUR then
        return "under 1 h"
    end
    if seconds < SECONDS_PER_DAY then
        return format("%d h", floor(seconds / SECONDS_PER_HOUR))
    end
    return format("%d d", floor(seconds / SECONDS_PER_DAY))
end

local function adviceText(advice, detail, extra)
    if advice == ADVICE.KEEP then
        return "KEEP · " .. tostring(detail), ns.ITEM_ADVICE_COLOUR.Keep
    end
    if advice == ADVICE.AUCTION then
        return "AUCTION · nets " .. ns.Money.CoinText(detail) .. " each", ns.ITEM_ADVICE_COLOUR.Auction
    end
    if advice == ADVICE.VENDOR then
        local colour = ns.ITEM_ADVICE_COLOUR.Vendor
        if detail == VENDOR_REASON.UNDER_MARGIN then
            return format("VENDOR · auction nets %s each, under your %d%% margin", ns.Money.CoinText(extra),
                floor(state.settings.auctionMargin * 100 + 0.5)), colour
        end
        if detail == VENDOR_REASON.AUCTION_NETS_LESS then
            if type(extra) == "number" and extra >= 1 then
                return "VENDOR · auction nets " .. ns.Money.CoinText(extra) .. " each", colour
            end
            return "VENDOR · auction nets nothing", colour
        end
        if detail == VENDOR_REASON.BOUND then
            return "VENDOR · bound", colour
        end
        if detail == VENDOR_REASON.NO_SCAN then
            return "VENDOR · no auction scan yet", colour
        end
        return "VENDOR · no recent auction price", colour
    end
    return nil
end

local function addLine(tooltip, text, colour, wrap)
    pcall(tooltip.AddLine, tooltip, text, colour[1], colour[2], colour[3], wrap)
end

local function countAdvice(advice)
    if advice == ADVICE.KEEP then
        bump("advisedKeep")
    elseif advice == ADVICE.AUCTION then
        bump("advisedAuction")
    elseif advice == ADVICE.VENDOR then
        bump("advisedVendor")
    end
end

local function readPrice(itemId, now)
    local kind, unitBuyout, listings, quantity, ageSeconds = PriceStore.UnitPrice(itemId, now)
    return { kind = kind, unitBuyout = unitBuyout, listings = listings, quantity = quantity, ageSeconds = ageSeconds }
end

local function onItemTooltip(tooltip, tooltipData)
    if not state.enabled then
        return
    end
    local refTooltip = _G.ItemRefTooltip
    if tooltip ~= _G.GameTooltip and (refTooltip == nil or tooltip ~= refTooltip) then
        return
    end
    bump("tooltips")
    local idKind, itemId = ClientRead.Field(tooltipData, "id", "number")
    if idKind ~= PLAIN then
        bump("itemUnreadable")
        return
    end
    local settings = state.settings
    local now = time()
    local facts = readFacts(itemId, tooltipData)
    if not facts then
        bump("itemNotCached")
    end
    local price = readPrice(itemId, now)
    local use = RecipeStore.ReagentUse(itemId)

    if settings.showAdvice then
        local advice, detail, extra = decide(facts, price, use, settings, PriceStore.HasSnapshot())
        local text, colour = adviceText(advice, detail, extra)
        if text then
            countAdvice(advice)
            addLine(tooltip, text, colour)
        end
    end
    if settings.showAuctionPrice and price.kind == PriceStore.PRICED then
        addLine(tooltip, format("Auction: %s each · %d listed · %s ago", ns.Money.CoinText(price.unitBuyout),
            price.listings, ageText(price.ageSeconds)), ns.ITEM_ADVICE_COLOUR.Detail)
    end
    if settings.showUsedIn and use and use.usedInText then
        addLine(tooltip, use.usedInText, ns.ITEM_ADVICE_COLOUR.Detail, true)
    end
end

-- Lifecycle ------------------------------------------------------------------------------------

local function readSettings(config)
    local settings = config and config.settings or {}
    local own = state.settings
    own.showAdvice = settings.showAdvice ~= false
    own.showAuctionPrice = settings.showAuctionPrice ~= false
    own.showUsedIn = settings.showUsedIn ~= false
    if type(settings.auctionCut) == "number" then
        own.auctionCut = settings.auctionCut
    end
    if type(settings.auctionMargin) == "number" then
        own.auctionMargin = settings.auctionMargin
    end
    if type(settings.priceMaxAgeDays) == "number" then
        own.priceMaxAgeDays = settings.priceMaxAgeDays
    end
end

-- The five bind values, or nil and a line when the enum lacks one (audit finding 12).
local function readUnauctionableBinds()
    local enum = _G.Enum
    local binds = type(enum) == "table" and enum.ItemBind or nil
    local values = {}
    for index = 1, #UNAUCTIONABLE_BINDS do
        local kind, value = ClientRead.Field(binds, UNAUCTIONABLE_BINDS[index], "number")
        if kind ~= PLAIN then
            bump("bindEnumMissing")
            ns.Log.Once("itemadvice:bindenum", format(
                "Enum.ItemBind has no %s on this client, so no item is advised for the auction house",
                UNAUCTIONABLE_BINDS[index]))
            return nil
        end
        values[index] = value
    end
    return values
end

local function enable(config)
    readSettings(config)
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local processor = _G.TooltipDataProcessor
    local dataType = _G.Enum and _G.Enum.TooltipDataType and _G.Enum.TooltipDataType.Item
    if type(processor) ~= "table" or type(processor.AddTooltipPostCall) ~= "function"
            or type(dataType) ~= "number" then
        local reason = "this client has no item tooltip data processor"
        ns.Log.Once("itemadvice:processor", "the item tooltip lines are off: " .. reason)
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    state.unauctionable = readUnauctionableBinds()

    -- At most once per UI load: there is no RemoveTooltipPostCall.
    if not registered then
        local ok = pcall(processor.AddTooltipPostCall, dataType, function(tooltip, data)
            -- Contained: a defect of ours must not break the tooltip for those after us.
            local handled, err = pcall(onItemTooltip, tooltip, data)
            if not handled then
                ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(FEATURE_ID), "handlerRaises")
                ns.Log.OnceError("itemadvice:raised",
                    "the item tooltip lines raised: " .. ns.EscapeGuard.Neutralize(tostring(err)))
            end
        end)
        if not ok then
            return nil, "the tooltip processor refused our callback"
        end
        registered = true
    end
    state.enabled = true
    return true
end

-- Nothing to unregister: the handler stays in Blizzard's table and returns at once.
local function disable()
    state.enabled = false
end

local function onConfigChanged(config)
    readSettings(config)
    return ns.CONFIG_RESULT.APPLIED
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Item advice on tooltips",
    shortLabel = "Item advice",
    description = "On an item's tooltip: KEEP, VENDOR or AUCTION, the auction price from the last scan, and which of your characters' professions use it. Each character opens each profession window once to fill in its recipes.",
    settingsPage = ns.SETTINGS_PAGE.TRADE,
    settingsOrder = 20,
    settings = {
        showAdvice = true,
        showAuctionPrice = true,
        showUsedIn = true,
        auctionCut = 0.05,
        auctionMargin = 0,
        priceMaxAgeDays = 7,
    },
    schema = {
        showAdvice = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Keep, vendor or auction advice", order = 1,
        },
        showAuctionPrice = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Auction price from the last scan", order = 2,
        },
        showUsedIn = {
            kind = ns.ConfigSchema.KIND.TOGGLE, label = "Professions that use it", order = 3,
        },
        auctionCut = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Auction house cut", order = 4,
            description = "What the auction house takes from a sale: 5% of the sale price. The deposit comes back when the item sells, so the advice leaves it out.",
            unit = ns.ConfigSchema.UNIT.FRACTION,
            minimum = 0, maximum = 1, step = 0.05,
        },
        auctionMargin = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Auction must beat vendor by", order = 5,
            description = "0% advises AUCTION whenever the auction nets more than the vendor pays. A margin covers listings that do not sell.",
            unit = ns.ConfigSchema.UNIT.FRACTION,
            minimum = 0, maximum = 1, step = 0.05,
        },
        priceMaxAgeDays = {
            kind = ns.ConfigSchema.KIND.NUMBER, label = "Trust auction prices for (days)", order = 6,
            description = "Older prices still show, with their age, but never advise AUCTION.",
            unit = ns.ConfigSchema.UNIT.PLAIN,
            minimum = 1, maximum = 30, step = 1,
        },
    },
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = onConfigChanged,
})

-- The view /pa advice prints and the harness reads ---------------------------------------------

ns.ItemAdvice = {
    COUNTER_NAMES = COUNTER_NAMES,
    ADVICE = ADVICE,
    VENDOR_REASON = VENDOR_REASON,

    -- The advice for an item with no tooltip in hand: bound is unknown and the bind type
    -- decides. Answers the decision, its line and every input.
    Explain = function(itemId)
        local now = time()
        local facts = readFacts(itemId, nil)
        local price = readPrice(itemId, now)
        local use = RecipeStore.ReagentUse(itemId)
        local advice, detail, extra = decide(facts, price, use, state.settings, PriceStore.HasSnapshot())
        return {
            enabled = state.enabled,
            advice = advice,
            detail = detail,
            extra = extra,
            line = (adviceText(advice, detail, extra)),
            facts = facts,
            price = price,
            keep = use and use.keep or false,
            usedInText = use and use.usedInText or nil,
            settings = state.settings,
            bindEnumComplete = state.unauctionable ~= nil,
        }
    end,

    Inspect = function()
        return {
            enabled = state.enabled,
            registered = registered,
            settings = state.settings,
            counters = state.counters,
        }
    end,

    CounterLine = function(counters)
        local parts = {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, (counters or {})[name] or 0)
        end
        return table.concat(parts, " ")
    end,
}
