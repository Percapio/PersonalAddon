-- Phase 26 harness stubs (Architecture/20261206-Phase26.md section 11.1): the auction house's
-- window, and recipes and prices as the index and a scan leave them. Loaded after stubs25.lua for
-- every session. Whether the auction house is open is stubs23.lua's HARNESS.auction.open.

CreateFrame("Frame", "AuctionHouseFrame", UIParent)

-- As in play, the auction house opens the bags and closes them.
function HARNESS.openAuctionHouse()
    HARNESS.auction.open = true
    ContainerFrameCombinedBags:Show()
end

function HARNESS.closeAuctionHouse()
    HARNESS.auction.open = false
    ContainerFrameCombinedBags:Hide()
end

-- seedRecipes' characters: the player's own, another, and one whose name was never read.
HARNESS.goldCharacters = {
    main = { key = HARNESS.guids.player, name = "Tester" },
    alt = { key = "Player-1-00000002", name = "Alt" },
    ghost = { key = "Player-1-00000003" },
}

-- Empties the recipe store, then commits each character's Alchemy as its window would.
-- list: { id, name, product, reagents = { { itemId, quantity }, ... }, by = { main = learned } },
-- where by says which characters' windows list the recipe, and whether each learned it.
function HARNESS.seedRecipes(list)
    local ns = HARNESS_NS
    ns.RecipeStore.Clear()
    for tag, character in pairs(HARNESS.goldCharacters) do
        local updates = {}
        for _, recipe in ipairs(list) do
            if recipe.by[tag] ~= nil then
                local reagents = {}
                for index, reagent in ipairs(recipe.reagents) do
                    reagents[index] = { itemId = reagent[1], quantity = reagent[2] }
                end
                updates[#updates + 1] = {
                    recipeId = recipe.id, name = recipe.name, learned = recipe.by[tag],
                    schematic = { outputItemId = recipe.product, quantityMin = 1, quantityMax = 1, reagents = reagents },
                }
            end
        end
        if #updates > 0 then
            local identity = {
                nameKind = character.name and ns.ClientRead.PLAIN or ns.ClientRead.WITHHELD, name = character.name,
                realmKind = ns.ClientRead.PLAIN, realm = "Testrealm",
            }
            ns.RecipeStore.CommitProfession(character.key, identity, 171,
                { name = "Alchemy", skillLevel = 240, maxSkillLevel = 300, readAt = time() }, updates, "stub")
        end
    end
end

-- The last scan's prices: { [itemId] = { unitBuyout, listings, quantity } }.
function HARNESS.seedPrices(entries, ageSeconds)
    local count = 0
    for _ in pairs(entries) do
        count = count + 1
    end
    HARNESS_NS.PriceStore.Replace({
        scannedAt = time() - (ageSeconds or 0), rowsRead = 100, itemsPriced = count, partial = false, entries = entries,
    })
end
