#!/usr/bin/env python3
"""PTY-backed smoke test for history capture and ZLE key interactions."""

from __future__ import annotations

import errno
import os
import pathlib
import pty
import select
import shutil
import signal
import subprocess
import sys
import tempfile
import time

ROOT = pathlib.Path(__file__).resolve().parent.parent
ZSH = shutil.which("zsh") or "/usr/bin/zsh"
ATUIN = shutil.which("atuin")
ATUIN_SESSION = "00000000-0000-4000-8000-000000000001"
# Startup is CPU-bound (compinit, Atuin, prompt) and this suite may run on a
# loaded builder. Keep the bound finite but generous; functional ZLE waits stay
# at the normal shorter timeout.
STARTUP_TIMEOUT = float(os.environ.get("MPZ_PTY_STARTUP_TIMEOUT", "30"))


class PtyFailure(RuntimeError):
    pass


def read_until(
    fd: int, output: bytearray, needle: bytes, timeout: float = 10.0
) -> None:
    deadline = time.monotonic() + timeout
    while needle not in output:
        remaining = deadline - time.monotonic()
        if remaining <= 0:
            raise PtyFailure(f"timed out waiting for {needle!r}")
        readable, _, _ = select.select([fd], [], [], remaining)
        if not readable:
            continue
        try:
            chunk = os.read(fd, 65536)
        except OSError as error:
            if error.errno == errno.EIO:
                break
            raise
        if not chunk:
            break
        output.extend(chunk)
    if needle not in output:
        raise PtyFailure(f"shell exited before emitting {needle!r}")


def drain(fd: int, output: bytearray, duration: float = 0.25) -> None:
    deadline = time.monotonic() + duration
    while time.monotonic() < deadline:
        readable, _, _ = select.select(
            [fd], [], [], max(0.0, deadline - time.monotonic())
        )
        if not readable:
            continue
        try:
            chunk = os.read(fd, 65536)
        except OSError as error:
            if error.errno == errno.EIO:
                return
            raise
        if not chunk:
            return
        output.extend(chunk)


def terminate(pid: int, grace: float = 2.0) -> None:
    """Interactive shells ignore SIGTERM, so escalate to SIGKILL."""
    try:
        os.kill(pid, signal.SIGTERM)
    except ProcessLookupError:
        return
    deadline = time.monotonic() + grace
    while time.monotonic() < deadline:
        try:
            waited_pid, _status = os.waitpid(pid, os.WNOHANG)
        except ChildProcessError:
            return
        if waited_pid == pid:
            return
        time.sleep(0.05)
    try:
        os.kill(pid, signal.SIGKILL)
    except ProcessLookupError:
        pass
    try:
        os.waitpid(pid, 0)
    except ChildProcessError:
        pass


def wait_for_file(path: pathlib.Path, needle: bytes, timeout: float = 5.0) -> bytes:
    deadline = time.monotonic() + timeout
    while time.monotonic() < deadline:
        if path.exists():
            content = path.read_bytes()
            if needle in content:
                return content
        time.sleep(0.02)
    current = path.read_bytes() if path.exists() else b""
    raise PtyFailure(
        f"timed out waiting for {needle!r} in {path}; current content: {current!r}"
    )


def main() -> int:
    if not os.access(ZSH, os.X_OK):
        raise PtyFailure(f"zsh is not executable: {ZSH}")

    with tempfile.TemporaryDirectory(prefix="mpz-pty-") as temp_name:
        temp = pathlib.Path(temp_name)
        home = temp / "home"
        zdot = temp / "zdot"
        config = temp / "config"
        cache = temp / "cache"
        state = temp / "state"
        data = temp / "data"
        atuin_home = temp / "atuin-home"
        for directory in (home, zdot, config, cache, state, data, atuin_home):
            directory.mkdir(parents=True)
        atuin_config = config / "atuin"
        atuin_config.mkdir()
        (atuin_config / "config.toml").write_text(
            (ROOT / "config" / "atuin" / "config.toml").read_text(encoding="utf-8")
        )
        (zdot / ".zshrc").symlink_to(ROOT / ".zshrc")
        (zdot / ".zshenv").symlink_to(ROOT / ".zshenv")

        shim_dir = temp / "shims"
        shim_dir.mkdir()
        network_log = temp / "network.log"
        for command_name in ("curl", "wget"):
            shim = shim_dir / command_name
            shim.write_text(
                "#!/bin/sh\n"
                f"printf '%s\\n' '{command_name}' >> '{network_log}'\n"
                "exit 127\n"
            )
            shim.chmod(0o755)

        capture_file = temp / "buffer.capture"
        marker_dir = temp / "markers"
        marker_dir.mkdir()
        probe_file = temp / "probe.zsh"
        probe_file.write_text(
            r"""
if (( $+functions[_atuin_search] )); then
  _atuin_search() {
    print -r -- atuin > "$PTY_MARKER_DIR/atuin"
  }
  print -r -- history=atuin > "$PTY_MARKER_DIR/capabilities"
elif (( $+functions[fzf-history-widget] )); then
  fzf-history-widget() {
    print -r -- history > "$PTY_MARKER_DIR/history"
  }
  print -r -- history=fzf > "$PTY_MARKER_DIR/capabilities"
else
  print -r -- history=unbound > "$PTY_MARKER_DIR/capabilities"
fi
if (( $+commands[fzf] && $+functions[fzf-file-widget] )); then
  fzf-file-widget() {
    print -r -- file > "$PTY_MARKER_DIR/file"
  }
  print -r -- file=fzf > "$PTY_MARKER_DIR/capabilities"
else
  print -r -- file=unbound >> "$PTY_MARKER_DIR/capabilities"
fi
if (( $+commands[fzf] && $+functions[fzf-cd-widget] )); then
  fzf-cd-widget() {
    print -r -- cd > "$PTY_MARKER_DIR/cd"
  }
  print -r -- cd=fzf > "$PTY_MARKER_DIR/capabilities"
else
  print -r -- cd=unbound >> "$PTY_MARKER_DIR/capabilities"
fi
if (( $+commands[fzf] && $+functions[fzf-tab-complete] )); then
  fzf-tab-complete() {
    print -r -- tab > "$PTY_MARKER_DIR/tab"
  }
  print -r -- tab=fzf > "$PTY_MARKER_DIR/capabilities"
else
  print -r -- tab=native > "$PTY_MARKER_DIR/capabilities"
fi
# Instrument the production Up/Down history widgets in place so PTY tests
# can prove Up stays independent from Ctrl-R's fuzzy-search owner and both
# arrows place CURSOR at the end of the recalled buffer.
zmodload zsh/parameter 2>/dev/null || true
zmodload zsh/zleparameter 2>/dev/null || true
_pty_precmd_marker() {
  print -r -- "${history[$((HISTCMD - 1))]-}" > "$PTY_MARKER_DIR/last_hist"
}
add-zsh-hook precmd _pty_precmd_marker
if [[ "${widgets[_mpz_up_line_or_history]:-}" == user:* ]]; then
  zle -N _pty_orig_up_line_or_history "${widgets[_mpz_up_line_or_history]#user:}"
  _pty_up_line_or_history() {
    local -i ret=0
    zle _pty_orig_up_line_or_history "$@" || ret=$?
    print -r -- "up|${CURSOR}|${#BUFFER}|${BUFFER}" >> "$PTY_MARKER_DIR/up"
    return $ret
  }
  zle -N _mpz_up_line_or_history _pty_up_line_or_history
fi
if [[ "${widgets[_mpz_down_line_or_history]:-}" == user:* ]]; then
  zle -N _pty_orig_down_line_or_history "${widgets[_mpz_down_line_or_history]#user:}"
  _pty_down_line_or_history() {
    local -i ret=0
    zle _pty_orig_down_line_or_history "$@" || ret=$?
    print -r -- "down|${CURSOR}|${#BUFFER}|${BUFFER}" >> "$PTY_MARKER_DIR/down"
    return $ret
  }
  zle -N _mpz_down_line_or_history _pty_down_line_or_history
fi
self-insert() {
  LBUFFER="${LBUFFER}${KEYS}"
  print -r -- "$BUFFER" > "$PTY_CAPTURE_FILE"
}
zle -N self-insert
_mpz_insert_tab_probe() {
  LBUFFER="${LBUFFER}"$'\t'
  print -r -- tab > "$PTY_MARKER_DIR/tab_probe"
}
zle -N _mpz_insert_tab_probe
# Bind the test-only literal-tab widget in every ZLE keymap. The production
# keymap is selected at ZLE startup, and a single `^X^T` binding is easy to miss
# when the runtime inserts into a keymap other than `emacs`.
for keymap in main emacs vicmd viins command; do
  bindkey -M "$keymap" '^X^T' _mpz_insert_tab_probe
done
print -r -- PTY_PROBE_READY
"""
        )

        environment = os.environ.copy()
        environment.update(
            {
                "HOME": str(home),
                "ZDOTDIR": str(zdot),
                "XDG_CONFIG_HOME": str(config),
                "XDG_CACHE_HOME": str(cache),
                "XDG_STATE_HOME": str(state),
                "XDG_DATA_HOME": str(data),
                "ATUIN_HOME": str(atuin_home),
                "PTY_CAPTURE_FILE": str(capture_file),
                "PTY_MARKER_DIR": str(marker_dir),
                "ATUIN_CONFIG_DIR": str(atuin_config),
                "ATUIN_SESSION": ATUIN_SESSION,
                "PATH": f"{shim_dir}:{environment['PATH']}",
                "PTY_NETWORK_LOG": str(network_log),
                "TERM": "xterm-256color",
            }
        )

        pid, fd = pty.fork()
        if pid == 0:
            os.chdir(ROOT)
            os.execve(ZSH, [ZSH, "-il"], environment)

        output = bytearray()
        try:
            os.write(fd, b'print -r -- PTY""_READY\r')
            read_until(fd, output, b"PTY_READY", timeout=STARTUP_TIMEOUT)
            drain(fd, output, 0.2)

            # Instrument ZLE before the privacy checks so the literal-tab probe
            # is registered when the leading-tab command is submitted.
            os.write(fd, f"source {probe_file!s}\r".encode())
            read_until(fd, output, b"PTY_PROBE_READY")
            drain(fd, output, 0.5)

            os.write(fd, b" echo MPZ_SECRET_MARKER\r")
            os.write(fd, b"\x18\x14echo MPZ_TAB_SECRET_MARKER\r")
            wait_for_file(marker_dir / "tab_probe", b"tab")
            drain(fd, output, 0.1)
            os.write(fd, b"echo MPZ_VISIBLE_MARKER\r")
            os.write(fd, b'print -r -- PTY""_SYNC\r')
            read_until(fd, output, b"PTY_SYNC")
            drain(fd, output, 0.5)

            # Exercise each reserved ZLE key. The instrumented implementations
            # prove that the production binding dispatched to its owner.
            capability_text = wait_for_file(
                marker_dir / "capabilities", b"tab="
            ).decode("utf-8")
            capabilities = dict(
                line.split("=", 1)
                for line in capability_text.splitlines()
                if "=" in line
            )

            if capabilities.get("history") == "atuin":
                os.write(fd, b"\x12")  # Ctrl-R: Atuin history
                wait_for_file(marker_dir / "atuin", b"atuin")
                drain(fd, output, 0.1)
            elif capabilities.get("history") == "fzf":
                os.write(fd, b"\x12")  # Ctrl-R: fzf history fallback
                wait_for_file(marker_dir / "history", b"history")
                drain(fd, output, 0.1)

            if capabilities.get("cd") == "fzf":
                os.write(fd, b"\x1bc")  # Alt-C: fzf directory picker
                wait_for_file(marker_dir / "cd", b"cd")
                drain(fd, output, 0.1)

            if capabilities.get("file") == "fzf":
                os.write(fd, b"\x14")  # Ctrl-T: fzf file picker
                wait_for_file(marker_dir / "file", b"file")
                drain(fd, output, 0.1)

            if capabilities.get("tab") == "fzf":
                os.write(fd, b"\t")  # Tab: fzf-tab completion
                wait_for_file(marker_dir / "tab", b"tab")
                drain(fd, output, 0.1)

            # From an empty buffer, Up recalls the newest history entry in order,
            # a second Up recalls the older entry, Down steps forward again, and
            # CURSOR sits at the end of the recalled line after every press.
            # Wait via the precmd marker so no sync command pollutes history.
            last_hist_marker = marker_dir / "last_hist"
            last_hist_marker.unlink(missing_ok=True)
            os.write(fd, b"echo MPZ_HISTORY_OLDER\r")
            wait_for_file(last_hist_marker, b"echo MPZ_HISTORY_OLDER\n")
            os.write(fd, b"echo MPZ_HISTORY_NEWER\r")
            wait_for_file(last_hist_marker, b"echo MPZ_HISTORY_NEWER\n")
            drain(fd, output, 0.1)

            up_marker = marker_dir / "up"
            down_marker = marker_dir / "down"
            up_marker.unlink(missing_ok=True)
            down_marker.unlink(missing_ok=True)

            def parse_arrow_record(line: str) -> tuple[str, int, int, str]:
                direction, cursor_text, length_text, buffer_text = line.split("|", 3)
                return direction, int(cursor_text), int(length_text), buffer_text

            os.write(fd, b"\x1b[A")
            up_content = wait_for_file(up_marker, b"echo MPZ_HISTORY_NEWER\n").decode(
                "utf-8"
            )
            up_lines = [line for line in up_content.splitlines() if line]
            direction, cursor, length, buffer_text = parse_arrow_record(up_lines[0])
            if (
                direction != "up"
                or buffer_text != "echo MPZ_HISTORY_NEWER"
                or cursor != length
                or length != len("echo MPZ_HISTORY_NEWER")
            ):
                raise PtyFailure(
                    "first Up did not recall newest entry with cursor at EOL: "
                    f"got {up_lines[0]!r}"
                )

            os.write(fd, b"\x1b[A")
            up_content = wait_for_file(up_marker, b"echo MPZ_HISTORY_OLDER\n").decode(
                "utf-8"
            )
            up_lines = [line for line in up_content.splitlines() if line]
            if len(up_lines) < 2:
                raise PtyFailure(f"expected two Up records, got: {up_lines!r}")
            direction, cursor, length, buffer_text = parse_arrow_record(up_lines[1])
            if (
                direction != "up"
                or buffer_text != "echo MPZ_HISTORY_OLDER"
                or cursor != length
                or length != len("echo MPZ_HISTORY_OLDER")
            ):
                raise PtyFailure(
                    "second Up did not recall older entry with cursor at EOL: "
                    f"got {up_lines[1]!r}"
                )

            os.write(fd, b"\x1b[B")
            down_content = wait_for_file(
                down_marker, b"echo MPZ_HISTORY_NEWER\n"
            ).decode("utf-8")
            down_lines = [line for line in down_content.splitlines() if line]
            direction, cursor, length, buffer_text = parse_arrow_record(down_lines[0])
            if (
                direction != "down"
                or buffer_text != "echo MPZ_HISTORY_NEWER"
                or cursor != length
                or length != len("echo MPZ_HISTORY_NEWER")
            ):
                raise PtyFailure(
                    "Down did not return to newer entry with cursor at EOL: "
                    f"got {down_lines[0]!r}"
                )

            os.write(fd, b"\x15")
            os.write(fd, b'print -r -- PTY""_AFTER_UP_SYNC\r')
            read_until(fd, output, b"PTY_AFTER_UP_SYNC")
            drain(fd, output, 0.1)

            # Question mark must dispatch to native insertion and remain literal.
            capture_file.unlink(missing_ok=True)
            os.write(fd, b"?PTY_QUESTION")
            question_capture = wait_for_file(capture_file, b"?PTY_QUESTION")
            if question_capture.strip() != b"?PTY_QUESTION":
                raise PtyFailure(
                    "question mark did not remain literal in the ZLE buffer"
                )
            os.write(fd, b"\x15")
            drain(fd, output)

            os.write(fd, b"exit\r")
            deadline = time.monotonic() + 10
            while time.monotonic() < deadline:
                try:
                    waited_pid, _status = os.waitpid(pid, os.WNOHANG)
                except ChildProcessError:
                    break
                if waited_pid == pid:
                    pid = 0
                    break
                drain(fd, output, 0.05)
            if pid:
                terminate(pid)
                pid = 0
                raise PtyFailure("interactive shell did not exit")
        except PtyFailure as error:
            raise PtyFailure(
                f"{error}; PTY output tail: {bytes(output)[-2000:]!r}"
            ) from error
        finally:
            if pid:
                terminate(pid)
            try:
                os.close(fd)
            except OSError:
                pass

        history_path = state / "zsh" / "history"
        history = (
            history_path.read_text(errors="replace") if history_path.exists() else ""
        )
        if "MPZ_SECRET_MARKER" in history:
            raise PtyFailure("leading-space command reached Zsh history")
        if "MPZ_TAB_SECRET_MARKER" in history:
            raise PtyFailure("leading-tab command reached Zsh history")
        if "MPZ_VISIBLE_MARKER" not in history:
            raise PtyFailure("ordinary command is missing from Zsh history")
        if network_log.exists() and network_log.read_text().strip():
            raise PtyFailure("PTY startup invoked a network client")

        if ATUIN is not None:
            atuin_executable = ATUIN
            atuin_environment = os.environ.copy()
            atuin_environment.update(
                {
                    "HOME": str(home),
                    "XDG_CONFIG_HOME": str(config),
                    "XDG_CACHE_HOME": str(cache),
                    "XDG_STATE_HOME": str(state),
                    "XDG_DATA_HOME": str(data),
                    "ATUIN_HOME": str(atuin_home),
                    "ATUIN_CONFIG_DIR": str(atuin_config),
                    "ATUIN_SESSION": ATUIN_SESSION,
                }
            )

            def query_atuin_history() -> str:
                try:
                    atuin_result = subprocess.run(
                        [atuin_executable, "history", "list", "--cmd-only"],
                        env=atuin_environment,
                        capture_output=True,
                        text=True,
                        check=False,
                        timeout=5,
                    )
                except subprocess.TimeoutExpired as error:
                    raise PtyFailure("atuin history query timed out") from error
                if atuin_result.returncode != 0:
                    raise PtyFailure(
                        f"atuin history query failed: {atuin_result.stderr.strip()}"
                    )
                return atuin_result.stdout

            deadline = time.monotonic() + 5.0
            while "MPZ_VISIBLE_MARKER" not in query_atuin_history():
                if time.monotonic() >= deadline:
                    raise PtyFailure("ordinary command is missing from Atuin history")
                time.sleep(0.05)

            # Atuin finalizes history hooks asynchronously. Require a stable
            # privacy window after the visible entry arrives so a delayed hook
            # cannot slip past a single fixed sleep.
            quiet_since = time.monotonic()
            deadline = quiet_since + 5.0
            while time.monotonic() < deadline:
                atuin_history = query_atuin_history()
                if "MPZ_SECRET_MARKER" in atuin_history:
                    raise PtyFailure("leading-space command reached Atuin history")
                if "MPZ_TAB_SECRET_MARKER" in atuin_history:
                    raise PtyFailure(
                        f"leading-tab command reached Atuin history: {atuin_history!r}"
                    )
                if "MPZ_VISIBLE_MARKER" not in atuin_history:
                    quiet_since = time.monotonic()
                elif time.monotonic() - quiet_since >= 0.75:
                    break
                time.sleep(0.1)
            else:
                raise PtyFailure("Atuin history did not reach a stable state")

            final_atuin_history = query_atuin_history()
            if "MPZ_SECRET_MARKER" in final_atuin_history:
                raise PtyFailure("leading-space command reached final Atuin history")
            if "MPZ_TAB_SECRET_MARKER" in final_atuin_history:
                raise PtyFailure("leading-tab command reached final Atuin history")
            if "MPZ_VISIBLE_MARKER" not in final_atuin_history:
                raise PtyFailure("ordinary command is missing from final Atuin history")

    print("ok - PTY history, privacy, and reserved-key interactions")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except PtyFailure as error:
        print(f"not ok - {error}", file=sys.stderr)
        raise SystemExit(1)
