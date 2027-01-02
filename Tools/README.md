# Tools

Offline tooling for PersonalAddon. Nothing here loads in game: the client loads only
the files `PersonalAddon.toc` lists. The design is
[Architecture/20261002-Phase10.md](../Architecture/20261002-Phase10.md).

| Folder | What it does |
|---|---|
| `harness/` | Loads the addon into a real Lua 5.1 over stubbed client APIs and runs the checks of every phase and patch since Phase 7, one fresh runtime per session: seventy-seven sessions, 4,272 checks after Patch 11. After the lint it runs G1, which checks that `glyphs/` reproduces `Media/NewQuestMark.tga` |
| `lint/` | The secret-read lint (README rule 10): fails any read of a value the client may make secret that bypasses `ClientRead`. Thirteen lines are allowlisted, each with its reason, in `secret_lint_allow.txt` |
| `patchcheck/` | The patch check (README rule 11): after a client patch, tests every fact our designs rely on about Blizzard's code against the new UI export |
| `glyphs/` | Draws the quest list's new-in-Forever mark, `Media/NewQuestMark.tga`: a white lemniscate, 32 by 32, the same bytes on every run (Architecture/20261210-Phase27.md section 7.2) |
| `recipecolours/` | Builds `Core/RecipeColourData.lua`, the skills at which recipes change colour, from a copy of the client's data table |
| `flightpaths/` | Builds `Core/FlightPathData.lua`, the length of every flight path and where the flight points are, from copies of three of the client's data tables |
| `common/` | What they share: paths, the API docs parser, the load set, the Lua index |

## Setup

Python 3.12 or later. The patch check and the lint need nothing else. The harness
needs lupa, pinned in `requirements.txt`, importable by the `python` that runs it.
Install it into that Python:

```
python -m pip install -r Tools\requirements.txt
```

or into a virtual environment kept outside the repo, and run the tools with its
`python`:

```
python -m venv C:\tmp\PersonalAddonVenv
C:\tmp\PersonalAddonVenv\Scripts\pip install -r Tools\requirements.txt
```

`python -I` skips the user site-packages, so it won't find a lupa installed there
(a Microsoft Store Python installs there by default).

Every path is worked out from where the tools sit, three folders below the client.
To override one, such as the baseline store's location, put the key in
`Tools/config.local.toml`, which git ignores. `Tools/config.toml` lists the keys.
The client binary is found by name through `client_binary` (default `Wow.exe`; the
beta's was `WowB.exe`), and the patch check's `--binary` overrides it for one run
(Architecture/20261104-Patch02.md section 2.4).

## Commands

```
python Tools/harness/run.py [session...] [--no-lint] [--chat]
python Tools/lint/secret_lint.py
python Tools/patchcheck/patch_check.py status | adopt | check | accept [--reviewed] [--resume]
python Tools/patchcheck/tests/test_patch_check.py
python -I Tools/recipecolours/make_table.py <SkillLineAbility.csv> <client build>
python -I Tools/flightpaths/make_table.py <folder> <client build>
python -I Tools/glyphs/make_quest_mark.py Media/NewQuestMark.tga
```

## After a client patch

No design or test may rely on Blizzard's source until `status` reports `UpToDate`.

1. `python Tools/patchcheck/patch_check.py status`. Anything other than `UpToDate` means
   a check is due.
2. Export the new UI: launch the client with `-console`, open the console at the login
   screen and run `exportInterfaceFiles code`. Quit, then remove `-console` again.
3. `python Tools/patchcheck/patch_check.py check`. It writes a report to
   `Tools/patchcheck/reports/`, and exits 0 for Pass, 2 for Review, 1 for Fail.
4. Act on the verdict:
   - **Pass:** `accept`.
   - **Review:** read the report. Each premise that needs review says what to re-read.
     When every design still holds, `accept --reviewed`. When one does not, change the
     design or the code, and the register, then check again.
   - **Fail:** a premise broke, a name we use is gone, or the lint fails. Fix it, then
     check again. A Fail cannot be accepted.
5. Commit `Tools/patchcheck/verified.json` with the report.

**The recipe colours** are the client's data, which the export leaves out, so nothing above
checks them. The recipe index does, in game: if `recipeIndex`'s `coloursDiffer` or
`coloursUnknown` grows after a patch, download
`https://wago.tools/db2/SkillLineAbility/csv?build=<build>` into an empty folder and run
`make_table.py` on it (Architecture/20261206-Patch05.md section 3.3).

**The highest skill** a profession reaches is 300 by the user's word
(Architecture/PROJECT.md, S26). If `recipeIndex`'s `maximumPastHighest` grows after a
patch, the game has a new rank: ask the user, and change `PROFESSION_HIGHEST_SKILL` in
`Core/Constants.lua` (Architecture/20261231-Patch08.md section 3.4).

**The flight paths** are the client's data too. Any of three things is the sign after a patch: `flightTimes`'
`legsUnknown` grows, or `flight`'s `landedElsewhere`, both of which `/pa flight` prints; or flights take much
longer or shorter than was shown, which the log in `PersonalAddonFlights` has for the last twenty. Then
download `TaxiNodes`, `TaxiPath` and `TaxiPathNode` for the new build from
`https://wago.tools/db2/<table>/csv?build=<build>` into an empty folder, named `<table>.csv`, and run
`Tools/flightpaths/make_table.py` on the folder (Architecture/20261226-Phase30.md section 4.1). It fails when
a leg on which the mount flies faster is gone: take that leg out of the script's `FAST_FROM_WAYPOINT`, and
ask the user before marking another (Architecture/PROJECT.md, S20).

`accept` copies the export into the baseline store, `C:\tmp\PersonalAddonBaseline` by
default, all or nothing. If it is interrupted, the next `adopt`, `check` or `accept`
recovers first and prints what it did; `status` only reports it. If the store is ever
lost, `check` still runs from `verified.json`, without line diffs.

## The premise register

`patchcheck/premises.toml` holds the facts a design relies on. A design that relies on
a new one adds an entry in the same change (README rule 11). Each entry names its
source, what to re-read if it stops holding, and one check: `Callers`, `Defined`,
`Pattern`, `FlagAbsent`, `FlagEquals` or `Watch`. Names our code uses, such as hook targets, events
and client functions, need no entry: the patch check finds them in the code each run.
