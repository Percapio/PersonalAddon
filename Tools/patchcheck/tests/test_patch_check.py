"""The patch check's tests, T1-T15 (Architecture/20261002-Phase10.md section 10.1),
T16-T18 (Architecture/20261005-Phase11.md section 10.2), T19
(Architecture/20261006-Phase12.md section 14.2), and t25-t28
(Architecture/20261104-Patch02.md section 9.1: the configured client binary, a missing
one refused, the name in messages, and Patch 02's premise).

T1, T2, T15, T18 and T19 use the real exports and are skipped when one is missing. T2
also needs the current export to be the 10-02 UI source, and is skipped otherwise. The
rest copy the small synthetic export in fixtures/base to a temporary folder and
change it.

Usage: python Tools/patchcheck/tests/test_patch_check.py
"""
import dataclasses
import os
import pathlib
import re
import shutil
import sys
import tempfile
import time
import unittest

TOOLS = pathlib.Path(__file__).resolve().parents[2]
if str(TOOLS) not in sys.path:
    sys.path.insert(0, str(TOOLS))

from common import load_set, paths  # noqa: E402
from patchcheck import client_build, patch_check, premises, store, views  # noqa: E402

FIXTURE = TOOLS / "patchcheck" / "fixtures" / "base"
OLD_EXPORT = pathlib.Path(r"C:\tmp\BlizzardInterfaceCode-20260926")
BUILD = "1.60.1.70205"
# The export GAPBugs01 section 1.4 was derived from: the 10-02 UI source, which builds
# 70205 and 70235 exported byte for byte. T2 pins its counts, so it runs only while that
# export is the current one (Architecture/20261006-Phase12.md section 19).
GAPBUGS01_EXPORT_DIGEST = "2a5463e1b1dbe8eb4c9f2402948b9e0bcdf674580f535e94d2a2f394eb6dd8d6"


class Crash(Exception):
    """Stands in for the process dying mid-accept: nothing after it runs."""


def known_build(binary):
    return BUILD, None


def unreadable_build(binary):
    return None, client_build.NO_VERSION_RESOURCE


def quiet(*_):
    return None


class FixtureCase(unittest.TestCase):
    def setUp(self):
        self.temporary = pathlib.Path(tempfile.mkdtemp(prefix="patchcheck-"))
        shutil.copytree(FIXTURE, self.temporary, dirs_exist_ok=True)
        self.export = self.temporary / "export"
        # Named as the tools would look for it (Patch 02 section 2.4), so the messages
        # t27 reads carry the configured name rather than a literal.
        self.binary = self.temporary / paths.client_binary(paths.load_config()).name
        self.binary.write_bytes(b"not a real client")
        self.age_binary()
        self.paths = patch_check.ToolPaths(
            repo=self.temporary / "addon", export=self.export, binary=self.binary,
            store=self.temporary / "store", register=self.temporary / "premises.toml",
            reports=self.temporary / "reports", verified=self.temporary / "verified.json",
            allowlist=self.temporary / "allow.txt", config=paths.load_config())

    def tearDown(self):
        shutil.rmtree(self.temporary, ignore_errors=True)

    def age_binary(self, seconds_before_export=3600):
        newest = views.newest_mtime(self.temporary / "export")
        stamp = newest - seconds_before_export
        os.utime(self.binary, (stamp, stamp))

    def file(self, relative):
        return paths.addons_root(self.export) / relative

    def edit(self, relative, old, new):
        path = self.file(relative)
        text = path.read_text(encoding="utf-8")
        self.assertIn(old, text)
        path.write_text(text.replace(old, new), encoding="utf-8")
        self.age_binary()

    def append(self, relative, text):
        path = self.file(relative)
        path.write_text(path.read_text(encoding="utf-8") + text, encoding="utf-8")
        self.age_binary()

    def adopt(self):
        return patch_check.adopt(self.paths, build_reader=known_build, out=quiet)

    def check(self, build_reader=known_build):
        return patch_check.run_check(self.paths, build_reader=build_reader, out=quiet)

    def premise(self, result, premise_id):
        return next(item for item in result["premises"] if item["id"] == premise_id)

    def surface(self, result, name):
        return next((item for item in result["surface"] if item["name"] == name), None)


class FixtureTests(FixtureCase):
    def test_baseline_self_check_passes(self):
        self.adopt()
        result = self.check()
        self.assertEqual(result["verdict"]["kind"], "Pass", result["verdict"]["reasons"])
        names = {item["name"] for item in result["surface"]}
        for expected in ("UnitThreatSituation", "event CHAT_MSG_LOOT", "event CHAT_MSG_MONEY",
                         "lua CompactUnitFrame_UpdateAll", "lua ContainerFrameCombinedBags",
                         "registry ContainerFrame.OpenBag"):
            self.assertIn(expected, names)

    def test_t3_second_caller_breaks_the_sole_caller_premise(self):
        self.adopt()
        self.append("Blizzard_UIPanels/Bags.lua", "\nfunction Bags_Other()\n\tSetPreferredGamepadInteractTarget(nil);\nend\n")
        result = self.check()
        self.assertEqual(self.premise(result, "SOLE-CALLER")["status"], premises.BROKEN)
        self.assertEqual(result["verdict"]["kind"], "Fail")

    def test_t3_caller_in_an_xml_handler_is_seen(self):
        self.adopt()
        self.edit("Blizzard_UIPanels/Bags.xml", "Bags_OnShow(self);",
                  "Bags_OnShow(self);\n\t\t\t\tSetPreferredGamepadInteractTarget(nil);")
        result = self.check()
        outcome = self.premise(result, "SOLE-CALLER")
        self.assertEqual(outcome["status"], premises.BROKEN)
        self.assertIn("Blizzard_UIPanels/Bags.xml:9", outcome["evidence"])

    def test_t4_removed_hook_target_is_gone(self):
        self.adopt()
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua",
                  "function CompactUnitFrame_UpdateAll(frame)\nend\n", "")
        result = self.check()
        self.assertEqual(self.surface(result, "lua CompactUnitFrame_UpdateAll")["change"], "Gone")
        self.assertEqual(result["verdict"]["kind"], "Fail")

    def test_t5_loot_chat_in_lockdown_breaks_its_premise(self):
        self.adopt()
        self.edit("Blizzard_APIDocumentationGenerated/ChatInfoDocumentation.lua",
                  'LiteralName = "CHAT_MSG_LOOT",',
                  'LiteralName = "CHAT_MSG_LOOT",\n\t\t\tSecretInChatMessagingLockdown = true,')
        result = self.check()
        self.assertEqual(self.premise(result, "LOOT-TEXT-READABLE")["status"], premises.BROKEN)
        self.assertEqual(result["verdict"]["kind"], "Fail")

    def test_t6_secret_threat_breaks_its_premise_and_changes_flags(self):
        self.adopt()
        self.edit("Blizzard_APIDocumentationGenerated/UnitDocumentation.lua",
                  "SecretWhenUnitThreatStateRestricted = true,",
                  "SecretWhenUnitThreatStateRestricted = true,\n\t\t\tSecretReturns = true,")
        result = self.check()
        self.assertEqual(self.premise(result, "THREAT-READABLE")["status"], premises.BROKEN)
        self.assertEqual(self.surface(result, "UnitThreatSituation")["change"], "FlagsChanged")
        self.assertEqual(result["verdict"]["kind"], "Fail")

    def test_t7_unknown_toc_tag_is_listed_and_reviewed(self):
        self.adopt()
        self.edit("Blizzard_UIPanels/Blizzard_UIPanels.toc", "Bags.lua", "Bags.lua [SomeNewTag value]")
        result = self.check()
        self.assertTrue(any("SomeNewTag" in tag for tag in result["loadSet"]["unknownTags"]))
        self.assertEqual(result["verdict"]["kind"], "Review")
        self.assertEqual(self.premise(result, "SOLE-CALLER")["status"], premises.HOLDS)

    def test_t8_definition_moved_to_a_classic_only_file_is_gone(self):
        self.adopt()
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua",
                  "function CompactUnitFrame_UpdateHealthColor(frame)", "local function NotAnymore(frame)")
        self.append("Blizzard_UnitFrame/Vanilla/UnitFrameClassic.lua",
                    "\nfunction CompactUnitFrame_UpdateHealthColor(frame)\nend\n")
        result = self.check()
        self.assertEqual(self.surface(result, "lua CompactUnitFrame_UpdateHealthColor")["change"], "Gone")
        self.assertEqual(result["verdict"]["kind"], "Fail")

    def test_t9_degraded_check_without_the_store_copy(self):
        self.adopt()
        shutil.rmtree(self.paths.store / store.EXPORT)
        result = self.check()
        self.assertTrue(result["degraded"])
        self.assertEqual(self.premise(result, "COLOUR")["status"], premises.HOLDS)
        self.assertEqual(result["verdict"]["kind"], "Review")
        self.assertTrue(any("degraded" in reason for reason in result["verdict"]["reasons"]))
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua", "end\n", "end\n-- changed\n")
        result = self.check()
        self.assertEqual(self.premise(result, "COLOUR")["status"], premises.NEEDS_REVIEW)
        self.assertNotIn("diff", result["watched"][0])

    def test_t10_interrupted_accept_recovers_to_a_consistent_store(self):
        steps = ["copied", "manifest-new", "between-renames", "renamed", "committed", "verified"]
        for step in steps:
            with self.subTest(step=step):
                self.tearDown()
                self.setUp()
                self.adopt()
                old_digest = store.read_json(self.paths.verified)["exportDigest"]
                self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua", "end\n", "end\n-- new build\n")
                self.check()

                def fault(at, stop=step):
                    if at == stop:
                        raise Crash(at)

                with self.assertRaises(Crash):
                    patch_check.accept(self.paths, reviewed=True, build_reader=known_build,
                                       fault=fault, out=quiet)
                kind, lines = patch_check.status(self.paths, build_reader=known_build)
                committed = steps.index(step) >= steps.index("committed")
                self.assertEqual(kind, "RecoveryPending")
                if step == "committed":
                    self.assertTrue(any("accept --resume" in line for line in lines))
                    patch_check.accept(self.paths, resume=True, build_reader=known_build, out=quiet)
                store.recover(self.paths.store, self.paths.verified)
                manifest = store.read_json(self.paths.store / store.MANIFEST)
                verified = store.read_json(self.paths.verified)
                hashes, _ = views.hash_export(self.paths.store / store.EXPORT)
                self.assertEqual(manifest["record"]["exportDigest"], verified["exportDigest"])
                self.assertEqual(views.export_digest(hashes), verified["exportDigest"])
                self.assertEqual(verified["exportDigest"] != old_digest, committed)
                for leftover in (store.EXPORT_NEW, store.EXPORT_OLD, store.MANIFEST_NEW):
                    self.assertFalse((self.paths.store / leftover).exists(), leftover)

    def test_t11_invalid_register_names_every_fault(self):
        self.paths.register.write_text(
            '[[premise]]\nid = "A"\nstatement = "s"\nsource = "s"\nconsequence = "c"\n'
            'check = { kind = "Watch", files = ["../outside.lua"] }\n'
            '[[premise]]\nid = "A"\nstatement = "s"\nsource = "s"\nconsequence = "c"\n'
            'check = { kind = "Pattern", file = "x.lua", regex = "(unclosed", expect = "Present" }\n',
            encoding="utf-8")
        with self.assertRaises(premises.RegisterInvalid) as raised:
            premises.load_register(self.paths.register)
        faults = " | ".join(raised.exception.faults)
        self.assertIn("bad path", faults)
        self.assertIn("duplicate id", faults)
        self.assertIn("bad regex", faults)

    def test_t12_stale_export_is_refused(self):
        self.adopt()
        newest = views.newest_mtime(self.export)
        os.utime(self.binary, (newest + 60, newest + 60))
        kind, _ = patch_check.status(self.paths, build_reader=known_build)
        self.assertEqual(kind, "ExportStale")
        with self.assertRaises(patch_check.Refused) as raised:
            self.check()
        self.assertEqual(raised.exception.kind, "ExportStale")

    def test_t13_unreadable_build_compares_by_file_time(self):
        record = patch_check.adopt(self.paths, build_reader=unreadable_build, out=quiet)
        self.assertIsNone(record["client"]["build"])
        kind, lines = patch_check.status(self.paths, build_reader=unreadable_build)
        self.assertEqual(kind, "UpToDate")
        self.assertTrue(any(f"compared by {self.binary.name}'s time" in line for line in lines), lines)
        result = self.check(build_reader=unreadable_build)
        self.assertTrue(result["report"].endswith(f"unknown-{int(os.path.getmtime(self.binary))}.md"))
        later = os.path.getmtime(self.binary) - 10
        os.utime(self.binary, (later, later))
        kind, _ = patch_check.status(self.paths, build_reader=unreadable_build)
        self.assertEqual(kind, "CheckDue")

    def test_t14_export_changed_after_check_is_refused(self):
        self.adopt()
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua", "end\n", "end\n-- one\n")
        self.check()
        before = store.read_json(self.paths.store / store.MANIFEST)
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua", "-- one", "-- two")
        with self.assertRaises(patch_check.Refused) as raised:
            patch_check.accept(self.paths, reviewed=True, build_reader=known_build, out=quiet)
        self.assertEqual(raised.exception.kind, "ExportChangedSinceCheck")
        self.assertEqual(store.read_json(self.paths.store / store.MANIFEST), before)

    def test_review_needs_reviewed_and_fail_is_refused(self):
        self.adopt()
        self.edit("Blizzard_UnitFrame/Shared/CompactUnitFrame.lua", "end\n", "end\n-- reviewed\n")
        self.check()
        with self.assertRaises(patch_check.Refused) as raised:
            patch_check.accept(self.paths, build_reader=known_build, out=quiet)
        self.assertEqual(raised.exception.kind, "NotReviewed")
        record = patch_check.accept(self.paths, reviewed=True, build_reader=known_build, out=quiet)
        self.assertEqual(record["acceptedBy"], "AcceptedAfterReview")
        self.append("Blizzard_UIPanels/Bags.lua", "\nSetPreferredGamepadInteractTarget(nil)\n")
        self.check()
        with self.assertRaises(patch_check.Refused) as raised:
            patch_check.accept(self.paths, reviewed=True, build_reader=known_build, out=quiet)
        self.assertEqual(raised.exception.kind, "VerdictFail")

    def test_t16_flag_equals_holds_when_the_value_matches(self):
        self.adopt()
        result = self.check()
        outcome = self.premise(result, "ARGUMENTS-UNTAINTED")
        self.assertEqual(outcome["status"], premises.HOLDS, outcome["evidence"])
        self.assertEqual(result["verdict"]["kind"], "Pass", result["verdict"]["reasons"])

    def test_t17_flag_equals_breaks_on_a_new_value_then_on_removal(self):
        self.adopt()
        self.edit("Blizzard_APIDocumentationGenerated/UnitDocumentation.lua",
                  'SecretArguments = "AllowedWhenUntainted",', 'SecretArguments = "NotAllowed",')
        result = self.check()
        outcome = self.premise(result, "ARGUMENTS-UNTAINTED")
        self.assertEqual(outcome["status"], premises.BROKEN)
        self.assertIn('"NotAllowed"', outcome["evidence"])
        self.assertEqual(result["verdict"]["kind"], "Fail")
        self.edit("Blizzard_APIDocumentationGenerated/UnitDocumentation.lua",
                  'Name = "UnitThreatSituation",', 'Name = "UnitThreatSituationRenamed",')
        result = self.check()
        outcome = self.premise(result, "ARGUMENTS-UNTAINTED")
        self.assertEqual(outcome["status"], premises.BROKEN)
        self.assertIn("no longer documented", outcome["evidence"])

    def test_t17_flag_equals_needs_a_value(self):
        self.paths.register.write_text(
            '[[premise]]\nid = "A"\nstatement = "s"\nsource = "s"\nconsequence = "c"\n'
            'check = { kind = "FlagEquals", entry = "UnitThreatSituation", flag = "SecretArguments" }\n',
            encoding="utf-8")
        with self.assertRaises(premises.RegisterInvalid) as raised:
            premises.load_register(self.paths.register)
        self.assertIn("FlagEquals needs entry, flag and value", " | ".join(raised.exception.faults))

    def test_t25_the_binary_comes_from_client_binary(self):
        # Architecture/20261104-Patch02.md section 2.4: a key, not a literal, with Wow.exe
        # when an older config.local.toml predates the key.
        config = dict(paths.load_config())
        self.assertEqual(paths.client_binary(config), paths.CLIENT / config["client_binary"])
        config["client_binary"] = "WowT.exe"
        self.assertEqual(paths.client_binary(config), paths.CLIENT / "WowT.exe")
        del config["client_binary"]
        self.assertEqual(paths.client_binary(config).name, paths.DEFAULT_CLIENT_BINARY)
        self.assertEqual(patch_check.default_paths().binary, paths.client_binary(paths.load_config()))

    def test_t26_a_missing_binary_is_refused_not_raised(self):
        # Section 2.4 and audit finding 13: status answers ClientMissing, and the two
        # commands that identify the client, check and adopt, refuse it.
        self.binary.unlink()
        with self.assertRaises(patch_check.Refused) as raised:
            self.adopt()
        self.assertEqual(raised.exception.kind, "ClientMissing")
        self.assertIn("client_binary", raised.exception.message)
        self.binary.write_bytes(b"not a real client")
        self.age_binary()
        self.adopt()
        self.binary.unlink()
        kind, lines = patch_check.status(self.paths, build_reader=known_build)
        self.assertEqual(kind, "ClientMissing")
        self.assertTrue(any(str(self.binary) in line for line in lines), lines)
        with self.assertRaises(patch_check.Refused) as raised:
            self.check()
        self.assertEqual(raised.exception.kind, "ClientMissing")
        code = patch_check.main(["status", "--export", str(self.export), "--binary", str(self.binary),
                                 "--store", str(self.paths.store), "--verified", str(self.paths.verified),
                                 "--register", str(self.paths.register), "--reports", str(self.paths.reports)])
        self.assertEqual(code, 2)

    def test_t27_messages_and_the_report_name_the_configured_binary(self):
        name = self.binary.name
        self.assertEqual(name, paths.client_binary(paths.load_config()).name)
        self.adopt()
        newest = views.newest_mtime(self.export)
        os.utime(self.binary, (newest + 60, newest + 60))
        kind, lines = patch_check.status(self.paths, build_reader=known_build)
        self.assertEqual(kind, "ExportStale")
        self.assertTrue(any(line.startswith(f"{name} (") for line in lines), lines)
        with self.assertRaises(patch_check.Refused) as raised:
            self.check()
        self.assertTrue(raised.exception.message.startswith(f"{name} is newer"), raised.exception.message)
        self.age_binary()
        result = self.check()
        self.assertEqual(result["binaryName"], name)
        report = (self.paths.reports / result["report"]).read_text(encoding="utf-8")
        self.assertIn(f"`{name}` of", report)

    def test_classic_only_file_is_outside_the_load_set(self):
        loaded = load_set.resolve_load_set(self.export, self.paths.config)
        self.assertIn("Blizzard_UnitFrame/Mainline/UnitFrame.lua", loaded.files)
        self.assertNotIn("Blizzard_UnitFrame/Vanilla/UnitFrameClassic.lua", loaded.files)
        self.assertIn("Blizzard_UIPanels/Bags.xml", loaded.files)


@unittest.skipUnless(paths.docs_root(paths.EXPORT).is_dir(), "the current export is missing")
class RealExportTests(unittest.TestCase):
    def make_paths(self, temporary):
        tool_paths = patch_check.default_paths()
        tool_paths.store = temporary / "store"
        tool_paths.reports = temporary / "reports"
        tool_paths.verified = temporary / "verified.json"
        return tool_paths

    def test_t1_the_current_export_against_itself_passes(self):
        temporary = pathlib.Path(tempfile.mkdtemp(prefix="patchcheck-t1-"))
        try:
            tool_paths = self.make_paths(temporary)
            patch_check.adopt(tool_paths, out=quiet)
            result = patch_check.run_check(tool_paths, out=quiet)
            self.assertEqual(result["verdict"]["kind"], "Pass", result["verdict"]["reasons"])
            self.assertTrue(all(item["status"] == premises.HOLDS for item in result["premises"]))
        finally:
            shutil.rmtree(temporary, ignore_errors=True)

    @unittest.skipUnless(paths.docs_root(OLD_EXPORT).is_dir(), "the 09-26 export is missing")
    def test_t2_reproduces_gapbugs01_section_1_4(self):
        hashes, _ = views.hash_export(paths.EXPORT)
        if views.export_digest(hashes) != GAPBUGS01_EXPORT_DIGEST:
            self.skipTest("the current export is not the 10-02 UI source GAPBugs01 section 1.4 was "
                          "derived from; the last copy was replaced by 70291's accept on 2026-10-08")
        temporary = pathlib.Path(tempfile.mkdtemp(prefix="patchcheck-t2-"))
        try:
            tool_paths = self.make_paths(temporary)
            result = patch_check.run_check(tool_paths, baseline_export=OLD_EXPORT, out=quiet)
            self.assertEqual(result["verdict"]["kind"], "Review")
            self.assertEqual(result["exportModifiedCount"], 127)
            self.assertEqual(result["exportAdded"], ["Blizzard_AchievementUI/Camelot/Blizzard_AchievementUI.lua",
                                                     "Blizzard_ProjectConstants/Camelot/ProjectConstants.lua"])
            self.assertEqual(result["exportRemoved"], [])
            by_id = {item["id"]: item for item in result["premises"]}
            self.assertEqual(sorted(by_id["G1-PATH"]["changedFiles"]), [
                "Blizzard_GamepadActionBars/PageUnit.lua",
                "Blizzard_GamepadSharedUtility/InputBindingStack/BindingSetFactory.lua",
                "Blizzard_GamepadSmartNavigation/SmartNavigation.lua"])
            self.assertEqual(by_id["PLATE-COLOUR"]["status"], premises.NEEDS_REVIEW)
            self.assertEqual(by_id["FORBIDDEN-DIALOG"]["status"], premises.NEEDS_REVIEW)
            self.assertEqual(by_id["PLAYER-FRAME"]["status"], premises.NEEDS_REVIEW)
            others = set(by_id) - {"G1-PATH", "PLATE-COLOUR", "FORBIDDEN-DIALOG", "PLAYER-FRAME"}
            self.assertTrue(all(by_id[name]["status"] == premises.HOLDS for name in others))
            changes = {item["file"]: (item["added"], item["removed"]) for item in result["watched"]}
            self.assertEqual(changes["Blizzard_GamepadSmartNavigation/SmartNavigation.lua"], (80, 5))
            self.assertEqual(changes["Blizzard_GamepadSharedUtility/InputBindingStack/BindingSetFactory.lua"], (0, 10))
            self.assertEqual(changes["Blizzard_GamepadActionBars/PageUnit.lua"], (4, 2))
            self.assertFalse([item for item in result["surface"] if item["change"] == "Gone"])
            self.assertIn("UnitUsesAmmo", result["docsAdded"])
            for name in ("UnitIsUnit", "UnitInRaid", "UnitThreatSituation", "UnitDetailedThreatSituation"):
                self.assertNotIn(name, result["docsFlagsChanged"])
        finally:
            shutil.rmtree(temporary, ignore_errors=True)

    def test_t18_the_phase11_premises_hold_on_the_current_export(self):
        register = premises.load_register(patch_check.default_paths().register)
        # The count guards against a premise being dropped, so it is exact and has
        # to be bumped by whichever phase adds one. It had rotted: Phases 13, 14 and
        # 15 took the register from 29 to 36 without touching this line, so T18 was
        # failing before Phase 16 added premises 37-47 (Phase 16 section 12.2). Patch 02
        # retired five ring premises and added one: 86 - 5 + 1 (Patch 02 section 2.3).
        # Phase 21 added thirteen, premises 87-99 (Phase 21 section 12). Phase 22 added
        # thirteen more, premises 100-112 (Phase 22 section 10). Patch 03 added eight,
        # premises 113-120 (Patch 03 section 10). Architecture/PROJECT.md added one on
        # 2026-11-28, DUMP-FORCES-INSECURE, for its /dump secrecy probe; T1 checks it holds.
        # Phase 23 step A added eleven, premises 122-132, and step B six, 133-138 (Phase 23
        # section 10; the spike made two conditional ones unnecessary, section 3.6).
        # Patch 04 retired seven settings-page premises with the pages and added two,
        # 139-140: 134 - 7 + 2 (Patch 04 section 7). Its revision 2 added four, 141-144, so
        # that each check verifies its whole statement (Patch 04 section 7, audit finding 2).
        # Phase 25 added eleven, premises 145-155 (Phase 25 section 9). Phase 26 added two,
        # premises 156 and 157 (Phase 26 section 7). Phase 27 added nineteen, premises 158-176
        # (Phase 27 section 10). Phase 28 added six, premises 177-182 (Phase 28 section 10). Phase 29
        # added twenty-three, premises 183-205 (Phase 29 section 10). Phase 30 added twenty, premises
        # 206-225 (Phase 30 section 10). Patch 07 retired 225 and added two, 226 and 227: 214 - 1 + 2
        # (Patch 07 section 10). Phase 31 added five, premises 228-232 (Phase 31 section 11). Phase 32 added
        # nineteen, premises 233-251 (Phase 32 section 10). Phase 33 added fourteen, premises 252-265 (Phase 33
        # section 12). Patch 09 added five, premises 266-270 (Patch 09 section 9).
        self.assertEqual(len(register), 258)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("BAR-VALUE-TAKES-HIDDEN", "BAR-RANGE-TAKES-HIDDEN", "TEXT-TAKES-HIDDEN",
                           "FORMATTED-TEXT-TAKES-HIDDEN", "THREAT-PERCENT-READABLE",
                           "PLATE-LOOKUP-READABLE", "PLATE-UNIT-TOKEN"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t19_the_settings_premises_hold_on_the_current_export(self):
        # Architecture/20261205-Patch04.md section 7: the settings pages are gone, and these
        # record why they stay out: the restricted call, then M1's three carrier premises and
        # M2's two (revision 2). FlagEquals on a boolean flag is still covered, by
        # OPEN-SETTINGS-RESTRICTED and DISCORD-OAUTH-RESTRICTED.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("OPEN-SETTINGS-RESTRICTED", "DISCORD-OAUTH-RESTRICTED", "SETTINGS-ROW-HANDLES-CARRY",
                           "SETTINGS-ROW-RELEASE-UNREGISTERS", "HANDLE-CONTAINER-UNREGISTER-REPLACES",
                           "SETTINGS-SEARCH-READS-PARENT-LINK", "SCROLLBOX-PROVIDER-SWAP-READS-PREVIOUS"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t20_the_phase16_macro_premises_hold_on_the_current_export(self):
        # Architecture/20261011-Phase16.md section 12.2. These are the register's
        # first FlagEquals checks on an EVENT entry rather than a function, which
        # Phase 12 section 11 deferred to whichever phase built Part B.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("SLOT-CHANGED-SYNCHRONOUS", "PAGEUNIT-REPICKS-ON-SLOT-CHANGE",
                           "MACROS-SYNCHRONOUS", "MACRO-WINDOW-LISTENS-WHILE-SHOWN",
                           "MACRO-WINDOW-SAVES-ON-HIDE", "CASTSEQUENCE-TAKES-ITEMS",
                           "CASTSEQUENCE-RESETS-AFTER-COMBAT", "TOOLTIP-UPDATE-UNIQUE",
                           "BANDAGE-SUBCLASS", "USE-PARSES-TARGET", "PAGEUNIT-NAMED-GLOBAL",
                           "MACRO-WINDOW-NAMED-GLOBAL", "FOODDRINK-SUBCLASS",
                           "RESTORE-WORDS-ARE-GLOBALS", "RANGE-CHECK-SYNCHRONOUS",
                           "ACTION-BUTTONS-RANGE-LISTEN", "RUNMACROTEXT-RESTRICTED",
                           "CLICK-REFUSES-OUR-FRAMES", "ACTIVEBAR-WRITE-IS-CONDITIONAL"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t20_event_flag_checks_tell_a_carried_flag_from_a_missing_one(self):
        # The event-entry FlagEquals above would pass vacuously if a missing flag
        # read as a match, so the three outcomes are exercised on one real entry.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        carried = by_id["SLOT-CHANGED-SYNCHRONOUS"]
        self.assertEqual(premises.evaluate_premise(carried, current, None).status, premises.HOLDS)

        wrong_value = dataclasses.replace(
            carried, check=dict(carried.check, value="false"))
        self.assertNotEqual(
            premises.evaluate_premise(wrong_value, current, None).status, premises.HOLDS)

        absent_flag = dataclasses.replace(
            carried, check=dict(carried.check, flag="UniqueEvent"))
        self.assertNotEqual(
            premises.evaluate_premise(absent_flag, current, None).status, premises.HOLDS)

    def test_t21_the_phase17_quest_premises_hold_on_the_current_export(self):
        # Architecture/20261011-Phase17.md section 10.2. Premise 59 is the register's
        # first FlagEquals on SecretWhenUnitIdentityRestricted.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("TOOLTIP-POSTCALL-ISOLATES", "TOOLTIP-POSTCALL-BEFORE-SHOW",
                           "TOOLTIP-SETUNIT-ROUTED", "UNITGUID-IDENTITY-RESTRICTED",
                           "QUEST-LOG-UPDATE-UNIQUE", "QUEST-ACCEPTED-SYNCHRONOUS",
                           "LOG-INDEX-GIVES-QUESTID", "DIFFICULTY-COLOUR-IS-RAW"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t22_the_phase18_premises_hold_on_the_current_export(self):
        # Architecture/20261011-Phase18.md section 11.2. SOFTTARGET-TOOLTIP-IS-GAMEPADS
        # is the register's first premise recording a REJECTION rather than something
        # the addon relies on: section 4 declined to put the tooltip on the nameplate
        # partly because Blizzard's Gamepad module sets those CVars to 0 itself, and a
        # rejection nobody re-checks becomes folklore. Its breaking is good news.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("GUILD-LABEL-FONT-TEMPLATE", "FONTSTRING-GETFONT-NILABLE",
                           "FONTSTRING-SETFONT-SHAPE", "SOFTTARGET-TOOLTIP-IS-GAMEPADS"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t23_the_phase19_premises_hold_on_the_current_export(self):
        # Architecture/20261016-Phase19.md section 11.2. Four of these seven were
        # written with the addon directory missing from their file path -- audit
        # finding 13 -- which would have come back Broken for "file not found"
        # rather than for a moved premise, so the paths are what this test really
        # pins. Patch 02 (section 2.3) retired the five that served only the rare/elite
        # ring, once build 70790 turned Blizzard's own rarity icon back on; the two left
        # serve the threat panel and the quest markers.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("UNITCLASSIFICATION-READABLE", "QUEST-OBJECTIVES-CARRY-FINISHED"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")

    def test_t24_the_phase20_premises_hold_on_the_current_export(self):
        # Architecture/20261021-Phase20.md section 12. SPELL-COST-ENTRY-FIELDS is the one
        # audit finding 18 caught with its folder missing from the path, and the three
        # FlagAbsent checks pin their entry names: a misspelt one reads Broken as "no
        # longer documented", which is indistinguishable from a removed API.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("SPELL-COST-NIL-IS-FREE", "SPELL-COST-ENTRY-FIELDS", "GETMONEY-READABLE",
                           "MERCHANT-INTERACTION-READABLE", "PLATE-NAME-JUSTIFY-FROM-OPTIONS",
                           "PLATE-NAME-CENTRED-IN-CAMELOT", "PLATE-NAME-ANCHOR-STYLE",
                           "PLATE-FRIENDLY-TEST", "UNIT-IS-FRIEND-READABLE",
                           "OFFSCREEN-OPTION-PRESENT", "CLEANUP-BAGS-IS-SORTBAGS"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
        self.assertIn("MERCHANT-FRAME", by_id)

    def test_t28_the_patch02_premise_holds_and_the_ring_premises_are_gone(self):
        # Architecture/20261104-Patch02.md section 2.3. FlagAbsent pins the entry name
        # too: a misspelt one would read Broken as "no longer documented".
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        outcome = premises.evaluate_premise(by_id["SOURCE-LOCATION-NOT-SECRET"], current, None)
        self.assertEqual(outcome.status, premises.HOLDS, outcome.evidence)
        for retired in ("LEVEL-BADGE-FRAME", "LEVEL-BADGE-ANCHORED-TO-BAR", "LEVEL-INDICATOR-WIDTH",
                        "RARITY-ICON-OFF-IN-CAMELOT", "BOSS-PORTRAIT-ATLASES"):
            self.assertNotIn(retired, by_id)

    def test_t29_the_phase21_premises_hold_on_the_current_export(self):
        # Architecture/20261112-Phase21.md section 12. Two were corrected by the audit:
        # NO-SHARD-POWER-IN-CAMELOT names a LOADED file (a .toc never is, and Pattern
        # reads Unknown outside the load set), and PLAY-SOUND-UNRESTRICTED names
        # C_Sound.PlaySound, the only name the docs index it under. The FlagAbsent
        # checks pin their entry names, so a misspelt one reads Broken here.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("AURA-SECRECY-NOT-MAP", "UNIT-USES-AMMO-READABLE",
                           "AMMO-SLOT-FOLLOWS-USES-AMMO", "ITEM-COUNT-READABLE",
                           "WEAPON-ENCHANT-READABLE", "WEAPON-ENCHANT-MILLISECONDS",
                           "WEAPON-SLOT-INVENTORY-SLOTS", "INVSLOT-AMMO-ZERO",
                           "NO-SHARD-POWER-IN-CAMELOT", "RARE-CLASSIFICATION-ATLASES",
                           "UNIT-IS-TAP-DENIED-READABLE", "RAID-WARNING-SOUND",
                           "PLAY-SOUND-UNRESTRICTED"):
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
        self.assertIn(by_id["NO-SHARD-POWER-IN-CAMELOT"].check["file"], current.load_set.files)

    def test_t30_the_phase22_premises_hold_on_the_current_export(self):
        # Architecture/20261122-Phase22.md section 10. Every Pattern premise names a file in
        # the load set, so none can read Unknown (Phase 21 audit finding 11), and the
        # FlagAbsent and FlagEquals checks pin their entry names, so a misspelt one reads
        # Broken here rather than passing silently.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase22 = ("PLATE-NAME-COLOUR-UNTOUCHED-BY-PLATE", "CUF-NAME-COLOUR-NEVER-READ",
                   "CUF-UPDATENAME-WRITES-COLOUR", "PLATE-NAME-COLOURED-LEGACY-ONLY",
                   "PLATE-CLASS-COLOUR-NAME-FIELD", "PLATE-FACTION-LISTENS-FOR-PLAYER",
                   "UNIT-CAN-ATTACK-PVP-READABLE", "UNIT-IS-PLAYER-PVP-READABLE",
                   "NAME-COLOUR-WRITE-UNRESTRICTED", "CAMELOT-NO-DISTANCE-SETTING",
                   "CONSOLE-FORCES-INSECURE", "DEV-CONSOLE-FORCES-INSECURE",
                   "SETCVAR-REFUSES-SECURE")
        for premise_id in phase22:
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if by_id[premise_id].check["kind"] == "Pattern":
                self.assertIn(by_id[premise_id].check["file"], current.load_set.files)

    def test_t31_the_patch03_premises_hold_on_the_current_export(self):
        # Architecture/20261122-Patch03.md section 10. As T30: both Pattern premises name
        # a file in the load set, and the FlagAbsent checks pin their entry names, so a
        # misspelt one reads Broken here. 116 and 117 pin the two Blizzard facts that keep
        # the role box off the pad; 118-120 pin Auto's tank test as readable in a fight.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        patch03 = ("UNIT-FACTION-GROUP-PVP-READABLE", "UNIT-FACTION-GROUP-IDENTITY-READABLE",
                   "UNIT-AFFECTING-COMBAT-READABLE", "PAD-NAV-PANEL-DESCENDANTS-ONLY",
                   "PAD-MOUSE-FOCUS-MANAGED-ONLY", "TANK-AURA-TEST-READS-IN-COMBAT",
                   "TANK-AURA-TEST-ANSWERS-IN-COMBAT", "TANK-AURA-TEST-UNRESTRICTED")
        for premise_id in patch03:
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if by_id[premise_id].check["kind"] == "Pattern":
                self.assertIn(by_id[premise_id].check["file"], current.load_set.files)

    def test_t32_the_phase23_step_a_premises_hold_on_the_current_export(self):
        # Architecture/20261205-Phase23.md section 10. As T31: every Pattern premise names a
        # file in the load set, and the FlagEquals check pins its event name. 122-124 pin the
        # item tooltip's data, 125-127 the recipe index's trigger and undocumented guards,
        # 128-132 the struct fields and enum members it reads (audit finding 12).
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase23 = ("ITEM-INFO-RETURN-ORDER", "TOOLTIP-ITEM-DATA-FIELDS", "TOOLTIP-BAGITEM-ROUTED",
                   "TRADE-SKILL-LIST-UPDATE-UNIQUE", "TRADE-SKILL-SOURCE-GUARDS-PRESENT",
                   "TRADE-SKILL-READY-PRESENT", "PROFESSION-INFO-FIELDS", "RECIPE-INFO-FIELDS",
                   "RECIPE-SCHEMATIC-FIELDS", "CRAFTING-REAGENT-BASIC", "ITEM-BIND-NAMES")
        for premise_id in phase23:
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if by_id[premise_id].check["kind"] == "Pattern":
                self.assertIn(by_id[premise_id].check["file"], current.load_set.files)

    def test_t33_the_phase23_step_b_premises_hold_on_the_current_export(self):
        # Architecture/20261205-Phase23.md section 10. As T32: 133-134 pin how the auction
        # house opens and closes, 135-136 that the request is unrestricted and Blizzard never
        # makes it, 137 the row's return order, 138 the open-house read's interaction type.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        step_b = ("AH-SHOW-OPENS-BAGS", "AH-HIDE-CLOSES-INLINE", "REPLICATE-ITEMS-UNRESTRICTED",
                  "REPLICATE-ITEMS-NO-BLIZZARD-CALLER", "REPLICATE-ROW-RETURN-ORDER",
                  "AUCTIONEER-INTERACTION-TYPE")
        for premise_id in step_b:
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if by_id[premise_id].check["kind"] == "Pattern":
                self.assertIn(by_id[premise_id].check["file"], current.load_set.files)

    def test_t34_the_phase25_premises_hold_on_the_current_export(self):
        # Architecture/20261206-Phase25.md section 9. As T33: 145-149 and 153-154 pin how the
        # craft panel finds the selected recipe, 150-152 why it requests no item data, and 155
        # where it stands. Each Pattern must match exactly once: a second match would let the
        # one the design read go away unnoticed.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase25 = ("PROFESSIONS-FRAME-SHOW-HIDE", "PROFESSIONS-RECIPE-SELECTED",
                   "PROFESSIONS-PROFESSION-SELECTED", "SCHEMATIC-FORM-RECIPE-INFO",
                   "PROFESSIONS-CRAFTING-PATH", "ITEM-NAME-BY-ID-OPEN", "ITEM-DATA-LOAD-SYNCHRONOUS",
                   "ITEM-INFO-RECEIVED-SYNCHRONOUS", "PROFESSIONS-SCHEMATIC-PATH",
                   "PROFESSIONS-BOOK-HIDES-CRAFTING", "PROFESSIONS-SIDE-TABS")
        for premise_id in phase25:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t35_the_phase26_premises_hold_on_the_current_export(self):
        # Architecture/20261206-Phase26.md section 7. As T34, for the gold window's two.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("AUCTION-HOUSE-FRAME-GLOBAL", "UNIT-NAME-SURNAME"):
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            self.assertIn(check["file"], current.load_set.files)
            text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
            self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t36_the_phase27_premises_hold_on_the_current_export(self):
        # Architecture/20261210-Phase27.md section 10. As T34: what keeps Blizzard's tracker empty
        # for the quest list (158-161, 175, 176) and the reads the list relies on. Each Pattern must
        # match exactly once, in a file that loads; the Callers check finds the six watch adders.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase27 = ("TRACKER-HIDES-WHEN-EMPTY", "QUEST-WATCH-ADDERS", "AUTO-WATCH-TRACKER-NEEDS-CVAR",
                   "AUTO-WATCH-MAP-NEEDS-CVAR", "QUEST-TEXT-BY-INDEX", "COMPLETION-TEXT-BY-INDEX",
                   "PROGRESS-BAR-PERCENT", "QUEST-TITLE-PREFIX-CAMELOT", "QUEST-DIFFICULTY-COLOUR-SOURCE",
                   "DIFFICULTY-COLOUR-IS-QUEST-COLOURS", "CAMELOT-NO-TRACKER-TIMER", "COLLAPSED-HEADERS-HIDE-QUESTS",
                   "INSTANCE-ID-EIGHTH", "QUEST-INFO-FIELDS", "QUEST-TAG-NAME", "OBJECTIVE-COUNTS",
                   "STANDARD-FONT-FRIZ", "DPAD-UP-NEEDS-SHOWN-TRACKER", "HEADER-UNTRACK-ALL")
        self.assertEqual(len(phase27), 19)
        for premise_id in phase27:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t37_the_phase28_premises_hold_on_the_current_export(self):
        # Architecture/20261225-Phase28.md section 10. As T34: how the game shares a quest, when it
        # hides the replies, who else raises a system message, and a unit with no name yet. Each
        # Pattern must match exactly once, in a file that loads.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase28 = ("QUEST-PUSH-BY-INDEX", "QUEST-SHARE-GATE", "SYSTEM-TEXT-LOCKDOWN",
                   "CHAT-LOCKDOWN-COVERS-DUNGEONS", "SYSTEM-MESSAGE-SOLE-RAISER", "UNIT-NAME-PLACEHOLDER")
        self.assertEqual(len(phase28), 6)
        for premise_id in phase28:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t38_the_phase29_premises_hold_on_the_current_export(self):
        # Architecture/20261225-Phase29.md section 10. As T34: when a profession's list is the last
        # one's, an area's name, how the mailbox's Open All stops on the pad, what a click on the game's
        # own action button runs, and how trinkets, their places and their timers read. Each Pattern
        # must match exactly once, in a file that loads.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase29 = ("TRADE-SKILL-LIST-YIELDS", "AREA-INFO-NAME", "MAIL-PAD-HIDES-OPEN-ALL",
                   "MAIL-PAD-OPEN-ALL-BINDING", "MAIL-OPEN-ALL-ON-UPDATE", "MAIL-OPEN-ALL-HIDE-STOPS",
                   "MAIL-OPEN-ALL-SKIPS", "PAD-STYLE-CALLBACKS", "INSECURE-ACTION-BUTTON",
                   "ACTION-BUTTON-RUNS-MACROTEXT", "ACTION-BUTTON-KEY-UP", "EQUIPMENT-CHANGED-SYNCHRONOUS",
                   "EQUIP-SLOT-COMMAND", "BAGS-LISTEN-FOR-LOCKS", "ITEM-LOCATION-PACKING",
                   "SLOT-ITEMS-BY-LOCATION", "INVENTORY-COOLDOWN-RETURNS", "TRINKETS-LOCKED-IN-COMBAT",
                   "CONTAINER-ITEM-FIELDS", "PAD-STYLE-EVENT", "MAIL-HIDE-CLOSES", "SLOT-INFO-RETURN-ORDER",
                   "ITEM-SPELL-RETURN-ORDER")
        self.assertEqual(len(phase29), 23)
        for premise_id in phase29:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t39_the_phase30_premises_hold_on_the_current_export(self):
        # Architecture/20261226-Phase30.md section 10. As T34: how a flight is picked and its map read,
        # what the pad's sticks and the game's camera options are, and why the game's own Follow Camera is
        # not switched. Each Pattern must match exactly once, in a file that loads. Its twentieth is retired
        # (T40).
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase30 = ("TAXI-PICK-CALLERS", "EARLY-LANDING-CALLERS", "TAXI-MAP-OPENS-ON-EVENT",
                   "TAXI-FRAME-READS-ON-SHOW", "TAXI-ROUTE-WALK", "TAXI-NODE-FIELDS", "PAD-STICK-READ",
                   "PAD-CENTRE-CAMERA-BINDING", "PAD-FOLLOW-CAMERA-CVAR", "PAD-CAMERA-SPEED-CVAR",
                   "CVAR-UPDATE-SYNCHRONOUS", "SETTINGS-HEAR-EVERY-CVAR", "CALLBACK-TRIGGER-WRITES-COUNT",
                   "RELOAD-PAYLOAD", "COUNTDOWN-TIME-FONT", "CAMERA-YAW-SPEED-CVAR",
                   "INPUT-STYLE-GAMEPAD", "PAD-LEFT-STICK-PRESS", "PAD-MAPPED-STATE-FIELDS")
        self.assertEqual(len(phase30), 19)
        for premise_id in phase30:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t40_the_patch07_premises_hold_and_the_flip_camera_premise_is_gone(self):
        # Architecture/20261226-Patch07.md section 10. As T34: how the player's place is answered, and what
        # the flight map does with a point of the kind DISTANT. Nothing of ours calls FlipCameraYaw any more.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("UNIT-POSITION-ORDER", "TAXI-ROUTE-OVER-DISTANT"):
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            self.assertIn(check["file"], current.load_set.files)
            text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
            self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)
        self.assertNotIn("FLIP-CAMERA-CALLERS", by_id)

    def test_t41_the_phase31_premises_hold_on_the_current_export(self):
        # Architecture/20261230-Phase31.md section 11. As T34: what a pixel is in UI units, how the game
        # draws its bags, which our windows follow, and a border at its parent's level.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("SCREEN-PIXEL-UNIT", "BAG-BACKGROUND-COLOUR", "BAG-BORDER-LAYOUT", "BAG-BORDER-ART",
                           "BORDER-SHARES-LEVEL"):
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            self.assertIn(check["file"], current.load_set.files)
            text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
            self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t42_the_phase32_premises_hold_on_the_current_export(self):
        # Architecture/20270101-Phase32.md section 10. As T34: how a frame is lit by a health nobody may read,
        # what the client says of spells, casts, a mob that flees and the damage taken, and the structures,
        # enumerations and orders of answers that the check's own index does not hold.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase32 = ("ALPHA-TAKES-HIDDEN", "HEALTH-PERCENT-TAKES-CURVE", "CURVE-LINEAR-TYPE",
                   "COOLDOWN-ACTIVE-NEVER-SECRET", "USABLE-SAYS-SHORT-OF-POWER", "MONSTER-EMOTE-PAYLOAD",
                   "CAST-SENT-PAYLOAD", "METER-DAMAGE-TAKEN", "LOW-HEALTH-FLASH", "SCALED-FRAME-CENTRE",
                   "SPELLBOOK-LINE-FIELDS", "SPELLBOOK-ITEM-FIELDS", "SPELLBOOK-KINDS", "SPELL-INFO-NAME",
                   "UNIT-CLASS-ORDER", "CREATURE-TYPE-ORDER", "IN-INSTANCE-ORDER", "METER-CURRENT-SESSION",
                   "METER-SOURCE-TOTAL")
        self.assertEqual(len(phase32), 19)
        for premise_id in phase32:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t43_the_phase33_premises_hold_on_the_current_export(self):
        # Architecture/20270101-Phase33.md section 12. As T42: the words and the order of what the client says of a mob,
        # an item's cooldown and its tooltip's lines, a texture lit by a hidden number, and how EXECUTE's background
        # pulses.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        phase33 = ("UNIT-POWER-TYPE-ORDER", "LEVEL-HIDDEN-NOT-POSITIVE", "ITEM-COOLDOWN-INFO", "TOOLTIP-LINE-FIELDS",
                   "TOOLTIP-INFO-ITEM-ARGUMENTS", "ANIMATION-GROUP-BOUNCES", "RUN-WORD-FONT",
                   "REGION-ALPHA-TAKES-HIDDEN", "TOOLTIP-DATA-LINES", "COLOUR-OBJECT-FIELDS",
                   "CLASSIFICATION-ELITE-WORLDBOSS", "CLASSIFICATION-MINUS", "ALPHA-ANIMATION", "MOUSE-FOCI-LIST")
        self.assertEqual(len(phase33), 14)
        for premise_id in phase33:
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            if check["kind"] == "Pattern":
                self.assertIn(check["file"], current.load_set.files)
                text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
                self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t44_the_patch09_premises_hold_on_the_current_export(self):
        # Architecture/20270101-Patch09.md section 9. As T43: the damage done, in the log; a button that acts as the mouse
        # goes down, and the word for the one that is held; a pixel in the units of a place; and where a scaled box's sides
        # are.
        register = premises.load_register(patch_check.default_paths().register)
        current = views.build_view(paths.EXPORT, paths.load_config(), premises.call_names(register))
        by_id = {premise.id: premise for premise in register}
        for premise_id in ("METER-DAMAGE-DONE", "CLICK-ON-PRESS", "MOUSE-BUTTON-HELD", "PIXEL-BY-LAYOUT-SCALE",
                           "SCALED-FRAME-SIDES"):
            check = by_id[premise_id].check
            outcome = premises.evaluate_premise(by_id[premise_id], current, None)
            self.assertEqual(outcome.status, premises.HOLDS, f"{premise_id}: {outcome.evidence}")
            self.assertIn(check["file"], current.load_set.files)
            text = (paths.addons_root(current.root) / check["file"]).read_text(encoding="utf-8", errors="replace")
            self.assertEqual(len(re.findall(check["regex"], text, re.MULTILINE)), 1, premise_id)

    def test_t15_every_file_in_running_stacks_is_in_the_load_set(self):
        loaded = {name.lower() for name in load_set.resolve_load_set(paths.EXPORT).files}
        account = paths.CLIENT / "WTF" / "Account"
        sources = list(account.rglob("!BugGrabber.lua*")) + \
            list((paths.REPO / "BlizzardBugLogs").glob("*.log"))
        pattern = re.compile(r"Interface/AddOns/(Blizzard_[A-Za-z0-9_]+/[A-Za-z0-9_/]+[.](?:lua|xml))")
        seen = set()
        for source in sources:
            text = source.read_text(encoding="utf-8", errors="replace").replace("\\", "/")
            seen.update(match.group(1) for match in pattern.finditer(text))
        if not seen:
            self.skipTest("no stacks on disk")
        self.assertEqual(sorted(name for name in seen if name.lower() not in loaded), [])


if __name__ == "__main__":
    started = time.time()
    unittest.main(verbosity=2, exit=False)
    print(f"took {time.time() - started:.1f}s")
