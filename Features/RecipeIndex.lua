-- Features/RecipeIndex.lua
-- Reads each character's profession window into the account-wide recipe store, learned
-- and unlearned recipes alike, and keeps the reagent index current
-- (Architecture/20261205-Phase23.md section 5).
--
-- THE EVENT QUEUES; THE PASS READS. TRADE_SKILL_LIST_UPDATE is a UniqueEvent (premise
-- 125), so it never arrives inside a call; its handler still only queues a pass in the
-- addon's WorkQueue (README rule 5). TRADE_SKILL_SHOW and TRADE_SKILL_CLOSE are
-- synchronous and not subscribed.
--
-- A GUARD MUST READ PLAINLY. The window must read plainly ready, and plainly not linked,
-- not a guild's and not an NPC's. Withheld is not false (rule 10), so a guard that
-- cannot be read skips the pass (audit finding 1).
--
-- THE LIST MAY STILL BE THE LAST PROFESSION'S. An update can come with the new profession's
-- name and the old one's recipes, which once filed 263 Enchanting recipes under Tailoring. So
-- the client must read plainly not rebuilding its list, as Blizzard's window asks it, and the
-- update that follows the rebuild brings the next pass (Architecture/20261225-Phase29.md
-- section 7; premise TRADE-SKILL-LIST-YIELDS).
--
-- ONE PASS AND ONE REBUILD AT A TIME. An update during a pass sets passWanted, and the
-- pass queues one more when it ends, by Done or by Abandon (audit finding 9d). A rebuild
-- requested during a rebuild sets rebuildWanted; a stale rebuild queues exactly one more.
--
-- GetAllRecipeIDs has no documentation entry and no Blizzard caller in the export, so the
-- patch check cannot watch it: enable checks it, and each pass reads it through ClientRead.
-- IsDataSourceChanging has no entry either, but Blizzard's window calls it.
--
-- THE COLOUR CHECK. Core/RecipeColours.lua's points are a copy of the client's data. So each
-- pass compares the colour they give a learned recipe with the one the client shows, and counts
-- what it finds (Architecture/20261206-Patch05.md section 5). Nothing else depends on it.
--
-- THE HIGHEST SKILL is a constant, on the user's word: the client gives only a character's present
-- maximum. So each commit looks for a maximum past it, and counts what it finds
-- (Architecture/20261231-Patch08.md section 3.4). Nothing else depends on that either.

local ADDON_NAME, ns = ...

local FEATURE_ID = "recipeIndex"

local format, type, tostring, pairs, min = string.format, type, tostring, pairs, math.min
local concat = table.concat

local ClientRead = ns.ClientRead
local PLAIN = ClientRead.PLAIN
local STEP = ns.WorkQueue.STEP
local COMMIT = ns.RecipeStore.COMMIT
local RecipeColours = ns.RecipeColours

local SKIP = {
    NOT_READY = "NotReady",
    LINKED = "Linked",
    GUILD = "Guild",
    NPC = "NpcCrafting",
    SOURCE_CHANGING = "SourceChanging",
    PROFESSION = "ProfessionUnreadable",
    IDENTITY = "IdentityWithheld",
    WINDOW = "WindowChanged",
    CHARACTERS_FULL = "CharactersFull",
    RECIPES_FULL = "RecipesFull",
    API = "ApiMissing",
}

local REQUIRED_API = {
    "GetAllRecipeIDs", "GetRecipeInfo", "GetRecipeSchematic", "GetBaseProfessionInfo",
    "IsTradeSkillReady", "IsTradeSkillLinked", "IsTradeSkillGuild", "IsNPCCrafting",
    "IsDataSourceChanging",
}

-- A recipe that is not a craft: skipped only on a plain true.
local NOT_A_CRAFT = { "isDummyRecipe", "isGatheringRecipe", "isSalvageRecipe", "isRecraft" }

local COUNTER_NAMES = {
    "passes", "passesCommitted",
    "skippedNotReady", "skippedLinked", "skippedGuild", "skippedNpcCrafting", "skippedSourceChanging",
    "skippedProfessionUnreadable", "skippedIdentityWithheld", "skippedWindowChanged",
    "skippedCharactersFull", "skippedRecipesFull", "skippedApiMissing",
    "recipesRead", "recipesSkipped", "recipesUnreadable", "schematicsRead", "schematicsUnreadable",
    "reagentSlotsSkipped", "rebuilds", "rebuildsStale", "apiMissing",
    "coloursAgree", "coloursDiffer", "coloursUnknown", "maximumPastHighest",
}

-- Enum.TradeskillRelativeDifficulty's names for a recipe's colour.
local COLOUR_BY_NAME = {
    Optimal = RecipeColours.COLOUR.ORANGE, Medium = RecipeColours.COLOUR.YELLOW,
    Easy = RecipeColours.COLOUR.GREEN, Trivial = RecipeColours.COLOUR.GREY,
}

-- Whether this UI load has noted a colour that differs: once, however often the index restarts.
local colourNoted = false
-- And whether it has noted a maximum past the highest skill, once in the same way.
local maximumNoted = false

local state = {
    enabled = false,
    -- Bumped on enable and disable: a step, pass or rebuild from before does nothing.
    generation = 0,
    passJob = nil,
    passWanted = false,
    rebuildJob = nil,
    rebuildWanted = false,
    build = "unknown",
    basicReagentType = nil,
    -- The colour each of the client's values stands for; empty when its names cannot be read.
    colourByValue = {},
    counters = {},
    lastPass = nil,
}

local function bump(name, amount)
    ns.Diagnostics.Bump(state.counters, name, amount)
end

-- Client reads ---------------------------------------------------------------------------

local function tradeSkillFunction(name)
    local api = _G.C_TradeSkillUI
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

local function readTrue(name)
    local kind, value = ClientRead.Call(tradeSkillFunction(name), "boolean")
    return kind == PLAIN and value == true
end

local function readFalse(name)
    local kind, value = ClientRead.Call(tradeSkillFunction(name), "boolean")
    return kind == PLAIN and value == false
end

-- The open profession: its record and id, or nil unless every field reads plainly and the
-- id and maximum are above 0 (audit finding 9b).
local function readBaseProfession(now)
    local kind, info = ClientRead.Call(tradeSkillFunction("GetBaseProfessionInfo"), "table")
    if kind ~= PLAIN then
        return nil
    end
    local idKind, professionId = ClientRead.Field(info, "professionID", "number")
    local nameKind, name = ClientRead.Field(info, "professionName", "string")
    local skillKind, skillLevel = ClientRead.Field(info, "skillLevel", "number")
    local maxKind, maxSkillLevel = ClientRead.Field(info, "maxSkillLevel", "number")
    if idKind ~= PLAIN or nameKind ~= PLAIN or skillKind ~= PLAIN or maxKind ~= PLAIN then
        return nil
    end
    if professionId <= 0 or maxSkillLevel <= 0 or skillLevel < 0 then
        return nil
    end
    return { name = name, skillLevel = skillLevel, maxSkillLevel = maxSkillLevel, readAt = now }, professionId
end

-- Our own list of the plain recipe ids, or nil. Walks by index until the first entry
-- that is not a plain number, so no length is taken of a client table.
local function readRecipeIds()
    local kind, ids = ClientRead.Call(tradeSkillFunction("GetAllRecipeIDs"), "table")
    if kind ~= PLAIN then
        return nil
    end
    local list = {}
    local index = 1
    while true do
        local idKind, recipeId = ClientRead.Field(ids, index, "number")
        if idKind ~= PLAIN then
            break
        end
        list[#list + 1] = recipeId
        index = index + 1
    end
    return list
end

-- The character's name as the game shows it, first name and surname: Core/UnitIdentity.lua's
-- FullNameFor since quest sharing reads party members' the same way (Architecture/20261225-
-- Phase28.md section 7.2). Characters can share the first (Phase 26 D18).
--
-- Any read may come back other than Plain, and the store then keeps what it had (audit finding 9a).
-- That includes the client's "Unknown", which it answers before a unit's data has loaded.
--
-- No realm is read: on Forever GetRealmName answers "", and the surname already tells characters
-- apart (Architecture/20261223-Patch06.md D1).
local function readIdentity()
    local nameKind, name = ns.UnitIdentity.FullNameFor("player")
    return { nameKind = nameKind, name = name }
end

-- The required basic reagents of a schematic. A slot with no plain item (a currency, or
-- an empty list) is skipped and counted (audit finding 9c).
local function readReagents(slots)
    local reagents = {}
    local index = 1
    while true do
        local slotKind, slot = ClientRead.Field(slots, index, "table")
        if slotKind ~= PLAIN then
            break
        end
        local requiredKind, required = ClientRead.Field(slot, "required", "boolean")
        local typeKind, reagentType = ClientRead.Field(slot, "reagentType", "number")
        if requiredKind == PLAIN and required == true and typeKind == PLAIN
                and reagentType == state.basicReagentType then
            local quantityKind, quantity = ClientRead.Field(slot, "quantityRequired", "number")
            local listKind, list = ClientRead.Field(slot, "reagents", "table")
            local firstKind, first = nil, nil
            if listKind == PLAIN then
                firstKind, first = ClientRead.Field(list, 1, "table")
            end
            local itemKind, itemId = nil, nil
            if firstKind == PLAIN then
                itemKind, itemId = ClientRead.Field(first, "itemID", "number")
            end
            if itemKind == PLAIN and itemId > 0 and quantityKind == PLAIN and quantity > 0 then
                reagents[#reagents + 1] = { itemId = itemId, quantity = quantity }
            else
                bump("reagentSlotsSkipped")
            end
        end
        index = index + 1
    end
    return reagents
end

local function readSchematic(recipeId)
    local kind, schematic = ClientRead.Call(tradeSkillFunction("GetRecipeSchematic"), "table", recipeId, false)
    if kind ~= PLAIN then
        bump("schematicsUnreadable")
        return nil
    end
    local outputKind, outputItemId = ClientRead.Field(schematic, "outputItemID", "number")
    local minKind, quantityMin = ClientRead.Field(schematic, "quantityMin", "number")
    local maxKind, quantityMax = ClientRead.Field(schematic, "quantityMax", "number")
    local slotsKind, slots = ClientRead.Field(schematic, "reagentSlotSchematics", "table")
    bump("schematicsRead")
    return {
        outputItemId = (outputKind == PLAIN and outputItemId > 0) and outputItemId or nil,
        quantityMin = minKind == PLAIN and quantityMin or 1,
        quantityMax = maxKind == PLAIN and quantityMax or 1,
        reagents = slotsKind == PLAIN and readReagents(slots) or {},
    }
end

-- One listed recipe as a RecipeUpdate, or nil and why: "skipped" for a recipe that is not
-- a craft, "unreadable" for one whose info does not read plainly.
local function readRecipe(recipeId)
    local kind, info = ClientRead.Call(tradeSkillFunction("GetRecipeInfo"), "table", recipeId)
    if kind ~= PLAIN then
        return nil, "unreadable"
    end
    for index = 1, #NOT_A_CRAFT do
        local flagKind, flag = ClientRead.Field(info, NOT_A_CRAFT[index], "boolean")
        if flagKind == PLAIN and flag == true then
            return nil, "skipped"
        end
    end
    local learnedKind, learned = ClientRead.Field(info, "learned", "boolean")
    local nameKind, name = ClientRead.Field(info, "name", "string")
    if learnedKind ~= PLAIN or nameKind ~= PLAIN then
        return nil, "unreadable"
    end
    local trivialKind, trivial = ClientRead.Field(info, "maxTrivialLevel", "number")
    local shownKind, shown = ClientRead.Field(info, "relativeDifficulty", "number")
    local update = {
        recipeId = recipeId,
        name = name,
        learned = learned,
        maxTrivialLevel = (trivialKind == PLAIN and trivial > 0) and trivial or nil,
        -- For the colour check; the store does not keep it.
        colour = shownKind == PLAIN and state.colourByValue[shown] or nil,
    }
    if ns.RecipeStore.NeedsSchematic(recipeId, state.build) then
        update.schematic = readSchematic(recipeId)
    end
    return update
end

-- The colour check -------------------------------------------------------------------------

local function readColours()
    local names, byValue = _G.Enum and _G.Enum.TradeskillRelativeDifficulty, {}
    for name, colour in pairs(COLOUR_BY_NAME) do
        local kind, value = ClientRead.Field(names, name, "number")
        if kind ~= PLAIN then
            return {}
        end
        byValue[value] = colour
    end
    return byValue
end

-- Compares the colour the client shows a learned recipe in with the one its points give.
-- pre:  skillLevel was read in this step, so the two are of one moment
local function checkColour(update, skillLevel)
    local grey = update.maxTrivialLevel
    local kind, yellow, green = RecipeColours.Points(update.recipeId, grey)
    if not update.colour or kind ~= RecipeColours.KNOWN then
        bump("coloursUnknown")
        return
    end
    local expected = RecipeColours.ColourAt(yellow, green, grey, skillLevel)
    if update.colour == expected then
        bump("coloursAgree")
        return
    end
    bump("coloursDiffer")
    if not colourNoted then
        colourNoted = true
        ns.Diagnostics.NoteFault(FEATURE_ID, format(
            "recipe %d at skill %d: the client shows %s, its points (yellow %d, green %d, grey %d) give %s",
            update.recipeId, skillLevel, update.colour, yellow, green, grey, expected))
    end
end

-- Passes ----------------------------------------------------------------------------------

local startPass

-- The one way a pass ends: it counts the skip or commit and honours passWanted. A pass
-- from before a disable or enable changes nothing.
local function endPass(pass, outcome, reason)
    if pass.generation ~= state.generation then
        return outcome, reason
    end
    state.passJob = nil
    if outcome == STEP.ABANDON then
        bump("skipped" .. tostring(reason))
    end
    state.lastPass = { outcome = outcome, reason = reason, at = time(), professionId = pass.professionId }
    if state.passWanted then
        state.passWanted = false
        startPass()
    end
    return outcome, reason
end

local function beginPass(pass)
    if not readTrue("IsTradeSkillReady") then
        return endPass(pass, STEP.ABANDON, SKIP.NOT_READY)
    end
    if not readFalse("IsTradeSkillLinked") then
        return endPass(pass, STEP.ABANDON, SKIP.LINKED)
    end
    if not readFalse("IsTradeSkillGuild") then
        return endPass(pass, STEP.ABANDON, SKIP.GUILD)
    end
    if not readFalse("IsNPCCrafting") then
        return endPass(pass, STEP.ABANDON, SKIP.NPC)
    end
    if not readFalse("IsDataSourceChanging") then
        return endPass(pass, STEP.ABANDON, SKIP.SOURCE_CHANGING)
    end
    local now = time()
    local profession, professionId = readBaseProfession(now)
    if not profession then
        return endPass(pass, STEP.ABANDON, SKIP.PROFESSION)
    end
    local keyKind, characterKey = ClientRead.Call(_G.UnitGUID, "string", "player")
    if keyKind ~= PLAIN then
        return endPass(pass, STEP.ABANDON, SKIP.IDENTITY)
    end
    if not ns.RecipeStore.CanHold(characterKey) then
        ns.Log.Once("recipeindex:charactersfull", format(
            "the recipe index holds %d characters already; /pa recipes forget makes room",
            ns.RECIPE_CHARACTER_CAPACITY))
        return endPass(pass, STEP.ABANDON, SKIP.CHARACTERS_FULL)
    end
    local recipeIds = readRecipeIds()
    if not recipeIds then
        return endPass(pass, STEP.ABANDON, SKIP.API)
    end
    pass.characterKey = characterKey
    pass.identity = readIdentity()
    pass.professionId = professionId
    pass.profession = profession
    pass.recipeIds = recipeIds
    pass.nextIndex = 1
    pass.updates = {}
    pass.stage = "read"
    return STEP.CONTINUE
end

local function readStep(pass)
    if not readTrue("IsTradeSkillReady") then
        return endPass(pass, STEP.ABANDON, SKIP.WINDOW)
    end
    -- Again in every step: a change can begin while the pass reads.
    if not readFalse("IsDataSourceChanging") then
        return endPass(pass, STEP.ABANDON, SKIP.SOURCE_CHANGING)
    end
    local profession, professionId = readBaseProfession(time())
    if not profession or professionId ~= pass.professionId then
        return endPass(pass, STEP.ABANDON, SKIP.WINDOW)
    end
    pass.profession = profession
    local last = min(pass.nextIndex + ns.RECIPES_PER_FRAME - 1, #pass.recipeIds)
    for index = pass.nextIndex, last do
        local update, why = readRecipe(pass.recipeIds[index])
        if update then
            pass.updates[#pass.updates + 1] = update
            bump("recipesRead")
            if update.learned then
                checkColour(update, profession.skillLevel)
            end
        elseif why == "skipped" then
            bump("recipesSkipped")
        else
            bump("recipesUnreadable")
        end
    end
    pass.nextIndex = last + 1
    if pass.nextIndex > #pass.recipeIds then
        pass.stage = "commit"
    end
    return STEP.CONTINUE
end

local requestRebuild

-- Whether the game has a rank that PROFESSION_HIGHEST_SKILL does not know of.
-- pre:  the store has just committed profession
local function checkMaximum(profession)
    local maximum, highest = profession.maxSkillLevel, ns.PROFESSION_HIGHEST_SKILL
    if maximum <= highest then
        return
    end
    bump("maximumPastHighest")
    if not maximumNoted then
        maximumNoted = true
        ns.Diagnostics.NoteFault(FEATURE_ID, format(
            "a profession's maximum is %d, past the %d taken for the highest (PROFESSION_HIGHEST_SKILL)",
            maximum, highest))
    end
end

local function commitPass(pass)
    local outcome = ns.RecipeStore.CommitProfession(pass.characterKey, pass.identity, pass.professionId,
        pass.profession, pass.updates, state.build)
    if outcome == COMMIT.COMMITTED then
        bump("passesCommitted")
        checkMaximum(pass.profession)
        requestRebuild()
        return endPass(pass, STEP.DONE)
    end
    if outcome == COMMIT.RECIPES_FULL then
        ns.Log.Once("recipeindex:recipesfull", format(
            "the recipe index is full (%d recipes); /pa recipes forget or clear makes room", ns.RECIPE_CAPACITY))
        return endPass(pass, STEP.ABANDON, SKIP.RECIPES_FULL)
    end
    return endPass(pass, STEP.ABANDON, SKIP.CHARACTERS_FULL)
end

local function passStep(pass)
    if pass.generation ~= state.generation or not state.enabled then
        return STEP.ABANDON, "Stale"
    end
    if pass.stage == "begin" then
        return beginPass(pass)
    elseif pass.stage == "read" then
        return readStep(pass)
    end
    return commitPass(pass)
end

startPass = function()
    if not state.enabled then
        return
    end
    local pass = { generation = state.generation, stage = "begin" }
    local job = ns.WorkQueue.Start(FEATURE_ID, "recipe pass", function()
        return passStep(pass)
    end)
    if job then
        state.passJob = job
        bump("passes")
    end
end

-- TRADE_SKILL_LIST_UPDATE: queues; reads nothing.
local function onListUpdate()
    if not state.enabled then
        return
    end
    if ns.WorkQueue.IsLive(state.passJob) then
        state.passWanted = true
        return
    end
    startPass()
end

-- The reagent index ------------------------------------------------------------------------

local function endRebuild(stale, outcome, reason)
    state.rebuildJob = nil
    local again = stale or state.rebuildWanted
    state.rebuildWanted = false
    if again then
        requestRebuild()
    end
    return outcome, reason
end

requestRebuild = function()
    if not state.enabled then
        return
    end
    if ns.WorkQueue.IsLive(state.rebuildJob) then
        state.rebuildWanted = true
        return
    end
    local generation = state.generation
    local build = ns.RecipeStore.NewIndexBuild()
    state.rebuildJob = ns.WorkQueue.Start(FEATURE_ID, "reagent index", function()
        if generation ~= state.generation or not state.enabled then
            return STEP.ABANDON, "Stale"
        end
        local step = ns.RecipeStore.IndexBuildStep(build, ns.REAGENT_INDEX_RECIPES_PER_FRAME)
        if step == ns.RecipeStore.INDEX_STEP.CONTINUE then
            return STEP.CONTINUE
        end
        if step == ns.RecipeStore.INDEX_STEP.DONE and ns.RecipeStore.InstallIndex(build) then
            bump("rebuilds")
            return endRebuild(false, STEP.DONE)
        end
        bump("rebuildsStale")
        return endRebuild(true, STEP.ABANDON, "StoreChanged")
    end)
end

-- Lifecycle --------------------------------------------------------------------------------

local function enable()
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    for index = 1, #REQUIRED_API do
        if not ClientRead.Available(tradeSkillFunction(REQUIRED_API[index])) then
            bump("apiMissing")
            local reason = format("this client has no C_TradeSkillUI.%s, so no recipe can be read", REQUIRED_API[index])
            ns.Log.Once("recipeindex:api", "the recipe index is off: " .. reason)
            return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
        end
    end
    local enumKind, basic = ClientRead.Field(_G.Enum and _G.Enum.CraftingReagentType, "Basic", "number")
    if enumKind ~= PLAIN then
        local reason = "this client has no Enum.CraftingReagentType.Basic, so no reagent can be told apart"
        ns.Log.Once("recipeindex:enum", "the recipe index is off: " .. reason)
        return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
    end
    local timer = _G.C_Timer
    if not (type(timer) == "table" and ClientRead.Available(timer.After)) then
        return nil, "this client has no C_Timer.After, so the recipe index cannot read outside Blizzard's call"
    end
    state.basicReagentType = basic
    state.colourByValue = readColours()
    local buildKind, build = ClientRead.CallNth(_G.GetBuildInfo, 2, "string")
    state.build = buildKind == PLAIN and build or "unknown"
    local token = ns.Dispatch.Subscribe(FEATURE_ID, "TRADE_SKILL_LIST_UPDATE", onListUpdate)
    if not token then
        return nil, "this client does not deliver TRADE_SKILL_LIST_UPDATE"
    end
    state.enabled = true
    state.generation = state.generation + 1
    state.passJob, state.passWanted = nil, false
    state.rebuildJob, state.rebuildWanted = nil, false
    requestRebuild()
    return true
end

-- Registry cancels this feature's jobs and subscriptions after this returns.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    state.passJob, state.passWanted = nil, false
    state.rebuildJob, state.rebuildWanted = nil, false
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    internal = true,
    label = "Recipe index",
    description = "Records each character's professions and recipes from its profession windows, for the item tooltip lines.",
    settings = {},
}, {
    enable = enable,
    disable = disable,
})

ns.RecipeIndex = {
    COUNTER_NAMES = COUNTER_NAMES,

    -- After a forget or a clear (section 5.3). Does nothing unless enabled; an enable
    -- rebuilds anyway.
    RequestRebuild = function()
        if state.enabled then
            requestRebuild()
        end
    end,

    Inspect = function()
        return {
            enabled = state.enabled,
            build = state.build,
            passRunning = ns.WorkQueue.IsLive(state.passJob),
            passWanted = state.passWanted,
            rebuildRunning = ns.WorkQueue.IsLive(state.rebuildJob),
            rebuildWanted = state.rebuildWanted,
            lastPass = state.lastPass,
            counters = state.counters,
        }
    end,

    CounterLine = function(counters)
        local parts = {}
        for index, name in ipairs(COUNTER_NAMES) do
            parts[index] = format("%s=%d", name, (counters or {})[name] or 0)
        end
        return concat(parts, " ")
    end,
}
