# PersonalAddon — project facts

Revised 2027-01-02 (2).

Claude reads this file through an import in `CLAUDE.md`; the auditor (`.github/copilot-instructions.md`)
reads it before every audit. Plans and audits quote the Revised line near their top, so a missed read
shows; bump it with every change. `Architecture/` is pushed to GitHub: keep account, realm, character and
guild names out of this file.

- **Facts:** the client, the UI export, `patch_check.py status` and the code outrank this file, and this
  file outranks Claude's memory. When they disagree, fix the lower-ranked source in the same change.
- **Rules:** README "Rules for Future Development" outranks this file, and this file outranks a plan's
  D-numbered decisions. A decision that departs from a Settled entry updates that entry in the same change.
- **Entries:** one line where possible. Cite a file with a symbol (function, setting, constant), not a line
  number, which moves. A statement about Blizzard's code names the premise that re-checks it.
- **Paths:** a path beginning `Blizzard_` is in the UI export, under
  `_forever_/BlizzardInterfaceCode/Interface/AddOns/`. One beginning with another addon's folder
  (`QuestieDB/`, `!BugGrabber/`) is under the client's `_forever_/Interface/AddOns/`. Every other path
  starts at the repo root.

## Domain
World of Warcraft addon for WoW Forever, controller-first (Gamepad UI), written in Lua 5.1.

| Fact | Where to read it |
|---|---|
| Game type `camelot`, in the `mainline` family | `Tools/config.toml` |
| Client build, export date, accepted build | `python Tools/patchcheck/patch_check.py status` |
| TOC interface | `## Interface` in `PersonalAddon.toc` |
| QuestieDB version and contract | `## Version`, `## X-Contract-Version` in `QuestieDB/QuestieDB_Forever.toc` |
| The client's data tables, such as `SkillLineAbility` | <https://wago.tools/db2>, by build. It is a copy: check it against the client before relying on it (Patch 05, Appendix A) |
| Offline Lua: lupa (Lua 5.1) on Python 3.12 or later | `Tools/requirements.txt`; setup in `Tools/README.md` |

This file records no build, export date or version number: each patch changes them, and a stale one here
would be believed. Read them where the table says.

- Forever is its own game. Classic and Mainline data aren't evidence for it: spell durations, item ids,
  ammo rules, class mechanics, stack sizes, constants. `Blizzard_FrameXMLBase/Camelot/Constants.lua` sets
  `DRUID_BEAR_FORM = 8` and `Blizzard_FrameXMLBase/Mainline/Constants.lua` sets 5;
  `Blizzard_FrameXMLBase.toc` excludes the Mainline file for `camelot`.
- Read the client, the export or the user's `/dump`, or ask. A Forever fact that can't be read offline
  becomes a question to the user or a gated in-game check, never a Classic default. Design examples use
  no Classic spell names.
- Which files load is `Tools/common/load_set.py`'s answer, not a hand reading of TOC tags. Files tagged
  `[AllowLoadGameType mainline]` load on this client.

## Conventions
- Plans are `Architecture/YYYYMMDD-PhaseNN.md` or `Architecture/YYYYMMDD-PatchNN.md`, each audited in a
  sibling `…Audit.md`. A plan records its decisions as D-numbers and answers its audit in an "Audit
  dispositions" section.
- Versions: a phase takes the next minor version and sets `## X-Phase` (Phase 22: `1.12.0`, `X-Phase: 22`,
  `ns.VERSION` `"1.12.0-phase22"`). A patch bumps the third digit and keeps `X-Phase` (Patch 03: `1.12.1`,
  `"1.12.1-patch03"`; Patch 02 D6). `ns.VERSION` is in `Core/Constants.lua`.

## Rules

### Layering
- `Core/` is substrate and loads before `Features/`, because features call `Registry.Register` at file
  scope. TOC order is load order (`PersonalAddon.toc`).
- Client values are read through `Core/ClientRead.lua` (README rule 10). `Tools/lint/secret_lint.py`
  enforces this; an exception needs an entry with its reason in `Tools/lint/secret_lint_allow.txt`.

### Invariants
- README "Rules for Future Development", rules 1–11, bind every design. "Known Exceptions (Kept on
  Purpose)" lists the only exceptions; a design that adds one names it there.
- No design or test may rely on Blizzard's source until `python Tools/patchcheck/patch_check.py status`
  reports `UpToDate` (`Tools/README.md`, "After a client patch"). Until then a plan is marked not buildable.
- A design that relies on Blizzard behaviour adds its premise to `Tools/patchcheck/premises.toml` in the
  same change (README rule 11).
- Accepting a client build (`patch_check.py accept [--reviewed]`) is the user's decision and the user's
  command.
- A faction-dependent design works for both factions, from the client's per-character answer
  (`UnitIsFriend`, `UnitReaction`, `UnitFactionGroup`). This began as Phase 20 D4, for NPC role plates,
  which the user reports working in game (2026-11-28).

## Review checklist
Claude checks a plan against this list before handing it to the auditor, and the auditor checks it again.
README rules 1–11 give the detail.

- **Taint** (rules 1–3, 5–8): Blizzard code calls our code inline, reads a value we wrote, or handles our
  frames, beyond the Known Exceptions. A protected-action refusal attributed to PersonalAddon is a critical
  defect (rule 7).
- **Synchronous events** (rule 9): a client call that changes shared state runs listeners, ours included,
  inside the call.
- **Secret values** (rule 10): a read that bypasses `ClientRead`; arithmetic, comparison or concatenation
  on a value that can be secret; `Withheld` treated as false; no stated behaviour in combat or on
  restricted maps.
- **Premises** (rule 11): reliance on Blizzard code with no register entry, or evidence from a file that
  doesn't load for `camelot`.
- **Hooks** (rule 4): anything but a post-hook, or work above O(1); a nameplate hook runs inside Blizzard's
  draw call.
- **Re-entrancy:** state shared by event handlers, tickers, `OnUpdate` scripts, hooks and our coroutines,
  when one runs inside another.
- **Late data:** data that arrives later by event (uncached item or quest data) with no named event, no
  bound on the wait, or no path for when it never arrives.
- **Deferred work** (rule 5): work deferred to a later frame that bypasses the addon-owned cancellable
  queue, or still runs after its feature is disabled (Phase 21 audit, finding 8).
- **Lifecycle:** no stated state after `/reload`, logout, a loading screen, or disable then enable.
  SavedVariables reach disk only at `/reload`, logout or exit; a crash loses the session's writes.
- **Bounds:** a table keyed by unit, GUID, plate or session with no removal path or cap; a SavedVariable
  with no cap or clear command.
- **Untrusted text:** strings from QuestieDB, other addons, chat or slash arguments reaching a FontString
  except through `EscapeGuard.Neutralize`.
- **Silent degradation:** a refused write, a `Withheld` read, or a feature standing itself down with no
  diagnostics counter or one-time log line.
- **Failure paths:** a client read, write or callback with no branch for raised, refused, `Withheld` or
  nil.
- **Structure:** coupling across module boundaries; abstraction with one caller; an assumption the plan
  relies on without stating it; a hardcoded value that should be a setting, unless a Settled entry fixes
  it.
- **Publication:** account, realm, character or guild names in anything pushed (`Architecture/`,
  `README.md`).

## Hazards
- Docs are not proof of absence. Before calling a client API absent, find a Blizzard caller that runs on
  this client. Phase 4 called `C_Spell.GetSpellPowerCost` missing, and it is present (Phase 20,
  "Corrects"; premise `SPELL-COST-NIL-IS-FREE`).
- In `Blizzard_APIDocumentationGenerated`, `HasRestrictions = true` means refused from tainted code, which
  differs from `IsProtectedFunction`.
- Both item-data events, `ITEM_DATA_LOAD_RESULT` and `GET_ITEM_INFO_RECEIVED`, are synchronous, and
  requesting item data (`C_Item.RequestLoadItemDataByID`) runs Blizzard's listeners inside the caller. Read
  the item cache with a bound instead (Phase 25 D16; premises `ITEM-DATA-LOAD-SYNCHRONOUS` and
  `ITEM-INFO-RECEIVED-SYNCHRONOUS`).
- A character has a first name and a surname, and two characters can share the first. `UnitName` returns both,
  the surname where other clients return the realm (premise `UNIT-NAME-SURNAME`; Phase 26 D18).
- `GetRealmName` answers `""` on Forever: our saved data shows it for every character by 2026-12-20. Blizzard's UI
  developer reported the same change for `GetRealmID`, which answers `0`, and for `C_BattleNet`'s realm fields
  (2026-11-20); nothing of ours calls those. Nothing keys or labels by realm (Patch 06 D1).
- A Creature GUID has seven fields, and the third and fifth differ between two NPCs of one kind (the user's `/dump`,
  2026-12-23). Read only the type and the NPC id, the sixth. `UnitIdentity.NpcIdFor` reads nothing else and says
  the first GUID in a UI load that does not parse; its five callers count them (Patch 06 D3–D6, Phase 32 §6.2).
- A quest under a header collapsed in the quest log does not enumerate by log index; the game's own search expands
  headers first. Expanding one from our code changes the user's log and raises its update inside our call (premise
  `COLLAPSED-HEADERS-HIDE-QUESTS`; Phase 27 D16).
- `C_QuestLog.IsUnitOnQuest` answered `false` for nine of eleven quests that party members were on, and its two
  `true`s were right (the user's run, 2026-12-25). Trust a `true`; a `false` is "not known" (Phase 28 §3.3).
- `QuestLogPushQuest` works from a timer and offers a quest to the whole party. Each other member answers with one
  `CHAT_MSG_SYSTEM` line, within 0.4 s in the user's run of 2026-12-25, naming the member and never the quest. The
  text is secret in dungeons and raids (premises `SYSTEM-TEXT-LOCKDOWN` and `CHAT-LOCKDOWN-COVERS-DUNGEONS`, defined
  in Phase 28 §10; Phase 28 §3).
- Blizzard's objective tracker is the gamepad's quest surface: D-pad up, HUD mode and its actions, binding quest
  items among them. A list of ours is read-only for the pad, and the game hides an empty tracker itself (premises
  `DPAD-UP-NEEDS-SHOWN-TRACKER`, `TRACKER-HIDES-WHEN-EMPTY`; Phase 7 §6.4; Phase 27 D1).
- A click on a button of ours made from `InsecureActionButtonTemplate` runs Blizzard's action code, not ours:
  `/equipslot` from one moved a trinket with the bags open (the user's test, 2026-12-25). It does nothing in combat.
  Never call an equip function ourselves: open bags listen for the item locks (premises `INSECURE-ACTION-BUTTON` and
  `BAGS-LISTEN-FOR-LOCKS`, defined in Phase 29 §10; Phase 29 §3.2).
- `GetInventoryItemsForSlot` keys its table by packed location, not item id, and lists the worn items too (premise
  `ITEM-LOCATION-PACKING`, defined in Phase 29 §10; Phase 29 §3.3).
- A trade skill list update can come with the new profession's name and the old one's recipes. Ask
  `C_TradeSkillUI.IsDataSourceChanging` first, as Blizzard's window does (premise `TRADE-SKILL-LIST-YIELDS`, defined in
  Phase 29 §10; Phase 29 §3.4).
- A write of a client setting runs every `CVAR_UPDATE` listener inside the call, the settings panel's among them, and
  leaves a field of its registry ours (premises `CVAR-UPDATE-SYNCHRONOUS`, `SETTINGS-HEAR-EVERY-CVAR`,
  `CALLBACK-TRIGGER-WRITES-COUNT`, defined in Phase 30 §10; Phase 30 §3.4).
- On the pad the view keeps its direction in flight. `MoveViewLeftStart`, `MoveViewRightStart` and their stops turn it
  from addon code, the stick's directions with it, and a turn goes on until it is stopped. `FlipCameraYaw` turns the view
  alone: the controls stay turned round until `/reload` (the user, 2026-12-26). An addon can read the mount's heading and
  never the camera's (Phase 30 §3.3; Patch 07 §3.1).
- A flight mount flies 30 yards a second. On at least nine legs it changes to 50, and keeps that until it lands; nothing
  in the client's tables says so (the user's flights, 2026-12-26 to 2027-01-01, and other players' times). It is 20%
  faster with the Frequent Flier perk. With that the path tables give a flight's time (Phase 30 §3.2; Patch 07 §3.2,
  A.3).
- `UnitPosition("player")` reads plain in flight: yards north, then yards west, as the client's `TaxiNodes` table has them
  (premise `UNIT-POSITION-ORDER`, defined in Patch 07 §10; Patch 07 §3.3).
- Forever's flight maps open `TaxiFrame`: all three are of the client's taxi system (`UiMap`, `System` 1; the client
  said so of Kalimdor's, 2026-12-26). The newer flight map, `Blizzard_FlightMap`, loads and never opens, so its code is
  no evidence (Phase 30 §3.1).
- The world map's `isUndiscovered` (`C_TaxiMap.GetTaxiNodesForMap`) is `false` for every flight point, both factions' and
  the retired ones' included, so it says nothing (the user's run, 2026-12-27). On the flight map a point that is not
  discovered is of the kind `DISTANT` (`TaxiNodeGetType`; Patch 07 §2.2, §3.4).
- QuestieDB's data is third-party and attacker-reachable: `LibQuestieDB.RegisterCorrection`,
  `RegisterRuntimeCorrection` and `GetRegistrar` are public (`QuestieDB/src/api.lua`).
- Every QuestieDB table read returns a fresh copy (`QuestieDB/src/read/shared.lua`, "Value ownership"):
  cache on our side, never read per nameplate or per frame.
- Keep `IdsByName` and `BuildNameIndex` off per-plate and per-frame paths. `IdsByName` builds the whole
  name index synchronously whenever none exists, and a name correction, which any addon can register,
  drops it. `BuildNameIndexAsync` splits the pass but needs a coroutine we own.
- Read QuestieDB's flavour-resolved enums (`LibQuestieDB.Enum.classKeys`, `.npcFlags`), never literal bits
  or a hand-picked `Enum.byExpansion` entry (Patch 02 §4.3).
- QuestieDB marks neutral creatures, wildlife among them, as friendly to `AH`: they can be fought and looted. Its area
  ids 9999 to 10999 are its own numbers, for wings and continents: never hand one to the client (Phase 29 §3.5).
- A line of one UI unit is not one pixel: on the user's screen a unit is 1.2 pixels, and of five such lines side by side
  one comes out two thick. A frame that ignores its parents' scale, at 768 over the screen's height in pixels, has one
  unit to a pixel (the user's screenshot, 2026-12-30; premise `SCREEN-PIXEL-UNIT`, defined in Phase 31 §11; Phase 31
  §3.2). Where a window's edge stands on exactly half a pixel such lines still come out uneven: the client rounds each
  side of a texture by itself, and `SetRoundLayoutToNearestPixel` does not mend it. Moved by 0.0275 of a pixel they were
  even at every tenth of a pixel (the user's screenshots, 2026-12-30; Phase 31 §5.2). In a scrolled frame a side up to a
  tenth of a pixel from a half can land on the wrong pixel too, always the same one for the same place, so a one-pixel
  line comes out none, one or two thick; in the quest list, whose corner stands between two pixels, one side was 0.3
  off. With the client's rounding off (`SetSnapToPixelGrid(false)`, `SetTexelSnappingBias(0)`) such lines were even at
  every tenth of a pixel, in a scrolled frame that stood on whole pixels (the user's screenshots, 2026-12-31; Patch 08,
  Appendix B).
- `CHAT_MSG_MONSTER_EMOTE` says "%s attempts to run away in fear!" when a mob breaks, with the mob's name beside it and
  no GUID, so two mobs of one name cannot be told apart by it (the user's run, 2027-01-01; premise
  `MONSTER-EMOTE-PAYLOAD`, defined in Phase 32 §10; Phase 32 §3.2).
- `C_Spell.IsSpellUsable` reads plain in combat. Its second answer, that only power is lacking, is all Lua can learn of
  the player's mana there; for Hammer of Wrath its first says whether the target is at 20% health or less (the user's
  run, 2027-01-01; premise `USABLE-SAYS-SHORT-OF-POWER`, defined in Phase 32 §10; Phase 32 §3.3).
- In combat `C_Spell.GetSpellCooldown` keeps `isActive` and `isOnGCD` plain, and
  `C_Spell.GetSpellCooldownDuration(…):IsZero()` is secret (the user's run, 2027-01-01; premise
  `COOLDOWN-ACTIVE-NEVER-SECRET`, defined in Phase 32 §10; Phase 32 §3.3).
- `UnitPowerMax` and `UnitHealthMax` read plain for the player. A mob's `GetUnitSpeed`, and `GetManaRegen`, are secret in
  combat (the user's run, 2027-01-01; Phase 32, Appendix A.2).
- Only casters show a mana bar on Forever (the user, 2027-01-01). The target frame makes the bar for every mob but a
  `minus` one and fills it up to `UnitPowerMax`. In combat a mob's `UnitPowerMax` is hidden, for 4 of 4 mobs of the
  mana kind, and `UnitPowerType` read plain for every mob. So there the kind of power tells a caster alone (the user's
  fights, 2027-01-01; Phase 33 §25; Patch 09 §2.1).
- An addon can tell that the left mouse button is held: `IsMouseButtonDown("LeftButton")` reads plain (the user's run,
  2027-01-01; premise `MOUSE-BUTTON-HELD`, defined in Patch 09 §9; Patch 09 §2.3). A frame of ours that stands on the
  player frame says plainly where it is and whether the mouse is on it (the same day, out of combat; Patch 09 §2.3).
- `C_Spell.IsSpellInRange` and `C_Item.IsItemInRange` read plain on a hostile nameplate in combat (the user's run,
  2027-01-01; Phase 32, Appendix A.2).
- The player's own hidden health lights a frame of ours through `UnitHealthPercent` and a curve, as a mob's does (the
  user's test, 2027-01-01; Phase 33 §3.1).
- A healing potion's cooldown reads plain in combat: `isActive` of `C_Spell.GetItemCooldown`, and the start, length and
  enabled of `C_Container.GetItemCooldown` (the user's test, 2027-01-01; premise `ITEM-COOLDOWN-INFO`, defined in
  Phase 33 §12; Phase 33 §3.3).
- While a spell reads active, `isOnGCD` can be nil: 603 of 12,233 reads in the user's fights. Such a read may be the
  global cooldown, so a spell counts as on its own only when that lasts (the user's run, 2027-01-01; Phase 33 §3.3).
- `C_TooltipInfo`'s lines read plain out of combat. Their texts carry grammar codes (`|4Sec:Sec;`) that a font string
  resolves and chat does not (the user's test, 2027-01-01; premise `TOOLTIP-LINE-FIELDS`, defined in Phase 33 §12;
  Phase 33 §3.4).
- `ConfigStore` writes every default into the saved file at first load (`mergeDefaults`, `Core/ConfigStore.lua`), so a
  changed default never reaches an existing install. Give the setting a new key (Phase 31 §3.4).
- A probe or diagnostic writes to a SavedVariable that is read off disk after `/reload` or logout. Output
  that exists only in chat is not evidence.
- Taint follows the write, and shared frames keep it.
  - A Blizzard method called from our code writes its fields in our name, even when every value is Blizzard's.
    Patch 04 found two in Settings: `SetParentInitializer`'s `parentInitializer` and
    `Settings.CreateSettingInitializer`'s `isSettingElement` (Appendix A.2).
  - A pooled settings row frame hands one row's taint to the next row drawn on it:
    `SettingsListElementMixin:Release` replaces the frame's handle list, and the next `Init` reads it first
    (premises `SETTINGS-ROW-HANDLES-CARRY`, `SETTINGS-ROW-RELEASE-UNREGISTERS`,
    `HANDLE-CONTAINER-UNREGISTER-REPLACES`).
  - A list update that runs tainted stores its data provider tainted, and the next update reads it before
    replacing it (premise `SCROLLBOX-PROVIDER-SWAP-READS-PREVIOUS`). This is read from the code: it is unconfirmed
    in game, and one run argues against the taint outlasting a cleared search (Patch 04, Appendix A.6).
- `patch_check.py check` writes `Tools/patchcheck/reports/<date>-<build>.md`, replacing a report of the same
  day and build. Run after an `accept`, it records the build against itself, so the committed report of the
  review is lost: restore that one from git, and record the re-check in the plan (Phase 23 §21).
- A server hotfix changes what the client answers without a new build, so `patch_check.py status` reads `UpToDate`
  across it. The realm and creature-GUID changes above arrived that way (Patch 06 §2); the diagnostics counters are
  what catches one.

## Workload
- Nameplate sweep: every 0.25 s by default (`defaultSettings.sweepInterval`, `Features/Nameplates.lua`).
  The threat panel sweeps on its own `updateInterval` setting (`Features/ThreatPanel.lua`).
- The fight watch: every 0.25 s, in a fight only (`FIGHT_SWEEP_SECONDS`, `Core/Constants.lua`, from Phase 32).
- The trinket box: every 0.2 s out of combat (`TRINKET_POLL_SECONDS`, `Core/Constants.lua`, from Phase 33).
- Group size: up to `MAX_RAID_MEMBERS` = 40 (`Blizzard_FrameXMLBase/Shared/Constants.lua`).
- The quest log: up to `MAXIMUM_NUM_QUESTS_LOG_CAN_ACCEPT` = 40 quests, and the watch list `MAX_QUEST_WATCHES` = 25
  (`Blizzard_APIDocumentationGenerated/QuestConstantsDocumentation.lua`).
- `PersonalAddonBlockLog` keeps at most 16 records (`BLOCK_LOG_CAPACITY`, `Core/BlockWatch.lua`);
  `PersonalAddonDiagnostics` keeps the last five sessions (`ns.DIAGNOSTICS_SESSION_CAPACITY`,
  `Core/Constants.lua`).
- The fight log: 200 fights (`FIGHT_LOG_CAPACITY`, `Core/Constants.lua`), about 180 KB at the user's 2.7 mobs a fight,
  and 420 KB at most (Patch 10, Appendix A.4).
- The auction house: 63,463 listings, 5,714 items (2026-12-05). A full scan's answer comes about 9 s after the
  request, and reading it costs about 0.5 s of frame time in all (Phase 23 §3.6).

## Verification
- Offline: `python Tools/harness/run.py` (it runs the lint first), `python Tools/lint/secret_lint.py`,
  `python Tools/patchcheck/tests/test_patch_check.py`.
- The harness needs lupa importable by the `python` that runs it (`Tools/README.md`, "Setup").
- A new check proves it bites with a mutation pass: one deliberate breakage at a time, a failing check for
  each, every file restored byte for byte (Phase 22 §14.1, Patch 03 §14.1).
- After any in-game run, read `PersonalAddonDiagnostics`, `PersonalAddonBlockLog` and BugGrabber's log.
  BugGrabber records only the first block per addon per UI load (`!BugGrabber/BugGrabber.lua`, its
  `badAddons` table), and the block log only refusals that name PersonalAddon, so read both before
  concluding "no refusal".
- `/dump` runs insecurely: `DevTools_DumpCommand` calls `forceinsecure()` before it evaluates
  (`Blizzard_SharedXML/Dump.lua`; premise `DUMP-FORCES-INSECURE`). So `/dump canaccessvalue(<expr>)`
  shows what addon code sees.

## Settled
Kept elsewhere and not copied here:
- Blizzard-code premises: `Tools/patchcheck/premises.toml`, re-checked for each client build.
- Features tried and dropped, with phase and build: README, "Tried and Not Possible".
- Features the client already provides: README, "What the Game Already Does".

S-numbers are never reused: a retired entry stays, struck through, with the reason.

| # | Kind | Statement | Evidence |
|---|---|---|---|
| S1 | Decision | The five-second rule's tick line is a fixed 2.0 s rhythm by the user's choice, not a fact about Forever; a review must not "correct" it to game data | Patch 03 §1, D4 and D24 |
| S2 | Declined | Threat cue, auto-repair | Phase 21, D13 (§1.3) |
| S3 | Declined | An enemy-player alert | Phase 22, D6 (§1.3) |
| S4 | Decision | Phase 12 Part B (consumable macros) is on hold, since 2026-10-07. Its stand-ins, DrinkBot and AutoPotion, were uninstalled by 2026-11-28; resuming it is the user's call | Phase 12 §1.1 |
| S5 | Declined | "What to craft next", a pop-up recommending cheap skill-ups | Phase 23, D24 (§1.3) |
| S6 | Decision | The gathering requirements and the skinning rule (Phase 23 App. A, B), the disenchant baseline (App. C) and the reagent zones (App. F) are sources the user chose, not facts about Forever. A review must not "correct" them to Classic data; a contradiction seen in game is evidence, and goes to the user | Phase 23, D2, D10, D23; §20.2 round one, Q4 |
| S7 | Fact | The auction house's fees, from the user's report and check 12's mail: a deposit of 5% of the vendor price for a 2-hour listing, 20% for 8 hours, 60% for 24, minimum 1 copper, refunded when the item sells and kept when it does not; and an auction house cut of 5% of the sale price, rounded down, taken from a sale. Our UI uses the mail's words, "deposit" and "auction house cut" | Phase 23, D8, App. E, §21 "Check 12" (user, 2026-12-05) |
| S8 | Declined | A training reminder when a profession's rank reaches its maximum | Phase 23 §20.2, round one Q5 (user, 2026-12-05) |
| S9 | Decision | PersonalAddon registers nothing in Blizzard's Settings: no pages in Options. While registered, our rows run in our name, and Blizzard's pooled row frames carry that into its Discord rows (its search may too; Patch 04 Appendix A.7, M2), whose restricted `C_Discord.IsUserOAuthed()` is then refused and blamed on us. Settings change in our own window (Phase 24) or by command. A break of `DISCORD-OAUTH-RESTRICTED`, or of a carrier premise (`SETTINGS-ROW-HANDLES-CARRY`, `SETTINGS-ROW-RELEASE-UNREGISTERS`, `HANDLE-CONTAINER-UNREGISTER-REPLACES`, `SETTINGS-SEARCH-READS-PARENT-LINK`, `SCROLLBOX-PROVIDER-SWAP-READS-PREVIOUS`), is a reason to re-examine this, not to reverse it. Pages come back only by the user's call, after a spike shows a search clean with them registered (rule 8) | Patch 04, D1, D12 and Appendix A (user, 2026-12-05; revision 2, 2026-12-06) |
| S10 | Fact | A recipe turns green halfway between its yellow and grey points, which are the client's own (`SkillLineAbility`), not Classic's. The recipe index's `coloursDiffer` counter re-checks it | Patch 05, D2, D3, §16 and Appendix A |
| S11 | Decision | A quest is "new in Forever" by Forever Quest Log's rule, a source the user chose: an id above 9665 that is not one of ten Classic event quests above it (`QUEST_ORIGIN_CLASSIC_LAST`, `QUEST_ORIGIN_CLASSIC_EVENTS`, `Core/Constants.lua`). A review must not "correct" it to other data; a wrong mark seen in game is evidence, and goes to the user | Phase 27, D13 (round one, Q2 A; approved 2026-12-10) |
| S12 | Decision | Quests are shared outside dungeons and raids only: the game hides the replies there, so a refusal cannot be told from an open offer. A break of `SYSTEM-TEXT-LOCKDOWN` or `CHAT-LOCKDOWN-COVERS-DUNGEONS` is a reason to re-examine this | Phase 28, D4 and §10 (user, 2026-12-25) |
| S13 | Decision | The fishing zones are sources the user chose, not facts about Forever: Wowhead's Forever pages for 20 fish, RankedBoost's first five zones for six. A review must not "correct" them to other data; a zone the game contradicts is evidence, and goes to the user | Phase 29, D7 and App. B (user, 2026-12-25) |
| S14 | Decision | A trinket is swapped by the player's click alone: locked in combat, nothing queued for after it | Phase 29, D16 (user, 2026-12-25) |
| S15 | Decision | Open All Mail shows the game's own button and goes when Blizzard fixes X. A break of `MAIL-PAD-HIDES-OPEN-ALL`, `MAIL-PAD-OPEN-ALL-BINDING` or `MAIL-OPEN-ALL-ON-UPDATE` is a reason to try X without it | Phase 29, D11 and §10 (user, 2026-12-25) |
| S16 | Decision | The flight camera's defaults, 20% of the stick's speed and turns up to 15° ignored, and the right stick setting the angle it keeps, are the user's | Phase 30, D11, D13, D15 (user, 2026-12-26) |
| ~~S17~~ | ~~Decision~~ | ~~The first complete flight of a route is its time from then on: never averaged, never replaced, only cleared~~. Retired: the user asked for averages (2026-12-26); S19 | ~~Phase 30, D3 (user, 2026-12-26)~~ |
| S18 | Declined | A landing alert | Phase 30, D9 (user, 2026-12-26) |
| S19 | Decision | A route's time is the average of its last ten complete flights. A route is the flight as picked, not its legs | Patch 07, D4 (user, 2026-12-26) |
| S20 | Decision | The legs on which a flight mount is faster are the user's choice of sources: the user's recorded flights, and other players' published times. A review must not drop one because the client's tables do not show it; a flight that contradicts one is evidence, and goes to the user | Patch 07, D2 and App. A.3 (user, 2026-12-26) |
| S21 | Decision | The angle the flight camera keeps need not be exact: a speed of 1 is taken to be `cameraYawMoveSpeed`, measured to a sixth. A review must not ask for a closer measurement. Controls turned round after a landing, or a view that turns away from the mount's turns, are defects | Patch 07, D16 (user, 2026-12-27) |
| S22 | Decision | The windows' border is five one-pixel lines in the user's colours, outside in: 39260A, 6E5029, 997A52, 503C22, 362208; their background is the bags' own, 1F1E21. A review must not "correct" them to other art. A break of `BAG-BACKGROUND-COLOUR`, `BAG-BORDER-LAYOUT` or `BAG-BORDER-ART` is a reason to ask the user | Phase 31, D2, D3 (user, 2026-12-30) |
| S23 | Decision | One background opacity for every window, and none per window | Phase 31, D9 (user, 2026-12-30) |
| S24 | Decision | Only "Reset everything" turns features on or off. A page's reset leaves its feature's switch alone | Phase 31, D13 (user, 2026-12-30) |
| S25 | Decision | The quest list's tag outlines stay as they are, lines of none to two pixels included. A review must not raise it again; what might even them is in Patch 08, Appendix B | Patch 08, D1 (user, 2026-12-31) |
| S26 | Fact | 300 is the highest a profession's skill goes on Forever, by the user's word. Patch 08's `maximumPastHighest` counter, in the recipe index, re-checks it | Patch 08, D2 (user, 2026-12-31) |
| S27 | Decision | The posture gauge's pips show the style a fight calls for and never mana. Being low on mana moves them, once | Phase 32, D2, D5 (user, 2027-01-01) |
| ~~S28~~ | ~~Decision~~ | ~~The posture table's cells, the LOW marker's 25%, and the seconds of a low, an add and a run are choices, to be changed by what the fight log shows. A review must not "correct" them to game data~~. Retired: Phase 33 has no such table, and the rest is in S30 | ~~Phase 32, D4 to D6, D8, D11 (user, 2027-01-01)~~ |
| S29 | Declined | Rumble or sound for runners and adds; a monster database, but for what S33 allows | Phase 32, D14, D23 (user, 2027-01-01) |
| S30 | Decision | The weights of the gauge's score, the shares of its limit, the health that asks for a bar, RUN's seconds, the LOW marker's 25%, and the seconds of a low, an add and a run are choices, to be changed by what the fight log shows, and so are the numbers the expected cost starts from, and twice the cost as what makes a kind tougher (Patch 09, D2, D5), and the tenth of a point under which a mob is low-level (Patch 10, D1). A review must not "correct" them to game data | Phase 33, D6, D7, D9, D12, D14, D15 (user, 2027-01-01) |
| S31 | Decision | The gauge's limit is five melee elites of the player's level with everything ready, by the user's word. The slider moves it; a review must not "correct" it to what the log shows. The five were elites of 47 to 50 at level 55, 2.2 to 3.0 points. The user keeps 5 until the gauge goes by the expected cost (the user, 2027-01-01; Patch 09, D15) | Phase 33, D4 (user, 2027-01-01) |
| S32 | Decision | RUN is advice to leave, in one step that stays still: no flash, blink, fade or sound | Phase 33, D3 (user, 2027-01-01) |
| S33 | Decision | What a fight is expected to cost is told by the player's own fights in the log, but for those with low-level mobs, and how tough a kind of mob is by those in which it was alone. Creature ids, no names, and no other monster data. The gauge follows it only by a phase of its own | Patch 09, D1, D2, D5 (user, 2027-01-01); Patch 10, D2 (user, 2027-01-02) |
| S34 | Decision | − and + move a place by one pixel of the screen, and the slider by whole units | Patch 09, D13 (user, 2027-01-01) |
| S35 | Decision | The combat windows' group, from the top: the trinkets; the gauge in a fight and the Fight log button out of one; the threat panel, the damage breakdown or the flight countdown. Each has its left edge on that of the one under it | Patch 09, D16 (user, 2027-01-01) |
