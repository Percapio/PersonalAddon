-- Phase 23 additions to the offline stand-ins (Architecture/20261205-Phase23.md section
-- 14.1): the profession window, item facts and binding, the auction house's replicate list
-- for the probe, and item tooltips driven through the post-call chain.
--
-- The session is set after the stubs run, so tests23.lua removes what "phase23-noapi" lacks
-- before login.

-- Enums ------------------------------------------------------------------------------------

Enum = Enum or {}
Enum.ItemBind = {
    None = 0, OnAcquire = 1, OnEquip = 2, OnUse = 3, Quest = 4,
    ToWoWAccount = 7, ToBnetAccount = 8, ToBnetAccountUntilEquipped = 9,
}
Enum.CraftingReagentType = { Modifying = 0, Basic = 1, Finishing = 2, Automatic = 3 }
Enum.TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
Enum.PlayerInteractionType = Enum.PlayerInteractionType or {}
Enum.PlayerInteractionType.Auctioneer = 21

-- Identity ---------------------------------------------------------------------------------

HARNESS.guids = HARNESS.guids or {}
HARNESS.guids.player = "Player-1-00000001"
HARNESS.units.player.name = "Tester"
HARNESS.realm = "Testrealm"
function GetRealmName()
    return HARNESS.realm
end

-- Item facts and binding --------------------------------------------------------------------
--
-- HARNESS.tradeItems[itemId] = { sellPrice, bindType, reagent, loaded, raise }: all eighteen
-- returns of C_Item.GetItemInfo, sell price 11 and bind type 14. Anything else falls back.

HARNESS.tradeItems = {}
HARNESS.tradeItemInfoCalls = 0

function HARNESS.addTradeItem(itemId, sellPrice, bindType, extra)
    local entry = { sellPrice = sellPrice, bindType = bindType or Enum.ItemBind.None, loaded = true }
    for key, value in pairs(extra or {}) do
        entry[key] = value
    end
    HARNESS.tradeItems[itemId] = entry
    return entry
end

local priorGetItemInfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function(itemId)
    local entry = HARNESS.tradeItems[itemId]
    if entry then
        HARNESS.tradeItemInfoCalls = HARNESS.tradeItemInfoCalls + 1
        if entry.raise then
            error("GetItemInfo raised")
        end
        if entry.loaded == false then
            return nil
        end
        return "Item " .. itemId, "link", 1, 10, 5, "Type", "Sub", 20, "", 134400,
            entry.sellPrice, 7, 0, entry.bindType, 0, nil, entry.reagent == true, ""
    end
    if priorGetItemInfo then
        return priorGetItemInfo(itemId)
    end
    return nil
end

-- HARNESS.itemGuids[guid] = { bound = true | false | SECRET, location = nil | "absent" | "secret" }
HARNESS.itemGuids = {}
C_Item.GetItemLocation = function(guid)
    local entry = HARNESS.itemGuids[guid]
    if not entry or entry.location == "absent" then
        return nil
    end
    if entry.location == "secret" then
        return HARNESS.SECRET
    end
    return { guid = guid }
end
C_Item.IsBound = function(location)
    local entry = HARNESS.itemGuids[location.guid]
    if not entry then
        return false
    end
    return entry.bound
end

-- Tooltips -----------------------------------------------------------------------------------

local function newTooltip()
    return {
        lines = {},
        AddLine = GameTooltip.AddLine,
        AddDoubleLine = function() end,
        Show = function() end,
        NumLines = GameTooltip.NumLines,
    }
end
ItemRefTooltip = newTooltip()
ShoppingTooltip1 = newTooltip()

-- Runs every Item post-call on a tooltip, as ProcessTooltipPostCalls would.
function HARNESS.hoverItem(tooltip, data)
    tooltip.lines = {}
    local itemType = Enum.TooltipDataType and Enum.TooltipDataType.Item
    for _, entry in ipairs(HARNESS.tooltipPostCalls) do
        if itemType ~= nil and entry.dataType == itemType then
            entry.fn(tooltip, data)
        end
    end
    return tooltip.lines
end

function HARNESS.linesOf(tooltip)
    local parts = {}
    for _, line in ipairs(tooltip.lines) do
        parts[#parts + 1] = line.text
    end
    return table.concat(parts, " | ")
end

-- The profession window --------------------------------------------------------------------
--
-- HARNESS.trade.ready / linked / guild / npc: a boolean, HARNESS.SECRET, or "raise".
-- HARNESS.trade.recipes[id] = { name, learned, maxTrivialLevel, dummy, relativeDifficulty };
-- HARNESS.trade.schematics[id] = a schematic table, returned as is.

HARNESS.trade = {
    ready = true, linked = false, guild = false, npc = false,
    profession = { professionID = 171, professionName = "Alchemy", skillLevel = 240, maxSkillLevel = 300 },
    recipeIds = {},
    recipes = {},
    schematics = {},
    calls = { GetAllRecipeIDs = 0, GetRecipeInfo = 0, GetRecipeSchematic = 0, GetBaseProfessionInfo = 0 },
}

local function flag(value)
    if value == "raise" then
        error("trade skill flag raised")
    end
    return value
end

local function copy(source)
    if type(source) ~= "table" then
        return source
    end
    local result = {}
    for key, value in pairs(source) do
        result[key] = copy(value)
    end
    return result
end

-- A schematic with the given basic reagents: { { itemId, quantity }, ... }; extra slots as given.
function HARNESS.schematic(outputItemId, reagents, extraSlots)
    local slots = {}
    for _, reagent in ipairs(reagents or {}) do
        slots[#slots + 1] = {
            reagents = { { itemID = reagent[1] } },
            reagentType = Enum.CraftingReagentType.Basic,
            quantityRequired = reagent[2],
            required = true,
        }
    end
    for _, slot in ipairs(extraSlots or {}) do
        slots[#slots + 1] = slot
    end
    return { outputItemID = outputItemId, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end

function HARNESS.addRecipe(recipeId, name, learned, maxTrivialLevel, schematic, extra)
    local entry = { name = name, learned = learned, maxTrivialLevel = maxTrivialLevel }
    for key, value in pairs(extra or {}) do
        entry[key] = value
    end
    HARNESS.trade.recipes[recipeId] = entry
    HARNESS.trade.schematics[recipeId] = schematic
    local present = false
    for _, id in ipairs(HARNESS.trade.recipeIds) do
        if id == recipeId then
            present = true
        end
    end
    if not present then
        HARNESS.trade.recipeIds[#HARNESS.trade.recipeIds + 1] = recipeId
    end
end

C_TradeSkillUI = {
    IsTradeSkillReady = function() return flag(HARNESS.trade.ready) end,
    IsTradeSkillLinked = function() return flag(HARNESS.trade.linked), nil end,
    IsTradeSkillGuild = function() return flag(HARNESS.trade.guild) end,
    IsNPCCrafting = function() return flag(HARNESS.trade.npc) end,
    GetBaseProfessionInfo = function()
        HARNESS.trade.calls.GetBaseProfessionInfo = HARNESS.trade.calls.GetBaseProfessionInfo + 1
        return copy(HARNESS.trade.profession)
    end,
    GetRecipeInfo = function(recipeId)
        HARNESS.trade.calls.GetRecipeInfo = HARNESS.trade.calls.GetRecipeInfo + 1
        local recipe = HARNESS.trade.recipes[recipeId]
        if not recipe then
            return nil
        end
        if recipe.secret then
            return HARNESS.SECRET
        end
        return {
            recipeID = recipeId, name = recipe.name, learned = recipe.learned,
            maxTrivialLevel = recipe.maxTrivialLevel, relativeDifficulty = recipe.relativeDifficulty,
            isDummyRecipe = recipe.dummy == true, isGatheringRecipe = false,
            isSalvageRecipe = false, isRecraft = false,
        }
    end,
    GetRecipeSchematic = function(recipeId)
        HARNESS.trade.calls.GetRecipeSchematic = HARNESS.trade.calls.GetRecipeSchematic + 1
        return copy(HARNESS.trade.schematics[recipeId])
    end,
}
C_TradeSkillUI.GetAllRecipeIDs = function()
    HARNESS.trade.calls.GetAllRecipeIDs = HARNESS.trade.calls.GetAllRecipeIDs + 1
    return copy(HARNESS.trade.recipeIds)
end

-- The bag callbacks' order -----------------------------------------------------------------------
--
-- EventRegistry keys callbacks by owner, so the client calls them in no fixed order; stubs8's
-- does the same with pairs, and its order happened to suit the scan box. HARNESS.reverseCallbacks
-- runs them the other way, so a check can try both (revision 4, B8).

HARNESS.reverseCallbacks = false
local priorTrigger = EventRegistry.TriggerEvent
function EventRegistry:TriggerEvent(event, ...)
    if not HARNESS.reverseCallbacks then
        return priorTrigger(self, event, ...)
    end
    local list = self.callbacks[event]
    if not list then
        return
    end
    local pairsList = {}
    for owner, func in pairs(list) do
        pairsList[#pairsList + 1] = { owner, func }
    end
    for index = #pairsList, 1, -1 do
        pairsList[index][2](pairsList[index][1], ...)
    end
end

-- The auction house ---------------------------------------------------------------------------
--
-- HARNESS.auction.rows[i] = { itemId, count, buyout }, read 0-based as on Mainline. A request can
-- raise, deliver an event inside the call, or answer inside it; each request notes whether an
-- all-events window (CallWindow.Capture's) was open around it.

HARNESS.auction = { open = false, rows = {}, requests = 0, answerInline = false, raise = false,
    inlineEvent = nil, capturedRequests = 0, rowReads = 0 }

local function captureOpen()
    for _, frame in ipairs(HARNESS.frames) do
        if frame.allEvents then
            return true
        end
    end
    return false
end

C_AuctionHouse = C_AuctionHouse or {}
C_AuctionHouse.ReplicateItems = function()
    if HARNESS.auction.raise then
        error("ReplicateItems raised")
    end
    HARNESS.auction.requests = HARNESS.auction.requests + 1
    if captureOpen() then
        HARNESS.auction.capturedRequests = HARNESS.auction.capturedRequests + 1
    end
    if HARNESS.auction.inlineEvent then
        HARNESS.fire(HARNESS.auction.inlineEvent)
    end
    if HARNESS.auction.answerInline then
        HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    end
end
C_AuctionHouse.GetNumReplicateItems = function()
    return #HARNESS.auction.rows
end
C_AuctionHouse.GetReplicateItemInfo = function(index)
    HARNESS.auction.rowReads = HARNESS.auction.rowReads + 1
    local row = HARNESS.auction.rows[index + 1]
    if not row then
        return nil
    end
    return "Item", 134400, row[2], 1, true, 10, "", 0, 0, row[3], 0, "bidder", "bidder-realm",
        "seller", "seller-realm", 0, row[1], true
end
C_AuctionHouse.IsThrottledMessageSystemReady = function()
    return true
end

local priorInteracting = C_PlayerInteractionManager.IsInteractingWithNpcOfType
C_PlayerInteractionManager.IsInteractingWithNpcOfType = function(kind)
    if kind == Enum.PlayerInteractionType.Auctioneer then
        return HARNESS.auction.open
    end
    return priorInteracting(kind)
end
