-- Core/RecipeStore.lua
-- Every character's professions and recipes, learned and unlearned, kept account-wide in
-- PersonalAddonRecipes (Architecture/20261205-Phase23.md sections 5.3 and 5.4), and the
-- reagent index the item tooltip reads.
--
-- Recipes are stored once by id. Each character keeps, per profession, its skill, the
-- recipes its window listed and the ones it has learned. The file lives only in this
-- machine's WTF folder; no character name reaches Architecture/ or the README.
--
-- The file is user-editable, so nothing in it is taken on faith (Phase 9 section 3.5):
-- Bind checks the top level, and each record is checked when it is read. A first load,
-- with no saved table, binds an empty store silently (audit finding 10).
--
-- THE REAGENT INDEX is derived and in memory. A rebuild runs in steps that the recipe
-- index feature queues (this module owns no feature, so it queues nothing), and it is
-- swapped in whole. A rebuild that sees the store's generation move goes stale, so the
-- index never mixes two states. A forget or a clear drops the index at once: an empty
-- answer is never a stale one. ReagentUse is on the tooltip path and is one lookup.

local ADDON_NAME, ns = ...

local RecipeStore = {}
ns.RecipeStore = RecipeStore

local type, pairs, next, tostring, tonumber, format = type, pairs, next, tostring, tonumber, string.format
local lower, sort, concat, floor = string.lower, table.sort, table.concat, math.floor

local SAVED_VARIABLE = "PersonalAddonRecipes"
local COUNTER_OWNER = "recipeStore"

local BIND = { FRESH = "Fresh", KEPT = "Kept", RESET = "Reset" }
local COMMIT = { COMMITTED = "Committed", CHARACTERS_FULL = "CharactersFull", RECIPES_FULL = "RecipesFull" }
local FORGET = { FORGOT = "Forgot", NO_MATCH = "NoMatch", AMBIGUOUS = "Ambiguous" }
local INDEX_STEP = { CONTINUE = "Continue", DONE = "Done", STALE = "Stale" }
local ROOM = { OPEN = "Open", UNTRAINED = "Untrained", HIGHEST = "Highest" }
RecipeStore.BIND = BIND
RecipeStore.COMMIT = COMMIT
RecipeStore.FORGET = FORGET
RecipeStore.INDEX_STEP = INDEX_STEP
RecipeStore.ROOM = ROOM
RecipeStore.COUNTER_NAMES = { "resetsOnBind", "recordsMalformed" }

local state = {
    store = nil,
    generation = 0,
    index = nil,
}

local function bump(name)
    ns.Diagnostics.Bump(ns.Diagnostics.CountersFor(COUNTER_OWNER), name)
end

local function newStore()
    return { formatVersion = ns.RECIPES_FORMAT_VERSION, recipes = {}, characters = {} }
end

local function ensureStore()
    if not state.store then
        state.store = newStore()
        _G[SAVED_VARIABLE] = state.store
    end
    return state.store
end

local function isWhole(value, minimum)
    return type(value) == "number" and value == floor(value) and value >= minimum
end

local function validRecipe(record)
    return type(record) == "table" and type(record.professionId) == "number"
        and type(record.name) == "string"
        and (record.maxTrivialLevel == nil or type(record.maxTrivialLevel) == "number")
        and (record.reagents == nil or type(record.reagents) == "table")
end

local function validProfession(record)
    return type(record) == "table" and type(record.name) == "string"
        and type(record.skillLevel) == "number" and type(record.maxSkillLevel) == "number"
        and type(record.listed) == "table" and type(record.learned) == "table"
        and type(record.readAt) == "number"
end

-- A record is judged by what is read from it. A realm a record still holds is not looked at:
-- nothing reads it since Architecture/20261223-Patch06.md D1 (D2).
local function validCharacter(record)
    return type(record) == "table" and type(record.professions) == "table"
        and type(record.seenAt) == "number"
        and (record.name == nil or type(record.name) == "string")
end

local function count(map)
    local total = 0
    for _ in pairs(map) do
        total = total + 1
    end
    return total
end

-- Binds PersonalAddonRecipes once per UI load, from Registry's ADDON_LOADED.
-- post: Fresh (no saved table: an empty store, silently); Reset (a bad top level, format
--       version, recipes or characters: an empty store, one line, resetsOnBind); Kept
function RecipeStore.Bind()
    if state.store then
        return BIND.KEPT
    end
    local persisted = _G[SAVED_VARIABLE]
    local outcome
    if persisted == nil then
        state.store, outcome = newStore(), BIND.FRESH
    elseif type(persisted) ~= "table" or persisted.formatVersion ~= ns.RECIPES_FORMAT_VERSION
            or type(persisted.recipes) ~= "table" or type(persisted.characters) ~= "table" then
        local reason = (type(persisted) == "table" and persisted.formatVersion ~= ns.RECIPES_FORMAT_VERSION)
            and "UnknownFormatVersion" or "WrongShape"
        state.store, outcome = newStore(), BIND.RESET
        bump("resetsOnBind")
        ns.Log.OnceError("recipes:reset", format(
            "the saved recipe index was unreadable (%s), so it was cleared", reason))
    else
        state.store, outcome = persisted, BIND.KEPT
    end
    _G[SAVED_VARIABLE] = state.store
    return outcome
end

function RecipeStore.Generation()
    return state.generation
end

-- post: true when characterKey is stored already, or fewer than the cap are
function RecipeStore.CanHold(characterKey)
    local characters = ensureStore().characters
    if characters[characterKey] ~= nil then
        return true
    end
    return count(characters) < ns.RECIPE_CHARACTER_CAPACITY
end

-- post: true when there is no well-formed record with reagents for recipeId, or the one
--       there was read on another client build
function RecipeStore.NeedsSchematic(recipeId, build)
    local record = ensureStore().recipes[recipeId]
    if not validRecipe(record) or type(record.reagents) ~= "table" then
        return true
    end
    return record.build ~= build
end

-- All or nothing.
-- pre:  identity = { nameKind, name } as ClientRead answered them; any other field is ignored,
--       and a realm the record holds is removed (Architecture/20261223-Patch06.md D1);
--       profession = { name, skillLevel, maxSkillLevel, readAt }; each update =
--       { recipeId, name, learned, maxTrivialLevel?, schematic? }, schematic =
--       { outputItemId?, quantityMin, quantityMax, reagents = { { itemId, quantity }, ... } }
-- post: Committed, the character and the recipes written and the generation advanced;
--       CharactersFull or RecipesFull, nothing written
function RecipeStore.CommitProfession(characterKey, identity, professionId, profession, updates, build)
    local store = ensureStore()
    if not RecipeStore.CanHold(characterKey) then
        return COMMIT.CHARACTERS_FULL
    end
    local added = 0
    for index = 1, #updates do
        if store.recipes[updates[index].recipeId] == nil then
            added = added + 1
        end
    end
    if count(store.recipes) + added > ns.RECIPE_CAPACITY then
        return COMMIT.RECIPES_FULL
    end

    local listed, learned = {}, {}
    for index = 1, #updates do
        local update = updates[index]
        local record = store.recipes[update.recipeId]
        if type(record) ~= "table" then
            record = {}
            store.recipes[update.recipeId] = record
        end
        record.professionId = professionId
        record.name = update.name
        record.maxTrivialLevel = update.maxTrivialLevel
        local schematic = update.schematic
        if schematic then
            record.outputItemId = schematic.outputItemId
            record.quantityMin = schematic.quantityMin
            record.quantityMax = schematic.quantityMax
            record.reagents = schematic.reagents
            record.build = build
        end
        listed[update.recipeId] = true
        if update.learned then
            learned[update.recipeId] = true
        end
    end

    local character = store.characters[characterKey]
    if not validCharacter(character) then
        character = { professions = {} }
        store.characters[characterKey] = character
    end
    if identity and identity.nameKind == ns.ClientRead.PLAIN then
        character.name = identity.name
    end
    character.realm = nil
    character.seenAt = profession.readAt
    character.professions[professionId] = {
        name = profession.name,
        skillLevel = profession.skillLevel,
        maxSkillLevel = profession.maxSkillLevel,
        listed = listed,
        learned = learned,
        readAt = profession.readAt,
    }
    state.generation = state.generation + 1
    return COMMIT.COMMITTED
end

-- The name alone: Forever answers "" for a realm, so none is shown (Patch 06 D1).
local function displayName(entry)
    return entry.name or "(name unread)"
end
RecipeStore.DisplayName = displayName

-- Every character, in a stable order (name, then key), numbered by position.
function RecipeStore.Characters()
    local list = {}
    for key, character in pairs(ensureStore().characters) do
        if validCharacter(character) then
            local professions = {}
            for professionId, profession in pairs(character.professions) do
                if validProfession(profession) then
                    professions[#professions + 1] = {
                        id = professionId,
                        name = profession.name,
                        skillLevel = profession.skillLevel,
                        maxSkillLevel = profession.maxSkillLevel,
                        listed = count(profession.listed),
                        learned = count(profession.learned),
                        readAt = profession.readAt,
                    }
                else
                    bump("recordsMalformed")
                end
            end
            sort(professions, function(a, b) return a.name < b.name end)
            list[#list + 1] = {
                key = key, name = character.name, seenAt = character.seenAt, professions = professions,
            }
        else
            bump("recordsMalformed")
        end
    end
    sort(list, function(a, b)
        local first, second = a.name or "\255", b.name or "\255"
        if first ~= second then
            return first < second
        end
        return tostring(a.key) < tostring(b.key)
    end)
    return list
end

-- Removes every recipe no remaining character lists.
local function pruneRecipes(store)
    local listed = {}
    for _, character in pairs(store.characters) do
        if validCharacter(character) then
            for _, profession in pairs(character.professions) do
                if validProfession(profession) then
                    for recipeId in pairs(profession.listed) do
                        listed[recipeId] = true
                    end
                end
            end
        end
    end
    local removed = 0
    for recipeId in pairs(store.recipes) do
        if not listed[recipeId] then
            store.recipes[recipeId] = nil
            removed = removed + 1
        end
    end
    return removed
end

-- selector: the list number, or a stored name, case ignored. A "name-realm" text is a name like
-- any other, and "(name unread)" matches nothing: a character with no name is reached by its
-- number (Architecture/20261223-Patch06.md D1, section 3.3).
-- post: Forgot, displayName, professions: the character and its orphan recipes removed,
--       the index dropped, the generation advanced. NoMatch, or Ambiguous and the count:
--       nothing changed
function RecipeStore.Forget(selector)
    local list = RecipeStore.Characters()
    local matches = {}
    local number = tonumber(selector)
    if number and list[number] then
        matches[1] = list[number]
    elseif type(selector) == "string" and selector ~= "" then
        local wanted = lower(selector)
        for index = 1, #list do
            local entry = list[index]
            if entry.name and lower(entry.name) == wanted then
                matches[#matches + 1] = entry
            end
        end
    end
    if #matches == 0 then
        return FORGET.NO_MATCH
    end
    if #matches > 1 then
        return FORGET.AMBIGUOUS, #matches
    end
    local store = ensureStore()
    local entry = matches[1]
    store.characters[entry.key] = nil
    pruneRecipes(store)
    state.index = nil
    state.generation = state.generation + 1
    return FORGET.FORGOT, displayName(entry), #entry.professions
end

-- post: the store emptied, the index dropped, the generation advanced. Returns what it
--       held: characters, recipes
function RecipeStore.Clear()
    local store = ensureStore()
    local characters, recipes = count(store.characters), count(store.recipes)
    store.characters, store.recipes = {}, {}
    state.index = nil
    state.generation = state.generation + 1
    return characters, recipes
end

-- One recipe and one skill, for costing (Phase 25 section 5.2) --------------------------------

-- A copy of one recipe's record: { recipeId, professionId, name, outputItemId?, quantityMin,
-- quantityMax, reagents = { { itemId, quantity }, ... }, maxTrivialLevel? }.
-- post: nil when there is none, when its schematic has not been read, and when any field of it
--       is malformed, which counts recordsMalformed
function RecipeStore.Recipe(recipeId)
    local record = ensureStore().recipes[recipeId]
    if record == nil then
        return nil
    end
    if not validRecipe(record) then
        bump("recordsMalformed")
        return nil
    end
    if record.reagents == nil then
        return nil
    end
    if not isWhole(record.quantityMin, 1) or not isWhole(record.quantityMax, 1)
            or (record.outputItemId ~= nil and not isWhole(record.outputItemId, 1)) then
        bump("recordsMalformed")
        return nil
    end
    local reagents = {}
    for index = 1, #record.reagents do
        local reagent = record.reagents[index]
        if type(reagent) ~= "table" or not isWhole(reagent.itemId, 1) or not isWhole(reagent.quantity, 1) then
            bump("recordsMalformed")
            return nil
        end
        reagents[index] = { itemId = reagent.itemId, quantity = reagent.quantity }
    end
    return {
        recipeId = recipeId,
        professionId = record.professionId,
        name = record.name,
        outputItemId = record.outputItemId,
        quantityMin = record.quantityMin,
        quantityMax = record.quantityMax,
        reagents = reagents,
        maxTrivialLevel = record.maxTrivialLevel,
    }
end

-- post: { skillLevel, maxSkillLevel } as the character's window last gave them; nil unless the
--       character and the profession are both well formed
function RecipeStore.Skill(characterKey, professionId)
    local character = ensureStore().characters[characterKey]
    local profession = validCharacter(character) and character.professions[professionId] or nil
    if not validProfession(profession) then
        return nil
    end
    return { skillLevel = profession.skillLevel, maxSkillLevel = profession.maxSkillLevel }
end

-- Whether a profession's skill can still rise (Architecture/20261231-Patch08.md section 3.1).
-- pre:  both numbers are a stored profession's
-- post: Open below the maximum. At it, Highest when no rank goes further, and Untrained when a
--       trainer can raise it
function RecipeStore.SkillRoom(skillLevel, maxSkillLevel)
    if skillLevel < maxSkillLevel then
        return ROOM.OPEN
    end
    if maxSkillLevel >= ns.PROFESSION_HIGHEST_SKILL then
        return ROOM.HIGHEST
    end
    return ROOM.UNTRAINED
end

-- Every craft and who knows it, for the gold window (Phase 26 section 3.3) --------------------

-- post: the ids of the well-formed recipes that make an item, in no order
function RecipeStore.CraftableIds()
    local ids = {}
    for recipeId, record in pairs(ensureStore().recipes) do
        if not isWhole(recipeId, 1) or not validRecipe(record) then
            bump("recordsMalformed")
        elseif isWhole(record.outputItemId, 1) then
            ids[#ids + 1] = recipeId
        end
    end
    return ids
end

-- One pass over the characters. Only well-formed records count.
-- post: { learners = { [recipeId] = the keys of the characters who learned it }, names =
--       { [key] = the character's name alone, where it was ever read } }
function RecipeStore.Holders()
    local learners, names = {}, {}
    for key, character in pairs(ensureStore().characters) do
        if validCharacter(character) then
            names[key] = character.name
            for _, profession in pairs(character.professions) do
                if validProfession(profession) then
                    for recipeId, learned in pairs(profession.learned) do
                        local keys = learners[recipeId] or {}
                        -- A character's professions are walked together, so a recipe it has
                        -- under two of them would come twice in a row.
                        if learned == true and keys[#keys] ~= key then
                            keys[#keys + 1] = key
                            learners[recipeId] = keys
                        end
                    end
                end
            end
        end
    end
    return { learners = learners, names = names }
end

-- The reagent index -------------------------------------------------------------------------

-- A fresh build over the store as it stands. The (character, profession) pairs are taken
-- now; the recipes of each are walked with next() in later steps, which is safe because
-- any change to the store moves the generation and makes the build stale.
function RecipeStore.NewIndexBuild()
    local store = ensureStore()
    local keys = {}
    for key in pairs(store.characters) do
        keys[#keys + 1] = key
    end
    sort(keys, function(a, b) return tostring(a) < tostring(b) end)
    local pairsToWalk = {}
    for index = 1, #keys do
        local character = store.characters[keys[index]]
        if validCharacter(character) then
            local professionIds = {}
            for professionId in pairs(character.professions) do
                professionIds[#professionIds + 1] = professionId
            end
            -- By text: a hand-edited file could mix key types, and a plain sort would raise.
            sort(professionIds, function(a, b) return tostring(a) < tostring(b) end)
            for position = 1, #professionIds do
                pairsToWalk[#pairsToWalk + 1] = { key = keys[index], professionId = professionIds[position] }
            end
        end
    end
    return {
        generation = state.generation,
        stage = "collect",
        pairs = pairsToWalk,
        position = 1,
        recipeKey = nil,
        uses = {},
        professionNames = {},
        textKey = nil,
        final = {},
        items = 0,
    }
end

-- One recipe of one character's profession, folded into the uses being built. A reagent is kept only
-- by a recipe that can still give the character skill-ups: learned, not grey, and the profession not at
-- the highest skill. A maximum that a trainer can raise keeps it (Architecture/20261231-Patch08.md D3, D4).
local function visitRecipe(build, professionId, profession, recipeId)
    local record = state.store.recipes[recipeId]
    if not validRecipe(record) then
        bump("recordsMalformed")
        return
    end
    if type(record.reagents) ~= "table" then
        return
    end
    if build.professionNames[professionId] == nil then
        build.professionNames[professionId] = profession.name
    end
    local learnedHere = profession.learned[recipeId] == true
    local grey = type(record.maxTrivialLevel) == "number" and profession.skillLevel >= record.maxTrivialLevel
    local keeps = learnedHere and not grey
        and RecipeStore.SkillRoom(profession.skillLevel, profession.maxSkillLevel) ~= ROOM.HIGHEST
    for index = 1, #record.reagents do
        local reagent = record.reagents[index]
        local itemId = type(reagent) == "table" and reagent.itemId
        if isWhole(itemId, 1) then
            local use = build.uses[itemId]
            if not use then
                use = { byProfession = {}, keepProfessions = {}, keep = false }
                build.uses[itemId] = use
            end
            local recipes = use.byProfession[professionId]
            if not recipes then
                recipes = {}
                use.byProfession[professionId] = recipes
            end
            recipes[recipeId] = recipes[recipeId] == true or learnedHere
            if keeps then
                use.keep = true
                use.keepProfessions[professionId] = true
            end
        end
    end
end

local function professionLabel(build, professionId)
    return ns.EscapeGuard.Neutralize(build.professionNames[professionId] or ("profession " .. tostring(professionId)))
end

local function usedInText(build, use)
    local parts = {}
    for professionId, recipes in pairs(use.byProfession) do
        local known, toLearn = 0, 0
        for _, learned in pairs(recipes) do
            if learned then known = known + 1 else toLearn = toLearn + 1 end
        end
        local counts
        if known > 0 and toLearn > 0 then
            counts = format("%d known, %d to learn", known, toLearn)
        elseif known > 0 then
            counts = format("%d known", known)
        else
            counts = format("%d to learn", toLearn)
        end
        parts[#parts + 1] = format("%s (%s)", professionLabel(build, professionId), counts)
    end
    if #parts == 0 then
        return nil
    end
    sort(parts)
    return "Used in: " .. concat(parts, ", ")
end

local function keepText(build, use)
    if not use.keep then
        return nil
    end
    local names = {}
    for professionId in pairs(use.keepProfessions) do
        names[#names + 1] = professionLabel(build, professionId)
    end
    sort(names)
    return concat(names, ", ")
end

-- One step of a build: up to budget recipes, then up to budget items' texts.
-- post: Continue; Done (call InstallIndex); Stale (the store changed: abandon it)
function RecipeStore.IndexBuildStep(build, budget)
    if build.generation ~= state.generation then
        return INDEX_STEP.STALE
    end
    local store = ensureStore()
    local visits = 0
    while build.stage == "collect" and visits < budget do
        local pair = build.pairs[build.position]
        if not pair then
            build.stage = "text"
        else
            local character = store.characters[pair.key]
            local profession = validCharacter(character) and character.professions[pair.professionId] or nil
            if not validProfession(profession) then
                build.position, build.recipeKey = build.position + 1, nil
            else
                local recipeId = next(profession.listed, build.recipeKey)
                if recipeId == nil then
                    build.position, build.recipeKey = build.position + 1, nil
                else
                    build.recipeKey = recipeId
                    visits = visits + 1
                    visitRecipe(build, pair.professionId, profession, recipeId)
                end
            end
        end
    end
    while build.stage == "text" and visits < budget do
        local itemId, use = next(build.uses, build.textKey)
        if itemId == nil then
            build.stage = "done"
        else
            build.textKey = itemId
            visits = visits + 1
            build.final[itemId] = {
                keep = use.keep,
                keepText = keepText(build, use),
                usedInText = usedInText(build, use),
            }
            build.items = build.items + 1
        end
    end
    if build.stage == "done" then
        return INDEX_STEP.DONE
    end
    return INDEX_STEP.CONTINUE
end

-- post: true and the build's index installed when the store has not changed since it
--       began; false and nothing installed otherwise
function RecipeStore.InstallIndex(build)
    if build.generation ~= state.generation or build.stage ~= "done" then
        return false
    end
    state.index = { uses = build.final, items = build.items, builtAt = time() }
    return true
end

-- O(1): the installed index's record for itemId, or nil.
function RecipeStore.ReagentUse(itemId)
    local index = state.index
    if not index then
        return nil
    end
    return index.uses[itemId]
end

function RecipeStore.IndexSummary()
    local index = state.index
    if not index then
        return nil
    end
    return { items = index.items, builtAt = index.builtAt }
end

function RecipeStore.RecipeCount()
    return count(ensureStore().recipes)
end

function RecipeStore.CounterLine()
    local values = ns.Diagnostics.CountersFor(COUNTER_OWNER)
    local parts = {}
    for index, name in ipairs(RecipeStore.COUNTER_NAMES) do
        parts[index] = format("%s=%s", name, tostring(values[name] or 0))
    end
    return concat(parts, " ")
end
