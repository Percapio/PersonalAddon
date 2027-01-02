"""Loads PersonalAddon's TOC files into a real Lua 5.1 (lupa) over stubbed client
APIs, then runs one test file per session, each in a fresh runtime.

Sessions: Phase 7's nameplate checks (tests.lua, "main" and "withheld"), Phase 8's
checks (tests8.lua, four variants), Phase 9's (tests9.lua, four variants),
Phase 10's (tests10.lua), Phase 11's (tests11.lua, three variants), Phase 12's
(tests12.lua, two variants) Phase 13's (tests13.lua, two variants) Phase 14's (tests14.lua), Phase 15's (tests15.lua), Phase 16's (tests16.lua), Phase 17's (tests17.lua), Phase 18's (tests18.lua), Phase 19's (tests19.lua), Phase 20's (tests20.lua, two
variants), Patch 02's (testsPatch02.lua, three variants), Phase 21's (tests21.lua,
three variants), Phase 22's (tests22.lua, two variants), Patch 03's (testsPatch03.lua), Phase 23's (tests23.lua,
three variants), Patch 04's (testsPatch04.lua), Phase 24's (tests24.lua, two variants), Phase 25's and Patch 05's
(tests25.lua, two variants), Phase 26's (tests26.lua), Phase 27's (tests27.lua, three variants), Phase 28's
(tests28.lua, two variants), Phase 29's (tests29.lua, three variants), Phase 30's (tests30.lua, five
variants), Phase 31's (tests31.lua, four variants), Phase 32's (tests32.lua, six variants), Phase 33's
(tests33.lua, six variants), Patch 09's (testsPatch09.lua, three variants), and Patch 10's (testsPatch10.lua, two
variants). The static secret-read lint (Tools/lint) runs first; --no-lint skips it. Phase 27's glyph check, G1, runs after it: the
generator must reproduce Media/NewQuestMark.tga byte for byte. Moved from c:\\tmp\\PersonalAddonHarness by
Architecture/20261002-Phase10.md section 2.

Usage: python Tools/harness/run.py [session...] [--no-lint] [--chat]
"""
import pathlib
import sys

HERE = pathlib.Path(__file__).resolve().parent
TOOLS = HERE.parent
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from lupa.lua51 import LuaRuntime  # noqa: E402

from common import paths  # noqa: E402

ADDON = paths.REPO

SESSIONS = [
    ("main", "tests.lua"),
    ("withheld", "tests.lua"),
    ("phase8", "tests8.lua"),
    ("phase8-withheld", "tests8.lua"),
    ("phase8-positional", "tests8.lua"),
    ("phase8-noglobals", "tests8.lua"),
    ("phase9", "tests9.lua"),
    ("phase9-raid", "tests9.lua"),
    ("phase9-baddiag", "tests9.lua"),
    ("phase9-noapi", "tests9.lua"),
    ("phase10", "tests10.lua"),
    ("phase10-noenum", "tests10.lua"),
    ("phase11", "tests11.lua"),
    ("phase11-hidden", "tests11.lua"),
    ("phase11-noplates", "tests11.lua"),
    ("phase13", "tests13.lua"),
    ("phase13-refused", "tests13.lua"),
    ("phase14", "tests14.lua"),
    ("phase15", "tests15.lua"),
    ("phase16", "tests16.lua"),
    ("phase17", "tests17.lua"),
    ("phase18", "tests18.lua"),
    ("phase19", "tests19.lua"),
    ("phase20", "tests20.lua"),
    ("phase20-nocostapi", "tests20.lua"),
    # Architecture/20261104-Patch02.md section 9.1.
    ("patch02", "testsPatch02.lua"),
    ("patch02-oldprovider", "testsPatch02.lua"),
    ("patch02-noprovider", "testsPatch02.lua"),
    # Architecture/20261112-Phase21.md section 16.1.
    ("phase21", "tests21.lua"),
    ("phase21-hidden", "tests21.lua"),
    ("phase21-noapi", "tests21.lua"),
    # Architecture/20261122-Phase22.md section 14.1.
    ("phase22", "tests22.lua"),
    ("phase22-nohook", "tests22.lua"),
    # Architecture/20261122-Patch03.md section 14.1.
    ("patch03", "testsPatch03.lua"),
    # Architecture/20261205-Phase23.md section 14.1.
    ("phase23", "tests23.lua"),
    ("phase23-badsaved", "tests23.lua"),
    ("phase23-noapi", "tests23.lua"),
    # Architecture/20261205-Patch04.md section 11.1.
    ("patch04", "testsPatch04.lua"),
    # Architecture/20261205-Phase24.md section 13.1.
    ("phase24", "tests24.lua"),
    ("phase24-noskills", "tests24.lua"),
    # Architecture/20261206-Phase25.md section 13.1.
    ("phase25", "tests25.lua"),
    ("phase25-nokaydee", "tests25.lua"),
    # Architecture/20261206-Phase26.md section 11.1.
    ("phase26", "tests26.lua"),
    # Phase 27 (Architecture/20261210-Phase27.md section 14.1): QuestieDB present, absent, and without Support.
    ("phase27", "tests27.lua"),
    ("phase27-noquestie", "tests27.lua"),
    ("phase27-nosupport", "tests27.lua"),
    # Phase 28 (Architecture/20261225-Phase28.md section 14.1): with QuestLogPushQuest, and without.
    ("phase28", "tests28.lua"),
    ("phase28-noapi", "tests28.lua"),
    # Phase 29 (Architecture/20261225-Phase29.md section 14.1): QuestieDB present, absent, and a client without
    # GetInventoryItemsForSlot, the mailbox's Open All button and IsDataSourceChanging.
    ("phase29", "tests29.lua"),
    ("phase29-noquestie", "tests29.lua"),
    ("phase29-noapi", "tests29.lua"),
    # Phase 30 (Architecture/20261226-Phase30.md section 14.1): a UI load in mid-flight, reloaded and logged in, an
    # unreadable store, and a client without TakeTaxiNode and FlipCameraYaw.
    ("phase30", "tests30.lua"),
    ("phase30-reload", "tests30.lua"),
    ("phase30-login", "tests30.lua"),
    ("phase30-badsaved", "tests30.lua"),
    ("phase30-noapi", "tests30.lua"),
    # Phase 31 (Architecture/20261230-Phase31.md section 15.1): a fresh install, a 1.20.1 store, the plain look on a
    # screen that does not read, and a client without the two calls a border needs.
    ("phase31", "tests31.lua"),
    ("phase31-upgrade", "tests31.lua"),
    ("phase31-plain", "tests31.lua"),
    ("phase31-noapi", "tests31.lua"),
    # Phase 32 (Architecture/20270101-Phase32.md section 16.1): a paladin, a UI load in the middle of a fight, an unreadable
    # store, a warlock on a German client and then an English one, a client without curves, the damage meter and the
    # spellbook's functions, and one that will not deliver PLAYER_REGEN_ENABLED.
    ("phase32", "tests32.lua"),
    ("phase32-reload", "tests32.lua"),
    ("phase32-badsaved", "tests32.lua"),
    ("phase32-other", "tests32.lua"),
    ("phase32-noapi", "tests32.lua"),
    ("phase32-refused", "tests32.lua"),
    # Phase 33 (Architecture/20270101-Phase33.md section 18.1): a paladin, a UI load in the middle of a fight, a warlock, a
    # client without curves and then one without animation groups, neither with a mob's kind of power, a tooltip's lines or
    # an item's cooldown, the settings and fights of 1.22, and one that will not deliver PLAYER_REGEN_ENABLED.
    ("phase33", "tests33.lua"),
    ("phase33-reload", "tests33.lua"),
    ("phase33-other", "tests33.lua"),
    ("phase33-noapi", "tests33.lua"),
    ("phase33-upgrade", "tests33.lua"),
    ("phase33-refused", "tests33.lua"),
    # Patch 09 (Architecture/20270101-Patch09.md section 10.1): a paladin and then a warlock, the saved file of 1.23.0, and a
    # client without IsMouseButtonDown, GetPhysicalScreenSize and the meter's DamageDone.
    ("patch09", "testsPatch09.lua"),
    ("patch09-upgrade", "testsPatch09.lua"),
    ("patch09-noapi", "testsPatch09.lua"),
    # Patch 10 (Architecture/20270102-Patch10.md section 8.1): a paladin among mobs far below, and the saved file of 1.23.1.
    ("patch10", "testsPatch10.lua"),
    ("patch10-upgrade", "testsPatch10.lua"),
]

# A chat line naming one of these alongside "raised" or "faulted" is an error.
WATCHED = ("nameplates", "settingsWindow", "equippedSkills", "toasts", "autoSortBags",
           "autoSellJunk", "damageBreakdown", "threatPanel", "Dispatch", "CallWindow",
           "fiveSecondRule", "questieBridge", "upkeep", "rareAlerts", "Upkeep", "rare alert",
           "recipeIndex", "itemAdvice", "auctionScan", "WorkQueue", "recipe index", "item tooltip",
           "auction scan", "craftPanel", "craft panel", "Kaydee", "goldWindow", "gold window", "questList",
           "quest list", "questShare", "quest sharing", "share box", "trinketBox", "trinket box",
           "openAllMail", "Open All", "ReagentSources", "flightCountdown", "flightCamera", "flight countdown",
           "flight camera", "flight times", "appearance", "window borders", "postureGauge", "posture gauge",
           "runnerMarkers", "runner markers", "fightLog", "fight log", "following a fight", "combat windows")


def toc_files():
    for raw in (ADDON / "PersonalAddon.toc").read_text(encoding="utf-8").splitlines():
        line = raw.strip()
        if line and not line.startswith("#"):
            yield line


def run_session(session, tests):
    lua = LuaRuntime(unpack_returned_tuples=True)
    lua.execute((HERE / "stubs.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs8.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs9.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs11.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs12.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs13.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs16.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs17.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs18.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs19.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs20.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubsPatch02.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs21.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs22.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubsPatch03.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs23.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs24.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs25.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs26.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs27.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs28.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs29.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs30.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs31.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs32.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubs33.lua").read_text(encoding="utf-8"))
    lua.execute((HERE / "stubsPatch09.lua").read_text(encoding="utf-8"))
    lua.globals().HARNESS_SESSION = session
    load = lua.eval(
        "function(src, name) local f, err = loadstring(src, '@' .. name) "
        "if not f then error(err) end f('PersonalAddon', HARNESS_NS) end"
    )
    # Each file's source by its path, so a session can load a second copy of one module and
    # drive it alone (Phase 25 section 13.1: the Kaydee bridge stands down once per UI load). The paths in load
    # order, so that one can load the whole addon again, as a /reload does (Phase 30 section 14.1).
    sources = lua.table()
    lua.globals().HARNESS_FILES = lua.table_from([name.replace("\\", "/") for name in toc_files()])
    for name in toc_files():
        relative = name.replace("\\", "/")
        source = (ADDON / relative).read_text(encoding="utf-8")
        sources[relative] = source
        load(source, name)
    lua.globals().HARNESS_SOURCES = sources
    lua.execute((HERE / tests).read_text(encoding="utf-8"))
    result = lua.globals().HARNESS_RESULT
    failures = list(result.failures.values())
    errors = [line for line in result.errors.values() if any(word in line for word in WATCHED)]
    print(f"[{session}] passed {result.passed}, failed {len(failures)}")
    for failure in failures:
        print("  FAIL", failure)
    for line in errors:
        print("  ERROR LINE", line)
    if "--chat" in sys.argv:
        for line in result.chat.values():
            print("   |", line)
    return len(failures) + len(errors)


def run_lint():
    """Phase 9 section 9.2: the static secret-read lint runs before any session."""
    from lint import secret_lint
    hits, stale, entries, sizes = secret_lint.lint()
    print("[lint] secret-capable from the docs: %d global, %d namespaced, %d widget methods, %d events" % sizes)
    for relative, number, name, rule, text in hits:
        print(f"  HIT {relative}:{number} {name} ({rule}): {text[:100]}")
    for entry in stale:
        print(f"  STALE allowlist entry: {entry['file']} | {entry['name']} | {entry['snippet']}")
    print(f"[lint] {len(hits)} hit(s), {len(entries)} allowlisted, {len(stale)} stale")
    return len(hits) + len(stale)


def run_glyph_check():
    """Phase 27 section 14.1, G1: the generator reproduces the committed mark byte for byte, and the
    file's header is an uncompressed 32-bit TGA, 32 by 32, alpha bits 8, rows bottom to top."""
    import importlib.util
    import struct
    import tempfile
    spec = importlib.util.spec_from_file_location("make_quest_mark", TOOLS / "glyphs" / "make_quest_mark.py")
    generator = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(generator)
    committed = (ADDON / "Media" / "NewQuestMark.tga").read_bytes()
    with tempfile.TemporaryDirectory() as folder:
        target = pathlib.Path(folder) / "NewQuestMark.tga"
        generator.make_quest_mark(target)
        fresh = target.read_bytes()
    problems = []
    if fresh != committed:
        problems.append("the generator does not reproduce Media/NewQuestMark.tga")
    image_type = committed[2]
    width, height = struct.unpack("<HH", committed[12:16])
    depth, descriptor = committed[16], committed[17]
    if (image_type, width, height, depth, descriptor) != (2, 32, 32, 32, 0x08):
        problems.append(f"header: type {image_type}, {width} by {height}, {depth} bits, descriptor {descriptor:#04x}")
    print(f"[glyph] G1 {'passed' if not problems else 'FAILED'}")
    for problem in problems:
        print("  FAIL", problem)
    return len(problems)


if __name__ == "__main__":
    only = [arg for arg in sys.argv[1:] if not arg.startswith("--")]
    total = 0 if "--no-lint" in sys.argv else run_lint()
    if not only:
        total += run_glyph_check()
    total += sum(run_session(session, tests) for session, tests in SESSIONS
                 if not only or session in only)
    sys.exit(1 if total else 0)
