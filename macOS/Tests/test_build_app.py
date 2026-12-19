import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile
import unittest


BUILD_APP = Path(__file__).resolve().parents[1] / "build-app.sh"

FAKE_TOOL = r'''#!/usr/bin/env python3
import json
import os
from pathlib import Path
import shutil
import signal
import sys
import time

tool = Path(sys.argv[0]).name
args = sys.argv[1:]
log_path = os.environ.get("FAKE_LOG")
if log_path:
    with open(log_path, "a", encoding="utf-8") as log:
        log.write(json.dumps({"tool": tool, "args": args}) + "\n")

failure = os.environ.get("FAKE_FAIL", "")
if failure:
    fail_tool, _, fail_arg = failure.partition(":")
    if fail_tool == tool and (not fail_arg or any(fail_arg in arg for arg in args)):
        print(f"fake {tool} failure", file=sys.stderr)
        sys.exit(int(os.environ.get("FAKE_FAIL_CODE", "70")))

if tool == "swift":
    if "--show-bin-path" in args:
        print(os.environ["FAKE_PRODUCTS"])
elif tool == "plutil":
    if args[:1] == ["-extract"]:
        print(os.environ["FAKE_ICON"])
    elif args[:1] != ["-lint"]:
        sys.exit(80)
elif tool == "install":
    source, destination = Path(args[-2]), Path(args[-1])
    mode = 0o644
    if "-m" in args:
        mode = int(args[args.index("-m") + 1], 8)
    if not source.is_file() or not destination.parent.is_dir():
        print(f"fake install cannot copy {source} to {destination}", file=sys.stderr)
        sys.exit(73)
    shutil.copyfile(source, destination)
    destination.chmod(mode)
elif tool == "ditto":
    source, destination = Path(args[-2]), Path(args[-1])
    if not source.is_dir() or destination.exists():
        print(f"fake ditto cannot copy {source} to {destination}", file=sys.stderr)
        sys.exit(75)
    shutil.copytree(source, destination)
elif tool == "codesign":
    winner = os.environ.get("FAKE_OCCUPY_AT_FINAL_VERIFY")
    if winner and "--verify" in args and Path(args[-1]).name == "Craft SigmaTab.app":
        target = Path(winner)
        (target / "Contents/Resources").mkdir(parents=True, exist_ok=True)
        (target / "Contents/Resources/winner.txt").write_text("winner", encoding="utf-8")
else:
    sys.exit(90)

interrupt = os.environ.get("FAKE_SIGNAL_ON", "")
if interrupt:
    interrupt_tool, _, signal_name = interrupt.partition(":")
    if interrupt_tool == tool:
        os.kill(os.getppid(), getattr(signal, signal_name))
        time.sleep(0.05)
'''


@unittest.skipUnless(sys.platform == "darwin", "requires macOS renamex_np")
class BuildAppTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.root = Path(temporary.name).resolve()

        self.repo = self.root / "repo"
        self.macos = self.repo / "macOS"
        self.macos.mkdir(parents=True)
        self.script = self.macos / "build-app.sh"
        shutil.copyfile(BUILD_APP, self.script)
        self.script.chmod(0o755)
        (self.macos / "Info.plist").write_text("plist-marker", encoding="utf-8")
        resources = self.macos / "Resources"
        resources.mkdir()
        (resources / "TestIcon.icns").write_text("icon-marker", encoding="utf-8")
        (self.repo / "LICENSE").write_text("license-marker", encoding="utf-8")
        zf_license = self.macos / ".build/checkouts/ZIPFoundation/LICENSE"
        zf_license.parent.mkdir(parents=True)
        zf_license.write_text("zf-license-marker", encoding="utf-8")

        self.products = self.root / "products"
        self.products.mkdir()
        (self.products / "CraftSigmaTab").write_text("main-binary-marker", encoding="utf-8")
        (self.products / "CraftSigmaTabMCP").write_text("mcp-binary-marker", encoding="utf-8")
        bundle = self.products / "ZIPFoundation_ZIPFoundation.bundle/Contents/Resources"
        bundle.mkdir(parents=True)
        (bundle / "bundle.txt").write_text("bundle-marker", encoding="utf-8")

        self.fake_bin = self.root / "bin"
        self.fake_bin.mkdir()
        for name in ("swift", "plutil", "install", "ditto", "codesign"):
            tool = self.fake_bin / name
            tool.write_text(FAKE_TOOL, encoding="utf-8")
            tool.chmod(0o755)
        (self.fake_bin / "python3").symlink_to(sys.executable)

        for name in ("mkdir", "mktemp", "dirname", "rm", "touch"):
            (self.fake_bin / name).symlink_to(shutil.which(name))

        self.home = self.root / "home"
        self.home.mkdir()
        self.log = self.root / "calls.jsonl"

    def run_script(self, *args, env=None):
        if self.log.exists():
            self.log.unlink()
        child_env = {
            "PATH": str(self.fake_bin),
            "HOME": str(self.home),
            "PYTHONDONTWRITEBYTECODE": "1",
            "FAKE_LOG": str(self.log),
            "FAKE_PRODUCTS": str(self.products),
            "FAKE_ICON": "TestIcon.icns",
        }
        if env:
            child_env.update(env)
        return subprocess.run(
            ["/bin/bash", str(self.script), *[str(arg) for arg in args]],
            cwd=self.repo,
            env=child_env,
            text=True,
            capture_output=True,
            timeout=15,
        )

    def calls(self):
        if not self.log.exists():
            return []
        return [
            json.loads(line)
            for line in self.log.read_text(encoding="utf-8").splitlines()
            if line
        ]

    def assert_no_staging(self):
        self.assertEqual(list(self.root.rglob(".craft-sigmatab-build.*")), [])

    def assert_package(self, app):
        self.assertTrue(app.is_dir())
        self.assertFalse(app.is_symlink())
        expected = {
            "Contents/MacOS/CraftSigmaTab": "main-binary-marker",
            "Contents/MacOS/CraftSigmaTabMCP": "mcp-binary-marker",
            "Contents/Info.plist": "plist-marker",
            "Contents/Resources/TestIcon.icns": "icon-marker",
            "Contents/Resources/LICENSE.txt": "license-marker",
            "Contents/Resources/ZIPFoundation-LICENSE.txt": "zf-license-marker",
            "Contents/Resources/ZIPFoundation_ZIPFoundation.bundle/Contents/Resources/bundle.txt": "bundle-marker",
        }
        actual = {
            path.relative_to(app).as_posix(): path.read_text(encoding="utf-8")
            for path in app.rglob("*")
            if path.is_file()
        }
        self.assertEqual(actual, expected)
        self.assertFalse(any(path.is_symlink() for path in app.rglob("*")))

    def assert_uses_staging(self, calls, output_dir):
        prefix = str(output_dir.resolve() / ".craft-sigmatab-build.")
        affected = [
            call for call in calls
            if call["tool"] in {"install", "ditto", "codesign"}
        ]
        self.assertEqual(len(affected), 11)
        for call in affected:
            self.assertTrue(call["args"][-1].startswith(prefix), call)

    def test_default_output_success_preserves_foreign_files(self):
        out = self.repo / "dist/macOS"
        notes = out / "notes"
        notes.mkdir(parents=True)
        (out / "keep.txt").write_text("keep", encoding="utf-8")
        (notes / "note.txt").write_text("note", encoding="utf-8")

        result = self.run_script()

        self.assertEqual(result.returncode, 0, result.stderr)
        app = out.resolve() / "Craft SigmaTab.app"
        self.assertEqual(Path(result.stdout.strip()), app)
        self.assert_package(app)
        self.assertEqual((out / "keep.txt").read_text(encoding="utf-8"), "keep")
        self.assertEqual((notes / "note.txt").read_text(encoding="utf-8"), "note")
        self.assertEqual(
            {path.name for path in out.iterdir()},
            {"Craft SigmaTab.app", "keep.txt", "notes"},
        )
        calls = self.calls()
        counts = {
            name: sum(call["tool"] == name for call in calls)
            for name in ("swift", "plutil", "install", "ditto", "codesign")
        }
        self.assertEqual(
            counts,
            {"swift": 2, "plutil": 2, "install": 6, "ditto": 1, "codesign": 4},
        )
        self.assert_uses_staging(calls, out)
        self.assert_no_staging()

    def test_output_dir_option_preserves_foreign_files(self):
        out = self.root / "custom-output"
        out.mkdir()
        (out / "foreign.txt").write_text("foreign", encoding="utf-8")

        result = self.run_script("--output-dir", out)

        self.assertEqual(result.returncode, 0, result.stderr)
        app = out.resolve() / "Craft SigmaTab.app"
        self.assertEqual(Path(result.stdout.strip()), app)
        self.assert_package(app)
        self.assertEqual((out / "foreign.txt").read_text(encoding="utf-8"), "foreign")
        self.assertEqual(
            {path.name for path in out.iterdir()},
            {"Craft SigmaTab.app", "foreign.txt"},
        )
        self.assert_uses_staging(self.calls(), out)
        self.assert_no_staging()

    def test_refuses_existing_bundle_and_symlinks_before_swift(self):
        outside = self.root / "outside"
        outside.mkdir()
        (outside / "keep.txt").write_text("outside", encoding="utf-8")

        for kind, target in (
            ("directory", None),
            ("symlink", outside),
            ("dangling", self.root / "missing"),
        ):
            with self.subTest(kind=kind):
                out = self.root / f"occupied-{kind}"
                out.mkdir()
                (out / "keep.txt").write_text("keep", encoding="utf-8")
                app = out / "Craft SigmaTab.app"
                if kind == "directory":
                    app.mkdir()
                    (app / "marker.txt").write_text("existing", encoding="utf-8")
                else:
                    os.symlink(target, app)

                result = self.run_script("--output-dir", out)

                self.assertEqual(result.returncode, 1)
                self.assertIn("Refusing to replace existing bundle or symlink", result.stderr)
                self.assertEqual((out / "keep.txt").read_text(encoding="utf-8"), "keep")
                if kind == "directory":
                    self.assertEqual((app / "marker.txt").read_text(encoding="utf-8"), "existing")
                else:
                    self.assertTrue(app.is_symlink())
                    self.assertEqual(os.readlink(app), str(target))
                self.assertEqual(
                    {path.name for path in out.iterdir()},
                    {"Craft SigmaTab.app", "keep.txt"},
                )
                self.assertEqual(self.calls(), [])
                self.assertFalse(self.log.exists())
                self.assert_no_staging()

        self.assertEqual((outside / "keep.txt").read_text(encoding="utf-8"), "outside")

    def test_failures_propagate_status_and_clean_staging(self):
        out = self.root / "failed-output"
        out.mkdir()
        (out / "keep.txt").write_text("keep", encoding="utf-8")

        for tool, code in (("install", 73), ("codesign", 76)):
            with self.subTest(tool=tool):
                result = self.run_script(
                    "--output-dir", out,
                    env={"FAKE_FAIL": tool, "FAKE_FAIL_CODE": str(code)},
                )

                self.assertEqual(result.returncode, code)
                self.assertIn(f"fake {tool} failure", result.stderr)
                self.assertFalse((out / "Craft SigmaTab.app").exists())
                self.assertFalse((out / "Craft SigmaTab.app").is_symlink())
                self.assertEqual((out / "keep.txt").read_text(encoding="utf-8"), "keep")
                self.assertEqual({path.name for path in out.iterdir()}, {"keep.txt"})
                self.assertTrue(any(call["tool"] == tool for call in self.calls()))
                self.assert_no_staging()

    def test_interruption_returns_143_and_cleans_staging(self):
        out = self.root / "interrupted-output"
        out.mkdir()
        (out / "keep.txt").write_text("keep", encoding="utf-8")

        result = self.run_script(
            "--output-dir", out,
            env={"FAKE_SIGNAL_ON": "install:SIGTERM"},
        )

        self.assertEqual(result.returncode, 143)
        self.assertFalse((out / "Craft SigmaTab.app").exists())
        self.assertEqual((out / "keep.txt").read_text(encoding="utf-8"), "keep")
        self.assertEqual({path.name for path in out.iterdir()}, {"keep.txt"})
        self.assert_no_staging()

    def test_conflict_at_end_of_signing_is_refused_without_overwrite(self):
        out = self.root / "conflict-output"
        out.mkdir()
        (out / "keep.txt").write_text("keep", encoding="utf-8")
        winner = out / "Craft SigmaTab.app"

        result = self.run_script(
            "--output-dir", out,
            env={"FAKE_OCCUPY_AT_FINAL_VERIFY": str(winner)},
        )

        self.assertEqual(result.returncode, 1)
        self.assertIn("Refusing to replace existing bundle or symlink", result.stderr)
        self.assertEqual(
            (winner / "Contents/Resources/winner.txt").read_text(encoding="utf-8"),
            "winner",
        )
        self.assertFalse((winner / "Craft SigmaTab.app").exists())
        self.assertFalse((winner / "Contents/MacOS/CraftSigmaTab").exists())
        self.assertEqual(
            [
                path.relative_to(winner).as_posix()
                for path in winner.rglob("*")
                if path.is_file()
            ],
            ["Contents/Resources/winner.txt"],
        )
        self.assertEqual((out / "keep.txt").read_text(encoding="utf-8"), "keep")
        self.assertEqual(
            {path.name for path in out.iterdir()},
            {"Craft SigmaTab.app", "keep.txt"},
        )
        calls = self.calls()
        self.assertEqual(len(calls), 15)
        self.assertEqual(calls[-1]["tool"], "codesign")
        self.assertIn("--verify", calls[-1]["args"])
        self.assertEqual(Path(calls[-1]["args"][-1]).name, "Craft SigmaTab.app")
        self.assert_no_staging()


if __name__ == "__main__":
    unittest.main()
