-- Phase 23 offline checks (Architecture/20261205-Phase23.md section 14.1), steps A and B.
-- Sessions: "phase23", everything present and no saved tables; "phase23-badsaved", saved
-- tables a hand edit has broken and an Enum.ItemBind missing a member; "phase23-noapi",
-- no GetAllRecipeIDs, no ReplicateItems, no Item tooltip data type, and a price table of the
-- wrong shape. Check names follow the design's table: W the queue, CR CallSelected, M money,
-- P the price store, R the recipe index, A the item lines, C commands, S the scan, B its
-- box, HB the hold-back wording, G the page, N no API, V the version. SK7 to SK9 are KEEP at a
-- profession's maximum, and the note of one past the highest (Architecture/20261231-Patch08.md
-- section 7.1); SK1 to SK6 are in tests25.lua.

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

local function chatMark()
    return #HARNESS.chat
end

local function chatSince(mark)
    local lines = {}
    for index = mark + 1, #HARNESS.chat do
        lines[#lines + 1] = HARNESS.chat[index]
    end
    return table.concat(lines, "\n")
end

local function chatHas(needle)
    for _, line in ipairs(HARNESS.chat) do
        if line:find(needle, 1, true) then
            return true
        end
    end
    return false
end

local function counters(owner)
    return ns.Diagnostics.CountersFor(owner)
end

local function count(owner, name)
    return counters(owner)[name] or 0
end

local function frames(n)
    for _ = 1, n do
        HARNESS.frame()
    end
end

local function setNow(feature, key, value)
    ns.ConfigStore.Set(feature, key, value)
    return ns.Registry.NotifyConfigChanged(feature, key)
end

local SESSION = HARNESS_SESSION
local MAIN = SESSION == "phase23"
local BADSAVED = SESSION == "phase23-badsaved"
local NOAPI = SESSION == "phase23-noapi"
local STATE = ns.FEATURE_STATE
local WQ = ns.WorkQueue

-- Before login ---------------------------------------------------------------------------------

-- A feature that owns test jobs, so the queue's owner paths can be driven (W4, W5).
local wqTest = { enabled = false }
ns.Registry.Register("wqTest", {
    enabledByDefault = true,
    internal = true,
    settings = {},
}, {
    enable = function() wqTest.enabled = true return true end,
    disable = function() wqTest.enabled = false end,
})

if MAIN then
    PersonalAddonPrices = nil
    PersonalAddonRecipes = nil
elseif BADSAVED then
    PersonalAddonPrices = { formatVersion = 1, snapshot = "junk", lastRequestAt = time() + 3600 }
    PersonalAddonRecipes = { formatVersion = 99, recipes = {}, characters = {} }
    -- Revision 4's saved setting, renamed at revision 5 (D34): ConfigStore prunes it.
    PersonalAddonDB = { schemaVersion = 1, features = {
        itemAdvice = { enabled = true, settings = { factionCut = 0.6 } },
    } }
    Enum.ItemBind.Quest = nil
elseif NOAPI then
    PersonalAddonPrices = 42
    PersonalAddonRecipes = nil
    C_TradeSkillUI.GetAllRecipeIDs = nil
    C_AuctionHouse.ReplicateItems = nil
    Enum.TooltipDataType.Item = nil
end

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

-- V1 moved to testsPatch04.lua when Patch 04 bumped the version.

if NOAPI then
    -- N1, N2 and P2 -----------------------------------------------------------------------------
    check("N1 the recipe index is Unavailable, not Faulted", ns.Registry.State("recipeIndex") == STATE.UNAVAILABLE,
        ns.Registry.State("recipeIndex"))
    check("N1 the item lines are Unavailable, not Faulted", ns.Registry.State("itemAdvice") == STATE.UNAVAILABLE,
        ns.Registry.State("itemAdvice"))
    check("N1 the recipe index says why, once", chatHas("the recipe index is off: this client has no C_TradeSkillUI.GetAllRecipeIDs"))
    check("N1 the item lines say why, once", chatHas("the item tooltip lines are off"))
    check("N1 the scan is Unavailable, not Faulted", ns.Registry.State("auctionScan") == STATE.UNAVAILABLE,
        ns.Registry.State("auctionScan"))
    check("N1 the scan says why, once", chatHas("the auction scan is off: this client has no C_AuctionHouse.ReplicateItems"))
    check("B5 an Unavailable scan builds no box", ns.AuctionScan.Inspect().boxBuilds == 0)
    check("R5 a missing GetAllRecipeIDs counts apiMissing", count("recipeIndex", "apiMissing") == 1,
        count("recipeIndex", "apiMissing"))
    check("P2 a saved price table of the wrong shape resets with one line",
        chatHas("the saved auction prices were unreadable (WrongShape)") and count("priceStore", "resetsOnBind") == 1,
        count("priceStore", "resetsOnBind"))
    check("P2 the reset store is bound", type(PersonalAddonPrices) == "table" and PersonalAddonPrices.formatVersion == 1)
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(3)
    check("N2 an Unavailable index runs no pass", HARNESS.trade.calls.GetBaseProfessionInfo == 0,
        HARNESS.trade.calls.GetBaseProfessionInfo)
end

if BADSAVED then
    -- P3, R10 and the incomplete bind enum -----------------------------------------------------
    check("P3 a malformed snapshot is dropped", PersonalAddonPrices.snapshot == nil)
    check("P3 a future request time is cleared", PersonalAddonPrices.lastRequestAt == nil)
    check("P3 each repair is counted", count("priceStore", "snapshotsDropped") == 1
        and count("priceStore", "requestTimesCleared") == 1)
    check("P3 each repair says a line", chatHas("the saved auction prices were malformed")
        and chatHas("the saved time of the last auction scan request was unreadable or in the future"))
    check("P3 a kept table is not a reset", count("priceStore", "resetsOnBind") == 0)
    check("R10 a bad saved recipe file resets with one line",
        chatHas("the saved recipe index was unreadable (UnknownFormatVersion)") and count("recipeStore", "resetsOnBind") == 1)
    check("R10 the reset store is fresh", type(PersonalAddonRecipes) == "table" and PersonalAddonRecipes.formatVersion == 1)

    HARNESS.addTradeItem(7101, 5000, Enum.ItemBind.OnEquip)
    ns.PriceStore.Replace({ scannedAt = time(), rowsRead = 1, itemsPriced = 1, partial = false,
        entries = { [7101] = { 9000, 1, 1 } } })
    HARNESS.hoverItem(GameTooltip, { id = 7101 })
    local text = HARNESS.linesOf(GameTooltip)
    check("A4 an Enum.ItemBind missing a member advises no AUCTION", not text:find("AUCTION", 1, true), text)
    check("A4 the incomplete enum is said once and counted", chatHas("Enum.ItemBind has no Quest")
        and count("itemAdvice", "bindEnumMissing") == 1)

    -- N (revision 5): the renamed cut ------------------------------------------------------------
    local pruneLines = 0
    for index = 1, #HARNESS.chat do
        if tostring(HARNESS.chat[index]):find("pruned obsolete key 'itemAdvice.factionCut'", 1, true) then
            pruneLines = pruneLines + 1
        end
    end
    check("N a saved factionCut is pruned with one line (revision 5)", pruneLines == 1, pruneLines)
    check("N the pruned key is gone from the saved config",
        PersonalAddonDB.features.itemAdvice.settings.factionCut == nil)
    check("N auctionCut takes its 5% default", ns.ConfigStore.Get("itemAdvice", "auctionCut") == 0.05,
        tostring(ns.ConfigStore.Get("itemAdvice", "auctionCut")))
end

if MAIN then
    -- P1 ----------------------------------------------------------------------------------------
    check("P1 a missing price table binds empty", type(PersonalAddonPrices) == "table"
        and PersonalAddonPrices.formatVersion == 1 and PersonalAddonPrices.snapshot == nil)
    check("P1 a first load is not a reset", count("priceStore", "resetsOnBind") == 0
        and not chatHas("auction prices were unreadable"))
    check("R10 a missing recipe table binds silently", type(PersonalAddonRecipes) == "table"
        and count("recipeStore", "resetsOnBind") == 0 and not chatHas("recipe index was unreadable"))

    -- W: the queue ------------------------------------------------------------------------------
    frames(3)
    local ran = {}
    local jobA = WQ.Start("wqTest", "a", function() ran[#ran + 1] = "a" return WQ.STEP.CONTINUE end)
    check("W1 nothing runs inside Start", #ran == 0)
    HARNESS.frame()
    check("W1 the step runs next frame", #ran == 1, #ran)
    WQ.Start("wqTest", "b", function() ran[#ran + 1] = "b" return WQ.STEP.DONE end)
    HARNESS.frame()
    check("W2 one step per job per frame, interleaved", table.concat(ran, ",") == "a,a,b", table.concat(ran, ","))
    WQ.Cancel(jobA)
    HARNESS.frame()
    check("W3 Cancel stops a job", table.concat(ran, ",") == "a,a,b" and not WQ.IsLive(jobA), table.concat(ran, ","))

    local ranC = 0
    local jobC = WQ.Start("wqTest", "c", function() ranC = ranC + 1 return WQ.STEP.CONTINUE end)
    ns.Registry.SetEnabled("wqTest", false)
    HARNESS.frame()
    check("W4 disabling a feature cancels its jobs", ranC == 0 and not WQ.IsLive(jobC), ranC)
    ns.Registry.SetEnabled("wqTest", true)

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "wqTest"
    local startedD, jobD = pcall(WQ.Start, "wqTest", "d", function() error("deliberate queue fault") end)
    check("W1 Start runs no step, so a raising one cannot raise from it", startedD, jobD)
    HARNESS.frame()
    check("W5 a raising step drops its job", not WQ.IsLive(jobD))
    check("W5 and faults its owner", ns.Registry.State("wqTest") == STATE.FAULTED, ns.Registry.State("wqTest"))
    check("W5 and counts stepsFaulted", count("wqTest", "stepsFaulted") == 1)
    ns.Registry.SetEnabled("wqTest", true)

    local held = {}
    for index = 1, ns.WORK_QUEUE_CAPACITY do
        held[index] = WQ.Start("wqTest", "fill" .. index, function() return WQ.STEP.CONTINUE end)
    end
    local live = WQ.Inspect().live
    local overflow, refusal = WQ.Start("wqTest", "overflow", function() return WQ.STEP.DONE end)
    check("W6 QueueFull at capacity", overflow == nil and refusal == WQ.REFUSAL.QUEUE_FULL and live == ns.WORK_QUEUE_CAPACITY,
        tostring(refusal) .. " live=" .. tostring(live))
    check("W6 QueueFull is counted", count("wqTest", "queueFull") == 1)
    WQ.CancelOwner("wqTest")
    local priorAfter = C_Timer.After
    C_Timer.After = nil
    local noTimer, why = WQ.Start("wqTest", "notimer", function() return WQ.STEP.DONE end)
    C_Timer.After = priorAfter
    check("W6 NoTimer without C_Timer.After", noTimer == nil and why == WQ.REFUSAL.NO_TIMER, tostring(why))
    HARNESS.frame()

    local order = {}
    local second, third
    WQ.Start("wqTest", "first", function()
        order[#order + 1] = "first"
        WQ.Cancel(second)
        third = WQ.Start("wqTest", "third", function() order[#order + 1] = "third" return WQ.STEP.DONE end)
        return WQ.STEP.DONE
    end)
    second = WQ.Start("wqTest", "second", function() order[#order + 1] = "second" return WQ.STEP.DONE end)
    HARNESS.frame()
    check("W7 a job cancelled earlier in the frame does not run, and one queued during it waits",
        table.concat(order, ",") == "first", table.concat(order, ","))
    HARNESS.frame()
    check("W7 the job queued during a frame runs on the next", table.concat(order, ",") == "first,third",
        table.concat(order, ","))

    -- CR: CallSelected --------------------------------------------------------------------------
    local CR = ns.ClientRead
    local kind, first, secondValue = CR.CallSelected(function() return 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14 end,
        { 11, "number", 14, "number" })
    check("CR1 picks returns 11 and 14", kind == CR.PLAIN and first == 11 and secondValue == 14)
    kind, first = CR.CallSelected(function() return false end, { 1, "boolean" })
    check("CR1 a selected false stays false", kind == CR.PLAIN and first == false, tostring(kind) .. " " .. tostring(first))
    kind, first = CR.CallSelected(function() return 1, HARNESS.SECRET end, { 1, "number", 2, "number" })
    check("CR2 one Withheld pick makes the read Withheld", kind == CR.WITHHELD and first == CR.SECRET_VALUE)
    kind = CR.CallSelected(function() end, { 11, "number" })
    check("CR3 no returns is Absent", kind == CR.ABSENT, kind)
    kind, first = CR.CallSelected(function() error("x") end, { 1, "number" })
    check("CR4 raising is CallFailed", kind == CR.WITHHELD and first == CR.CALL_FAILED)
    kind, first = CR.CallSelected(nil, { 1, "number" })
    check("CR5 a missing function is Unavailable", kind == CR.WITHHELD and first == CR.UNAVAILABLE)

    -- M: money ----------------------------------------------------------------------------------
    check("M1 CoinText uses the client's string", ns.Money.CoinText(12345) == "coins:12345", ns.Money.CoinText(12345))
    local priorCoin = C_CurrencyInfo.GetCoinTextureString
    C_CurrencyInfo.GetCoinTextureString = function() return HARNESS.SECRET end
    check("M2 a secret answer falls back to plain text", ns.Money.CoinText(12345) == "1g 23s 45c",
        ns.Money.CoinText(12345))
    C_CurrencyInfo.GetCoinTextureString = priorCoin

    -- P4: the swap and the read ------------------------------------------------------------------
    local scanned = time() - 7200
    ns.PriceStore.Replace({ scannedAt = scanned, rowsRead = 3, itemsPriced = 2, partial = false,
        entries = { [5001] = { 150, 2, 7 }, [5002] = { "bad", 1, 1 } } })
    local priced, unit, listings, quantity, age = ns.PriceStore.UnitPrice(5001, time())
    check("P4 Replace answers from the new snapshot, with its age", priced == ns.PriceStore.PRICED and unit == 150
        and listings == 2 and quantity == 7 and age == 7200, tostring(priced) .. " " .. tostring(age))
    local malformedBefore = count("priceStore", "malformedEntries")
    check("P4 a malformed entry is Unpriced", ns.PriceStore.UnitPrice(5002, time()) == ns.PriceStore.UNPRICED)
    check("P4 and counted", count("priceStore", "malformedEntries") == malformedBefore + 1)
    check("P4 an absent item is Unpriced", ns.PriceStore.UnitPrice(5003, time()) == ns.PriceStore.UNPRICED)
    ns.PriceStore.Clear()

    -- R: the recipe index -----------------------------------------------------------------------
    HARNESS.addTradeItem(7001, 10, Enum.ItemBind.None, { reagent = true })
    HARNESS.addTradeItem(7002, 5, Enum.ItemBind.None, { reagent = true })
    HARNESS.addTradeItem(7003, 20, Enum.ItemBind.None, { reagent = true })
    HARNESS.addRecipe(9001, "Minor Draught", true, 260, HARNESS.schematic(8001, { { 7001, 1 }, { 7002, 1 } }))
    HARNESS.addRecipe(9002, "Old Tonic", true, 200, HARNESS.schematic(8002, { { 7003, 2 } }))
    HARNESS.addRecipe(9003, "Rare Elixir", false, 300, HARNESS.schematic(8003, { { 7003, 1 }, { 7001, 2 } }))
    HARNESS.addRecipe(9004, "Dummy", false, 0, HARNESS.schematic(nil, {}), { dummy = true })
    HARNESS.addRecipe(9005, "Coin Brew", true, 280, HARNESS.schematic(8005, { { 7002, 1 } }, {
        { reagents = { { currencyID = 42 } }, reagentType = Enum.CraftingReagentType.Basic,
          quantityRequired = 1, required = true },
    }))
    HARNESS.addRecipe(9006, "Unknown Grey", true, 0, HARNESS.schematic(8006, { { 7004, 1 } }))
    for index = 1, 25 do
        HARNESS.addRecipe(9100 + index, "Filler " .. index, false, 100, HARNESS.schematic(8100 + index, { { 7099, 1 } }))
    end

    -- J9 (Architecture/20261223-Patch06.md section 9.1): the session's first pass reads no realm.
    local realmCalls, realGetRealmName = 0, GetRealmName
    GetRealmName = function(...)
        realmCalls = realmCalls + 1
        return realGetRealmName(...)
    end
    local infoBefore = HARNESS.trade.calls.GetAllRecipeIDs
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    check("R1 the event reads nothing inline", HARNESS.trade.calls.GetAllRecipeIDs == infoBefore
        and HARNESS.trade.calls.GetBaseProfessionInfo == 0, HARNESS.trade.calls.GetAllRecipeIDs)
    frames(6)
    GetRealmName = realGetRealmName
    check("J9 a pass reads no realm", realmCalls == 0, realmCalls)
    local key = HARNESS.guids.player
    local character = PersonalAddonRecipes.characters[key]
    local alchemy = character and character.professions[171]
    check("R1 a pass commits the profession", alchemy ~= nil and alchemy.skillLevel == 240 and alchemy.maxSkillLevel == 300,
        alchemy and alchemy.skillLevel)
    check("R1 the name is kept, and no realm", character and character.name == "Tester" and character.realm == nil,
        character and tostring(character.realm))
    check("R1 learned and listed sets", alchemy and alchemy.learned[9001] and alchemy.learned[9006]
        and not alchemy.learned[9003] and alchemy.listed[9003] and not alchemy.listed[9004])
    check("R1 the grey point is kept on the recipe record", PersonalAddonRecipes.recipes[9002].maxTrivialLevel == 200)
    check("R3 every craft's schematic was read once", HARNESS.trade.calls.GetRecipeSchematic == 30,
        HARNESS.trade.calls.GetRecipeSchematic)
    check("R13 a currency slot is skipped and counted", count("recipeIndex", "reagentSlotsSkipped") == 1
        and #PersonalAddonRecipes.recipes[9005].reagents == 1, count("recipeIndex", "reagentSlotsSkipped"))
    check("R1 the dummy recipe is skipped", count("recipeIndex", "recipesSkipped") == 1)

    frames(3)
    local herb = ns.RecipeStore.ReagentUse(7001)
    local vial = ns.RecipeStore.ReagentUse(7002)
    local crystal = ns.RecipeStore.ReagentUse(7003)
    local unknownGrey = ns.RecipeStore.ReagentUse(7004)
    check("R9 known and to-learn counts", herb and herb.usedInText == "Used in: Alchemy (1 known, 1 to learn)",
        herb and herb.usedInText)
    check("R9 two known", vial and vial.usedInText == "Used in: Alchemy (2 known)", vial and vial.usedInText)
    check("R8 KEEP from a learned recipe below its grey point", herb and herb.keep and herb.keepText == "Alchemy")
    check("R8 no KEEP from a grey or unlearned recipe", crystal and not crystal.keep, crystal and tostring(crystal.keep))
    check("R8 a missing grey point counts as not grey", unknownGrey and unknownGrey.keep)

    -- SK7, SK8: KEEP at a profession's maximum. A table of characters stands in for the store's while
    -- an index is built. Each has learned 9003, its grey point past the highest skill for these checks,
    -- and 9006, which has none; their reagents are 7003 and 7004.
    do
        local store, elixir = PersonalAddonRecipes, PersonalAddonRecipes.recipes[9003]
        local realCharacters, realGreyPoint = store.characters, elixir.maxTrivialLevel
        local function rebuild()
            local build, step = ns.RecipeStore.NewIndexBuild(), nil
            repeat
                step = ns.RecipeStore.IndexBuildStep(build, 1000)
            until step ~= ns.RecipeStore.INDEX_STEP.CONTINUE
            return ns.RecipeStore.InstallIndex(build)
        end
        -- skills: one { skill, maximum } a character. Answers the two reagents' uses, and what they say.
        local function usesWith(skills)
            local known = { [9003] = true, [9006] = true }
            store.characters = {}
            for index, skill in ipairs(skills) do
                store.characters["Player-8-" .. index] = { name = "Crafter" .. index, seenAt = 1, professions = { [171] = {
                    name = "Alchemy", skillLevel = skill[1], maxSkillLevel = skill[2], listed = known, learned = known, readAt = 1,
                } } }
            end
            local installed = rebuild()
            store.characters = realCharacters
            local crystalUse, noGreyUse = ns.RecipeStore.ReagentUse(7003) or {}, ns.RecipeStore.ReagentUse(7004) or {}
            return crystalUse, noGreyUse, format("installed %s; %s, %s; %s, %s", tostring(installed), tostring(crystalUse.keepText),
                tostring(crystalUse.usedInText), tostring(noGreyUse.keepText), tostring(noGreyUse.usedInText))
        end
        local function bothKept(skills)
            local crystalUse, noGreyUse, said = usesWith(skills)
            return crystalUse.keep == true and noGreyUse.keep == true and crystalUse.keepText == "Alchemy" and noGreyUse.keepText == "Alchemy", said
        end
        local function neitherKept(skills)
            local crystalUse, noGreyUse, said = usesWith(skills)
            return crystalUse.keep == false and noGreyUse.keep == false and crystalUse.keepText == nil and noGreyUse.keepText == nil
                and crystalUse.usedInText == "Used in: Alchemy (1 known)" and noGreyUse.usedInText == "Used in: Alchemy (1 known)", said
        end

        elixir.maxTrivialLevel = 330
        check("SK7 one below the highest skill, KEEP", bothKept({ { 299, 300 } }))
        check("SK7 at it, no KEEP, and still Used in", neitherKept({ { 300, 300 } }))
        check("SK7 nor at a maximum past it", neitherKept({ { 315, 315 } }))
        check("SK8 at a maximum that training raises, KEEP", bothKept({ { 225, 225 } }))
        local firstOrder, firstSaid = bothKept({ { 300, 300 }, { 299, 300 } })
        local secondOrder, secondSaid = bothKept({ { 299, 300 }, { 300, 300 } })
        check("SK8 another character's skill keeps it, in either order", firstOrder and secondOrder, firstSaid .. " / " .. secondSaid)
        elixir.maxTrivialLevel = realGreyPoint
        rebuild()
    end

    local schematicsBefore = HARNESS.trade.calls.GetRecipeSchematic
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    check("R3 no schematic is read again for a known recipe", HARNESS.trade.calls.GetRecipeSchematic == schematicsBefore,
        HARNESS.trade.calls.GetRecipeSchematic - schematicsBefore)
    PersonalAddonRecipes.recipes[9001].build = "old"
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    check("R3 a recipe read on another build is read again", HARNESS.trade.calls.GetRecipeSchematic == schematicsBefore + 1,
        HARNESS.trade.calls.GetRecipeSchematic - schematicsBefore)

    -- R2: every guard, Withheld included (audit finding 1).
    local function skipped(guard, value, counter)
        local before = count("recipeIndex", counter)
        local committed = count("recipeIndex", "passesCommitted")
        HARNESS.trade[guard] = value
        HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
        frames(3)
        HARNESS.trade[guard] = (guard == "ready")
        return count("recipeIndex", counter) == before + 1 and count("recipeIndex", "passesCommitted") == committed
    end
    check("R2 not ready skips", skipped("ready", false, "skippedNotReady"))
    check("R2 a Withheld ready skips", skipped("ready", HARNESS.SECRET, "skippedNotReady"))
    check("R2 a linked window skips", skipped("linked", true, "skippedLinked"))
    check("R2 a Withheld linked guard skips", skipped("linked", HARNESS.SECRET, "skippedLinked"))
    check("R2 a raising linked guard skips", skipped("linked", "raise", "skippedLinked"))
    check("R2 a guild window skips", skipped("guild", true, "skippedGuild"))
    check("R2 a Withheld guild guard skips", skipped("guild", HARNESS.SECRET, "skippedGuild"))
    check("R2 an NPC window skips", skipped("npc", true, "skippedNpcCrafting"))
    check("R2 a Withheld NPC guard skips", skipped("npc", HARNESS.SECRET, "skippedNpcCrafting"))

    -- R12: a zero profession (audit finding 9b).
    local saved = HARNESS.trade.profession
    HARNESS.trade.profession = { professionID = 0, professionName = "", skillLevel = 0, maxSkillLevel = 0 }
    local zeroBefore = count("recipeIndex", "skippedProfessionUnreadable")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(3)
    HARNESS.trade.profession = { professionID = 171, professionName = "Alchemy", skillLevel = 240, maxSkillLevel = 0 }
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(3)
    check("R12 a zero id or maximum skips as ProfessionUnreadable",
        count("recipeIndex", "skippedProfessionUnreadable") == zeroBefore + 2)
    HARNESS.trade.profession = saved

    -- SK9: a maximum past the highest skill is counted at each commit, and noted once. The pass after
    -- it puts the session's own profession back.
    do
        local function pastHighest()
            local _, session = ns.Diagnostics.Sessions()
            local messages = {}
            for _, note in ipairs(session.faults) do
                if note.featureId == "recipeIndex" then
                    messages[#messages + 1] = note.message
                end
            end
            return count("recipeIndex", "maximumPastHighest"), table.concat(messages, "; ")
        end
        local function pass()
            HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
            frames(6)
        end
        local counted, noted = pastHighest()
        check("SK9 a maximum at the highest is neither counted nor noted", count("recipeIndex", "passesCommitted") > 0
            and counted == 0 and noted == "", counted .. "; " .. noted)
        HARNESS.trade.profession = { professionID = 171, professionName = "Alchemy", skillLevel = 240, maxSkillLevel = 375 }
        pass()
        pass()
        counted, noted = pastHighest()
        check("SK9 one past it is counted at each commit, and noted once", counted == 2
            and noted == "a profession's maximum is 375, past the 300 taken for the highest (PROFESSION_HIGHEST_SKILL)",
            counted .. "; " .. noted)
        HARNESS.trade.profession = saved
        pass()
    end

    -- R4: a profession change mid-pass commits nothing; the pass queued after it reads the new one.
    local committedBefore = count("recipeIndex", "passesCommitted")
    local windowBefore = count("recipeIndex", "skippedWindowChanged")
    local alchemyIds = HARNESS.trade.recipeIds
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(2)
    HARNESS.trade.profession = { professionID = 197, professionName = "Tailoring", skillLevel = 50, maxSkillLevel = 75 }
    HARNESS.trade.recipeIds = { 9401 }
    HARNESS.trade.recipes[9401] = { name = "Linen Bolt", learned = true, maxTrivialLevel = 75 }
    HARNESS.trade.schematics[9401] = HARNESS.schematic(8401, { { 7301, 2 } })
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(8)
    HARNESS.trade.recipeIds = alchemyIds
    character = PersonalAddonRecipes.characters[key]
    check("R4 a profession change mid-pass abandons it", count("recipeIndex", "skippedWindowChanged") == windowBefore + 1)
    check("R4 the pass queued after it reads the new profession", character.professions[197] ~= nil
        and count("recipeIndex", "passesCommitted") == committedBefore + 1)
    HARNESS.trade.profession = saved

    -- R14: a Withheld name keeps the stored one (audit finding 9a).
    HARNESS.hiddenNames = true
    local beforeHidden = count("recipeIndex", "passesCommitted")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    HARNESS.hiddenNames = false
    character = PersonalAddonRecipes.characters[key]
    check("R14 a Withheld name still commits, keeping the stored name",
        count("recipeIndex", "passesCommitted") == beforeHidden + 1 and character.name == "Tester", character.name)

    -- A: the item lines -------------------------------------------------------------------------
    frames(3)
    HARNESS.addTradeItem(7101, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7102, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7103, 3000, Enum.ItemBind.OnAcquire)
    HARNESS.addTradeItem(7104, 100, Enum.ItemBind.None)
    HARNESS.addTradeItem(7105, 0, Enum.ItemBind.None)
    HARNESS.addTradeItem(7106, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7107, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7108, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7109, 5000, Enum.ItemBind.OnEquip)
    HARNESS.addTradeItem(7110, 5000, Enum.ItemBind.OnEquip, { loaded = false })
    HARNESS.addTradeItem(7111, 300, Enum.ItemBind.Quest)
    -- The user's report, 2026-12-05: a recipe that vends at 25s, listed at 29s 98c (D33).
    HARNESS.addTradeItem(7120, 2500, Enum.ItemBind.None)
    -- Revision 5 (D34): 7121 sells like 7101 but vends for less; 7122 is the price where a
    -- fractional cut and a whole-percent cut differ at 35% (63 against 62).
    HARNESS.addTradeItem(7121, 100, Enum.ItemBind.None)
    HARNESS.addTradeItem(7122, 10, Enum.ItemBind.None)
    HARNESS.itemGuids["Item-1"] = { bound = true }
    HARNESS.itemGuids["Item-2"] = { bound = HARNESS.SECRET }
    HARNESS.itemGuids["Item-3"] = { location = "absent" }

    local function hover(itemId, guid, tooltip)
        tooltip = tooltip or GameTooltip
        HARNESS.hoverItem(tooltip, { id = itemId, guid = guid })
        return HARNESS.linesOf(tooltip)
    end

    check("A4 no snapshot reads no auction scan yet", hover(7102) == "VENDOR · no auction scan yet", hover(7102))

    local now = time()
    ns.PriceStore.Replace({ scannedAt = now - 7200, rowsRead = 12, itemsPriced = 9, partial = false, entries = {
        [7101] = { 9000, 3, 5 }, [7102] = { 5200, 1, 1 }, [7120] = { 2998, 1, 1 }, [7103] = { 9000, 1, 1 }, [7105] = { 500, 2, 2 },
        [7121] = { 9000, 1, 1 }, [7122] = { 180, 1, 1 },
        [7106] = { 9000, 1, 1 }, [7107] = { 9000, 1, 1 }, [7108] = { 9000, 1, 1 }, [7109] = { 9000, 1, 1 },
        [7110] = { 9000, 1, 1 }, [7001] = { 40, 6, 60 }, [7111] = { 900, 1, 1 },
    } })
    -- A stale price is another snapshot's: kept out of the main one and read by age.
    check("A4 KEEP first", hover(7001):find("^KEEP · Alchemy") ~= nil, hover(7001))
    check("A5 the lines in order: advice, auction, Used in",
        hover(7001) == "KEEP · Alchemy | Auction: coins:40 each · 6 listed · 2 h ago | Used in: Alchemy (1 known, 1 to learn)",
        hover(7001))
    check("A4 AUCTION when the net beats vendor by the margin, at the 5% cut",
        hover(7101) == "AUCTION · nets coins:8550 each | Auction: coins:9000 each · 3 listed · 2 h ago", hover(7101))
    check("A4 VENDOR when the auction nets less", hover(7102):find("^VENDOR · auction nets coins:4940 each") ~= nil,
        hover(7102))
    check("A4 AUCTION whenever the auction nets more, by default (the user's recipe, D33): 2,849 after the cut (D34)",
        hover(7120):find("^AUCTION · nets coins:2849 each") ~= nil, hover(7120))
    check("A4 the deposit is left out: a lower vendor price nets the same (D34)",
        hover(7121):find("^AUCTION · nets coins:8550 each") ~= nil, hover(7121))
    check("A4 a bind-on-pickup item is never AUCTION", hover(7103):find("^VENDOR · bound") ~= nil, hover(7103))
    check("A4 a quest item is never AUCTION", hover(7111):find("^VENDOR · bound") ~= nil, hover(7111))
    check("A4 no vendor price and a positive net is AUCTION", hover(7105):find("^AUCTION · nets coins:475 each") ~= nil,
        hover(7105))
    check("A4 a bound item is never AUCTION", hover(7106, "Item-1"):find("^VENDOR · bound") ~= nil, hover(7106, "Item-1"))
    local withheldBefore = count("itemAdvice", "boundWithheld")
    check("A4 a Withheld bound read is never AUCTION", hover(7107, "Item-2"):find("^VENDOR · bound") ~= nil,
        hover(7107, "Item-2"))
    check("A4 a Withheld guid is a Withheld bound, never no guid", hover(7108, HARNESS.SECRET):find("^VENDOR · bound") ~= nil,
        hover(7108, HARNESS.SECRET))
    check("A4 Withheld bound reads are counted", count("itemAdvice", "boundWithheld") >= withheldBefore + 2)
    check("A4 an absent location leaves the bind type to decide", hover(7109, "Item-3"):find("^AUCTION") ~= nil,
        hover(7109, "Item-3"))
    check("A9 an uncached item still gets the auction line and no advice",
        hover(7110) == "Auction: coins:9000 each · 1 listed · 2 h ago", hover(7110))

    local cut = setNow("itemAdvice", "auctionCut", 0.20)
    check("A10 a setting applies at once", cut == ns.CONFIG_RESULT.APPLIED, tostring(cut))
    check("A4 the cut is taken from the sale price (D34)", hover(7101):find("^AUCTION · nets coins:7200 each") ~= nil,
        hover(7101))
    setNow("itemAdvice", "auctionCut", 0.35)
    check("A4 the cut is a whole percent of the price, rounded down (D34)",
        hover(7122):find("^AUCTION · nets coins:117 each") ~= nil, hover(7122))
    setNow("itemAdvice", "auctionCut", 0.05)
    setNow("itemAdvice", "auctionMargin", 0.90)
    check("A4 the margin is applied", hover(7101):find("^VENDOR · auction nets coins:8550 each") ~= nil, hover(7101))
    setNow("itemAdvice", "auctionMargin", 0.20)
    check("A4 a VENDOR the margin decides says so", hover(7120):find(
        "^VENDOR · auction nets coins:2849 each, under your 20%% margin") ~= nil, hover(7120))
    setNow("itemAdvice", "auctionMargin", 0)
    setNow("itemAdvice", "showUsedIn", false)
    check("A10 showUsedIn off hides Used in without a reload", not hover(7001):find("Used in", 1, true), hover(7001))
    setNow("itemAdvice", "showUsedIn", true)

    ns.PriceStore.Replace({ scannedAt = now - 10 * 86400, rowsRead = 1, itemsPriced = 1, partial = false,
        entries = { [7104] = { 1000, 1, 1 } } })
    check("A4 a stale price never advises AUCTION", hover(7104):find("^VENDOR · no recent auction price") ~= nil,
        hover(7104))

    check("A3 no line on another tooltip", hover(7101, nil, ShoppingTooltip1) == "", hover(7101, nil, ShoppingTooltip1))
    check("A3 lines on the item link tooltip", hover(7101, nil, ItemRefTooltip) ~= "")

    -- A7: the handler iterates no store.
    local calls = 0
    local wrapped = {}
    for _, name in ipairs({ "Characters", "NewIndexBuild", "IndexBuildStep", "RecipeCount" }) do
        wrapped[name] = ns.RecipeStore[name]
        ns.RecipeStore[name] = function(...) calls = calls + 1 return wrapped[name](...) end
    end
    hover(7001)
    hover(7101)
    for name, fn in pairs(wrapped) do
        ns.RecipeStore[name] = fn
    end
    check("A7 the handler iterates no store", calls == 0, calls)

    -- A6: a raising handler is contained.
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "item tooltip lines raised"
    local priorUse = ns.RecipeStore.ReagentUse
    ns.RecipeStore.ReagentUse = function() error("deliberate handler fault") end
    hover(7001)
    hover(7001)
    ns.RecipeStore.ReagentUse = priorUse
    local raisedLines = 0
    for _, line in ipairs(HARNESS.chat) do
        if line:find("the item tooltip lines raised", 1, true) then
            raisedLines = raisedLines + 1
        end
    end
    check("A6 a raising handler is counted", count("itemAdvice", "handlerRaises") == 2, count("itemAdvice", "handlerRaises"))
    check("A6 and said once", raisedLines == 1, raisedLines)

    -- A1, A2: registered once; disabled draws nothing.
    local function itemPostCalls()
        local total = 0
        for _, entry in ipairs(HARNESS.tooltipPostCalls) do
            if entry.dataType == Enum.TooltipDataType.Item then
                total = total + 1
            end
        end
        return total
    end
    ns.Registry.SetEnabled("itemAdvice", false)
    check("A2 disabled: no line", hover(7101) == "", hover(7101))
    ns.Registry.SetEnabled("itemAdvice", true)
    -- Two since Phase 25 (section 6.3): ItemAdvice's and the craft panel's, each once.
    check("A1 registered once across disable and enable", itemPostCalls() == 2, itemPostCalls())
    check("A1 the lines return after enable", hover(7101) ~= "")

    -- A8: profession names are neutralized.
    local listBeforePaint = HARNESS.trade.recipeIds
    HARNESS.trade.profession = { professionID = 444, professionName = "Alc|cffff0000hemy", skillLevel = 10, maxSkillLevel = 75 }
    HARNESS.trade.recipeIds = { 9301 }
    HARNESS.trade.recipes[9301] = { name = "Painted", learned = true, maxTrivialLevel = 50 }
    HARNESS.trade.schematics[9301] = HARNESS.schematic(8301, { { 7201, 1 } })
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(8)
    HARNESS.trade.recipeIds = listBeforePaint
    local painted = ns.RecipeStore.ReagentUse(7201)
    check("A8 profession names are neutralized", painted and painted.usedInText:find("Alc||cffff0000hemy", 1, true) ~= nil
        and painted.usedInText:find("Alc|cff", 1, true) == nil, painted and painted.usedInText)
    HARNESS.trade.profession = saved

    -- C: commands --------------------------------------------------------------------------------
    local mark = chatMark()
    slash("prices")
    check("C2 /pa prices reports the last scan", chatSince(mark):find("last scan:", 1, true) ~= nil, chatSince(mark))
    mark = chatMark()
    slash("prices 7104")
    check("C2 /pa prices <id> reports one item", chatSince(mark):find("item 7104: coins:1000 each, 1 listed", 1, true) ~= nil,
        chatSince(mark))
    local tooltipAdvice = hover(7104):match("^(.-) | ") or hover(7104)
    mark = chatMark()
    slash("advice 7104")
    check("C5 /pa advice agrees with the tooltip", tooltipAdvice:find("^VENDOR") ~= nil
        and chatSince(mark):find("item 7104: " .. tooltipAdvice, 1, true) ~= nil, tooltipAdvice .. " / " .. chatSince(mark))
    ns.PriceStore.NoteRequest(now)
    mark = chatMark()
    slash("prices clear")
    check("C2 /pa prices clear empties the store", chatSince(mark):find("cleared 1 auction prices", 1, true) ~= nil
        and not ns.PriceStore.HasSnapshot(), chatSince(mark))
    check("P5 Clear keeps the request time", ns.PriceStore.LastRequestAt() == now)

    -- R6, R7: the cap, then forget.
    for index = 1, ns.RECIPE_CHARACTER_CAPACITY - 1 do
        PersonalAddonRecipes.characters["Player-9-" .. index] = {
            name = index <= 2 and "Twin" or ("Alt" .. index), realm = "Realm" .. index, seenAt = now, professions = {},
        }
    end
    HARNESS.guids.player = "Player-1-00000002"
    local fullBefore = count("recipeIndex", "skippedCharactersFull")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(3)
    check("R6 a new character past the cap is refused", count("recipeIndex", "skippedCharactersFull") == fullBefore + 1
        and PersonalAddonRecipes.characters["Player-1-00000002"] == nil)
    check("R6 the refusal says how to make room", chatHas("/pa recipes forget makes room"))
    HARNESS.guids.player = key
    -- J10 (Architecture/20261223-Patch06.md section 9.1): a commit takes no realm from its identity
    -- and drops a stored one. The pass that follows restores the recipe lists.
    PersonalAddonRecipes.characters[key].realm = "Oldrealm"
    ns.RecipeStore.CommitProfession(key, { nameKind = ns.ClientRead.PLAIN, name = "Tester",
        realmKind = ns.ClientRead.PLAIN, realm = "Testrealm" }, 171,
        { name = "Alchemy", skillLevel = 240, maxSkillLevel = 300, readAt = now }, {}, "99999")
    check("J10 a commit takes no realm and drops a stored one", PersonalAddonRecipes.characters[key].realm == nil,
        tostring(PersonalAddonRecipes.characters[key].realm))
    local storedBefore = count("recipeIndex", "passesCommitted")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    check("R6 a stored character is still updated", count("recipeIndex", "passesCommitted") == storedBefore + 1)

    mark = chatMark()
    slash("recipes")
    local listedText = chatSince(mark)
    check("C4 /pa recipes numbers its list", listedText:find("Tester: Alchemy 240/300", 1, true) ~= nil
        and listedText:find("Tester-", 1, true) == nil, listedText)
    -- J11: R6's records keep their realms in the store, and none is shown.
    check("J11 a stored realm is not listed", listedText:find("Twin:", 1, true) ~= nil
        and listedText:find("Alt3:", 1, true) ~= nil and listedText:find("-Realm", 1, true) == nil, listedText)
    local shownName = ns.RecipeStore.DisplayName({ name = "Twin", realm = "Realm1" })
    check("J11 DisplayName shows no realm it is given", shownName == "Twin", shownName)
    -- J14: the summaries carry no realm, while the store's records keep theirs.
    local carried, kept = 0, 0
    for _, entry in ipairs(ns.RecipeStore.Characters()) do
        if entry.realm ~= nil then
            carried = carried + 1
        end
    end
    for _, record in pairs(PersonalAddonRecipes.characters) do
        if record.realm ~= nil then
            kept = kept + 1
        end
    end
    check("J14 the summaries carry no realm", carried == 0 and kept > 0, carried .. " carried, " .. kept .. " kept")
    -- J12: a realm that is not a string no longer makes a record malformed (D2).
    PersonalAddonRecipes.characters["Player-9-4"].realm = 5
    local recordsMalformedBefore = count("recipeStore", "recordsMalformed")
    mark = chatMark()
    slash("recipes")
    check("J12 a realm that is not a string is not malformed", chatSince(mark):find("Alt4:", 1, true) ~= nil
        and count("recipeStore", "recordsMalformed") == recordsMalformedBefore, chatSince(mark))
    mark = chatMark()
    slash("recipes forget Twin")
    check("C4 an ambiguous name asks for a number",
        chatSince(mark):find("2 characters are named Twin: give its number", 1, true) ~= nil
        and chatSince(mark):find("name-realm", 1, true) == nil, chatSince(mark))
    mark = chatMark()
    slash("recipes forget Bad|cName")
    check("C4 the argument is neutralized when echoed", chatSince(mark):find("no character matches Bad||cName", 1, true) ~= nil,
        chatSince(mark))
    mark = chatMark()
    slash("recipes forget twin-realm1")
    check("R7 a name-realm is a name like any other",
        chatSince(mark):find("no character matches twin-realm1", 1, true) ~= nil
        and PersonalAddonRecipes.characters["Player-9-1"] ~= nil and PersonalAddonRecipes.characters["Player-9-2"] ~= nil,
        chatSince(mark))
    local list = ns.RecipeStore.Characters()
    local testerNumber
    for index, entry in ipairs(list) do
        if entry.key == key then
            testerNumber = index
        end
    end
    local recipesBefore = ns.RecipeStore.RecipeCount()
    mark = chatMark()
    slash("recipes forget " .. tostring(testerNumber))
    check("R7 forget by number", chatSince(mark):find("forgot Tester:", 1, true) ~= nil, chatSince(mark))
    check("R7 orphan recipes are dropped", ns.RecipeStore.RecipeCount() == 0 and recipesBefore > 0,
        ns.RecipeStore.RecipeCount())
    check("R7 the index is dropped at once", ns.RecipeStore.ReagentUse(7001) == nil)
    -- J13: the usage names no realm.
    mark = chatMark()
    slash("recipes forget")
    check("J13 the usage", chatSince(mark):find("<number | name>", 1, true) ~= nil
        and chatSince(mark):find("name-realm", 1, true) == nil, chatSince(mark))
    -- J15: forgetting by name, case ignored; R7's old check was the only one that did.
    mark = chatMark()
    slash("recipes forget alt3")
    check("J15 forget by name, case ignored", chatSince(mark):find("forgot Alt3:", 1, true) ~= nil
        and PersonalAddonRecipes.characters["Player-9-3"] == nil, chatSince(mark))
    mark = chatMark()
    slash("recipes clear")
    check("C4 /pa recipes clear empties the store", chatSince(mark):find("cleared the recipe index", 1, true) ~= nil
        and next(PersonalAddonRecipes.characters) == nil, chatSince(mark))

    -- R11: a commit during a rebuild yields exactly one more (audit finding 9d).
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(8)
    local budget = ns.REAGENT_INDEX_RECIPES_PER_FRAME
    ns.REAGENT_INDEX_RECIPES_PER_FRAME = 3
    local rebuildsBefore = count("recipeIndex", "rebuilds")
    local staleBefore = count("recipeIndex", "rebuildsStale")
    ns.RecipeIndex.RequestRebuild()
    HARNESS.frame()
    local professions = PersonalAddonRecipes.characters[key].professions
    local record = professions[171]
    ns.RecipeStore.CommitProfession(key, {}, 171, { name = "Alchemy", skillLevel = 250, maxSkillLevel = 300,
        readAt = now }, {}, "99999")
    ns.RecipeIndex.RequestRebuild()
    frames(40)
    ns.REAGENT_INDEX_RECIPES_PER_FRAME = budget
    check("R11 the rebuild under a commit goes stale", count("recipeIndex", "rebuildsStale") == staleBefore + 1,
        count("recipeIndex", "rebuildsStale") - staleBefore)
    check("R11 and exactly one more rebuild follows", count("recipeIndex", "rebuilds") == rebuildsBefore + 1,
        count("recipeIndex", "rebuilds") - rebuildsBefore)
    check("R11 no rebuild is left queued", not ns.RecipeIndex.Inspect().rebuildRunning)
    check("R11 the committed record replaced the old one", record ~= professions[171])

    -- S, B, HB: the scan, its box and the wording (step B) ------------------------------------------
    local Scan = ns.AuctionScan
    local function allowScan()
        PersonalAddonPrices.lastRequestAt = nil
    end
    local function scanCount(name)
        return count("auctionScan", name)
    end
    local function containsString(value, needle, depth)
        depth = depth or 0
        if type(value) == "string" then
            return value:find(needle, 1, true) ~= nil
        end
        if type(value) ~= "table" or depth > 6 then
            return false
        end
        for key, inner in pairs(value) do
            if containsString(key, needle, depth + 1) or containsString(inner, needle, depth + 1) then
                return true
            end
        end
        return false
    end
    local function entriesAreNumbers(entries)
        for itemId, entry in pairs(entries) do
            if type(itemId) ~= "number" or type(entry) ~= "table" then
                return false
            end
            for _, value in pairs(entry) do
                if type(value) ~= "number" then
                    return false
                end
            end
        end
        return true
    end

    check("B1 the box is built at enable", Scan.Inspect().boxBuilds == 1, Scan.Inspect().boxBuilds)
    check("S0 the scan subscribes to no event at login", Scan.Inspect().subscribed == false and not Scan.Inspect().watching)
    check("S0 no request at login", HARNESS.auction.requests == 0, HARNESS.auction.requests)
    ContainerFrameCombinedBags:Show()
    frames(2)
    check("B1 opening the bag builds nothing", Scan.Inspect().boxBuilds == 1)
    check("B5 the box shows with the bag", Scan.Inspect().boxShown == true)
    local box = Scan.Inspect().boxFrame
    local button = Scan.Inspect().boxButton
    local bottom = ns.EquippedSkills.GroupBottom()
    check("B2 the box hangs under the skills group, or takes its place by the bag",
        box.points[1] and box.points[1][2] == (bottom or ContainerFrameCombinedBags),
        tostring(box.points[1] and box.points[1][2]))
    if bottom then
        setNow("equippedSkills", "roleChoice", false)
        HARNESS.advance(1.2)
        local panel = ns.EquippedSkills.GroupBottom()
        check("B2 with the role switch off, the box sits under the panel", panel ~= nil and panel ~= bottom
            and box.points[1][2] == panel)
        setNow("equippedSkills", "roleChoice", true)
        HARNESS.advance(1.2)
    end
    ns.Registry.SetEnabled("equippedSkills", false)
    HARNESS.advance(1.2)
    -- Phase 24 section 5.1: with the skills window off, the Options button takes its place and
    -- the box hangs under it. With the button off too, the box takes the place by the bag.
    local launcher = ns.SettingsWindow and ns.SettingsWindow.LauncherFrame and ns.SettingsWindow.LauncherFrame()
    check("B2 with the skills window off, the box hangs under the Options button",
        launcher ~= nil and box.points[1] and box.points[1][1] == "TOPLEFT" and box.points[1][2] == launcher)
    setNow("settingsWindow", "showLauncher", false)
    HARNESS.advance(1.2)
    check("B2 with the Options button off as well, the box takes its place by the bag",
        box.points[1] and box.points[1][1] == "TOPRIGHT" and box.points[1][2] == ContainerFrameCombinedBags
        and box.points[1][3] == "TOPLEFT")
    setNow("settingsWindow", "showLauncher", true)
    ns.Registry.SetEnabled("equippedSkills", true)
    frames(2)
    HARNESS.advance(1.2)
    check("B3 the button carries OnClick and no enter or leave script", button.scripts.OnClick ~= nil
        and button.scripts.OnEnter == nil and button.scripts.OnLeave == nil)

    -- B8 (revision 4): whichever bag callback runs first, the box first shows under the group.
    for _, reversed in ipairs({ false, true }) do
        ContainerFrameCombinedBags:Hide()
        frames(2)
        HARNESS.reverseCallbacks = reversed
        ContainerFrameCombinedBags:Show()
        HARNESS.frame()
        local early = Scan.Inspect().boxShown == false
            or (box.points[1] ~= nil and box.points[1][2] == ns.EquippedSkills.GroupBottom())
        HARNESS.frame()
        local group = ns.EquippedSkills.GroupBottom()
        check("B8 the box first shows under the skills group, callbacks " .. (reversed and "reversed" or "in order"),
            early and group ~= nil and Scan.Inspect().boxShown == true and box.points[1] ~= nil
            and box.points[1][2] == group, tostring(box.points[1] and box.points[1][2]))
        HARNESS.reverseCallbacks = false
    end

    -- S1: every refusal, each counted and said (audit findings 2, 3 and 5).
    HARNESS.auction.open = false
    HARNESS.advance(1.2)
    check("S15 Closed while the house is closed, the button dim", Scan.Status().phase == "Closed"
        and Scan.Inspect().boxLit == false and Scan.Inspect().boxLabel == "Scan AH")
    local mark = chatMark()
    slash("scan")
    check("S1 a closed house refuses", chatSince(mark):find("open the auction house first", 1, true) ~= nil
        and scanCount("refusedClosed") == 1 and HARNESS.auction.requests == 0, chatSince(mark))
    HARNESS.auction.open = HARNESS.SECRET
    mark = chatMark()
    slash("scan")
    check("S1 a Withheld house refuses as Unreadable, not Closed",
        chatSince(mark):find("did not say whether the auction house is open", 1, true) ~= nil
        and scanCount("refusedUnreadable") == 1 and Scan.Status().phase == "Unreadable", chatSince(mark))
    HARNESS.auction.open = true
    HARNESS.playerInCombat = true
    mark = chatMark()
    slash("scan")
    check("S1 combat refuses", chatSince(mark):find("not in combat", 1, true) ~= nil and scanCount("refusedCombat") == 1)
    mark = chatMark()
    button.scripts.OnClick(button)
    check("S20 a box press refused in combat says why", chatSince(mark):find("not in combat", 1, true) ~= nil,
        chatSince(mark))
    HARNESS.playerInCombat = false
    PersonalAddonPrices.lastRequestAt = time() - 100
    mark = chatMark()
    slash("scan")
    check("S1 the interval refuses with the time left", chatSince(mark):find("allows the next scan in 13:20", 1, true) ~= nil
        and scanCount("refusedInterval") == 1, chatSince(mark))
    check("S15 Waiting, with the seconds left", Scan.Status().phase == "Waiting" and Scan.Status().waitSeconds == 800)
    HARNESS.advance(1.2)
    check("S15 the button counts down", Scan.Inspect().boxLabel == "Wait 13:20", Scan.Inspect().boxLabel)
    allowScan()
    local priorTicker = C_Timer.NewTicker
    C_Timer.NewTicker = nil
    mark = chatMark()
    slash("scan")
    C_Timer.NewTicker = priorTicker
    check("S1 missing timers refuse as CallFailed before anything is set up",
        chatSince(mark):find("no C_Timer", 1, true) ~= nil and scanCount("refusedCallFailed") == 1
        and HARNESS.auction.requests == 0 and Scan.Inspect().subscribed == false, chatSince(mark))
    ns.SCAN_INLINE_EVENTS = { "AUCTION_HOUSE_THROTTLED_MESSAGE_SENT" }
    ns.SCAN_INLINE_SET = { AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = true }
    local priorReader = GetFramesRegisteredForEvent
    GetFramesRegisteredForEvent = nil
    mark = chatMark()
    slash("scan")
    check("S1 no way to ask who listens refuses as ListenersUnknown",
        chatSince(mark):find("cannot tell who listens", 1, true) ~= nil and scanCount("refusedListenersUnknown") == 1
        and Scan.Status().phase == "HeldBack", chatSince(mark))
    GetFramesRegisteredForEvent = priorReader
    local other = CreateFrame("Frame")
    HARNESS.setSourceLocation(other, "Interface/AddOns/OtherAddon/Core.lua:12")
    other:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    mark = chatMark()
    slash("scan")
    check("S2 an addon listening holds the scan back, with no request",
        chatSince(mark):find("the auction scan is off while OtherAddon listens for auction house events", 1, true) ~= nil
        and HARNESS.auction.requests == 0 and scanCount("scansHeldBackByAddOn") == 1, chatSince(mark))
    check("S15 HeldBack while one listens", Scan.Status().phase == "HeldBack")
    other:UnregisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    local sellFrame = CreateFrame("Frame")
    HARNESS.setSourceLocation(sellFrame, "Interface/AddOns/Blizzard_AuctionHouseUI/Shared/Blizzard_AuctionHouseSellFrame.lua:306")
    sellFrame:RegisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    slash("scan")
    check("S3 Blizzard's listener holds it back too", HARNESS.auction.requests == 0
        and scanCount("scansHeldBackByBlizzard") == 1, scanCount("scansHeldBackByBlizzard"))
    sellFrame:UnregisterEvent("AUCTION_HOUSE_THROTTLED_MESSAGE_SENT")
    ns.SCAN_INLINE_EVENTS = {}
    ns.SCAN_INLINE_SET = {}

    -- A full scan: S4, S6-S9, S13, S14.
    local list = { { 7001, 5, 200 }, { 7001, 2, 60 }, { 7101, 1, 0 }, { 7102, 0, 50 } }
    for index = 1, 996 do
        list[#list + 1] = { 8000 + (index % 50), 1, 100 + index }
    end
    HARNESS.auction.rows = list
    HARNESS.auction.rowReads = 0
    allowScan()
    HARNESS.advance(1.2)
    check("S15 Ready and lit", Scan.Status().phase == "Ready" and Scan.Inspect().boxLit == true)
    mark = chatMark()
    slash("scan")
    check("S4 the request runs inside Capture", HARNESS.auction.requests == 1 and HARNESS.auction.capturedRequests == 1)
    check("S14 the request time is saved", PersonalAddonPrices.lastRequestAt == time())
    check("S15 Requested, watching and subscribed", Scan.Status().phase == "Requested" and Scan.Inspect().watching
        and Scan.Inspect().subscribed)
    mark = chatMark()
    slash("scan")
    check("S1 a second press while asking is Busy", chatSince(mark):find("waiting for the auction house's answer", 1, true) ~= nil
        and scanCount("refusedBusy") == 1, chatSince(mark))
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    check("S6 the answer handler reads no row", HARNESS.auction.rowReads == 0, HARNESS.auction.rowReads)
    check("S10 the answer is taken once: unsubscribed", Scan.Inspect().subscribed == false)
    HARNESS.frame()
    check("S7 at most SCAN_ROWS_PER_FRAME rows a frame", HARNESS.auction.rowReads == ns.SCAN_ROWS_PER_FRAME,
        HARNESS.auction.rowReads)
    check("S15 Reading, with progress", Scan.Status().phase == "Reading" and Scan.Status().progress == 0.4,
        tostring(Scan.Status().progress))
    mark = chatMark()
    slash("scan")
    check("S1 a press while reading is Busy, with the progress", chatSince(mark):find("already reading (40%)", 1, true) ~= nil,
        chatSince(mark))
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    frames(4)
    local kind, unit, listings, quantity = ns.PriceStore.UnitPrice(7001, time())
    check("S8 the unit price is buyout over count, the lowest winning", kind == ns.PriceStore.PRICED and unit == 30
        and listings == 2 and quantity == 7, tostring(unit) .. " " .. tostring(listings) .. " " .. tostring(quantity))
    check("S9 bid-only rows are skipped and counted", scanCount("rowsBidOnly") == 1
        and ns.PriceStore.UnitPrice(7101, time()) == ns.PriceStore.UNPRICED)
    check("S9 malformed rows are skipped and counted", scanCount("rowsUnreadable") == 1)
    check("S10 a repeated answer does not restart the read", scanCount("scansCompleted") == 1
        and scanCount("scansAbandoned") == 0)
    check("the completed scan says so", chatHas("auction scan: 51 items from 1000 listings"))
    check("S13 only numbers are staged and saved", PersonalAddonPrices.snapshot ~= nil
        and entriesAreNumbers(PersonalAddonPrices.snapshot.entries)
        and not containsString(PersonalAddonPrices, "seller") and not containsString(PersonalAddonPrices, "bidder"))
    HARNESS.advance(1.2)
    check("S15 the box shows the scan's items", Scan.Inspect().boxCount == "51 items", Scan.Inspect().boxCount)
    check("the item lines now show the auction price", hover(7001):find("Auction: coins:30 each · 2 listed", 1, true) ~= nil,
        hover(7001))

    -- S10, S18: a row count that keeps changing abandons, and the scan ends Idle.
    allowScan()
    slash("scan")
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    HARNESS.frame()
    for _ = 1, 3 do
        HARNESS.auction.rows[#HARNESS.auction.rows + 1] = { 8999, 1, 500 }
        HARNESS.frame()
    end
    check("S10 a third change in the row count abandons the read", scanCount("scansAbandoned") == 1
        and chatHas("the auction scan stopped (AnswerKeptChanging)"))
    check("S18 an abandoned scan ends Idle, so the next press is not Busy", Scan.Inspect().scanState == "Idle"
        and not Scan.Inspect().subscribed)
    check("S10 an abandoned read leaves the store untouched", ns.PriceStore.UnitPrice(8999, time()) == ns.PriceStore.UNPRICED)

    -- S11: the wait lasts while the rows move, then ends as NoAnswer.
    allowScan()
    slash("scan")
    HARNESS.advance(10)
    HARNESS.auction.rows[#HARNESS.auction.rows + 1] = { 8998, 1, 500 }
    HARNESS.advance(25)
    check("S11 a moving row count postpones NoAnswer", Scan.Status().phase == "Requested" and scanCount("scansNoAnswer") == 0)
    HARNESS.advance(7)
    check("S11 no answer and no movement for the timeout ends the scan", scanCount("scansNoAnswer") == 1
        and Scan.Inspect().scanState == "Idle" and not Scan.Inspect().subscribed and not Scan.Inspect().watching
        and chatHas("the auction house did not answer the scan request"))
    check("S11 a timeout leaves the store untouched", (ns.PriceStore.Summary() or {}).rowsRead == 1000)

    -- S12: disable mid-read commits nothing.
    allowScan()
    slash("scan")
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    HARNESS.frame()
    ns.Registry.SetEnabled("auctionScan", false)
    frames(4)
    check("S12 disable mid-read commits nothing", (ns.PriceStore.Summary() or {}).rowsRead == 1000 and scanCount("scansCancelled") == 1)
    check("B5 a disabled feature has no box", Scan.Inspect().boxShown == false)
    check("S15 a disabled feature reads Unavailable", Scan.Status().phase == "Unavailable")
    ns.Registry.SetEnabled("auctionScan", true)
    frames(2)

    -- S17: a raising request undoes everything.
    allowScan()
    HARNESS.auction.raise = true
    mark = chatMark()
    slash("scan")
    HARNESS.auction.raise = false
    check("S17 a raising request undoes everything and notes no request", Scan.Inspect().scanState == "Idle"
        and not Scan.Inspect().subscribed and PersonalAddonPrices.lastRequestAt == nil
        and chatSince(mark):find("the scan call raised", 1, true) ~= nil, chatSince(mark))

    -- S19: a refused read job ends the scan.
    allowScan()
    slash("scan")
    local fillers = 0
    while fillers < ns.WORK_QUEUE_CAPACITY and WQ.Start("wqTest", "fill", function() return WQ.STEP.CONTINUE end) do
        fillers = fillers + 1
    end
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    check("S19 a refused read job ends the scan Idle", Scan.Inspect().scanState == "Idle"
        and chatHas("the auction scan stopped (QueueRefused"))
    WQ.CancelOwner("wqTest")
    frames(2)

    -- B4, B5, B6, B7.
    allowScan()
    HARNESS.advance(1.2)
    local requests = HARNESS.auction.requests
    button.scripts.OnClick(button)
    check("B4 a click starts a scan", HARNESS.auction.requests == requests + 1 and Scan.Inspect().scanState == "Requested")
    HARNESS.fire("REPLICATE_ITEM_LIST_UPDATE")
    frames(4)
    local hidden = setNow("auctionScan", "showScanBox", false)
    check("B7 showScanBox applies without a reload", hidden == ns.CONFIG_RESULT.APPLIED, tostring(hidden))
    check("B5 showScanBox off hides the box", Scan.Inspect().boxShown == false)
    setNow("auctionScan", "showScanBox", true)
    check("B5 and on shows it", Scan.Inspect().boxShown == true)
    setNow("appearance", "backgroundOpacity", 0.5)
    check("B6 the box has every window's opacity", Scan.Inspect().boxFrame.background.alpha == 0.5,
        Scan.Inspect().boxFrame.background.alpha)
    setNow("appearance", "backgroundOpacity", 0.9)

    -- HB: the wording.
    local holder = CreateFrame("Frame")
    local owned = { ITEM_LOCK_CHANGED = { { label = "<unnamed>", origin = ns.CallWindow.ORIGIN.ADDON,
        folder = "QuestieTrace", frame = holder } }, ITEM_LOCKED = {} }
    local nilOk, nilWording = pcall(ns.CallWindow.HoldBackNotice, owned)
    check("HB1 a nil wording is tidy bags', byte for byte", nilOk
        and nilWording == ns.CallWindow.HoldBackNotice(owned, ns.CallWindow.TIDY_BAGS_WORDING)
        and nilWording == "tidy bags is off while QuestieTrace listens for item locks: a sort "
            .. "would run their code inside this addon's call. Disable QuestieTrace, or use Clean Up Bags from the bag menu.",
        nilWording)
    local waiting = { ITEM_LOCK_CHANGED = { { label = "CharacterHeadSlot", origin = ns.CallWindow.ORIGIN.BLIZZARD,
        frame = holder } }, ITEM_LOCKED = {} }
    local waitingOk, waitingLine = pcall(ns.CallWindow.HoldBackNotice, waiting)
    check("HB2 and so is its waiting line", waitingOk
        and waitingLine == ns.CallWindow.HoldBackNotice(waiting, ns.CallWindow.TIDY_BAGS_WORDING)
        and waitingLine:find("tidy bags is waiting: CharacterHeadSlot listens for item locks", 1, true) ~= nil,
        waitingLine)
    local evil = { AUCTION_HOUSE_THROTTLED_MESSAGE_SENT = { { label = "<unnamed>", origin = ns.CallWindow.ORIGIN.ADDON,
        folder = "Evil|cffff0000Red", frame = holder } } }
    check("HB3 the scan's wording, names neutralized", ns.CallWindow.HoldBackNotice(evil, Scan.SCAN_WORDING):find(
        "the auction scan is off while Evil||cffff0000Red listens for auction house events", 1, true) ~= nil,
        ns.CallWindow.HoldBackNotice(evil, Scan.SCAN_WORDING))

    -- S16 and S5, last: an answer inside the request is kept and read; being an event inside our
    -- call, it also stands later scans down until /reload (section 4.4).
    allowScan()
    HARNESS.auction.answerInline = true
    local completed = scanCount("scansCompleted")
    slash("scan")
    HARNESS.auction.answerInline = false
    check("S16 an answer inside the request is kept, and no watch armed", Scan.Inspect().scanState == "Reading"
        and not Scan.Inspect().watching)
    check("S5 an event inside the request stands the scan down, said and counted", Scan.Inspect().standDown ~= nil
        and scanCount("inlineDrift") == 1 and chatHas("the auction scan stood down until /reload"))
    frames(4)
    check("S5 the scan already requested still completes", scanCount("scansCompleted") == completed + 1,
        scanCount("scansCompleted") - completed)
    allowScan()
    mark = chatMark()
    slash("scan")
    check("S5 later starts refuse as stood down", chatSince(mark):find("stood down this session", 1, true) ~= nil
        and scanCount("refusedStoodDown") == 1, chatSince(mark))
    HARNESS.advance(1.2)
    check("S15 a stood-down scan's box reads Unavailable", Scan.Inspect().boxShown and Scan.Inspect().boxWhen == "Unavailable",
        tostring(Scan.Inspect().boxWhen))
    ContainerFrameCombinedBags:Hide()
    frames(2)
    HARNESS.auction.open = false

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
