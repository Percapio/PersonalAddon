# PersonalAddon — Phase 32 Proposal: the combat posture gauge (AegisPip)

**Date:** January 1, 2027
**Project facts:** `Architecture/PROJECT.md`, "Revised 2026-12-31."
**API version:** 1.60.1 (WoW Forever), game type `camelot`
**Client:** 1.60.1.71619; `patch_check status` reads **UpToDate** (2027-01-01). Paths beginning `Blizzard_` are in the
export's `Interface/AddOns`. Below, `Docs/` stands for `Blizzard_APIDocumentationGenerated/`.
**Status:** Revision 2, superseded by the plan, `20270101-Phase32.md`, but for the matrix of §2. The verdict was **go**
(§6). Four more fights came after it: in all, thirteen mobs and thirteen runs.
**Origin:** the user's AegisPip brief, question round one, and the user's word after the probe, all 2027-01-01.

---

## 1. What is proposed

Six pips shared by three columns: **SYS** (defence), **ENG** (runner control) and **WEP** (offence). Together they
show the style the fight calls for, read at the edge of vision in solo open-world elite fights. Two nameplate markers
warn of runners. A fight log shows afterwards how the fights went.

It is for one failure, from the brief: a runner pulls more monsters, the fight drags on, and mana runs out.

### 1.1 Decisions

| # | Decision | From |
|---|---|---|
| D1 | **A PersonalAddon feature,** not an addon of its own. The `AegisPip` folder holds only the probe | Round one, Q1 |
| D2 | **Six pips shared by the columns,** and a separate brightness cue for how bad it is | Q2 |
| D3 | **ENG is runner control only.** Kiting has no place on the gauge | Q3 |
| D4 | **Two markers on a mob's nameplate:** about to run, and running | Q3, the user's addition |
| D5 | **An unplanned add** is a mob that joins after a fight's first 5 seconds, unless the player attacked it first. Refined after the probe: it must be attacking the player (§4.2) | Q4 |
| D6 | **No rumble and no sound:** the gauge and the markers are the alert | Q5 |
| D7 | **A log of the last 50 fights, without mob names,** opened and closed by a button beside the bags | Q6, the user's addition |
| D8 | **Open world only.** Dungeons are looked at later | The brief |
| D9 | **No monster database** | The brief |
| D10 | **The pips show a style, never mana:** "i don't need to see pips of my mana" | The user, after the probe |
| D11 | **The runner markers sit above the middle of the nameplate's bar,** as in the probe | The user, after the probe |

## 2. Feasibility matrix

**Class:** *Readable* in combat by our code, or *Hidden*, so only a widget or a curve can use it. **Basis:** *Live*,
seen on the user's client, and *Probe* where that was the run of §4; *Docs*, the export's flags only. Predicate
definitions are in `Docs/SecretPredicatesDocumentation.lua`, cited as `Predicates`.

### 2.1 Mana and health

| API | Class | Basis | Where |
|---|---|---|---|
| `UnitPower("player", Mana)` | Hidden, out of combat too | Live (Phase 1 §11.1a); probe | `Docs/UnitDocumentation.lua:2732`; `Predicates:150` |
| `UnitPowerMax("player", Mana)` | Readable | Probe, 307 of 307 | `:2801`; `Predicates:145` |
| `UnitHealth`, any unit | Hidden, always | Live (Phase 11); probe | `:1526`, `SecretReturns` |
| `UnitHealthMax` | Readable for the player, hidden for mobs | Probe; live for mobs | `:1472`; `Predicates:125` |
| `UnitPowerPercent`, `UnitHealthPercent` with a curve | Hidden, and a widget takes it | Probe | `:2838`, `:1506` |
| `GetManaRegen` | Hidden in combat, readable out of it | Probe | `Docs/PlayerScriptDocumentation.lua:571`; `Predicates:155` |

**Answer:** Lua cannot read mana, so there is no burn rate and no time to empty. §2.2 has what stands in.

### 2.2 Casts, costs and cooldowns

| API | Class | Basis | Where |
|---|---|---|---|
| `UNIT_SPELLCAST_SUCCEEDED`, player | Readable | Live; probe | `Docs/UnitDocumentation.lua:4845`; `Predicates:115` |
| `UNIT_SPELLCAST_SENT`: whom it was aimed at | Readable | Probe, 89 of 89 aimed casts | `:4803` |
| `C_Spell.GetSpellPowerCost` | Readable | Live: 421 mana casts priced, none failed | `Docs/SpellDocumentation.lua:535`, no flag |
| `C_Spell.IsSpellUsable`, "not enough power" included | Readable | Probe, 117,120 reads, and it changed with mana | `:980`, no flag |
| `C_Spell.GetSpellCooldown`: `isActive`, `isOnGCD` | Readable | Probe, 7,320 reads | `Docs/SpellSharedDocumentation.lua:19`, `NeverSecret` |
| The same: `startTime`; and `GetSpellCooldownDuration(…):IsZero()` | Hidden in combat | Probe | `Docs/SpellDocumentation.lua:309`, `:327`; `Predicates:90` |

**Answer:** spending by kind of spell comes from our own casts. Readiness is `isActive` without `isOnGCD`. "Not enough
mana for this spell" is the one thing about mana Lua may know.

### 2.3 Attackers and adds

| API | Class | Basis | Where |
|---|---|---|---|
| `C_NamePlate.GetNamePlates`, `NAME_PLATE_UNIT_ADDED`, `_REMOVED` | Readable | Live | `Docs/NamePlateDocumentation.lua:37`; `Docs/NamePlateManagerDocumentation.lua:118`, `:139` |
| `UnitThreatSituation("player", mob)` | Readable | Live: 5,315 plain, none withheld; probe | `Docs/UnitDocumentation.lua:3279`; `Predicates:160` |
| `UnitDetailedThreatSituation` | Hidden | Live: withheld 5,315 times of 5,315, although `Predicates:165` calls it "generally not secret" for a nameplate | `:1086` |
| `UnitAffectingCombat`, `UnitCanAttack`, `UnitIsDead` | Readable | Live | `:614`, `:763`, `:1916`, no flag |
| `UnitClassification`, `UnitLevel`, `UnitCreatureType` | Readable | Live; probe | `:966`, `:2474`, `:1030` |
| `UnitGUID`, `UnitName`, `UNIT_DIED` | Readable in the open world | Probe | `:1241`, `:2489`, `:4224`; `Predicates:130` |

**Answer:** yes, every engaged mob that has a nameplate. Plates reach 45 yards (Phase 22 §7). A caster further off is
not counted. Offscreen Nameplates, which keeps the plates of mobs behind the camera, is on for the user.

### 2.4 Runners

| API | Class | Basis | Where |
|---|---|---|---|
| `CHAT_MSG_MONSTER_EMOTE`: text and sender | Readable outside dungeons and raids | Live, 73 kinds of mob in the user's saved chat; probe, 9 of 9 | `Docs/ChatInfoDocumentation.lua:1868`; `Predicates:65` |
| The same: the mob's GUID | **Absent:** nil in 9 of 9 | Probe | as above |
| `C_Spell.IsSpellInRange(spell, mob)`, on a nameplate | Readable | Probe, 2,359 reads | `Docs/SpellDocumentation.lua:948`, no flag |
| `C_Item.IsItemInRange(item, mob)`, on a nameplate | Readable | Probe, 1,322 reads, in steps of 5 yards | `Docs/ItemDocumentation.lua:1550`, no flag |
| `GetUnitSpeed(mob)` | Hidden in combat | Probe, 430 of 430 | `Docs/UnitDocumentation.lua:335`; `Predicates:155` |
| `UnitIsTapDenied` | Readable, and says nothing about fleeing | Live | `:2365`, no flag |
| A "fleeing" state | Absent: nothing in the docs matches "flee" or "fear" | Docs | — |

**Answer:** once a mob runs, the emote says so. Before that, its health tells. Lua cannot read it, but the game can
light a marker by it. For the player's own target, Lua learns one step of it: Hammer of Wrath is "only usable on
enemies that have 20% or less health", and whether it is usable can be read.

### 2.5 Curves and widgets

| API | Class | Basis | Where |
|---|---|---|---|
| `C_CurveUtil.CreateCurve`, `CreateColorCurve` | Present | Probe for the first | `Docs/CurveUtilDocumentation.lua:21`, `:11` |
| `SetAlpha` on a frame or a texture | Takes hidden values | Probe, 9,084 of 9,084 | `Docs/SimpleFrameAPIDocumentation.lua:1134`; `Docs/SimpleRegionAPIDocumentation.lua:123` |
| `StatusBar:SetValue`, `SetMinMaxValues`; `FontString:SetFormattedText` | Take hidden values | Live (the threat panel) | `Docs/SimpleStatusBarAPIDocumentation.lua:355`, `:229`; `Docs/SimpleFontStringAPIDocumentation.lua:539` |
| `curve:Evaluate(hidden)` | Refused from our code | Docs (`AllowedWhenUntainted`) | `Docs/LuaCurveObjectAPIDocumentation.lua`, `Evaluate` |

**Answer:** the game evaluates a curve on one hidden percent, and we pass the outcome on unread.

### 2.6 The damage meter

| API | Class | Basis | Where |
|---|---|---|---|
| `C_DamageMeter.GetCombatSessionSourceFromType`, `DamageTaken` | Hidden in combat; the total is readable after | Probe, all six fights | `Docs/DamageMeterDocumentation.lua:77`, `SecretWhenInCombat` |
| The same: `creatureName` per spell | Came back empty, 13 rows of 13 | Probe | `:215` |

**D9 stands.** The meter did not name the attackers, so a database would need another source. It would also say
nothing about which mob runs, or when mana is short, and those are the failure.

### 2.7 Not in the brief

`UNIT_COMBAT` on the player hides only the amount (`Docs/UnitDocumentation.lua:4169`); the probe read what happened,
the crit flag and the school of all 221 hits. §4.2 says why the gauge does not use it.

## 3. What the user's own fights show

From `PersonalAddonDiagnostics` (the threat panel's `sweeps` at 0.25 s, `threatReadsPlain`, `rowsShownMax`) and the
flee lines in Everchat's saved history, before the probe, all on build 71619:

| Session | In combat | Mobs engaged, on average | Most at once | Flee lines |
|---|---|---|---|---|
| 1 | 461 s | 1.3 | 3 | 9 |
| 2 | 136 s | 1.0 | 1 | 0 |
| 3 | 493 s | 1.2 | 3 | 8 |
| **All** | **18 min** | **1.2** | **3** | **17** |

Everchat keeps 128 lines per window, so the flee lines are a minimum.

- **A spike of "+2 mobs" would hardly ever fire.** Hence D5: one unplanned mob is the event.
- **About one runner a minute.** The running marker is not rare, so it has to go as soon as the run is over.

## 4. The probe

`AegisPip/Probe.lua`, throwaway. The user ran it on 2027-01-01, 11:17 to 11:28: six fights, nine elite trolls of three
kinds, levels 48 to 50. Nothing was refused and nothing faulted, by the probe, PersonalAddon's block log and
BugGrabber. PersonalAddon's own counters for the last fight agree with the probe's (365 sweeps, 2.05 mobs on average).

### 4.1 Answers

| # | Question | Answer |
|---|---|---|
| P1 | Does the game light a nameplate marker from hidden health? | It took all 1,764 values. Whether it looked right is the user's to say (§7, Q3) |
| P2 | Does the game light pips from hidden mana? | Yes, 7,320 of 7,320. Not needed any more (D10) |
| P3 | Does the emote say which mob? | **No.** §5.2 has the way round |
| P4 | Is a mob's distance readable on a nameplate? | Yes |
| P5 | How long is a run? Does the mob keep its threat and its plate? | §4.2. It keeps both |
| P6 | At what health do mobs break? | By estimate at 9 to 17%. Seven of eight targets were under 20% for 1.0 to 4.2 s before the emote; the eighth is not clear |
| P7 | What share of kills run? | **Nine of nine,** once each. All were humanoids |
| P8 | Is "not enough mana" readable? | Yes |
| P9 | Is "on cooldown" readable? | Yes, by `isActive` without `isOnGCD` |
| P10 | Are hits on the player readable? | Yes, and of little use (§4.2) |
| P11 | Whom was a cast aimed at? | Yes: 16 Holy Shocks at the enemy, 3 at the player |
| P12 | Is damage taken readable after the fight? | Yes, the total |

### 4.2 The runs

Eight of the nine. The ninth mob was fighting somebody else.

| Fight | Emote at | Under 20% for | Past 10 yards after | Farthest | Back within 10 after | Hammer of Wrath affordable |
|---|---|---|---|---|---|---|
| 1 | 32.9 s | 1.0 s | never | 5–10 yards | — | yes |
| 2 | 39.1 s | 4.2 s | never, it died | 0–5 | — | yes |
| 3 | 26.8 s | 1.8 s | 2.3 s | 30–35 | more than 15 s | yes |
| 3 | 34.1 s | 2.9 s | 2.2 s | 30–35 | 13.8 s | yes |
| 4 | 26.9 s | 3.2 s | 5.1 s | 15–20 | 7.7 s | **no** |
| 5 | 35.0 s | 2.6 s | never, it died | 0–5 | — | yes |
| 6 | 52.5 s | 3.6 s | 2.7 s | 30–35 | more than 15 s | yes |
| 6 | 78.0 s | not clear | 3.6 s | 25–30 | 12.7 s | **no** |

- **The stun's window is short.** Hammer of Justice reaches 10 yards, and runners were past that 2 to 5 seconds after
  the emote. The warning before the emote is what buys time.
- **Two of the eight broke while the player could not afford Hammer of Wrath,** the answer used in all six fights.
  Hammer of Justice was used in three. In both cases the player's biggest heal had already been out of reach, first 14
  and 8 seconds before.
- **Hits say less than the number of mobs.** One mob landed 1.7 to 2.8 hits in five seconds, two landed 2.3 to 3.9.
- **A mob can be on the player's threat list and fighting somebody else** (threat status 0). It is not the player's
  add. Hence D5's refinement: status 2 or 3.
- **95% of the mana went on offence and runners.** Of 14,164, healing took 744, all of it Holy Shock.

## 5. Provisional design

### 5.1 The pips

Lua picks a cell of this table from what it can read. Every cell adds up to six. Cells are SYS·ENG·WEP.

| What is on the player | Normal | Low on mana |
|---|---|---|
| Only what the player pulled, one or two | 1·0·5 | 3·0·3 |
| One unplanned add, or three in all | 3·0·3 | 5·0·1 |
| Two unplanned adds, or four in all | 5·0·1 | 6·0·0 |
| One of them is running | 1·4·1 | 2·4·0 |
| Running, with an unplanned add on the player | 3·3·0 | 3·3·0 |

**Changed from revision 1,** where four bands of hidden mana picked the column. In an ordinary fight only mana would
have moved those pips, so they would have been a mana bar under another name, which D10 rules out. Now the pips move
on mobs and runners, and mana counts once: low, or not (§7, Q1). Lua knows every pip, so the gauge can be tested
offline, and the log can say how long each style lasted.

- **Low on mana:** the player cannot cast their biggest heal (Holy Light, 580 mana, 22% of the maximum). It ends once
  they could for 8 seconds running, so that regeneration does not make the pips flicker.
- **Brightness:** dim in the first row, bright in every other, and bright when low on mana.
- **ENG's frame turns amber** when any mob on the player is about to run. One outline per mob, laid over each other,
  each lit from its own mob's hidden health. This is the one part of the gauge Lua cannot see.
- **ENG is hollow** when no answer to a runner is ready: neither Hammer of Justice (instant, 10 yards, 90 mana, a
  minute's cooldown) nor Hammer of Wrath (a second's cast, 30 yards, 216 mana).
- **Left out:** a cue for the player's own health. The client flashes the screen's edge at 35%
  (`Blizzard_FrameXML/Shared/LowHealthFrame.lua`).

Fight 4 of the probe, as the gauge would have shown it:

| From | Pips | Why |
|---|---|---|
| 0.0 s | 1·0·5 | One mob, pulled |
| 13.0 s | 3·0·3 | Low on mana |
| 26.9 s | 2·4·0 | It runs, and Hammer of Wrath is out of reach. ENG is hollow too if the stun was on cooldown, which the probe did not record |
| 34.9 s | 3·0·3 | It is back |

```mermaid
flowchart LR
    plates[Nameplates and threat] --> watch[Fight watch]
    casts[Your casts, costs and cooldowns] --> watch
    emote[Flee emote] --> watch
    watch -->|cell of the table| gauge[Gauge]
    watch -->|who may be running| markers[Nameplate markers]
    watch -->|a fight ends| log[Fight log]
    health[(Hidden mob health)] -. curve .-> markers
    health -. curve .-> gauge
```

### 5.2 A runner's markers

Both stand above the middle of the bar (D11). **About to run** is amber and **running** is red.

- **Which twin is running:** the emote names a mob and not which one. After it, every mob of that name on the player
  gets the red marker, and each marker is lit by its own mob's hidden health. A healthy twin's stays dark.
- **When the red one goes:** when the mob is dead, or back within 10 yards, but not before 8 seconds, because a runner
  can leave late (after 5 seconds in fight 4). After 20 seconds in any case.

```mermaid
stateDiagram-v2
    [*] --> Holding: attacks the player
    Holding --> AboutToRun: health below the threshold, seen by the game alone
    AboutToRun --> Running: flee emote
    Holding --> Running: flee emote
    Running --> Holding: back within 10 yards after 8 s, or 20 s are up
    Running --> Lost: nameplate gone, not dead
    Lost --> Running: nameplate back
    Running --> [*]: dies
    AboutToRun --> [*]: dies
    Holding --> [*]: dies or leaves combat
```

A mob that is *Lost* still counts as on the player. None was lost in the probe.

### 5.3 Seams

```
type FightSnapshot = {
    attackers: Count,
    unplannedAdds: Count,
    running: Boolean,
    mana: Enough | Low | Unread,
    answerReady: Boolean | Unread
}

type PipShare = { sys: PipCount, eng: PipCount, wep: PipCount }

# The cell of the posture table that holds now.
# pre:  the snapshot is this sweep's
# post: the share adds up to six; a runner outranks adds; an Unread field counts as the calmer case
function share_for(snapshot: FightSnapshot) -> PipShare

# Draws the share, its brightness, and whether ENG is hollow.
# post: nothing hidden was read; an unchanged share draws nothing
function show_share(gauge: Gauge, share: PipShare, snapshot: FightSnapshot) -> None

# The mobs a flee emote may be about: those of that name attacking the player.
# post: NotOurs when there is none; otherwise one or more, all of the same name
function possible_runners(emote: FleeEmote, attackers: List<Attacker>) -> List<Attacker> | NotOurs

# Lights a marker from the mob's hidden health.
# pre:  the mob has a nameplate; the curve was built at enable
# raises: nothing; a refused draw is a DrawRefusal with the client's reason
function light_by_health(
    marker: RunnerMarker,
    mob: UnitToken,
    threshold: HealthCurve
) -> Result<Drawn, DrawRefusal>
```

### 5.4 The fight log

One line per fight, the newest first, fifty at most, without mob names, in a SavedVariable of its own, with a command
to clear it. The window opens and closes with a slim button in the style of **Options**, in the group beside the bags,
and with a command. Mouse only, as the group's other buttons are.

The probe's fights, as the log would show them:

| Began | Length | Most on you | Adds | Runners, got away | Mana: offence, healing, runners | Low on mana | Damage taken |
|---|---|---|---|---|---|---|---|
| 11:26 | 92 s | 2 | 0 | 2, 2 | 3,276 · 496 · 522 | 23 s | 5,021 |
| 11:22 | 40 s | 1 | 0 | 1, 0 | 1,672 · 0 · 216 | 0 s | 1,716 |
| 11:20 | 36 s | 1 | 0 | 1, 1 | 1,420 · 0 · 432 | 23 s | 1,792 |
| 11:19 | 53 s | 2 | 0 | 2, 2 | 1,742 · 248 · 738 | 0 s | 3,704 |
| 11:18 | 40 s | 1 | 0 | 1, 0 | 1,440 · 0 · 306 | 0 s | 1,505 |
| 11:17 | 46 s | 1 | 0 | 1, 0 | 1,440 · 0 · 216 | 0 s | 3,053 |

"Got away" is past 10 yards. "Runners" in the mana column is Hammer of Justice and Hammer of Wrath.

### 5.5 Where it sits

- **New:** a fight watch in `Core/`, one reader for the three features that use it: the gauge, the runner markers and
  the fight log, each with its own switch.
- **Reused:** `Threat.ClassifyAggro`, `ClientRead.Pass`, `PanelChrome`, `Preview`, `FramePool`, `Diagnostics`, and the
  attach and detach calls `Nameplates` makes for `QuestMarkers`, whose marker has the bar's left end.
- **Moved:** the cast pricing in `Features/FiveSecondRule.lua` (`classifyCastCost`) goes to `Core/` and returns the
  cost.
- **Distance** comes from the player's own spells (Judgement, 10 yards), not items. The item checks worked, but an
  item the client has not loaded answers nothing, and another addon may have loaded these.
- **README rules:** 6 (our frames anchor to the plate, and are never its children); 9 (`CHAT_MSG_MONSTER_EMOTE` is
  synchronous, so its handler only records); 10; 11 (each flag §2 relies on becomes a premise). The log's button joins
  the clickable frames under "Known Exceptions".

## 6. Verdict

**Go.** All three parts of the failure can be seen live: a runner, one mob too many, and too little mana.

**What it adds to the bars and nameplates:** they show health, mana and who is there. They do not say that a mob is
about to run, that one joined uninvited, or that the player has no answer ready.

**What it will not do:** say how hard the next hits are, or how long the mana lasts. Both are hidden.

## 7. Round two

1. **Mana's say in the pips.** A) "Low on mana" moves pips from WEP to SYS, as in §5.1 (recommended: §4.2's two runs).
   B) None.
2. **Which mobs get the "about to run" marker.** A) Humanoids, and any other kind once one has run from the player
   (recommended). That keeps a list of creature kinds, with no numbers. B) Every mob on the player. C) Only kinds seen
   to run.
3. **When it lights.** A) At 25%, as in the probe: by estimate 3 to 6 seconds ahead (recommended). B) 20%: 1 to 4
   seconds. C) 30%: 5 to 9 seconds.

## 8. Facts to record, once the user approves

For `PROJECT.md`, "Hazards", each from the user's run of 2027-01-01 on build 71619:

- `CHAT_MSG_MONSTER_EMOTE` carries the text with `%s` for the name, and the name, but no GUID. Two mobs of one name
  cannot be told apart by it.
- `C_Spell.IsSpellUsable` reads plain in combat, its "not enough power" answer included. For Hammer of Wrath it also
  says whether the target is at 20% or less.
- In combat `C_Spell.GetSpellCooldown` keeps `isActive` and `isOnGCD` plain, and
  `GetSpellCooldownDuration(…):IsZero()` is secret.
- `UnitPowerMax` and `UnitHealthMax` read plain for the player. `GetUnitSpeed` on a mob, and `GetManaRegen`, are
  secret in combat.
- `C_Spell.IsSpellInRange` and `C_Item.IsItemInRange` read plain on a hostile nameplate in combat.

## Assumptions

- **N1.** The pips show the style the fight calls for, for the player to adjust to. They do not report what the player
  is doing.
- **N2.** The markers and the gauge are the only alert for runners, and the gauge the only one for adds (Q5).
- **N3.** The threat panel stays as it is. The gauge sums up; it replaces nothing.
- **N4.** The gauge is never clickable in a fight. It is dragged with the mouse, or placed by X and Y.
- **N5.** It shows on a paladin only, for now: the heal and both hammers are paladin spells.
- **N6.** Consecration counts as offence, as in the brief.

## Revision history

| Rev | Date | Change |
|---|---|---|
| 1 | 2027-01-01 | The matrix, the probe and a first design |
| 2 | 2027-01-01 | The probe's answers; D10 and D11; D5 refined; the pips follow mobs and runners, with mana reduced to low or not |
