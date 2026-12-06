-- Core/CraftCost.lua
-- What a craft costs, what it sells for and what is left (Architecture/20261206-Phase25.md
-- section 3). One model, so the craft panel and the gold window cannot disagree.
--
-- Cost is pure: everything it reads comes through its inputs. Inputs fills them in from the
-- auction scan, the Kaydee bridge and the client, and Rules reads the two settings the item
-- tooltip already has, the auction house cut and how long a scan is trusted (D13).

local ADDON_NAME, ns = ...

local CraftCost = {}
ns.CraftCost = CraftCost

local type, format, floor, min, max = type, string.format, math.floor, math.min, math.max

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local PRICED = ns.PriceStore.PRICED
local KNOWN = ns.KaydeeBridge.PRICE.KNOWN

local SOURCE = { AUCTION = "Auction", VENDOR = "Vendor", UNPRICED = "Unpriced" }
local SALE = {
    AUCTION = "AuctionSale", VENDOR = "VendorValue", NOTHING = "NothingToSell",
    -- The product's sell price is not loaded: never shown as nothing to sell.
    UNREAD = "SaleUnread",
}
CraftCost.SOURCE = SOURCE
CraftCost.SALE = SALE

local SECONDS_PER_HOUR = 3600
local SECONDS_PER_DAY = 86400
-- itemAdvice's own defaults, for a store that holds no number.
local DEFAULT_AUCTION_CUT = 0.05
local DEFAULT_MAXIMUM_AGE_DAYS = 7

-- Return 11 of C_Item.GetItemInfo: the sell price (premise ITEM-INFO-RETURN-ORDER).
local SELL_PRICE_SELECTION = { 11, "number" }

local function costReagent(need, inputs)
    local line = { itemId = need.itemId, quantity = need.quantity, source = SOURCE.UNPRICED }
    local auctionKind, auctionUnit = inputs.auctionPrice(need.itemId)
    if auctionKind == PRICED then
        line.unit, line.source = auctionUnit, SOURCE.AUCTION
    end
    local vendorKind, vendorUnit = inputs.vendorPrice(need.itemId)
    if vendorKind == KNOWN and (line.unit == nil or vendorUnit <= line.unit) then
        line.unit, line.source = vendorUnit, SOURCE.VENDOR
    end
    if line.unit then
        line.subtotal = floor(line.unit * need.quantity + 0.5)
    end
    return line
end

local function valueProduct(costing, recipe, inputs)
    local product = recipe.outputItemId
    if product == nil then
        costing.sale = SALE.NOTHING
        return
    end
    local kind, unitBuyout, listings = inputs.auctionPrice(product)
    if kind == PRICED then
        costing.sale = SALE.AUCTION
        costing.saleValue = unitBuyout * recipe.quantityMin
        costing.cut = floor(costing.saleValue * inputs.cutPercent / 100)
        costing.listings = listings
        return
    end
    local sellPrice = inputs.sellPrice(product)
    if sellPrice == nil then
        costing.sale = SALE.UNREAD
    elseif sellPrice > 0 then
        costing.sale = SALE.VENDOR
        costing.saleValue = sellPrice * recipe.quantityMin
    else
        costing.sale = SALE.NOTHING
    end
end

-- The costing of one craft.
-- pre:  recipe is RecipeStore.Recipe's; inputs = { auctionPrice, as PriceStore.UnitPrice;
--       vendorPrice, as KaydeeBridge.UnitPrice; sellPrice(itemId), copper or nil; cutPercent,
--       a whole number from 0 to 100 }
-- post: { reagents, in the recipe's order, each { itemId, quantity, unit?, source, subtotal? }
--       at the cheaper of vendor and auction, a tie going to the vendor; cost, the priced
--       subtotals' sum; complete, true when the recipe has a reagent and all are priced; sale;
--       saleValue?, cut?, listings?; profit?, only when complete and there is a sale value;
--       margin?, only with a profit and a cost above 0 }
function CraftCost.Cost(recipe, inputs)
    local costing = { reagents = {}, cost = 0, complete = #recipe.reagents > 0 }
    for index = 1, #recipe.reagents do
        local line = costReagent(recipe.reagents[index], inputs)
        costing.reagents[index] = line
        if line.subtotal then
            costing.cost = costing.cost + line.subtotal
        else
            costing.complete = false
        end
    end
    valueProduct(costing, recipe, inputs)
    if costing.complete and costing.saleValue then
        costing.profit = costing.saleValue - (costing.cut or 0) - costing.cost
        if costing.cost > 0 then
            costing.margin = costing.profit / costing.cost
        end
    end
    return costing
end

-- itemAdvice's two settings as costs and ages use them (D13).
-- post: cutPercent, a whole number from 0 to 100; maximumAgeSeconds
function CraftCost.Rules()
    local cut = ns.ConfigStore.Get("itemAdvice", "auctionCut")
    local days = ns.ConfigStore.Get("itemAdvice", "priceMaxAgeDays")
    if type(cut) ~= "number" then
        cut = DEFAULT_AUCTION_CUT
    end
    if type(days) ~= "number" then
        days = DEFAULT_MAXIMUM_AGE_DAYS
    end
    return {
        cutPercent = max(0, min(100, floor(cut * 100 + 0.5))),
        maximumAgeSeconds = days * SECONDS_PER_DAY,
    }
end

-- The vendor's price for an item the client has loaded, or nil. GetItemInfo asks the server
-- for an item that is not cached, and D16 allows no request, so it is called only when
-- IsItemDataCachedByID answers a plain true.
local function readSellPrice(itemId)
    local itemApi = _G.C_Item
    if type(itemApi) ~= "table" then
        return nil
    end
    local cachedKind, cached = ClientRead.Call(itemApi.IsItemDataCachedByID, "boolean", itemId)
    if cachedKind ~= PLAIN or cached ~= true then
        return nil
    end
    local kind, sellPrice = ClientRead.CallSelected(itemApi.GetItemInfo, SELL_PRICE_SELECTION, itemId)
    if kind ~= PLAIN then
        return nil
    end
    return sellPrice
end

-- What both callers cost with, so neither repeats it.
function CraftCost.Inputs()
    return {
        auctionPrice = ns.PriceStore.UnitPrice,
        vendorPrice = ns.KaydeeBridge.UnitPrice,
        sellPrice = readSellPrice,
        cutPercent = CraftCost.Rules().cutPercent,
    }
end

-- A scan's age in the item tooltip's words: "under 1 h", "3 h", "2 d".
function CraftCost.AgeText(seconds)
    if seconds < SECONDS_PER_HOUR then
        return "under 1 h"
    end
    if seconds < SECONDS_PER_DAY then
        return format("%d h", floor(seconds / SECONDS_PER_HOUR))
    end
    return format("%d d", floor(seconds / SECONDS_PER_DAY))
end
