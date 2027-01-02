# PersonalAddon

<p align="center">
  <img src="Images/logo.png" alt="PersonalAddon Logo" width="220" />
</p>

A modular, controller-first quality-of-life addon developed for World of Warcraft Forever (API 1.60.1). It was built during the beta and has been maintained against the live client since build 1.60.1.70790. PersonalAddon selectively cherry-picks essential features from larger interface suites and rebuilds them natively to match the client's visual language and execution model. It is designed specifically for, and tested against, Blizzard's Gamepad UI (Alpha).

---

## Table of Contents

- [Installation](#installation)
- [Core Features](#core-features)
  - [Settings Window](#settings-window)
  - [Combat](#combat)
  - [Nameplates](#nameplates)
  - [Bags & Loot](#bags--loot)
  - [Consumables](#consumables)
  - [Quests](#quests)
  - [Auction & Professions](#auction--professions)
  - [Flights](#flights)
  - [Developer & Preview Tools](#developer--preview-tools)
- [Command Reference](#command-reference)
- [Troubleshooting & Known Issues](#troubleshooting--known-issues)
- [What the Game Already Does](#what-the-game-already-does)
- [Tried and Not Possible](#tried-and-not-possible)
- [Rules for Future Development](#rules-for-future-development)
  - [Known Exceptions (Kept on Purpose)](#known-exceptions-kept-on-purpose)
  - [To Trace How Taint Reached a Refusal](#to-trace-how-taint-reached-a-refusal)
- [Development](#development)
- [Credits](#credits)
- [License](#license)

---

## Installation

1. Download or clone this repository:
   ```bash
   git clone https://github.com/perceptum/PersonalAddon.git
   ```
2. Place the `PersonalAddon` directory inside your client's addon directory:
   ```text
   _forever_/Interface/AddOns/PersonalAddon/
   ```
3. Optional, for the NPC quest tooltips, the quest markers, NPC roles and the zones of looted reagents: install **QuestieDB**. It is a separate addon, and an addon manager may install Questie without it (the live launch's update removed it). Questie itself is not needed. `/pa quests` reports whether QuestieDB is usable.
4. Launch the game and verify that **PersonalAddon** is checked in the AddOns menu.

Settings live in PersonalAddon's own window ([Settings Window](#settings-window)): open your bags and click **Options**, above the skills window beside them, or type `/pa options`. The window is mouse-only. `/pa get <feature>` and `/pa set <feature> <key> <value>` still work from chat, `/pa status` lists the features, and `/pa on <feature>` and `/pa off <feature>` turn one on or off. PersonalAddon has no pages in Blizzard's Options ([Patch 04](Architecture/20261205-Patch04.md)).

---

## Core Features

### Settings Window

| Settings window | Boxes beside the bags |
| :---: | :---: |
| <img src="Images/settings_window.png" alt="The settings window: the features in a list with on/off boxes, and the page of the one that is open" width="560" /> | ![Options button, skills window, threat role switch and auction scan box beside the bags](Images/menu_bar.png) |
| *The features on the left, with their on/off boxes, and the page of the one that is open. This Size is not the default, so it has a "reset" at the end of its row.* | *From the top: Options, skills, role switch, auction scan.* |

- **One Window for Every Setting ([`Features/SettingsWindow.lua`](Features/SettingsWindow.lua)):**
  Open your bags and click **Options**, the slim box at the top of the group beside them: above the skills window, or in its place when that is off. `/pa options` opens and closes it too. The list on the left has every feature under its group: General, Flights, Combat, Nameplates, Bags & loot, Consumables, Quests, and Auction & professions. A feature's box turns it on or off, and its name opens its page: what it does, and its settings. The name of a feature that is off is dim, and its page says so, or says why a feature that is on cannot run. A change applies at once, as `/pa set` does, and `/pa set` typed while the window is open moves its control.
  - **Colours:** click a colour's swatch for red, green and blue sliders from 0 to 255 and a hex box, which takes `ff4040` or `#FF4040`. Enter applies the hex; Esc puts the stored colour back.
  - **Places:** a slider that says where a window stands has **−** and **+** at its ends. A click on one moves the window by one pixel of your screen, and holding it goes on moving it. The slider itself moves in whole units, which are more or less than a pixel as your UI scale has it.
  - **Preview:** *Show all windows for adjusting*, at the bottom of every page, shows every window with sample contents. While it is on, adjusting a window's setting shows that window. A fight turns it off.
  - **Defaults, three ways:** a setting that is not at its default has a small *reset* at the end of its row. **Reset this page**, at the bottom, puts back the page's settings and leaves the feature on or off as it is. **Reset everything**, on the Appearance page, puts back every setting in the window, and turns each feature on or off as a fresh install has it. Both buttons ask for a second click within four seconds. Recorded prices, recipes, flight times and fights stay, and so do the macros' names, the threat role and the window's place.
  - **Position:** drag the title bar, and the window opens where you left it, on the page you left. `/pa options reset` centres it again, on the Appearance page.
  - **Mouse only, and no Esc:** the controller's cursor never reaches the window or the Options button, on purpose (see [Tried and Not Possible](#tried-and-not-possible)). Esc does not close it, because that needs an entry in Blizzard's `UISpecialFrames`, which rule 2 forbids; its **x** button and `/pa options` close it. `/pa set settingsWindow showLauncher false` hides the Options button.
- **Appearance ([`Features/Appearance.lua`](Features/Appearance.lua), [`Core/Look.lua`](Core/Look.lua), [`Core/PanelChrome.lua`](Core/PanelChrome.lua)):**
  PersonalAddon's windows look like the game's bags: bronze borders on charcoal, each line of the border one pixel of your screen, whatever your UI scale. *Use the bag's colours* off gives the grey borders on black of before. *Background opacity* is one setting for every window (90% by default); borders and text stay solid. The quest list has no border, and an opacity of its own. `/pa off appearance` gives the old look at its old opacity.

### Combat

| Five-second rule indicator | Damage breakdown after a fight |
| :---: | :---: |
| ![Five-second rule indicator on the player mana bar](Images/mana_tick.png) | ![Damage breakdown](Images/damage_breakdown_window.png) |
| *The white line sweeping from left to right across the mana bar over the five-second window until spirit regeneration resumes.* | *Sixty-three seconds at 144 DPS: each spell's DPS and share, and a "+6" row for the six spells past the row limit. The shares add up to 100%.* |

| Threat panel | The same fight |
| :---: | :---: |
| ![The threat panel above the player frame: three mobs, each with its level, a green health bar and 100% threat](Images/threat_panel.png) | <img src="Images/threat_nameplates.jpg" alt="Three mobs around a tank, the health bars on their nameplates green" width="420" /> |
| *Each row is a mob: its level, its health and your threat. The white mark is your target.* | *The nameplates use the panel's colours. For a tank, green means you hold the mob securely.* |

| Out of combat, where the posture gauge stands in a fight |
| :---: |
| ![The trinket box with two trinkets, the lower one ready, and the Fight log button under it](Images/trinket_box_fight_log.png) |
| *Your two trinkets. The upper one has no Use, so it shows no timer. The button under them opens the fight log.* |

- **Five-Second Rule ([`Features/FiveSecondRule.lua`](Features/FiveSecondRule.lua)):**
  For mana users, a calibrated indicator sweeps across the player mana bar displaying the elapsed time until spirit-based mana regeneration resumes. A cast that spends mana restarts the sweep; a cast that costs no mana — a wand shot, Auto Shot, a potion — leaves the sweep alone. After the window, a gold line keeps WoW Classic's two-second regen rhythm until your next mana-costing cast or the end of the fight. It is a rhythm for the Classic habit, not the game's own ticks: mana stays masked from addons. Its own switch turns it off.
- **Threat Panel HUD ([`Features/ThreatPanel.lua`](Features/ThreatPanel.lua)):**
  During combat, dynamically summarizes all units engaged with the player or party:
  - Unit health bar rendered in threat-priority color palette.
  - Current threat percentage relative to lead target.
  - Active target identification, level badge, and elite classification.
  - Automatically hides outside combat. Width, scale, and offset configurable in settings. Grouped with the other combat windows, it stands where the damage breakdown does (see *Combat Posture Gauge*).

  > [!TIP]
  > **Turn on Options → Nameplates → Offscreen Nameplates.** The panel lists mobs that have a nameplate. Without this option, a mob whose nameplate leaves the screen — behind you, say — drops off the panel while it is still fighting you; with it, the client keeps the plate of anything in combat with you or your group.
- **Damage Breakdown HUD ([`Features/DamageBreakdown.lua`](Features/DamageBreakdown.lua)):**
  Your damage by spell after each fight: a header with the fight's length and DPS, then icon, DPS, and share. The shares always add up to 100%: a spell that hit several enemies counts once, and spells past the row limit are summed in a final "+N more" row. Directly reads Blizzard's internal damage meter engine to maintain numerical parity. By default hides in combat to yield screen position to the Threat Panel. On a flight, the landing countdown has its place until you land ([Flights](#flights)). Grouped with the other combat windows, its place is the whole group's (see *Combat Posture Gauge*).
- **Upkeep ([`Features/Upkeep.lua`](Features/Upkeep.lua)):**
  A small row of icons, out of combat only, showing what you maintain between pulls:
  - **Buffs about to run out:** any buff on you with 30 seconds or less left, soonest first. Buffs that last a minute or less are ignored, judged by the duration the game itself reports, so short procs and heals-over-time never crowd it.
  - **Temporary weapon enchants:** the weapon's icon, its countdown, and its charges if it has any.
  - **What ran out:** an icon turns dark red for 10 seconds. Whatever ran out during a fight shows in dark red when the fight ends, which is when you can rebuff.
  - **Ammo and soul shards:** an ammo count whenever the game says you use ammo (the same test the character pane uses for its ammo slot), and a soul shard count on a warlock. Amber below 200 ammo or 3 shards, red below 50 ammo or at 0 shards. Dropping into red posts one toast, in combat too.
  - **Hidden in combat:** the game hides buff timers from addons during combat, so the panel steps aside rather than show stale numbers.
  - **Placement:** one checkbox attaches it to the left of the damage breakdown, or the threat panel when the breakdown is off. Otherwise it sits by the player frame. Offsets and scale are in its settings, its opacity is every window's, on the Appearance page, and *"Show all windows for adjusting"* shows it with sample icons.
- **Combat Posture Gauge ([`Features/PostureGauge.lua`](Features/PostureGauge.lua)):**
  For a paladin fighting outdoors: two columns near your character, **ATK** and **DEF**, that share six bars. DEF is how much of what you can take the fight asks for, and ATK is the rest. When a fight is more than you can take, the whole gauge turns red and says **RUN**, with the name of an escape you have ready under it.

  | On you, with everything ready | ATK · DEF |
  |---|---|
  | One melee elite of your level | 5 · 1 |
  | Two | 4 · 2 |
  | Three | 2 · 4 |
  | Four | 1 · 5 |
  | Five | 0 · 6 |
  | More | RUN |

  - **What a mob counts:** a melee elite of your level is one point. A normal mob is 0.3, a rare one 0.4, a rare elite 1.25. Each level above yours adds a fifth, and each level below takes off a tenth. A caster, which is a mob with mana, counts half as much again. Once Hammer of Wrath can finish your target, it counts a quarter. A mob whose level the game hides, and a world boss, mean RUN at once.
  - **What you can take:** five points with everything ready. *Melee elites you can take*, in the gauge's settings, moves that number. Low mana takes away the most, then Lay on Hands and your shields, then a healing potion, then Hammer of Justice, each from when it is spent until it is back. While Forbearance keeps a shield back, it counts half.
  - **Your health moves bars, and never brings RUN:** at 80% health DEF has at least one bar, at 65% two, at 50% three, at 35% four, and at 20% five. The game hides your health from addons and lights these bars itself.
  - **RUN stands still:** no flash and no sound. It stays three seconds at least, and goes once the fight is well under what you can take. `/pa gauge run` shows it for five seconds, out of combat.
  - **Dim bars:** six of ATK and mana enough. Nothing calls for care.
  - **Never your mana:** the game hides that from addons. *Low* means you cannot afford your costliest Holy Light, and it lasts until you have been able to for eight seconds.
  - **Placement:** drag it with the mouse while *Show all windows for adjusting* is on, or use its settings. In a fight it takes no clicks. Out of combat the trinket box and the Fight log button stand in its place, at its size.
  - **One group:** *Group the combat windows*, off at first, stands all of them in one stack, each with its left edge on that of the one under it:

    | | In a fight | Out of one | On a flight |
    |---|---|---|---|
    | Top | | Trinket box | Trinket box |
    | Middle | Posture gauge | Fight log button | Fight log button |
    | Bottom | Threat panel | Damage breakdown | Flight countdown |

    What you do not have is left out: another class has its trinkets right on the breakdown. The group stands where the damage breakdown is, and that page's offsets move all of it. The gauge's place and the threat panel's offsets do nothing meanwhile, and the gauge cannot be dragged. Before your first fight, the upper windows stand over an empty space.
  - **Instances:** it rests in every kind of them.

  > [!TIP]
  > The gauge counts mobs by their nameplates, as the threat panel does. Keep enemy nameplates on, and turn on **Options → Nameplates → Offscreen Nameplates**: without it, a mob behind the camera is not counted.
- **Trinket Box ([`Features/TrinketBox.lua`](Features/TrinketBox.lua)):**
  Out of combat, where the posture gauge stands in a fight: your two trinkets, each with the time left on its cooldown, or "Ready". A trinket with no Use shows no timer. The box is there only while you have a trinket, worn or in your bags. For every class.
  - **Swap one:** click a slot, and a list opens beside the box with the trinkets in your bags that fit, each in its quality's colour with its own timer. Click one, and it goes into that slot. The list closes once the swap lands, or half a second after the mouse has left both it and the box.
  - **Tooltips:** put the mouse on a trinket, in the box or in the list, and its tooltip shows beside it, with a cooldown that counts down. It goes when the mouse has rested for 15 seconds. Lines that other addons add to the game's tooltips are not in it.
  - **Gone in a fight:** the game locks trinkets in one. Nothing is queued for after it.
  - **Placement:** *Size* and *Place* on the *Posture gauge* page move the box too, whatever your class. With the combat windows grouped, it is on top of them. Its list and its tooltips open on the side that has room. A window of the game's that opens there covers the box.
  - **Not listed:** a trinket the game says you cannot use, one in the bank, and a second copy of one you wear.
  - Clicked with the mouse: the controller cannot reach it, by design. With the pad, the character pane does the same: select the slot and press A.
- **Fight Log ([`Features/FightLog.lua`](Features/FightLog.lua)):**
  A paladin's last 200 outdoor fights of ten seconds or more, newest first: the 150 newest, and of the older ones those that cost you the most. A fight against nothing but mobs far below your level is dim, and goes first when the log is full. Far below is more than ten levels for a normal mob, and more than twenty-one for an elite. **Fight log**, the button under your trinkets while you are out of combat, opens and closes it, and so does `/pa fights`. Beside the button it opens on the side that has room, and closes as a fight starts. Opened by the command in a fight, it stands in the middle of the screen and stays. The mouse wheel scrolls it.

  | Column | What it says |
  |---|---|
  | Began | The time today, the date before today |
  | Length | Minutes and seconds. A fight you died in says "died", and its line is red |
  | On you | The most mobs on you at once |
  | Casters | How many of all the mobs that were on you cast: those with mana. A dash for a fight from before version 1.23.1 |
  | Adds | The mobs that joined uninvited |
  | Ran, away | The mobs that ran, and how many of those got more than 10 yards away |
  | Attacks · heals · hammers | What your mana went on. Hammers are Hammer of Justice and Hammer of Wrath |
  | Low | The seconds you were low on mana |
  | Expected | What the fight was expected to cost, of what you can take with everything ready, and RUN when the gauge said so. `>100%` is more than you can take. A dash for a fight from before version 1.23.1 |
  | Taken | The damage you took, from the game's own meter, and what that is of what you can take. A dash when the meter has none |

  - **Where Expected comes from:** your own fights. From the fifty newest that you fought alone and won, without a mob far below your level, the log takes what a point of the gauge's costs you and how long one takes to kill, and reckons the fight from the mobs that came and when they came. A kind of mob that cost you twice what its rank says, alone on you, is remembered, and so is one that killed you, until you beat it alone. The gauge does not go by it yet. What mobs far below your level cost is not what the gauge counts them for, three times as much for elites some forty levels below you, so they would teach the wrong thing.
  - **`/pa fights learned`** says what your fights have taught, whether casters cost you more than other mobs, how near Expected came, and how many fights it left out for low-level mobs.

  `/pa fights last` adds the highest score, how long DEF had each number of bars, and what you spent. The log keeps each kind of mob by the game's number for it, and no name. All your paladins share it. The mana of the pull itself is in no column, and a fight cut by a `/reload` is left out.

### Nameplates

![Nameplates with NPC roles and guild names](Images/npc_roles_and_guild_tags.png)

*Friendly nameplates: NPC roles such as Priest Trainer under NPCs, guild names under players, and every name at the left end of its bar.*

- **Nameplate Threat Colors ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  Recolors hostile and neutral nameplates based on tank/damage-dealer threat hierarchy:

  | Priority | Color | Condition | Tank |
  |---|---|---|---|
  | 1 | Red | Attacking you directly (overrides external tap tags) | Green while you hold it securely; orange while someone out-threatens you short of pulling it |
  | 2 | Orange | Imminent pull: your threat exceeds the active tank | Orange: you are about to win it back |
  | 3 | Grey | Tagged by an external player outside your party/raid | Grey while it attacks nobody in your group |
  | 4 | Green | Attacking a party member or your active pet | Red, ranked above grey: a mob loose on your group |
  | 5 | Yellow | Neutral unit | Yellow |
  | 6 | White | Hostile unit attacking neither party nor player | White |

  Red and orange are prioritized for survival; tapped grey never masks an enemy targeting the player. Colors derive from server threat tables, functioning reliably in dungeons and raid instances.

  Tank, DPS or Auto is chosen with the mouse in a small box under the skills window while your bags are open. Auto follows the game's own test for whether you are tanking. DPS is the default, and the threat panel follows. Orange means "about to change hands" in both roles.
- **Guild Names on Nameplates ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  Draws player guild tags underneath health bars in secondary muted white with black outline shaders. Strings pass through [`Core/EscapeGuard.lua`](Core/EscapeGuard.lua) to strip formatting exploits before drawing. Off by default.
- **NPC Roles on Nameplates ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  Under the health bar of a friendly NPC, in the guild name's place and at its size: the role its tooltip shows — Innkeeper, Weapon Merchant, Flight Master — read from QuestieDB rather than scraped from the tooltip. "Friendly" is the client's own answer for the character you are playing, so it works the same for Alliance and Horde. Hostile and attackable units never get one, and a unit that turns hostile loses it. Its own switch, off by default; the text passes through [`Core/EscapeGuard.lua`](Core/EscapeGuard.lua) like a guild name. Requires QuestieDB and friendly NPC nameplates enabled. **Nothing is shown in dungeons and raids**, where the client withholds which NPC a unit is.
- **Names at the Left End of the Bar ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  On the Thin and Cast Focus styles the game centres each nameplate's name above the bar; this option moves it to the bar's left end. Only the name's alignment changes and no anchor is moved, which is why a free x-offset is not offered (see [Tried and Not Possible](#tried-and-not-possible)). The Large and Block styles already put the name inside the bar on the left and are left alone, as are name-only plates. The first plate is tested once per session: `/pa plates` shows `capability=Verified` when the client keeps the alignment, and `Refused` or `Unverifiable`, with the setting standing down, when it does not.
- **Player Name Colours ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  A player's name on their nameplate, recoloured:
  - **Red** when they can fight you, or you them: an enemy with PvP on, a battleground enemy, a duel, an arena, a free-for-all area. "Can fight" is the game's own answer, asked both ways, so an unflagged enemy turns red the moment you flag yourself.
  - **Light orange** for a player of the other faction who can't. Both colours are set on the settings window's *Colours and names* page.
  - **Your own faction** keeps the game's white, or its class colour with the game's friendly class-colour option on.
  - NPC names stay the game's, as do the pets and totems of players. Off by default.
  - Not on the Large and Block styles, where the name sits inside the bar and a coloured name would be lost against the bar; a name-only plate is still coloured. With the game's class colour for friendly names on (Options → Nameplates), friendly players keep it.
  - Only the nameplate's name changes: the names the game draws above characters' heads are its own.
- **Nameplate Health Bar Height ([`Features/Nameplates.lua`](Features/Nameplates.lua)):**
  Scales nameplate bar height from 30% to 100% of Blizzard's base layout, automatically adapting to the player's selected UI Style and Global Scale.
- **Rare Alerts ([`Features/RareAlerts.lua`](Features/RareAlerts.lua)):**
  A toast with the name and level, and the raid-warning sound, when a rare or rare-elite mob gets a nameplate in the open world. World bosses don't count. Each creature alerts once every 10 minutes (a setting), and dead rares and ones another player has tagged are skipped. The toast carries the same rarity art the nameplate shows, and the sound has its own switch. Needs enemy nameplates on. **Nothing fires in dungeons and raids.**
- **Runner Markers ([`Features/RunnerMarkers.lua`](Features/RunnerMarkers.lua)):**
  Over the nameplates of the mobs fighting you, outdoors: **LOW**, amber, on one that may run and is at 25% health or less, and **RUNNER**, red, on one that is running. For a paladin also **EXECUTE**, pulsing yellow, on your target while Hammer of Wrath can be cast on it. The game has to be in English.
  - **Who may run:** every humanoid, and any other kind of mob once one of it has run from you. Up to 200 such kinds are remembered, by the creature's id; `/pa fights forget` forgets them.
  - **LOW is no promise:** some humanoids never run, and LOW shows on them too. It still tells you which mob is nearly dead.
  - **EXECUTE** takes LOW's place, and stands beside RUNNER. It goes by what the game says of the spell: the target at 20% health or less, your mana, the hammer's cooldown and its range. Whether a wall is in the way, the game does not say.
  - **RUNNER can show on two mobs:** the game says that a mob of some name runs, and not which one. Each mob of that name on you is marked, and a marker shows at 25% health or less only.
  - **The game lights LOW and RUNNER:** a mob's health is hidden from addons. PersonalAddon hands the game a marker for each mob and never learns which ones show.
  - Needs enemy nameplates on. The markers' place and size are settings.
- **Quest Markers on Nameplates ([`Features/QuestMarkers.lua`](Features/QuestMarkers.lua)):**
  Renders an indicator beside the nameplates of monsters an active quest objective still wants. The marker **clears as soon as that objective is satisfied** — the kill count filled, or enough of the item collected — including on the creatures that drop a quest item rather than only on named kill targets. A setting keeps markers until the quest leaves the log instead, for farming a mob whose objective is already done. Requires QuestieDB and enemy nameplates enabled. **Automatically disabled in dungeons and raids** where the client withholds unit GUIDs to prevent misleading false negatives.

### Bags & Loot

- **Equipped Skills Panel ([`Features/EquippedSkills.lua`](Features/EquippedSkills.lua)):**
  When bags are open, docks a compact skill summary against the left container frame showing primary profession ranks, equipped weapon skills, and defense as `rank / maximum`. Under it, a Tank / DPS / Auto switch for the threat colours. Mouse only: the controller's cursor never reaches addon buttons, on purpose. Its own checkbox hides it, and `/pa role` sets the same choice from chat.
- **Open All Mail ([`Features/OpenAllMail.lua`](Features/OpenAllMail.lua)):**
  On the controller, the mailbox's **X** is the game's Open All, but it stops after one item: the game hides the Open All button in its controller layout, and that button's own script is what takes the rest. This shows the button again, and X, or a click on it, empties the inbox. The collecting is still the game's. C.O.D. mail and mail from a GM stay where they are, and **A** still opens one letter. Turn it off, *Open All mail* in the settings window's list, once Blizzard fixes X: when X empties the inbox with it off, it is no longer needed.
- **Custom Toast Alerts ([`Features/Toasts.lua`](Features/Toasts.lua)):**
  Surfaces popups for looted currency, green-or-better items, and quest objects. When you leave a merchant richer than you arrived, one toast shows the gold gained over the visit — items sold by hand and junk sold automatically alike. The game's own "You gained" chat line still prints. A visit that only bought things shows nothing, and quest rewards and crafted items never trigger a toast. Screen duration, offset, and categories are configurable; "Gold gained at a merchant" switches the visit toast off and brings back a junk sale's own toast.
- **Automated Bag Consolidation ([`Features/AutoSortBags.lua`](Features/AutoSortBags.lua)):**
  Executes native `Clean Up Bags` upon closing inventory frames. It is `C_Container.SortBags`, the same call as the bag's Clean Up Bags button, so a bag you set to Ignore Cleanup is left alone. Throttled to at most once per 60 seconds and blocked in combat. Held back while items are locked, and while anything else listens for item-lock events: a Cooldown Manager bag item, the bag tutorial, an open panel, or another addon (QuestieTrace listens from load). One chat line names what holds it back, and `/pa bags` names it too.
- **Junk Liquidation ([`Features/AutoSellJunk.lua`](Features/AutoSellJunk.lua)):**
  Triggers Blizzard's `Sell All Junk` handler upon interacting with merchant frames without confirmation modals, reporting total proceeds in the merchant visit toast, or on its own toast when that is switched off (in chat when toasts are off).

### Consumables

- **Dynamic Consumable Macros ([`Features/ConsumableMacros.lua`](Features/ConsumableMacros.lua)):**
  Generates four automated character macros that bind the optimal carried recovery item:

  | Macro | Resolution Hierarchy |
  |---|---|
  | `PA Heal` | Healthstone prioritized, followed by healing potion on subsequent press. Leading item determined by cooldown availability; resets post-combat |
  | `PA Bandage` | Applies highest-grade bandage to friendly target if alive, defaulting to self |
  | `PA Food` | Conjured food prioritized, followed by highest eligible level consumable |
  | `PA Water` | Conjured water prioritized, followed by highest eligible level drink (mana classes only) |

  Macros update **strictly out of combat** and only when bag inventory changes. They are never placed automatically; players bind them manually using the Action Bar Editor.
  
  > [!NOTE]
  > **Well Fed Filtering:** By default, food providing Well Fed is permitted because nearly all Forever food applies this buff. Disabling this would invalidate food selection.

  > [!IMPORTANT]
  > **Action Bar Writer Guard:** Rewriting action-bar-docked macros triggers internal Blizzard range-check handlers. PersonalAddon monitors the Gamepad action bar's `activeBar` variable after each write. If taint attribution is detected, macro synchronization suspends for the remainder of the session to prevent controller button refusal until `/reload`.

### Quests

| NPC tooltip | Quest list |
| :---: | :---: |
| ![NPC tooltip listing an available quest](Images/Screenshot%202026-10-11%20223535.png) | ![Quest list below the minimap](Images/quest_list.png) |
| *An NPC's tooltip listing the quest it has for you, coloured by difficulty.* | *Sorted by level in difficulty colours, with "+" and Elite tags, the mark on quests Forever added, objective bars, and quests ready for turn-in.* |

- **Available Quests on NPC Tooltips ([`Features/NPCQuests.lua`](Features/NPCQuests.lua)):**
  Lists the quests an NPC offers you on its tooltip, coloured by difficulty. Quests already completed or in your log, and those your level does not allow, are left out. A quest Forever added carries the quest list's mark after its name (setting: *Mark quests new in Forever*). Queries [`Core/QuestieDBBridge.lua`](Core/QuestieDBBridge.lua) without requiring the full Questie addon to be running.
- **Objective-Aware Quest Markers ([`Features/QuestMarkers.lua`](Features/QuestMarkers.lua)):**
  Pairs QuestieDB's typed objective rows against the client's own objective list, honoring QuestieDB's published per-quest ordering hints (`LibQuestieDB.ObjectiveFirst`). A quest whose rows cannot be paired — by row count or by objective type — falls back to whole-quest completion rather than guessing, and `/pa quests` reports which path every quest in the log took.
- **Quest List ([`Features/QuestList.lua`](Features/QuestList.lua)):**
  Every quest in your log, in a list of PersonalAddon's own below the minimap. Off by default: `/pa on questList`, or its box in the settings window's list.
  - **A row** reads "[34+] Title ∞ [Elite]": the level in its difficulty colour, "+" for an elite quest, a mark on quests Forever added, and the quest's tag in a box. Under it: objectives with their counts and thin bars, then the turn-in line, "Failed", the time left or the money still needed. Sorted by level.
  - **"New in Forever"** is Forever Quest Log's list: a quest id above 9665, Classic's last, other than ten Classic event quests above it. A quest Forever took from a later expansion counts as new.
  - **In a dungeon or raid,** only that instance's quests: those the quest log files under its name, and those QuestieDB places inside it (their creatures, objects, item droppers or turn-in NPC). A line above the quests says what was found. Without QuestieDB, the quest log's headers alone, said once in chat.
  - **The mouse over a quest** shows its text in the list's own tooltip.
  - **Read-only:** clicks pass through the list to the world. Over it the mouse wheel scrolls it instead of zooming the camera. Quests under a header collapsed in the quest log are counted, not listed.
  - **The look** (background, the gold line and gradient under the header, text size and outline, the bars' height, colour and empty part), the place and the size are on the settings window's *Quest list* page. *Show all windows for adjusting* shows sample quests in the list's place.
  - **Setup, once:** disable Forever Quest Log if you have it. Type `/console autoQuestWatch 0`, so accepted quests are not tracked. In the quest log, open each header's menu and choose *Untrack All*. Blizzard's tracker is then empty, and hides itself. Track a quest when you want its gamepad actions, binding its quest item to the gamepad bar for instance, and untrack it after. Focusing a quest from its map pin tracks it too.
- **Quest Sharing ([`Features/QuestShare.lua`](Features/QuestShare.lua)):**
  Offers the quests of a quest log zone to your party, one at a time, and says who took which. While you are in a party, a small box hangs under the auction scan box beside your open bags.
  - **Share** lists your quest log's zones, the one you are in first, each with how many of its quests can be shared, then *All zones*. Click one, and its quests go out, at least a second apart. A zone you pick during a run joins it. The list closes half a second after the mouse has left it and the box.
  - **Stop** ends the run. It does not take back an offer already open on someone's screen.
  - **While it runs,** the box reads "3 of 8", and "at most 1:45" while someone has an offer open: the longest the rest can take if nobody answers, not an estimate.
  - **Nobody holds it up.** A quest nobody can take passes in about a second. An offer waits 20 seconds (a setting) for an answer, and then the next quest goes out. At the end, a quest someone was too busy, too far away, dead or slow for is offered once more, unless somebody declined it: every offer goes to the whole party.
  - **At the end,** a toast (its own switch), and in chat a line per member: what they took, declined or left unanswered, and what they could not take, with the reason.
  - **In a party only,** not alone or in a raid, **and outside dungeons and raids,** where the game hides the replies. A run goes on with the bags closed, and waits for a fight to end before the next quest.
  - Quests under a header collapsed in the quest log are counted, not shared. Clicked with the mouse: the controller cannot reach it, by design. `/pa share` typed in chat does the same.

### Auction & Professions

| Craft panel beside the profession window |
| :---: |
| ![A blacksmithing recipe in the profession window, and beside it the craft panel with its skill-ups, reagents, cost, vendor value and loss](Images/craft_panel.png) |
| *These wristguards cost 6 gold 76 silver 13 copper to make. The last scan has no auction price for them, so they count at their vendor price, 95 silver 35 copper, and crafting them loses 5 gold 80 silver 78 copper.* |

| A reagent's tooltip | Gold window |
| :---: | :---: |
| <img src="Images/item_advice_tooltip.png" alt="Tooltip of a herb with the advice, the auction price, the professions that use it and the zones it is found in" width="300" /> | ![The ten most profitable crafts, with their profit, margin and number of listings](Images/gold_window.png) |
| *The advice, the last scan's price, who uses it, and, while its recipe is open, where to find it.* | *The ten most profitable crafts at the last scan's prices, and what was left out. The bars cover the names of the characters who can make them.* |

- **Item Advice on Tooltips ([`Features/ItemAdvice.lua`](Features/ItemAdvice.lua)):**
  Adds up to three lines to an item's tooltip. First the advice: **KEEP** when one of your characters still gets skill-ups from a known recipe that uses it, or will after the next training (never at 300, the highest skill); **AUCTION** when the auction price, less the auction house cut, beats the vendor price (by a margin you can set; none by default); otherwise **VENDOR**, with the reason, which names your margin when the margin is what decided it. Then the auction price from the last scan, with its listing count and age, and the professions that use the item, such as "Used in: Alchemy (3 known, 2 to learn)". The auction house cut is what the auction house takes from a sale: 5% of the sale price, which is the setting's default. The deposit for a listing comes back when the item sells, so the advice leaves it out; a margin covers listings that do not sell. Bound items are never advised for the auction house. Auction prices come from the auction scan below; until the first one, VENDOR reads "no auction scan yet".
- **Auction House Scan ([`Features/AuctionScan.lua`](Features/AuctionScan.lua)):**
  While the bags are open, a small box under the skills window and its role switch (or in their place when they are off) holds a **Scan AH** button, the time of the last scan and how many items it priced. Opening the auction house opens the bags, so the box is there whenever the button can be used. The button lights only while the auction house is open and the game allows another scan; it reads `Wait mm:ss` meanwhile, then `Asking...` and `Reading N%` during a scan, which takes about ten seconds for the house to answer and a few more to read. Click it with the mouse: the controller cannot reach it, by design. `/pa scan` typed in chat does the same; do not put it in a macro on a controller bar. The scan reads only each listing's item, quantity and buyout, never a seller's or bidder's name.
- **Craft Panel ([`Features/CraftPanel.lua`](Features/CraftPanel.lua), [`Core/CraftCost.lua`](Core/CraftCost.lua), [`Core/ReagentSources.lua`](Core/ReagentSources.lua)):**
  A panel to the right of the profession window, for the recipe you have selected: the skill-ups it has left before it turns green, and before it turns grey or you reach your present maximum, whichever comes first; each reagent's quantity, unit price, where that price comes from, and subtotal; then the cost, what it sells for, the auction house cut, and the profit or loss. Reagents already in your bags count at market price, so the profit says whether crafting beats selling them as they are. Auction prices come from the last scan, whose age the panel shows. Vendor prices come from Kaydee's Vendor Item Database when that addon is installed, leaving out shops with limited stock. A product nobody has listed counts at its vendor price. While a recipe is shown, its reagents' tooltips say where they come from, unless a vendor keeps them in stock: "Found in" for herbs, ores, stones, leathers and hides, "Fished in" for fish, and "Looted in" for what creatures drop, with the five zones where most of those creatures spawn and their levels. The first two come from tables in the addon, the third from QuestieDB, so without QuestieDB there are no looted zones. A looted line may take a moment to appear the first time. The panel shows your own professions only, and cannot be clicked. Its place and the zones are on the settings window's *Craft panel* page.
- **Gold Window ([`Features/GoldWindow.lua`](Features/GoldWindow.lua)):**
  The ten most profitable crafts your characters know, at the last auction scan's prices. Each row shows the recipe, who can make it, the profit per craft after the auction house cut, the margin over its cost, and how many listings the product has. The window opens beside the auction house, and `/pa gold` shows or hides it anywhere. Some crafts are left out, and counted at the bottom: those with a reagent that has no price, those whose product is not on the auction house or has fewer listings than a setting (two by default), and those that make no profit. A scan older than the item tooltip's price limit ranks nothing. Another setting adds recipes none of your characters has learned yet. The window cannot be clicked; its settings are on the settings window's *Gold window* page.
- **Recipe Index ([`Features/RecipeIndex.lua`](Features/RecipeIndex.lua), [`Core/RecipeStore.lua`](Core/RecipeStore.lua)):**
  Records each character's professions and recipes, learned and unlearned, when its profession window opens, account-wide. Each character opens each of its profession windows once to fill it in. `/pa recipes` lists what is recorded.

### Flights

| Flight countdown |
| :---: |
| ![The countdown above the player frame: Sun Rock Retreat, then Shadowprey Village, in 4 minutes 46 seconds](Images/flight_countdown.png) |
| *From the Crossroads to Shadowprey Village, 4:46 to go. The first name is the stop ahead, where Request Stop would land you.* |

- **Flight Countdown ([`Features/FlightCountdown.lua`](Features/FlightCountdown.lua), [`Core/Flight.lua`](Core/Flight.lua), [`Core/FlightTimes.lua`](Core/FlightTimes.lua), [`Core/FlightPaths.lua`](Core/FlightPaths.lua)):**
  On a flight from a flight master, a box in the damage breakdown's place says where you land and how long is left. The breakdown is back when you land. With the breakdown off, the box stands above the player frame.
  - **The stop ahead:** on a route with stops, the box also names the one Request Stop would land at: "Tarren Mill : Grom'gol", with the time to Grom'gol under it. As the mount reaches Tarren Mill, the first name becomes the next stop. Flight points your character has not discovered are left out.
  - **Where the times come from:** the game never says how long a flight takes, so the addon ships the length of its 286 flight paths, and a route has a time before you ever fly it. Once you have flown it, its time is the average of the last ten complete flights, by all your characters. `/pa flight clear` forgets them.
  - **Frequent Flier,** the Legacy talent that makes your mount fly 20% faster, is counted in for the characters that have it.
  - **Request Stop:** the box then names the stop you will land at, and the time to it. A flight cut short that way does not count for the average.
  - **After a `/reload`** in flight the countdown goes on. After a login it waits for the next flight.
  - **Its Size** is its own, on the settings window's *Flight countdown* page: the box and its text together, from 50% to 200%. The preview shows a sample of it.
- **Flight Camera ([`Features/FlightCamera.lua`](Features/FlightCamera.lua)):**
  With the controller, the game keeps your view pointing one way while the mount turns under it. This turns the view after the mount, slowly and smoothly, keeping the angle you had when you picked the flight. An addon cannot see where the view points, so on a long flight the angle can drift: the right stick or Center Camera puts it right.
  - **Your right stick comes first.** Move it, and the view follows from where you let go. The game's Center Camera, the left stick pressed with the HUD modifier held, puts the view behind you, and it follows from there.
  - **Two settings,** on the settings window's *Flight camera* page: *Fastest turn*, a share of your right stick's full speed (20% by default), and *Ignore turns up to*, so that the view rests through small turns (15 degrees by default; 0 follows every turn).
  - **Controller only.** It rests with the mouse and keyboard, and while the game's own Follow Camera is on. It changes none of the game's settings.

### Developer & Preview Tools

- **Comprehensive Preview Mode ([`Core/Preview.lua`](Core/Preview.lua)):**
  `/pa preview on`, or *Show all windows for adjusting* at the bottom of the settings window, renders mock instances of the skills panel, damage breakdown/threat HUD/flight countdown, Upkeep, the posture gauge, and toast notifications above other windows to facilitate spatial positioning. The breakdown, the threat HUD and the countdown share a place, so they show in turn: the one you adjusted last, or the one you name (`/pa preview dps`, `threat` or `flight`). Upkeep's samples and the gauge show beside them, and the gauge can be dragged. It stands for the trinket box and the Fight log button too, which step aside meanwhile. Automatically dismisses upon entering combat.
- **Fast UI Reload ([`Features/ReloadCommand.lua`](Features/ReloadCommand.lua)):**
  Provides `/rl` to reload the user interface. Its switch is *Reload command* in the settings window's list.

---

## Command Reference

| Command | Functionality |
|---|---|
| `/pa status`, `/pa status all` | Summarizes the state of every feature; `all` adds the internal ones |
| `/pa on <feature>`, `/pa off <feature>` | Toggles specific feature modules on or off |
| `/pa get <feature>`, `/pa set <feature> <k> <v>` | Reads or updates a specific configuration key |
| `/pa options`, `/pa options status`, `/pa options reset` | Opens or closes the settings window; `status` reports its page, controls, skipped keys, pending changes, position, the Options button's anchor, and the windows' look and opacity; `reset` centres it again on the Appearance page |
| `/pa skills` | Dumps current skills panel layout and tracked values to chat |
| `/pa role`, `/pa role tank\|dps\|auto` | Shows or sets whose threat colours the nameplates and threat panel use, stored per account, and whether the Tank / DPS / Auto box is showing; under Auto, also what the game's tank test answers |
| `/pa toasts`, `/pa toasts test` | Summarizes toast metrics and the merchant visit in progress; emits one synthetic toast of each of the seven kinds, merchant visit, rare, low supply and quests shared included |
| `/pa upkeep`, `/pa upkeep test` | Reports what Upkeep shows and why: whether buffs and enchants could be read, the ammo and shard counts, the anchor, and its counters; `test` posts a sample low-supply toast |
| `/pa rares`, `/pa rares test` | Reports the map reading, whether enemy nameplates are on, the rares announced this session, and the counters; `test` posts a sample rare toast and plays the sound |
| `/pa bags`, `/pa vend` | Reports last container sort or vendor event, including skip reasons and what holds a sort back |
| `/pa mail` | Whether PersonalAddon shows the mailbox's Open All button, or the game does, or it waits for the mailbox to close; and the counters |
| `/pa trinkets` | Your two trinkets, their timers and whether each has a Use; the trinkets in your bags, and those left out because the game says you cannot use them; and the counters |
| `/pa flight`, `/pa flight clear` | The flight you are on: its stops, the time left and where that time comes from, and where Request Stop would land; what the countdown and the camera are doing, or why they are not; whether you have Frequent Flier; how many routes and flights the kept times are from; the time the last flight was shown to take and the time it took; and the counters. `clear` forgets the times and the log of the last flights |
| `/pa consumables` | Summarizes active consumable bindings and assignment diagnostics |
| `/pa quests` | Displays QuestieDB bridge status, offered NPC quests, and marker targets, which features are waiting for QuestieDB, and whether the quest list's dungeon rule can use it |
| `/pa questlist` | Reports the quest list: how many quests it lists of those in the log, and how many are under collapsed headers; the place, the instance's areas and the dungeon rule's state; each quest's level, colour source, tag, mark and verdict; and its counters |
| `/pa share`, `/pa share <number\|zone>`, `/pa share all`, `/pa share stop` | Lists your quest log's zones, numbered, with how many quests can be shared from each, the last run's summary and the counters. With a number from that list, a zone's name or part of it, or `all`, shares those quests with your party; `stop` ends the run. Typed only: do not put it in a macro on a controller bar |
| `/pa scan` | Scans the auction house now, as the scan box's button does; says why when it cannot |
| `/pa prices`, `/pa prices <item>`, `/pa prices clear` | Reports the last auction scan, the scan's state and counters, or one item's stored price; `clear` empties the stored prices |
| `/pa recipes`, `/pa recipes forget <number\|name>`, `/pa recipes clear` | Lists each character's professions and recipes, numbered; `forget` removes one character by its number or name, `clear` removes all |
| `/pa advice <item>` | Shows the tooltip's advice for an item, and everything it was decided from |
| `/pa craft`, `/pa craft <item>` | Reports what the craft panel shows, or why it is hidden, and whether Kaydee's vendor prices can be read; with an item's number, its auction price, its vendor price and every zone it comes from: for a fish, which site says so; for a looted item, how many creatures drop it; and when it could not be read, why |
| `/pa gold`, `/pa gold status` | Shows or hides the most profitable crafts; `status` reports the ranking, what it is based on and what was left out |
| `/pa dps`, `/pa threat`, `/pa plates`, `/pa fsr` | Dumps state of the damage meter (entries merged per spell, the shares' sum), threat monitor, nameplates (guild names, NPC roles and whether they can be read, name alignment and its capability, player name colours and why each name was left alone, and the draw distance), and FSR tracker (casts that spent mana, cost nothing, or could not be priced, and the regen ticks: started, skipped and stopped, by reason) |
| `/pa gauge`, `/pa gauge run` | Whether the posture gauge and the runner markers are on, or why not; the fight under way: how long, the mobs on you, those uninvited and the runs, the score, what you can take and the bars, each mob's rank and level and whether it is a caster, and what you have left, with the escape RUN would name; the spells it goes by, with their mana; how many kinds beside humanoids are known to run; and the counters. `run` shows RUN for five seconds, out of combat |
| `/pa fights`, `/pa fights last`, `/pa fights learned`, `/pa fights clear`, `/pa fights forget` | Opens or closes the fight log; `last` prints the newest fight, with its highest score, how long RUN showed, how long DEF had each number of bars, its mobs and casters, what it was expected to cost and did, and what you spent, and the counters; `learned`, what your fights have taught; `clear` forgets the fights, and with them what they taught, and `forget` the kinds of mob that have run from you |
| `/pa preview [on\|off\|threat\|dps\|flight]` | Manages visual adjustment preview mode and picks which window shows in the HUD's place |
| `/pa blocked`, `/pa blocked stack <n>`, `/pa blocked clear`, `/pa blocked selftest` | Lists the refusals the client blamed on PersonalAddon, with their paths; `stack` prints one record's saved stack, `clear` empties the saved log, `selftest` checks the recorder against fixed samples |
| `/pa taint`, `/pa taint <name>` | Asks the client whether the Blizzard variables past refusals named are tainted, and by whom; with a name, checks that one |
| `/pa diag`, `/pa diag clear` | Shows counters and fault notes from the last five sessions; `clear` drops all but the current one |
| `/pa help` | Displays the complete slash command reference |
| `/rl` | Reloads the interface |

`/personaladdon` is the same command as `/pa`.

---

## Troubleshooting & Known Issues

> [!WARNING]
> **Defect Classification:** Any refusal recorded in `/pa blocked` represents an execution defect in PersonalAddon, with one specific exception documented below. Retain BugGrabber in your development environment to prevent Blizzard error dialogs from interfering with testing.

### Controller Taint & Refused Actions (Upstream Blizzard Defect)

- **Mechanism:** Any insecure code (third-party addons or `/run`) opening/closing frames or exiting Options via gamepad input can taint the Gamepad UI's internal focus, binding, and cursor management stacks.
- **Symptoms:** Subsequent controller inputs (such as updating interact icons via `SetPreferredGamepadInteractTarget`, jumping, or Game Menu navigation) are refused. The client attributes taint to whichever addon last modified the execution state.
- **Verification:** When this defect triggers, `/pa blocked` displays a call stack passing through Blizzard's `MainActionBarFrame.lua` or `FrameControlsManager.lua` rather than addon source files. Diagnostic counters increment `refusalsOurs` accompanied by `knownDefectHintShown`.
- **Workaround:** Enter `/reload` in chat. Detailed architectural analysis is documented in [`Architecture/20261002-GAPBugs01.md`](Architecture/20261002-GAPBugs01.md).
- **Still present on the live client:** BlockWatch recorded these refusals, attributed to another addon, on launch day (1.60.1.70790, 2026-11-04). The code path behind them is unchanged through 1.60.1.71037 (patch check, 2026-11-22).

### Tidy Bags Never Runs

- **Mechanism:** A sort delivers `ITEM_LOCK_CHANGED` inside the call, so anything listening for it would run inside this addon's execution. Tidy bags therefore holds back while anything else listens, whoever it belongs to.
- **Symptom:** One chat line naming what listens, such as `tidy bags is off while QuestieTrace listens for item locks`. `/pa bags` shows it as well.
- **Fix:** Disable the addon it names. QuestieTrace, installed alongside Questie 12.6.0, listens from load whether or not you consented to its data collection. Or use Clean Up Bags from the bag menu yourself. Details in [`Architecture/20261104-Patch02.md`](Architecture/20261104-Patch02.md) §3.

### Quest Tooltips, Quest Markers and NPC Roles Are Off

- **Mechanism:** QuestieDB is missing or unusable. It is a separate addon, and addon managers do not always install it with Questie.
- **Symptom:** One chat line at login saying so. `/pa status` shows the quest features as `UNAVAILABLE`, and `/pa quests` lists what is off.
- **Fix:** Install QuestieDB, enable it in the AddOns list, then `/reload`.

### Two Quest Lists on Screen

- **Mechanism:** Blizzard's objective tracker shows the quests you track, and the quest list shows every quest.
- **Fix:** The quest list's setup: `/console autoQuestWatch 0`, then *Untrack All* on each header in the quest log. The tracker hides itself when it has nothing to show.

### A Quest Is Missing from the Quest List

- **Mechanism:** Its header is collapsed in the quest log. The game does not list a collapsed header's quests to addons, and expanding one from addon code would change your quest log. A line in the list counts them.
- **Fix:** Expand the header in the quest log.

### Focusing a Quest on the Map Brings the Tracker Back

- **Mechanism:** Clicking a quest's map pin tracks the quest, whatever `autoQuestWatch` says.
- **Fix:** Untrack it, or keep it as the one tracked quest.

### In a Dungeon the Quest List Shows Every Quest

- **Mechanism:** No quest matched the instance, or QuestieDB is missing and only the quest log's headers were compared.
- **Fix:** `/pa questlist` says which, with the instance's areas and each quest's verdict.

### The Share Box Is Not There

- **Mechanism:** The share box shows beside the open bags only while you are in a party: not alone, and not in a raid.
- **Fix:** Join a party. If you are in one, check *Show the share box by the bags* on the settings window's *Quest sharing* page. `/pa share` says what is in the way.

### Share Outside

- **Mechanism:** In dungeons and raids, and during an encounter or a PvP match, the game hides the text of the replies from addons, so PersonalAddon could not tell a refusal from an offer still open.
- **Fix:** Share before you go in. A run still going when you enter ends, and says so.

### A Quest Is Missing from the Zone List

- **Mechanism:** Its header is collapsed in the quest log, or the game does not let that quest be shared.
- **Fix:** Expand the header in the quest log: the list counts the quests hidden that way. `/pa share` counts the ones that cannot be shared.

### Someone Missed a Quest

- **Mechanism:** They had another offer or window open, were too far away or dead, or did not click in time. The run offers it once more at the end, unless somebody declined it.
- **Fix:** Share the zone again. Anyone who already has a quest, or has done it, gets a line in their chat instead of an offer.

### The Scan Button Stays Grey

- **Mechanism:** The button lights only when a scan can start.
- **Symptom and fix:** `Scan AH` greyed: open the auction house. `Wait mm:ss`: the game allows a full scan only every so often, and PersonalAddon waits 15 minutes between requests. `Held back`: another addon's code would run inside the scan; the chat line names it. `Unavailable`: the scan stood down for this session after the game delivered something unexpected inside the request; `/reload`, and report the chat line. `/pa prices` shows the state and its counters.

### Used In or KEEP Is Missing

- **Mechanism:** The recipe index learns a character's recipes from its profession windows. KEEP is about skill-ups, so a profession at 300, the highest, gives none; its reagents still show "Used in".
- **Symptom:** A reagent shows no "Used in" line, or no KEEP, for a profession one of your characters has.
- **Fix:** Log in on that character and open that profession's window once. `/pa recipes` shows what is recorded.

### A Reagent Shows No Zone

- **Mechanism:** A vendor keeps it in stock, nothing drops it, or QuestieDB is not installed. A few come only from clams or a holiday, and PersonalAddon has no zones for those.
- **Fix:** `/pa craft <item>` with the item's number says which. For looted reagents, install QuestieDB.

### X Still Takes One Mail

- **Mechanism:** *Open All takes every mail* is off, or it was turned on with the inbox on screen: the button is shown only while the inbox is off screen.
- **Fix:** Turn it on, *Open All mail* in the settings window's list, then close the mailbox and open it again. `/pa mail` says where it stands.

### The Trinket Box Is Not There

- **Mechanism:** The box shows out of combat only, where the posture gauge stands in a fight, and only while your character has a trinket, worn or in the bags. One in the bank does not count. A window of the game's can cover it.
- **Fix:** Carry a trinket. If you do, check *Trinket box* in the settings window's list. Its place is on the *Posture gauge* page.

### A Trinket Is Missing from the List

- **Mechanism:** The game says your character cannot use it, it is in the bank, or another like it is worn.
- **Fix:** `/pa trinkets` names the ones left out as not usable. A second copy of a trinket you wear goes on from the character pane.

### No Countdown on a Flight

- **Mechanism:** The box needs to know where the flight goes and how long that takes. It does not for a quest's flight, for one that began before you logged in, or for a path its table lacks, such as a new flight point's.
- **Fix:** `/pa flight` says which. For a path the table lacks, one complete flight is enough: its time is kept, and the box shows from the next one on.

### The View Does Not Follow in Flight

- **Mechanism:** The flight camera rests with the mouse and keyboard, while the game's own Follow Camera is on, and through turns up to *Ignore turns up to*. If the game ever refuses to turn the view, it stands down until `/reload` and says so in chat.
- **Fix:** `/pa flight` says which, on its camera line. Follow Camera is under **Options → Gamepad → Camera**.

### Pulling Back in Combat Turns the Character Around

- **Mechanism:** The live launch started every gamepad setting from its default, so values tuned on the beta did not carry over. The combat face-movement angle defaults to 105, which strafes sideways but turns you around when you pull back.
- **Fix:** **Options → Gamepad → Camera** → set the combat face-movement angle to 180. If a full pull back still turns you, raise the backpedal threshold beside it. PersonalAddon has never controlled movement ([`Architecture/20260926-Phase07.md`](Architecture/20260926-Phase07.md) §4).

### Upkeep Shows No Buffs in a Battleground

- **Mechanism:** During a PvP match the game keeps buff timers from addons even out of combat, the same way it does in any fight.
- **Symptom:** No buff countdowns; `/pa upkeep` shows the buff read as `Hidden` or `Throttled`. Weapon enchants and ammo and shard counts still show.
- **Fix:** None needed. Countdowns return outside the match. Details in [`Architecture/20261112-Phase21.md`](Architecture/20261112-Phase21.md) §3.1.

### No Rare Alerts

- **Mechanism:** Rare alerts watch nameplates, so a rare without a plate is never seen. The game also withholds which creature a unit is in dungeons and raids.
- **Fix:** Turn on **Options → Nameplates → Enemy Nameplates**; one chat line says so at login when they are off. In dungeons and raids nothing fires, by design: `/pa rares` shows `map=Restricted`.

### Player Names Stay White

- **Mechanism:** Player name colours are off by default. On the Large and Block styles the name sits inside the bar and is left alone. With the game's class colour for friendly names on, friendly players keep it. Players of your own faction stay white by design, unless they can fight you.
- **Fix:** Turn on **Colour player names** on the settings window's *Colours and names* page (or run `/pa set nameplates playerNameColours true`), on the Thin or Cast Focus style. `/pa plates` says why each name was left alone (`left:`). Details in [`Architecture/20261122-Phase22.md`](Architecture/20261122-Phase22.md) §3.

### Your Target's Nameplate Flickers

- **Mechanism:** The game recolours the bar of the unit you have selected on its own, and PersonalAddon writes the threat colour back, so the game's colour can show for a moment.
- **Fix:** Turn on **Leave your target's colour alone** on the settings window's *Colours and names* page (or run `/pa set nameplates yieldSelectedTarget true`). That plate then keeps the game's colour instead of its threat colour; every other plate keeps its own.

### The Role Switch Won't Take the Controller

- **Mechanism:** By design. A button the controller's cursor can select runs its scripts inside the Gamepad UI's own execution and stays its current button, which is how the upstream defect above taints it. The Tank / DPS / Auto box is kept out of the cursor's reach ([`Architecture/20261122-Patch03.md`](Architecture/20261122-Patch03.md) §6.3).
- **Fix:** Use the mouse, or type `/pa role tank` (or `dps`, `auto`) in chat. Do not put `/pa role` in a macro on a controller bar: the command would then run inside a controller press.

### Auto Shows DPS While I Tank

- **Mechanism:** Auto follows only the game's own test for whether you are tanking. On Forever that test does not count every form, stance or buff a player tanks in.
- **Fix:** Choose Tank instead. `/pa role` shows what the test answers right now. Details in [`Architecture/20261122-Patch03.md`](Architecture/20261122-Patch03.md) §5.7.

### Tank Colours on Every Character

- **Mechanism:** The Tank / DPS / Auto choice is stored per account, not per character.
- **Fix:** Switch it back in the box under the skills window, or with `/pa role dps`. Auto suits an account whose characters tank only some of the time.

### A Mob Vanished from the Threat Panel

- **Mechanism:** The threat panel lists mobs that have a nameplate. When the client removes a plate — the mob is behind you, or off the edge of the screen — its row goes with it, even while the mob is still fighting you. The posture gauge and the fight log count mobs the same way.
- **Fix:** Turn on **Options → Nameplates → Offscreen Nameplates**. With it, the client keeps the plate of anything in combat with you or your group, so the panel keeps the row. PersonalAddon never changes this option itself; it is yours to set. Details in [`Architecture/20261021-Phase20.md`](Architecture/20261021-Phase20.md) §4.

### The Gauge Is Not There

- **Mechanism:** The posture gauge shows in a fight, outdoors, on a paladin. In an instance of any kind it rests.
- **Fix:** `/pa gauge` says whether it is on, or why it is not. *Show all windows for adjusting* shows where it stands.

### RUN Comes Too Soon, or Too Late

- **Mechanism:** RUN shows when the mobs on you count for more than you can take: five melee elites of your level with everything ready, and less as your mana and your tools go. How much each of those counts is a choice, and some mobs are stronger than their rank and level say.
- **Fix:** Move *Melee elites you can take* on the *Posture gauge* page: up when RUN comes too soon, down when it comes too late. `/pa gauge` in a fight says what is on you and what you have left, and the fight log has what each fight was expected to cost beside what it did.

### The Gauge's Place Does Nothing

- **Mechanism:** With *Group the combat windows* on, the gauge, the trinket box and the Fight log button stand on the threat panel, the damage breakdown or the flight countdown, and the group stands where the damage breakdown is.
- **Fix:** Move the group with the offsets on the *Damage breakdown* page, or turn the grouping off on the *Posture gauge* page.

### Expected Is Far from Taken

- **Mechanism:** The log reckons a fight from your own earlier ones. A kind of mob that is tougher than its rank is not foreseen the first time, a fight in a group or one helped by somebody else costs less than it would alone, and with fewer than ten fights that teach it goes by numbers it starts with. Against mobs far below your level Expected is no guide. Those fights are dim, and teach nothing.
- **Fix:** `/pa fights learned` says from how many fights it reckons, and how near it has come.

### LOW on a Mob That Never Ran

- **Mechanism:** LOW shows on every humanoid at 25% health or less. Not every kind runs, and the game does not say which do.
- **Fix:** None needed: the mob is nearly dead, and LOW says so. `/pa off runnerMarkers` turns the markers off, EXECUTE among them. For a mob that is no humanoid, `/pa fights forget` empties the list of kinds that have run.

### RUNNER on Two Mobs

- **Mechanism:** The game's message names the mob that runs, and two mobs of one name look the same in it. RUNNER shows on each of them that is at 25% health or less.
- **Fix:** None: the game does not say more (see [Tried and Not Possible](#tried-and-not-possible)).

### No Runner Markers

- **Mechanism:** The markers need the game in English, enemy nameplates on, and a fight outdoors. A mob that is no humanoid gets LOW only once one of its kind has run from you. EXECUTE is for paladins, and for your target alone.
- **Fix:** `/pa gauge` says whether they are on, or why they are not. Details in [`Architecture/20270101-Phase32.md`](Architecture/20270101-Phase32.md) §8 and [`Architecture/20270101-Phase33.md`](Architecture/20270101-Phase33.md) §8.

---

## What the Game Already Does

To eliminate redundant execution overhead, PersonalAddon intentionally omits features natively covered by the Gamepad UI:

- Full window navigation using controller sticks and panel switching via `L2` / `R2`.
- Quest acceptance, dialogue progression, and reward selection.
- Automatic distance-based sorting of tracked quests upon zone transitions.
- Sharing one quest with your group: **Share** in the quest log, and in the objective tracker's menu. Quest sharing does it for a whole zone, and says who could not take what.
- Underlying combat damage meter infrastructure (which [`Features/DamageBreakdown.lua`](Features/DamageBreakdown.lua) reads directly).
- Strafing and backpedaling in combat: **Options → Gamepad → Camera** → the combat face-movement angle. At 0 you always turn to face where the stick points; at 180 you never do, so you strafe and backpedal. The live default, 105, strafes but turns you around when you pull back. The backpedal threshold beside it sets how hard a pull turns you instead. PersonalAddon never changes these; they are yours to set.
- A rarity icon on enemy nameplates: **Options → Nameplates → Rarity Icon**. Forever turned it on in build 1.60.1.70790, and PersonalAddon's rare/elite ring was retired for it ([`Architecture/20261104-Patch02.md`](Architecture/20261104-Patch02.md) §5).
- Container cleanup accessible through the bag Manage menu.
- A buff frame that, collapsed, shows only buffs with 90 seconds or less left and flashes them under 31 seconds; Edit Mode moves it. Upkeep differs in its 30-second window, its place beside the combat panels, ignoring short buffs, and its ammo and shard counts.
- Your own group buffs on raid frames: **Cooldown Settings → Group Buffs**. A buff moved to Shown is drawn on the raid frame of each member who has it from you, in combat too, and a visual alert can mark it.
- A swing timer.
- A camera that follows you: **Options → Gamepad → Camera → Follow Camera**, everywhere and at the game's own speed. The flight camera is for flights alone, slower, and keeps the angle you leave it at.
- A warning for your own health: the edge of the screen flashes at 35% or less, in and out of combat. One of the game's combat options turns it off. The posture gauge's bars follow your health too, and its RUN does not.
- Landing early: **Request Stop**, the pad's Back button on a flight, lands you at the next flight master. The flight countdown then shows the time to that stop.
- Item and reagent counts on action buttons, gamepad bars included.
- An item's vendor sell price on its tooltip ("Sell Price"). The item advice adds what the auction house would net instead.
- **Open All** in the mailbox: a button with the mouse and keyboard, **X** on the controller, where it stops after one item. Open All Mail only lets it finish.
- Swapping trinkets with the pad, from the character pane: select the slot and press A.
- The cooldowns of worn items on screen in a fight, trinkets among them: **Cooldown Settings** lists them.
- Native vendor junk selling and transaction summaries, and the "You gained" chat receipt on leaving a merchant (PersonalAddon shows the same figure as a toast).
- The level before each quest's title, "+" for an elite quest, tags such as (Elite) and (Dungeon), and difficulty colours while the world map's *Quest Difficulty* filter is on, in the quest log and the objective tracker. The quest list repeats them because the tracker is left empty.
- The objective tracker's gamepad actions: D-pad up and HUD mode select the tracker, and from it the pad focuses a quest, opens its details or map, and binds its quest item to the gamepad bar.

---

## Tried and Not Possible

Architectural decisions and experiments evaluated across development phases and dropped to avoid duplicated research:

| Feature Concept | Technical Limitation | Reference Phase & Build |
|---|---|---|
| Scrolling Combat Text | Client combat log restricted for third-party addons; events drop hits intermittently. Replaced with Damage Breakdown HUD | [Phase 4](Architecture/20260919-Phase04.md) §1.1 |
| Dynamic Camera Pitch | Client accepts CVar mutations but ignores camera pitch parameters under gamepad mode | [Phase 5](Architecture/20260919-Phase05.md) §4.5b |
| Nameplate Name Offset | The name's anchors are restricted and unreadable; an offset means re-implementing Blizzard's layout. Alignment ships instead | [Phase 20](Architecture/20261021-Phase20.md) §1.3, build 1.60.1.70450 |
| Custom Nameplate Bar Width | Nameplate width is governed by opposing layout anchors; modifying width requires re-anchoring Blizzard frames | [Phase 14](Architecture/20261010-Phase14.md) §1.3, build 1.60.1.70334 |
| Minimalist Unit Frames | Requires modifying protected Blizzard unit frames; FSR indicators anchor cleanly to native mana bars | [Phase 6](Architecture/20260919-Phase06.md) |
| Level-Sorted Quest Tracker | Re-ordering watches fires tracker updates synchronously inside the call, spreading taint into quest tracking. A list of our own sorts by level instead | [Phase 7](Architecture/20260926-Phase07.md) §6.4, [Phase 27](Architecture/20261210-Phase27.md) |
| Clickable Quest Rows | Opening a quest's details or its map from addon code is a `ShowUIPanel` in our name (rule 3), the G1 path. The quest list is read-only | [Phase 27](Architecture/20261210-Phase27.md) §1.3 |
| Quest Item Buttons | Secure action buttons, and out of the pad's reach by design. Blizzard's tracker binds a tracked quest's item to the gamepad bar | [Phase 27](Architecture/20261210-Phase27.md) §1.3 |
| Quest Sharing in Dungeons | The text of a system message, which is what a reply to a shared quest is, is secret there, so a refusal cannot be told from an open offer: every quest would cost the full wait, and nothing could say why one was not taken | [Phase 28](Architecture/20261225-Phase28.md) §3.4, build 1.60.1.71619 |
| Skipping Quests the Party Already Has | `C_QuestLog.IsUnitOnQuest` answered `false` for nine of eleven quests a party member was on. Each quest is offered, and the game's own reply says who has it | [Phase 28](Architecture/20261225-Phase28.md) §3.3, build 1.60.1.71619 |
| Hiding Blizzard's Tracker | A write to a Blizzard frame beside the protected boss and arena frames, which D-pad up and HUD mode would still select. The game hides an empty tracker itself | [Phase 27](Architecture/20261210-Phase27.md) §1.3 |
| Blizzard Native Loot Toasts | Blizzard loot alerts never trigger for normal inventory items in this UI mode; implemented via custom toast frames | [Phase 8](Architecture/20260927-Phase08.md) |
| Trinket Swaps Queued in Combat | No click stands behind a swap made after the fight, so it would be an equip of our own, and open bags listen for the item locks an equip raises: Blizzard's bag code would run in our name. The trinket box is gone for the length of a fight instead | [Phase 29](Architecture/20261225-Phase29.md) §1.3, build 1.60.1.71619 |
| Raid Markers on Threat HUD | Client masks raid target markers from insecure addon inspection | [Phase 11](Architecture/20261005-Phase11.md), build 1.60.1.70235 |
| Reactive Control Greying | Requires runtime modify predicates called by Blizzard on each render pass; resolved by structural subcategory indentation | [Phase 12](Architecture/20261006-Phase12.md) §3.4, build 1.60.1.70291 |
| Dungeon/Raid Quest Markers | Client withholds unit GUIDs on restricted maps; partial marker rendering would produce misleading false negatives | [Phase 17](Architecture/20261011-Phase17.md) §4.3, build 1.60.1.70338 |
| Tooltip Anchored to Plates | Moving game tooltip risks triggering empty render loops warned by Blizzard source; requires full custom tooltip framework | [Phase 18](Architecture/20261011-Phase18.md) §4, build 1.60.1.70338 |
| Target-Gated Combat Strafing | Strafing only while a hostile target is selected, with a delay before switching back, means owning the client's face-movement settings: a secure-setting refusal, `CVAR_UPDATE` listeners (the settings panel among them), and losing the user's own value. The static version is a client setting (see What the Game Already Does) | [Phase 7](Architecture/20260926-Phase07.md) §4.2 |
| Follow Camera for Flights Only | The option is a client setting, so an addon would write it at every take-off and landing. Each write runs the settings panel's listener in our name and leaves a field of its registry ours, and a crash in flight would leave the option changed. The flight camera turns the view itself instead | [Phase 30](Architecture/20261226-Phase30.md) §3.4, build 1.60.1.71619 |
| Returning the View Behind the Mount | An addon can turn the view and never read where it points, so it cannot tell where straight behind is. The game's Center Camera does it | [Phase 30](Architecture/20261226-Phase30.md) §3.3, build 1.60.1.71619 |
| Turning the View with `FlipCameraYaw` | It turns the view alone. The directions the stick is read by stay behind, so the controls are turned round after the landing, until `/reload`. The flight camera uses the game's `MoveView` functions, which turn both | [Patch 07](Architecture/20261226-Patch07.md) §2.1, build 1.60.1.71619 |
| Restoration-Ranked Consumables | Restore quantities exist only as localized tooltip strings; ranking relies on required level | [Phase 16](Architecture/20261011-Phase16.md) §4.5, build 1.60.1.70338 |
| Hidden Action Button Indirection | `/click` fails against addon frames with `ScriptedInput` constraints; macros must name items directly | [Phase 16](Architecture/20261011-Phase16.md) §6.1, build 1.60.1.70338 |
| Bandage First Aid Verification | Item APIs do not expose First Aid rank prerequisites; invalid usages report native error feedback | [Phase 16](Architecture/20261011-Phase16.md) §4.4, build 1.60.1.70338 |
| Auto-Placing Macros on Bars | `PlaceAction` triggers synchronous slot mutation events inside addon code, compromising Gamepad action bar security | [Phase 12](Architecture/20261006-Phase12.md) §1.3, build 1.60.1.70291 |
| Buff Timers in Combat | Buff durations are secret from addons during combat. Blizzard's aura container filters only by full duration, not time left, and refuses addon access while auras are secret. Upkeep hides in combat and shows what ran out when the fight ends | [Phase 21](Architecture/20261112-Phase21.md) §1.3, build 1.60.1.70938 |
| Nameplate Draw Distance | Both distance settings are secure on Forever: all plates 45 yards, players 40. Addons are refused, Blizzard runs typed `/console` and the developer console insecurely, and Camelot leaves out the slider Classic offers. `/pa plates` shows both | [Phase 22](Architecture/20261122-Phase22.md) §7, build 1.60.1.71037 |
| Regen Ticks from the Game | Mana is secret to addons in and out of combat; the tick line is a fixed two-second rhythm instead | [Patch 03](Architecture/20261122-Patch03.md) §1.3, §4, build 1.60.1.71037 |
| Time Until Out of Mana | Your mana is secret to addons in and out of combat, so how fast it goes cannot be told. The posture gauge uses the one answer the game does give: whether a spell lacks only its mana | [Phase 32](Architecture/20270101-Phase32.md) §1.3, §3.3, build 1.60.1.71619 |
| Which Mob a Flee Message Is About | The message has the mob's name and no GUID. Every mob of that name on you is marked instead, and the game lights the marker by each one's own hidden health | [Phase 32](Architecture/20270101-Phase32.md) §3.2, build 1.60.1.71619 |
| A Mob's Speed | `GetUnitSpeed` is secret for a mob in combat, so speed cannot tell a runner. The flee message does, and the range of two items whether it is within 10 yards | [Phase 32](Architecture/20270101-Phase32.md) §1.3, §3.2, build 1.60.1.71619 |
| Line of Sight for EXECUTE | Nothing the game tells an addon says whether a wall is in the way. EXECUTE goes by what it says of the spell: the target's last fifth of health, your mana, the cooldown and the range | [Phase 33](Architecture/20270101-Phase33.md) §1.3, §3.5, build 1.60.1.71619 |
| RUN by Your Own Health | Your health is secret. The game can light a bar by it, but our code never learns whether it did, and so could not keep RUN from flickering at the line. Health moves the gauge's bars, and RUN goes by the mobs and by what you have left | [Phase 33](Architecture/20270101-Phase33.md) §1.3, §3.1, build 1.60.1.71619 |
| Controller-Selectable Addon Buttons | The pad cursor runs an addon button's scripts inside its own execution and keeps the button as its current one: G1's carrier | [Patch 03](Architecture/20261122-Patch03.md) §6.3, [GAPBugs01](Architecture/20261002-GAPBugs01.md) §2.9 |
| Settings Pages in Blizzard's Options | Our rows run in our name. Releasing one leaves a pooled row frame tainted for the next row drawn on it, and Blizzard's Discord rows then call the restricted `IsUserOAuthed()` in our name. A second path, through the search, is suspected but not confirmed | [Patch 04](Architecture/20261205-Patch04.md) Appendix A, build 1.60.1.71309 |
| Closing the Settings Window with Esc | It needs an entry in Blizzard's `UISpecialFrames`, which rule 2 forbids; the close button and `/pa options` close it | [Phase 24](Architecture/20261205-Phase24.md) §3.6 |

---

## Rules for Future Development

The World of Warcraft client evaluates code trust per execution thread. When Blizzard code calls third-party code or reads a value written by an insecure caller, the execution context becomes tainted. Any protected operation performed later in that execution chain is refused. The architecture documents in [`Architecture/`](Architecture/) reference these rules by number:

1. **Blizzard Code Never Calls Addon Functions Inline:**
   Addon logic executes strictly via dedicated frame event handlers, `hooksecurefunc` post-hooks, timers, and Blizzard callback registries.
   - Event handlers are isolated only if events fire independently. Synchronous events fire inside the initiating call stack. Check `SynchronousEvent` vs `UniqueEvent` flags.
   - No pages in Blizzard's Options. An addon's rows run in its name, and Blizzard's pooled row frames carry that into its own rows, its search possibly too ([Patch 04](Architecture/20261205-Patch04.md)).
   - No dropdown controls: dropdown generation invokes third-party closures during Blizzard render passes. Two-value selections use checkboxes.
   - No inline color-picker closures.
2. **Never Mutate Blizzard Variables or Tables:**
   Prohibit global `print()` (routes through shared chat frames), custom fields on Blizzard frame instances, and entries in `UIPanelWindows` or `UISpecialFrames`. Slash command registration is the sole exception.
3. **Addon Frames Remain Outside Blizzard Panel Management:**
   Never call `ShowUIPanel` or `HideUIPanel` on addon frames. The panel manager drives Gamepad UI navigation and is the primary vector for action refusals.
4. **Hooks Must Be Post-Hooks Only:**
   Use `hooksecurefunc` exclusively. Replacement hooks are prohibited. All hooked logic must execute in $O(1)$ time.
5. **Blizzard-Triggered Actions Defer One Frame:**
   Operations initiated by Blizzard interface interactions must execute on the subsequent frame via `C_Timer.After(0)` through an addon-owned cancellable queue.
6. **Parent to Addon Frames, Anchor to Blizzard Frames:**
   Addon frames may anchor to Blizzard UI elements but must never be parented to them. Parenting forces Gamepad UI navigation rebuilds that contaminate container focus states.
7. **Never Invoke Protected Functions:**
   Any protected action refusal attributed to PersonalAddon is classified as a critical defect.
8. **Blizzard Panel Modifications Require Isolated Testing First:**
   Modifications affecting gossip, quest, merchant, trainer, settings, game menu, or edit mode frames require verified spike testing prior to architectural planning.
9. **Client APIs May Dispatch Synchronous Events:**
   Treat any client API that alters shared state as executing listeners inside the calling thread until empirically verified:
   - `AddQuestWatch` dispatches `QUEST_WATCH_LIST_CHANGED` synchronously.
   - `C_Container.SortBags` dispatches `ITEM_LOCK_CHANGED` synchronously.
   - `EditMacro` on an action-slotted macro dispatches `ACTION_RANGE_CHECK_UPDATE` and `ACTIONBAR_SLOT_CHANGED` synchronously.
10. **Client Returns May Contain Secret Values:**
    On restricted maps (dungeons and raids) and during combat encounters, many functions return masked values. Arithmetic or comparisons on secret values throw runtime errors. All values must be routed through [`Core/ClientRead.lua`](Core/ClientRead.lua) using `canaccessvalue`. Treat `Withheld` as indeterminate, never false.
11. **Document Premises in the Patch Check Register:**
    Any design dependent on specific Blizzard code behavior must record that premise in [`Tools/patchcheck/premises.toml`](Tools/patchcheck/premises.toml). Run patchcheck validation following every client update.

### Known Exceptions (Kept on Purpose)

- The FSR indicator texture attaches directly to Blizzard's mana bar frame ([`Features/FiveSecondRule.lua`](Features/FiveSecondRule.lua)).
- [`Core/Log.lua`](Core/Log.lua) falls back to native `print()` only when chat frames are uninitialized.
- Chat output routes through `AddMessage`, which enters Blizzard's message history and `FADEFRAMES` list.
- The NPC quest tooltip block, the item tooltip lines and the craft panel's zone line execute inside Blizzard's tooltip construction callback to ensure correct frame measurement before display ([`Features/NPCQuests.lua`](Features/NPCQuests.lua), [`Features/ItemAdvice.lua`](Features/ItemAdvice.lua), [`Features/CraftPanel.lua`](Features/CraftPanel.lua)).
- The role switch's three buttons, the trinket box's two rows and its list, the auction scan button, the share box's two buttons and its zone list, the Options button, the Fight log button and the settings window's controls, **−** and **+** among them, are PersonalAddon's only clickable frames. The posture gauge takes the mouse as well, to be dragged, while the windows show for adjusting and at no other time. They stay out of the pad's navigation and carry no enter or leave scripts: the trinkets' tooltip comes by asking, five times a second, which row is under the mouse, and the trinket list and the zone list go by asking whether it has left them ([`Architecture/20261122-Patch03.md`](Architecture/20261122-Patch03.md) §6.3, [`Architecture/20261205-Phase23.md`](Architecture/20261205-Phase23.md) §4.3, [`Architecture/20261205-Phase24.md`](Architecture/20261205-Phase24.md) §5.4, [`Architecture/20261225-Phase28.md`](Architecture/20261225-Phase28.md) §6.5, [`Architecture/20261225-Phase29.md`](Architecture/20261225-Phase29.md) §6.7, [`Architecture/20270101-Phase32.md`](Architecture/20270101-Phase32.md) §7.3, §9.3, [`Architecture/20270101-Phase33.md`](Architecture/20270101-Phase33.md) §11.2).
- The trinket list's rows are Blizzard's `InsecureActionButtonTemplate`. A click runs Blizzard's `/equipslot` in Blizzard's name, reading attributes our code wrote, out of combat ([`Features/TrinketBox.lua`](Features/TrinketBox.lua), [`Architecture/20261225-Phase29.md`](Architecture/20261225-Phase29.md) §3.2).
- The mailbox's Open All button is shown by one call of ours, while the inbox is off screen, and hidden by one when the option goes off ([`Features/OpenAllMail.lua`](Features/OpenAllMail.lua), [`Architecture/20261225-Phase29.md`](Architecture/20261225-Phase29.md) §5.2).
- Nameplate restyling post-hooks execute inside Blizzard's draw call to prevent single-frame color flickers; the bar height, the name's left alignment and the player name colour are re-asserted on the same hooks, and the name colour also on `CompactUnitFrame_UpdateName` ([`Features/Nameplates.lua`](Features/Nameplates.lua)).

### To Trace How Taint Reached a Refusal

1. Ensure BugGrabber is active. Set `/console taintLog 1` and run `/reload`.
2. Reproduce the exact user action triggering the refusal, then quit the client.
3. Open `Logs/taint.log`. Locate the line immediately preceding *"An action was blocked"*; match that line against the Blizzard UI source export.
4. Disable logging via `/console taintLog 0`. (Never use logging level 4, which floods I/O buffers). Back up `taint.log` immediately as subsequent logins overwrite it.

---

## Development

Offline verification and analysis tools reside under [`Tools/`](Tools/) and do not load into the game client:

```bash
# Execute offline test suite across all feature phases
python Tools/harness/run.py

# Run the secret-read lint
python Tools/lint/secret_lint.py

# Verify Blizzard UI export premises against current client build
python Tools/patchcheck/patch_check.py status
```

- **[`Tools/harness/`](Tools/harness/):** Loads the addon into a real Lua 5.1 over stubbed client APIs and runs the checks of every phase and patch, each session in a fresh runtime. The lint runs first.
- **[`Tools/lint/`](Tools/lint/):** Fails on any read of a client function, widget method or event that the client's own API docs mark as able to return a secret value, unless the line goes through [`Core/ClientRead.lua`](Core/ClientRead.lua) or an allowlist entry gives the reason.
- **[`Tools/patchcheck/`](Tools/patchcheck/):** Compares code premises in [`Tools/patchcheck/premises.toml`](Tools/patchcheck/premises.toml) against Blizzard UI exports. It finds the client binary by the name `client_binary` gives in [`Tools/config.toml`](Tools/config.toml) (default `Wow.exe`). Refer to [`Tools/README.md`](Tools/README.md) for update workflows.
- **[`Tools/glyphs/`](Tools/glyphs/):** Draws the quest list's mark, [`Media/NewQuestMark.tga`](Media/NewQuestMark.tga): `python -I Tools/glyphs/make_quest_mark.py Media/NewQuestMark.tga`. The harness checks that the committed texture is what the script draws.
- **[`Tools/recipecolours/`](Tools/recipecolours/):** Builds [`Core/RecipeColourData.lua`](Core/RecipeColourData.lua), the skills at which recipes change colour, from a copy of the client's data table. Needed after a patch that changes recipes.
- **[`Tools/flightpaths/`](Tools/flightpaths/):** Builds [`Core/FlightPathData.lua`](Core/FlightPathData.lua), the length of every flight path and where the flight points are, from copies of three of the client's data tables. Needed after a patch that moves a flight path or a flight point.
- **In game:** `/pa fault` arms a fault probe (then cast anything), `/pa failenable` enables a probe feature whose enable always fails, and `/pa pool` exercises both frame-pool drop policies.

---

## Credits

Inspired by architectural principles and features from Leatrix Plus, FiveSecondRule, Threat Plates, AutoPotion, Forever Quest Log, and SimplySharing, for the idea of sharing a zone's quests at once. None of Forever Quest Log's code or art is used, and none of SimplySharing's code is used. The fishing zones are from Wowhead's and RankedBoost's page for each fish.

---

## License

PersonalAddon is distributed under the terms of the **Artistic License 2.0**. See [`LICENSE`](LICENSE) for details.
