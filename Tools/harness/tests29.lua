-- Phase 29 offline checks (Architecture/20261225-Phase29.md section 14.1). Sessions: "phase29",
-- "phase29-noquestie" (QuestieDB absent) and "phase29-noapi" (no GetInventoryItemsForSlot, no Open All
-- button and no IsDataSourceChanging). Groups: N the fish, D the drops, P the panel, R the recipe pass,
-- O Open All, B the box, L the list, K commands, C lifecycle, X never, V the version. The items, the
-- creatures and the trinkets are invented; the fish and the zones' numbers are not.

local ns = HARNESS_NS
local SESSION = HARNESS_SESSION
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

-- What a command printed.
local function said(text)
    local mark = #HARNESS.chat
    slash(text)
    return chatSince(mark)
end

local function has(text, needle)
    return text ~= nil and text:find(needle, 1, true) ~= nil
end

local function occurrences(text, needle)
    local count, from = 0, 1
    while true do
        local first, last = text:find(needle, from, true)
        if not first then
            return count
        end
        count, from = count + 1, last + 1
    end
end

local function frames(count)
    for _ = 1, count or 1 do
        HARNESS.frame()
    end
end

local function counter(owner, name)
    return ns.Diagnostics.CountersFor(owner)[name] or 0
end

local function sizeOf(container)
    local count = 0
    for _ in pairs(container) do
        count = count + 1
    end
    return count
end

-- Before login --------------------------------------------------------------------------------------------

PersonalAddonPrices, PersonalAddonRecipes = nil, nil
if SESSION == "phase29-noquestie" then
    HARNESS.questiePresent = false
    HARNESS.buildQuestie()
elseif SESSION == "phase29-noapi" then
    HARNESS.itemsForSlot, GetInventoryItemsForSlot = GetInventoryItemsForSlot, nil
    InboxFrame.OpenAllMail = nil
    C_TradeSkillUI.IsDataSourceChanging = nil
else
    -- The controller's: the game hides the Open All button as the mailbox loads.
    HARNESS.setControls("pad")
end

local SHADOWFANG, DIRE_MAUL, ONLY_OWN, CROWDED = 209, 2557, 10100, 800
local crowdedAreas = {}
for index = 1, 33 do
    crowdedAreas[index] = 5000 + index
end
HARNESS.zoneDB = {
    instanceIdToAreaId = {},
    private = {
        dungeons = {
            [SHADOWFANG] = { "Shadowfang Keep", { 10014, 10015, 236.5 }, 130, {} },
            [DIRE_MAUL] = { "Dire Maul", nil, 357, {} },
            [10022] = { "Dire Maul", nil, 357, {} },
            [10027] = { "Dire Maul", nil, 357, {} },
            [ONLY_OWN] = { "Nowhere the Client Knows", { 4900 }, 1, {} },
            [CROWDED] = { "Crowded Halls", crowdedAreas, 1, {} },
        },
    },
}

HARNESS.fire("ADDON_LOADED", "PersonalAddon")
HARNESS.fire("PLAYER_LOGIN")
HARNESS.frame()
HARNESS.fire("PLAYER_ENTERING_WORLD")
HARNESS.frame()

local Sources, Bridge = ns.ReagentSources, ns.QuestieDBBridge
local KIND, UNREAD, WALK = Sources.KIND, Sources.UNREAD, Sources.WALK
local STATE = ns.FEATURE_STATE
local kaydee, vendorRow = HARNESS.kaydee, HARNESS.vendorRow
local forbiddenBefore = HARNESS.forbidden

local function featureState(featureId)
    return (ns.Registry.State(featureId))
end

local function sourceCounter(name)
    return counter("reagentSources", name)
end

-- Every slot of the queue but the free ones, taken. Returns what gives them back.
local function fillQueue(free)
    local release = false
    local taken = 0
    while ns.WorkQueue.Inspect().live < ns.WORK_QUEUE_CAPACITY - free do
        ns.WorkQueue.Start("filler", "filler", function()
            return release and ns.WorkQueue.STEP.DONE or ns.WorkQueue.STEP.CONTINUE
        end)
        taken = taken + 1
        assert(taken < 20, "the queue does not fill")
    end
    return function()
        release = true
        frames(2)
    end
end

-- Drops -----------------------------------------------------------------------------------------------------

local ELWYNN, DUROTAR, WESTFALL, DARKSHORE, BARRENS, FELWOOD, TANARIS = 12, 14, 40, 148, 17, 361, 440
local AREA_NAMES = {
    [ELWYNN] = "Elwynn Forest", [DUROTAR] = "Durotar", [WESTFALL] = "Westfall", [DARKSHORE] = "Darkshore",
    [BARRENS] = "The Barrens", [FELWOOD] = "Felwood", [TANARIS] = "Tanaris", [SHADOWFANG] = "Shadowfang Keep",
    [DIRE_MAUL] = "Dire Maul", [CROWDED] = "Crowded Halls",
}

local nextCreature = 60000

-- One creature: areas is { [areaId] = spawn points }, facts { min, max, faction }.
local function creature(areas, facts)
    nextCreature = nextCreature + 1
    local spawns = {}
    for areaId, count in pairs(areas) do
        local places = count
        if type(count) == "number" then
            places = {}
            for index = 1, count do
                places[index] = { index, index }
            end
        end
        spawns[areaId] = places
    end
    HARNESS.npcSpawns[nextCreature] = spawns
    HARNESS.npcFacts[nextCreature] = facts or { min = 5, max = 6 }
    return nextCreature
end

local nextItem = 700000

-- An item those creatures drop, by its id.
local function droppedBy(creatures)
    nextItem = nextItem + 1
    HARNESS.itemDrops[nextItem] = creatures
    HARNESS.itemNames[nextItem] = "Test Reagent " .. nextItem
    return nextItem
end

-- An item with count droppers, each with one spawn point in one area.
local function droppedByMany(count, areaId)
    local creatures = {}
    for index = 1, count do
        creatures[index] = creature({ [areaId or ELWYNN] = 1 })
    end
    return droppedBy(creatures)
end

-- Every scenario over the drops starts here: nothing kept, and QuestieDB asked afresh.
local function freshDrops()
    HARNESS.resetPhase29()
    for areaId, name in pairs(AREA_NAMES) do
        HARNESS.areaNames[areaId] = name
    end
    HARNESS.playerFaction, HARNESS.playerFactionSecret = "Alliance", false
    HARNESS.questieContractOk, HARNESS.questieFlavor, HARNESS.supportAbsent = true, "Forever", false
    HARNESS.buildQuestie()
    Bridge.Reset()
    Sources.Reset()
end

-- What an item's reading comes to, walked to its end as a caller would.
local function read(itemId, name)
    local reading = Sources.Known(itemId, name or HARNESS.itemNames[itemId])
    if not Sources.NeedsWalk(reading) then
        return reading
    end
    local walk = Sources.NewWalk(itemId)
    for _ = 1, 100 do
        local outcome, answer = Sources.WalkStep(walk)
        if outcome == WALK.DONE then
            return answer
        elseif outcome == WALK.UNAVAILABLE then
            return Sources.Unread(UNREAD.UNAVAILABLE, answer)
        end
    end
    error("the walk does not end")
end

local function lineOf(itemId)
    return Sources.TooltipLine(read(itemId))
end

local function kept(itemId)
    return not Sources.NeedsWalk(Sources.Known(itemId, HARNESS.itemNames[itemId]))
end

-- The panel ---------------------------------------------------------------------------------------------------

local Panel = ns.CraftPanel
local PRODUCT = 8500
HARNESS.addTradeItem(PRODUCT, 30)
local nextRecipe = 9500

local function panel()
    return Panel.Inspect()
end

-- A recipe of those reagents, in the index.
local function recipeOf(...)
    nextRecipe = nextRecipe + 1
    local reagents = {}
    for index, itemId in ipairs({ ... }) do
        reagents[index] = { itemId, 1 }
    end
    HARNESS.seedRecipe(nextRecipe, { outputItemId = PRODUCT, reagents = reagents })
    return nextRecipe
end

local function setPrices(entries)
    local count = 0
    for _ in pairs(entries) do
        count = count + 1
    end
    ns.PriceStore.Replace({ scannedAt = time(), rowsRead = 100, itemsPriced = count, partial = false, entries = entries })
end

-- Frames until the redraw job has ended, its walks with it.
local function settle(limit)
    for _ = 1, limit or 400 do
        HARNESS.frame()
        if not panel().drawing then
            return true
        end
    end
    return false
end

-- Selects a recipe with the window open and lets it all come.
local function show(recipeId)
    HARNESS.selectRecipe(recipeId)
    frames(1)
    return settle()
end

-- Selects a recipe, and stops part of the way through its first walk.
local function showMidWalk(recipeId)
    HARNESS.selectRecipe(recipeId)
    for _ = 1, 50 do
        HARNESS.frame()
        if panel().walking and #HARNESS.spawnReads > 0 then
            return true
        end
    end
    return false
end

-- One poll at least, and what a redraw it asks for takes.
local function pollPanel()
    HARNESS.advance(1.1)
    settle()
end

local function hover(itemId)
    HARNESS.hoverItem(GameTooltip, { type = Enum.TooltipDataType.Item, id = itemId })
    for _, line in ipairs(GameTooltip.lines) do
        if line.text:find("^Found in: ") or line.text:find("^Fished in: ") or line.text:find("^Looted in: ")
                or line.text == "Drops in many zones" then
            return line.text
        end
    end
    return nil
end

local function freshPanel()
    freshDrops()
    if featureState("craftPanel") ~= STATE.ENABLED then
        slash("off craftPanel")
        slash("on craftPanel")
    end
    HARNESS.uncachedItems = {}
    HARNESS.showBookPage(false)
    HARNESS.selectRecipe(nil, true)
    HARNESS.closeProfessions()
    frames(2)
    setPrices({ [PRODUCT] = { 100, 3, 3 } })
    HARNESS.openProfessions()
    settle()
end

-- N: the fish ----------------------------------------------------------------------------------------------------

-- The names of appendix B, which the table keeps in comments only.
local FISH = {
    [4603] = "Raw Spotted Yellowtail", [6289] = "Raw Longjaw Mud Snapper", [6291] = "Raw Brilliant Smallfish",
    [6303] = "Raw Slitherskin Mackerel", [6308] = "Raw Bristle Whisker Catfish", [6317] = "Raw Loch Frenzy",
    [6358] = "Oily Blackmouth", [6359] = "Firefin Snapper", [6361] = "Raw Rainbow Fin Albacore",
    [6362] = "Raw Rockscale Cod", [6522] = "Deviate Fish", [8365] = "Raw Mithril Head Trout",
    [13422] = "Stonescale Eel", [13754] = "Raw Glossy Mightfish", [13755] = "Raw Winter Squid",
    [13756] = "Raw Summer Bass", [13758] = "Raw Redgill", [13759] = "Raw Nightfin Snapper",
    [13760] = "Raw Sunscale Salmon", [13888] = "Darkclaw Lobster", [13889] = "Raw Whitescale Salmon",
    [13890] = "Raw Plated Armorfish", [13893] = "Large Raw Mightfish", [21071] = "Raw Sagefish",
    [21153] = "Raw Greater Sagefish", [251524] = "Whimsyfin",
}

local function fishChecks()
    local wrong, bySource = {}, {}
    for itemId, entry in pairs(ns.FISHING_ZONES) do
        bySource[entry.source] = (bySource[entry.source] or 0) + 1
        local count, seen = #entry.zones, {}
        if type(itemId) ~= "number" or itemId % 1 ~= 0 or not FISH[itemId] then
            wrong[#wrong + 1] = "id " .. tostring(itemId)
        end
        if entry.source == ns.FISHING_SOURCE.RANKEDBOOST and count ~= 5 or count < 1 or count > 23 then
            wrong[#wrong + 1] = format("%d has %d zones", itemId, count)
        end
        for _, zone in ipairs(entry.zones) do
            if seen[zone] then
                wrong[#wrong + 1] = format("%d has %s twice", itemId, zone)
            end
            seen[zone] = true
        end
    end
    for itemId, name in pairs(FISH) do
        if not ns.FISHING_ZONES[itemId] then
            wrong[#wrong + 1] = name .. " is missing"
        end
        if ns.REAGENT_ZONES[name] then
            wrong[#wrong + 1] = name .. " is in the user's table"
        end
    end
    check("N1 26 fish, 20 from Wowhead and six of five zones from RankedBoost, none in the user's table",
        #wrong == 0 and sizeOf(ns.FISHING_ZONES) == 26 and bySource.Wowhead == 20 and bySource.RankedBoost == 6,
        table.concat(wrong, "; "))

    local seasons = {}
    for itemId, entry in pairs(ns.FISHING_ZONES) do
        if entry.season then
            seasons[#seasons + 1] = format("%d=%s", itemId, entry.season)
        end
    end
    table.sort(seasons)
    check("N2 a season on the squid and the bass alone",
        table.concat(seasons, ";") == "13755=September 23 to March 20;13756=March 20 to September 23",
        table.concat(seasons, ";"))
    check("N3 a Wowhead fish's zones, in the page's order", table.concat(ns.FISHING_ZONES[13759].zones, ", ")
        == "Western Plaguelands, Moonglade, Feralas, The Hinterlands, Eastern Plaguelands, Un'Goro Crater, Azshara, "
        .. "Mount Hyjal, Felwood, Deadwind Pass, Winterspring, Ashenvale, Silithus, Alterac Valley",
        table.concat(ns.FISHING_ZONES[13759].zones, ", "))
    check("N3 and a RankedBoost one's", table.concat(ns.FISHING_ZONES[6303].zones, ", ")
        == "Durotar, Teldrassil, Tirisfal Glades, The Barrens, Silverpine Forest",
        table.concat(ns.FISHING_ZONES[6303].zones, ", "))
end

-- D: the drops ------------------------------------------------------------------------------------------------------

local function rankChecks()
    freshDrops()
    local item = droppedBy({
        creature({ [ELWYNN] = 1 }, { min = 1, max = 4 }), creature({ [ELWYNN] = 1 }, { min = 2, max = 5 }),
        creature({ [ELWYNN] = 1 }, { min = 2, max = 5 }), creature({ [DUROTAR] = 9 }, { min = 8, max = 17 }),
    })
    check("D1 zones by spawn points, not creatures", lineOf(item) == "Looted in: Durotar, Elwynn Forest (level 1-17)",
        lineOf(item))
    item = droppedBy({
        creature({ [ELWYNN] = 9 }, { min = 3, max = 4 }), creature({ [DUROTAR] = 8 }, { min = 1, max = 2 }),
        creature({ [WESTFALL] = 7 }, { min = 9, max = 17 }), creature({ [DARKSHORE] = 6 }, { min = 9, max = 11 }),
        creature({ [BARRENS] = 5 }, { min = 9, max = 11 }), creature({ [FELWOOD] = 4 }, { min = 38, max = 40 }),
    })
    check("D1 a sixth zone's level does not widen the range", lineOf(item)
        == "Looted in: Elwynn Forest, Durotar, Westfall, Darkshore, The Barrens, +1 more (level 1-17)", lineOf(item))

    HARNESS.areaNames[30], HARNESS.areaNames[20] = "Alpha Vale", "Beta Vale"
    item = droppedBy({ creature({ [20] = 2, [30] = 2 }, { min = 3, max = 3 }) })
    check("D2 equal points go by name, not by area", lineOf(item) == "Looted in: Alpha Vale, Beta Vale (level 3)", lineOf(item))
    HARNESS.areaNames[21] = "Alpha Vale"
    item = droppedBy({ creature({ [20] = 3, [30] = 2, [21] = 2 }, { min = 3, max = 3 }) })
    check("D2 two areas of one name are one zone, their points added", lineOf(item)
        == "Looted in: Alpha Vale, Beta Vale (level 3)", lineOf(item))
end

local function factionChecks()
    freshDrops()
    local function lines()
        local item = droppedBy({
            creature({ [ELWYNN] = 3 }, { min = 1, max = 1, faction = "A" }),
            creature({ [DUROTAR] = 2 }, { min = 1, max = 1, faction = "H" }),
            creature({ [BARRENS] = 1 }, { min = 1, max = 1, faction = "AH" }),
        })
        return lineOf(item), item
    end
    check("D3 Alliance: its own creatures are left out, the Horde's and the neutral kept",
        lines() == "Looted in: Durotar, The Barrens (level 1)", lines())
    HARNESS.playerFaction = "Horde"
    check("D3 Horde: the reverse", lines() == "Looted in: Elwynn Forest, The Barrens (level 1)", lines())

    HARNESS.playerFactionSecret = true
    local unread = sourceCounter("factionUnread")
    local line, item = lines()
    check("D4 the faction unread: none is left out, counted", line == "Looted in: Elwynn Forest, Durotar, The Barrens (level 1)"
        and sourceCounter("factionUnread") == unread + 1, line)
    check("D4 and the answer is not kept", not kept(item))
    HARNESS.playerFactionSecret = false
    freshPanel()
    HARNESS.playerFactionSecret = true
    item = droppedBy({ creature({ [ELWYNN] = 3 }, { min = 1, max = 1, faction = "A" }) })
    show(recipeOf(item))
    local first = hover(item)
    HARNESS.playerFactionSecret = false
    setPrices({ [PRODUCT] = { 101, 3, 3 } })
    pollPanel()
    check("D4 so the next redraw walks it again", first == "Looted in: Elwynn Forest (level 1)" and hover(item) == nil
        and #HARNESS.spawnReads == 2, format("%s, then %s", tostring(first), tostring(hover(item))))
end

local function capChecks()
    freshDrops()
    local item = droppedByMany(300)
    check("D5 300 droppers are walked", lineOf(item) == "Looted in: Elwynn Forest (level 5-6)" and #HARNESS.spawnReads == 300,
        #HARNESS.spawnReads)
    HARNESS.spawnReads = {}
    item = droppedByMany(301)
    check("D5 301 drop in many zones, and none is read", lineOf(item) == "Drops in many zones" and #HARNESS.spawnReads == 0
        and kept(item), #HARNESS.spawnReads)
end

local function wingChecks()
    freshDrops()
    HARNESS.areaNames[4900] = "Only a Wing"
    local item = droppedBy({
        creature({ [10014] = 3 }, { min = 20, max = 20 }), creature({ [SHADOWFANG] = 1 }, { min = 20, max = 20 }),
        creature({ [ELWYNN] = 2 }, { min = 20, max = 20 }),
    })
    check("D6 a wing among a dungeon's alternatives adds to the dungeon",
        lineOf(item) == "Looted in: Shadowfang Keep, Elwynn Forest (level 20)", lineOf(item))
    item = droppedBy({
        creature({ [10022] = 2 }, { min = 58, max = 58 }), creature({ [10027] = 2 }, { min = 58, max = 58 }),
        creature({ [DIRE_MAUL] = 1 }, { min = 58, max = 58 }), creature({ [ELWYNN] = 4 }, { min = 58, max = 58 }),
    })
    check("D6 so does one with an entry of its own", lineOf(item) == "Looted in: Dire Maul, Elwynn Forest (level 58)",
        lineOf(item))
    item = droppedBy({ creature({ [10200] = 9 }), creature({ [ONLY_OWN] = 9 }), creature({ [4900] = 9 }),
        creature({ [ELWYNN] = 1 }) })
    check("D6 an own number with no entry is left out, and so is a dungeon with no other",
        lineOf(item) == "Looted in: Elwynn Forest (level 5-6)", lineOf(item))
    check("D6 (and a creature is counted once it is placed)", read(item).creatures == 1, read(item).creatures)
    local asked = {}
    for _, areaId in ipairs(HARNESS.areasAsked) do
        if areaId >= ns.QUESTIE_OWN_AREA_FIRST and areaId <= ns.QUESTIE_OWN_AREA_LAST then
            asked[#asked + 1] = areaId
        end
    end
    check("D6 the client is never asked for one of QuestieDB's own numbers", #asked == 0 and #HARNESS.areasAsked > 0,
        table.concat(asked, " "))
    check("D6 an entry's 33rd alternative is not looked at", Bridge.ZoneOfArea(5032) == CROWDED
        and Bridge.ZoneOfArea(5033) == 5033, format("%s %s", tostring(Bridge.ZoneOfArea(5032)), tostring(Bridge.ZoneOfArea(5033))))
    check("D6 nor is an id that is not a whole number", Bridge.ZoneOfArea(236.5) == 236.5)
    item = droppedBy({ creature({ [ELWYNN] = 1, [12.5] = 9, [-4] = 9, [1e300] = 9 }) })
    check("D6 (an area's neither)", lineOf(item) == "Looted in: Elwynn Forest (level 5-6)", lineOf(item))
    check("D6 (nor a creature's)", select(2, Bridge.DroppingCreatures(droppedBy({ 7, 7, 7.5, -1, 1e300, 8 }), 300))[2] == 8)

    local reads = counter("questieBridge", "bridgeReads")
    Bridge.ZoneOfArea(ELWYNN)
    Bridge.ZoneOfArea(10014)
    check("D6 the map is built once a UI load", counter("questieBridge", "bridgeReads") == reads)
    HARNESS.supportAbsent = true
    HARNESS.buildQuestie()
    Bridge.Reset()
    local missing = counter("questieBridge", "supportMissing")
    local wing, plain = Bridge.ZoneOfArea(10014), Bridge.ZoneOfArea(ELWYNN)
    check("D6 without Support a wing is left out and another area is itself, counted once", wing == nil and plain == ELWYNN
        and counter("questieBridge", "supportMissing") == missing + 1, counter("questieBridge", "supportMissing") - missing)
end

local function levelChecks()
    freshDrops()
    local item = droppedBy({ creature({ [ELWYNN] = 1 }, {}) })
    check("D7 no level: no brackets", lineOf(item) == "Looted in: Elwynn Forest", lineOf(item))
    item = droppedBy({ creature({ [ELWYNN] = 1 }, { min = 12, max = 12 }) })
    check("D7 one level", lineOf(item) == "Looted in: Elwynn Forest (level 12)", lineOf(item))
    item = droppedBy({ creature({ [ELWYNN] = 1 }, { min = 0, max = 12 }) })
    check("D7 a level of 0 is none", lineOf(item) == "Looted in: Elwynn Forest", lineOf(item))

    HARNESS.areaNames[901], HARNESS.areaNames[902], HARNESS.areaNames[903] = false, "", HARNESS.SECRET
    HARNESS.areaNames[904] = "raise"
    local unnamed = sourceCounter("zonesUnnamed")
    item = droppedBy({ creature({ [901] = 9, [902] = 9, [903] = 9, [904] = 9, [ELWYNN] = 1 }) })
    check("D8 a zone with no name is left out, counted", lineOf(item) == "Looted in: Elwynn Forest (level 5-6)"
        and sourceCounter("zonesUnnamed") == unnamed + 4, lineOf(item))
    item = droppedBy({ creature({ [901] = 9 }) })
    check("D8 none left: no line", read(item).kind == KIND.NOWHERE and lineOf(item) == nil)
end

local function walkChecks()
    freshPanel()
    local item = droppedBy({ creature({}), creature({}) })
    local recipe = recipeOf(item)
    show(recipe)
    local first, reads, asked = hover(item), #HARNESS.spawnReads, HARNESS.dropReads
    setPrices({ [PRODUCT] = { 102, 3, 3 } })
    pollPanel()
    check("D9 droppers that spawn nowhere: no line, and nothing is read at the next redraw", first == nil
        and hover(item) == nil and reads == 2 and #HARNESS.spawnReads == 2 and HARNESS.dropReads == asked,
        format("%d, then %d", reads, #HARNESS.spawnReads))

    freshPanel()
    item = droppedByMany(100)
    recipe = recipeOf(item)
    local early, redraws = 0, counter("craftPanel", "redraws")
    HARNESS.onSpawnRead = function()
        if counter("craftPanel", "redraws") == redraws then
            early = early + 1
        end
    end
    show(recipe)
    local worst = 0
    for _, count in pairs(HARNESS.spawnReadsByFrame) do
        worst = math.max(worst, count)
    end
    check("D10 at most 16 creatures in any frame", #HARNESS.spawnReads == 100 and worst == 16, worst)
    check("D10 and none before the panel has drawn", early == 0 and hover(item) == "Looted in: Elwynn Forest (level 5-6)", early)

    freshPanel()
    local bad = creature({ [DUROTAR] = 9 })
    item = droppedBy({ creature({ [ELWYNN] = 1 }), bad, creature({ [WESTFALL] = 2 }) })
    HARNESS.spawnRaises[bad] = true
    local unread, failed = sourceCounter("creaturesUnread"), counter("questieBridge", "readFailed")
    show(recipeOf(item))
    check("D11 a creature whose spawns raise is skipped, counted, and the line comes from the rest",
        hover(item) == "Looted in: Westfall, Elwynn Forest (level 5-6)" and sourceCounter("creaturesUnread") == unread + 1
        and counter("questieBridge", "readFailed") == failed + 1, tostring(hover(item)))
    HARNESS.spawnRaises = {}
    setPrices({ [PRODUCT] = { 103, 3, 3 } })
    pollPanel()
    check("D11 and the item is walked again next time", hover(item) == "Looted in: Durotar, Westfall, Elwynn Forest (level 5-6)",
        tostring(hover(item)))
end

local function refusedChecks()
    freshPanel()
    local item = droppedBy({ creature({ [ELWYNN] = 1 }) })
    HARNESS.dropsRaise = true
    local failed, unavailable = counter("questieBridge", "readFailed"), sourceCounter("walksUnavailable")
    show(recipeOf(item))
    check("D12 npcDrops raising: no line, counted", hover(item) == nil
        and counter("questieBridge", "readFailed") == failed + 1 and sourceCounter("walksUnavailable") == unavailable + 1,
        tostring(hover(item)))
    HARNESS.dropsRaise = false
    setPrices({ [PRODUCT] = { 104, 3, 3 } })
    pollPanel()
    check("D12 and asked again", hover(item) == "Looted in: Elwynn Forest (level 5-6)", tostring(hover(item)))
    HARNESS.itemDrops[item] = "junk"
    check("D12 something other than a list is no answer either", (Bridge.DroppingCreatures(item, 300)) == Bridge.DROPS.UNANSWERED)

    for _, case in ipairs({ "contract", "flavour" }) do
        freshDrops()
        item = droppedBy({ creature({ [ELWYNN] = 1 }) })
        if case == "contract" then
            HARNESS.questieContractOk = false
        else
            HARNESS.questieFlavor = "Cata"
        end
        HARNESS.buildQuestie()
        Bridge.Reset()
        failed = counter("questieBridge", "readFailed")
        local reads = counter("questieBridge", "bridgeReads")
        local reading = read(item)
        local drops, spawns = Bridge.DroppingCreatures(item, 300), Bridge.CreatureSpawns(1)
        check("D12 QuestieDB refused by its " .. case .. ": nothing is read and nothing is counted as failed",
            reading.reason == UNREAD.UNAVAILABLE and drops == Bridge.DROPS.UNANSWERED
            and spawns == Bridge.SPAWNS.UNANSWERED and Bridge.ZoneOfArea(ELWYNN) == nil
            and HARNESS.dropReads == 0 and #HARNESS.spawnReads == 0
            and counter("questieBridge", "readFailed") == failed and counter("questieBridge", "bridgeReads") == reads,
            format("%s; %d failed", tostring(reading.why), counter("questieBridge", "readFailed") - failed))
    end
    freshDrops()
end

local function boundChecks()
    freshDrops()
    local dropped, first, last = sourceCounter("answersDropped"), nil, nil
    for index = 1, ns.LOOT_ANSWER_CAPACITY + 1 do
        last = droppedBy({})
        first = first or last
        read(last)
        if index == ns.LOOT_ANSWER_CAPACITY then
            check("D13 256 answers are kept", kept(first) and kept(last) and sourceCounter("answersDropped") == dropped)
        end
    end
    check("D13 a 257th empties the memory, counted", not kept(first) and kept(last)
        and sourceCounter("answersDropped") == dropped + ns.LOOT_ANSWER_CAPACITY, sourceCounter("answersDropped") - dropped)

    local _, spawns = Bridge.CreatureSpawns(creature({ [ELWYNN] = true, [DUROTAR] = {}, [WESTFALL] = 3 }))
    check("D14 an area with no list of places counts one", spawns.points[ELWYNN] == 1 and spawns.points[DUROTAR] == 1
        and spawns.points[WESTFALL] == 3)
    local areas = {}
    for index = 1, 65 do
        areas[3000 + index] = 1
    end
    _, spawns = Bridge.CreatureSpawns(creature(areas))
    check("D14 a creature's 65th area is not read", sizeOf(spawns.points) == 64, sizeOf(spawns.points))
end

local function lateNameChecks()
    freshPanel()
    local item = droppedBy({ creature({ [ELWYNN] = 1 }) })
    HARNESS.itemNames[item] = "Peacebloom"
    HARNESS.uncachedItems[item] = true
    show(recipeOf(item))
    check("D16 a reagent whose name is not loaded is not walked", panel().visible and hover(item) == nil
        and HARNESS.dropReads == 0 and #HARNESS.spawnReads == 0, tostring(hover(item)))
    HARNESS.uncachedItems[item] = nil
    pollPanel()
    check("D16 when the name loads, the user's table answers", hover(item) == "Found in: " .. ns.REAGENT_ZONES["Peacebloom"]
        and HARNESS.dropReads == 0, tostring(hover(item)))
end

-- P: the panel --------------------------------------------------------------------------------------------------------

local FISH_TWO, FISH_THREE, SQUID = 13759, 13758, 13755

local function lineChecks()
    freshPanel()
    HARNESS.itemNames[7500] = "Peacebloom"
    for _, itemId in ipairs({ FISH_TWO, FISH_THREE, SQUID, 6303 }) do
        HARNESS.itemNames[itemId] = FISH[itemId]
    end
    kaydee.rows[FISH_THREE] = { vendorRow(12) }
    kaydee.rows[SQUID] = { vendorRow(12, 1, { limited = true }) }
    kaydee.generation = kaydee.generation + 1
    local looted, common = droppedBy({ creature({ [ELWYNN] = 1 }) }), droppedByMany(301)
    local recipe = recipeOf(7500, FISH_TWO, looted, common, FISH_THREE, SQUID)
    show(recipe)
    check("P1 a gathered reagent", hover(7500) == "Found in: " .. ns.REAGENT_ZONES["Peacebloom"], tostring(hover(7500)))
    check("P1 a fish", hover(FISH_TWO) == "Fished in: Western Plaguelands, Moonglade, Feralas, The Hinterlands, "
        .. "Eastern Plaguelands, +9 more", tostring(hover(FISH_TWO)))
    check("P1 a looted one", hover(looted) == "Looted in: Elwynn Forest (level 5-6)", tostring(hover(looted)))
    check("P1 one too many creatures drop", hover(common) == "Drops in many zones", tostring(hover(common)))
    check("P1 none for a fish a vendor keeps in stock", hover(FISH_THREE) == nil, tostring(hover(FISH_THREE)))
    check("P1 one for a fish in limited stock", has(hover(SQUID), "Fished in: Azshara"), tostring(hover(SQUID)))
    check("P8 a season follows the zones", hover(SQUID) == "Fished in: Azshara, Tanaris, Feralas, The Hinterlands, "
        .. "Stranglethorn Vale, +1 more (September 23 to March 20)", tostring(hover(SQUID)))
    show(recipeOf(looted))
    check("P1 only while its recipe is selected", hover(7500) == nil and hover(looted) ~= nil)
    kaydee.rows[FISH_THREE], kaydee.rows[SQUID] = nil, nil
    kaydee.generation = kaydee.generation + 1

    freshPanel()
    HARNESS.itemNames[FISH_TWO] = "Peacebloom"
    HARNESS.itemDrops[6303] = { creature({ [ELWYNN] = 5 }) }
    show(recipeOf(FISH_TWO, 6303))
    check("P2 the user's table is asked before the fish table", has(hover(FISH_TWO), "Found in: "), tostring(hover(FISH_TWO)))
    check("P2 and the fish table before the drops", has(hover(6303), "Fished in: ") and HARNESS.dropReads == 0,
        tostring(hover(6303)))
    HARNESS.itemNames[FISH_TWO], HARNESS.itemDrops[6303] = FISH[FISH_TWO], nil

    local function zones(count)
        local areas = {}
        for index = 1, count do
            areas[({ ELWYNN, DUROTAR, WESTFALL, DARKSHORE, BARRENS, FELWOOD })[index]] = 10 - index
        end
        return lineOf(droppedBy({ creature(areas, {}) }))
    end
    check("P7 nothing more at five zones", zones(5) == "Looted in: Elwynn Forest, Durotar, Westfall, Darkshore, The Barrens",
        zones(5))
    check("P7 \"+1 more\" at six", zones(6) == "Looted in: Elwynn Forest, Durotar, Westfall, Darkshore, The Barrens, +1 more",
        zones(6))
end

local function switchChecks()
    freshPanel()
    local first, second = droppedByMany(160, DUROTAR), droppedByMany(40, WESTFALL)
    local firstRecipe, secondRecipe = recipeOf(first), recipeOf(second)
    local mid = showMidWalk(firstRecipe)
    HARNESS.selectRecipe(secondRecipe, true)
    settle()
    check("P3 another recipe mid-walk: the job starts over on it", mid and hover(second) == "Looted in: Westfall (level 5-6)",
        tostring(hover(second)))
    HARNESS.selectRecipe(firstRecipe, true)
    HARNESS.selectRecipe(secondRecipe, true)
    pollPanel()
    check("P3 and none of the first's lines comes", panel().zoneLines[first] == nil and not kept(first),
        tostring(panel().zoneLines[first]))
end

local function stopChecks()
    local ends = {
        { "the window hiding", function() HARNESS.closeProfessions() end },
        { "the overview tab", function() HARNESS.showBookPage(true) end },
        { "no recipe", function() HARNESS.selectRecipe(nil, true) end },
        { "showZones off", function() slash("set craftPanel showZones false") end,
            function() slash("set craftPanel showZones true") end },
        { "the feature off", function() slash("off craftPanel") end, function() slash("on craftPanel") end },
    }
    for _, case in ipairs(ends) do
        freshPanel()
        -- A line already there, and a long walk after it.
        local quick, long = droppedBy({ creature({ [ELWYNN] = 1 }) }), droppedByMany(200, DUROTAR)
        local recipe = recipeOf(quick, long)
        HARNESS.selectRecipe(recipe)
        for _ = 1, 50 do
            HARNESS.frame()
            if #HARNESS.spawnReads > 20 then
                break
            end
        end
        local reads, had = #HARNESS.spawnReads, hover(quick) ~= nil
        case[2]()
        frames(30)
        HARNESS.advance(1.5)
        check(format("P4 %s mid-walk: the lines are gone, and no creature is read after", case[1]), had and reads < 201
            and hover(quick) == nil and hover(long) == nil and #HARNESS.spawnReads == reads,
            format("%d read, then %d more", reads, #HARNESS.spawnReads - reads))
        if case[3] then
            case[3]()
        end
    end

    freshPanel()
    local quick, item = droppedBy({ creature({ [ELWYNN] = 1 }) }), droppedByMany(200, DUROTAR)
    HARNESS.selectRecipe(recipeOf(quick, item))
    for _ = 1, 50 do
        HARNESS.frame()
        if hover(quick) then
            break
        end
    end
    local had = hover(quick) ~= nil and panel().walking
    slash("set craftPanel showZones false")
    check("P4 showZones off: no line at once, before the job's next frame", had and next(panel().zoneLines) == nil)
    slash("set craftPanel showZones true")
    settle()
    check("P4 and on again, the line comes", hover(item) == "Looted in: Durotar (level 5-6)", tostring(hover(item)))
    local release = fillQueue(0)
    slash("set craftPanel showZones false")
    slash("set craftPanel showZones true")
    release()
    pollPanel()
    check("P4 a switch the queue refuses is asked for again", hover(item) == "Looted in: Durotar (level 5-6)", tostring(hover(item)))
end

local function hookChecks()
    freshPanel()
    local item = droppedBy({ creature({ [ELWYNN] = 1 }) })
    show(recipeOf(item))
    slash("off itemAdvice")
    local calls, wrapped = 0, {}
    for _, module in ipairs({ ns.ReagentSources, ns.QuestieDBBridge, ns.KaydeeBridge, ns.RecipeStore, ns.PriceStore,
        ns.CraftCost, NpcDB, ItemDB, KaydeesVID }) do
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
    local line = hover(item)
    for module, functions in pairs(wrapped) do
        for name, fn in pairs(functions) do
            module[name] = fn
        end
    end
    slash("on itemAdvice")
    check("P5 the tooltip hook calls no store, source or bridge", line == "Looted in: Elwynn Forest (level 5-6)" and calls == 0,
        calls)
end

local function pollChecks()
    freshPanel()
    local long = {}
    for index = 1, 8 do
        long[index] = droppedByMany(300, DUROTAR)
    end
    local recipe = recipeOf(unpack(long))
    showMidWalk(recipe)
    local function sale()
        for _, line in ipairs(panel().lines) do
            if has(line.left, "Sells for") then
                return line.right
            end
        end
    end
    setPrices({ [PRODUCT] = { 777, 3, 3 } })
    HARNESS.advance(1.1)
    check("P6 a scan that ends mid-walk is drawn within a second", panel().drawing and sale() == "coins:777", tostring(sale()))
    check("P6 and the walk goes on to its end", settle(400) and hover(long[8]) == "Looted in: Durotar (level 5-6)",
        tostring(hover(long[8])))

    freshPanel()
    local item = droppedByMany(100, DUROTAR)
    recipe = recipeOf(item)
    local release = fillQueue(1)
    show(recipe)
    check("P6 with one slot free in the queue, the walk still finishes", hover(item) == "Looted in: Durotar (level 5-6)",
        tostring(hover(item)))
    release()
end

-- R: the recipe pass ----------------------------------------------------------------------------------------------------

local ENCHANTING = { professionID = 333, professionName = "Enchanting", skillLevel = 100, maxSkillLevel = 150 }
local TAILORING = { professionID = 197, professionName = "Tailoring", skillLevel = 40, maxSkillLevel = 75 }

local function windowOf(profession, first, count)
    HARNESS.trade.profession = profession
    HARNESS.trade.recipeIds = {}
    for index = 0, count - 1 do
        HARNESS.addRecipe(first + index, profession.professionName .. " " .. index, true, nil,
            HARNESS.schematic(PRODUCT, { { 7500, 1 } }))
    end
end

local function indexCounter(name)
    return counter("recipeIndex", name)
end

local function professionOf(recipeId)
    local recipe = ns.RecipeStore.Recipe(recipeId)
    return recipe and recipe.professionId
end

local function passChecks()
    freshDrops()
    HARNESS.closeProfessions()
    frames(2)
    windowOf(ENCHANTING, 13000, 3)
    HARNESS.trade.changing = true
    local skipped, committed = indexCounter("skippedSourceChanging"), indexCounter("passesCommitted")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    check("R1 an update while the list is rebuilt: skipped, counted, nothing committed",
        indexCounter("skippedSourceChanging") == skipped + 1 and indexCounter("passesCommitted") == committed
        and professionOf(13000) == nil, indexCounter("skippedSourceChanging") - skipped)
    HARNESS.trade.changing = false
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(6)
    check("R1 the next update commits", indexCounter("passesCommitted") == committed + 1 and professionOf(13000) == 333,
        tostring(professionOf(13000)))

    -- The recorded case: the name has moved, the list has not. A frame later the list follows.
    HARNESS.trade.profession = TAILORING
    HARNESS.trade.changing = true
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(1)
    windowOf(TAILORING, 14000, 2)
    HARNESS.trade.changing = false
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(10)
    check("R2 Tailoring's name over Enchanting's list: the recipes stay under Enchanting", professionOf(13000) == 333
        and professionOf(14000) == 197, format("%s %s", tostring(professionOf(13000)), tostring(professionOf(14000))))

    windowOf(ENCHANTING, 15000, 50)
    skipped, committed = indexCounter("skippedSourceChanging"), indexCounter("passesCommitted")
    HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
    frames(2)
    HARNESS.trade.changing = true
    frames(6)
    check("R3 a change that begins mid-pass abandons it", indexCounter("skippedSourceChanging") == skipped + 1
        and indexCounter("passesCommitted") == committed and professionOf(15000) == nil, tostring(professionOf(15000)))

    -- nil by itself would leave the field as it was.
    for _, case in ipairs({ { "withheld", HARNESS.SECRET }, { "nil" }, { "raising", "raise" } }) do
        HARNESS.trade.changing = case[2]
        skipped, committed = indexCounter("skippedSourceChanging"), indexCounter("passesCommitted")
        HARNESS.fire("TRADE_SKILL_LIST_UPDATE")
        frames(8)
        check(format("R4 the flag %s: skipped", case[1]), indexCounter("skippedSourceChanging") == skipped + 1
            and indexCounter("passesCommitted") == committed, indexCounter("passesCommitted") - committed)
    end
    HARNESS.trade.changing = false
    HARNESS.trade.recipeIds, HARNESS.trade.recipes, HARNESS.trade.schematics = {}, {}, {}
end

-- O: Open All ----------------------------------------------------------------------------------------------------------

local function mail()
    return ns.OpenAllMail.Inspect()
end

local function mailCounter(name)
    return counter("openAllMail", name)
end

local function shownButton()
    return OpenAllMail.shown
end

-- At login with a style of controls: the mailbox closed, the game's own hide or show done, the feature
-- turned on after it.
local function freshMail(style)
    if MailFrame.shown then
        HARNESS.closeMailbox()
        frames(2)
    end
    slash("off openAllMail")
    HARNESS.resetPhase29()
    HARNESS.setControls("keyboard")
    HARNESS.setControls(style or "pad")
    slash("on openAllMail")
    frames(2)
end

-- The same, then turned off: the button is hidden, and the calls so far are forgotten.
local function freshMailOff()
    freshMail()
    slash("off openAllMail")
    HARNESS.mail.showCalls, HARNESS.mail.hideCalls = 0, 0
end

-- Six letters, X once, and time for the rest.
local function lettersTaken()
    HARNESS.mail.letters, HARNESS.mail.taken = 6, 0
    HARNESS.openMailbox()
    frames(2)
    HARNESS.pressX()
    HARNESS.advance(3)
    local taken = HARNESS.mail.taken
    HARNESS.closeMailbox()
    frames(2)
    return taken
end

local function loginMailChecks()
    check("O1 at login with the pad's controls the button is shown, by one call", shownButton() and mail().button == "Ours"
        and HARNESS.mail.showCalls == 1 and HARNESS.mail.hideCalls == 0 and mailCounter("shows") == 1,
        format("%s, %d calls", mail().button, HARNESS.mail.showCalls))
    check("O1 and none of its scripts runs inside it", HARNESS.buttonScriptsInOurCall == 0, HARNESS.buttonScriptsInOurCall)
end

local function takeChecks()
    freshMail()
    check("O2 X takes all six letters", lettersTaken() == 6, HARNESS.mail.taken)
    slash("off openAllMail")
    check("O2 with the feature off, one", lettersTaken() == 1, HARNESS.mail.taken)

    freshMail("keyboard")
    check("O3 the keyboard's controls: the game shows it, and we call nothing", shownButton() and mail().button == "Untouched"
        and HARNESS.mail.showCalls == 0, mail().button)
    slash("off openAllMail")
    check("O3 and off hides nothing", shownButton() and HARNESS.mail.hideCalls == 0, HARNESS.mail.hideCalls)
end

local function visitChecks()
    freshMailOff()
    HARNESS.openMailbox()
    frames(1)
    local waits = mailCounter("waits")
    slash("on openAllMail")
    HARNESS.advance(1)
    check("O4 turned on with the inbox on screen: nothing until the mailbox closes", not shownButton()
        and mail().button == "Waiting" and HARNESS.mail.showCalls == 0 and mailCounter("waits") == waits + 1, mail().button)
    HARNESS.closeMailbox()
    check("O4 (nor inside the mailbox's own hide)", not shownButton())
    frames(2)
    check("O4 then shown", shownButton() and mail().button == "Ours", mail().button)

    freshMailOff()
    HARNESS.openMailbox()
    HARNESS.mailTab(2)
    slash("on openAllMail")
    check("O4 with the mailbox on its other tab, shown at once", shownButton() and mail().button == "Ours", mail().button)

    freshMail()
    slash("off openAllMail")
    check("O5 turned off: hidden", not shownButton() and HARNESS.mail.hideCalls == 1, HARNESS.mail.hideCalls)
    freshMail()
    HARNESS.openMailbox()
    local left, line = mailCounter("leftShown"), "the mailbox's Open All button stays until the next /reload"
    local chat = said("off openAllMail")
    check("O5 with the inbox on screen, left, and said once", shownButton() and HARNESS.mail.hideCalls == 0
        and mailCounter("leftShown") == left + 1 and occurrences(chat, line) == 1, chat)
    HARNESS.closeMailbox()
    frames(2)
    chat = said("on openAllMail") .. said("off openAllMail")
    check("O5 on and off again after the visit, still left", shownButton() and HARNESS.mail.hideCalls == 0
        and not has(chat, line), chat)
end

local function controlsChecks()
    for _, reversed in ipairs({ false, true }) do
        freshMail()
        HARNESS.controlsReversed = reversed
        HARNESS.setControls("keyboard")
        frames(2)
        local keyboard = shownButton() and mail().button
        HARNESS.setControls("pad")
        frames(2)
        check(format("O6 pad, keyboard, pad: shown again, %s listener first", reversed and "our" or "the game's"),
            keyboard == "Untouched" and shownButton() and mail().button == "Ours", format("%s, %s", tostring(keyboard), mail().button))
    end

    freshMailOff()
    HARNESS.inboxSecret = true
    local unread = mailCounter("inboxUnread")
    slash("on openAllMail")
    check("O7 an inbox that does not read: waits, counted", not shownButton() and mail().button == "Waiting"
        and HARNESS.mail.showCalls == 0 and mailCounter("inboxUnread") == unread + 1, mail().button)
    HARNESS.inboxSecret, HARNESS.openAllSecret = false, true
    HARNESS.openMailbox()
    HARNESS.closeMailbox()
    frames(2)
    check("O7 so does a button that does not", not shownButton() and mail().button == "Waiting", mail().button)
    HARNESS.openAllSecret = false
    HARNESS.openMailbox()
    HARNESS.closeMailbox()
    frames(2)
    check("O7 and the next close shows it", shownButton() and mail().button == "Ours", mail().button)

    freshMailOff()
    HARNESS.openMailbox()
    slash("on openAllMail")
    local release = fillQueue(0)
    HARNESS.closeMailbox()
    frames(3)
    local refused = not shownButton() and mail().button == "Waiting"
    release()
    HARNESS.openMailbox()
    HARNESS.closeMailbox()
    frames(2)
    check("O8 the queue full as the mailbox closes: still waiting, and the next close shows it", refused and shownButton()
        and mail().button == "Ours", mail().button)
end

local function refusedEventChecks()
    local names = { "INPUT_DEVICE_INTERFACE_TRANSITION", "MAIL_CLOSED" }
    for _, name in ipairs(names) do
        freshMailOff()
        HARNESS.refusedEvents[name] = true
        local mark = #HARNESS.chat
        slash("on openAllMail")
        local chat = chatSince(mark)
        check(format("O10 %s refused: shown all the same", name), shownButton() and mail().button == "Ours"
            and featureState("openAllMail") == STATE.ENABLED, featureState("openAllMail"))
        check(format("O10 with Dispatch's one line and none of ours: %s", name), occurrences(chat, "refused to register '" .. name) == 1
            and occurrences(chat, "\n") == 1, chat)
        slash("off openAllMail")
        if name == names[1] then
            check("O10 without the controls' event, off hides nothing", shownButton() and HARNESS.mail.hideCalls == 0,
                HARNESS.mail.hideCalls)
        else
            check("O10 without the mailbox's, it does", not shownButton() and HARNESS.mail.hideCalls == 1, HARNESS.mail.hideCalls)
        end
        HARNESS.refusedEvents = {}
    end
end

local function leftChecks()
    local function leftShown()
        freshMail()
        HARNESS.openMailbox()
        slash("off openAllMail")
        HARNESS.closeMailbox()
        frames(2)
    end
    leftShown()
    HARNESS.setControls("keyboard")
    HARNESS.setControls("pad")
    frames(2)
    local hidden = not shownButton()
    slash("on openAllMail")
    check("O11 left shown, then the controls away and back while off: on shows it again", hidden and shownButton()
        and mail().button == "Ours", mail().button)
    leftShown()
    HARNESS.setControls("keyboard")
    frames(2)
    slash("on openAllMail")
    slash("off openAllMail")
    check("O11 the controls gone to the keyboard while off: on and off leave the game's button alone", shownButton()
        and HARNESS.mail.hideCalls == 0, HARNESS.mail.hideCalls)
    freshMail()
end

-- The trinkets ------------------------------------------------------------------------------------------------------------

local TOP, BOTTOM = 13, 14
local ORB, CHARM, IDOL, TOTEM, RELIC, BADGE = 5001, 5002, 5003, 5004, 5005, 5006

local function box()
    return ns.TrinketBox.Inspect()
end

local function boxCounter(name)
    return counter("trinketBox", name)
end

local function openBag()
    ContainerFrameCombinedBags:Show()
    frames(2)
end

local function closeBag()
    ContainerFrameCombinedBags:Hide()
    frames(2)
end

-- One tick of the box at least.
local function tick()
    HARNESS.advance(0.25)
end

local function slotRow(index)
    return box().box.rows[index]
end

local function clickSlot(index)
    HARNESS.click(slotRow(index))
end

-- The list's rows on screen, top to bottom, as "title=timer".
local function listRows()
    local parts = {}
    for _, row in ipairs(box().list.rows) do
        if row.shown then
            parts[#parts + 1] = row.title.text .. "=" .. row.timer.text
        end
    end
    return table.concat(parts, ", ")
end

local function listTitles()
    return (listRows():gsub("=[^,]*", ""))
end

local function noteTexts()
    local parts = {}
    for _, line in ipairs(box().list.notes) do
        if line.shown then
            parts[#parts + 1] = line.text
        end
    end
    return table.concat(parts, ", ")
end

local function listShown()
    return box().listShown and box().list.frame.shown == true
end

local function trinket(itemId, name, facts)
    facts = facts or {}
    facts.name, facts.icon = name, 130000 + itemId
    if facts.quality == nil then
        facts.quality = 2
    end
    return HARNESS.addTrinket(itemId, facts)
end

-- Every scenario over the trinkets starts here: the bags closed, no trinket anywhere, and six known.
local function freshTrinkets()
    HARNESS.playerInCombat = false
    HARNESS.reverseCallbacks = false
    closeBag()
    if featureState("trinketBox") ~= STATE.ENABLED then
        slash("off trinketBox")
        slash("on trinketBox")
    end
    HARNESS.resetPhase29()
    trinket(ORB, "Orb of Testing", { use = "Speed" })
    trinket(CHARM, "Charm of Testing")
    trinket(IDOL, "Idol of Testing", { use = "Haste", quality = 3 })
    trinket(TOTEM, "Totem of Testing")
    trinket(RELIC, "Relic of Testing", { use = "Might" })
    trinket(BADGE, "Badge of Testing")
end

local function hangsUnder(frame)
    return frame.points[1] and frame.points[1][2]
end

local function nameOf(frame)
    return tostring(frame and (frame.name or frame))
end

-- B: the box ----------------------------------------------------------------------------------------------------------------

local function madeChecks()
    freshTrinkets()
    local view = box()
    check("B1 two panels, two rows and 12 list rows, made at enable", view.builds == 1
        and _G.PersonalAddonTrinketBox == view.box.frame and _G.PersonalAddonTrinketList == view.list.frame
        and #view.box.rows == 2 and #view.list.rows == ns.TRINKET_LIST_ROWS and ns.TRINKET_LIST_ROWS == 12, view.builds)
    check("B1 the box 96 by 46 on MEDIUM; the list 220 wide on HIGH, clamped, at the box's top left",
        view.box.frame.width == 96 and view.box.frame.height == 46 and view.box.frame.strata == "MEDIUM"
        and view.list.frame.width == 220 and view.list.frame.height == 20 and view.list.frame.strata == "HIGH"
        and view.list.frame.clamped == true and view.list.frame.points[1][1] == "TOPRIGHT"
        and hangsUnder(view.list.frame) == view.box.frame and view.list.frame.points[1][3] == "TOPLEFT",
        format("%s by %s", tostring(view.box.frame.width), tostring(view.box.frame.height)))
    local made = #HARNESS.createdFrames
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, CHARM)
    HARNESS.carryTrinket(0, 2, IDOL)
    openBag()
    clickSlot(1)
    tick()
    clickSlot(2)
    tick()
    check("B1 and nothing by a bag, a click or a fill", listShown() and listRows() ~= "" and #HARNESS.createdFrames == made
        and box().builds == 1, #HARNESS.createdFrames - made)
    closeBag()
end

local function placeChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    openBag()
    HARNESS.advance(1.1)
    local frame, scan = box().box.frame, ns.AuctionScan.Inspect().boxFrame
    local role = ns.EquippedSkills.Inspect().roleBox.frame
    local share = ns.QuestShare.Inspect().box.frame
    check("B2 under the role switch, at its width", box().boxShown and hangsUnder(frame) == role
        and frame.points[1][1] == "TOPLEFT" and frame.points[1][3] == "BOTTOMLEFT" and frame.points[2]
        and frame.points[2][1] == "TOPRIGHT" and frame.points[2][3] == "BOTTOMRIGHT", nameOf(hangsUnder(frame)))
    check("B2 the scan box hangs under it, and the share box under that", hangsUnder(scan) == frame
        and hangsUnder(share) == scan, format("%s, %s", nameOf(hangsUnder(scan)), nameOf(hangsUnder(share))))
    slash("set equippedSkills roleChoice false")
    HARNESS.advance(1.1)
    check("B2 the switch off, the skills window", hangsUnder(frame) == _G.PersonalAddonEquippedSkills
        and hangsUnder(scan) == frame, nameOf(hangsUnder(frame)))
    slash("off equippedSkills")
    HARNESS.advance(1.1)
    check("B2 that off, the Options button", hangsUnder(frame) == ns.SettingsWindow.LauncherFrame()
        and hangsUnder(frame) ~= nil, nameOf(hangsUnder(frame)))
    slash("set settingsWindow showLauncher false")
    HARNESS.advance(1.1)
    check("B2 all off, the bag", hangsUnder(frame) == ContainerFrameCombinedBags and frame.points[1][1] == "TOPRIGHT"
        and frame.points[1][3] == "TOPLEFT" and frame.points[1][4] == -4 and frame.points[1][5] == 0
        and frame.width == ns.TRINKET_BOX_WIDTH and hangsUnder(scan) == frame, nameOf(hangsUnder(frame)))
    slash("set settingsWindow showLauncher true")
    slash("on equippedSkills")
    slash("set equippedSkills roleChoice true")
    HARNESS.wear(TOP, nil)
    HARNESS.advance(1.1)
    check("B2 with no trinket, the scan box hangs where it did", not box().boxShown and hangsUnder(scan) == role,
        nameOf(hangsUnder(scan)))
    slash("off trinketBox")
    HARNESS.advance(1.1)
    check("B2 and with the feature off", hangsUnder(scan) == role, nameOf(hangsUnder(scan)))
    slash("on trinketBox")

    for _, reversed in ipairs({ false, true }) do
        freshTrinkets()
        HARNESS.reverseCallbacks = reversed
        openBag()
        closeBag()
        HARNESS.wear(BOTTOM, ORB)
        openBag()
        local got = hangsUnder(scan) == frame and box().boxShown and frame.shown
        closeBag()
        HARNESS.wear(BOTTOM, nil)
        openBag()
        local gone = hangsUnder(scan) == role and not box().boxShown and not frame.shown
        closeBag()
        HARNESS.reverseCallbacks = false
        check(format("B2 a first trinket got and the last one gone with the bags closed: in place a frame after they open, %s order",
            reversed and "the other" or "one"), got and gone, format("got %s, gone %s", tostring(got), tostring(gone)))
    end
end

local function dueChecks()
    freshTrinkets()
    openBag()
    tick()
    check("B3 hidden with no trinket", not box().boxShown and not box().box.frame.shown)
    HARNESS.bankTrinket = ORB
    tick()
    check("B3 and with only one in the bank", not box().boxShown and boxCounter("trinketsUnread") == 0, box().carriesOne)
    HARNESS.bankTrinket = nil
    HARNESS.carryTrinket(1, 3, ORB)
    tick()
    check("B3 there within a tick of the first", box().boxShown and box().box.frame.shown)
    HARNESS.playerInCombat = true
    HARNESS.carried = {}
    local calls = HARNESS.slotItemCalls
    HARNESS.advance(1)
    check("B3 in combat the bags are not read, and a box that was there stays", HARNESS.slotItemCalls == calls
        and box().boxShown, HARNESS.slotItemCalls - calls)
    HARNESS.playerInCombat = false
    tick()
    check("B3 after it, it goes", not box().boxShown)
    HARNESS.carryTrinket(0, 1, ORB)
    tick()
    local unread = boxCounter("listUnread")
    HARNESS.slotItemsRaise = true
    HARNESS.carried = {}
    HARNESS.advance(1)
    check("B3 a read that fails leaves what was last known, counted once", box().boxShown and boxCounter("listUnread") == unread + 1,
        boxCounter("listUnread") - unread)
    HARNESS.slotItemsRaise = false
    closeBag()
    check("B3 the bags closing hides it", not box().boxShown and not box().box.frame.shown)
end

-- What the top slot's row reads with this timer on its trinket, at this very moment: a click looks at once.
local function topTimer(cooldown, use)
    HARNESS.trinketFacts[ORB].cooldown = cooldown
    HARNESS.trinketFacts[ORB].use = use
    clickSlot(1)
    clickSlot(1)
    return slotRow(1).timer.text
end

local function left(seconds, length)
    length = length or 7200
    return { HARNESS.now + seconds - length, length, 1, false }
end

local function timerChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    openBag()
    check("B4 the trinket's icon, and an empty slot's own art", slotRow(1).icon.texture == 130000 + ORB
        and slotRow(2).icon.texture == 136518 and slotRow(2).timer.text == "Empty",
        format("%s, %s", tostring(slotRow(1).icon.texture), tostring(slotRow(2).icon.texture)))
    local cases = {
        { "an hour or more", left(3870), "1h 05m" }, { "an hour exactly", left(3600), "1h 00m" },
        { "a minute or more", left(298.5), "4:59" }, { "less", left(44.3), "45s" },
        { "299.2 seconds rounds up", left(299.2), "5:00" }, { "a whole number stays", left(300, 300), "5:00" },
        { "ready", { 0, 0, 1, false }, "Ready" }, { "the time up", left(-1), "Ready" },
        { "the global cooldown", { HARNESS.now - 0.5, 1.5, 1, true }, "Ready" },
        { "the count not started", { 0, 120, 0, false }, "In use" },
        { "not readable", HARNESS.SECRET, "?" },
    }
    for _, case in ipairs(cases) do
        local text = topTimer(case[2], "Speed")
        check(format("B4 %s: %s", case[1], case[3]), text == case[3], text)
    end
    topTimer(nil, "Speed")
    local green = slotRow(1).timer.textColor
    check("B4 \"Ready\" is green", green[2] > green[1] and green[2] > green[3])
    check("B4 nothing for a trinket with no Use", topTimer(nil, nil) == "", slotRow(1).timer.text)
    check("B4 but its timer when it has one", topTimer(left(44.3), nil) == "45s", slotRow(1).timer.text)

    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    openBag()
    local unread = boxCounter("cooldownsUnread")
    HARNESS.trinketFacts[ORB].cooldown = HARNESS.SECRET
    HARNESS.advance(2)
    check("B4 an unread timer is counted once however long it lasts, while the other slot's reads",
        slotRow(1).timer.text == "?" and slotRow(2).timer.text == "" and boxCounter("cooldownsUnread") == unread + 1,
        boxCounter("cooldownsUnread") - unread)
    HARNESS.trinketFacts[ORB].cooldown = nil
    tick()
    HARNESS.trinketFacts[ORB].cooldown = HARNESS.SECRET
    tick()
    check("B4 and again after it has read", boxCounter("cooldownsUnread") == unread + 2, boxCounter("cooldownsUnread") - unread)
    HARNESS.trinketFacts[CHARM].cooldown = HARNESS.SECRET
    HARNESS.advance(1)
    check("B4 each slot by a latch of its own", boxCounter("cooldownsUnread") == unread + 3, boxCounter("cooldownsUnread") - unread)
    local wornUnread = boxCounter("wornUnread")
    HARNESS.equippedIdSecret[BOTTOM] = true
    HARNESS.advance(1)
    check("B4 so is a worn trinket that does not read, and the last one read stands", boxCounter("wornUnread") == wornUnread + 1
        and box().worn[2].itemId == CHARM, boxCounter("wornUnread") - wornUnread)
    HARNESS.equippedIdSecret = {}
    closeBag()
end

local function scriptChecks()
    freshTrinkets()
    local wrong = {}
    for index, row in ipairs(box().box.rows) do
        if sizeOf(row.scripts) ~= 1 or not row.scripts.OnClick or row.template
                or table.concat(row.clicksRegistered or {}, ",") ~= "LeftButtonUp" then
            wrong[#wrong + 1] = "slot row " .. index
        end
    end
    for index, row in ipairs(box().list.rows) do
        if sizeOf(row.scripts) ~= 1 or row.scripts.OnClick ~= HARNESS.templateClick
                or row.template ~= "InsecureActionButtonTemplate" or row.attributes.type ~= "macro"
                or row.attributes.useOnKeyDown ~= false
                or table.concat(row.clicksRegistered or {}, ",") ~= "LeftButtonUp" then
            wrong[#wrong + 1] = "list row " .. index
        end
    end
    check("B5 a slot's row has an OnClick and no other script, a list row the template's and none of ours", #wrong == 0,
        table.concat(wrong, ", "))
    wrong = {}
    for _, root in ipairs({ box().box.frame, box().list.frame }) do
        if root.parent ~= UIParent or root.mouse or next(root.scripts) then
            wrong[#wrong + 1] = nameOf(root)
        end
        for _, frame in ipairs(HARNESS.descendantsOf(root)) do
            if frame.frameType ~= "Button" and (frame.mouse or next(frame.scripts)) then
                wrong[#wrong + 1] = nameOf(frame)
            end
        end
    end
    for index, row in ipairs(box().list.rows) do
        if row.parent ~= box().list.frame then
            wrong[#wrong + 1] = "list row " .. index
        end
    end
    check("B5 every parent chain reaches UIParent through ours", #wrong == 0, table.concat(wrong, ", "))
end

-- Tickers at the box's rhythm. Upkeep has the same one, so a check compares two counts.
local function boxTimers()
    local count = 0
    for _, timer in ipairs(HARNESS.timers) do
        if not timer.cancelled and timer.interval == ns.TRINKET_POLL_SECONDS then
            count = count + 1
        end
    end
    return count
end

local function listeningChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    check("B6 it follows the bags' two callbacks and no client event", ns.Dispatch.SubscriptionCount("trinketBox") == 2
        and ns.Dispatch.CallbackCount("trinketBox") == 2, ns.Dispatch.SubscriptionCount("trinketBox"))
    local idle = boxTimers()
    openBag()
    local during = boxTimers()
    closeBag()
    check("B6 one ticker, only while the bags are open", during == idle + 1 and boxTimers() == idle and not box().ticking,
        format("%d, %d, %d", idle, during, boxTimers()))
end

-- L: the list ------------------------------------------------------------------------------------------------------------------

local function clickChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    HARNESS.carryTrinket(0, 1, IDOL)
    openBag()
    clickSlot(1)
    local opened = listShown() and box().open.slot == TOP
    clickSlot(1)
    check("L1 a click opens the list for that slot, and again closes it", opened and not listShown())
    clickSlot(1)
    local where = box().list.frame.points[1]
    clickSlot(2)
    check("L1 the other slot switches it, where it stands", listShown() and box().open.slot == BOTTOM
        and #box().list.frame.points == 1 and box().list.frame.points[1] == where, box().open and box().open.slot)
    closeBag()
end

local function listedChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    HARNESS.trinketFacts[RELIC].usable = false
    HARNESS.bankTrinket = BADGE
    HARNESS.strayLocation = HARNESS.SECRET
    HARNESS.carryTrinket(2, 1, TOTEM)
    HARNESS.carryTrinket(0, 9, IDOL)
    HARNESS.carryTrinket(0, 4, RELIC)
    HARNESS.carryTrinket(0, 2, ORB)
    HARNESS.carryTrinket(1, 1, IDOL)
    HARNESS.carryTrinket(1, 7, CHARM)
    openBag()
    local unread = boxCounter("trinketsUnread")
    clickSlot(1)
    check("L2 in bag order: neither worn trinket nor a bag copy of one, none the game says cannot be used, and one row "
        .. "for two of a kind", listTitles() == "Idol of Testing, Totem of Testing", listTitles())
    check("L2 and no worn or bank item is taken for one in the bags", boxCounter("trinketsUnread") == unread
        and not box().latched.trinkets, boxCounter("trinketsUnread") - unread)
    HARNESS.wear(BOTTOM, nil)
    tick()
    check("L2 a slot emptied, its copy in the bags is one to pick", listTitles() == "Idol of Testing, Charm of Testing, Totem of Testing",
        listTitles())
    closeBag()
end

-- Clicks each row in turn, letting the swap land, and says which did not equip what it showed.
local function equipsWhatItShows(index, slot)
    local wrong = {}
    for rowIndex = 1, 3 do
        freshTrinkets()
        HARNESS.wear(TOP, ORB)
        HARNESS.wear(BOTTOM, CHARM)
        HARNESS.carryTrinket(0, 1, TOTEM)
        HARNESS.carryTrinket(0, 2, BADGE)
        HARNESS.carryTrinket(3, 5, IDOL)
        openBag()
        clickSlot(index)
        -- The bags change under it: the first row's trinket goes, another comes last.
        HARNESS.carryTrinket(0, 1, nil)
        HARNESS.carryTrinket(4, 2, RELIC)
        tick()
        local row = box().list.rows[rowIndex]
        local shows = row.title.text
        HARNESS.click(row)
        frames(3)
        local other = slot == TOP and BOTTOM or TOP
        local worn = HARNESS.trinketFacts[HARNESS.equipped[slot]].name
        if worn ~= shows or HARNESS.equipped[other] ~= (slot == TOP and CHARM or ORB) or #HARNESS.templateRuns ~= 1 then
            wrong[#wrong + 1] = format("row %d shows %s and equips %s", rowIndex, shows, worn)
        end
        closeBag()
    end
    return wrong
end

local function equipChecks()
    local wrong = equipsWhatItShows(1, TOP)
    check("L3 each row's click equips the trinket it shows, in the top slot", #wrong == 0, table.concat(wrong, "; "))
    wrong = equipsWhatItShows(2, BOTTOM)
    check("L3 and in the bottom one", #wrong == 0, table.concat(wrong, "; "))
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, TOTEM)
    openBag()
    clickSlot(1)
    HARNESS.click(box().list.rows[1])
    check("L3 by the game's own command, with two whole numbers", HARNESS.templateRuns[1] == "/equipslot 13 item:5004",
        tostring(HARNESS.templateRuns[1]))
    local writes = HARNESS.attributeWrites
    closeBag()
    openBag()
    clickSlot(1)
    HARNESS.advance(1)
    check("L3 an attribute is written only when it changes", HARNESS.attributeWrites <= writes + 1, HARNESS.attributeWrites - writes)
    closeBag()
end

local function landedChecks()
    local function open()
        freshTrinkets()
        HARNESS.wear(TOP, ORB)
        HARNESS.wear(BOTTOM, CHARM)
        HARNESS.carryTrinket(0, 1, IDOL)
        HARNESS.carryTrinket(0, 2, TOTEM)
        openBag()
        clickSlot(1)
    end
    open()
    HARNESS.swapDelay = 30
    local seen = boxCounter("swapsSeen")
    HARNESS.click(box().list.rows[1])
    frames(10)
    local waiting = listShown()
    frames(30)
    tick()
    check("L4 it closes when the swap lands", waiting and not listShown() and HARNESS.equipped[TOP] == IDOL
        and boxCounter("swapsSeen") == seen + 1, boxCounter("swapsSeen") - seen)
    open()
    HARNESS.swapRefused = true
    HARNESS.click(box().list.rows[1])
    HARNESS.advance(1)
    check("L4 it stays when the game refuses the swap", listShown() and HARNESS.equipped[TOP] == ORB)
    HARNESS.wear(BOTTOM, BADGE)
    tick()
    check("L4 and when the other slot changes", listShown() and listTitles() == "Idol of Testing, Totem of Testing", listTitles())
    HARNESS.equippedIdSecret[TOP] = true
    HARNESS.advance(1)
    check("L4 and while the worn trinket is withheld", listShown() and box().worn[1].itemId == ORB)
    HARNESS.equippedIdSecret = {}
    closeBag()
end

local function combatChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.wear(BOTTOM, CHARM)
    HARNESS.carryTrinket(0, 1, IDOL)
    HARNESS.carryTrinket(0, 2, TOTEM)
    HARNESS.carryTrinket(0, 3, BADGE)
    openBag()
    clickSlot(1)
    local rows = box().list.rows
    local before = listTitles()
    local points = {}
    for index = 1, 3 do
        points[index] = rows[index].points[1]
    end
    HARNESS.playerInCombat = true
    tick()
    check("L5 combat with it open: dimmed, with the note", listShown() and listTitles() == before
        and rows[1].alpha == ns.TRINKET_DIM_ALPHA and rows[3].alpha == ns.TRINKET_DIM_ALPHA
        and noteTexts() == "In combat: swap after the fight", noteTexts())
    check("L13 three rows and a note are 80 high", box().list.frame.height == 80, box().list.frame.height)
    local written = HARNESS.attributesWrittenInCombat
    HARNESS.carryTrinket(0, 1, RELIC)
    HARNESS.click(rows[1])
    HARNESS.advance(1)
    local same = true
    for index = 1, 3 do
        same = same and rows[index].points[1] == points[index]
    end
    check("L5 a click equips nothing", #HARNESS.templateRuns == 0 and HARNESS.equipped[TOP] == ORB)
    check("L5 a bag change is not drawn, no attribute is written, and the rows are where they were", listTitles() == before
        and HARNESS.attributesWrittenInCombat == written and same, listTitles())
    HARNESS.playerInCombat, HARNESS.slotItemsRaise = false, true
    tick()
    check("L5 a first read after it that fails: the rows stay, no longer dimmed, and the note goes", listTitles() == before
        and rows[1].alpha == 1 and noteTexts() == "", format("%s | %s", listTitles(), noteTexts()))
    HARNESS.slotItemsRaise = false
    tick()
    check("L5 after it, filled again", listTitles() == "Relic of Testing, Totem of Testing, Badge of Testing"
        and rows[1].alpha == 1 and noteTexts() == "", format("%s | %s", listTitles(), noteTexts()))

    HARNESS.playerInCombat = true
    clickSlot(2)
    check("L6 the other slot clicked in combat: the note alone, at once", listShown() and listRows() == ""
        and noteTexts() == "In combat: swap after the fight" and box().list.frame.height == 20,
        format("%s | %s", listRows(), noteTexts()))
    HARNESS.advance(1)
    HARNESS.playerInCombat, HARNESS.slotItemsRaise = false, true
    tick()
    check("L6 no row until the list is filled for that slot, even when the first read after the fight raises",
        listShown() and listRows() == "" and noteTexts() == "", format("%s | %s", listRows(), noteTexts()))
    HARNESS.slotItemsRaise = false
    tick()
    check("L6 then its rows, aimed at that slot", listTitles() == "Relic of Testing, Totem of Testing, Badge of Testing"
        and rows[1].attributes.macrotext == "/equipslot 14 item:5005", tostring(rows[1].attributes.macrotext))
    clickSlot(2)
    HARNESS.playerInCombat = true
    clickSlot(1)
    check("L6 opened in combat: the note alone", listShown() and listRows() == ""
        and noteTexts() == "In combat: swap after the fight", listRows())
    HARNESS.playerInCombat = false
    closeBag()

    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, IDOL)
    openBag()
    local unread = boxCounter("combatUnread")
    HARNESS.lockdownSecret = true
    clickSlot(1)
    HARNESS.advance(1)
    check("L11 combat that does not read counts as combat, counted once", listRows() == ""
        and noteTexts() == "In combat: swap after the fight" and boxCounter("combatUnread") == unread + 1,
        boxCounter("combatUnread") - unread)
    HARNESS.lockdownSecret = false
    closeBag()
end

local function noteChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    openBag()
    clickSlot(1)
    check("L7 none: the note for none", listRows() == "" and noteTexts() == "No other trinket in your bags", noteTexts())
    for index = 1, 13 do
        trinket(5100 + index, "Trinket " .. index)
        HARNESS.carryTrinket(0, index, 5100 + index)
    end
    tick()
    local shown = 0
    for _, row in ipairs(box().list.rows) do
        shown = shown + (row.shown and 1 or 0)
    end
    check("L7 13 trinkets: 12 rows and \"+1 more\"", shown == 12 and noteTexts() == "+1 more", format("%d, %s", shown, noteTexts()))
    closeBag()

    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    trinket(5201, "Evil |cffff0000Eye", { quality = 3 })
    trinket(5202, "Plain Stone")
    HARNESS.trinketFacts[5202].quality = nil
    trinket(5203, "")
    trinket(5204, HARNESS.SECRET)
    for index = 1, 4 do
        HARNESS.carryTrinket(0, index, 5200 + index)
    end
    openBag()
    local unread = boxCounter("trinketsUnread")
    clickSlot(1)
    HARNESS.advance(1)
    local rows = box().list.rows
    check("L8 a name with an escape code is neutralised, and an empty one is the item's number",
        listTitles() == "Evil ||cffff0000Eye, Plain Stone, item 5203", listTitles())
    check("L8 in its quality's colour, white for none", rows[1].title.textColor[3] == 0.87 and rows[2].title.textColor[1] == 1
        and rows[2].title.textColor[2] == 1 and rows[2].title.textColor[3] == 1, rows[1].title.textColor[3])
    check("L8 (one whose name does not read is left out, counted once)", boxCounter("trinketsUnread") == unread + 1,
        boxCounter("trinketsUnread") - unread)
    local open = listShown()
    closeBag()
    check("L9 the bags closing closes it", open and not listShown() and not box().list.frame.shown)
    openBag()
    tick()
    check("L9 and opening them again does not open it", box().boxShown and not listShown() and not box().list.frame.shown)

    clickSlot(1)
    local titles = listTitles()
    unread = boxCounter("listUnread")
    HARNESS.slotItemsRaise = true
    HARNESS.advance(1)
    check("L10 a list that does not read keeps its rows, counted once", listShown() and listTitles() == titles and titles ~= ""
        and boxCounter("listUnread") == unread + 1, listTitles())
    HARNESS.slotItemsRaise = false
    closeBag()
end

local function usableChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, IDOL)
    HARNESS.trinketFacts[IDOL].usable = HARNESS.SECRET
    openBag()
    clickSlot(1)
    check("L12 a withheld CanUseItem leaves nothing out", listTitles() == "Idol of Testing", listTitles())
    local canUse = C_PlayerInfo.CanUseItem
    C_PlayerInfo.CanUseItem = nil
    HARNESS.carryTrinket(0, 2, TOTEM)
    tick()
    C_PlayerInfo.CanUseItem = canUse
    check("L12 nor does a missing one", listTitles() == "Idol of Testing, Totem of Testing", listTitles())
    closeBag()

    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, IDOL)
    HARNESS.carryTrinket(0, 2, TOTEM)
    HARNESS.carryTrinket(0, 3, RELIC)
    HARNESS.trinketFacts[IDOL].cooldown = left(298.5)
    HARNESS.trinketFacts[RELIC].cooldown = HARNESS.SECRET
    openBag()
    HARNESS.trinketFacts[IDOL].cooldown = left(298.5)
    clickSlot(1)
    check("L13 a row's timer in the box's words", listRows() == "Idol of Testing=4:59, Totem of Testing=, Relic of Testing=?",
        listRows())
    closeBag()
end

-- K: commands ----------------------------------------------------------------------------------------------------------------

local function mailCommandChecks()
    freshMail()
    check("K1 shown by us", has(said("mail"), "on: PersonalAddon shows the button") and has(said("mail"), "counters: shows="), said("mail"))
    freshMail("keyboard")
    check("K1 shown already", has(said("mail"), "on: the button was shown already"), said("mail"))
    slash("off openAllMail")
    check("K1 off, shown", has(said("mail"), "off: the button is shown"), said("mail"))
    freshMail()
    slash("off openAllMail")
    check("K1 off, hidden", has(said("mail"), "off: the button is hidden"), said("mail"))
    HARNESS.openAllSecret = true
    check("K1 off, not readable", has(said("mail"), "off: the button cannot be read"), said("mail"))
    HARNESS.openAllSecret = false
    HARNESS.openMailbox()
    slash("on openAllMail")
    check("K1 waiting", has(said("mail"), "on: waiting for the mailbox to close"), said("mail"))
    HARNESS.inboxSecret = true
    HARNESS.closeMailbox()
    frames(2)
    check("K1 waiting on an inbox that does not read", has(said("mail"),
        "on: the inbox could not be read; it is tried again when the mailbox closes"), said("mail"))
    freshMail()
end

local function trinketCommandChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.trinketFacts[ORB].cooldown = left(298.5)
    HARNESS.trinketFacts[RELIC].usable = false
    trinket(5201, "Evil |cffff0000Eye")
    HARNESS.carryTrinket(0, 1, 5201)
    HARNESS.carryTrinket(0, 2, RELIC)
    HARNESS.carryTrinket(0, 3, 5999)
    HARNESS.trinketFacts[5999] = { name = "Unnamed", icon = 1 }
    local before = {}
    for _, name in ipairs(ns.TrinketBox.COUNTER_NAMES) do
        before[name] = boxCounter(name)
    end
    local chat = said("trinkets")
    check("K2 each slot, its timer and its Use", has(chat, "top slot: Orb of Testing (5001): 4:59 left, has a Use")
        and has(chat, "bottom slot: empty"), chat)
    check("K2 the bags' and the ones that cannot be used, by neutralised names", has(chat, "in the bags: 2 that can be swapped in")
        and has(chat, "Evil ||cffff0000Eye (5201): no cooldown running, no Use") and has(chat, "item 5999:")
        and has(chat, "you cannot use them: Relic of Testing (5005)") and has(chat, "counters: listsOpened="), chat)
    HARNESS.playerInCombat = true
    local calls = HARNESS.slotItemCalls
    chat = said("trinkets")
    check("K2 in combat, that the bags are not read", has(chat, "in the bags: not read in combat")
        and HARNESS.slotItemCalls == calls and has(chat, "Orb of Testing"), chat)
    HARNESS.playerInCombat = false
    HARNESS.trinketFacts[ORB].cooldown = HARNESS.SECRET
    HARNESS.slotItemsRaise, HARNESS.equippedIdSecret[BOTTOM], HARNESS.lockdownSecret = true, true, true
    said("trinkets")
    HARNESS.lockdownSecret = false
    chat = said("trinkets")
    check("K2 a timer and bags that do not read say so", has(chat, "its timer cannot be read")
        and has(chat, "in the bags: could not be read"), chat)
    HARNESS.slotItemsRaise, HARNESS.equippedIdSecret = false, {}
    local moved = {}
    for _, name in ipairs(ns.TrinketBox.COUNTER_NAMES) do
        if boxCounter(name) ~= before[name] then
            moved[#moved + 1] = name
        end
    end
    check("K2 no counter moves for it", #moved == 0, table.concat(moved, " "))
    slash("off trinketBox")
    chat = said("trinkets")
    check("K2 off, said, and the rest all the same", has(chat, "trinket box: off") and has(chat, "top slot: Orb of Testing")
        and has(chat, "in the bags: 2"), chat)
    slash("on trinketBox")
end

local function zonesSaid(itemId)
    local mark = #HARNESS.chat
    slash("craft " .. itemId)
    frames(40)
    return chatSince(mark):match("zones: ([^\n]*)") or chatSince(mark)
end

local function craftCommandChecks()
    freshPanel()
    HARNESS.closeProfessions()
    frames(2)
    HARNESS.itemNames[7500] = "Peacebloom"
    check("K3 a gathered item: the user's table, as today", zonesSaid(7500) == ns.REAGENT_ZONES["Peacebloom"], zonesSaid(7500))
    HARNESS.itemNames[SQUID] = FISH[SQUID]
    check("K3 a fish: every zone, its season and its site", zonesSaid(SQUID) == "Azshara, Tanaris, Feralas, The Hinterlands, "
        .. "Stranglethorn Vale, Eastern Plaguelands (September 23 to March 20); fished, from Wowhead", zonesSaid(SQUID))
    local areas = { [ELWYNN] = 9, [DUROTAR] = 8, [WESTFALL] = 7, [DARKSHORE] = 6, [BARRENS] = 5, [FELWOOD] = 4, [TANARIS] = 3 }
    local item = droppedBy({ creature(areas, { min = 3, max = 9 }), creature({ [ELWYNN] = 1 }, { min = 3, max = 9 }) })
    check("K3 a looted one, walked first: every zone and how many creatures", zonesSaid(item) == "Elwynn Forest, Durotar, "
        .. "Westfall, Darkshore, The Barrens, Felwood, Tanaris (level 3-9); dropped by 2 creatures", zonesSaid(item))
    local many, none = droppedByMany(301), droppedBy({})
    check("K3 one too many creatures drop", zonesSaid(many) == "many; dropped by 301 creatures", zonesSaid(many))
    check("K3 one nothing drops, in today's words", zonesSaid(none) == "none listed", zonesSaid(none))
    local long = droppedByMany(100)
    local mark = #HARNESS.chat
    slash("craft " .. long)
    frames(40)
    check("K3 reported once, after a walk of several frames", occurrences(chatSince(mark), "zones: ") == 1
        and has(chatSince(mark), "dropped by 100 creatures"), chatSince(mark))

    item = droppedBy({ creature({ [ELWYNN] = 1 }) })
    HARNESS.dropsRaise = true
    check("K3 QuestieDB not answering", zonesSaid(item) == "not read: QuestieDB did not answer", zonesSaid(item))
    HARNESS.dropsRaise = false
    local release = fillQueue(0)
    check("K3 the queue full", zonesSaid(item) == "not read: the work queue is full; try again", zonesSaid(item))
    release()
    slash("off craftPanel")
    check("K3 the panel off", zonesSaid(item) == "not read: the craft panel is off", zonesSaid(item))
    HARNESS.uncachedItems[item] = true
    check("K3 an item with no name, the panel off", zonesSaid(item) == "the name is not cached yet", zonesSaid(item))
    HARNESS.uncachedItems[SQUID] = true
    check("K3 but a fish by its number alone", has(zonesSaid(SQUID), "fished, from Wowhead"), zonesSaid(SQUID))
    slash("on craftPanel")
    check("K3 an item with no name, the panel on", zonesSaid(item) == "the name is not cached yet" and HARNESS.dropReads == 6,
        format("%s, %d", zonesSaid(item), HARNESS.dropReads))
    HARNESS.uncachedItems = {}
    local chat = said("craft")
    check("K3 /pa craft prints the zones' counters", has(chat, "zone counters: zoneWalks="), chat)
    chat = said("help")
    check("K4 the help lines", has(chat, "/pa mail ") and has(chat, "/pa trinkets "), "")
end

-- C: lifecycle ----------------------------------------------------------------------------------------------------------------

local function lifecycleChecks()
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    HARNESS.carryTrinket(0, 1, IDOL)
    local idle, builds, made = boxTimers(), box().builds, #HARNESS.createdFrames
    ContainerFrameCombinedBags:Show()
    frames(1)
    slash("off trinketBox")
    local queued = false
    for _, label in ipairs(ns.WorkQueue.Inspect().labels) do
        queued = queued or has(label, "trinketBox")
    end
    HARNESS.advance(1)
    check("C1 the trinket box off: its subscriptions, ticker and job are gone, and it is hidden",
        ns.Dispatch.SubscriptionCount("trinketBox") == 0 and boxTimers() == idle and not box().ticking and not queued
        and not box().box.frame.shown and not listShown(), format("%d timers, was %d", boxTimers(), idle))
    slash("on trinketBox")
    frames(2)
    check("C1 on again with the bags open: back, on the same frames", box().boxShown and box().builds == builds
        and #HARNESS.createdFrames == made, #HARNESS.createdFrames - made)
    clickSlot(1)
    slash("off trinketBox")
    check("C1 off with the list open closes it", not listShown() and not box().list.frame.shown)
    slash("on trinketBox")
    closeBag()

    freshMail()
    HARNESS.setControls("keyboard")
    slash("off openAllMail")
    check("C1 Open All Mail off: its subscriptions and job are gone", ns.Dispatch.SubscriptionCount("openAllMail") == 0
        and not mail().looking, ns.Dispatch.SubscriptionCount("openAllMail"))
    HARNESS.setControls("pad")
    frames(3)
    check("C1 and nothing runs after", not shownButton() and HARNESS.mail.showCalls == 1, HARNESS.mail.showCalls)
    slash("on openAllMail")
    check("C1 on again, shown", shownButton() and ns.Dispatch.SubscriptionCount("openAllMail") == 2,
        ns.Dispatch.SubscriptionCount("openAllMail"))

    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "raised looking at the trinkets"
    HARNESS.expectedFaults[#HARNESS.expectedFaults + 1] = "deliberate tick fault"
    freshTrinkets()
    HARNESS.wear(TOP, ORB)
    openBag()
    clickSlot(1)
    idle = boxTimers()
    local colour = ns.ItemQuality.Colour
    ns.ItemQuality.Colour = function() error("deliberate tick fault") end
    trinket(5301, "Fault")
    HARNESS.carryTrinket(0, 1, 5301)
    local contained = pcall(tick)
    ns.ItemQuality.Colour = colour
    HARNESS.advance(1)
    check("C2 an error in a tick faults the box and leaves no ticker", contained and featureState("trinketBox") == STATE.FAULTED
        and boxTimers() == idle - 1 and not box().ticking and not box().box.frame.shown, featureState("trinketBox"))
    freshTrinkets()
end

-- The sessions ------------------------------------------------------------------------------------------------------------------

-- Each group under pcall, so a breakage that raises in one still leaves the others their checks.
local function group(name, body)
    local ok, err = pcall(body)
    if not ok then
        failures[#failures + 1] = format("%s: the group raised -- %s", name, tostring(err))
    end
end

check("V1 the version is Phase 29's", ns.VERSION == "1.19.0-phase29", ns.VERSION)

if SESSION == "phase29-noapi" then
    check("R5 without IsDataSourceChanging the recipe index is Unavailable, and says so once",
        featureState("recipeIndex") == STATE.UNAVAILABLE
        and occurrences(chatSince(0), "the recipe index is off: this client has no C_TradeSkillUI.IsDataSourceChanging") == 1,
        featureState("recipeIndex"))
    check("O9 without the button, Open All Mail is Unavailable, and says so once", featureState("openAllMail") == STATE.UNAVAILABLE
        and occurrences(chatSince(0), "Open All Mail is off: this client's mailbox has no Open All button") == 1,
        featureState("openAllMail"))
    check("K1 unavailable, with the reason", has(said("mail"), "unavailable: this client's mailbox has no Open All button"),
        said("mail"))
    check("B1 without GetInventoryItemsForSlot the trinket box is Unavailable, said once, and makes nothing",
        featureState("trinketBox") == STATE.UNAVAILABLE and _G.PersonalAddonTrinketBox == nil
        and occurrences(chatSince(0), "the trinket box is off: this client has no GetInventoryItemsForSlot") == 1,
        featureState("trinketBox"))
    local chat = said("trinkets")
    check("K2 unavailable, with the reason and nothing more", has(chat, "trinket box: unavailable: this client has no "
        .. "GetInventoryItemsForSlot") and not has(chat, "\n"), chat)
    ContainerFrameCombinedBags:Show()
    HARNESS.advance(1.1)
    check("B2 the scan box hangs under the role switch all the same",
        hangsUnder(ns.AuctionScan.Inspect().boxFrame) == ns.EquippedSkills.Inspect().roleBox.frame)
    -- The function back, and Blizzard's button template gone.
    GetInventoryItemsForSlot, HARNESS.templateAbsent = HARNESS.itemsForSlot, true
    slash("off trinketBox")
    slash("on trinketBox")
    local reason = select(2, ns.Registry.State("trinketBox"))
    check("B1 without InsecureActionButtonTemplate it is Unavailable too", featureState("trinketBox") == STATE.UNAVAILABLE
        and reason == "this client has no InsecureActionButtonTemplate", tostring(reason))
    HARNESS.templateAbsent = false
    local made = #HARNESS.createdFrames
    slash("off trinketBox")
    slash("on trinketBox")
    check("B1 and does not make its frames again before /reload", featureState("trinketBox") == STATE.UNAVAILABLE
        and #HARNESS.createdFrames == made, #HARNESS.createdFrames - made)
elseif SESSION == "phase29-noquestie" then
    group("D15", function()
        HARNESS.itemNames[7500], HARNESS.itemNames[FISH_TWO] = "Peacebloom", FISH[FISH_TWO]
        local item, other = droppedBy({ 1 }), droppedBy({ 2 })
        setPrices({ [PRODUCT] = { 100, 3, 3 } })
        HARNESS.openProfessions()
        show(recipeOf(7500, FISH_TWO, item, other))
        check("D15 without QuestieDB: found and fished lines stand, and no looted one", has(hover(7500), "Found in: ")
            and has(hover(FISH_TWO), "Fished in: ") and hover(item) == nil, tostring(hover(item)))
        check("D15 the rest are not tried", sourceCounter("walksUnavailable") == 1, sourceCounter("walksUnavailable"))
        local chat = said("quests")
        check("D15 the craft panel is listed among those waiting for it", chat:find("off for want of it: [^\n]*craftPanel") ~= nil,
            chat)
        show(recipeOf(item))
        check("D15 whose notice prints once", occurrences(chatSince(0), "QuestieDB is not loaded.") == 1,
            occurrences(chatSince(0), "QuestieDB is not loaded."))
        check("K3 /pa craft says it was not read, and why", zonesSaid(item) == "not read: QuestieDB is ProviderMissing",
            zonesSaid(item))
    end)
else
    check("V1 the features enable", featureState("trinketBox") == STATE.ENABLED and featureState("openAllMail") == STATE.ENABLED
        and featureState("recipeIndex") == STATE.ENABLED)
    group("O login", loginMailChecks)
    group("N", fishChecks)
    group("D rank", rankChecks)
    group("D faction", factionChecks)
    group("D cap", capChecks)
    group("D wings", wingChecks)
    group("D levels", levelChecks)
    group("D walk", walkChecks)
    group("D refused", refusedChecks)
    group("D bounds", boundChecks)
    group("D names", lateNameChecks)
    group("P lines", lineChecks)
    group("P switch", switchChecks)
    group("P stop", stopChecks)
    group("P hook", hookChecks)
    group("P poll", pollChecks)
    group("R", passChecks)
    group("O take", takeChecks)
    group("O visit", visitChecks)
    group("O controls", controlsChecks)
    group("O refused", refusedEventChecks)
    group("O left", leftChecks)
    group("B made", madeChecks)
    group("B place", placeChecks)
    group("B due", dueChecks)
    group("B timers", timerChecks)
    group("B scripts", scriptChecks)
    group("B listening", listeningChecks)
    group("L clicks", clickChecks)
    group("L listed", listedChecks)
    group("L equips", equipChecks)
    group("L landed", landedChecks)
    group("L combat", combatChecks)
    group("L notes", noteChecks)
    group("L usable", usableChecks)
    group("K mail", mailCommandChecks)
    group("K trinkets", trinketCommandChecks)
    group("K craft", craftCommandChecks)
    group("C", lifecycleChecks)
    check("X1 nothing of ours equips, picks up, uses, runs a macro, takes mail, compiles a string or requests item data",
        HARNESS.forbidden == forbiddenBefore, table.concat(HARNESS.forbiddenNames, " ", forbiddenBefore + 1))
    check("X1 and none of the button's scripts runs inside our call", HARNESS.buttonScriptsInOurCall == 0,
        HARNESS.buttonScriptsInOurCall)
    check("V1 and nothing faulted them", featureState("trinketBox") == STATE.ENABLED and featureState("openAllMail") == STATE.ENABLED
        and featureState("craftPanel") == STATE.ENABLED and featureState("recipeIndex") == STATE.ENABLED)
end

-- Report ------------------------------------------------------------------------------------------------------------------------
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
