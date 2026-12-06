-- Phase 26 offline checks (Architecture/20261206-Phase26.md section 11.1). Session: "phase26".
-- Check names follow the design's groups: R the ranking, W the window, L lifecycle, S structure,
-- V the version. F is section 12's failures, U the command, and N names (D18).

local ns = HARNESS_NS
local format = string.format
local passed, failures = 0, {}
HARNESS.expectedFaults = {}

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

local function frames(count)
    for _ = 1, count do
        HARNESS.frame()
    end
end

local function counter(name)
    return ns.Diagnostics.CountersFor("goldWindow")[name] or 0
end

local kaydee, vendorRow = HARNESS.kaydee, HARNESS.vendorRow
local DAY = 86400

-- Before login -----------------------------------------------------------------------------------

PersonalAddonPrices, PersonalAddonRecipes = nil, nil

-- R9 and R12: what the gold window's WorkQueue steps do. kaydee.stepDepth lets the stub count the
-- vendor lookups made outside any step.
local step = { costs = 0, maxCosts = 0, maxAsks = 0 }
local startJob = ns.WorkQueue.Start
ns.WorkQueue.Start = function(ownerId, label, run)
    return startJob(ownerId, label, function(job)
        local callsBefore = kaydee.calls
        step.costs = 0
        kaydee.stepDepth = kaydee.stepDepth + 1
        local ok, outcome, reason = pcall(run, job)
        kaydee.stepDepth = kaydee.stepDepth - 1
        if ownerId == "goldWindow" then
            step.maxCosts = math.max(step.maxCosts, step.costs)
            step.maxAsks = math.max(step.maxAsks, kaydee.calls - callsBefore)
        end
        if not ok then
            error(outcome, 0)
        end
        return outcome, reason
    end)
end
local cost = ns.CraftCost.Cost
ns.CraftCost.Cost = function(...)
    step.costs = step.costs + 1
    return cost(...)
end

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

local Gold = ns.GoldWindow
local PLACE = Gold.PLACE
local function inspect()
    return Gold.Inspect()
end

local function place()
    return inspect().place
end

local function shown()
    return inspect().frame.shown
end

-- One poll at least, and the frames a ranking it asks for takes.
local function tick()
    HARNESS.advance(1.1)
    for _ = 1, 400 do
        if not inspect().rankingNow then
            return
        end
        HARNESS.frame()
    end
end

-- Runs frames until the poll has queued a ranking, none of whose steps has run.
local function untilRanking()
    for _ = 1, 60 do
        if inspect().rankingNow then
            return true
        end
        HARNESS.frame(0.05)
    end
    return false
end

-- The rows as text, "left = right", one a line.
local function windowText()
    local parts = {}
    for _, row in ipairs(inspect().rows) do
        if row.left.text ~= "" then
            parts[#parts + 1] = row.right.text ~= "" and (row.left.text .. " = " .. row.right.text) or row.left.text
        end
    end
    return table.concat(parts, "\n")
end

local function has(needle)
    return windowText():find(needle, 1, true) ~= nil
end

local function leftOut()
    return inspect().leftOutLine.text
end

local function anchoredTo(point, target, targetPoint, x, y)
    local points = inspect().frame.points
    local only = points[1]
    return #points == 1 and only[1] == point and only[2] == target and only[3] == targetPoint and only[4] == x
        and only[5] == y
end

-- Fixtures ---------------------------------------------------------------------------------------

-- Recipes and prices being gathered for seed(). Recipe n makes item 20000 + n from one 30000 + n.
local recipes, prices = {}, {}

-- spec: name; price, the product's, or none; cost, the reagent's, or none; listings; by; reagents.
local function craft(id, spec)
    local product, reagent = 20000 + id, 30000 + id
    if spec.price then
        prices[product] = { spec.price, spec.listings or 5, 9 }
    end
    if spec.cost then
        prices[reagent] = { spec.cost, 3, 9 }
    end
    recipes[#recipes + 1] = {
        id = id, name = spec.name or ("Craft " .. id), product = product,
        reagents = spec.reagents or { { reagent, 1 } }, by = spec.by or { main = true },
    }
    return product, reagent
end

-- Replaces the store and the scan with what was gathered. Returns a function that does it again.
local function seed(ageSeconds)
    local list, entries = recipes, prices
    recipes, prices = {}, {}
    local function apply()
        HARNESS.seedRecipes(list)
        HARNESS.seedPrices(entries, ageSeconds)
    end
    apply()
    return apply, entries
end

check("V1 the version is Phase 26's", ns.VERSION == "1.16.0-phase26", ns.VERSION)
check("V1 the feature enables", (ns.Registry.State("goldWindow")) == ns.FEATURE_STATE.ENABLED,
    ns.Registry.State("goldWindow"))

-- R: the ranking -----------------------------------------------------------------------------------

-- With the window shown away from the auction house.
local function rankingChecks()
    -- R1. At a 5% cut: five make 500, told apart by margin, then by name.
    craft(1, { name = "Fine", price = 1200, cost = 440 })
    craft(2, { name = "Plain", price = 1000, cost = 450 })
    craft(3, { name = "Twin B", price = 900, cost = 355 })
    craft(4, { name = "Least", price = 300, cost = 85 })
    craft(5, { name = "Peak", price = 2000, cost = 900 })
    local _, nearlyFree = craft(6, { name = "No Cost", price = 526 })
    kaydee.rows[nearlyFree] = { vendorRow(1, 5) }
    craft(7, { name = "Low", price = 600, cost = 170 })
    craft(8, { name = "Rich", price = 800, cost = 260 })
    craft(9, { name = "Twin A", price = 900, cost = 355 })
    craft(10, { name = "High", price = 1500, cost = 525 })
    craft(11, { name = "Lower", price = 500, cost = 175 })
    craft(12, { name = "Upper", price = 1400, cost = 530 })
    seed(3 * 3600)

    slash("gold")
    check("W7 before the first ranking, the title says so over empty rows", inspect().title.right.text == "Ranking..."
        and windowText() == "" and shown() == true, inspect().title.right.text .. "|" .. windowText())
    tick()
    local expected = {
        "1. Peak - Tester = coins:1000 · 111% · 5 listed",
        "2. High - Tester = coins:900 · 171% · 5 listed",
        "3. Upper - Tester = coins:800 · 151% · 5 listed",
        "4. Fine - Tester = coins:700 · 159% · 5 listed",
        "5. No Cost - Tester = coins:500 · 5 listed",
        "6. Rich - Tester = coins:500 · 192% · 5 listed",
        "7. Twin A - Tester = coins:500 · 141% · 5 listed",
        "8. Twin B - Tester = coins:500 · 141% · 5 listed",
        "9. Plain - Tester = coins:500 · 111% · 5 listed",
        "10. Low - Tester = coins:400 · 235% · 5 listed",
    }
    check("R1 the ten best by profit, then margin, then name", windowText() == table.concat(expected, "\n"), windowText())
    check("R1 the footer: the scan's age, and nothing left out", inspect().scanLine.text == "From a scan 3 h old"
        and leftOut() == "", inspect().scanLine.text .. "|" .. leftOut())
    check("W7 and no longer once it is done", inspect().title.right.text == ""
        and inspect().title.left.text == "Most profitable crafts", inspect().title.right.text)
    check("R10 Kaydee's first build abandons nothing", counter("ranksAbandoned") == 0 and counter("ranks") == 1
        and kaydee.generation == 1, format("%d abandoned, %d ranked", counter("ranksAbandoned"), counter("ranks")))

    -- R8.
    tick()
    tick()
    check("R8 two polls with no change rank nothing", counter("ranks") == 1, counter("ranks"))
    HARNESS.seedPrices({ [20005] = { 2000, 5, 9 }, [30005] = { 900, 5, 9 } })
    tick()
    tick()
    check("R8 a scan's commit ranks once", counter("ranks") == 2 and windowText() == expected[1],
        format("%d; %s", counter("ranks"), windowText()))

    -- R2, R3, R4 and R11: what is left out.
    craft(20, { name = "Good", price = 1000, cost = 100 })
    craft(21, { name = "Unpriced", price = 5000 })
    craft(22, { name = "Thin", price = 5000, cost = 100, listings = 1 })
    local unlisted = craft(23, { name = "Unlisted", cost = 100 })
    HARNESS.addTradeItem(unlisted, 5000)
    craft(24, { name = "Loss", price = 100, cost = 100 })
    craft(25, { name = "Even", price = 100, cost = 95 })
    seed()
    tick()
    check("R2 a recipe with an unpriced reagent is left out, counted", not has("Unpriced")
        and leftOut():find("1 with an unpriced reagent", 1, true) ~= nil, windowText() .. "|" .. leftOut())
    check("R3 so is a product with fewer listings than the setting", not has("Thin")
        and leftOut():find("1 with fewer than 2 listings", 1, true) ~= nil, windowText() .. "|" .. leftOut())
    check("R4 and one with no auction price, whatever a vendor pays", not has("Unlisted")
        and leftOut():find("1 not on the auction house", 1, true) ~= nil, windowText() .. "|" .. leftOut())
    check("R11 and a profit of 0 or less", not has("Loss") and not has("Even")
        and leftOut():find("2 at a loss", 1, true) ~= nil, windowText() .. "|" .. leftOut())
    check("R11 which leaves the rest", windowText() == "1. Good - Tester = coins:850 · 850% · 5 listed"
        and leftOut() == "Left out: 1 with an unpriced reagent, 1 not on the auction house, 1 with fewer than 2 "
            .. "listings, 2 at a loss", windowText() .. "|" .. leftOut())
    slash("set goldWindow minimumListings 1")
    tick()
    check("R3 at 1 it is ranked", has("1. Thin - Tester = coins:4650 · 4650% · 1 listed")
        and not leftOut():find("listings", 1, true), windowText() .. "|" .. leftOut())
    slash("set goldWindow minimumListings 2")

    -- R16.
    craft(30, { name = "Known", price = 1000, cost = 100 })
    craft(31, { name = "Unknown", price = 9000, cost = 100, by = { main = false } })
    seed()
    tick()
    check("R16 a recipe nobody has learned is not ranked", windowText() == "1. Known - Tester = coins:850 · 850% · 5 listed"
        and leftOut() == "", windowText())
    slash("set goldWindow includeUnlearned true")
    tick()
    check("R16 unless it is asked for", has("1. Unknown - learn = coins:8450 · 8450% · 5 listed") and has("2. Known - Tester"),
        windowText())

    -- R6.
    craft(40, { name = "Both", price = 1000, cost = 100, by = { main = true, alt = true } })
    craft(41, { name = "Others", price = 900, cost = 100, by = { ghost = true, alt = true } })
    craft(42, { name = "Unread", price = 800, cost = 100, by = { ghost = true } })
    craft(43, { name = "Alone", price = 700, cost = 100, by = { main = false, alt = true } })
    craft(44, { name = "Nobody", price = 600, cost = 100, by = { main = false } })
    local again, entries = seed()
    tick()
    check("R6 this character first, then by name, with the rest counted", has("1. Both - Tester +1 =")
        and has("2. Others - Alt +1 =") and has("4. Alone - Alt ="), windowText())
    check("R6 a name never read, and nobody", has("3. Unread - (name unread) =") and has("5. Nobody - learn ="), windowText())
    local player = HARNESS.guids.player
    PersonalAddonRecipes.characters[player].professions[333] = {
        name = "Enchanting", skillLevel = 1, maxSkillLevel = 75, listed = { [40] = true }, learned = { [40] = true }, readAt = 0,
    }
    HARNESS.seedPrices(entries)
    tick()
    check("R6 a character with a recipe under two professions counts once", has("1. Both - Tester +1 ="), windowText())
    HARNESS.guids.player = HARNESS.SECRET
    again()
    tick()
    HARNESS.guids.player = player
    check("R6 with the character withheld, by name alone", has("1. Both - Alt +1 ="), windowText())
    slash("set goldWindow includeUnlearned false")

    -- R7.
    HARNESS.goldCharacters.alt.name = "A|cffff0000lt"
    craft(50, { name = "El|cffff0000ixir", price = 1000, cost = 100, by = { alt = true } })
    seed()
    tick()
    HARNESS.goldCharacters.alt.name = "Alt"
    check("R7 stored names are neutralised", has("1. El||cffff0000ixir - A||cffff0000lt ="), windowText())

    -- R13 and R14: the item tooltip's two settings.
    craft(60, { name = "Cut", price = 1000, cost = 100 })
    seed(2 * DAY)
    tick()
    check("R13 at a 5% cut", has("1. Cut - Tester = coins:850"), windowText())
    slash("set itemAdvice auctionCut 0.1")
    tick()
    check("R13 a new cut re-ranks within a tick", has("1. Cut - Tester = coins:800"), windowText())
    slash("set itemAdvice auctionCut 0.05")
    slash("set itemAdvice priceMaxAgeDays 1")
    tick()
    check("R14 so does a scan that has turned old", windowText() == "The last scan is 2 d old: scan again"
        and inspect().scanLine.text == "" and leftOut() == "", windowText())
    slash("set itemAdvice priceMaxAgeDays 7")
    tick()
    check("R14 and back", has("1. Cut - Tester"), windowText())

    -- R5 and the other messages.
    craft(61, { name = "Old", price = 1000, cost = 100 })
    seed(9 * DAY)
    tick()
    check("R5 an old scan ranks nothing, and says how old", windowText() == "The last scan is 9 d old: scan again"
        and inspect().ranking.kind == "OldScan", windowText())
    ns.PriceStore.Clear()
    tick()
    check("R5 and no scan says so", windowText() == "No auction scan yet" and inspect().ranking.kind == "NoScan", windowText())
    craft(62, { name = "Poor", price = 100, cost = 100 })
    seed()
    tick()
    check("R5 nothing at a profit", windowText() == "No craft makes a profit at these prices"
        and leftOut() == "Left out: 1 at a loss", windowText() .. "|" .. leftOut())
    ns.RecipeStore.Clear()
    tick()
    check("R5 no recipes", windowText() == "No recipes in the index yet: open each profession once"
        and inspect().ranking.kind == "NoRecipes" and leftOut() == "", windowText())

    -- R9: 250 recipes of one reagent, and one of twenty.
    local function manyRecipes(peak)
        for index = 1, 250 do
            craft(1000 + index, { price = 1000, reagents = { { 39000, 1 } } })
        end
        prices[39000] = { 100, 3, 9 }
        local twenty = {}
        for index = 1, 20 do
            twenty[index] = { 39100 + index, 1 }
            prices[39100 + index] = { 1, 3, 9 }
        end
        craft(1300, { name = "Twenty", price = peak, reagents = twenty })
    end
    manyRecipes(9000)
    step.maxCosts, step.maxAsks = 0, 0
    seed()
    tick()
    check("R9 a step costs at most its share of the recipes", step.maxCosts == ns.GOLD_RANK_PER_STEP, step.maxCosts)
    check("R9 and asks Kaydee about at most its share of the items", step.maxAsks == ns.KAYDEE_RESOLVE_PER_STEP, step.maxAsks)
    check("R9 and the ranking ends", has("1. Twenty - Tester = coins:8530"), windowText())

    -- R10: a scan commits while the ranking runs. W7 again, over the last result.
    local abandoned, ranks = counter("ranksAbandoned"), counter("ranks")
    manyRecipes(9100)
    seed()
    local started = untilRanking()
    check("W7 the title says so over the last result", started and inspect().title.right.text == "Ranking..."
        and has("1. Twenty - Tester = coins:8530"), inspect().title.right.text .. "|" .. windowText())
    frames(2)
    check("R10 a ranking under way", inspect().rankingNow == true)
    manyRecipes(9200)
    local _, newest = seed()
    HARNESS.seedPrices(newest)
    tick()
    check("R10 a change starts it over, counted, and it ends on the new prices",
        counter("ranksAbandoned") == abandoned + 1 and counter("ranks") == ranks + 1 and has("1. Twenty - Tester = coins:8720"),
        format("%d abandoned, %d ranked; %s", counter("ranksAbandoned") - abandoned, counter("ranks") - ranks, windowText()))

    -- R15.
    local capacity = ns.KAYDEE_CACHE_CAPACITY
    ns.KAYDEE_CACHE_CAPACITY = 2
    for index = 1, 12 do
        craft(2000 + index, { name = "Small " .. index, price = 1000 + index, cost = 100 })
    end
    seed()
    tick()
    check("R15 with a full vendor cache the ranking still ends", inspect().rankingNow == false and has("1. Small 12 - Tester"),
        windowText())
    ns.KAYDEE_CACHE_CAPACITY = capacity

    check("R12 every vendor lookup ran inside a WorkQueue step", kaydee.calls > 0 and kaydee.callsOutsideStep == 0,
        format("%d of %d outside", kaydee.callsOutsideStep, kaydee.calls))
end

-- W: the window --------------------------------------------------------------------------------------

local function windowChecks()
    local house, bag = AuctionHouseFrame, ContainerFrameCombinedBags

    -- W10: the whole diagram (section 4.2).
    local wrong = {}
    for _, case in ipairs({
        { "Hidden", "Tick", true, "AtAuctionHouse" }, { "Hidden", "Tick", false, "Hidden" },
        { "Hidden", "Command", true, "AtAuctionHouse" }, { "Hidden", "Command", false, "Away" },
        { "Away", "Tick", true, "AtAuctionHouse" }, { "Away", "Tick", false, "Away" },
        { "Away", "Command", true, "Dismissed" }, { "Away", "Command", false, "Hidden" },
        { "AtAuctionHouse", "Tick", true, "AtAuctionHouse" }, { "AtAuctionHouse", "Tick", false, "Hidden" },
        { "AtAuctionHouse", "Command", true, "Dismissed" }, { "AtAuctionHouse", "Command", false, "Hidden" },
        { "Dismissed", "Tick", true, "Dismissed" }, { "Dismissed", "Tick", false, "Hidden" },
        { "Dismissed", "Command", true, "AtAuctionHouse" }, { "Dismissed", "Command", false, "Away" },
    }) do
        local got = Gold.NextPlace(case[1], case[3], case[2])
        if got ~= case[4] then
            wrong[#wrong + 1] = format("%s %s %s -> %s", case[1], case[2], tostring(case[3]), tostring(got))
        end
    end
    check("W10 every step of the diagram", #wrong == 0, table.concat(wrong, "; "))

    -- W3, from where the ranking checks left it.
    check("W3 /pa gold away from the auction house shows it centred", place() == PLACE.AWAY and shown()
        and anchoredTo("CENTER", UIParent, "CENTER", 0, 0), place())
    slash("gold")
    check("W3 and again hides it", place() == PLACE.HIDDEN and not shown() and inspect().polling == false, place())

    -- W1, W2 and L3.
    bag:Show()
    frames(2)
    check("L3 the poll runs while the bags are open", inspect().polling == true and place() == PLACE.HIDDEN)
    HARNESS.auction.open = true
    tick()
    check("W1 a poll after the auction house opens, it is beside it", place() == PLACE.HOUSE and shown()
        and anchoredTo("TOPLEFT", house, "TOPRIGHT", 6, 0), place())
    bag:Hide()
    tick()
    check("W2 closing only the bags leaves it", place() == PLACE.HOUSE and shown() and inspect().polling == true, place())
    HARNESS.auction.open = false
    tick()
    check("W2 a poll after the auction house closes, it is hidden", place() == PLACE.HIDDEN and not shown(), place())
    check("L3 and the poll stops", inspect().polling == false)

    -- W4.
    HARNESS.openAuctionHouse()
    tick()
    slash("gold")
    check("W4 closed by hand at the auction house", place() == PLACE.DISMISSED and not shown(), place())
    bag:Hide()
    tick()
    check("L3 the poll still runs, to see the auction house close", inspect().polling == true)
    bag:Show()
    tick()
    check("W4 it stays closed while the bags close and open", place() == PLACE.DISMISSED and not shown(), place())
    HARNESS.closeAuctionHouse()
    tick()
    HARNESS.openAuctionHouse()
    tick()
    check("W4 and shows at the next opening", place() == PLACE.HOUSE and shown(), place())

    -- W8.
    slash("gold")
    local hidden = not shown()
    slash("gold")
    check("W8 /pa gold twice: hidden, then beside it again", hidden and place() == PLACE.HOUSE and shown()
        and anchoredTo("TOPLEFT", house, "TOPRIGHT", 6, 0), place())

    -- W6.
    local mark = #HARNESS.chat
    slash("set goldWindow offsetX 20")
    slash("set goldWindow offsetY -10")
    check("W6 the offsets move a shown window at once", anchoredTo("TOPLEFT", house, "TOPRIGHT", 20, -10))
    local ranks = counter("ranks")
    slash("set goldWindow minimumListings 3")
    tick()
    slash("set goldWindow includeUnlearned true")
    tick()
    check("W6 the ranking's settings re-rank it", counter("ranks") == ranks + 2, counter("ranks") - ranks)
    slash("set goldWindow showAtAuctionHouse false")
    check("W6 and showing it there turns off at once", place() == PLACE.HIDDEN and not shown(), place())
    check("W6 with no reload asked for", not chatSince(mark):lower():find("reload", 1, true), chatSince(mark))

    -- W5.
    tick()
    check("W5 not shown at the auction house when that is off", place() == PLACE.HIDDEN and not shown(), place())
    slash("gold")
    check("W5 /pa gold still shows it", place() == PLACE.AWAY and shown() and anchoredTo("CENTER", UIParent, "CENTER", 0, 0),
        place())
    slash("gold")
    slash("set goldWindow showAtAuctionHouse true")
    check("W5 and turning it on brings it back", place() == PLACE.HOUSE and shown(), place())
    for _, reset in ipairs({ "offsetX 6", "offsetY 0", "minimumListings 2", "includeUnlearned false" }) do
        slash("set goldWindow " .. reset)
    end
    HARNESS.closeAuctionHouse()
    tick()

    -- W9.
    slash("gold")
    tick()
    check("W9 opened away", place() == PLACE.AWAY, place())
    HARNESS.openAuctionHouse()
    tick()
    check("W9 it moves beside the auction house", place() == PLACE.HOUSE and anchoredTo("TOPLEFT", house, "TOPRIGHT", 6, 0),
        place())
    HARNESS.closeAuctionHouse()
    tick()
    check("W9 and goes when that closes", place() == PLACE.HIDDEN and not shown(), place())
    check("W9 each opening counted", counter("opensAtAuctionHouse") == 6 and counter("opensAway") == 3,
        format("%d at the auction house, %d away", counter("opensAtAuctionHouse"), counter("opensAway")))

    -- W11: the ranking does not run while hidden (D10), though the bags keep the poll going.
    bag:Show()
    frames(2)
    local ranked = counter("ranks")
    craft(70, { name = "Quiet", price = 1000, cost = 100 })
    seed()
    tick()
    check("W11 nothing ranks while hidden", inspect().polling == true and counter("ranks") == ranked
        and inspect().rankingNow == false, counter("ranks") - ranked)
    bag:Hide()
    frames(2)
    slash("gold")
    check("W11 showing it ranks", inspect().rankingNow == true)
    slash("gold")
    check("W11 and hiding it cancels that", inspect().rankingNow == false and counter("ranks") == ranked)
    slash("gold")
    tick()
    check("W11 the next showing finishes it", counter("ranks") == ranked + 1 and has("1. Quiet - Tester"), windowText())
    local now = time
    _G.time = function()
        return now() + 5 * 3600
    end
    tick()
    local later = inspect().scanLine.text
    _G.time = now
    check("W11 a shown window's scan ages", later == "From a scan 5 h old" and counter("ranks") == ranked + 1, later)
    slash("gold")
end

-- N: names (D18) ---------------------------------------------------------------------------------------

local function nameChecks()
    -- The index keeps the name the game shows.
    local player = HARNESS.units.player
    local function indexed()
        HARNESS.addRecipe(99, "Named", true, 260, HARNESS.schematic(20099, { { 30099, 1 } }))
        HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
        frames(6)
        return PersonalAddonRecipes.characters[HARNESS.guids.player].name
    end
    check("N1 a character with no surname", indexed() == "Tester", indexed())
    player.surname = "Brewer"
    check("N1 one with a surname keeps both", indexed() == "Tester Brewer", indexed())
    player.surname = HARNESS.SECRET
    check("N1 a withheld surname keeps what was stored", indexed() == "Tester Brewer", indexed())
    player.surname = nil
    HARNESS.trade.recipeIds, HARNESS.trade.recipes, HARNESS.trade.schematics = {}, {}, {}

    -- The rows tell characters apart by the part that differs.
    local characters = HARNESS.goldCharacters
    local function named(main, alt)
        characters.main.name, characters.alt.name = main, alt
        craft(45, { name = "Mine", price = 1000, cost = 100 })
        craft(46, { name = "Theirs", price = 900, cost = 100, by = { alt = true } })
        seed()
        tick()
        characters.main.name, characters.alt.name = "Tester", "Alt"
    end
    slash("gold")
    named("Same Brewer", "Same Smith")
    check("N2 a shared first name gives way to the surname", has("1. Mine - Brewer =") and has("2. Theirs - Smith ="), windowText())
    named("First Brewer", "Second Brewer")
    check("N2 first names that differ stand alone", has("1. Mine - First =") and has("2. Theirs - Second ="), windowText())
    named("Same", "Same Smith")
    check("N2 as does a name whose surname is not known", has("1. Mine - Same =") and has("2. Theirs - Smith ="), windowText())
    slash("gold")
end

-- F: section 12's failures -----------------------------------------------------------------------------

local function failureChecks()
    -- The queue full.
    slash("gold")
    tick()
    local release = false
    while ns.WorkQueue.Start("goldFiller", "filler", function()
        return release and ns.WorkQueue.STEP.DONE or ns.WorkQueue.STEP.CONTINUE
    end) do end
    local ranks = counter("ranks")
    craft(80, { name = "Queued", price = 1000, cost = 100 })
    seed()
    tick()
    tick()
    check("F1 a full queue keeps the last ranking, counted and said once", has("1. Quiet - Tester") and counter("ranks") == ranks
        and counter("queueRefused") >= 2 and saidTimes("the gold window could not rank yet") == 1,
        format("%s; %d refused", windowText(), counter("queueRefused")))
    release = true
    frames(1)
    tick()
    check("F1 and the next tick ranks", has("1. Queued - Tester") and counter("ranks") == ranks + 1, windowText())
    slash("gold")

    -- The auction house's state withheld, then its window missing.
    HARNESS.auction.open = HARNESS.SECRET
    ContainerFrameCombinedBags:Show()
    tick()
    check("F2 a withheld auction house reads as closed", place() == PLACE.HIDDEN and not shown(), place())
    slash("gold")
    check("F2 and /pa gold still works", place() == PLACE.AWAY and shown(), place())
    slash("gold")
    local house = AuctionHouseFrame
    AuctionHouseFrame = nil
    HARNESS.auction.open = true
    tick()
    check("F3 with no auction house window it is centred, said once", place() == PLACE.HOUSE and shown()
        and anchoredTo("CENTER", UIParent, "CENTER", 0, 0) and saidTimes("the gold window is centred") == 1, place())
    AuctionHouseFrame = house
    HARNESS.closeAuctionHouse()
    tick()

    -- A hand-edited recipe file: a bad field, and a copy of a good recipe under a key that is no
    -- id, which would tie with it and be compared by that key.
    craft(90, { name = "Sound", price = 1000, cost = 100 })
    craft(91, { name = "Broken", price = 9000, cost = 100 })
    seed()
    local stored, double = PersonalAddonRecipes.recipes, {}
    stored[91].quantityMin = "x"
    for field, value in pairs(stored[90]) do
        double[field] = value
    end
    stored.word = double
    slash("set goldWindow includeUnlearned true")
    slash("gold")
    tick()
    check("F4 a malformed recipe is no candidate", windowText() == "1. Sound - Tester = coins:850 · 850% · 5 listed"
        and leftOut() == "", windowText() .. "|" .. leftOut())
    slash("gold")
    slash("set goldWindow includeUnlearned false")
end

-- U: the command ---------------------------------------------------------------------------------------

local function commandChecks()
    slash("gold")
    tick()
    local mark = #HARNESS.chat
    slash("gold status")
    local said = chatSince(mark)
    check("U1 /pa gold status reports the place, the ranking, its inputs, what was left out and the counters",
        said:find("gold window: Away; ranking: Ready, 2 row(s)", 1, true) ~= nil
        and said:find("cut 5%, old scan no, at least 2 listing(s), recipes to learn no", 1, true) ~= nil
        and said:find("left out: 0 unpriced reagent, 0 no auction price, 0 few listings, 0 no profit", 1, true) ~= nil
        and said:find("scan: under 1 h old", 1, true) ~= nil and said:find("counters: ranks=", 1, true) ~= nil, said)
    check("U1 and leaves the window as it was", place() == PLACE.AWAY and shown())
    mark = #HARNESS.chat
    slash("gold nonsense")
    check("U1 anything else says how", chatSince(mark):find("/pa gold [status]", 1, true) ~= nil and shown(), chatSince(mark))
    mark = #HARNESS.chat
    slash("help")
    check("U1 the help lists it", chatSince(mark):find("/pa gold [status]", 1, true) ~= nil)
    slash("off goldWindow")
    mark = #HARNESS.chat
    slash("gold")
    check("U1 turned off, it says so", chatSince(mark):find("the gold window is off", 1, true) ~= nil and not shown(),
        chatSince(mark))
    mark = #HARNESS.chat
    slash("gold status")
    check("U1 and so does its status", chatSince(mark):find("gold window: Hidden (off)", 1, true) ~= nil, chatSince(mark))
    slash("on goldWindow")
end

-- L: lifecycle -----------------------------------------------------------------------------------------

local function lifecycleChecks()
    local frame, frameCount = inspect().frame, #HARNESS.frames
    craft(95, { name = "Cycle", price = 1000, cost = 100 })
    seed()
    slash("gold")
    check("L1 shown and ranking", shown() and inspect().rankingNow == true and inspect().polling == true)
    local ranks = counter("ranks")
    slash("off goldWindow")
    check("L1 disabling hides it, and cancels the poll and the ranking", not shown() and place() == PLACE.HIDDEN
        and inspect().polling == false and inspect().rankingNow == false and ns.Dispatch.SubscriptionCount("goldWindow") == 0,
        format("%s, polling %s, ranking %s", place(), tostring(inspect().polling), tostring(inspect().rankingNow)))
    local reads, houseOpen = 0, ns.AuctionScan.HouseOpen
    ns.AuctionScan.HouseOpen = function()
        reads = reads + 1
        return houseOpen()
    end
    HARNESS.openAuctionHouse()
    HARNESS.advance(3)
    ns.AuctionScan.HouseOpen = houseOpen
    check("L1 and nothing runs after", reads == 0 and counter("ranks") == ranks and not shown(), reads)
    slash("on goldWindow")
    check("L4 enabling with the auction house open shows it beside it", place() == PLACE.HOUSE and shown()
        and inspect().polling == true, place())
    check("L2 on the same frame", inspect().frame == frame and #HARNESS.frames == frameCount,
        format("%d -> %d", frameCount, #HARNESS.frames))
    tick()
    check("L4 ranked", has("1. Cycle - Tester"), windowText())
    HARNESS.closeAuctionHouse()
    tick()
end

-- S: structure -----------------------------------------------------------------------------------------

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
    check("S1 no script and no mouse on any frame of the window", #active == 0, table.concat(active, ","))
    check("S2 it descends from UIParent, and not from the auction house", frame.parent == UIParent and #foreign == 0
        and not HARNESS.descendsFrom(frame, AuctionHouseFrame) and frame.strata == "MEDIUM" and frame.clamped == true)
    check("S3 the auction house's window is untouched", #AuctionHouseFrame.points == 0 and #AuctionHouseFrame.regions == 0
        and next(AuctionHouseFrame.scripts) == nil)
end

-- The body runs under pcall, so a breakage that raises still reports the checks before it.
local function body()
    rankingChecks()
    windowChecks()
    failureChecks()
    nameChecks()
    commandChecks()
    lifecycleChecks()
    structureChecks()
    check("V1 and nothing faulted the feature", (ns.Registry.State("goldWindow")) == ns.FEATURE_STATE.ENABLED,
        select(2, ns.Registry.State("goldWindow")))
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
