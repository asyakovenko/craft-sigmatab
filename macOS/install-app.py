#!/usr/bin/env python3
"""Replace an existing Craft SigmaTab bundle and verify it before committing."""

import ctypes
import fcntl
import os
from pathlib import Path
import plistlib
import shutil
import signal
import subprocess
import sys
import tempfile

BUNDLE_ID = "app.craft.sigmatab"
EXECUTABLE = Path("Contents/MacOS/CraftSigmaTab")
RENAME_SWAP = 0x00000002


def check_bundle(bundle):
    if bundle.is_symlink():
        raise ValueError(f"Expected a bundle directory, not a symlink: {bundle}")
    with (bundle / "Contents/Info.plist").open("rb") as file:
        info = plistlib.load(file)
    if info["CFBundleIdentifier"] != BUNDLE_ID:
        raise ValueError(f"Unexpected bundle identifier: {bundle}")
    subprocess.run(["codesign", "--verify", "--deep", "--strict", bundle], check=True)
    return info["CraftSigmaTabReleaseVersion"], info["CFBundleVersion"]


def exchange(first, second):
    rename = ctypes.CDLL(None, use_errno=True).renamex_np
    rename.argtypes = (ctypes.c_char_p, ctypes.c_char_p, ctypes.c_uint)
    rename.restype = ctypes.c_int
    if rename(os.fsencode(first), os.fsencode(second), RENAME_SWAP):
        error = ctypes.get_errno()
        raise OSError(error, os.strerror(error))


def app_running(target):
    processes = subprocess.check_output(["ps", "-axo", "comm="], text=True)
    executable = str(target / EXECUTABLE)
    return any(line.strip() in (executable, executable + "MCP") for line in processes.splitlines())


def install(candidate, target, verifier):
    target = target.parent.resolve(strict=True) / target.name
    parent = os.open(target.parent, os.O_RDONLY)
    try:
        # The directory lock spans the exchange, so it stays valid when bundle inodes move.
        fcntl.flock(parent, fcntl.LOCK_EX | fcntl.LOCK_NB)
        if app_running(target):
            raise ValueError(f"Close Craft SigmaTab and CraftSigmaTabMCP before updating: {target}")
        if candidate.resolve(strict=True) == target:
            raise ValueError("The candidate and installed bundle must be different paths.")
        check_bundle(target)
        expected = check_bundle(candidate)
        install_verified(candidate, target, expected, verifier)
    finally:
        os.close(parent)


def install_verified(candidate, target, expected, verifier):
    previous_inode = target.stat().st_ino
    staging = Path(tempfile.mkdtemp(prefix=".craft-sigmatab-previous.", dir=target.parent))
    backup = staging / target.name
    committed = False
    try:
        subprocess.run(["ditto", candidate, backup], check=True)
        if check_bundle(backup) != expected:
            raise ValueError("The staged bundle version differs from the candidate.")
        if app_running(target):
            raise ValueError(f"Close Craft SigmaTab and CraftSigmaTabMCP before updating: {target}")
        print(f"Rollback bundle after exchange: {backup}", flush=True)
        exchange(target, backup)
        subprocess.run([*verifier, str(target)], check=True)
        if app_running(target):
            raise ValueError("The verification process must close Craft SigmaTab and CraftSigmaTabMCP before returning.")
        if check_bundle(target) != expected:
            raise ValueError("The installed bundle version differs from the candidate.")
        committed = True
    finally:
        if not committed and backup.exists() and backup.stat().st_ino == previous_inode:
            try:
                if app_running(target):
                    raise ValueError("Close Craft SigmaTab and CraftSigmaTabMCP before restoring the bundle.")
                exchange(target, backup)
            except (OSError, ValueError, subprocess.SubprocessError):
                print(f"Previous bundle retained at {backup}", file=sys.stderr, flush=True)
                raise
        shutil.rmtree(staging)
    print(f"Installed and verified Craft SigmaTab {expected[0]} (build {expected[1]}).")


def interrupt(_signum, _frame):
    raise KeyboardInterrupt


def main(args):
    if len(args) < 3:
        print(f"Usage: {sys.argv[0]} CANDIDATE.app INSTALLED.app VERIFY [ARG ...]", file=sys.stderr)
        return 2
    signal.signal(signal.SIGTERM, interrupt)
    try:
        install(Path(args[0]), Path(args[1]), args[2:])
    except subprocess.CalledProcessError as error:
        print(error, file=sys.stderr)
        return error.returncode if error.returncode > 0 else 128 - error.returncode
    except (OSError, ValueError, KeyError) as error:
        print(error, file=sys.stderr)
        return 1
    except KeyboardInterrupt:
        return 130
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))
