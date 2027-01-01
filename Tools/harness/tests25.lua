-- Phase 25 offline checks (Architecture/20261206-Phase25.md section 13.1).
-- Sessions: "phase25", with Kaydee's stub; "phase25-nokaydee", without it.
-- Check names follow the design's groups: C the cost model, K the Kaydee bridge, P the panel,
-- N names, Z zones, U the command, L lifecycle, S structure, V the version. R is the recipe
-- store's two reads (section 5.2). G is the skill-ups until green (Architecture/20261206-
-- Patch05.md section 10.1). SK is the skill line at and before the profession's maximum
-- (Architecture/20261231-Patch08.md section 7.1); SK7 to SK9 are in tests23.lua.

local ns = HARNESS_NS
local format = string.format
local passed, failures = 0, {}
-- Lines these checks cause on purpose.
HARNESS.expectedFaults = { "Kaydee's vendor prices are off", "zone line raised" }

local function check(name, condition, detail)
    if condition then
        passed = passed + 1
    else
        failures[#failures + 1] = name .. (detail ~= nil and (" -- " .. tostring(detail)) or "")
    end
end

local function slash(text)
    SlashCmdList.PERSONALADDON_DEBUG(text)
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return table.concat(lines, "\n")
end

local function saidTimes(needle)
    local count = 0
    for _, line in ipairs(HARNESS.chat) do
        if line:find(needle, 1, true) then
            count = count + 1
        end
    end
    return count
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

local function frames(count)
    for _ = 1, count do
        HARNESS.frame()
    end
end

-- One poll at least, and the frames a redraw it asks for takes.
local function tick()
    HARNESS.advance(1.1)
    frames(4)
end

local SESSION = HARNESS_SESSION
local NOKAYDEE = SESSION == "phase25-nokaydee"
local kaydee = HARNESS.kaydee
local vendorRow = HARNESS.vendorRow

-- Before login -----------------------------------------------------------------------------------

if NOKAYDEE then
    KaydeesVID = nil
end
PersonalAddonPrices, PersonalAddonRecipes = nil, nil

-- K9: the stub counts a vendor lookup made outside a WorkQueue step, so it must know one is running.
local startJob = ns.WorkQueue.Start
ns.WorkQueue.Start = function(ownerId, label, step)
    return startJob(ownerId, label, function(job)
        kaydee.stepDepth = kaydee.stepDepth + 1
        local ok, outcome, reason = pcall(step, job)
        kaydee.stepDepth = kaydee.stepDepth - 1
        if not ok then
            error(outcome, 0)
        end
        return outcome, reason
    end)
end

-- S3: the profession window as it stood, apart from what the harness's own helpers move.
local HELPER_FIELDS = { shown = true, currentRecipeInfo = true }
local function fieldsOf(frame)
    local fields = {}
    for key, value in pairs(frame) do
        if not HELPER_FIELDS[key] then
            fields[key] = value
        end
    end
    return fields
end
local watchedFrames = {
    ProfessionsFrame, ProfessionsFrame.CraftingPage, ProfessionsFrame.BookPage, ProfessionsFrame.CraftingPage.SchematicForm,
}
local fieldsBefore = {}
for index, frame in ipairs(watchedFrames) do
    fieldsBefore[index] = fieldsOf(frame)
end

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

local Panel = ns.CraftPanel
local function inspect()
    return Panel.Inspect()
end

-- The panel's lines as text, "left = right", one a line.
local function panelText()
    local parts = {}
    for index, line in ipairs(inspect().lines) do
        parts[index] = line.right ~= "" and (line.left .. " = " .. line.right) or line.left
    end
    return table.concat(parts, "\n")
end

local function has(needle)
    return panelText():find(needle, 1, true) ~= nil
end

local function craftCounter(name)
    return counter("craftPanel", name)
end

-- Selects a recipe with the window open, and lets its redraw run.
local function show(recipeId)
    HARNESS.selectRecipe(recipeId)
    frames(3)
end

local function hover(itemId, tooltip)
    tooltip = tooltip or GameTooltip
    HARNESS.hoverItem(tooltip, { type = Enum.TooltipDataType.Item, id = itemId })
    return HARNESS.linesOf(tooltip)
end

local function zoned(itemId, tooltip)
    return hover(itemId, tooltip):find("Found in: ", 1, true) ~= nil
end

-- Fixtures -----------------------------------------------------------------------------------------

-- Reagents. The three App. F names are on purpose: the herb has no vendor, the leaf only a
-- limited-stock one, and the ore a vendor who keeps it in stock.
local HERB, VIAL, ROOT, DUST, LEAF, ORE, LATE = 7500, 7501, 7502, 7503, 7504, 7505, 7506
HARNESS.itemNames[HERB] = "Peacebloom"
HARNESS.itemNames[VIAL] = "Test Vial"
HARNESS.itemNames[ROOT] = "Test Root"
HARNESS.itemNames[DUST] = "Test Dust"
HARNESS.itemNames[LEAF] = "Silverleaf"
HARNESS.itemNames[ORE] = "Copper Ore"
HARNESS.itemNames[LATE] = "Test |cffff0000Latecomer"
kaydee.rows[VIAL] = { vendorRow(4) }
kaydee.rows[DUST] = { vendorRow(10, 3) }
kaydee.rows[LEAF] = { vendorRow(5, 1, { limited = true }) }
kaydee.rows[ORE] = { vendorRow(50) }

-- Products: two listed, and two only a vendor buys. A vendor buys the elixir too, for when
-- there is no scan.
local ELIXIR, TRINKET, TOKEN, RELIC = 8500, 8501, 8502, 8503
HARNESS.addTradeItem(ELIXIR, 30)
HARNESS.addTradeItem(TOKEN, 25)
HARNESS.addTradeItem(RELIC, 40)

local function setPrices(ageSeconds, entries)
    local count = 0
    for _ in pairs(entries) do
        count = count + 1
    end
    ns.PriceStore.Replace({
        scannedAt = time() - ageSeconds, rowsRead = 100, itemsPriced = count, partial = false, entries = entries,
    })
end

local function standardPrices(ageSeconds, herbPrice)
    setPrices(ageSeconds or 0, {
        [HERB] = { herbPrice or 15, 4, 40 }, [LEAF] = { 21, 2, 9 }, [ORE] = { 60, 2, 9 }, [LATE] = { 7, 1, 1 },
        [ELIXIR] = { 100, 3, 3 }, [TRINKET] = { 10, 1, 1 },
    })
end

local MAIN, OTHER, PART, YIELD, BIG, GREY, NOGREY, FOREIGN, LOSS, BARREN, FINE, WORTH, UNREAD, SLOW, ZONES =
    9500, 9501, 9502, 9503, 9504, 9505, 9506, 9507, 9508, 9509, 9510, 9511, 9512, 9513, 9514
local UNKNOWN_A, UNKNOWN_B, UNKNOWN_C = 9600, 9601, 9602

local function seedAll()
    local seed = HARNESS.seedRecipe
    seed(MAIN, { name = "Elixir |cffff0000of Testing", outputItemId = ELIXIR, reagents = { { HERB, 2 }, { VIAL, 1 } }, maxTrivialLevel = 260 })
    seed(OTHER, { outputItemId = ELIXIR, reagents = { { LEAF, 3 } }, maxTrivialLevel = 241 })
    seed(PART, { outputItemId = ELIXIR, reagents = { { HERB, 1 }, { ROOT, 3 } } })
    seed(YIELD, { outputItemId = ELIXIR, quantityMin = 2, quantityMax = 4, reagents = { { HERB, 1 } } })
    local many = {}
    for index = 1, 10 do
        many[index] = { 7600 + index, 1 }
        HARNESS.itemNames[7600 + index] = "Test Scrap " .. index
    end
    seed(BIG, { outputItemId = ELIXIR, reagents = many })
    seed(GREY, { outputItemId = ELIXIR, reagents = { { HERB, 1 } }, maxTrivialLevel = 200 })
    seed(NOGREY, { outputItemId = ELIXIR, reagents = { { HERB, 1 } } })
    seed(FOREIGN, { characterKey = "Player-9-00000009", professionId = 333, outputItemId = ELIXIR,
        reagents = { { HERB, 1 } }, maxTrivialLevel = 250 })
    seed(LOSS, { outputItemId = TRINKET, reagents = { { HERB, 4 } } })
    seed(BARREN, { reagents = { { HERB, 1 } } })
    seed(FINE, { outputItemId = ELIXIR, reagents = { { DUST, 2 } } })
    seed(WORTH, { outputItemId = TOKEN, reagents = { { HERB, 1 } } })
    seed(UNREAD, { outputItemId = RELIC, reagents = { { HERB, 1 } } })
    seed(SLOW, { outputItemId = ELIXIR, reagents = { { LATE, 1 } } })
    seed(ZONES, { outputItemId = ELIXIR, reagents = { { HERB, 1 }, { ORE, 1 }, { LEAF, 1 } } })
end

-- The version check moved to tests26.lua with Phase 26.
check("V1 the feature enables", (ns.Registry.State("craftPanel")) == ns.FEATURE_STATE.ENABLED, ns.Registry.State("craftPanel"))

-- C: the cost model, driven directly -----------------------------------------------------------------

local function costChecks()
    local Cost, SOURCE, SALE = ns.CraftCost.Cost, ns.CraftCost.SOURCE, ns.CraftCost.SALE
    local PRICE = ns.KaydeeBridge.PRICE

    local function inputs(auction, vendor, sell, cutPercent)
        return {
            auctionPrice = function(itemId)
                if auction[itemId] then
                    return ns.PriceStore.PRICED, auction[itemId], 3
                end
                return ns.PriceStore.UNPRICED
            end,
            vendorPrice = function(itemId)
                if vendor and vendor[itemId] then
                    return PRICE.KNOWN, vendor[itemId]
                end
                return PRICE.PENDING
            end,
            sellPrice = function(itemId) return sell and sell[itemId] end,
            cutPercent = cutPercent or 5,
        }
    end

    local function recipe(reagents, outputItemId, quantityMin)
        local needs = {}
        for index, reagent in ipairs(reagents) do
            needs[index] = { itemId = reagent[1], quantity = reagent[2] }
        end
        return { recipeId = 1, professionId = 171, name = "x", outputItemId = outputItemId,
            quantityMin = quantityMin or 1, quantityMax = quantityMin or 1, reagents = needs }
    end

    local costing = Cost(recipe({ { 1, 1 }, { 2, 1 } }, 9), inputs({ [1] = 15, [2] = 15, [9] = 100 }, { [1] = 10, [2] = 20 }))
    check("C1 the cheaper of vendor and auction wins, with its source",
        costing.reagents[1].unit == 10 and costing.reagents[1].source == SOURCE.VENDOR
        and costing.reagents[2].unit == 15 and costing.reagents[2].source == SOURCE.AUCTION and costing.cost == 25,
        format("%s %s, %s %s", tostring(costing.reagents[1].unit), costing.reagents[1].source,
            tostring(costing.reagents[2].unit), costing.reagents[2].source))

    costing = Cost(recipe({ { 1, 1 } }, 9), inputs({ [1] = 15, [9] = 100 }, { [1] = 15 }))
    check("C2 a tie goes to the vendor", costing.reagents[1].source == SOURCE.VENDOR, costing.reagents[1].source)

    costing = Cost(recipe({ { 1, 2 }, { 2, 1 } }, 9), inputs({ [1] = 15, [9] = 100 }))
    check("C3 an unpriced reagent makes the cost incomplete, with no profit", costing.complete == false
        and costing.cost == 30 and costing.profit == nil and costing.margin == nil
        and costing.reagents[2].source == SOURCE.UNPRICED and costing.reagents[2].subtotal == nil
        and costing.saleValue == 100)

    costing = Cost(recipe({ { 1, 2 } }, 9, 3), inputs({ [1] = 10, [9] = 37 }))
    check("C4 sale, cut rounded down, and profit", costing.sale == SALE.AUCTION and costing.saleValue == 111
        and costing.cut == 5 and costing.listings == 3 and costing.profit == 86,
        format("%s %s %s", tostring(costing.saleValue), tostring(costing.cut), tostring(costing.profit)))
    check("C5 margin is profit over cost", costing.margin == 86 / 20, costing.margin)
    costing = Cost(recipe({ { 1, 2 } }, 9, 3), inputs({ [1] = 10, [9] = 37 }, nil, nil, 100))
    check("C4 a cut of 100% takes the whole sale", costing.cut == 111 and costing.profit == -20)
    costing = Cost(recipe({ { 1, 1 } }, 9), inputs({ [9] = 100 }, { [1] = 0.2 }))
    check("C5 no margin on a cost of 0", costing.cost == 0 and costing.complete and costing.profit == 95
        and costing.margin == nil, tostring(costing.margin))

    costing = Cost(recipe({ { 1, 1 } }, 9, 2), inputs({ [1] = 10 }, nil, { [9] = 25 }))
    check("C6 no auction price: the vendor's, with no cut", costing.sale == SALE.VENDOR and costing.saleValue == 50
        and costing.cut == nil and costing.profit == 40)
    costing = Cost(recipe({ { 1, 1 } }, 9), inputs({ [1] = 10, [9] = 20 }, nil, { [9] = 25 }))
    check("C6 an auction price is used even below the vendor's", costing.sale == SALE.AUCTION and costing.saleValue == 20)

    costing = Cost(recipe({ { 1, 1 } }, nil), inputs({ [1] = 10 }))
    check("C7 no product: nothing to sell, no profit", costing.sale == SALE.NOTHING and costing.complete
        and costing.saleValue == nil and costing.profit == nil)

    costing = Cost(recipe({ { 1, 2 } }, 9), inputs({ [9] = 100 }, { [1] = 10 / 3 }))
    check("C8 a fractional unit rounds per subtotal", costing.reagents[1].subtotal == 7 and costing.cost == 7,
        costing.cost)

    costing = Cost(recipe({ { 1, 1 } }, 9), inputs({ [1] = 10 }))
    check("C9 an unread sell price is not nothing to sell", costing.sale == SALE.UNREAD and costing.profit == nil,
        costing.sale)
    costing = Cost(recipe({ { 1, 1 } }, 9), inputs({ [1] = 10 }, nil, { [9] = 0 }))
    check("C9 a sell price of 0 is", costing.sale == SALE.NOTHING and costing.profit == nil, costing.sale)
    HARNESS.addTradeItem(8600, 25)
    HARNESS.uncachedItems[8600] = true
    local callsBefore = HARNESS.tradeItemInfoCalls
    local unread = ns.CraftCost.Inputs().sellPrice(8600)
    local callsAfter = HARNESS.tradeItemInfoCalls
    HARNESS.uncachedItems[8600] = nil
    check("C9 a sell price is read only for a cached item", unread == nil and callsAfter == callsBefore
        and ns.CraftCost.Inputs().sellPrice(8600) == 25, format("%s, %d calls", tostring(unread), callsAfter - callsBefore))

    costing = Cost(recipe({}, 9), inputs({ [9] = 100 }))
    check("C10 a recipe with no reagents is incomplete", costing.complete == false and costing.profit == nil)
end

-- R: the recipe store's reads --------------------------------------------------------------------------

local function storeChecks()
    local Store = ns.RecipeStore
    local copy = Store.Recipe(MAIN)
    check("R1 a recipe reads whole", copy and copy.outputItemId == ELIXIR and copy.quantityMin == 1
        and #copy.reagents == 2 and copy.reagents[1].itemId == HERB and copy.maxTrivialLevel == 260)
    copy.reagents[1].itemId = 1
    check("R1 and is a copy", Store.Recipe(MAIN).reagents[1].itemId == HERB)
    check("R1 an unknown recipe is nil", Store.Recipe(UNKNOWN_A) == nil)

    local record = PersonalAddonRecipes.recipes[MAIN]
    local malformedBefore = counter("recipeStore", "recordsMalformed")
    local kept, wrong = {}, { quantityMin = 0, quantityMax = "x", outputItemId = 1.5, name = 7, reagents = { { itemId = HERB, quantity = 0 } } }
    local refused = 0
    for field, value in pairs(wrong) do
        kept[field], record[field] = record[field], value
        if Store.Recipe(MAIN) == nil then
            refused = refused + 1
        end
        record[field] = kept[field]
    end
    check("R2 a malformed field refuses the record, counted", refused == 5
        and counter("recipeStore", "recordsMalformed") == malformedBefore + 5, refused)
    local reagents = record.reagents
    record.reagents = nil
    check("R2 so does a schematic not read yet, uncounted", Store.Recipe(MAIN) == nil
        and counter("recipeStore", "recordsMalformed") == malformedBefore + 5)
    record.reagents = reagents

    local skill = Store.Skill(HARNESS.guids.player, 171)
    check("R3 a skill reads", skill and skill.skillLevel == 240 and skill.maxSkillLevel == 300)
    check("R3 and is nil for a profession or a character not indexed", Store.Skill(HARNESS.guids.player, 333) == nil
        and Store.Skill("Player-0-0", 171) == nil)
end

-- G: skill-ups until green (Patch 05) ----------------------------------------------------------------------
--
-- Real recipes, from Core/RecipeColourData.lua. Their yellow and grey points are in each comment:
-- when a rebuild of the data moves one, its check takes another recipe.

-- The recipe index's colour check: one pass over ten recipes, at skill 240.
local function colourCheckChecks()
    local SHOWN = Enum.TradeskillRelativeDifficulty
    local function add(recipeId, greyPoint, shown, learned)
        HARNESS.addRecipe(recipeId, "Colour " .. recipeId, learned ~= false, greyPoint,
            HARNESS.schematic(ELIXIR, { { HERB, 1 } }), { relativeDifficulty = shown })
    end
    add(8895, 265, SHOWN.Optimal)          -- 245, 265: orange
    add(4942, 270, SHOWN.Medium)           -- 230, 270: yellow
    add(1251733, 245, SHOWN.Medium)        -- 240, 245: at its yellow point
    add(3454, 260, SHOWN.Easy)             -- 220, 260: at its green point
    add(13661, 240, SHOWN.Trivial)         -- 200, 240: at its grey point
    add(22808, 270, SHOWN.Easy)            -- 230, 270: yellow, and shown green
    add(11457, 275, SHOWN.Medium)          -- 230, 270: the client's grey point is another
    add(12755, 270, HARNESS.SECRET)        -- 230, 270: the colour withheld
    add(9700, 260, SHOWN.Medium)           -- not in the data
    add(13815, 270, SHOWN.Easy, false)     -- 230, 270: not learned

    local function pass()
        HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
        frames(6)
    end
    local function counted()
        return format("%d agree, %d differ, %d unknown", counter("recipeIndex", "coloursAgree"),
            counter("recipeIndex", "coloursDiffer"), counter("recipeIndex", "coloursUnknown"))
    end
    local function notes()
        local _, session = ns.Diagnostics.Sessions()
        local messages = {}
        for _, note in ipairs(session.faults) do
            if note.featureId == "recipeIndex" then
                messages[#messages + 1] = note.message
            end
        end
        return messages
    end
    local function notedOnce()
        local messages = notes()
        return #messages == 1 and messages[1] == "recipe 22808 at skill 240: the client shows Green, its points "
            .. "(yellow 230, green 250, grey 270) give Yellow"
    end

    pass()
    check("G6 a pass compares each learned recipe's colour", counted() == "5 agree, 1 differ, 3 unknown", counted())
    check("G7 the first difference is noted", notedOnce(), table.concat(notes(), "; "))
    pass()
    check("G7 and only the first", counted() == "10 agree, 2 differ, 6 unknown" and notedOnce(),
        counted() .. "; " .. table.concat(notes(), "; "))

    local committed = counter("recipeIndex", "passesCommitted")
    slash("off recipeIndex")
    Enum.TradeskillRelativeDifficulty = nil
    slash("on recipeIndex")
    pass()
    check("G8 without the colours' names the index still commits, and every colour is unknown",
        counter("recipeIndex", "passesCommitted") == committed + 1 and counted() == "10 agree, 2 differ, 15 unknown",
        counted())
    slash("off recipeIndex")
    Enum.TradeskillRelativeDifficulty = SHOWN
    slash("on recipeIndex")
    pass()
    check("G7 nor again when the index is turned off and on", counted() == "15 agree, 3 differ, 18 unknown" and notedOnce(),
        counted() .. "; " .. table.concat(notes(), "; "))
    HARNESS.trade.recipeIds, HARNESS.trade.recipes, HARNESS.trade.schematics = {}, {}, {}
end

-- The panel's skill line, with the window open. Each seed sets its profession's skill: 240, or
-- as given, in a profession of its own.
local function skillLineChecks()
    local function line(recipeId, greyPoint, professionId, skillLevel)
        HARNESS.seedRecipe(recipeId, { outputItemId = ELIXIR, reagents = { { HERB, 1 } }, maxTrivialLevel = greyPoint,
            professionId = professionId, skillLevel = skillLevel })
        show(recipeId)
        return inspect().lines[1].left
    end
    local function drawn()
        local colour = inspect().rows[1].left.textColor
        return format("%.0f %.0f %.0f", colour[1] * 255, colour[2] * 255, colour[3] * 255)
    end
    local BLUE = "157 217 243"

    local orange = line(8895, 265)         -- 245, 265
    check("G1 both counts for an orange recipe", orange == "15 skill-ups to green at 255, 25 to grey at 265", orange)
    check("G10 in the user's blue", drawn() == BLUE, drawn())
    local yellow = line(4942, 270)         -- 230, 270
    check("G1 and for a yellow one", yellow == "10 skill-ups to green at 250, 30 to grey at 270", yellow)
    check("G10 in blue", drawn() == BLUE, drawn())
    local green = line(3454, 260)          -- 220, 260
    check("G2 a recipe is green at its green point", green == "20 skill-ups left, grey at 260", green)
    check("G10 and still in blue", drawn() == BLUE, drawn())
    local odd = line(1251733, 245, 185, 241)   -- 240, 245
    check("G3 an odd sum rounds down, and one skill-up is singular", odd == "1 skill-up to green at 242, 4 to grey at 245", odd)
    local straight = line(1252300, 255)    -- 255, 255
    check("G4 no green point before the grey one", straight == "15 skill-ups left, grey at 255", straight)
    local moved = line(11457, 275)         -- 230, 270
    check("G5 points whose grey point is not the client's", moved == "35 skill-ups left, grey at 275", moved)
    show(GREY)
    local quiet = inspect().rows[1].left.textColor
    check("G10 and a grey recipe's line in grey", has("Grey: no skill-ups") and quiet[1] == 0.7 and quiet[2] == 0.7
        and quiet[3] == 0.7, drawn())
end

-- SK: the skill line where the profession's maximum comes in (Patch 08) ------------------------------------
--
-- Each recipe is committed in profession 129, at the skill and the maximum given, and shown.
local function maximumChecks()
    local BLUE, QUIET = "157 217 243", "178 178 178"
    local GREY_POINT = { [4942] = 270, [8895] = 265, [3454] = 260, [17580] = 350 }

    local function commit(recipeId, skillLevel, maxSkillLevel)
        HARNESS.seedRecipe(recipeId, { outputItemId = ELIXIR, reagents = { { HERB, 1 } }, maxTrivialLevel = GREY_POINT[recipeId],
            professionId = 129, skillLevel = skillLevel, maxSkillLevel = maxSkillLevel })
    end
    -- The panel's first row as drawn: its text, and its colour.
    local function expect(name, text, colour)
        local row = inspect().rows[1].left
        local drawn = format("%.0f %.0f %.0f", row.textColor[1] * 255, row.textColor[2] * 255, row.textColor[3] * 255)
        check(name, row.text == text and drawn == colour, row.text .. " / " .. drawn)
    end
    local function line(name, recipeId, skillLevel, maxSkillLevel, text, colour)
        commit(recipeId, skillLevel, maxSkillLevel)
        show(recipeId)
        expect(name, text, colour)
    end

    line("SK1 both counts, the second to the cap", 4942, 240, 260,          -- 230, 270
        "10 skill-ups to green at 250, 20 to your cap at 260", BLUE)
    line("SK2 a green point at the cap is not counted to", 4942, 240, 250,
        "10 skill-ups left, your cap is 250", BLUE)
    line("SK2 nor one past it", 8895, 240, 250,                             -- 245, 265
        "10 skill-ups left, your cap is 250", BLUE)
    line("SK2 one skill-up, in the singular", 3454, 240, 241,               -- 220, 260
        "1 skill-up left, your cap is 241", BLUE)
    line("SK3 a cap at the grey point is not named", 4942, 240, 270,
        "10 skill-ups to green at 250, 30 to grey at 270", BLUE)
    line("SK3 nor one past it, for a recipe that is green", 3454, 240, 300,
        "20 skill-ups left, grey at 260", BLUE)
    line("SK4 at a maximum that training raises", 4942, 225, 225,
        "No skill-ups until you train past 225", QUIET)
    commit(4942, 225, 300)
    tick()
    expect("SK4 and the counts again once trained, by the poll",
        "25 skill-ups to green at 250, 45 to grey at 270", BLUE)
    line("SK5 at the highest skill", 17580, 300, 300,                       -- 310, 350
        "No skill-ups: 300 is the highest", QUIET)
    line("SK5 at a maximum past it, that maximum", 17580, 315, 315,
        "No skill-ups: 315 is the highest", QUIET)
    line("SK5 one below it", 17580, 299, 300,
        "1 skill-up left, your cap is 300", BLUE)
    line("SK6 grey comes before the maximum", 3454, 300, 300,
        "Grey: no skill-ups", QUIET)
end

local function colourDataChecks()
    local data = ns.RECIPE_COLOUR_DATA
    local recipes, seen, wrong = 0, {}, {}
    local function whole(value, minimum)
        return type(value) == "number" and value % 1 == 0 and value >= minimum
    end
    for index, row in ipairs(data.rows) do
        local yellow, grey, ids = row[1], row[2], row[3]
        if not (whole(yellow, 1) and whole(grey, yellow)) then
            wrong[#wrong + 1] = "row " .. index
        end
        for id in ids:gmatch("%S+") do
            recipes = recipes + 1
            if seen[id] or not id:find("^[1-9]%d*$") then
                wrong[#wrong + 1] = id
            end
            seen[id] = true
        end
    end
    check("G9 the data: 2,544 recipes, each once, with points in order", recipes == 2544 and #wrong == 0,
        format("%d recipes; %s", recipes, table.concat(wrong, " ")))
    check("G9 from a client build", data.build:find("^%d+%.%d+%.%d+%.%d+$") ~= nil, data.build)
end

-- K: the bridge ------------------------------------------------------------------------------------------

-- A bridge of its own, not yet asked anything: the addon's stands down at most once a UI load.
local function freshBridge(overrides)
    kaydee.generation, kaydee.raises, kaydee.generationRaises, kaydee.generationAnswer = 0, false, false, nil
    local sandbox = setmetatable(overrides or {}, { __index = ns })
    assert(loadstring(HARNESS_SOURCES["Core/KaydeeBridge.lua"], "@Core/KaydeeBridge.lua"))("PersonalAddon", sandbox)
    sandbox.KaydeeBridge.Attach()
    return sandbox.KaydeeBridge
end

-- As a WorkQueue step would.
local function resolve(bridge, itemIds, budget)
    kaydee.stepDepth = kaydee.stepDepth + 1
    local pending, asked = bridge.Resolve(itemIds, budget or 8)
    kaydee.stepDepth = kaydee.stepDepth - 1
    return pending, asked
end

local function priceOf(bridge, itemId)
    local kind, unit = bridge.UnitPrice(itemId)
    return unit and format("%s:%s", kind, tostring(unit)) or kind
end

local function bridgeCounter(name)
    return counter("kaydeeBridge", name)
end

local function bridgeChecks()
    local STATE = ns.KaydeeBridge.STATE

    local installed = KaydeesVID
    KaydeesVID = nil
    local absent = freshBridge()
    KaydeesVID = installed
    local pending, asked = resolve(absent, { 6001 })
    check("K1 absent: every answer is NoVendor", absent.Inspect().status == STATE.ABSENT
        and priceOf(absent, 6001) == "NoVendor" and pending == 0 and asked == 0, absent.Inspect().status)

    kaydee.rows[6001] = {
        vendorRow(10), vendorRow(1, 1, { friendly = false }), vendorRow(2, 1, { event = "Fair" }),
        vendorRow(3, 1, { missing = 5 }), vendorRow(4, 1, { limited = true }), vendorRow(45, 5),
    }
    local bridge = freshBridge()
    check("K2 pending until resolved", bridge.Inspect().status == STATE.READY and priceOf(bridge, 6001) == "Pending")
    pending, asked = resolve(bridge, { 6001, 6999 })
    check("K2 only friendly, permanent, present, unlimited rows count, the lowest per unit",
        priceOf(bridge, 6001) == "Known:9", priceOf(bridge, 6001))
    check("K2 an item Kaydee does not know has no vendor", priceOf(bridge, 6999) == "NoVendor" and pending == 0 and asked == 2)

    kaydee.rows[6002] = {
        vendorRow(nil, 1, { ext = true }), vendorRow(5, 1, { ext = true }), vendorRow(nil), vendorRow(0),
        vendorRow("junk", 1, { friendly = false }), vendorRow(12),
    }
    kaydee.rows[6003] = { vendorRow(nil) }
    local skippedBefore = bridgeCounter("rowsSkipped")
    resolve(bridge, { 6002, 6003 })
    check("K3 rows with no usable price are skipped and counted, and the bridge stays Ready",
        bridge.Inspect().status == STATE.READY and priceOf(bridge, 6002) == "Known:12"
        and priceOf(bridge, 6003) == "NoVendor" and bridgeCounter("rowsSkipped") == skippedBefore + 6,
        format("%s, %s, %d skipped", bridge.Inspect().status, priceOf(bridge, 6002), bridgeCounter("rowsSkipped") - skippedBefore))

    -- K8 before the stand-downs: a budget.
    pending, asked = resolve(bridge, { 6101, 6102, 6103, 6104, 6105 }, 2)
    check("K8 Resolve asks at most its budget, and says how many", pending == 3 and asked == 2,
        format("%s pending, %s asked", tostring(pending), tostring(asked)))

    local malformed = {
        { "an answer that is not a list", "junk" },
        { "a row that is not a table", { "junk" } },
        { "a row with no vendor", { { L = { price = 1, count = 1 }, friendly = true } } },
        { "a row with no listing", { { npc = {}, friendly = true } } },
        { "a fractional price", { vendorRow(1.5) } },
        { "a negative price", { vendorRow(-3) } },
        { "a price of another type", { vendorRow("7") } },
        { "a price the client hides", { vendorRow(HARNESS.SECRET) } },
        { "a price too large", { vendorRow(ns.KAYDEE_PRICE_MAXIMUM + 1) } },
        { "an empty stack", { vendorRow(5, 0) } },
    }
    for _, case in ipairs(malformed) do
        local standDowns = bridgeCounter("standDowns")
        bridge = freshBridge()
        resolve(bridge, { 6001 })
        local generation = bridge.Generation()
        kaydee.rows[6009] = case[2]
        pending = resolve(bridge, { 6009 })
        check("K4 " .. case[1] .. " stands the bridge down", bridge.Inspect().status == STATE.STOOD_DOWN
            and priceOf(bridge, 6001) == "NoVendor" and priceOf(bridge, 6009) == "NoVendor" and pending == 0
            and bridge.Generation() == generation + 1 and bridgeCounter("standDowns") == standDowns + 1,
            bridge.Inspect().status)
    end
    kaydee.rows[6009] = nil
    check("K4 said once a UI load", saidTimes("Kaydee's vendor prices are off until /reload") == 1,
        saidTimes("Kaydee's vendor prices are off until /reload"))

    bridge = freshBridge()
    resolve(bridge, { 6001 })
    kaydee.raises = true
    resolve(bridge, { 6010 })
    check("K5 a raise stands it down", bridge.Inspect().status == STATE.STOOD_DOWN and priceOf(bridge, 6001) == "NoVendor")
    check("K5 and Kaydee's own error text stays out of chat", saidTimes("VendorsFor went wrong") == 0)

    bridge = freshBridge()
    local clears = bridgeCounter("cacheClears")
    local polled = bridge.Generation()
    resolve(bridge, { 6001 })
    check("K6 Kaydee's first build clears and advances nothing", kaydee.generation == 1 and bridge.Generation() == polled
        and priceOf(bridge, 6001) == "Known:9" and bridgeCounter("cacheClears") == clears,
        format("%d -> %d, %s", polled, bridge.Generation(), priceOf(bridge, 6001)))
    local calls = kaydee.calls
    pending, asked = resolve(bridge, { 6001 })
    check("K6 the cache is reused", kaydee.calls == calls and pending == 0 and asked == 0)
    kaydee.generation = 2
    check("K6 until Kaydee's generation moves", bridge.Generation() == polled + 1 and priceOf(bridge, 6001) == "Pending"
        and bridgeCounter("cacheClears") == clears + 1, priceOf(bridge, 6001))

    bridge = freshBridge({ KAYDEE_CACHE_CAPACITY = 2 })
    local full = bridgeCounter("cacheFull")
    pending, asked = resolve(bridge, { 6001, 6002, 6003 })
    check("K7 a full cache keeps its answers, and nothing stays pending", pending == 0 and asked == 2
        and priceOf(bridge, 6001) == "Known:9" and priceOf(bridge, 6002) == "Known:12"
        and priceOf(bridge, 6003) == "NoVendor" and bridgeCounter("cacheFull") == full + 1,
        format("%s pending, %s, %s", tostring(pending), priceOf(bridge, 6001), priceOf(bridge, 6003)))
    resolve(bridge, { 6003 })
    check("K7 said once", saidTimes("the vendor price cache is full") == 1 and priceOf(bridge, 6001) == "Known:9")

    bridge = freshBridge()
    resolve(bridge, { 6001 })
    calls = kaydee.calls
    priceOf(bridge, 6001)
    priceOf(bridge, 6777)
    check("K9 UnitPrice never asks Kaydee", kaydee.calls == calls)

    for _, answer in ipairs({ "seven", HARNESS.SECRET, {} }) do
        bridge = freshBridge()
        resolve(bridge, { 6001 })
        kaydee.generationAnswer = answer
        local generation = bridge.Generation()
        check("K10 a generation that is not a plain number stands it down: " .. tostring(answer),
            bridge.Inspect().status == STATE.STOOD_DOWN and generation == 1, bridge.Inspect().status)
    end
    bridge = freshBridge()
    kaydee.generationRaises = true
    pending = resolve(bridge, { 6001 })
    check("K10 so does one that raises", bridge.Inspect().status == STATE.STOOD_DOWN and pending == 0)

    kaydee.generation, kaydee.raises, kaydee.generationRaises, kaydee.generationAnswer = 0, false, false, nil
    kaydee.calls, kaydee.callsOutsideStep = 0, 0
end

-- P: the panel ----------------------------------------------------------------------------------------------

local function panelChecks()
    HARNESS.selectRecipe(MAIN, true)
    HARNESS.openProfessions()
    check("P1 nothing is drawn inside the callback", inspect().visible == false)
    HARNESS.frame()
    check("P1 nor in Dispatch's frame", inspect().visible == false)
    HARNESS.frame()
    check("P1 shown a frame later, by the queue", inspect().visible == true and inspect().frame.shown == true
        and inspect().polling == true, tostring(inspect().view.reason))

    -- P10 here, before anything moves the panel.
    local point = inspect().frame.points
    check("P10 anchored to the window's right edge, clear of its tabs", #point == 1 and point[1][1] == "TOPLEFT"
        and point[1][2] == ProfessionsFrame and point[1][3] == "TOPRIGHT" and point[1][4] == 80 and point[1][5] == 0,
        format("%d points, %s", #point, tostring(point[1] and point[1][4])))

    local expected = {
        "20 skill-ups left, grey at 260",
        "2 × Peacebloom = coins:15 auction · coins:30",
        "1 × Test Vial = coins:4 vendor · coins:4",
        "Cost = coins:34",
        "Sells for (3 listings) = coins:100",
        "Auction house cut (5%) = -coins:5",
        "Profit = coins:61",
        "Prices from a scan under 1 h old",
    }
    check("P2 a recipe's lines", panelText() == table.concat(expected, "\n"), panelText())
    local drawn = {}
    for index, row in ipairs(inspect().rows) do
        if row.left.text ~= "" then
            drawn[#drawn + 1] = row.right.text ~= "" and (row.left.text .. " = " .. row.right.text) or row.left.text
        end
    end
    check("P2 on the panel's own rows, and no others", table.concat(drawn, "\n") == table.concat(expected, "\n"),
        table.concat(drawn, "\n"))
    check("P2 the height follows the rows in use", inspect().frame.height == 12 + 14 * #expected, inspect().frame.height)
    show(PART)
    check("P2 a reagent with no price", has("3 × Test Root = no price") and has("Cost (incomplete) = coins:15")
        and has("Profit unknown: a reagent has no price") and not has("Profit ="), panelText())
    show(YIELD)
    check("P2 a recipe that makes several", has("Sells for (3 listings), makes 2-4 = coins:200"), panelText())
    show(OTHER)
    check("P2 one skill-up, in the singular", has("1 skill-up left, grey at 241"), panelText())
    show(WORTH)
    check("P2 a product only a vendor buys", has("Vendor value = coins:25") and not has("Auction house cut")
        and has("Profit = coins:10"), panelText())

    -- P3: the wait for the index.
    show(UNKNOWN_A)
    check("P3 a recipe the index has not committed", panelText() == "Reading recipes...", panelText())
    HARNESS.seedRecipe(UNKNOWN_A, { outputItemId = ELIXIR, reagents = { { HERB, 1 } } })
    tick()
    check("P3 its costs once it has", has("Cost = coins:15"), panelText())
    local notIndexed = craftCounter("recipesNotIndexed")
    show(UNKNOWN_B)
    HARNESS.advance(ns.CRAFT_PANEL_RECIPE_WAIT_SECONDS + 1.5)
    frames(4)
    check("P3 with no commit, not indexed after the wait", panelText() == "Not in the recipe index: open /pa recipes", panelText())
    tick()
    standardPrices()
    tick()
    check("P3 counted once, though a scan redraws it", craftCounter("recipesNotIndexed") == notIndexed + 1,
        craftCounter("recipesNotIndexed") - notIndexed)
    show(UNKNOWN_C)
    check("P3 another recipe waits afresh", panelText() == "Reading recipes...", panelText())

    -- P4: selections.
    show(MAIN)
    check("P4 a selection redraws", has("Cost = coins:34"), panelText())
    HARNESS.selectRecipe(LOSS, true)
    frames(3)
    check("P4 one that announces nothing is not drawn by itself", has("Cost = coins:34"), panelText())
    tick()
    check("P4 the poll catches it", has("Cost = coins:60"), panelText())

    -- P13: a loss, and no product.
    check("P13 a loss reads as its absolute value", has("Loss = coins:50") and not has("Profit"), panelText())
    show(BARREN)
    check("P13 no product: nothing to sell, and no result line", has("Nothing to sell") and has("Cost = coins:15")
        and not has("Profit") and not has("Loss"), panelText())

    -- P5: what hides it.
    show(MAIN)
    local hiders = {
        { "linked", true, "Linked" }, { "guild", true, "Guild" }, { "npc", true, "NpcCrafting" }, { "ready", false, "NotReady" },
        { "linked", HARNESS.SECRET, "Linked" }, { "ready", HARNESS.SECRET, "NotReady" },
    }
    for _, case in ipairs(hiders) do
        local field, value, reason = case[1], case[2], case[3]
        local usual = HARNESS.trade[field]
        HARNESS.trade[field] = value
        tick()
        check(format("P5 hidden: %s %s", field, tostring(value)), inspect().visible == false
            and inspect().view.reason == reason, tostring(inspect().view.reason))
        HARNESS.trade[field] = usual
        tick()
        check(format("P5 and shown again after %s", field), inspect().visible == true)
    end
    HARNESS.guids.player = HARNESS.SECRET
    tick()
    check("P5 hidden: the character's identity withheld", inspect().visible == false
        and inspect().view.reason == "IdentityWithheld", tostring(inspect().view.reason))
    HARNESS.guids.player = "Player-1-00000001"
    HARNESS.showBookPage(true)
    tick()
    check("P5 hidden: the overview's book page", inspect().visible == false and inspect().view.reason == "PageHidden"
        and inspect().polling == true, tostring(inspect().view.reason))
    HARNESS.showBookPage(false)
    tick()
    check("P5 shown again within a tick of leaving it", inspect().visible == true and has("Cost = coins:34"), panelText())
    HARNESS.selectRecipe(nil, true)
    tick()
    check("P5 hidden: no recipe selected", inspect().visible == false and inspect().view.reason == "NoRecipeSelected")
    show(MAIN)

    -- P6: the window hides, with a redraw queued in the same frame.
    HARNESS.selectRecipe(OTHER)
    HARNESS.closeProfessions()
    check("P6 not hidden inside the callback", inspect().visible == true)
    HARNESS.frame()
    check("P6 hidden a frame later, the poll stopped and the job cancelled", inspect().visible == false
        and inspect().frame.shown == false and inspect().polling == false and inspect().drawing == false,
        format("visible %s, polling %s, drawing %s", tostring(inspect().visible), tostring(inspect().polling), tostring(inspect().drawing)))
    local redraws = craftCounter("redraws")
    HARNESS.advance(3)
    check("P6 and nothing is drawn after", craftCounter("redraws") == redraws and inspect().visible == false)
    HARNESS.selectRecipe(MAIN, true)
    HARNESS.openProfessions()
    frames(3)
    check("P6 it opens again", inspect().visible == true and has("Cost = coins:34"), panelText())

    -- P7: what else redraws it.
    standardPrices(0, 20)
    tick()
    check("P7 a scan redraws it", has("2 × Peacebloom = coins:20 auction · coins:40"), panelText())
    slash("set itemAdvice auctionCut 0.1")
    tick()
    check("P7 so does the shared cut", has("Auction house cut (10%) = -coins:10"), panelText())
    slash("set itemAdvice auctionCut 0.05")

    -- P8, P9: the scan's age.
    standardPrices(8 * 86400)
    tick()
    check("P8 an old scan says so", has("Prices from a scan 8 d old (old)"), panelText())
    standardPrices(7 * 86400)
    tick()
    check("P8 one exactly at the limit does not", has("Prices from a scan 7 d old") and not has("(old)"), panelText())
    slash("set itemAdvice priceMaxAgeDays 3")
    tick()
    check("P8 and the limit is the tooltip's setting", has("Prices from a scan 7 d old (old)"), panelText())
    slash("set itemAdvice priceMaxAgeDays 7")
    standardPrices(3 * 3600)
    tick()
    check("P8 hours", has("Prices from a scan 3 h old") and not has("(old)"), panelText())
    ns.PriceStore.Clear()
    tick()
    check("P9 no scan: vendors only", has("No auction scan yet") and has("2 × Peacebloom = no price")
        and has("1 × Test Vial = coins:4 vendor · coins:4") and has("Vendor value = coins:30"), panelText())
    setPrices(0, { [1] = { 1, 1, 1 } })
    tick()
    check("P9 a scan the recipe uses no price of still gives its age", has("Prices from a scan under 1 h old"), panelText())
    standardPrices()
    tick()

    -- P10: an offset applies at once.
    local mark = #HARNESS.chat
    slash("set craftPanel panelOffsetX 20")
    point = inspect().frame.points
    check("P10 an offset re-places it at once, with no reload", #point == 1 and point[1][4] == 20
        and chatSince(mark):find("reload", 1, true) == nil, chatSince(mark))
    slash("set craftPanel panelOffsetX 80")

    show(BIG)
    local reagentLines = 0
    for _, line in ipairs(inspect().lines) do
        if line.left:find("Test Scrap", 1, true) then
            reagentLines = reagentLines + 1
        end
    end
    check("P11 more reagents than rows", reagentLines == ns.CRAFT_PANEL_MAX_REAGENTS and has("+2 more"), panelText())

    show(GREY)
    check("P12 no skill-ups left", has("Grey: no skill-ups"), panelText())
    show(NOGREY)
    check("P12 no line without a grey point", has("Cost = coins:15") and not has("skill-up"), panelText())
    show(FOREIGN)
    check("P12 nor for a profession this character has not indexed", has("Cost = coins:15") and not has("skill-up")
        and (ns.Registry.State("craftPanel")) == ns.FEATURE_STATE.ENABLED, panelText())

    -- P14: a selection that changes while a redraw waits.
    show(MAIN)
    HARNESS.uncachedItems[LATE] = true
    show(SLOW)
    check("P14 a redraw waits for a name, the last one still shown", inspect().drawing == true and has("Cost = coins:34"))
    local abandoned = craftCounter("redrawsAbandoned")
    show(LOSS)
    check("P14 a new selection starts it over", craftCounter("redrawsAbandoned") == abandoned + 1 and has("Cost = coins:60"),
        format("%d abandoned; %s", craftCounter("redrawsAbandoned") - abandoned, panelText()))
    HARNESS.uncachedItems[LATE] = nil

    show(FINE)
    check("P15 a fractional unit price is shown whole, its subtotal from the exact one",
        has("2 × Test Dust = coins:3 vendor · coins:7"), panelText())

    -- P16: a sell price that is not loaded.
    HARNESS.uncachedItems[RELIC] = true
    local pricesUnread = craftCounter("sellPricesUnread")
    show(UNREAD)
    frames(ns.ITEM_DATA_RETRY_FRAMES + 3)
    check("P16 an unread sale value says so, counted", has("Sale value not read yet") and not has("Profit")
        and craftCounter("sellPricesUnread") == pricesUnread + 1, panelText())
    tick()
    check("P16 and waits", has("Sale value not read yet") and craftCounter("sellPricesUnread") == pricesUnread + 1,
        craftCounter("sellPricesUnread") - pricesUnread)
    HARNESS.uncachedItems[RELIC] = nil
    tick()
    check("P16 until it is loaded", has("Vendor value = coins:40"), panelText())

    -- P17: a full queue.
    show(MAIN)
    local release = false
    while ns.WorkQueue.Start("craftFiller", "filler", function()
        return release and ns.WorkQueue.STEP.DONE or ns.WorkQueue.STEP.CONTINUE
    end) do end
    local refused = craftCounter("queueRefused")
    HARNESS.selectRecipe(LOSS)
    frames(3)
    tick()
    check("P17 with the queue full nothing is drawn", has("Cost = coins:34") and craftCounter("queueRefused") > refused, panelText())
    check("P17 said once", saidTimes("the craft panel could not be drawn yet") == 1, saidTimes("the craft panel could not be drawn yet"))
    release = true
    frames(1)
    tick()
    check("P17 drawn once there is room", has("Cost = coins:60"), panelText())
end

-- N: names ----------------------------------------------------------------------------------------------------

local function nameChecks()
    show(MAIN)
    HARNESS.uncachedItems[LATE] = true
    show(SLOW)
    frames(5)
    HARNESS.uncachedItems[LATE] = nil
    frames(2)
    check("N1 a name loaded within the bound, and neutralised", has("1 × Test ||cffff0000Latecomer"), panelText())
    show(MAIN)
    HARNESS.uncachedItems[LATE] = true
    local unresolved = craftCounter("namesUnresolved")
    show(SLOW)
    frames(ns.ITEM_DATA_RETRY_FRAMES + 3)
    check("N2 past the bound, the item's number, counted", has("1 × item 7506 = coins:7 auction")
        and craftCounter("namesUnresolved") == unresolved + 1, panelText())
    HARNESS.uncachedItems[LATE] = nil
    tick()
    check("N1 and one loaded later, within a tick", has("1 × Test ||cffff0000Latecomer"), panelText())
    local listening = {}
    for _, frame in ipairs(HARNESS.frames) do
        for _, event in ipairs({ "ITEM_DATA_LOAD_RESULT", "GET_ITEM_INFO_RECEIVED" }) do
            if frame.events[event] then
                listening[#listening + 1] = event
            end
        end
    end
    check("N3 no item data is requested and no item-data event is subscribed", HARNESS.itemDataRequests == 0 and #listening == 0,
        format("%d requests, %s", HARNESS.itemDataRequests, table.concat(listening, ",")))
    check("N3 the panel subscribes to four callbacks and no event", ns.Dispatch.SubscriptionCount("craftPanel") == 4
        and ns.Dispatch.CallbackCount("craftPanel") == 4)
end

-- Z: zones ----------------------------------------------------------------------------------------------------

local function zoneChecks()
    show(MAIN)
    show(ZONES)
    check("Z1 an App. F reagent no vendor sells says where it is found", hover(HERB):find(
        "Found in: " .. ns.REAGENT_ZONES["Peacebloom"], 1, true) ~= nil, hover(HERB))
    check("Z2 one a vendor keeps in stock does not", not zoned(ORE), hover(ORE))
    check("Z2 one sold only in limited stock does", zoned(LEAF), hover(LEAF))
    check("Z1 an item the recipe does not use says nothing", not zoned(VIAL) and not zoned(nil))
    check("Z8 no line on a comparison or a chat link's tooltip", not zoned(HERB, ShoppingTooltip1)
        and not zoned(HERB, ItemRefTooltip))

    -- Z6: ItemAdvice's own hook reads the stores, so it is turned off here.
    slash("off itemAdvice")
    local calls, wrapped = 0, {}
    for _, module in ipairs({ ns.RecipeStore, ns.PriceStore, ns.KaydeeBridge, ns.CraftCost, KaydeesVID }) do
        wrapped[module] = {}
        for name, fn in pairs(module) do
            if type(fn) == "function" then
                wrapped[module][name] = fn
                module[name] = function(...)
                    calls = calls + 1
                    return fn(...)
                end
            end
        end
    end
    local shown = zoned(HERB)
    for module, functions in pairs(wrapped) do
        for name, fn in pairs(functions) do
            module[name] = fn
        end
    end
    check("Z6 the hook reads no store and asks Kaydee nothing", shown and calls == 0, calls)
    local addLine = GameTooltip.AddLine
    GameTooltip.AddLine = function() error("deliberate tooltip fault") end
    local raises = craftCounter("hookRaises")
    local contained = pcall(hover, HERB)
    GameTooltip.AddLine = addLine
    check("Z6 a raise in it is contained and counted", contained and craftCounter("hookRaises") == raises + 1)
    slash("on itemAdvice")

    local function itemPostCalls()
        local total = 0
        for _, entry in ipairs(HARNESS.tooltipPostCalls) do
            if entry.dataType == Enum.TooltipDataType.Item then
                total = total + 1
            end
        end
        return total
    end
    local registrations = itemPostCalls()
    slash("off craftPanel")
    check("Z7 disabled: no line", not zoned(HERB))
    slash("on craftPanel")
    frames(3)
    check("Z7 the post-call is registered once across disable and enable", registrations == 2 and itemPostCalls() == 2
        and zoned(HERB), itemPostCalls())

    slash("set craftPanel showZones false")
    frames(3)
    check("Z5 showZones off: no line", not zoned(HERB) and inspect().visible == true)
    slash("set craftPanel showZones true")
    frames(3)
    check("Z5 and on again", zoned(HERB))
    show(MAIN)
    check("Z4 another recipe's reagents, another set of lines", zoned(HERB) and not zoned(LEAF))
    HARNESS.closeProfessions()
    frames(1)
    check("Z4 no line once the window hides", not zoned(HERB))
    HARNESS.openProfessions()
    frames(3)
end

-- U: the command ----------------------------------------------------------------------------------------------

local function commandChecks()
    show(MAIN)
    local mark = #HARNESS.chat
    slash("craft")
    check("U1 /pa craft reports the view, the sources and the bridge", chatSince(mark):find(
        "craft panel: Shown, recipe 9500: Elixir ||cffff0000of Testing", 1, true) ~= nil
        and chatSince(mark):find("item 7500 x2: Auction, coins:30 in all", 1, true) ~= nil
        and chatSince(mark):find("Kaydee: Ready", 1, true) ~= nil, chatSince(mark))

    kaydee.rows[7700] = { vendorRow(33) }
    HARNESS.itemNames[7700] = "Earthroot"
    mark = #HARNESS.chat
    slash("craft 7700")
    check("U1 an item's answers are not printed inside the command", chatSince(mark) == "", chatSince(mark))
    HARNESS.frame()
    check("U1 but a frame later, with Kaydee asked", chatSince(mark):find("item 7700: Earthroot", 1, true) ~= nil
        and chatSince(mark):find("vendor: coins:33 each (Kaydee: Ready)", 1, true) ~= nil
        and chatSince(mark):find("auction: no price in the last scan", 1, true) ~= nil
        and chatSince(mark):find("zones: " .. ns.REAGENT_ZONES["Earthroot"], 1, true) ~= nil, chatSince(mark))

    HARNESS.uncachedItems[LATE] = true
    mark = #HARNESS.chat
    slash("craft 7506")
    HARNESS.frame()
    HARNESS.uncachedItems[LATE] = nil
    check("U2 an uncached item says so", chatSince(mark):find("item 7506\n", 1, true) ~= nil
        and chatSince(mark):find("zones: the name is not cached yet", 1, true) ~= nil, chatSince(mark))

    for _, word in ipairs({ "banana", "0", "-4", "1.5", "1e99" }) do
        mark = #HARNESS.chat
        slash("craft " .. word)
        frames(1)
        check("U3 not an item id: " .. word, chatSince(mark):find("/pa craft [itemId]", 1, true) ~= nil, chatSince(mark))
    end

    slash("off craftPanel")
    local calls = kaydee.calls
    mark = #HARNESS.chat
    slash("craft 7701")
    check("U4 with the panel off it prints at once and asks Kaydee nothing", kaydee.calls == calls
        and chatSince(mark):find("vendor: not asked", 1, true) ~= nil, chatSince(mark))
    mark = #HARNESS.chat
    slash("craft")
    check("U4 and says the panel is off", chatSince(mark):find("craft panel: Hidden (Disabled)", 1, true) ~= nil, chatSince(mark))
    slash("on craftPanel")
    frames(3)
    mark = #HARNESS.chat
    slash("help")
    check("U1 /pa help lists it", chatSince(mark):find("/pa craft [itemId]", 1, true) ~= nil)
end

-- L: lifecycle -------------------------------------------------------------------------------------------------

local function lifecycleChecks()
    show(ZONES)
    local frame, frameCount = inspect().frame, #HARNESS.frames
    slash("off craftPanel")
    check("L1 disabling hides it, stops the poll and clears the zone lines", inspect().visible == false
        and frame.shown == false and inspect().polling == false and inspect().drawing == false
        and next(inspect().zoneLines) == nil and ns.Dispatch.SubscriptionCount("craftPanel") == 0,
        format("polling %s, drawing %s", tostring(inspect().polling), tostring(inspect().drawing)))
    local redraws = craftCounter("redraws")
    HARNESS.selectRecipe(MAIN)
    HARNESS.advance(3)
    check("L1 and nothing runs after", craftCounter("redraws") == redraws and inspect().visible == false)
    slash("on craftPanel")
    check("L2 enabling with the window open draws nothing inside enable", inspect().visible == false)
    HARNESS.frame()
    check("L2 and shows it a frame later", inspect().visible == true and inspect().polling == true and has("Cost = coins:34"),
        panelText())
    check("L3 on the same frame", inspect().frame == frame and #HARNESS.frames == frameCount,
        format("%d -> %d", frameCount, #HARNESS.frames))
end

-- S: structure --------------------------------------------------------------------------------------------------

local function structureChecks()
    local frame = inspect().frame
    local ours = HARNESS.descendantsOf(frame)
    ours[#ours + 1] = frame
    local active, foreign = {}, {}
    for _, member in ipairs(ours) do
        for name in pairs(member.scripts) do
            active[#active + 1] = name
        end
        if member.mouse then
            active[#active + 1] = "mouse"
        end
        if member ~= frame and not HARNESS.descendsFrom(member, frame) then
            foreign[#foreign + 1] = tostring(member.name)
        end
    end
    check("S1 no script and no mouse on any frame of the panel", #active == 0, table.concat(active, ","))
    check("S2 it descends from UIParent, and not from the profession window", frame.parent == UIParent and #foreign == 0
        and not HARNESS.descendsFrom(frame, ProfessionsFrame) and frame.strata == "MEDIUM" and frame.clamped == true)
    local changed = {}
    for index, watched in ipairs(watchedFrames) do
        local now = fieldsOf(watched)
        for key, value in pairs(now) do
            if fieldsBefore[index][key] ~= value then
                changed[#changed + 1] = tostring(key)
            end
        end
        for key in pairs(fieldsBefore[index]) do
            if now[key] == nil then
                changed[#changed + 1] = tostring(key)
            end
        end
        if #watched.points > 0 or #watched.regions > 0 or next(watched.scripts) ~= nil then
            changed[#changed + 1] = "contents"
        end
    end
    check("S3 the profession window is untouched", #changed == 0, table.concat(changed, ","))
end

-- The body runs under pcall, so a breakage that raises still reports the checks before it.
local function body()
    seedAll()
    standardPrices()
    if NOKAYDEE then
        check("K1 no Kaydee: Absent, and every answer is NoVendor", ns.KaydeeBridge.Inspect().status == "Absent"
            and (ns.KaydeeBridge.UnitPrice(VIAL)) == "NoVendor")
        HARNESS.selectRecipe(MAIN, true)
        HARNESS.openProfessions()
        frames(3)
        check("P9 the panel works without it, on auction prices", inspect().visible == true
            and has("2 × Peacebloom = coins:15 auction · coins:30") and has("1 × Test Vial = no price"), panelText())
        show(ZONES)
        check("Z3 every App. F reagent says where it is found", zoned(HERB) and zoned(ORE) and zoned(LEAF))
        local mark = #HARNESS.chat
        slash("craft 7501")
        frames(1)
        check("U1 the command says Kaydee is absent", chatSince(mark):find("vendor: none (Kaydee: Absent)", 1, true) ~= nil,
            chatSince(mark))
        return
    end
    costChecks()
    storeChecks()
    -- Before the bridge's, whose stand-downs fill the fault notes a UI load keeps.
    colourCheckChecks()
    bridgeChecks()
    panelChecks()
    skillLineChecks()
    maximumChecks()
    colourDataChecks()
    nameChecks()
    zoneChecks()
    commandChecks()
    lifecycleChecks()
    structureChecks()
    check("K9 every vendor lookup ran inside a WorkQueue step", kaydee.calls > 0 and kaydee.callsOutsideStep == 0,
        format("%d of %d outside", kaydee.callsOutsideStep, kaydee.calls))
    check("V1 and nothing faulted the feature", (ns.Registry.State("craftPanel")) == ns.FEATURE_STATE.ENABLED,
        select(2, ns.Registry.State("craftPanel")))
end
local bodyOk, bodyError = pcall(body)
if not bodyOk then
    failures[#failures + 1] = "the session body raised -- " .. tostring(bodyError)
end

-- Report ---------------------------------------------------------------------------------------
local errors = {}
local function expectedFault(index)
    for _, needle in ipairs(HARNESS.expectedFaults or {}) do
        local line, nextLine = HARNESS.chat[index], HARNESS.chat[index + 1] or ""
        if line:find(needle, 1, true) or nextLine:find(needle, 1, true) then
            return true
        end
    end
    return false
end
for index, line in ipairs(HARNESS.chat) do
    if (line:find("raised", 1, true) or line:find("faulted", 1, true)) and not expectedFault(index) then
        errors[#errors + 1] = line
    end
end
HARNESS_RESULT = { passed = passed, failures = failures, errors = errors, chat = HARNESS.chat }
