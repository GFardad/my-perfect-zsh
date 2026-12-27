#!/usr/bin/env python3
"""The installer must never turn terminal input problems into destructive defaults."""

from __future__ import annotations

import os
import pty
import select
import subprocess
import sys
import tempfile
import time

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
INSTALLER = os.path.join(ROOT, "scripts", "installer")
TIMEOUT = 30.0


def home_snapshot(home: str) -> list[str]:
    """List every entry created under the sandbox HOME, marking links and dirs."""
    entries: list[str] = []
    for dirpath, dirnames, filenames in os.walk(home):
        for name in sorted(dirnames + filenames):
            path = os.path.join(dirpath, name)
            rel = os.path.relpath(path, home)
            if os.path.islink(path):
                entries.append(f"{rel} -> {os.readlink(path)}")
            elif os.path.isdir(path):
                entries.append(f"{rel}/")
            else:
                entries.append(rel)
    return sorted(entries)


def run(
    args: list[str], responses: list[tuple[str, bytes]] | None = None
) -> tuple[int, str, list[str]]:
    """Run the installer with tty stdin/stdout and return (exit, output, files).

    ``responses`` pairs an output marker with the input line to send once that
    marker appears, so a test answers each prompt only when the installer is
    actually waiting for it. ``files`` is a snapshot of the sandbox HOME taken
    before it is removed.
    """
    pending = list(responses or [])
    with tempfile.TemporaryDirectory() as home:
        with open(os.path.join(home, ".zshrc"), "w", encoding="utf-8") as handle:
            handle.write("# existing configuration\n")
        env = os.environ.copy()
        env.update(
            HOME=home,
            XDG_CONFIG_HOME=os.path.join(home, ".config"),
            XDG_STATE_HOME=os.path.join(home, ".state"),
            XDG_DATA_HOME=os.path.join(home, ".local", "share"),
            TERM="dumb",
        )
        env.pop("MPZ_XDG_HOME", None)

        master, slave = pty.openpty()
        process = subprocess.Popen(
            [INSTALLER, *args],
            stdin=slave,
            stdout=slave,
            stderr=slave,
            env=env,
            cwd=home,
        )
        os.close(slave)

        chunks: list[bytes] = []
        deadline = time.monotonic() + TIMEOUT
        timed_out = False
        try:
            while True:
                remaining = deadline - time.monotonic()
                if remaining <= 0:
                    timed_out = True
                    process.kill()
                    break
                ready, _, _ = select.select([master], [], [], min(remaining, 0.5))
                if ready:
                    try:
                        chunk = os.read(master, 65536)
                    except OSError:
                        break
                    if not chunk:
                        break
                    chunks.append(chunk)
                    text = b"".join(chunks).decode("utf-8", "replace")
                    while pending and pending[0][0] in text:
                        _, payload = pending.pop(0)
                        os.write(master, payload)
                elif process.poll() is not None:
                    break
        finally:
            os.close(master)

        code = process.wait()
        files = home_snapshot(home)
    output = b"".join(chunks).decode("utf-8", "replace")
    return (124 if timed_out else code), output, files


def check_yes() -> list[str]:
    """--yes must never read the migration or wizard prompt from a terminal."""
    code, output, _files = run(["--yes", "--dry-run"])
    failures: list[str] = []
    if code != 0:
        failures.append(f"exit status {code}")
    if "How should the installer handle" in output:
        failures.append("migration prompt")
    if "configure machine-local settings now" in output:
        failures.append("wizard prompt")
    if "dry run: no files will change" not in output:
        failures.append("dry-run marker missing")
    if failures:
        print("not ok - installer --yes on a tty: " + "; ".join(failures))
        print(output)
    else:
        print("ok - installer --yes does not prompt on a tty")
    return failures


def check_migration_menu() -> list[str]:
    """An invalid choice warns and re-prompts instead of falling back to replace."""
    code, output, _files = run(
        ["--dry-run", "--no-system-deps", "--no-vendor"],
        [
            ("choice [1-4] (default 1):", b"x\n"),
            ("unrecognized choice", b"4\n"),
            ("proceed? [y/N]", b"y\n"),
            ("configure machine-local settings now", b"n\n"),
        ],
    )
    failures: list[str] = []
    if code != 0:
        failures.append(f"exit status {code}")
    if "unrecognized choice 'x'" not in output:
        failures.append("invalid choice warning missing")
    if output.count("choice [1-4] (default 1):") < 2:
        failures.append("invalid choice did not re-prompt")
    if "migration = keep" not in output:
        failures.append("migration=keep missing")
    if "migrate aliases/bindkeys/exports/options" not in output:
        failures.append("migration menu wording missing exports/options")
    if "migration = replace" in output:
        failures.append("fell through to migration=replace")
    if "defaulting to replace" in output:
        failures.append("old replace fallback warning")
    if failures:
        print("not ok - installer migration menu on a tty: " + "; ".join(failures))
        print(output)
    else:
        print("ok - invalid migration choice warns and re-prompts")
    return failures


def check_dry_run_wizard() -> list[str]:
    """--dry-run must not offer the wizard or write any managed files."""
    code, output, files = run(
        ["--dry-run", "--no-system-deps", "--no-vendor"],
        [
            ("choice [1-4] (default 1):", b"1\n"),
            ("proceed? [y/N]", b"y\n"),
            ("configure machine-local settings now", b"y\n"),
        ],
    )
    failures: list[str] = []
    if code != 0:
        failures.append(f"exit status {code}")
    if "dry run: no files will change" not in output:
        failures.append("dry-run marker missing")
    if "configure machine-local settings now" in output:
        failures.append("wizard prompted during --dry-run")
    if files != [".zshrc"]:
        failures.append("dry run wrote files: " + ", ".join(files))
    if failures:
        print("not ok - installer --dry-run on a tty: " + "; ".join(failures))
        print(output)
    else:
        print("ok - installer --dry-run skips the wizard and writes no files")
    return failures


def main() -> int:
    failed = bool(check_yes())
    failed = bool(check_migration_menu()) or failed
    failed = bool(check_dry_run_wizard()) or failed
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
