-- Features/TrinketBox.lua
-- Out of combat, where the posture gauge stands in a fight: the two worn trinkets and their cooldowns, a list of the
-- trinkets in the bags, to swap one in with a click, and the tooltip of the one under the mouse
-- (Architecture/20261225-Phase29.md section 6; 20270101-Phase33.md sections 10.2 and 11; 20270101-Patch09.md sections 5
-- and 7.3).
--
-- WE NEVER EQUIP ANYTHING (D15). An open bag listens for the item locks an equip raises, so an equip of
-- ours would run Blizzard's bag code in our name (premise BAGS-LISTEN-FOR-LOCKS). Each row of the list is
-- a button from Blizzard's own InsecureActionButtonTemplate, and its click runs Blizzard's /equipslot. We
-- write the row's attributes. Its script is Blizzard's alone: never read, wrapped or replaced (D20). So
-- the click is not seen here; the list closes when it sees the swap land.
--
-- NO CLIENT EVENT (D19). PLAYER_EQUIPMENT_CHANGED is synchronous, so a handler of ours would run inside
-- the swap. The box looks five times a second while the player rests, and not at all in a fight.
--
-- GONE IN A FIGHT, AND NOTHING QUEUED (D16; Architecture/PROJECT.md, S14). The game changes no trinket in one.
-- Core/RestPlace.lua says when a fight begins, and shows and hides the box: there is no state for a fight here,
-- and so no row of the list is ever aimed in one.
--
-- "COULD NOT READ" IS NEVER "NO" (README rule 10). A worn trinket that does not read is the last one
-- read, and a timer that does not says "?". Each is counted once for as long as it lasts (section 9).
--
-- THE MOUSE'S, NEVER THE PAD'S (section 6.7): both panels are ours, under UIParent, where the pad's
-- cursor never walks, and a row carries no enter or leave script. So the tooltip comes by asking, at each look,
-- which row is under the mouse, and the list goes by asking whether the mouse has left both panels.

local ADDON_NAME, ns = ...

local FEATURE_ID = "trinketBox"

local type, pairs, ipairs, tostring, pcall = type, pairs, ipairs, tostring, pcall
local format, lower, concat, sort = string.format, string.lower, table.concat, table.sort
local ceil, floor, max, min = math.ceil, math.floor, math.max, math.min

local ClientRead = ns.ClientRead
local PLAIN, WITHHELD = ClientRead.PLAIN, ClientRead.WITHHELD
local RestPlace, ItemTip, LeaveWatch, PanelChrome = ns.RestPlace, ns.ItemTip, ns.LeaveWatch, ns.PanelChrome
local SIDE = PanelChrome.SIDE

local ACTION_TEMPLATE = "InsecureActionButtonTemplate"
local FONT = "GameFontHighlightSmall"
local QUESTION_MARK = "Interface\\Icons\\INV_Misc_QuestionMark"

local PADDING, GAP = ns.TRINKET_PADDING, ns.TRINKET_GAP
local ROW_HEIGHT, NOTE_HEIGHT = ns.TRINKET_ROW_HEIGHT, ns.TRINKET_NOTE_HEIGHT
local BOX_HEIGHT = PADDING * 2 + ROW_HEIGHT * 2 + GAP
-- The list with one note and no row, and its height until it is first drawn.
local LIST_MINIMUM_HEIGHT = PADDING * 2 + NOTE_HEIGHT
local TEXT_GAP = 4

local ROW_HIGHLIGHT = { 1, 1, 1, 0.18 }
local WHITE = { 1, 1, 1 }
local READY = { 0.40, 0.85, 0.40 }

local NONE_NOTE = "No other trinket in your bags"

local COOLDOWN = { RUNNING = "Running", IN_USE = "InUse", IDLE = "Idle", UNREAD = "Unread" }
-- GetInventoryItemCooldown's and GetContainerItemCooldown's start, length and enabled (premise
-- INVENTORY-COOLDOWN-RETURNS).
local COOLDOWN_SELECTION = { 1, "number", 2, "number", 3, "number" }

local SLOT_WORDS = { "top slot", "bottom slot" }

-- The box's turn from the top, out of combat: over the Fight log button.
local PLACE_ORDER = 1
-- GetCursorPosition's two answers. Which of them is across makes no difference here.
local POINTER_SELECTION = { 1, "number", 2, "number" }
-- The regions under the mouse that are looked through: no more than a few ever are.
local FOCI_READ = 10

local COUNTER_NAMES = {
    "listsOpened", "listsLeft", "swapsSeen", "listUnread", "trinketsUnread", "wornUnread", "cooldownsUnread", "tipsShown",
    "tipUnread", "measureUnread",
}

-- What each latch counts (section 9). One a source, so a read that succeeds does not reopen the count for
-- one that does not. The worn two are by slot, top first.
local LATCH = {
    WORN = { "wornTop", "wornBottom" }, WORN_COOLDOWN = { "cooldownTop", "cooldownBottom" },
    LIST_COOLDOWNS = "listCooldowns", TRINKETS = "trinkets", LIST = "list", TIP = "tip",
}
local LATCH_COUNTER = {
    wornTop = "wornUnread", wornBottom = "wornUnread",
    cooldownTop = "cooldownsUnread", cooldownBottom = "cooldownsUnread", listCooldowns = "cooldownsUnread",
    trinkets = "trinketsUnread", list = "listUnread", tip = "tipUnread",
}

local state = {
    enabled = false,
    -- Bumped on enable and disable: a tick from before does nothing.
    generation = 0,
    -- The client's two slots and how it packs an item's location, read at enable: { slots, character,
    -- bags, bank, bagUnit }.
    client = nil,
    ticker = nil,
    -- What the slots held at the last look, top first: { slot, itemId?, icon, hasUse, cooldown, left? }.
    worn = { {}, {} },
    -- Whether the bags were last known to hold a trinket. Asked only while neither slot does.
    carriesOne = false,
    box = nil,
    list = nil,
    builds = 0,
    -- Why the list's rows could not be made; kept, so an enable does not try again before /reload.
    rowsRefused = nil,
    -- The open list: { index, slot, wornAtOpen?, filled, side, leaving }. index is the slot's place in the box; side is the
    -- one of the box that the list stands on; leaving says since when the mouse is off both (Core/LeaveWatch.lua).
    open = nil,
    -- The row whose tooltip shows, or would if its lines read, and when they were last asked for; nil without one.
    hovered = nil,
    readAt = 0,
    -- Where the pointer was last seen, and since when it rests there.
    pointer = { x = nil, y = nil, restsSince = 0 },
    latched = {},
    -- Wiped and filled again by each look.
    look = { failed = {}, read = {} },
    locations = {},
    counters = {},
}

local function bump(name)
    ns.Diagnostics.Bump(state.counters, name)
end

local function wipe(container)
    for key in pairs(container) do
        container[key] = nil
    end
end

-- What a look read ----------------------------------------------------------------------------------------
--
-- A look is one pass over everything the box shows. Its reads are noted by latch and settled together at
-- its end, so a latch that covers several reads opens again only when a whole look of them reads.

local function startLook()
    wipe(state.look.failed)
    wipe(state.look.read)
    return state.look
end

local function note(look, latch, wasRead)
    look[wasRead and "read" or "failed"][latch] = true
end

-- Counts what failed, once for as long as it lasts. A look that is never settled moves nothing: that is
-- how /pa trinkets reads.
local function settleLook(look)
    for latch, counterName in pairs(LATCH_COUNTER) do
        if look.failed[latch] then
            if not state.latched[latch] then
                state.latched[latch] = true
                bump(counterName)
            end
        elseif look.read[latch] then
            state.latched[latch] = nil
        end
    end
end

-- Reads ------------------------------------------------------------------------------------------------------

local function apiFunction(namespace, name)
    local api = _G[namespace]
    if type(api) ~= "table" then
        return nil
    end
    return api[name]
end

-- How a timer stands (section 6.3). Pure. kind is Plain only when start, length and enabled each read.
-- post: Unread; Idle with no length, for the global cooldown, or once the time is up; InUse while the
--       client has not started the count, whatever start says then; else Running and the seconds left
local function cooldownFrom(kind, start, length, enabled, isGlobal, now)
    if kind ~= PLAIN then
        return COOLDOWN.UNREAD
    end
    if length <= 0 or isGlobal then
        return COOLDOWN.IDLE
    end
    if enabled ~= 1 then
        return COOLDOWN.IN_USE
    end
    local left = start + length - now
    if left <= 0 then
        return COOLDOWN.IDLE
    end
    return COOLDOWN.RUNNING, left
end

local function readWornCooldown(slot, now)
    local kind, start, length, enabled = ClientRead.CallSelected(_G.GetInventoryItemCooldown, COOLDOWN_SELECTION,
        "player", slot)
    local globalKind, isGlobal = ClientRead.CallNth(_G.GetInventoryItemCooldown, 4, "boolean", "player", slot)
    return cooldownFrom(kind, start, length, enabled, globalKind == PLAIN and isGlobal, now)
end

-- The bag's read does not say whether it is the global cooldown.
local function readBagCooldown(bag, place, now)
    local kind, start, length, enabled = ClientRead.CallSelected(apiFunction("C_Container", "GetContainerItemCooldown"),
        COOLDOWN_SELECTION, bag, place)
    return cooldownFrom(kind, start, length, enabled, false, now)
end

local function readIcon(itemId)
    local kind, icon = ClientRead.Call(apiFunction("C_Item", "GetItemIconByID"), "number", itemId)
    return kind == PLAIN and icon or QUESTION_MARK
end

-- An empty slot's own art, as the character pane shows it.
local function readEmptyIcon(slot)
    local kind, icon = ClientRead.CallNth(apiFunction("C_PaperDollInfo", "GetInventorySlotInfoForInvSlot"), 2,
        "number", slot)
    return kind == PLAIN and icon or QUESTION_MARK
end

-- Read each time, so an item whose data loads late gains its "Ready" when it does.
local function readHasUse(itemId)
    return (ClientRead.CallNth(apiFunction("C_Item", "GetItemSpell"), 2, "number", itemId)) == PLAIN
end

-- What the two slots hold, top first. An empty slot has no itemId; one whose item is withheld keeps the
-- last one read.
local function readWorn(now, look)
    local worn = {}
    for index, slot in ipairs(state.client.slots) do
        local kind, itemId = ClientRead.Call(_G.GetInventoryItemID, "number", "player", slot)
        note(look, LATCH.WORN[index], kind ~= WITHHELD)
        if kind == WITHHELD then
            itemId = state.worn[index].itemId
        end
        local trinket = { slot = slot, itemId = itemId, hasUse = false, cooldown = COOLDOWN.IDLE }
        if itemId then
            trinket.icon = readIcon(itemId)
            trinket.hasUse = readHasUse(itemId)
            trinket.cooldown, trinket.left = readWornCooldown(slot, now)
            note(look, LATCH.WORN_COOLDOWN[index], trinket.cooldown ~= COOLDOWN.UNREAD)
        else
            trinket.icon = readEmptyIcon(slot)
        end
        worn[index] = trinket
    end
    return worn
end

-- Whether a location carries a flag, without the client's bit library, as QuestieDBBridge.MaskHolds does.
local function hasFlag(location, flag)
    return floor(location / flag) % 2 == 1
end

local function byBagThenPlace(first, second)
    if first.bag ~= second.bag then
        return first.bag < second.bag
    end
    return first.place < second.place
end

-- Where the items that fit a slot lie in the character's bags, in order; nil when the client does not say.
-- GetInventoryItemsForSlot keys its table by packed location, worn and bank items too. A location is
-- taken apart as the game's own EquipmentManager_GetLocationData does it (premise ITEM-LOCATION-PACKING).
-- pre:  not in combat
local function readPlaces(slot, look)
    local client, locations = state.client, state.locations
    wipe(locations)
    local answered = pcall(_G.GetInventoryItemsForSlot, slot, locations)
    note(look, LATCH.LIST, answered)
    if not answered then
        return nil
    end
    local places = {}
    for location in pairs(locations) do
        if ClientRead.Classify(location, "number") == PLAIN and location > 0 and hasFlag(location, client.character)
                and hasFlag(location, client.bags) and not hasFlag(location, client.bank) then
            local rest = location - client.character - client.bags
            local bag = floor(rest / client.bagUnit)
            places[#places + 1] = { bag = bag, place = rest - bag * client.bagUnit }
        end
    end
    sort(places, byBagThenPlace)
    return places
end

-- One item in the bags, or nil unless its id, name and icon all read. The quality may be absent.
local function readBagItem(bag, place)
    local infoKind, info = ClientRead.Call(apiFunction("C_Container", "GetContainerItemInfo"), "table", bag, place)
    if infoKind ~= PLAIN then
        return nil
    end
    local idKind, itemId = ClientRead.Field(info, "itemID", "number")
    local nameKind, name = ClientRead.Field(info, "itemName", "string")
    local iconKind, icon = ClientRead.Field(info, "iconFileID", "number")
    if idKind ~= PLAIN or nameKind ~= PLAIN or iconKind ~= PLAIN then
        return nil
    end
    local qualityKind, quality = ClientRead.Field(info, "quality", "number")
    return {
        itemId = itemId,
        bag = bag,
        place = place,
        name = name ~= "" and name or format("item %d", itemId),
        icon = icon,
        quality = qualityKind == PLAIN and quality or nil,
    }
end

-- Only a plain false leaves an item out.
local function canUse(itemId)
    local kind, usable = ClientRead.Call(apiFunction("C_PlayerInfo", "CanUseItem"), "boolean", itemId)
    return not (kind == PLAIN and usable == false)
end

-- The trinkets in the bags that fit a slot, in order of bag, then place: { trinkets, unusable }, or nil
-- when the client does not say. Not one worn in either slot, nor a second of one kind; those the game says
-- cannot be used go to unusable, by id.
-- pre:  not in combat
local function readBagTrinkets(slot, worn, now, look)
    local places = readPlaces(slot, look)
    if not places then
        return nil
    end
    local seen, trinkets, unusable = {}, {}, {}
    for index = 1, #worn do
        if worn[index].itemId then
            seen[worn[index].itemId] = true
        end
    end
    for index = 1, #places do
        local bag, place = places[index].bag, places[index].place
        local trinket = readBagItem(bag, place)
        note(look, LATCH.TRINKETS, trinket ~= nil)
        if trinket and not seen[trinket.itemId] then
            seen[trinket.itemId] = true
            if canUse(trinket.itemId) then
                trinket.hasUse = readHasUse(trinket.itemId)
                trinket.cooldown, trinket.left = readBagCooldown(bag, place, now)
                note(look, LATCH.LIST_COOLDOWNS, trinket.cooldown ~= COOLDOWN.UNREAD)
                trinkets[#trinkets + 1] = trinket
            else
                unusable[#unusable + 1] = trinket.itemId
            end
        end
    end
    return { trinkets = trinkets, unusable = unusable }
end

-- The words (section 6.3) --------------------------------------------------------------------------------

-- A countdown, rounded up: "1h 05m", "4:59", "45s". The hundredth absorbs the float error of a time less
-- the clock it was made from (Phase 27 section 21).
local function clockText(left)
    local seconds = max(1, ceil(left - 0.01))
    if seconds >= 3600 then
        local minutes = ceil(seconds / 60)
        return format("%dh %02dm", floor(minutes / 60), minutes % 60)
    elseif seconds >= 60 then
        return format("%d:%02d", floor(seconds / 60), seconds % 60)
    end
    return format("%ds", seconds)
end

-- What a trinket's timer reads, and its colour. Nothing for one with no Use and no timer.
local function timerText(trinket)
    if trinket.cooldown == COOLDOWN.UNREAD then
        return "?", WHITE
    elseif trinket.cooldown == COOLDOWN.RUNNING then
        return clockText(trinket.left), WHITE
    elseif trinket.cooldown == COOLDOWN.IN_USE then
        return "In use", WHITE
    elseif trinket.hasUse then
        return "Ready", READY
    end
    return "", WHITE
end

-- Frames (section 6.1) ------------------------------------------------------------------------------------

local function colourTexture(texture, colour)
    if texture.SetColorTexture then
        texture:SetColorTexture(colour[1], colour[2], colour[3], colour[4])
    else
        texture:SetTexture(colour[1], colour[2], colour[3], colour[4])
    end
end

local function newText(parent, justify)
    local text = parent:CreateFontString(nil, "OVERLAY", FONT)
    text:SetJustifyH(justify)
    text:SetWordWrap(false)
    return text
end

-- The one line that writes an attribute, on a list row of ours. Nothing is read back.
local function writeAttribute(row, attribute, value)
    row:SetAttribute(attribute, value)
end

-- A row's icon at its left and timer at its right, and a texture in the HIGHLIGHT layer, which the engine
-- shows under the mouse with no script of ours. Each row stands at its place in the panel for good.
local function dressRow(row, parent, index)
    local top = -(PADDING + (index - 1) * (ROW_HEIGHT + GAP))
    row:SetHeight(ROW_HEIGHT)
    row:SetPoint("TOPLEFT", parent, "TOPLEFT", PADDING, top)
    row:SetPoint("TOPRIGHT", parent, "TOPRIGHT", -PADDING, top)
    row:EnableMouse(true)
    row:RegisterForClicks("LeftButtonUp")
    local highlight = row:CreateTexture(nil, "HIGHLIGHT")
    highlight:SetAllPoints(row)
    colourTexture(highlight, ROW_HIGHLIGHT)
    row.icon = row:CreateTexture(nil, "ARTWORK")
    row.icon:SetWidth(ns.TRINKET_ICON_SIZE)
    row.icon:SetHeight(ns.TRINKET_ICON_SIZE)
    row.icon:SetPoint("LEFT", row, "LEFT", 0, 0)
    row.timer = newText(row, "RIGHT")
    row.timer:SetPoint("RIGHT", row, "RIGHT", 0, 0)
    -- What was last drawn, so a tick writes only what changed.
    row.drawn = {}
end

local function newSlotRow(parent, index, onClick)
    local row = CreateFrame("Button", nil, parent)
    dressRow(row, parent, index)
    row.index = index
    row:SetScript("OnClick", onClick)
    row:Show()
    return row
end

-- A row of the list, or nil when this client has no such template. It acts on the button's release:
-- without useOnKeyDown it would follow the player's own setting (premise ACTION-BUTTON-KEY-UP).
local function newListRow(parent, index)
    local made, row = pcall(CreateFrame, "Button", nil, parent, ACTION_TEMPLATE)
    if not made then
        return nil
    end
    dressRow(row, parent, index)
    writeAttribute(row, "type", "macro")
    writeAttribute(row, "useOnKeyDown", false)
    row.title = newText(row, "LEFT")
    row.title:SetPoint("LEFT", row.icon, "RIGHT", TEXT_GAP, 0)
    row.title:SetPoint("RIGHT", row.timer, "LEFT", -TEXT_GAP, 0)
    row.index = index
    row:Hide()
    return row
end

local function newListPanel(box)
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonTrinketList",
        width = ns.TRINKET_LIST_WIDTH,
        height = LIST_MINIMUM_HEIGHT,
        strata = ns.TRINKET_LIST_STRATA,
        ownerKey = "trinketlist",
        ownerLabel = "the trinket list",
    })
    local list = { chrome = chrome, frame = chrome.frame, rows = {}, notes = {}, count = 0, more = nil, arranged = nil }
    list.frame:SetClampedToScreen(true)
    PanelChrome.PlaceBeside(list.frame, box.frame, SIDE.LEFT, false)
    for index = 1, ns.TRINKET_LIST_ROWS do
        local row = newListRow(list.frame, index)
        if not row then
            return nil
        end
        list.rows[index] = row
    end
    local line = newText(list.frame, "LEFT")
    line:SetHeight(NOTE_HEIGHT)
    line:Hide()
    list.notes[1] = line
    return list
end

-- Two panels, two rows and 12 list rows, and the tooltip, made once at enable under UIParent and reused: nothing
-- is created after that (Patch 01 section 0.2). Returns nil, or why they could not be made.
local function ensureFrames(onSlotClick)
    if state.box or state.rowsRefused then
        return state.rowsRefused
    end
    local chrome = ns.PanelChrome.Build({
        frameName = "PersonalAddonTrinketBox",
        width = ns.TRINKET_BOX_WIDTH,
        height = BOX_HEIGHT,
        strata = "LOW",
        ownerKey = "trinketbox",
        ownerLabel = "the trinket box",
    })
    local box = { chrome = chrome, frame = chrome.frame, rows = {} }
    for index = 1, 2 do
        box.rows[index] = newSlotRow(box.frame, index, onSlotClick)
    end
    local list = newListPanel(box)
    if not list then
        state.rowsRefused = "this client has no " .. ACTION_TEMPLATE
        return state.rowsRefused
    end
    ItemTip.Build()
    state.box, state.list = box, list
    state.builds = state.builds + 1
    return nil
end

-- Drawing ----------------------------------------------------------------------------------------------------

local function drawIcon(row, icon)
    if row.drawn.icon ~= icon then
        row.icon:SetTexture(icon)
        row.drawn.icon = icon
    end
end

local function drawTimer(row, words, colour)
    if row.drawn.timer ~= words then
        row.timer:SetText(words)
        row.timer:SetTextColor(colour[1], colour[2], colour[3])
        row.drawn.timer = words
    end
end

local function drawSlotRow(row, trinket)
    drawIcon(row, trinket.icon)
    if trinket.itemId then
        drawTimer(row, timerText(trinket))
    else
        drawTimer(row, "Empty", WHITE)
    end
end

-- Draws a trinket on a list row and aims the row's click at it, in one step: the click equips what the row
-- shows, in the list's slot and no other. The macro text is two whole numbers and nothing else.
-- pre:  not in combat
local function drawListRow(row, slot, trinket)
    row.trinket = trinket
    local macroText = format("/equipslot %d item:%d", slot, trinket.itemId)
    if row.drawn.macroText ~= macroText then
        writeAttribute(row, "macrotext", macroText)
        row.drawn.macroText = macroText
    end
    drawIcon(row, trinket.icon)
    if row.drawn.name ~= trinket.name or row.drawn.quality ~= trinket.quality then
        row.title:SetText(ns.EscapeGuard.Neutralize(trinket.name))
        row.title:SetTextColor(ns.ItemQuality.Colour(trinket.quality))
        row.drawn.name, row.drawn.quality = trinket.name, trinket.quality
    end
    drawTimer(row, timerText(trinket))
end

-- Shows the first count rows, then the note under them, and fits the panel to both.
local function arrangeList(count, words)
    local list = state.list
    local arrangement = format("%d|%s", count, tostring(words))
    if list.arranged == arrangement then
        return
    end
    list.arranged = arrangement
    for index, row in ipairs(list.rows) do
        if index <= count then
            row:Show()
        else
            row:Hide()
        end
    end
    local top, line = PADDING + count * (ROW_HEIGHT + GAP), list.notes[1]
    if words then
        line:SetText(words)
        line:ClearAllPoints()
        line:SetPoint("TOPLEFT", list.frame, "TOPLEFT", PADDING, -top)
        line:SetPoint("TOPRIGHT", list.frame, "TOPRIGHT", -PADDING, -top)
        line:Show()
        top = top + NOTE_HEIGHT + GAP
    else
        line:Hide()
    end
    -- The gap is between neighbours: the last row or note has none after it.
    list.frame:SetHeight(max(LIST_MINIMUM_HEIGHT, top - GAP + PADDING))
end

-- Fills the open list and draws it. A read that fails leaves it as it is; until one succeeds for its slot it has no
-- row, so that none is left aimed at the other.
-- pre:  the list is open, and the player rests
local function drawList(now, look)
    local list, open = state.list, state.open
    local reading = readBagTrinkets(open.slot, state.worn, now, look)
    if reading then
        list.count = min(#reading.trinkets, #list.rows)
        for index = 1, list.count do
            drawListRow(list.rows[index], open.slot, reading.trinkets[index])
        end
        local unshown = #reading.trinkets - list.count
        list.more = unshown > 0 and format("+%d more", unshown) or list.count == 0 and NONE_NOTE or nil
        open.filled = true
    end
    if open.filled then
        arrangeList(list.count, list.more)
    else
        arrangeList(0, nil)
    end
end

-- The tooltip (20270101-Phase33.md section 11.2) ----------------------------------------------------------------------

-- post: no row is hovered, so that the same one shows its tooltip at once when the mouse comes back to it
local function hideTip()
    state.hovered = nil
    ItemTip.Hide()
end

-- Whether the pointer rests: it has not moved for TIP_IDLE_SECONDS, as when the pad is in hand. One that does not read
-- counts as moving.
local function pointerRests(now)
    local pointer = state.pointer
    local kind, x, y = ClientRead.CallSelected(_G.GetCursorPosition, POINTER_SELECTION)
    if kind ~= PLAIN or x ~= pointer.x or y ~= pointer.y then
        pointer.x, pointer.y, pointer.restsSince = kind == PLAIN and x or nil, kind == PLAIN and y or nil, now
        return false
    end
    return now - pointer.restsSince >= ns.TIP_IDLE_SECONDS
end

-- Whether a window lies over a row: the box is low, so one of the game's that opens there covers it, and the client's
-- test for the mouse knows places and not what is on top. The row is open when it is one of the regions the mouse is on,
-- or when that is the world or nothing; and when the client does not say.
local function isCovered(row)
    local kind, foci = ClientRead.Call(_G.GetMouseFoci, "table")
    if kind ~= PLAIN then
        return false
    end
    local other = false
    for index = 1, FOCI_READ do
        local focusKind, focus = ClientRead.Field(foci, index, "table")
        if focusKind ~= PLAIN then
            break
        elseif focus == row then
            return false
        end
        other = other or focus ~= _G.WorldFrame
    end
    return other
end

local function isUnderMouse(row)
    local kind, over = ClientRead.Call(row.IsMouseOver, "boolean", row)
    return kind == PLAIN and over and not isCovered(row)
end

-- The row under the mouse, and where its item is: the box's two, then the open list's. Nil without one, and for an
-- empty slot.
local function rowUnderMouse()
    for index, row in ipairs(state.box.rows) do
        if isUnderMouse(row) then
            local worn = state.worn[index]
            return worn.itemId and row or nil, { slot = worn.slot }, false
        end
    end
    for index = 1, state.open and state.open.filled and state.list.count or 0 do
        local row = state.list.rows[index]
        if isUnderMouse(row) then
            return row, { bag = row.trinket.bag, place = row.trinket.place }, true
        end
    end
    return nil
end

-- The panel a row's tooltip stands beside, and the side: the box's right, or its left while the list is open on the right;
-- and the list's side away from the box. Each on the other side when the screen has no room there.
local function tipPlace(inList)
    local open = state.open
    if inList then
        local list = state.list.frame
        return list, PanelChrome.SideWithRoom(list, 1, ns.TIP_WIDTH, open.side, state.counters)
    end
    local box, near = state.box.frame, open and open.side == SIDE.RIGHT and SIDE.LEFT or SIDE.RIGHT
    local size = RestPlace.Where()
    return box, PanelChrome.SideWithRoom(box, size, ns.TIP_WIDTH, near, state.counters)
end

-- Shows the tooltip of the trinket under the mouse, or hides it.
-- post: shown at the look at which a row comes under the mouse, counted, and read again every TIP_REFRESH_SECONDS, since
--       a cooldown in it counts down. Hidden without a row, over an empty slot, and while the pointer rests. Lines that do
--       not read: hidden, and asked for again as often
local function followPointer(now, look)
    local row, source, inList
    if not pointerRests(now) then
        row, source, inList = rowUnderMouse()
    end
    if not row then
        hideTip()
        return
    end
    local isNew = row ~= state.hovered
    if not isNew and now - state.readAt < ns.TIP_REFRESH_SECONDS then
        return
    end
    state.hovered, state.readAt = row, now
    local lines = ItemTip.Read(source)
    note(look, LATCH.TIP, lines ~= nil)
    if not lines then
        ItemTip.Hide()
        return
    end
    local beside, side = tipPlace(inList)
    ItemTip.Show(lines, beside, side, RestPlace.IsGrouped(), state.counters)
    if isNew then
        bump("tipsShown")
    end
end

-- Stands the open list beside the box: to its left, or to its right when the screen has no room there, and upwards while
-- the box stands on other windows.
local function placeList()
    local size = RestPlace.Where()
    state.open.side = PanelChrome.SideWithRoom(state.box.frame, size, ns.TRINKET_LIST_WIDTH, SIDE.LEFT, state.counters)
    PanelChrome.PlaceBeside(state.list.frame, state.box.frame, state.open.side, RestPlace.IsGrouped())
end

local function closeList()
    if state.hovered and state.open and state.hovered == state.list.rows[state.hovered.index] then
        hideTip()
    end
    state.open = nil
    if state.list then
        state.list.frame:Hide()
    end
end

-- The box (section 6.2) ----------------------------------------------------------------------------------

-- Whether the box has anything to show: a trinket, worn or carried.
local function boxDue()
    return state.worn[1].itemId ~= nil or state.worn[2].itemId ~= nil or state.carriesOne
end

-- Draws the box from state, and has it stood or hidden. The list closes when the box goes.
local function drawBox()
    if boxDue() then
        for index, row in ipairs(state.box.rows) do
            drawSlotRow(row, state.worn[index])
        end
    else
        closeList()
    end
    RestPlace.Arrange()
end

-- Reads the two slots, and while neither holds a trinket whether the bags do. What was last known of the bags stands
-- when the read fails.
local function readOwned(now, look)
    state.worn = readWorn(now, look)
    if state.worn[1].itemId == nil and state.worn[2].itemId == nil then
        local places = readPlaces(state.client.slots[1], look)
        if places then
            state.carriesOne = #places > 0
        end
    end
end

-- One look: reads, then draws the box, the open list and the tooltip.
-- pre:  the player rests
local function refresh()
    local now, look = GetTime(), startLook()
    readOwned(now, look)
    local open = state.open
    if open and state.worn[open.index].itemId ~= open.wornAtOpen then
        bump("swapsSeen")
        closeList()
    elseif open and LeaveWatch.HasLeft(open.leaving, { state.box.frame, state.list.frame }, now) then
        bump("listsLeft")
        closeList()
    end
    drawBox()
    if state.open then
        drawList(now, look)
    end
    if RestPlace.Shows(FEATURE_ID) then
        followPointer(now, look)
    else
        hideTip()
    end
    settleLook(look)
end

-- A click on a slot's row opens the list for that slot, closes it when it is open for that slot, and
-- switches it when it is open for the other. The list is not filled for its slot until it has been drawn
-- for it, so after a switch no row is left aimed at the old one.
local function onSlotClicked(row)
    if not RestPlace.Shows(FEATURE_ID) then
        return
    end
    if state.open and state.open.index == row.index then
        closeList()
        return
    end
    local now, look = GetTime(), startLook()
    readOwned(now, look)
    local worn, switched = state.worn[row.index], state.open
    state.open = {
        index = row.index, slot = worn.slot, wornAtOpen = worn.itemId, filled = false,
        side = switched and switched.side or nil, leaving = LeaveWatch.New(),
    }
    bump("listsOpened")
    drawBox()
    if state.open then
        drawList(now, look)
        -- Switched to the other slot, the list stays where it stands.
        if not switched then
            placeList()
        end
        state.list.frame:Show()
    end
    settleLook(look)
end

-- The combat windows became one group, or no longer are, and the box is where it will be.
local function onRegrouped()
    if state.open then
        placeList()
    end
end

-- The engine's dispatch of a click to our own button, isolated like a handler.
local function onSlotRowClick(row)
    local ok, err = ns.Isolation.Call(onSlotClicked, row)
    if not ok then
        ns.Registry.Fault(FEATURE_ID, "raised handling a trinket box click", err)
    end
end

-- When it looks (section 6.6) ------------------------------------------------------------------------------

local function stopTicker()
    if state.ticker and state.ticker.Cancel then
        state.ticker:Cancel()
    end
    state.ticker = nil
end

local function startTicker()
    stopTicker()
    local generation = state.generation
    state.ticker = C_Timer.NewTicker(ns.TRINKET_POLL_SECONDS, function()
        if generation ~= state.generation then
            return
        end
        local ok, err = ns.Isolation.Call(refresh)
        if not ok then
            ns.Registry.Fault(FEATURE_ID, "raised looking at the trinkets", err)
        end
    end)
end

-- The place is the box's from now, or no longer (20270101-Phase33.md section 10.1): a look at once and then five a second,
-- or none at all, with the list and the tooltip gone. The place itself hides the box.
local function onPlaceChanged(resting)
    if resting then
        refresh()
        startTicker()
    else
        stopTicker()
        closeList()
        hideTip()
    end
end

-- Lifecycle ----------------------------------------------------------------------------------------------------

local REQUIRED = {
    { "GetInventoryItemsForSlot" }, { "GetInventoryItemID" }, { "GetInventoryItemCooldown" }, { "InCombatLockdown" },
    { "C_Container", "GetContainerItemInfo" }, { "C_Container", "GetContainerItemCooldown" },
    { "C_Timer", "NewTicker" },
}
local REQUIRED_NUMBERS = {
    "INVSLOT_TRINKET1", "INVSLOT_TRINKET2", "ITEM_INVENTORY_LOCATION_PLAYER", "ITEM_INVENTORY_LOCATION_BAGS",
    "ITEM_INVENTORY_LOCATION_BANK", "ITEM_INVENTORY_BAG_BIT_OFFSET",
}

-- What the box needs of the client: nil, with state.client filled in, or what is missing.
local function missingRequirement()
    for _, path in ipairs(REQUIRED) do
        local candidate = path[2] and apiFunction(path[1], path[2]) or not path[2] and _G[path[1]]
        if not ClientRead.Available(candidate) then
            return "this client has no " .. concat(path, ".")
        end
    end
    local number = {}
    for _, name in ipairs(REQUIRED_NUMBERS) do
        local kind, value = ClientRead.Classify(_G[name], "number")
        if kind ~= PLAIN then
            return "this client has no " .. name
        end
        number[name] = value
    end
    state.client = {
        slots = { number.INVSLOT_TRINKET1, number.INVSLOT_TRINKET2 },
        character = number.ITEM_INVENTORY_LOCATION_PLAYER,
        bags = number.ITEM_INVENTORY_LOCATION_BAGS,
        bank = number.ITEM_INVENTORY_LOCATION_BANK,
        bagUnit = 2 ^ number.ITEM_INVENTORY_BAG_BIT_OFFSET,
    }
    return nil
end

local function unavailable(reason)
    ns.Log.Once("trinketbox:api", "the trinket box is off: " .. reason)
    return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE
end

local function enable()
    state.counters = ns.Diagnostics.CountersFor(FEATURE_ID)
    local missing = missingRequirement() or ensureFrames(onSlotRowClick)
    if missing then
        return unavailable(missing)
    end
    state.enabled = true
    state.generation = state.generation + 1
    local joined, refusal = RestPlace.Join({
        featureId = FEATURE_ID, order = PLACE_ORDER, frame = state.box.frame, isDue = boxDue, changed = onPlaceChanged,
        regrouped = onRegrouped,
    })
    if not joined then
        state.enabled = false
        return unavailable(refusal)
    end
    return true
end

-- Also after an enable that failed, which may have made nothing. What the slots held is forgotten: it may change while
-- nothing looks.
local function disable()
    state.enabled = false
    state.generation = state.generation + 1
    RestPlace.Leave(FEATURE_ID)
    onPlaceChanged(false)
    state.worn, state.carriesOne = { {}, {} }, false
    wipe(state.latched)
end

ns.Registry.Register(FEATURE_ID, {
    enabledByDefault = true,
    label = "Trinket box",
    description = "Where the posture gauge stands, out of combat: your two trinkets and their cooldowns. Click one for the trinkets in your bags that fit, then click a trinket to swap it in. Put the mouse on one for its tooltip.",
    settingsPage = ns.SETTINGS_PAGE.COMBAT,
    settingsOrder = 55,
    settings = {},
    schema = {},
}, {
    enable = enable,
    disable = disable,
    onConfigChanged = function()
        return ns.CONFIG_RESULT.APPLIED
    end,
})

-- /pa trinkets (section 9) ---------------------------------------------------------------------------------------

local function nameOf(itemId)
    local kind, name = ClientRead.Call(apiFunction("C_Item", "GetItemNameByID"), "string", itemId)
    if kind ~= PLAIN or name == "" then
        return format("item %d", itemId)
    end
    return format("%s (%d)", ns.EscapeGuard.Neutralize(name), itemId)
end

local TIMER_WORDS = {
    [COOLDOWN.UNREAD] = "its timer cannot be read", [COOLDOWN.IN_USE] = "in use", [COOLDOWN.IDLE] = "no cooldown running",
}

local function describeTrinket(trinket)
    local timer = trinket.cooldown == COOLDOWN.RUNNING and clockText(trinket.left) .. " left"
        or TIMER_WORDS[trinket.cooldown]
    return format("%s: %s, %s", nameOf(trinket.itemId), timer, trinket.hasUse and "has a Use" or "no Use")
end

local function namesOf(itemIds)
    local names = {}
    for index, itemId in ipairs(itemIds) do
        names[index] = nameOf(itemId)
    end
    return concat(names, ", ")
end

local function counterLine()
    local values, parts = ns.Diagnostics.CountersFor(FEATURE_ID), {}
    for index, name in ipairs(COUNTER_NAMES) do
        parts[index] = format("%s=%d", name, values[name] or 0)
    end
    return concat(parts, " ")
end

-- Anything but a plain false is a fight: the game changes no trinket in one, and the bags are not asked.
local function inFight()
    local kind, locked = ClientRead.Call(_G.InCombatLockdown, "boolean")
    return not (kind == PLAIN and locked == false)
end

-- What /pa trinkets prints. Its look is its own and never settled, so asking moves no counter.
local function report()
    local featureState, reason = ns.Registry.State(FEATURE_ID)
    local off = featureState == ns.FEATURE_STATE.DISABLED
    if not off and not state.enabled then
        return { format("trinket box: %s: %s", lower(tostring(featureState)),
            ns.EscapeGuard.Neutralize(tostring(reason or "no reason given"))) }
    end
    local missing = missingRequirement()
    if missing then
        return { "trinket box: unavailable: " .. missing }
    end
    local shown = RestPlace.Shows(FEATURE_ID)
    local lines = { "trinket box: " .. (off and "off (/pa on trinketBox)" or shown and "shown" or "hidden") }
    local now, look = GetTime(), { failed = {}, read = {} }
    local worn = readWorn(now, look)
    for index, trinket in ipairs(worn) do
        lines[#lines + 1] = format("  %s: %s", SLOT_WORDS[index], trinket.itemId and describeTrinket(trinket) or "empty")
    end
    if inFight() then
        lines[#lines + 1] = "  in the bags: not read in combat"
    else
        local reading = readBagTrinkets(state.client.slots[1], worn, now, look)
        if not reading then
            lines[#lines + 1] = "  in the bags: could not be read"
        else
            lines[#lines + 1] = format("  in the bags: %d that can be swapped in", #reading.trinkets)
            for _, trinket in ipairs(reading.trinkets) do
                lines[#lines + 1] = "    " .. describeTrinket(trinket)
            end
            if #reading.unusable > 0 then
                lines[#lines + 1] = "  left out, the game says you cannot use them: " .. namesOf(reading.unusable)
            end
        end
    end
    lines[#lines + 1] = "  counters: " .. counterLine()
    return lines
end

ns.TrinketBox = {
    COUNTER_NAMES = COUNTER_NAMES,
    COOLDOWN = COOLDOWN,

    Report = report,

    Inspect = function()
        local box, list = state.box, state.list
        return {
            enabled = state.enabled,
            builds = state.builds,
            boxShown = RestPlace.Shows(FEATURE_ID),
            box = box,
            list = list,
            listShown = state.open ~= nil,
            open = state.open,
            worn = state.worn,
            carriesOne = state.carriesOne,
            ticking = state.ticker ~= nil,
            hovered = state.hovered,
            latched = state.latched,
            counters = state.counters,
        }
    end,
}
