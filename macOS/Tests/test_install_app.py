import contextlib
import importlib.util
import io
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest
from unittest import mock


INSTALL_APP = Path(__file__).resolve().parents[1] / "install-app.py"
_spec = importlib.util.spec_from_file_location("sigma_install_app", INSTALL_APP)
install_app = importlib.util.module_from_spec(_spec)
_spec.loader.exec_module(install_app)


def swap_paths(first, second):
    first, second = Path(first), Path(second)
    temporary = first.parent / (".swap-" + first.name)
    os.rename(first, temporary)
    os.rename(second, first)
    os.rename(temporary, second)


class FakeSubprocess:
    def __init__(self, ditto_source=None, verifier_error=None):
        self.ditto_source = ditto_source
        self.verifier_error = verifier_error
        self.calls = []

    def run(self, command, check=False, **kwargs):
        command = [str(part) for part in command]
        self.calls.append(command)
        program = command[0]
        if program == "codesign":
            return subprocess.CompletedProcess(command, 0)
        if program == "ditto":
            source = Path(self.ditto_source) if self.ditto_source is not None else Path(command[1])
            shutil.copytree(source, Path(command[2]))
            return subprocess.CompletedProcess(command, 0)
        if program != "verify":
            raise AssertionError(f"Unexpected command: {program}")
        if self.verifier_error is not None:
            raise self.verifier_error
        return subprocess.CompletedProcess(command, 0)

    def check_output(self, *args, **kwargs):
        raise AssertionError("app_running must be patched")

    def __getattr__(self, name):
        return getattr(subprocess, name)


class FakeExchange:
    def __init__(self, fail_on=(), interrupt_after=None):
        self.calls = 0
        self.fail_on = set(fail_on)
        self.interrupt_after = interrupt_after

    def __call__(self, first, second):
        self.calls += 1
        if self.calls in self.fail_on:
            raise OSError("simulated exchange failure")
        swap_paths(first, second)
        if self.calls == self.interrupt_after:
            raise KeyboardInterrupt


class RunningState:
    def __init__(self, responses=()):
        self.responses = list(responses)
        self.calls = []

    def __call__(self, target):
        self.calls.append(target)
        return self.responses.pop(0) if self.responses else False


class InstallAppTests(unittest.TestCase):
    def setUp(self):
        self._temp = tempfile.TemporaryDirectory()
        self.addCleanup(self._temp.cleanup)
        self.root = Path(self._temp.name).resolve()
        self.candidate = self.make_bundle("Candidate.app", "candidate", "0.4.0-alpha.1", "17")
        self.target = self.make_bundle("Installed.app", "old", "0.3.0-alpha.14", "16")

    def make_bundle(self, name, marker, release, build, bundle_id=None, parent=None):
        bundle = (parent or self.root) / name
        contents = bundle / "Contents"
        (contents / "MacOS").mkdir(parents=True)
        (contents / "Resources").mkdir()
        (contents / "MacOS" / "CraftSigmaTab").write_text(marker, encoding="utf-8")
        (contents / "Resources" / "marker.txt").write_text(marker, encoding="utf-8")
        info = {
            "CFBundleIdentifier": install_app.BUNDLE_ID if bundle_id is None else bundle_id,
            "CraftSigmaTabReleaseVersion": release,
            "CFBundleVersion": build,
        }
        with (contents / "Info.plist").open("wb") as file:
            plistlib.dump(info, file)
        return bundle

    def marker(self, bundle):
        return (bundle / "Contents/Resources/marker.txt").read_text(encoding="utf-8")

    def staging_dirs(self):
        return list(self.root.glob(".craft-sigmatab-previous.*"))

    @contextlib.contextmanager
    def patched(self, fake_subprocess, exchange, running=None):
        with mock.patch.multiple(
            install_app,
            subprocess=fake_subprocess,
            exchange=exchange,
            app_running=running or RunningState(),
        ):
            yield

    def test_missing_target_leaves_no_staging_directory(self):
        missing = self.root / "Missing.app"
        with self.patched(FakeSubprocess(), FakeExchange()):
            with self.assertRaises(FileNotFoundError):
                install_app.install_verified(self.candidate, missing, ("test", "0"), ["verify"])
        self.assertEqual(self.staging_dirs(), [])

    def test_running_processes_match_only_this_bundle(self):
        executable = str(self.target / install_app.EXECUTABLE)
        for process, expected in (
            (executable, True),
            (executable + "MCP", True),
            (executable + "Other", False),
            (str(self.candidate / install_app.EXECUTABLE), False),
        ):
            with self.subTest(process=process), mock.patch.object(
                install_app.subprocess, "check_output", return_value=process + "\n"
            ):
                self.assertEqual(install_app.app_running(self.target), expected)

    def test_successful_replacement_and_cleanup(self):
        fake_subprocess = FakeSubprocess()
        exchange = FakeExchange()
        output = io.StringIO()
        with self.patched(fake_subprocess, exchange), contextlib.redirect_stdout(output):
            install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "candidate")
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertIn("Installed and verified Craft SigmaTab", output.getvalue())
        self.assertIn(["verify", str(self.target)], fake_subprocess.calls)
        self.assertEqual(exchange.calls, 1)
        self.assertEqual(self.staging_dirs(), [])

    def test_pre_exchange_failure_cleans_staging_without_exchange(self):
        fake_subprocess = FakeSubprocess(ditto_source=self.target)
        exchange = FakeExchange()
        output = io.StringIO()
        with self.patched(fake_subprocess, exchange), contextlib.redirect_stdout(output):
            with self.assertRaisesRegex(ValueError, "staged bundle version differs"):
                install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertEqual(exchange.calls, 0)
        self.assertEqual(self.staging_dirs(), [])
        self.assertFalse(any(call[0] == "verify" for call in fake_subprocess.calls))
        self.assertNotIn("Installed and verified", output.getvalue())

    def test_running_app_stops_before_exchange_and_cleans_staging(self):
        exchange = FakeExchange()
        running = RunningState([False, True])
        output = io.StringIO()
        with self.patched(FakeSubprocess(), exchange, running), contextlib.redirect_stdout(output):
            with self.assertRaisesRegex(ValueError, "Close Craft SigmaTab"):
                install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(len(running.calls), 2)
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(exchange.calls, 0)
        self.assertEqual(self.staging_dirs(), [])
        self.assertNotIn("Installed and verified", output.getvalue())

    def test_verifier_failure_rolls_back_and_cleans_staging(self):
        original_inode = self.target.stat().st_ino
        fake_subprocess = FakeSubprocess(
            verifier_error=subprocess.CalledProcessError(3, ["verify"])
        )
        exchange = FakeExchange()
        output = io.StringIO()
        with self.patched(fake_subprocess, exchange), contextlib.redirect_stdout(output):
            with self.assertRaises(subprocess.CalledProcessError):
                install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(self.target.stat().st_ino, original_inode)
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertIn(["verify", str(self.target)], fake_subprocess.calls)
        self.assertEqual(exchange.calls, 2)
        self.assertEqual(self.staging_dirs(), [])
        self.assertNotIn("Installed and verified", output.getvalue())

    def test_failed_rollback_retains_old_bundle(self):
        original_inode = self.target.stat().st_ino
        fake_subprocess = FakeSubprocess(
            verifier_error=subprocess.CalledProcessError(3, ["verify"])
        )
        exchange = FakeExchange(fail_on={2})
        output, errors = io.StringIO(), io.StringIO()
        with self.patched(fake_subprocess, exchange), \
                contextlib.redirect_stdout(output), contextlib.redirect_stderr(errors):
            with self.assertRaisesRegex(OSError, "simulated exchange failure"):
                install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "candidate")
        staging = self.staging_dirs()
        self.assertEqual(len(staging), 1)
        backup = staging[0] / self.target.name
        self.assertEqual(self.marker(backup), "old")
        self.assertEqual(backup.stat().st_ino, original_inode)
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertEqual(exchange.calls, 2)
        self.assertIn("Previous bundle retained at", errors.getvalue())
        self.assertNotIn("Installed and verified", output.getvalue())

    def test_interrupt_after_exchange_rolls_back(self):
        original_inode = self.target.stat().st_ino
        exchange = FakeExchange(interrupt_after=1)
        output = io.StringIO()
        with self.patched(FakeSubprocess(), exchange), contextlib.redirect_stdout(output):
            with self.assertRaises(KeyboardInterrupt):
                install_app.install(self.candidate, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(self.target.stat().st_ino, original_inode)
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertEqual(exchange.calls, 2)
        self.assertEqual(self.staging_dirs(), [])
        self.assertNotIn("Installed and verified", output.getvalue())

    def test_rejects_wrong_bundle_id_and_symlinks(self):
        wrong = self.make_bundle(
            "WrongCandidate.app", "candidate", "0.4.0-alpha.1", "17",
            bundle_id="com.example.other",
        )
        exchange = FakeExchange()
        output = io.StringIO()
        with self.patched(FakeSubprocess(), exchange), contextlib.redirect_stdout(output):
            with self.assertRaisesRegex(ValueError, "Unexpected bundle identifier"):
                install_app.install(wrong, self.target, ["verify"])
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(exchange.calls, 0)
        self.assertEqual(self.staging_dirs(), [])
        self.assertNotIn("Installed and verified", output.getvalue())

        candidate_link = self.root / "CandidateLink.app"
        os.symlink(self.candidate, candidate_link)
        real_target = self.make_bundle("RealTarget.app", "old", "0.3.0-alpha.14", "16")
        target_link = self.root / "InstalledLink.app"
        os.symlink(real_target, target_link)
        for label, candidate, target in (
            ("candidate symlink", candidate_link, self.target),
            ("target symlink", self.candidate, target_link),
        ):
            exchange = FakeExchange()
            with self.subTest(label), self.patched(FakeSubprocess(), exchange), \
                    contextlib.redirect_stdout(io.StringIO()):
                with self.assertRaisesRegex(ValueError, "symlink"):
                    install_app.install(candidate, target, ["verify"])
                self.assertEqual(exchange.calls, 0)
        self.assertEqual(self.marker(self.target), "old")
        self.assertEqual(self.marker(real_target), "old")
        self.assertEqual(self.marker(self.candidate), "candidate")
        self.assertEqual(self.staging_dirs(), [])


if __name__ == "__main__":
    unittest.main()
