-- Core/Constants.lua
-- Every tunable number lives here, named, so a client patch that moves one is a
-- one-line change rather than a hunt through a phase calculation (§11.5).

local ADDON_NAME, ns = ...

ns.ADDON_NAME = ADDON_NAME
ns.VERSION = "1.23.3-patch11"

ns.SAVED_VARIABLE = "PersonalAddonDB"
ns.QUARANTINE_KEY = "quarantinedStore"
ns.CHAT_PREFIX = "|cff66ccffPersonalAddon|r: "

ns.CURRENT_SCHEMA_VERSION = 1

-- The five-second rule's length is server behaviour we cannot query, so it is
-- an assumed value recorded in one place (Architecture section 11.5).
--
-- The tick period, energize correlation window and energize ring size are gone
-- with the tick-phase design: this client protects power values, so there is no
-- observable tick. See Architecture section 11.1a.
ns.FSR_WINDOW = 5.0
-- Patch 03 section 4 (decisions D4, D24): the regen tick line's rhythm. WoW Classic's
-- 2-second interval, by the user's decision: a cue for a Classic habit, not a fact
-- about Forever. The game's own ticks cannot be read (power values are secret), so
-- nothing here claims to match them. Do not "correct" this to game data.
ns.FSR_TICK_PERIOD = 2.0

-- UNAVAILABLE (Architecture/20261104-Patch02.md section 4.5): enable found an optional
-- provider missing. Not a fault: no error line, and the provider says so once itself.
ns.FEATURE_STATE = {
    REGISTERED = "REGISTERED",
    DISABLED = "DISABLED",
    ENABLING = "ENABLING",
    ENABLED = "ENABLED",
    UNAVAILABLE = "UNAVAILABLE",
    FAULTED = "FAULTED",
}

-- What an enable returns as its THIRD value to say "unavailable, not failed":
-- return nil, reason, ns.ENABLE_OUTCOME.UNAVAILABLE. A two-value nil, reason keeps
-- meaning a failure, so no feature that predates Patch 02 changes.
ns.ENABLE_OUTCOME = { UNAVAILABLE = "Unavailable" }

ns.DROP_POLICY = {
    SURFACE_AND_FAIL = "SURFACE_AND_FAIL",
    RECYCLE_OLDEST = "RECYCLE_OLDEST",
}

-- onConfigChanged return values (§6.2). RELOAD_REQUIRED is not a failure.
ns.CONFIG_RESULT = {
    APPLIED = "APPLIED",
    RELOAD_REQUIRED = "RELOAD_REQUIRED",
}

-- Three states. UNKNOWN existed to model "the phase estimate is unrecoverable";
-- with no phase to estimate, not-in-window is regenerating. Patch 03 section 4.2
-- adds TICKING: after a window that ends in combat, the line keeps the 2-second
-- rhythm until the next mana-costing cast or the end of the fight.
ns.TRACKER_STATE = {
    REGENERATING = "REGENERATING",
    IN_FSR = "IN_FSR",
    TICKING = "TICKING",
}

-- Enum.PowerType exists on the modern client codebase; 0 is the correct
-- fallback value for mana on every client that lacks it.
ns.POWER_TYPE_MANA = (Enum and Enum.PowerType and Enum.PowerType.Mana) or 0

-- Phase 8 (Architecture/20260927-Phase08.md) ----------------------------------

-- Toasts waiting for a free slot, beyond which a new one is dropped and counted.
ns.TOAST_QUEUE_CAPACITY = 10
-- The toast pool. Equal to the largest maximumVisible the schema allows, so the
-- visible toasts can never exhaust it (section 6.2).
ns.TOAST_POOL_CAPACITY = 5
-- Loot messages waiting for the next frame (section 6.3).
ns.LOOT_INBOX_CAPACITY = 20
-- Loot deliveries per session whose stack is read, to check that no Blizzard Lua
-- raised them (section 6.5).
ns.STACK_CHECK_DELIVERIES = 20
-- Skills window rows: two professions, three weapon slots and Defense fit in six.
ns.SKILL_ROW_CAPACITY = 8
-- How long a sale may take to settle before it is reported as it stands (7.2).
ns.VEND_SETTLE_SECONDS = 3
-- Blizzard's own Skills tab keeps this as a file-local, so it cannot be read by
-- name (Camelot/SkillsFrame.lua:34).
ns.DEFENSE_SKILL_LINE = 95
-- The icon Blizzard's pet bar uses for Defensive on this client (PetActionBar.lua:3).
ns.DEFENSE_ICON = "Interface\\Icons\\Ability_Defend"

-- Phase 9 (Architecture/20261002-Phase09.md) ----------------------------------

-- Diagnostics: UI loads kept in PersonalAddonDiagnostics, fault notes kept per UI
-- load, and the length each note is cut to (section 3.3).
ns.DIAGNOSTICS_FORMAT_VERSION = 1
ns.DIAGNOSTICS_SESSION_CAPACITY = 5
ns.DIAGNOSTICS_FAULT_NOTE_CAPACITY = 8
ns.DIAGNOSTICS_FAULT_NOTE_LENGTH = 300
-- The client's threat scale: 2 and 3 mean the unit is the mob's current target.
-- A client fact, not a preference (GAPBugs01 section 3.6).
ns.TANKING_STATUS = 2
-- Status 3: the unit is the mob's target and holds the most threat; 2 is its target
-- while someone else out-threatens it. Tank colours tell them apart (Patch 03
-- section 5.2).
ns.SECURELY_TANKING_STATUS = 3
-- Status 1: your threat is above the tank's and the mob is not on you yet. A
-- client fact (Phase 11 section 3).
ns.ABOUT_TO_PULL_STATUS = 1
-- Every eighth nameplate sweep asks whether this is an addon-restricted map: once
-- every two seconds at the default interval (section 4.2).
ns.RESTRICTION_SAMPLE_EVERY = 8
-- A refusal storm: this many refusals within this many seconds. Twenty is far
-- above any one panel change (a handful at most) and far below the 2026-10-02
-- storm's eight a second (section 6.2).
ns.STORM_REFUSALS = 20
ns.STORM_WINDOW_SECONDS = 10
ns.STORM_FUNCTION_CAPACITY = 16

-- Phase 11 (Architecture/20261005-Phase11.md) ---------------------------------

-- The threat panel's row pool, built at enable. Above the largest maximumRows the
-- schema allows (10), so no setting can exhaust it during a fight (section 5.5).
ns.THREAT_ROW_CAPACITY = 16

-- Phase 12 (Architecture/20261006-Phase12.md) ---------------------------------

-- The groups of the settings window's list. A feature names its group in its
-- registration, as settingsPage: they were the pages of the Options menu, and the
-- window's tabs, before Phase 31 gave each feature a page. One that names none is
-- under General.
ns.SETTINGS_PAGE = {
    GENERAL = "General",
    COMBAT = "Combat",
    NAMEPLATES = "Nameplates",
    BAGS_AND_LOOT = "BagsAndLoot",
    CONSUMABLES = "Consumables",
    QUESTS = "Quests",
    -- Phase 23 section 8.2: auction prices, the recipe index and item advice.
    TRADE = "Trade",
    -- Phase 31 section 7.3: the countdown and the camera.
    FLIGHTS = "Flights",
}
-- After every declared settingsOrder, so an unplaced feature sorts last, in
-- registration order.
ns.SETTINGS_UNPLACED_ORDER = 1000

-- Phase 13 (Architecture/20261009-Phase13.md) ---------------------------------

-- The windows the preview knows, and the places on screen they are drawn in
-- (section 2.2). The static table that maps one to the other lives in
-- Core/Preview.lua; these are the names both it and the features use.
ns.PREVIEW_PANEL = {
    THREAT_PANEL = "ThreatPanel",
    DAMAGE_BREAKDOWN = "DamageBreakdown",
    EQUIPPED_SKILLS = "EquippedSkills",
    TOASTS = "Toasts",
}
ns.PREVIEW_GROUP = {
    PLAYER_FRAME = "PlayerFrame",
    BAGS = "Bags",
    SCREEN = "Screen",
}
-- Which window the player-frame group shows before anything has been adjusted.
-- The threat panel: it has the most geometry to set, and it is the one Phase 13
-- exists for (section 2.5).
ns.PREVIEW_INITIAL_FOCUS = ns.PREVIEW_PANEL.THREAT_PANEL
-- Above Blizzard's settings window, which is HIGH (section 3.1).
ns.PREVIEW_STRATA = "DIALOG"
-- The skills window's preview draws a fixed six rows. Its live height is what
-- you have equipped, behind reads that can be withheld, and width is what this
-- phase adjusts (section 5.4).
ns.PREVIEW_SKILL_ROWS = 6
-- Two samples: enough to show the stacking, few enough that the default
-- maximumVisible of 3 leaves a slot free, so the first real toast evicts
-- nothing (section 5.5).
ns.PREVIEW_TOAST_SAMPLES = 2

-- The threat panel's narrowest width: 10% under the player frame's health bar.
-- That bar is 124 x 20, declared in XML at
-- Blizzard_UnitFrame/Mainline/PlayerFrame.xml lines 124 and 173 and resized
-- nowhere in Lua, so 124 * 0.9 rounds to 112 (section 6.1, decision D7). The
-- fact about Blizzard's bar is in the patch check's register as
-- PLAYER-HEALTH-BAR-WIDTH, because this number is only right while it holds.
ns.THREAT_PANEL_MINIMUM_WIDTH = 112
ns.THREAT_PANEL_MAXIMUM_WIDTH = 400
-- A CONSEQUENCE of the line above, not a judgement about how narrow a bar may
-- usefully be: at the minimum width, with the level tag shown, this is what is
-- left for the bar.
ns.THREAT_BAR_MINIMUM = 22
-- Below this much bar the mob name is hidden rather than truncated to nothing.
-- Roughly six characters at GameFontHighlightSmall. A legibility floor, not a
-- preference (section 6.3, decision D8).
ns.THREAT_NAME_MINIMUM_BAR = 40

-- The skills window's width bounds. The minimum is padding, icon, gap and the
-- least the rank text can have; the maximum is generous for
-- "Blacksmithing 300 / 300" (section 6.1).
ns.SKILL_PANEL_MINIMUM_WIDTH = 74
ns.SKILL_PANEL_MAXIMUM_WIDTH = 240
ns.SKILL_TEXT_MINIMUM = 44

-- Phase 14 (Architecture/20261010-Phase14.md) ---------------------------------

-- The floor on a health bar's height, in pixels. It bounds the RESULT where
-- barHeightFraction bounds the intent: 30% of the smallest base Blizzard can
-- produce (8px, the Classic style at Small scale) is 2.4px, which is a line and
-- not a bar (section 5.3).
ns.MINIMUM_BAR_PIXELS = 4

-- Phase 15 (Architecture/20261010-Phase15.md) ---------------------------------

-- One label per nameplate -- a guild for a player, a role for a friendly NPC since
-- Phase 20 -- from our own pool. Bounded by the client's nameplate cap, which Phase
-- 2 already assumes bounds the tracked set. Exhaustion means the cap is wrong and is
-- reported, never absorbed (Phase 15 section 4.6). 48 was guilds alone; with roles
-- nearly every friendly plate in a city carries one, and 70450's sessions tracked
-- up to 40 plates at once (Phase 20 section 7.6).
ns.PLATE_LABEL_POOL_CAPACITY = 64
-- The guild line's size, in points. Absolute rather than a share of Blizzard's,
-- because the widget is ours and nothing else writes it (section 4.4).
ns.GUILD_FONT_MINIMUM = 6
ns.GUILD_FONT_MAXIMUM = 16
ns.GUILD_FONT_DEFAULT = 10
-- Pixels between the health bar's bottom edge and the guild line.
ns.GUILD_LABEL_GAP = 1
-- The guild line is secondary, and the faded white is what says so -- which is
-- why there are no brackets around the name (section 4.3).
ns.GUILD_LABEL_ALPHA = 0.7
-- Phase 18 section 2: the outline is what keeps the line legible at that alpha
-- over a bright nameplate, so the two belong together rather than as two
-- switches. THICKOUTLINE is not used: at GUILD_FONT_MINIMUM it leaves almost no
-- letter. Whether this client's SetFont accepts the flag at all is an in-game
-- fact -- the flags argument is typed TBFFlags and nothing in the UI export
-- defines that type -- so SetFont's success return is read rather than assumed.
ns.GUILD_LABEL_OUTLINE_FLAG = "OUTLINE"

-- Phase 16 (Architecture/20261011-Phase16.md) ---------------------------------

-- The macro kinds, and the order a name collision is settled in: the first kind
-- here that holds a name keeps it (section 5.5). Heal leads because it is the one
-- that matters in a fight.
ns.MACRO_KIND = {
    HEAL = "HealMacro",
    BANDAGE = "BandageMacro",
    FOOD = "FoodMacro",
    WATER = "WaterMacro",
}
ns.MACRO_KIND_ORDER = {
    ns.MACRO_KIND.HEAL,
    ns.MACRO_KIND.BANDAGE,
    ns.MACRO_KIND.FOOD,
    ns.MACRO_KIND.WATER,
}

-- What a bag item can be. Only these five reach a macro body (section 4.1).
ns.CONSUMABLE_KIND = {
    FOOD = "Food",
    DRINK = "Drink",
    HEALING_POTION = "HealingPotion",
    HEALTHSTONE = "Healthstone",
    BANDAGE = "Bandage",
}

-- The spells whose localized names identify an item's use effect. The IDs are
-- ours; every name comes from the client, so the classifier works in any locale
-- (section 4.1).
ns.CONSUMABLE_REFERENCE_SPELLS = {
    food = 433,
    drink = 430,
    healingPotion = 439,
    wellFed = 19705,
}

-- The 15 Classic healthstones. Matched by ID because their use spells carry a
-- different name at each tier, and because they count as summoned by kind.
ns.HEALTHSTONE_ITEMS = {
    [5512] = true, [19004] = true, [19005] = true,
    [5511] = true, [19006] = true, [19007] = true,
    [5509] = true, [19008] = true, [19009] = true,
    [5510] = true, [19010] = true, [19011] = true,
    [9421] = true, [19012] = true, [19013] = true,
}

-- Consumable-class items only, and emptied rather than evicted one at a time: a
-- scan sees about 100 slots, so overflow means something unusual is carried, not
-- that the cache is the wrong size (Phase 12 audit finding 4).
ns.CLASSIFICATION_CACHE_CAPACITY = 128

-- How long after entering the world the feature waits for the client to report
-- this character's macros before giving up and maintaining only what it finds by
-- name (section 5.3).
ns.MACROS_KNOWN_TIMEOUT = 60

-- Added to a cooldown's remaining time before re-planning, so the timer fires
-- after the client has cleared it rather than on the same tick (section 5.7).
ns.COOLDOWN_TIMER_SLACK = 0.2

-- Retries back off without jitter: one client, and nothing contends for the
-- write (section 5.2).
ns.MACRO_RETRY_FIRST_DELAY = 2
ns.MACRO_RETRY_MAXIMUM_DELAY = 30
ns.MACRO_RETRY_LIMIT = 20

-- A macro name the client will accept. 16 pending spike S7 (section 7).
ns.MACRO_NAME_MAXIMUM = 16

-- The question-mark icon the Macros window itself defaults to. With #showtooltip
-- the button shows the chosen item anyway (section 4.4).
ns.MACRO_DEFAULT_ICON = 134400

-- A macro body is at most this long (Blizzard_MacroUI.xml:123). The longest body
-- this feature plans is under 80, so the bound is a guard, not a budget.
ns.MACRO_BODY_MAXIMUM = 255

-- Action slots to look through when asking whether a macro sits on a bar
-- (Phase 16 section 2.9). Six pages of twelve, plus the override and special
-- ranges, is 120 on this client: NUM_ACTIONBAR_PAGES * NUM_ACTIONBAR_BUTTONS
-- (ActionButtonUtil.lua:2-5) covers the pages, and the conventional total covers
-- the rest. Read out of combat only, once per rebuild, like the bag scan.
ns.ACTION_SLOT_MAXIMUM = 120

-- Phase 17 (Architecture/20261011-Phase17.md) ---------------------------------

-- Shared empty list, returned where a caller must get a table it may read but
-- never keep. One table rather than one per miss.
ns.EMPTY_LIST = {}

-- The same idea for the claim shape the bridge answers with (Phase 19 section 3).
-- answered is false, so a caller that gets this one caches nothing.
ns.EMPTY_CLAIM_SHAPE = {
    claims = ns.EMPTY_LIST,
    extraNpcIds = ns.EMPTY_LIST,
    rowsBySlot = { [1] = 0, [2] = 0, [3] = 0, [4] = 0, [5] = 0, [6] = 0 },
    answered = false,
}

-- The QuestieDB contract this addon is written against, and the only data flavour
-- its answers mean anything for (section 2.3). RequireContract is a range check, so
-- asking for 3 keeps working as QuestieDB adds to it; the flavour gate is the one
-- RequireContract cannot do, and seven flavour TOCs sit in that folder.
ns.QUESTIE_REQUIRED_CONTRACT = 3
ns.QUESTIE_REQUIRED_FLAVOR = "Forever"

-- The one line a missing or unusable QuestieDB prints per UI load, whichever feature
-- asks first (Architecture/20261104-Patch02.md section 4.4).
ns.QUESTIE_UNMET_NOTICE_KEY = "questiedb:unmet"

-- Entities cached per id for the UI load. QuestieDB's data is baked into a TOC and
-- static for the session, so nothing is invalidated; the cap is there because a
-- session can hover a lot of NPCs (section 2.4).
ns.QUEST_BRIDGE_CACHE_CAPACITY = 256

-- The tooltip block's header. The client's own AVAILABLE_QUEST is preferred, so the
-- header is in the player's locale like every other string this addon draws; this is
-- what it falls back to when that global is not readable (section 3.4).
ns.NPC_QUESTS_HEADER_FALLBACK = "Available Quests"

-- At most this many quest lines on one tooltip, then "+n more". A data defect
-- cannot grow a tooltip without bound (section 3.4).
ns.NPC_QUEST_LINE_CAPACITY = 10

-- The marker above a nameplate (section 4.4). A frame with one anchor and no size
-- is 0x0 and draws nothing, so the size is explicit.
ns.QUEST_MARKER_SIZE = 16
-- Settled by spike SQ1 (section 10.4): all five candidates resolved to real file
-- IDs on this client, so the question was which one MEANS it rather than which one
-- exists. This is the icon the gossip frame puts on an NPC that has a quest for
-- you, which is the same thing a marker says about a mob.
-- The question-mark fallback it replaced is Interface\Icons\INV_Misc_QuestionMark,
-- file ID 134400, still drawn by Features/Toasts.lua.
ns.QUEST_MARKER_TEXTURE = "Interface\\GossipFrame\\AvailableQuestIcon"
-- One marker per plate, sized as the guild label's pool and for the same reason:
-- the client's nameplate cap bounds the tracked set, so exhaustion means the cap
-- assumption is wrong and is reported rather than absorbed.
ns.QUEST_MARKER_POOL_CAPACITY = 48

-- Phase 18 section 3: the marker's default place, a few pixels to the LEFT of the
-- health bar. The anchor is the marker's right edge against the container's left,
-- so a negative offset moves it further out and 0 would butt it against the bar.
-- Phase 17 put it centred above the bar; that placement is NOT reachable from
-- these sliders, which is stated rather than papered over (section 3.1).
ns.QUEST_MARKER_OFFSET_X = -4
ns.QUEST_MARKER_OFFSET_Y = 0
-- Symmetric, because the vertical anchor is now the bar's centre rather than its
-- top. Phase 17's -20..40 encoded "above the bar", which the new anchor retires.
ns.QUEST_MARKER_OFFSET_LIMIT = 40

-- At most this many NPC ids from one quest. A widely-dropped quest item can name
-- a lot of creatures through ItemDB.npcDrops, and one quest should not be able to
-- fill the marker set on its own (section 4.2).
ns.QUEST_TARGETS_PER_QUEST_MAXIMUM = 64

-- Action slots are not involved here; this is the quest log's own index space
-- (section 4.2). GetNumQuestLogEntries' first return bounds it, and its second
-- return is how a short read is noticed.
ns.QUEST_LOG_INDEX_MAXIMUM = 150

-- Phase 19: objective-aware markers (Architecture/20261016-Phase19.md section 2) --------

-- QuestieDB's objectives tuple, by slot. Its Types/General.t.lua:46 types the tuple
-- as {creature[], object[], item[], reputationPair, killCredit[], spell[]} -- slot 4
-- is a SINGLE pair, not a list, which is why rowsBySlot counts it by shape rather
-- than by length (section 3).
ns.QUEST_OBJECTIVE_SLOT = {
    CREATURE_KILL = 1,
    OBJECT = 2,
    ITEM = 3,
    REPUTATION = 4,
    KILL_CREDIT = 5,
    SPELL = 6,
}

-- The order the slots appear in the client's objective list, by default. The
-- published per-quest exceptions live in LibQuestieDB.ObjectiveFirst and move one
-- slot to the front of this order (section 2.2).
ns.QUEST_OBJECTIVE_SLOT_ORDER = { 1, 2, 3, 4, 5, 6 }

-- Which LibQuestieDB.ObjectiveFirst set names which slot. eventObjectiveFirst is
-- absent on purpose: it names a client objective QuestieDB models no row for, so
-- such a quest must fail the count check rather than be reordered (section 2.2).
ns.QUEST_OBJECTIVE_FIRST_FIELDS = {
    { field = "objectObjectiveFirst", slot = 2 },
    { field = "itemObjectiveFirst", slot = 3 },
    { field = "killCreditObjectiveFirst", slot = 5 },
    { field = "spellObjectiveFirst", slot = 6 },
}

-- The client's objective type string for each QuestieDB slot. THE UNVERIFIED TABLE
-- of this phase: the UI export carries a consumer for "progressbar" only, so these
-- five strings come from outside it and /pa quests prints what the client actually
-- returned so one in-game run can correct them (section 2.2, in-game check 1).
ns.CLIENT_OBJECTIVE_TYPE_FOR_SLOT = {
    [1] = "monster",
    [2] = "object",
    [3] = "item",
    [4] = "reputation",
    [5] = "monster",
    [6] = "spell",
}

-- Objective types we know of. A type in here that contradicts its slot is a
-- TypeContradiction; a type that is not in here at all is an UnknownObjectiveType,
-- and they are different diagnoses (section 2.2).
ns.KNOWN_OBJECTIVE_TYPES = {
    monster = true, object = true, item = true, reputation = true,
    spell = true, event = true, player = true, progressbar = true,
}

-- The scope sentinel, as a scalar so a Lua table can be keyed by it: a claim with
-- no client objective behind it is satisfied only by the quest's own completion
-- (section 2.3, audit finding 2).
ns.QUEST_CLAIM_QUEST_LEVEL = 0

-- Phase 19's rare and elite ring (section 4) was retired by Patch 02 section 5: build
-- 1.60.1.70790 turned Blizzard's own nameplate rarity icon back on in this flavour, so
-- the ring's constants went with it.

-- Phase 20 (Architecture/20261021-Phase20.md) --------------------------------------------

-- The breakdown's header line: one GameFontHighlightSmall line above the rows, and
-- the text in the "+N more" row's icon cell (section 3.4).
ns.BREAKDOWN_HEADER_HEIGHT = 12
ns.BREAKDOWN_MORE_FORMAT = "+%d"

-- The merchant visit (section 6.3). Half a second of lag on a toast nobody waits for,
-- against two cheap reads a second while trading. The settle is over three times
-- Phase 8's measured 0.29 s, so a sale clicked just before walking away is paid
-- before the money is read. The maximum bounds the poll if the interaction read
-- never answers "left".
ns.MERCHANT_VISIT_POLL_SECONDS = 0.5
ns.MERCHANT_VISIT_SETTLE_SECONDS = 1.0
ns.MERCHANT_VISIT_MAXIMUM_SECONDS = 600

-- NPC role texts kept on our side of the bridge, with "has none" cached too: the
-- quest bridge's size, for the same reason (section 7.4).
ns.NPC_ROLE_CACHE_CAPACITY = 256

-- Patch 02 (Architecture/20261104-Patch02.md) ---------------------------------------------

-- Who created a frame that listens to what a sort delivers inside the call, read
-- from ScriptRegion:GetSourceLocation (section 3.3). Words only: any listener that
-- is not ours holds the sort whatever these say (decision D1). Matched without
-- regard to case, after backslashes become forward slashes.
ns.BLIZZARD_SOURCE_ROOTS = { "interface/framexml/", "interface/sharedxml/", "interface/gluexml/" }
-- A Lua pattern matched against the lower-cased location. Its two position captures
-- bracket the addon's folder, which is then cut from the ORIGINAL string, so the name
-- keeps the case the client gave it ("QuestieTrace", not "questietrace").
ns.ADDON_FOLDER_PATTERN = "interface/addons/()[^/]+()/"
ns.BLIZZARD_FOLDER_PREFIX = "blizzard_"

-- What a left-aligned nameplate name is set to (section 8).
ns.NAME_ALIGN_JUSTIFY = "LEFT"

-- Phase 21 (Architecture/20261112-Phase21.md) --------------------------------------------

-- Upkeep's own preview window, in a group of its own so it is drawn beside the threat
-- panel's samples rather than taking turns with them (section 6.3).
ns.PREVIEW_PANEL.UPKEEP = "Upkeep"
ns.PREVIEW_GROUP.UPKEEP = "Upkeep"

-- Countdowns are whole seconds, so a fifth of a second never skips a number (section 6.4).
ns.UPKEEP_TICK_SECONDS = 0.2
-- The roster's bound. One more is requested, which is how truncation is noticed (4.1).
ns.UPKEEP_AURA_READ_CAPACITY = 40
-- The client answers a list per weapon slot (section 4.2).
ns.UPKEEP_ENCHANTS_PER_SLOT = 2
-- maximumIcons' largest value, 10, plus the two supply cells (section 6.1).
ns.UPKEEP_CELL_CAPACITY = 12
ns.UPKEEP_ICON_SIZE = 24
-- Wide enough for a four-digit ammo count under the icon.
ns.UPKEEP_CELL_WIDTH = 32
ns.UPKEEP_CELL_HEIGHT = 38
ns.UPKEEP_CELL_SPACING = 2
-- The threat panel's padding, so the two read as one family (decision D7).
ns.UPKEEP_PADDING = 6
-- Between Upkeep and the panel it attaches to (section 6.2): room for both borders since
-- Phase 31 (section 5.5).
ns.UPKEEP_ATTACH_GAP = 8
-- Both combat panels default to this anchorOffsetY on PlayerFrame's corner, so
-- detaching moves nothing in the default layout.
ns.UPKEEP_DETACHED_BASE_Y = 8
-- The server's removal of an aura against our own clock (section 4.4).
ns.UPKEEP_EXPIRY_TOLERANCE_SECONDS = 1.0
-- Reads after the first, when the restriction lifts late after a fight (section 4.4).
ns.UPKEEP_POST_FIGHT_RETRIES = 3
ns.UPKEEP_POST_FIGHT_RETRY_SECONDS = 0.5
-- A hidden aura read out of combat (a PvP match) is retried at most this often (6.4).
ns.UPKEEP_WITHHELD_RETRY_SECONDS = 5
-- The longest the wake timer sleeps, so the panel re-checks at least this often.
ns.UPKEEP_MAXIMUM_WAKE_SECONDS = 300
-- One low-supply toast per supply per minute at most (section 5.3).
ns.UPKEEP_LOW_SUPPLY_COOLDOWN_SECONDS = 60
-- Decision D4's dark red, on a desaturated icon.
ns.UPKEEP_EXPIRED_TINT = { 0.55, 0.06, 0.06 }
-- Red is the threat palette's "on you" (Core/Threat.lua), so red means the same thing.
ns.UPKEEP_AMBER = { 1.0, 0.69, 0.0 }
ns.UPKEEP_RED = { 1.0, 0.25, 0.25 }
ns.UPKEEP_FALLBACK_ICON = "Interface\\Icons\\INV_Misc_QuestionMark"
-- INVSLOT_AMMO and the three weapon slots, WeaponSlot + 1 (premises 93 and 94).
ns.UPKEEP_AMMO_SLOT = 0
ns.UPKEEP_WEAPON_INVENTORY_SLOTS = { 16, 17, 18 }
-- The Soul Shard on Forever: C_Item.GetItemInfoInstant("Soul Shard") answered 6265 on
-- the user's client, 2026-11-12, with icon fileID 134075 (decision D11).
ns.SOUL_SHARD_ITEM_ID = 6265

-- Rare alerts (section 8). Plates added in one frame on entering a city; the alerted
-- creatures remembered; the sound; the plate's own art for each class (premise 96).
ns.RARE_ALERT_PENDING_CAPACITY = 128
ns.RARE_ALERT_MEMORY_CAPACITY = 64
ns.RARE_ALERT_SOUND_KEY = "RAID_WARNING"
ns.RARE_ALERT_ATLAS = {
    Rare = "UI-HUD-UnitFrame-Target-PortraitOn-Boss-Rare-Star",
    RareElite = "nameplates-icon-elite-silver",
}
-- How many alerts /pa rares lists.
ns.RARE_ALERT_RECENT = 5

-- Phase 22 (Architecture/20261122-Phase22.md) --------------------------------------------

-- The two draw-distance settings /pa plates reports, in the order printed (section 7.3).
-- Both are secure on Forever, so they are read and never written; the readout is the
-- only place an unlock would show, because the secure flag is not in the UI export.
ns.PLATE_DISTANCE_CVARS = {
    { name = "nameplateMaxDistance", label = "all plates" },
    { name = "nameplatePlayerMaxDistance", label = "players" },
}

-- Phase 23 (Architecture/20261205-Phase23.md) --------------------------------------------

-- The addon-owned queue every chunked job runs through (section 7.1): at most this many
-- jobs live at once, across every feature.
ns.WORK_QUEUE_CAPACITY = 8

-- The recipe index (section 5): recipes visited per frame in a pass, and in a reagent-index
-- rebuild; the characters and recipes the store keeps.
ns.RECIPES_PER_FRAME = 20
ns.REAGENT_INDEX_RECIPES_PER_FRAME = 200
ns.RECIPE_CHARACTER_CAPACITY = 16
ns.RECIPE_CAPACITY = 6000
ns.RECIPES_FORMAT_VERSION = 1
-- The highest a profession's skill goes on Forever. The user's word (Architecture/PROJECT.md, S26):
-- the client gives only a character's present maximum. The recipe index counts a maximum past it,
-- maximumPastHighest (Architecture/20261231-Patch08.md section 3).
ns.PROFESSION_HIGHEST_SKILL = 300

-- The price store (section 7.3): the most items one snapshot holds, and how far in the
-- future a saved request time may lie before it is taken for a clock change and cleared.
ns.PRICE_ITEM_CAPACITY = 60000
ns.PRICES_FORMAT_VERSION = 1
ns.PRICE_REQUEST_CLOCK_LEEWAY_SECONDS = 60

-- The scan (section 4), from the spike's record (section 3.6). ReplicateItems delivered no
-- event inside the call, so nothing is held back for; rows are 0-based; 400 rows a frame
-- keeps the worst frame near 3.5 ms; the answer came 9.2 s after the request, so the watch
-- gives up after 30 s with no change in the row count; the client's interval is unmeasured
-- beyond 78 s, so a scan is offered every 15 minutes.
ns.SCAN_INLINE_EVENTS = {}
ns.SCAN_INLINE_SET = {}
ns.SCAN_FIRST_ROW_INDEX = 0
ns.SCAN_ROWS_PER_FRAME = 400
ns.SCAN_READ_CAPTURE_ROWS = 20
ns.SCAN_ROW_CAPACITY = 1000000
ns.SCAN_ANSWER_TIMEOUT_SECONDS = 30
ns.SCAN_INTERVAL_SECONDS = 900
ns.SCAN_RESTART_LIMIT = 2

-- The item lines' colours (section 6.4), as red, green and blue.
ns.ITEM_ADVICE_COLOUR = {
    Keep = { 0.40, 0.85, 0.40 },
    Auction = { 1.00, 0.82, 0.00 },
    Vendor = { 0.85, 0.85, 0.85 },
    Detail = { 0.70, 0.70, 0.70 },
}

-- Phase 24: a settings window of our own (Architecture/20261205-Phase24.md section 7.1) -------

-- The list's groups, top to bottom, from ns.SETTINGS_PAGE (Phase 31 section 7.3).
ns.SETTINGS_GROUP_ORDER = {
    { page = ns.SETTINGS_PAGE.GENERAL, label = "General" },
    { page = ns.SETTINGS_PAGE.FLIGHTS, label = "Flights" },
    { page = ns.SETTINGS_PAGE.COMBAT, label = "Combat" },
    { page = ns.SETTINGS_PAGE.NAMEPLATES, label = "Nameplates" },
    { page = ns.SETTINGS_PAGE.BAGS_AND_LOOT, label = "Bags & loot" },
    { page = ns.SETTINGS_PAGE.CONSUMABLES, label = "Consumables" },
    { page = ns.SETTINGS_PAGE.QUESTS, label = "Quests" },
    { page = ns.SETTINGS_PAGE.TRADE, label = "Auction & professions" },
}
-- The height is the least: the window is as tall as its list needs (Phase 31 section 7.2).
ns.SETTINGS_WINDOW_WIDTH = 720
ns.SETTINGS_WINDOW_HEIGHT = 600
ns.SETTINGS_LIST_WIDTH = 168
ns.SETTINGS_LIST_ROW_HEIGHT = 16
ns.SETTINGS_LIST_GROUP_GAP = 3
ns.SETTINGS_FOOTER_HEIGHT = 36
-- The mark beside a changed setting.
ns.SETTINGS_RESET_WIDTH = 36
ns.SETTINGS_WINDOW_STRATA = "HIGH"
ns.SETTINGS_ROW_HEIGHT = 22
ns.SETTINGS_DESCRIPTION_HEIGHT = 14
-- The most lines a description has (Phase 31 decision D20).
ns.SETTINGS_DESCRIPTION_LINES = 6
ns.SETTINGS_INDENT = 18
ns.SETTINGS_SCROLL_STEP = 40
ns.SETTINGS_DEFAULTS_CONFIRM_SECONDS = 4

-- The Options button at the top of the bag-side group (section 5). The origin is the skills
-- panel's default place: its top right at the bag's top left, 4 pixels left.
ns.LAUNCHER_HEIGHT = 18
ns.LAUNCHER_GAP = 8
ns.LAUNCHER_WIDTH = 96
ns.LAUNCHER_ORIGIN_X = -4
ns.LAUNCHER_ORIGIN_Y = 0
ns.LAUNCHER_POLL_SECONDS = 1

-- Phase 25: the craft panel, the Kaydee bridge and reagent zones (Architecture/20261206-
-- Phase25.md section 7.1) -------------------------------------------------------------------

-- The panel beside the profession window (section 5). MEDIUM is the skills window's strata: a
-- Blizzard window that opens over the panel's place is drawn above it.
ns.CRAFT_PANEL_WIDTH = 320
ns.CRAFT_PANEL_STRATA = "MEDIUM"
ns.CRAFT_PANEL_MAX_REAGENTS = 8
-- How often a shown window is compared with what the panel last drew, and how long the panel
-- waits for the recipe index to commit the recipe before it says it is not there.
ns.CRAFT_PANEL_POLL_SECONDS = 1
ns.CRAFT_PANEL_RECIPE_WAIT_SECONDS = 5
-- Frames a redraw waits for item names, and a sell price, the client has not loaded (section 6.2).
ns.ITEM_DATA_RETRY_FRAMES = 30

-- The Kaydee bridge (section 4): the items it remembers, which is the recipe store's own cap;
-- the items asked about in one frame; and the largest price, 100,000 gold, and stack believed.
ns.KAYDEE_CACHE_CAPACITY = ns.RECIPE_CAPACITY
ns.KAYDEE_RESOLVE_PER_STEP = 8
ns.KAYDEE_PRICE_MAXIMUM = 1000000000
ns.KAYDEE_COUNT_MAXIMUM = 1000

-- The zone line on a reagent's tooltip (section 6.3), as red, green and blue.
ns.ZONE_LINE_COLOUR = { 0.6, 0.8, 1.0 }

-- Phase 26: the gold window (Architecture/20261206-Phase26.md section 5.1) -------------------

ns.GOLD_ROWS = 10
-- MEDIUM, as the craft panel's: the profession window, opened beside the auction house on a
-- wide screen, is drawn over it.
ns.GOLD_WINDOW_WIDTH = 440
ns.GOLD_WINDOW_STRATA = "MEDIUM"
-- How often the window looks for the auction house, and a shown one for a change to rank on.
ns.GOLD_POLL_SECONDS = 1
-- Recipes a ranking costs in one frame.
ns.GOLD_RANK_PER_STEP = 100

-- Phase 27: the quest list and the new-in-Forever mark (Architecture/20261210-Phase27.md
-- section 8.1) -------------------------------------------------------------------------------

-- LOW, as Blizzard's objective tracker: a window opened over the list's place is drawn above it.
ns.QUEST_LIST_STRATA = "LOW"
ns.QUEST_LIST_HEADER_HEIGHT = 22
ns.QUEST_LIST_LINE_GAP = 3
ns.QUEST_LIST_BAR_GAP = 2
ns.QUEST_LIST_TAG_PAD = 4
-- The log holds 40 quests (MAXIMUM_NUM_QUESTS_LOG_CAN_ACCEPT); the rows never pass this.
ns.QUEST_LIST_ROW_CAPACITY = 50
ns.QUEST_LIST_LINES_PER_QUEST = 12
ns.QUEST_LIST_SCROLL_STEP = 40
-- The countdown's rhythm, and when a time left turns red.
ns.QUEST_LIST_TIMER_SECONDS = 1
ns.QUEST_LIST_TIME_WARNING_SECONDS = 60
-- The hover poll's rhythm (section 6.5).
ns.QUEST_LIST_HOVER_SECONDS = 0.1
-- The hover's own tooltip: never GameTooltip (D17). Its height is replaced by its text's at
-- each show.
ns.QUEST_LIST_TOOLTIP_WIDTH = 280
ns.QUEST_LIST_TOOLTIP_STRATA = "TOOLTIP"
ns.QUEST_LIST_TOOLTIP_HEIGHT = 40
ns.QUEST_LIST_TOOLTIP_LINES = 12
-- The most lines a title and an objective's words wrap to.
ns.QUEST_LIST_TITLE_LINES = 2
ns.QUEST_LIST_OBJECTIVE_LINES = 3
-- An estimate's average glyph width, as a fraction of the text size, for when the client
-- withholds a measure (GetStringHeight and GetStringWidth are secret-capable; section 6.2).
ns.QUEST_LIST_GLYPH_RATIO = 0.55
-- The dungeon rule (section 5): bridge calls in one frame, the areas one instance may cover,
-- and the instances whose areas are remembered.
ns.QUEST_LIST_MEMBERSHIP_READS_PER_STEP = 24
ns.QUEST_LIST_INSTANCE_AREAS_MAXIMUM = 32
ns.QUEST_LIST_INSTANCE_CACHE_CAPACITY = 8
-- Used when STANDARD_TEXT_FONT does not read as a plain string.
ns.QUEST_LIST_FALLBACK_FONT = "Fonts\\FRIZQT__.TTF"

-- The Classic look (section 6.3), as red, green, blue and, where it has one, alpha.
ns.QUEST_LIST_COLOURS = {
    headerTitle = { 1, 0.82, 0.29 },
    count = { 0.56, 0.54, 0.5 },
    countFull = { 1, 0.25, 0.25 },
    headerLine = { 0.78, 0.59, 0.13, 0.45 },
    headerGradient = { 1, 0.79, 0.19, 0.10 },
    background = { 0.05, 0.05, 0.06 },
    title = { 1, 0.82, 0 },
    objective = { 0.84, 0.82, 0.78 },
    finished = { 0.5, 0.54, 0.5 },
    turnIn = { 0.37, 0.83, 0.42 },
    failed = { 1, 0.25, 0.25 },
    tag = { 1, 0.82, 0.29 },
    tagEdge = { 1, 0.82, 0.29, 0.45 },
    note = { 0.6, 0.58, 0.54 },
    thumb = { 0.55, 0.41, 0.1, 0.9 },
}

-- "New in Forever" (D13): ForeverQuestLog's rule, a source the user chose, not a fact about
-- Forever. ForeverQuestLog/NewQuests.lua says how it was made: generated from client builds
-- 1.60.1.70862 (Forever) and 1.14.0.40618 (Classic); new is above Classic's last quest and not
-- one of Classic's event quests above it. A review must not "correct" these to other data.
ns.QUEST_ORIGIN_CLASSIC_LAST = 9665
ns.QUEST_ORIGIN_CLASSIC_EVENTS = {
    55296, 60860, 60863, 60864, 60865, 60866, 60868, 60870, 61547, 63769,
}
-- Our own texture, drawn by Tools/glyphs/make_quest_mark.py: white, so the escape tints it.
ns.QUEST_ORIGIN_MARK_TEXTURE = "Interface\\AddOns\\PersonalAddon\\Media\\NewQuestMark"
ns.QUEST_ORIGIN_MARK_COLOUR = { 72, 209, 204 }
ns.QUEST_ORIGIN_TOOLTIP_MARK_SIZE = 12

-- The list's preview window, in a group of its own (section 6.6).
ns.PREVIEW_PANEL.QUEST_LIST = "QuestList"
ns.PREVIEW_GROUP.QUEST_LIST = "QuestList"

-- Phase 28: sharing quests by zone (Architecture/20261225-Phase28.md section 8.1) ------------

-- The run's rhythm. A second between pushes: 0.75 was answered eight times in a row. Three
-- seconds for a member's first reply: the slowest of 32 took 0.39 (section 3.1). The wait for
-- an answer to an offer is a setting, answerSeconds.
ns.QUEST_SHARE_TICK_SECONDS = 0.25
ns.QUEST_SHARE_SPACING_SECONDS = 1
ns.QUEST_SHARE_REPLY_SECONDS = 3
-- party1 to party4: everyone in a party but the player.
ns.QUEST_SHARE_PARTY_SLOTS = 4
-- System messages waiting for the next tick. A push draws one line a member.
ns.QUEST_SHARE_INBOX_CAPACITY = 40

-- The client's result strings and what each says about a push (section 4.4), in the order they
-- are tried. Every one the build has for the sharer: 23 that name one player, then 5 that name
-- nobody (whole). The 18 a quest's recipient sees are not here. Names of strings, never their
-- text, so any locale works.
ns.QUEST_SHARE_REPLIES = {
    { global = "ERR_QUEST_PUSH_SUCCESS_S", effect = "Offered" },
    { global = "ERR_QUEST_PUSH_ACCEPTED_S", effect = "Took" },
    { global = "ERR_QUEST_PUSH_DECLINED_S", effect = "Declined" },
    { global = "ERR_QUEST_PUSH_ONQUEST_S", effect = "HasIt" },
    { global = "ERR_QUEST_PUSH_ALREADY_DONE_S", effect = "DidIt" },
    { global = "ERR_QUEST_PUSH_BUSY_S", effect = "Later", reason = "Busy" },
    { global = "ERR_QUEST_PUSH_DEAD_S", effect = "Later", reason = "Dead" },
    { global = "ERR_QUEST_PUSH_TOO_FAR_S", effect = "Later", reason = "TooFar" },
    { global = "ERR_QUEST_PUSH_LOW_LEVEL_S", effect = "Cannot", reason = "LowLevel" },
    { global = "ERR_QUEST_PUSH_HIGH_LEVEL_S", effect = "Cannot", reason = "HighLevel" },
    { global = "ERR_QUEST_PUSH_PREREQUISITE_S", effect = "Cannot", reason = "Prerequisite" },
    { global = "ERR_QUEST_PUSH_CLASS_S", effect = "Cannot", reason = "Class" },
    { global = "ERR_QUEST_PUSH_RACE_S", effect = "Cannot", reason = "Race" },
    { global = "ERR_QUEST_PUSH_LOW_FACTION_S", effect = "Cannot", reason = "Reputation" },
    { global = "ERR_QUEST_PUSH_HIGH_FACTION_S", effect = "Cannot", reason = "Reputation" },
    { global = "ERR_QUEST_PUSH_WRONG_FACTION_S", effect = "Cannot", reason = "Faction" },
    { global = "ERR_QUEST_PUSH_LOG_FULL_S", effect = "Cannot", reason = "LogFull" },
    { global = "ERR_QUEST_PUSH_INVALID_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_DIFFERENT_SERVER_DAILY_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_EXPANSION_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_NEW_PLAYER_EXPERIENCE_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_NOT_GARRISON_OWNER_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_WRONG_COVENANT_S", effect = "Cannot", reason = "NotEligible" },
    { global = "ERR_QUEST_PUSH_NOT_ALLOWED_S", effect = "QuestRefused", whole = true },
    { global = "ERR_QUEST_PUSH_NOT_DAILY_S", effect = "QuestRefused", whole = true },
    { global = "ERR_QUEST_PUSH_NOT_IN_PARTY_S", effect = "PartyRefused", reason = "NotInParty", whole = true },
    { global = "ERR_QUEST_PUSH_CROSS_FACTION_RESTRICTED_S", effect = "PartyRefused", reason = "CrossFaction",
        whole = true },
    { global = "ERR_QUEST_PUSH_TIMER_EXPIRED_S", effect = "Expired", whole = true },
}

-- The summary in chat: titles a group names before "+n more".
ns.QUEST_SHARE_TITLES_SHOWN = 5

-- The box by the bags and the zone list beside it (section 6). The padding is both panels'.
ns.QUEST_SHARE_BOX_WIDTH = 96
ns.QUEST_SHARE_GAP = 2
ns.QUEST_SHARE_PADDING = 4
ns.QUEST_SHARE_BUTTON_HEIGHT = 16
ns.QUEST_SHARE_LINE_HEIGHT = 12
-- The box's place with nothing of the group above it: its top right at the bag's top left.
ns.QUEST_SHARE_OFFSET_X = -4
ns.QUEST_SHARE_OFFSET_Y = 0
ns.QUEST_SHARE_ZONE_ROWS = 20
ns.QUEST_SHARE_ROW_HEIGHT = 16
ns.QUEST_SHARE_LIST_WIDTH = 180
ns.QUEST_SHARE_LIST_STRATA = "HIGH"
ns.QUEST_SHARE_POLL_SECONDS = 1

-- Phase 29: where reagents come from, and the trinket box (Architecture/20261225-Phase29.md section
-- 8.1) ---------------------------------------------------------------------------------------------

-- Where a reagent comes from (section 4). The zones a tooltip names before "+n more"; the creatures
-- that may drop an item before it reads "Drops in many zones" and none of them is read; the creatures
-- read in one frame; the areas read of one creature; and the items whose answer is kept.
ns.ZONES_SHOWN = 5
ns.LOOT_CREATURES_MAXIMUM = 300
ns.LOOT_CREATURES_PER_STEP = 16
ns.LOOT_AREAS_PER_CREATURE_MAXIMUM = 64
ns.LOOT_ANSWER_CAPACITY = 256
-- The area numbers QuestieDB made up, for dungeon wings and continents. The client may use one of
-- them for a real place, so none is ever handed to it (section 3.5; PROJECT.md, Hazards).
ns.QUESTIE_OWN_AREA_FIRST = 9999
ns.QUESTIE_OWN_AREA_LAST = 10999

-- The trinket box and the list beside it (section 6; where the gauge stands since Phase 33). The padding is both
-- panels'; the gap is between neighbours, rows and notes alike.
ns.TRINKET_POLL_SECONDS = 0.2
ns.TRINKET_LIST_ROWS = 12
ns.TRINKET_ROW_HEIGHT = 18
ns.TRINKET_ICON_SIZE = 16
ns.TRINKET_NOTE_HEIGHT = 12
ns.TRINKET_PADDING = 4
ns.TRINKET_GAP = 2
ns.TRINKET_BOX_WIDTH = 96
ns.TRINKET_LIST_WIDTH = 220
ns.TRINKET_LIST_STRATA = "HIGH"

-- Phase 30: flights (Architecture/20261226-Phase30.md section 8.1) ---------------------------------

-- The shape of PersonalAddonFlights.
ns.FLIGHTS_FORMAT_VERSION = 2
-- A flight mount's speed, and the one it changes to on some legs and keeps until it lands (Patch 07 section 3.2).
ns.TAXI_YARDS_PER_SECOND = 30
ns.TAXI_FAST_YARDS_PER_SECOND = 50
-- Frequent Flier, a Legacy talent: the mount flies 20% faster.
ns.FREQUENT_FLIER_SPELL = 1225490
ns.FREQUENT_FLIER_SPEED = 1.2
-- A flight's longest time; the flights a route's time is the average of; the flights in the log (Patch 07 D4, D7).
ns.FLIGHT_LONGEST_SECONDS = 3600
ns.FLIGHT_TIMES_PER_ROUTE = 10
ns.FLIGHT_LOG_CAPACITY = 20
ns.FLIGHT_ROUTES_MAXIMUM = 2000
ns.FLIGHT_STOPS_MAXIMUM = 24
ns.FLIGHT_MAP_NODES_MAXIMUM = 128
-- How often the watch asks whether you fly, and how long it goes on asking on the ground.
ns.FLIGHT_POLL_SECONDS = 0.2
ns.FLIGHT_BOARDING_SECONDS = 10
-- When a stop on the way is behind the mount, in yards (Patch 07 section 5.2): the mount came within the first of these; or
-- within the second, and is the third further off again. With a stop asked for it lands there, so it has to be the fourth
-- further off.
ns.FLIGHT_STOP_REACHED_YARDS = 100
ns.FLIGHT_STOP_SEEN_YARDS = 200
ns.FLIGHT_STOP_LEFT_YARDS = 20
ns.FLIGHT_STOP_MISSED_YARDS = 400
-- A mount lands within 13 yards of its flight point.
ns.FLIGHT_LANDED_YARDS = 100
-- The countdown's box: as wide as the damage breakdown, whose place it takes. With the breakdown off
-- it stands where that would by default, this far above the player frame.
ns.FLIGHT_BOX_WIDTH = 132
-- The most it widens to for two long names, and how wide a letter of the names and a digit of the time are when the
-- client does not measure one.
ns.FLIGHT_BOX_WIDEST = 300
ns.FLIGHT_BOX_LETTER_WIDTH = 6
ns.FLIGHT_BOX_DIGIT_WIDTH = 10
ns.FLIGHT_BOX_HEIGHT = 42
ns.FLIGHT_BOX_PADDING = 6
ns.FLIGHT_BOX_ALONE_UP = 8
-- The camera (section 7.2). It catches up over the first, and takes the second to reach full speed. A
-- turn is over within a degree. A frame longer than a tenth of a second counts as one.
ns.FLIGHT_CAMERA_CATCH_UP_SECONDS = 1.5
ns.FLIGHT_CAMERA_RAMP_SECONDS = 1
ns.FLIGHT_CAMERA_SETTLED_DEGREES = 1
ns.FLIGHT_CAMERA_LONGEST_FRAME_SECONDS = 0.1
ns.FLIGHT_CAMERA_PAD_POLL_SECONDS = 0.1
-- The right stick at full tilt, in degrees a second, when the client's own settings do not read: what
-- the test flight had (section 7.4).
ns.FLIGHT_CAMERA_FULL_STICK = 180

-- Phase 31: the bags' look, and one opacity (Architecture/20261230-Phase31.md section 9.1) -----------

-- The bags' own look, and the one these windows had before it (decision D4).
ns.LOOK = { BAG = "Bag", PLAIN = "Plain" }

local function hex(digits)
    return {
        tonumber(digits:sub(1, 2), 16) / 255,
        tonumber(digits:sub(3, 4), 16) / 255,
        tonumber(digits:sub(5, 6), 16) / 255,
        1,
    }
end

local WHITE = { 1, 1, 1, 1 }
local GOLD, PLAIN_GOLD = hex("FFD100"), { 1.0, 0.82, 0.0, 1 }
local PLAIN_GREY = { 0.62, 0.62, 0.62, 1 }

-- What a colour is for, and what it is in each look: red, green, blue and alpha (section 4). The plain look's are the
-- values the features had in files of their own. Every ink reads on its fill at 4.5 to 1 or better in the bag look;
-- the harness counts it (check L5).
ns.LOOK_COLOURS = {
    Interior = { Bag = hex("1F1E21"), Plain = { 0, 0, 0, 1 } },
    ListFill = { Bag = hex("141312"), Plain = { 0.08, 0.08, 0.08, 0.95 } },
    SelectedFill = { Bag = hex("503C22"), Plain = { 0.40, 0.31, 0.05, 0.95 } },
    -- A button's four states: chosen or ready, not now, at rest, and waiting for the second click.
    LitFill = { Bag = hex("6E5029"), Plain = { 0.22, 0.42, 0.80, 0.95 } },
    LitInk = { Bag = GOLD, Plain = WHITE },
    DimFill = { Bag = hex("2F2A26"), Plain = { 0.12, 0.12, 0.12, 0.70 } },
    DimInk = { Bag = hex("A79C8B"), Plain = PLAIN_GREY },
    RestFill = { Bag = hex("43311A"), Plain = { 0.22, 0.22, 0.22, 0.95 } },
    RestInk = { Bag = hex("F0E6D2"), Plain = WHITE },
    ArmedFill = { Bag = hex("8C1F1F"), Plain = { 0.55, 0.12, 0.12, 0.95 } },
    ArmedInk = { Bag = WHITE, Plain = WHITE },
    -- The Options button by the bags is all button, so in the bag look its window's background shows through it.
    LauncherFill = { Bag = { 0, 0, 0, 0 }, Plain = { 0.22, 0.22, 0.22, 0.95 } },
    LauncherInk = { Bag = GOLD, Plain = WHITE },
    BoxFill = { Bag = hex("6E5029"), Plain = { 0.30, 0.30, 0.30, 1 } },
    TickFill = { Bag = GOLD, Plain = PLAIN_GOLD },
    TrackFill = { Bag = hex("503C22"), Plain = { 0.25, 0.25, 0.25, 1 } },
    ThumbFill = { Bag = hex("997A52"), Plain = { 0.85, 0.85, 0.85, 1 } },
    FieldFill = { Bag = hex("0B0A09"), Plain = { 0.04, 0.04, 0.04, 1 } },
    EditorFill = { Bag = hex("141312"), Plain = { 0.08, 0.08, 0.08, 0.95 } },
    LabelInk = { Bag = WHITE, Plain = WHITE },
    QuietInk = { Bag = hex("C2B8A6"), Plain = PLAIN_GREY },
    HeadingInk = { Bag = GOLD, Plain = PLAIN_GOLD },
    ResetInk = { Bag = hex("D9B36A"), Plain = PLAIN_GOLD },
}

-- The bags' border from the outside in, one pixel each: the user's five colours, then the bag's own shadow (decision
-- D2; PROJECT.md S22). Do not "correct" them to other art.
ns.BORDER_LINES = { "39260A", "6E5029", "997A52", "503C22", "362208", "170F05", "0C0B0C" }
-- How many of them stand outside the window's edge (decision D7).
ns.BORDER_LINES_OUTSIDE = 3
-- How far the border stands off its window, in pixels, right and up. A window's edge is often on exactly half a pixel,
-- where the client rounds the two sides of a line apart; this moves the border off that place, and is not seen
-- (section 3.2; the user's tests 2 and 3).
ns.BORDER_SHIFT = 0.0275
-- What the windows had before, and have while `appearance` is off.
ns.PLAIN_OPACITY = 0.8
-- Between two windows of ours that stand side by side: each border reaches three pixels out (section 5.5).
ns.WINDOW_GAP = 8

-- The countdown's window in the preview, in the player frame's group, and its sample (section 8.2).
ns.PREVIEW_PANEL.FLIGHT_COUNTDOWN = "FlightCountdown"
ns.FLIGHT_SAMPLE_HEADING = "Tarren Mill : Grom'gol"
ns.FLIGHT_SAMPLE_TIME = "4:32"

-- Phase 32: the posture gauge, the runner markers and the fight log (Architecture/20270101-Phase32.md section 11.1) ---

-- PersonalAddonFights: its format, the fights it keeps, and the kinds of creature that have run (section 4.3).
ns.FIGHTS_FORMAT_VERSION = 1
ns.FIGHT_LOG_CAPACITY = 200
ns.RUNNER_KIND_CAPACITY = 200

-- The fight watch: four looks a second, in a fight only, and what it holds of one at most (section 6).
ns.FIGHT_SWEEP_SECONDS = 0.25
ns.FIGHT_MOBS_CAPACITY = 60
ns.FIGHT_RUNS_CAPACITY = 20
ns.FLEE_INBOX_CAPACITY = 10

-- What a mob's emote says as it breaks, "%s" and all, and the type of creature that may (section 3.2). Both are the
-- English client's words (D20).
ns.FLEE_EMOTE = "%s attempts to run away in fear!"
ns.HUMANOID_TYPE = "Humanoid"

-- Choices, and no facts about the game: to be changed by what the fight log shows, never "corrected" to game data
-- (PROJECT.md S30). A mob that joins within the opening belongs to the pull. LOW lights at this fraction of a mob's
-- health. A run lasts this long at least, this long when the distance does not read, and this long at most. Being low
-- on mana lasts until the costliest heal has been affordable for so long.
ns.FIGHT_OPENING_SECONDS = 5
ns.RUNNER_BREAK_HEALTH = 0.25
ns.RUN_SHORTEST_SECONDS = 8
ns.RUN_UNSEEN_SECONDS = 15
ns.RUN_LONGEST_SECONDS = 20
ns.LOW_MANA_OVER_SECONDS = 8

-- A paladin's spells, each by one id of the client's. The ranks are found by that spell's name (section 5.2).
ns.PALADIN_SPELLS = {
    HolyLight = 635,
    FlashOfLight = 19750,
    HolyShock = 1311606,
    HammerOfJustice = 853,
    HammerOfWrath = 24275,
    Judgement = 20271,
    -- Phase 33 section 5.1: what the limit counts on, and what gets the player away.
    LayOnHands = 10310,
    DivineShield = 642,
    BlessingOfProtection = 1022,
    DivineProtection = 498,
    TemplarsBulwark = 1311015,
    BlessingOfFreedom = 1044,
}
-- No spellbook is this long; this only bounds the walk if the client counts wrong.
ns.SPELLBOOK_ENTRIES_MAXIMUM = 400
-- Two items with ranges of 5 and 10 yards, which say how far a mob is without being carried (section 3.2).
ns.REACH_ITEMS = { 8149, 9606 }

-- The gauge's bars while nothing calls for care: at six to none, with mana enough (Phase 33 section 7.1).
ns.GAUGE_DIM = 0.55
ns.PREVIEW_PANEL.POSTURE_GAUGE = "PostureGauge"
ns.PREVIEW_GROUP.POSTURE_GAUGE = "PostureGauge"

-- The markers made at enable: more mobs than this on one player are marked no further (section 8).
ns.RUNNER_MARKER_CAPACITY = 16

-- The log (section 9): the shortest fight it keeps, when it asks the game's meter for the damage taken, as the damage
-- breakdown does, and the lines of its window.
ns.FIGHT_LOG_SHORTEST_SECONDS = 10
ns.FIGHT_METER_SECONDS = { 0.6, 2.0 }
ns.FIGHT_LOG_ROWS = 15

-- Phase 33: ATK, DEF and RUN, the EXECUTE tag, and the gauge's place out of combat (Architecture/20270101-Phase33.md
-- section 13.1) ---

-- What a mob is worth, in points: one is a melee elite of the player's level. By the client's words for a rank; a world
-- boss is beyond any number, and a word that is not here counts as normal. Then what each level above the player's and
-- below it multiplies that by, what mana does, and what being in Hammer of Wrath's reach of death leaves (section 4.1).
-- Choices, as all of this block to the gauge's size: to be changed by what the fight log shows, never "corrected" to
-- game data (PROJECT.md S30).
ns.SCORE_RANKS = { minus = 0.1, normal = 0.3, rare = 0.4, elite = 1, rareelite = 1.25 }
ns.SCORE_ABOVE = 1.2
ns.SCORE_BELOW = 0.9
ns.SCORE_CASTER = 1.5
ns.SCORE_FINISHABLE = 0.25

-- What the player can take with everything ready: five melee elites of the same level, by the user's word (PROJECT.md
-- S31). The gauge's slider starts here. And what each thing that is ready holds of it: they add up to 1 (section 4.2).
ns.FULL_LIMIT = 5
ns.LIMIT_SHARES = {
    health = 0.17, mana = 0.42, lowMana = 0.08, LayOnHands = 0.17, Shield = 0.17, Potion = 0.05, Stun = 0.02,
}
-- A shield that Forbearance keeps back holds this much of its share, for as long as the shields' own words say.
ns.SHIELD_WAITING = 0.5
ns.FORBEARANCE_SECONDS = 50
-- A tool is spent once it has read so for this long: the client sometimes takes the global cooldown for a tool's own. Its
-- own cast, seen no longer ago than the second of these, says it at once. No tool recovers in less than 20 seconds, so
-- until then what reads as a cooldown is that cast's (section 5.2).
ns.TOOL_SETTLE_SECONDS = 2
ns.TOOL_NOTED_SECONDS = 15

-- The gauge (section 7): its size, its bars a column, and the player's health at or under which the first five of DEF's
-- light, from the bottom. RUN stays so long at least, and goes under this share of the limit; its sample lasts five
-- seconds. The colours mean something, so they are the same in both looks.
ns.GAUGE_WIDTH = 96
ns.GAUGE_HEIGHT = 82
ns.DEFENCE_BARS = 6
ns.HEALTH_BARS = { 0.80, 0.65, 0.50, 0.35, 0.20 }
ns.BAILOUT_SHORTEST_SECONDS = 3
ns.BAILOUT_OVER_BELOW = 6 / 7
ns.BAILOUT_SAMPLE_SECONDS = 5
ns.GAUGE_COLOURS = {
    ATK = hex("C2B8A6"), DEF = hex("4DA6FF"), RUN = hex("E61A1A"), BREAK = hex("E69900"),
    EXECUTE = hex("FFE11A"), EXECUTE_BASE = hex("B39B00"), EXECUTE_INK = hex("1F1E21"),
}
-- EXECUTE's background goes from full to nothing in this time, and back in as long (section 8.2).
ns.EXECUTE_PULSE_SECONDS = 0.45

-- The rows of Phase 32's gauge, by which the fights of 1.22 kept their seconds (section 9.1).
ns.FIGHT_LOG_RETIRED_ROWS = { "Pulled", "Pressed", "Overrun", "Running", "RunningPressed" }

-- An item's tooltip in a window of ours (section 11): its width and the most lines it draws; how often its lines are read
-- again, since a cooldown in them counts down; and how long a pointer that rests keeps it.
ns.TIP_WIDTH = 260
ns.TIP_LINES = 30
ns.TIP_REFRESH_SECONDS = 1
ns.TIP_IDLE_SECONDS = 15

-- Patch 09: what a fight is expected to cost, lists that close, and places by the pixel (Architecture/20270101-Patch09.md
-- section 8.1) ---

-- What a point of the gauge's costs the player, of a full health a second, and the seconds it takes to kill, until the
-- log has fights enough to tell: the middle ones of the user's fights of 2027-01-01. And how much of the work on the mob
-- that is being killed each one beside it gets. Choices, as the score's (PROJECT.md S30).
ns.POINT_DAMAGE = 0.0178
ns.POINT_SECONDS = 89
ns.BESIDE_SHARE = 0.4
-- So many of the newest fights teach, and fewer than the second of these teach nothing (section 3.2). A kind of mob is
-- tougher than its rank from so many times its cost on (D5), and casters are compared from so many fights on.
ns.TEACHING_FIGHTS = 50
ns.TEACHING_LEAST = 10
ns.KIND_TOUGH_FROM = 2
ns.CASTERS_LEAST = 3

-- So many of the newest fights stay whatever they cost (D8), and a fight keeps so many of its mobs (section 4.1).
ns.FIGHT_LOG_RECENT = 150
ns.FIGHT_LOG_MOBS = 12

-- The panels at the bottom of the combat windows' group, when more than one shows: the others stand on the first of them
-- (section 7.2).
ns.GROUP_BOTTOM_ORDER = { threatPanel = 1, flightCountdown = 2, damageBreakdown = 3 }

-- A list beside a box closes once the mouse has been off both for so long. It is looked at so often where the box itself
-- looks too seldom (section 5).
ns.LIST_LEAVE_SECONDS = 0.4
ns.LIST_LEAVE_LOOK_SECONDS = 0.2

-- A button for one pixel that is held goes on after the first of these, once every second of them (section 6.4).
ns.NUDGE_DELAY_SECONDS = 0.4
ns.NUDGE_REPEAT_SECONDS = 0.05

-- Patch 10: fights against mobs far under the player's level (Architecture/20270102-Patch10.md section 6) ---

-- A mob worth fewer points than this is low-level: a normal one more than ten levels under the player, an elite more
-- than twenty-one. A fight with one in it teaches nothing. A choice, as the score's (PROJECT.md S30).
ns.LOW_LEVEL_POINTS = 0.1
