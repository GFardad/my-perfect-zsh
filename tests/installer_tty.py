#!/usr/bin/env python3
"""--yes must never read the migration or wizard prompt from a terminal."""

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


def run() -> tuple[int, str]:
    """Run the installer with tty stdin/stdout and return (exit, output)."""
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
            [INSTALLER, "--yes", "--dry-run"],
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
                elif process.poll() is not None:
                    break
        finally:
            os.close(master)

        code = process.wait()
    output = b"".join(chunks).decode("utf-8", "replace")
    return (124 if timed_out else code), output


def main() -> int:
    code, output = run()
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
        return 1
    print("ok - installer --yes does not prompt on a tty")
    return 0


if __name__ == "__main__":
    sys.exit(main())
