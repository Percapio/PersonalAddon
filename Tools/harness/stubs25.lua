-- Phase 25 harness stubs (Architecture/20261206-Phase25.md section 13.1): the profession
-- window, item names, and Kaydee's Vendor Item Database. Loaded after stubs24.lua for every
-- session. The session's name is set after the stubs run, so tests25.lua takes Kaydee away
-- before login for "phase25-nokaydee".
--
-- The trade skill flags are stubs23.lua's HARNESS.trade, and sell prices its
-- HARNESS.addTradeItem: nothing of either is replaced here, because every session loads this.

-- The profession window ------------------------------------------------------------------------

local window = CreateFrame("Frame", "ProfessionsFrame", UIParent)
local craftingPage = CreateFrame("Frame", nil, window)
craftingPage.shown = true
local bookPage = CreateFrame("Frame", nil, window)
local form = CreateFrame("Frame", nil, craftingPage)
form.shown = true
rawset(form, "GetRecipeInfo", function(self)
    return rawget(self, "currentRecipeInfo")
end)
window.CraftingPage = craftingPage
window.BookPage = bookPage
craftingPage.SchematicForm = form

function HARNESS.openProfessions()
    window.shown = true
    EventRegistry:TriggerEvent("ProfessionsFrame.Show")
end

function HARNESS.closeProfessions()
    window.shown = false
    EventRegistry:TriggerEvent("ProfessionsFrame.Hide")
end

-- skipEvent: as SelectRecipe with skipSelectInList, which triggers nothing.
function HARNESS.selectRecipe(recipeId, skipEvent)
    form.currentRecipeInfo = recipeId and { recipeID = recipeId } or nil
    if not skipEvent then
        EventRegistry:TriggerEvent("Professions.RecipeSelected", craftingPage, {})
    end
end

-- The overview tab: the book page replaces the crafting page, and nothing else changes.
function HARNESS.showBookPage(shown)
    bookPage.shown = shown
    craftingPage.shown = not shown
end

-- The index would commit a recipe like this. record: characterKey, professionId, skillLevel,
-- maxSkillLevel (300 when not given), name, learned, maxTrivialLevel, outputItemId, quantityMin,
-- quantityMax, and reagents as { { itemId, quantity }, ... }.
function HARNESS.seedRecipe(recipeId, record)
    local ns = HARNESS_NS
    local reagents = {}
    for index, reagent in ipairs(record.reagents or {}) do
        reagents[index] = { itemId = reagent[1], quantity = reagent[2] }
    end
    local identity = { nameKind = ns.ClientRead.PLAIN, name = "Tester", realmKind = ns.ClientRead.PLAIN, realm = "Testrealm" }
    local profession = { name = "Alchemy", skillLevel = record.skillLevel or 240,
        maxSkillLevel = record.maxSkillLevel or 300, readAt = time() }
    local update = {
        recipeId = recipeId,
        name = record.name or ("Recipe " .. recipeId),
        learned = record.learned ~= false,
        maxTrivialLevel = record.maxTrivialLevel,
        schematic = {
            outputItemId = record.outputItemId,
            quantityMin = record.quantityMin or 1,
            quantityMax = record.quantityMax or record.quantityMin or 1,
            reagents = reagents,
        },
    }
    return ns.RecipeStore.CommitProfession(record.characterKey or HARNESS.guids.player, identity,
        record.professionId or 171, profession, { update }, "stub")
end

-- Item data ----------------------------------------------------------------------------------------

-- HARNESS.itemNames[itemId]; an id in HARNESS.uncachedItems has no name and is not cached.
HARNESS.itemNames = {}
HARNESS.uncachedItems = {}
HARNESS.itemDataRequests = 0

C_Item.GetItemNameByID = function(itemId)
    if HARNESS.uncachedItems[itemId] then
        return nil
    end
    return HARNESS.itemNames[itemId]
end
C_Item.IsItemDataCachedByID = function(itemId)
    return HARNESS.uncachedItems[itemId] == nil
end
C_Item.RequestLoadItemDataByID = function()
    HARNESS.itemDataRequests = HARNESS.itemDataRequests + 1
end

-- Kaydee's Vendor Item Database -----------------------------------------------------------------------

-- rows[itemId]        what VendorsFor answers, as is
-- generation          0 until the first VendorsFor builds the index, as Kaydee's does
-- raises              VendorsFor raises
-- generationRaises    Generation raises; generationAnswer replaces what it answers
-- calls               VendorsFor calls, and callsOutsideStep those made while stepDepth was 0;
--                     tests25.lua raises stepDepth while a WorkQueue step runs
HARNESS.kaydee = {
    rows = {}, generation = 0, raises = false, generationRaises = false, generationAnswer = nil,
    calls = 0, callsOutsideStep = 0, stepDepth = 0,
}

KaydeesVID = {
    VendorsFor = function(itemId)
        local kaydee = HARNESS.kaydee
        kaydee.calls = kaydee.calls + 1
        if kaydee.stepDepth == 0 then
            kaydee.callsOutsideStep = kaydee.callsOutsideStep + 1
        end
        if kaydee.raises then
            error("VendorsFor went wrong")
        end
        if kaydee.generation == 0 then
            kaydee.generation = 1
        end
        local rows = kaydee.rows[itemId]
        if rows == nil then
            return nil
        end
        return rows, { id = itemId }
    end,
    Generation = function()
        local kaydee = HARNESS.kaydee
        if kaydee.generationRaises then
            error("Generation went wrong")
        end
        if kaydee.generationAnswer ~= nil then
            return kaydee.generationAnswer
        end
        return kaydee.generation
    end,
}

-- One vendor row. marks: friendly, event, missing, limited, ext.
function HARNESS.vendorRow(price, count, marks)
    marks = marks or {}
    return {
        npc = { id = 1, name = "Vendor", event = marks.event },
        L = { price = price, count = count or 1, bundled = true, missing = marks.missing, limited = marks.limited, ext = marks.ext },
        friendly = marks.friendly ~= false,
    }
end
