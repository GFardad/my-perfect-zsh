#!/usr/bin/env zsh
# Regression tests for the mpz dispatcher (scripts/mpz).
#
# Every case runs against a sandbox HOME and XDG tree, so a test never touches
# the developer's real configuration, history, or restore points.

set -u

ROOT=${0:A:h:h}
MPZ="$ROOT/scripts/mpz"
typeset -g PASSED=0
typeset -g FAILED=0

pass() {
  ((PASSED++))
  print -r -- "ok - $1"
}

fail() {
  ((FAILED++))
  print -u2 -- "not ok - $1"
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local message="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$message"
  else
    fail "$message (expected '$expected', got '$actual')"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (missing '$needle')"
  fi
}

assert_file_absent() {
  local file="$1"
  local message="$2"
  if [[ -e "$file" || -L "$file" ]]; then
    fail "$message ($file exists)"
  else
    pass "$message"
  fi
}

assert_file_contains() {
  local file="$1"
  local needle="$2"
  local message="$3"
  if [[ -r "$file" ]] && [[ "$(<"$file")" == *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message"
  fi
}

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-command.XXXXXX") || exit 1
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

SANDBOX="$TEMP_ROOT/home"
XDG_CONFIG="$TEMP_ROOT/xdg/config"
XDG_STATE="$TEMP_ROOT/xdg/state"
XDG_DATA="$TEMP_ROOT/xdg/data"
SNAPSHOTS="$XDG_STATE/my-perfect-zsh/snapshots"

mkdir -p "$SANDBOX" "$XDG_CONFIG" "$XDG_STATE" "$XDG_DATA"

# A pre-install configuration: regular startup files, a machine-local
# directory, an Atuin config, and a history file. The plan test runs first in
# a separate empty sandbox so its read-only assertion is meaningful.
cat >"$SANDBOX/.zshrc" <<'EOF'
# pre-install zshrc
alias ll='ls -la'
EOF
cat >"$SANDBOX/.zshenv" <<'EOF'
# pre-install zshenv
EOF
mkdir -p "$XDG_CONFIG/my-perfect-zsh/local.d" "$XDG_CONFIG/atuin" "$XDG_STATE/zsh"
cat >"$XDG_CONFIG/my-perfect-zsh/local.d/10-environment.zsh" <<'EOF'
typeset -g HISTSIZE=999
EOF
cat >"$XDG_CONFIG/atuin/config.toml" <<'EOF'
key = "value"
EOF
cat >"$XDG_STATE/zsh/history" <<'EOF'
old history
EOF

run_mpz() {
  HOME="$SANDBOX" \
    XDG_CONFIG_HOME="$XDG_CONFIG" \
    XDG_STATE_HOME="$XDG_STATE" \
    XDG_DATA_HOME="$XDG_DATA" \
    XDG_CACHE_HOME="$TEMP_ROOT/xdg/cache" \
    "$MPZ" "$@" 2>&1
}

# Steam 1: the dispatcher answers every documented command and rejects what it
# does not know.
HELP_OUTPUT=$(run_mpz --help)
assert_eq 0 "$?" 'mpz --help exits successfully'
assert_contains "$HELP_OUTPUT" 'restore list' 'help lists the restore subcommands'
assert_contains "$HELP_OUTPUT" 'tui' 'help lists the wizard command'
assert_contains "$HELP_OUTPUT" 'plan' 'help lists the read-only setup plan'

# The plan runs against a separate empty sandbox. It reports local facts,
# performs no fetch, and creates neither config nor state directories.
PLAN_HOME="$TEMP_ROOT/plan-home"
PLAN_CONFIG="$TEMP_ROOT/plan-config"
PLAN_STATE="$TEMP_ROOT/plan-state"
mkdir -p "$PLAN_HOME"
printf 'existing zshrc\n' >"$PLAN_HOME/.zshrc"
PLAN_OUTPUT=$(HOME="$PLAN_HOME" XDG_CONFIG_HOME="$PLAN_CONFIG" \
  XDG_STATE_HOME="$PLAN_STATE" XDG_DATA_HOME="$TEMP_ROOT/plan-data" \
  XDG_CACHE_HOME="$TEMP_ROOT/plan-cache" "$MPZ" plan 2>&1)
assert_eq 0 "$?" 'mpz plan exits successfully'
assert_contains "$PLAN_OUTPUT" 'Recommended baseline' 'the plan labels the recommendation'
assert_contains "$PLAN_OUTPUT" 'Zsh' 'the plan reports the Zsh baseline'
assert_contains "$PLAN_OUTPUT" 'no changes made' 'the plan states it is read-only'
assert_file_absent "$PLAN_CONFIG/my-perfect-zsh" 'planning does not create MPZ config'
assert_file_absent "$PLAN_STATE/my-perfect-zsh" 'planning does not create MPZ state'
assert_contains "$PLAN_OUTPUT" 'Current system:' 'the plan reports the OS identity'
assert_contains "$PLAN_OUTPUT" 'Package manager:' 'the plan reports package-manager support'
assert_contains "$PLAN_OUTPUT" 'Optional integrations are not installed' 'the plan identifies the optional scope'
assert_contains "$PLAN_OUTPUT" 'System packages:' 'the plan lists planned packages'
assert_contains "$PLAN_OUTPUT" 'Startup migration:' 'the plan reports startup migration choice'
assert_contains "$PLAN_OUTPUT" 'decision required' 'the plan does not assume consent'
assert_contains "$PLAN_OUTPUT" 'Actions not performed:' 'the plan lists deferred side effects'
assert_eq 'existing zshrc' "$(<"$PLAN_HOME/.zshrc")" 'planning leaves existing startup files untouched'
assert_contains "$PLAN_OUTPUT" 'replace' 'the plan explains startup migration choices'
assert_contains "$PLAN_OUTPUT" 'back up' 'the plan explains replacement behavior'
assert_contains "$PLAN_OUTPUT" 'zshenv' 'the plan preflights both startup files'
assert_contains "$PLAN_OUTPUT" 'preflight:' 'the plan reports startup path safety'

# A non-regular startup path is reported as blocked, but the read-only plan
# neither removes nor replaces it.
PLAN_BLOCKED_HOME="$TEMP_ROOT/blocked-home"
mkdir -p "$PLAN_BLOCKED_HOME/.zshenv"
PLAN_BLOCKED_OUTPUT=$(HOME="$PLAN_BLOCKED_HOME" XDG_CONFIG_HOME="$TEMP_ROOT/blocked-config" \
  XDG_STATE_HOME="$TEMP_ROOT/blocked-state" XDG_DATA_HOME="$TEMP_ROOT/blocked-data" \
  XDG_CACHE_HOME="$TEMP_ROOT/blocked-cache" "$MPZ" plan 2>&1)
assert_contains "$PLAN_BLOCKED_OUTPUT" '.zshenv: BLOCKED, path is a directory' \
  'the planner blocks a directory at a startup path'
if [[ -d "$PLAN_BLOCKED_HOME/.zshenv" ]]; then
  pass 'planning preserves a blocked startup directory'
else
  fail 'planning preserves a blocked startup directory'
fi

# Unknown and unimplemented planner options fail without invoking any action.
run_mpz plan --apply >/dev/null 2>&1
assert_eq 1 "$?" 'plan rejects the unsupported apply flag'

# Repeat with a controlled os-release fixture and PATH to prove ordering and
# package mapping are stable without consulting the host package manager.
PLAN_FIXTURE="$TEMP_ROOT/fake-bin"
mkdir -p "$PLAN_FIXTURE"
cat >"$PLAN_FIXTURE/os-release" <<'EOF'
ID=debian
PRETTY_NAME="Debian Test"
EOF
cat >"$PLAN_FIXTURE/uname" <<'EOF'
#!/bin/sh
printf 'Linux\\n'
EOF
chmod +x "$PLAN_FIXTURE/uname"
# MPZ accepts an explicit os-release path only for the test seam; executable
# discovery remains host-independent and no manager command is invoked.
PLAN_FIXTURE_OUTPUT=$(MPZ_OS_RELEASE="$PLAN_FIXTURE/os-release" HOME="$PLAN_HOME" \
  XDG_CONFIG_HOME="$PLAN_CONFIG" XDG_STATE_HOME="$PLAN_STATE" \
  XDG_DATA_HOME="$TEMP_ROOT/plan-data" XDG_CACHE_HOME="$TEMP_ROOT/plan-cache" \
  "$MPZ" plan 2>&1)
PLAN_FIXTURE_OUTPUT_REPEAT=$(MPZ_OS_RELEASE="$PLAN_FIXTURE/os-release" HOME="$PLAN_HOME" \
  XDG_CONFIG_HOME="$PLAN_CONFIG" XDG_STATE_HOME="$PLAN_STATE" \
  XDG_DATA_HOME="$TEMP_ROOT/plan-data" XDG_CACHE_HOME="$TEMP_ROOT/plan-cache" \
  "$MPZ" plan 2>&1)
assert_eq "$PLAN_FIXTURE_OUTPUT" "$PLAN_FIXTURE_OUTPUT_REPEAT" \
  'identical inputs produce stable plan output'
assert_contains "$PLAN_FIXTURE_OUTPUT" 'Current system: Debian Test (debian)' \
  'the planner recognizes the fixture distribution'
assert_contains "$PLAN_FIXTURE_OUTPUT" 'fd-find' \
  'the apt package plan uses its distribution-specific fd package'

STATUS_OUTPUT=$(run_mpz status)
assert_eq 0 "$?" 'mpz status exits successfully'
assert_contains "$STATUS_OUTPUT" 'snapshots' 'status reports the restore point count'
assert_contains "$STATUS_OUTPUT" 'snapshots    0' 'status counts no restore points before one exists'

run_mpz bogus-command >/dev/null 2>&1
assert_eq 1 "$?" 'an unknown command fails'

run_mpz restore show no-such-point >/dev/null 2>&1
assert_eq 1 "$?" 'restoring an unknown point fails'

# Steam 2: a snapshot captures the configuration and the state it restores.
SNAPSHOT_OUTPUT=$(run_mpz snapshot --label baseline)
assert_eq 0 "$?" 'mpz snapshot exits successfully'
assert_contains "$SNAPSHOT_OUTPUT" 'baseline' 'the snapshot reports its label'

SNAPSHOT_ID=$(ls "$SNAPSHOTS" 2>/dev/null | head -1)
if [[ -n "$SNAPSHOT_ID" ]]; then
  pass 'the snapshot created a restore point'
else
  fail 'the snapshot created a restore point'
fi
assert_eq 1 "$(find "$SNAPSHOTS" -maxdepth 2 -name manifest | wc -l)" 'the restore point holds a manifest'

MANIFEST="$SNAPSHOTS/$SNAPSHOT_ID/manifest"
assert_contains "$(<"$MANIFEST")" "$SANDBOX/.zshrc" 'the manifest records the startup file'
assert_contains "$(<"$MANIFEST")" "$XDG_CONFIG/atuin/config.toml" 'the manifest records the Atuin config'
assert_contains "$(<"$MANIFEST")" "$XDG_STATE/zsh/history" 'the manifest records the history file'

LIST_OUTPUT=$(run_mpz restore list)
assert_eq 0 "$?" 'mpz restore list exits successfully'
assert_contains "$LIST_OUTPUT" "$SNAPSHOT_ID" 'the restore list names the point'

STATUS_AFTER=$(run_mpz status)
assert_contains "$STATUS_AFTER" 'snapshots    1' 'status counts the restore point it created'

SHOW_OUTPUT=$(run_mpz restore show "$SNAPSHOT_ID")
assert_eq 0 "$?" 'mpz restore show exits successfully'
assert_contains "$SHOW_OUTPUT" 'already identical' 'restore show compares against the live files'

# Steam 3: two snapshots in the same second must not collide, because every
# restore point has to stay addressable by its own id.
run_mpz snapshot --label baseline >/dev/null 2>&1
assert_eq 0 "$?" 'a second snapshot in the same second exits successfully'
assert_eq 2 "$(find "$SNAPSHOTS" -maxdepth 2 -name manifest | wc -l)" 'the second snapshot became its own point'

# Steam 4: a restore puts the captured state back, removes what was created
# after the snapshot, and keeps the state it replaced.
cat >"$SANDBOX/.zshrc" <<'EOF'
# mutated zshrc
EOF
rm -f "$SANDBOX/.zshenv"
cat >"$XDG_CONFIG/my-perfect-zsh/local.d/99-new.zsh" <<'EOF'
# created after the snapshot
EOF
cat >"$XDG_CONFIG/atuin/config.toml" <<'EOF'
mutated = true
EOF
cat >"$XDG_STATE/zsh/history" <<'EOF'
mutated history
EOF

RESTORE_OUTPUT=$(run_mpz restore "$SNAPSHOT_ID")
assert_eq 0 "$?" 'mpz restore exits successfully'
assert_contains "$RESTORE_OUTPUT" 'restored snapshot' 'the restore reports what it applied'
assert_eq "# pre-install zshrc
alias ll='ls -la'" "$(<"$SANDBOX/.zshrc")" 'the restore put the startup file back'
assert_eq '# pre-install zshenv' "$(<"$SANDBOX/.zshenv")" 'the restore recreated a deleted startup file'
assert_file_absent "$XDG_CONFIG/my-perfect-zsh/local.d/99-new.zsh" \
  'the restore removed a file created after the snapshot'
assert_eq 'key = "value"' "$(<"$XDG_CONFIG/atuin/config.toml")" 'the restore put the Atuin config back'
assert_eq 'old history' "$(<"$XDG_STATE/zsh/history")" 'the restore put the history file back'
assert_eq 1 "$(ls "$SNAPSHOTS" | grep -c 'auto-before-restore')" \
  'the restore saved the state it replaced'

# Steam 5: the guard rejects a manifest that points outside the managed roots.
OUTSIDE="$TEMP_ROOT/outside"
mkdir -p "$OUTSIDE"
printf 'should never be written\n' >"$OUTSIDE/target"
printf 'file\tshell/x\t%s\t644\t%s\n' "$OUTSIDE/target" \
  "$(sha256sum <"$OUTSIDE/target" | cut -d' ' -f1)" >"$SNAPSHOTS/$SNAPSHOT_ID/manifest"
run_mpz restore "$SNAPSHOT_ID" >/dev/null 2>&1
assert_eq 1 "$?" 'a restore outside the managed roots fails'
assert_eq 'should never be written' "$(<"$OUTSIDE/target")" \
  'the refused restore did not write outside the managed roots'

# Steam 6: a symlinked parent under HOME that points outside the managed roots
# must not carry a restore write out with it.
SYMLINK_SNAP="$SNAPSHOTS/symlink-escape"
SYMLINK_OUTSIDE="$TEMP_ROOT/symlink-outside"
mkdir -p "$SYMLINK_SNAP/files/shell" "$SYMLINK_OUTSIDE"
printf 'outside original\n' >"$SYMLINK_OUTSIDE/target"
printf 'snapshot content\n' >"$SYMLINK_SNAP/files/shell/target"
ln -s -- "$SYMLINK_OUTSIDE" "$SANDBOX/linked-out"
printf 'file\tshell/target\t%s\t644\t%s\n' \
  "$SANDBOX/linked-out/target" \
  "$(sha256sum <"$SYMLINK_SNAP/files/shell/target" | cut -d' ' -f1)" \
  >"$SYMLINK_SNAP/manifest"
run_mpz restore symlink-escape >/dev/null 2>&1
assert_eq 1 "$?" 'a restore through a symlinked parent outside the roots fails'
assert_eq 'outside original' "$(<"$SYMLINK_OUTSIDE/target")" \
  'the refused symlink-parent restore left the outside file unchanged'

# Steam 7: a manifest with missing content or a wrong checksum fails during
# preflight, before the pre-restore snapshot and before any live write.
LIVE_MARKER='live file that must survive preflight'
printf '%s\n' "$LIVE_MARKER" >"$SANDBOX/.zshrc"

MISSING_SNAP="$SNAPSHOTS/missing-content"
mkdir -p "$MISSING_SNAP/files/shell"
printf 'file\tshell/.zshrc\t%s\t644\t%s\n' "$SANDBOX/.zshrc" \
  "$(printf 'recorded content\n' | sha256sum | cut -d' ' -f1)" \
  >"$MISSING_SNAP/manifest"
run_mpz restore missing-content >/dev/null 2>&1
assert_eq 1 "$?" 'a restore with missing snapshot content fails'
assert_eq "$LIVE_MARKER" "$(<"$SANDBOX/.zshrc")" \
  'a missing-content restore leaves the live file unchanged'
assert_eq '' "$(find "$SNAPSHOTS" -maxdepth 1 -name '*-auto-before-restore-of-missing-content' -print)" \
  'preflight fails before the pre-restore snapshot'

BAD_SUM_SNAP="$SNAPSHOTS/bad-checksum"
mkdir -p "$BAD_SUM_SNAP/files/shell"
printf 'different content\n' >"$BAD_SUM_SNAP/files/shell/.zshrc"
printf 'file\tshell/.zshrc\t%s\t644\t%s\n' "$SANDBOX/.zshrc" \
  "$(printf 'not the stored content\n' | sha256sum | cut -d' ' -f1)" \
  >"$BAD_SUM_SNAP/manifest"
run_mpz restore bad-checksum >/dev/null 2>&1
assert_eq 1 "$?" 'a restore with a wrong recorded checksum fails'
assert_eq "$LIVE_MARKER" "$(<"$SANDBOX/.zshrc")" \
  'a checksum mismatch leaves the live file unchanged'

# Steam 8: a snapshot id is a name, never a path or a traversal.
run_mpz restore .. >/dev/null 2>&1
assert_eq 1 "$?" 'restore rejects the .. traversal id'

print -r -- "mpz: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
