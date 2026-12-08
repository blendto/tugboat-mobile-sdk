"""Tests for detect-changes.py: python3 -m unittest tool/ci/test_detect_changes.py"""

import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
_spec = importlib.util.spec_from_file_location("detect_changes", ROOT / "tool/ci/detect-changes.py")
dc = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(dc)

FILTERS = dc.parse_filters((ROOT / ".github/file-filters.yml").read_text())


def run(*files, run_all=False):
    return dc.detect(FILTERS, list(files), run_all)


def on(out):
    return sorted(k for k in dc.AREAS if out[k] == "true")


class DetectChangesTest(unittest.TestCase):
    def test_flutter_only(self):
        out = run("sdks/flutter/packages/tugboat/lib/src/tugboat.dart")
        self.assertEqual(on(out), ["flutter"])
        self.assertEqual(out["all"], "false")
        self.assertEqual(out["device_platforms"], "android,ios")

    def test_android_only(self):
        out = run("platforms/android/capture-runtime/src/main/java/A.kt")
        self.assertEqual(on(out), ["android"])
        self.assertEqual(out["device_platforms"], "android")

    def test_ios_files(self):
        for path in ("platforms/apple/Sources/X.swift", "Package.swift", "Tugboat.podspec"):
            out = run(path)
            self.assertEqual(on(out), ["ios"], path)
            self.assertEqual(out["device_platforms"], "ios")

    def test_rn_only(self):
        out = run("sdks/react-native/src/index.ts")
        self.assertEqual(on(out), ["rn"])
        self.assertEqual(out["device_platforms"], "")

    def test_core_runs_every_platform(self):
        out = run("core/session-engine/src/engine.cpp")
        self.assertEqual(on(out), ["android", "core", "flutter", "ios", "rn"])
        self.assertEqual(out["all"], "false")
        self.assertEqual(out["device_platforms"], "android,ios")

    def test_conformance_runs_every_platform(self):
        out = run("conformance/url_path_vectors.json")
        self.assertEqual(on(out), ["android", "conformance", "flutter", "ios", "rn"])

    def test_ci_change_runs_everything(self):
        for path in (".github/workflows/ci.yml", ".github/file-filters.yml", "tool/ci/format.sh"):
            out = run(path)
            self.assertEqual(out["all"], "true", path)
            self.assertEqual(on(out), sorted(dc.AREAS))

    def test_ios_ci_wiring_runs_ios_only(self):
        for path in (
            ".github/workflows/apple-host.yml",
            ".github/workflows/publish-apple-swiftpm.yml",
            "tool/ci/build-ios-mirror.sh",
        ):
            out = run(path)
            self.assertEqual(on(out), ["ios"], path)
            self.assertEqual(out["all"], "false", path)
            self.assertEqual(out["e2e_platforms"], "ios", path)

    def test_flutter_ios_vendor_script_runs_flutter_and_ios(self):
        out = run("tool/ci/vendor-flutter-ios.sh")
        self.assertEqual(on(out), ["flutter", "ios"])
        self.assertEqual(out["all"], "false")

    def test_ci_selection_files_still_run_everything(self):
        for path in (".github/workflows/ci.yml", ".github/file-filters.yml", "tool/ci/detect-changes.py"):
            self.assertEqual(run(path)["all"], "true", path)

    def test_ios_wiring_with_another_ci_file_runs_everything(self):
        out = run("tool/ci/build-ios-mirror.sh", "tool/ci/run-rn-e2e.sh")
        self.assertEqual(out["all"], "true")

    def test_unmatched_path_runs_everything(self):
        out = run("docs/README.md", "tool/release/cut.sh")
        self.assertEqual(out["all"], "true")
        self.assertEqual(on(out), sorted(dc.AREAS))

    def test_docs_run_nothing(self):
        out = run("docs/decisions/0009.md", "README.md", "AGENTS.md", "skills/x/SKILL.md")
        self.assertEqual(on(out), [])
        self.assertEqual(out["all"], "false")
        self.assertEqual(out["device_platforms"], "")

    def test_package_readme_still_runs_its_sdk(self):
        out = run("sdks/flutter/packages/tugboat/README.md")
        self.assertEqual(on(out), ["flutter"])

    def test_e2e_sdk_change_runs_that_sdk_on_both_platforms(self):
        out = run("sdks/react-native/src/index.ts")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("android,ios", "rn"))
        out = run("sdks/flutter/packages/tugboat/lib/a.dart")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("android,ios", "flutter"))

    def test_e2e_platform_change_runs_every_sdk_there(self):
        out = run("platforms/android/tugboat-android/src/A.kt")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("android", "flutter,rn"))
        out = run("platforms/apple/Sources/X.swift")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("ios", "flutter,rn"))

    def test_e2e_everything_and_nothing(self):
        out = run("core/session-engine/a.cpp")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("android,ios", "flutter,rn"))
        out = run("docs/README.md")
        self.assertEqual((out["e2e_platforms"], out["e2e_sdks"]), ("", ""))

    def test_collector_runs_both_sdks(self):
        out = run("tool/dev/capture-collector/capture_collector.py")
        self.assertEqual(on(out), ["flutter", "rn"])

    def test_all_flag_and_empty_list(self):
        self.assertEqual(run(run_all=True)["all"], "true")
        self.assertEqual(dc.detect(FILTERS, [], False)["all"], "true")
        self.assertEqual(dc.detect(FILTERS, None, False)["all"], "true")

    def test_glob(self):
        self.assertTrue(dc.glob_to_regex("*.podspec").match("Tugboat.podspec"))
        self.assertFalse(dc.glob_to_regex("*.podspec").match("sdks/react-native/TugboatReactNative.podspec"))
        self.assertTrue(dc.glob_to_regex("**/*.md").match("README.md"))
        self.assertTrue(dc.glob_to_regex("**/*.md").match("a/b/c.md"))
        self.assertFalse(dc.glob_to_regex("core/**").match("corex/a"))

    def test_parser_rejects_unknown_area(self):
        with self.assertRaises(ValueError):
            dc.parse_filters("web:\n  - 'web/**'\n")


if __name__ == "__main__":
    unittest.main()
