-- Phase 29 additions to the offline stand-ins (Architecture/20261225-Phase29.md section 14.1).
-- Loaded after stubs28.lua for every session.
--
-- It EXTENDS the stubs before it and replaces none of their behaviour. The trinket box and Open All
-- Mail are on by default, so every session enables them. Until a test says otherwise the character has
-- no trinket, and the controls are the keyboard's, so the game itself shows the Open All button.
--
-- HARNESS.resetPhase29() puts every knob back to its default. By subject:
--
--   HARNESS.trade.changing         C_TradeSkillUI.IsDataSourceChanging: false, true, the secret, nil or
--                                  "raise"
--
--   HARNESS.areaNames[areaId]      C_Map.GetAreaInfo's name, else "Area <id>"; false answers nothing,
--                                  "raise" raises. HARNESS.areasAsked keeps every id asked
--
--   HARNESS.npcFacts[npcId]        { min, max, faction }: NpcDB.minLevel, maxLevel, friendlyToFaction. A
--                                  creature with none keeps stubs20's friendlyToFaction, which raises
--   HARNESS.spawnRaises[npcId], HARNESS.dropsRaise
--   HARNESS.spawnReads             every NpcDB.spawns read, by id; HARNESS.spawnReadsByFrame counts them
--                                  by HARNESS.frameIndex. HARNESS.dropReads counts ItemDB.npcDrops'.
--                                  HARNESS.onSpawnRead(npcId) runs inside each read
--
--   HARNESS.mail.letters           letters in the mailbox. A press of Open All takes one; the next goes
--                                  only while the button is on screen, 0.15 s on (section 3.1)
--   HARNESS.openMailbox(), mailTab(n), closeMailbox(), pressX(), clickOpenAll()
--   HARNESS.setControls(style)     "pad" or "keyboard". Blizzard's own hide or show of the button runs
--                                  before our handler, or after it with HARNESS.controlsReversed
--   HARNESS.inboxSecret, HARNESS.openAllSecret   IsVisible and IsShown answer the secret
--   HARNESS.refusedEvents[event]   RegisterEvent answers false for it
--   HARNESS.buttonScriptsInOurCall the button's scripts that ran inside a Show or Hide of ours
--
--   HARNESS.addTrinket(id, facts)  { name, quality, icon, use, usable, cooldown }; cooldown is { start,
--                                  length, enabled, isGlobal } or the secret
--   HARNESS.wear(slot, id), HARNESS.carryTrinket(bag, slot, id), HARNESS.bankTrinket
--   HARNESS.slotItemsRaise, HARNESS.strayLocation, HARNESS.lockdownSecret
--   HARNESS.swapDelay, HARNESS.swapRefused   frames a swap takes after the click, or that it never comes
--   HARNESS.templateRuns           every macro text the template ran
--   HARNESS.attributesWrittenInCombat, HARNESS.attributeWrites, HARNESS.templateAbsent
--
--   HARNESS.forbidden              calls of ours to a function that equips, picks up, uses, runs a macro,
--                                  takes mail, compiles a string or requests item data; the names in
--                                  HARNESS.forbiddenNames. The template's own calls do not count

HARNESS.frameIndex = 0

local function visible(frame)
    while type(frame) == "table" do
        if rawget(frame, "shown") ~= true then
            return false
        end
        frame = rawget(frame, "parent")
    end
    return true
end

-- Professions and areas --------------------------------------------------------------------------------

HARNESS.trade.changing = false
C_TradeSkillUI.IsDataSourceChanging = function()
    if HARNESS.trade.changing == "raise" then
        error("IsDataSourceChanging raised")
    end
    return HARNESS.trade.changing
end

C_Map = C_Map or {}
C_Map.GetAreaInfo = function(areaId)
    HARNESS.areasAsked[#HARNESS.areasAsked + 1] = areaId
    local name = HARNESS.areaNames[areaId]
    if name == "raise" then
        error("GetAreaInfo raised")
    end
    if name == nil then
        return "Area " .. tostring(areaId)
    end
    return name or nil
end

-- QuestieDB ----------------------------------------------------------------------------------------------

local priorBuildQuestie = HARNESS.buildQuestie
HARNESS.buildQuestie = function()
    priorBuildQuestie()
    if not NpcDB then
        return
    end
    local function fact(field)
        return function(npcId)
            local facts = HARNESS.npcFacts[npcId]
            return facts and facts[field]
        end
    end
    NpcDB.minLevel = fact("min")
    NpcDB.maxLevel = fact("max")
    local priorFriendly = NpcDB.friendlyToFaction
    NpcDB.friendlyToFaction = function(npcId)
        local facts = HARNESS.npcFacts[npcId]
        if facts then
            return facts.faction
        end
        return priorFriendly(npcId)
    end
    local priorSpawns = NpcDB.spawns
    NpcDB.spawns = function(npcId)
        HARNESS.spawnReads[#HARNESS.spawnReads + 1] = npcId
        HARNESS.spawnReadsByFrame[HARNESS.frameIndex] = (HARNESS.spawnReadsByFrame[HARNESS.frameIndex] or 0) + 1
        if HARNESS.onSpawnRead then
            HARNESS.onSpawnRead(npcId)
        end
        if HARNESS.spawnRaises[npcId] then
            error("spawns raised")
        end
        return priorSpawns(npcId)
    end
    local priorDrops = ItemDB.npcDrops
    if priorDrops then
        ItemDB.npcDrops = function(itemId)
            HARNESS.dropReads = HARNESS.dropReads + 1
            if HARNESS.dropsRaise then
                error("npcDrops raised")
            end
            return priorDrops(itemId)
        end
    end
end

-- The mailbox ----------------------------------------------------------------------------------------------

local OPEN_ALL_DELAY = 0.15

local mailFrame = CreateFrame("Frame", "MailFrame", UIParent)
local inboxFrame = CreateFrame("Frame", "InboxFrame", mailFrame)
local sendFrame = CreateFrame("Frame", "SendMailFrame", mailFrame)
local openAll = CreateFrame("Button", "OpenAllMail", inboxFrame)
inboxFrame.OpenAllMail = openAll
inboxFrame.shown, openAll.shown = true, true

local function stopOpening()
    HARNESS.mail.wait = nil
    HARNESS.mail.stops = HARNESS.mail.stops + 1
end

local function takeNext()
    local mail = HARNESS.mail
    if mail.letters <= 0 then
        stopOpening()
        return
    end
    mail.letters, mail.taken = mail.letters - 1, mail.taken + 1
    mail.wait = OPEN_ALL_DELAY
end

-- A frame's scripts run when it goes on or off screen, by its own Show or a parent's.
local function setShown(frame, shown, ours)
    local before = visible(openAll)
    frame.shown = shown
    local after = visible(openAll)
    if before ~= after then
        if ours then
            HARNESS.buttonScriptsInOurCall = HARNESS.buttonScriptsInOurCall + 1
        end
        if before then
            stopOpening()
        end
    end
end

for _, frame in ipairs({ inboxFrame, openAll }) do
    rawset(frame, "Show", function(self)
        HARNESS.mail.showCalls = HARNESS.mail.showCalls + 1
        setShown(self, true, true)
    end)
    rawset(frame, "Hide", function(self)
        HARNESS.mail.hideCalls = HARNESS.mail.hideCalls + 1
        setShown(self, false, true)
    end)
    rawset(frame, "IsVisible", function(self)
        if self == inboxFrame and HARNESS.inboxSecret then
            return HARNESS.SECRET
        end
        return visible(self)
    end)
end
rawset(openAll, "IsShown", function(self)
    if HARNESS.openAllSecret then
        return HARNESS.SECRET
    end
    return self.shown
end)
openAll.scripts.OnClick = takeNext

function HARNESS.openMailbox()
    setShown(inboxFrame, true)
    setShown(sendFrame, false)
    setShown(mailFrame, true)
    HARNESS.fire("MAIL_SHOW")
end

function HARNESS.mailTab(tab)
    setShown(inboxFrame, tab == 1)
    setShown(sendFrame, tab ~= 1)
end

-- The window's OnHide calls CloseMail, and MAIL_CLOSED comes inside it.
function HARNESS.closeMailbox()
    setShown(mailFrame, false)
    HARNESS.fire("MAIL_CLOSED")
end

-- The pad's X calls the button's OnClick, whether the button is shown or not.
function HARNESS.pressX()
    if HARNESS.controls == "pad" and visible(inboxFrame) then
        takeNext()
    end
end

function HARNESS.clickOpenAll()
    if visible(openAll) then
        openAll:Click("LeftButton")
    end
end

function HARNESS.setControls(style)
    local old = HARNESS.controls
    HARNESS.controls = style
    if not HARNESS.controlsReversed then
        setShown(openAll, style ~= "pad")
    end
    HARNESS.fire("INPUT_DEVICE_INTERFACE_TRANSITION", style, old)
    if HARNESS.controlsReversed then
        setShown(openAll, style ~= "pad")
    end
end

-- Trinkets --------------------------------------------------------------------------------------------------

INVSLOT_TRINKET1, INVSLOT_TRINKET2 = 13, 14
ITEM_INVENTORY_LOCATION_PLAYER = 0x00100000
ITEM_INVENTORY_LOCATION_BAGS = 0x00200000
ITEM_INVENTORY_LOCATION_BANK = 0x00400000
ITEM_INVENTORY_BAG_BIT_OFFSET = 8

function HARNESS.addTrinket(itemId, facts)
    HARNESS.trinketFacts[itemId] = facts
    if type(facts.name) == "string" and facts.name ~= "" then
        HARNESS.itemNames[itemId] = facts.name
    end
    return itemId
end

function HARNESS.wear(slot, itemId)
    HARNESS.equipped[slot] = itemId
end

function HARNESS.carryTrinket(bag, slot, itemId)
    HARNESS.carried[bag] = HARNESS.carried[bag] or {}
    HARNESS.carried[bag][slot] = itemId
end

local function carriedAt(bag, slot)
    return HARNESS.carried[bag] and HARNESS.carried[bag][slot]
end

function GetInventoryItemsForSlot(slot, into)
    HARNESS.slotItemCalls = HARNESS.slotItemCalls + 1
    if HARNESS.slotItemsRaise then
        error("GetInventoryItemsForSlot raised")
    end
    if slot ~= INVSLOT_TRINKET1 and slot ~= INVSLOT_TRINKET2 then
        return
    end
    for _, worn in ipairs({ INVSLOT_TRINKET1, INVSLOT_TRINKET2 }) do
        if HARNESS.equipped[worn] then
            into[ITEM_INVENTORY_LOCATION_PLAYER + worn] = HARNESS.equipped[worn]
        end
    end
    local bags = ITEM_INVENTORY_LOCATION_PLAYER + ITEM_INVENTORY_LOCATION_BAGS
    for bag, slots in pairs(HARNESS.carried) do
        for place, itemId in pairs(slots) do
            into[bags + bag * 256 + place] = itemId
        end
    end
    if HARNESS.bankTrinket then
        -- The bank itself, one of its bags, and a bank bag that carries the character's flag too.
        into[ITEM_INVENTORY_LOCATION_BANK + 5] = HARNESS.bankTrinket
        into[ITEM_INVENTORY_LOCATION_BANK + ITEM_INVENTORY_LOCATION_BAGS + 2 * 256 + 3] = HARNESS.bankTrinket
        into[bags + ITEM_INVENTORY_LOCATION_BANK + 1 * 256 + 4] = HARNESS.bankTrinket
    end
    if HARNESS.strayLocation ~= nil then
        into[HARNESS.strayLocation] = 1
    end
end

local function cooldownOf(itemId)
    local facts = itemId and HARNESS.trinketFacts[itemId]
    local cooldown = facts and facts.cooldown
    if cooldown == HARNESS.SECRET then
        return HARNESS.SECRET, HARNESS.SECRET, HARNESS.SECRET, HARNESS.SECRET
    end
    if not cooldown then
        return 0, 0, 1, false
    end
    return cooldown[1], cooldown[2], cooldown[3], cooldown[4] == true
end

function GetInventoryItemCooldown(_, slot)
    return cooldownOf(HARNESS.equipped[slot])
end

C_Container.GetContainerItemCooldown = function(bag, slot)
    local start, length, enabled = cooldownOf(carriedAt(bag, slot))
    return start, length, enabled
end

local priorItemInfo = C_Container.GetContainerItemInfo
C_Container.GetContainerItemInfo = function(bag, slot)
    local info = priorItemInfo(bag, slot)
    local itemId = carriedAt(bag, slot)
    local facts = itemId and HARNESS.trinketFacts[itemId]
    if not facts then
        return info
    end
    info = info or {}
    info.itemID, info.itemName = itemId, facts.name
    info.iconFileID, info.quality = facts.icon, facts.quality
    return info
end

C_PlayerInfo.CanUseItem = function(itemId)
    local facts = HARNESS.trinketFacts[itemId]
    if not facts or facts.usable == nil then
        return true
    end
    return facts.usable
end

local priorItemSpell = C_Item.GetItemSpell
C_Item.GetItemSpell = function(itemId)
    local facts = HARNESS.trinketFacts[itemId]
    if facts then
        if facts.use then
            return facts.use, 14530
        end
        return nil
    end
    return priorItemSpell(itemId)
end

local priorIconById = C_Item.GetItemIconByID
C_Item.GetItemIconByID = function(itemId)
    local facts = HARNESS.trinketFacts[itemId]
    if facts then
        return facts.icon
    end
    return priorIconById(itemId)
end

local priorLockdown = InCombatLockdown
function InCombatLockdown()
    if HARNESS.lockdownSecret then
        return HARNESS.SECRET
    end
    return priorLockdown()
end

-- Never called by us ------------------------------------------------------------------------------------------

HARNESS.forbidden = 0
HARNESS.forbiddenNames = {}
local templateActs = false

local function forbid(container, field)
    local prior = container[field]
    container[field] = function(...)
        if not templateActs then
            HARNESS.forbidden = HARNESS.forbidden + 1
            HARNESS.forbiddenNames[#HARNESS.forbiddenNames + 1] = field
        end
        if type(prior) == "function" then
            return prior(...)
        end
    end
end

C_Macro = C_Macro or {}
C_EquipmentSet = C_EquipmentSet or {}
for _, name in ipairs({ "EquipItemByName", "EquipPendingItem", "EquipCursorItem", "PickupInventoryItem", "PickupItem",
    "UseInventoryItem", "UseItemByName", "RunMacro", "RunMacroText", "TakeInboxItem", "TakeInboxMoney",
    "AutoLootMailItem", "loadstring" }) do
    forbid(_G, name)
end
for _, name in ipairs({ "EquipItemByName", "PickupItem", "RequestLoadItemData", "RequestLoadItemDataByID" }) do
    forbid(C_Item, name)
end
forbid(C_Container, "PickupContainerItem")
forbid(C_Container, "UseContainerItem")
forbid(C_EquipmentSet, "UseEquipmentSet")

-- What the template's click ends in. A swap lands later: the client asks the server.
C_Macro.RunMacroText = function(text)
    HARNESS.templateRuns[#HARNESS.templateRuns + 1] = text
    local slot, itemId = text:match("^/equipslot (%d+) item:(%d+)$")
    if slot and not HARNESS.swapRefused then
        HARNESS.swaps[#HARNESS.swaps + 1] = {
            at = HARNESS.frameIndex + HARNESS.swapDelay, slot = tonumber(slot), itemId = tonumber(itemId),
        }
    end
end
forbid(C_Macro, "RunMacroText")

local function landSwap(swap)
    for bag = 0, 4 do
        for place = 1, 40 do
            if carriedAt(bag, place) == swap.itemId then
                HARNESS.carried[bag][place] = HARNESS.equipped[swap.slot]
                HARNESS.equipped[swap.slot] = swap.itemId
                HARNESS.fire("PLAYER_EQUIPMENT_CHANGED", swap.slot, false)
                return
            end
        end
    end
end

-- InsecureActionButtonTemplate's OnClick: SecureActionButton_OnClick, out of combat only. With no
-- useOnKeyDown of its own the button follows the player's setting, which here says the press.
local function templateClick(self, _, down)
    if HARNESS.playerInCombat then
        return
    end
    local useOnKeyDown = self.attributes.useOnKeyDown
    if useOnKeyDown == nil then
        useOnKeyDown = true
    end
    if (down and true or false) ~= useOnKeyDown then
        return
    end
    if self.attributes.type == "macro" and self.attributes.macrotext then
        templateActs = true
        C_Macro.RunMacroText(self.attributes.macrotext)
        templateActs = false
    end
end
HARNESS.templateClick = templateClick

local priorCreateFrame = CreateFrame
function CreateFrame(frameType, name, parent, template)
    if template == "InsecureActionButtonTemplate" and HARNESS.templateAbsent then
        error("CreateFrame(): Couldn't find inherited node: InsecureActionButtonTemplate")
    end
    local frame = priorCreateFrame(frameType, name, parent, template)
    local register = frame.RegisterEvent
    rawset(frame, "RegisterEvent", function(self, eventName)
        if HARNESS.refusedEvents[eventName] then
            return false
        end
        return register(self, eventName)
    end)
    if template == "InsecureActionButtonTemplate" then
        frame.attributes = {}
        rawset(frame, "SetAttribute", function(self, attribute, value)
            HARNESS.attributeWrites = HARNESS.attributeWrites + 1
            if HARNESS.playerInCombat then
                HARNESS.attributesWrittenInCombat = HARNESS.attributesWrittenInCombat + 1
            end
            self.attributes[attribute] = value
        end)
        rawset(frame, "GetAttribute", function(self, attribute) return self.attributes[attribute] end)
        frame.scripts.OnClick = templateClick
    end
    return frame
end

-- Frames --------------------------------------------------------------------------------------------------------

local priorFrame = HARNESS.frame
function HARNESS.frame(elapsed)
    HARNESS.frameIndex = HARNESS.frameIndex + 1
    priorFrame(elapsed)
    local mail = HARNESS.mail
    if mail.wait and visible(openAll) then
        mail.wait = mail.wait - (elapsed or 0.016)
        if mail.wait <= 0 then
            takeNext()
        end
    end
    local swaps = HARNESS.swaps
    HARNESS.swaps = {}
    for _, swap in ipairs(swaps) do
        if swap.at <= HARNESS.frameIndex then
            landSwap(swap)
        else
            HARNESS.swaps[#HARNESS.swaps + 1] = swap
        end
    end
end

-- The knobs --------------------------------------------------------------------------------------------------------

function HARNESS.resetPhase29()
    HARNESS.trade.changing = false
    HARNESS.areaNames, HARNESS.areasAsked = {}, {}
    HARNESS.npcFacts, HARNESS.spawnRaises, HARNESS.dropsRaise = {}, {}, false
    HARNESS.spawnReads, HARNESS.spawnReadsByFrame, HARNESS.dropReads = {}, {}, 0
    HARNESS.onSpawnRead = nil
    HARNESS.mail = { letters = 0, taken = 0, stops = 0, showCalls = 0, hideCalls = 0, wait = nil }
    HARNESS.inboxSecret, HARNESS.openAllSecret = false, false
    HARNESS.controlsReversed, HARNESS.refusedEvents = false, {}
    HARNESS.trinketFacts, HARNESS.carried, HARNESS.bankTrinket = {}, {}, nil
    HARNESS.wear(INVSLOT_TRINKET1, nil)
    HARNESS.wear(INVSLOT_TRINKET2, nil)
    HARNESS.slotItemCalls, HARNESS.slotItemsRaise, HARNESS.strayLocation = 0, false, nil
    HARNESS.lockdownSecret, HARNESS.templateAbsent = false, false
    HARNESS.swaps, HARNESS.swapDelay, HARNESS.swapRefused = {}, 1, false
    HARNESS.templateRuns = {}
end
HARNESS.controls = "keyboard"
HARNESS.buttonScriptsInOurCall = 0
HARNESS.attributeWrites, HARNESS.attributesWrittenInCombat = 0, 0
HARNESS.resetPhase29()
HARNESS.buildQuestie()
