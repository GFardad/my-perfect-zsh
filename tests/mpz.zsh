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

# Steam 9: `mpz update` refreshes dependencies without relinking startup
# files: it passes --no-link while preserving drift and user options.
UPDATE_ROOT="$TEMP_ROOT/update-root"
UPDATE_HOME="$TEMP_ROOT/update-home"
UPDATE_CONFIG="$TEMP_ROOT/update-xdg/config"
UPDATE_STATE="$TEMP_ROOT/update-xdg/state"
UPDATE_DATA="$TEMP_ROOT/update-xdg/data"
UPDATE_ARGS_FILE="$TEMP_ROOT/update-args"
mkdir -p "$UPDATE_ROOT/modules" "$UPDATE_ROOT/scripts" "$UPDATE_HOME" \
  "$UPDATE_CONFIG" "$UPDATE_STATE" "$UPDATE_DATA"
cp -- "$MPZ" "$UPDATE_ROOT/scripts/mpz"
cat >"$UPDATE_ROOT/scripts/install" <<'EOF'
#!/usr/bin/env zsh
set -e
print -r -- "$*" > "$STUB_ARGS_FILE"
for arg in "$@"; do
  if [[ "$arg" == --no-link ]]; then
    exit 0
  fi
done
# Emulate scripts/install relinking startup files when --no-link is absent.
printf '# relinked by install\n' > "$HOME/.zshrc"
EOF
chmod +x "$UPDATE_ROOT/scripts/mpz" "$UPDATE_ROOT/scripts/install"
printf 'regular zshrc\n' >"$UPDATE_HOME/.zshrc"
UPDATE_OUTPUT=$(STUB_ARGS_FILE="$UPDATE_ARGS_FILE" HOME="$UPDATE_HOME" \
  XDG_CONFIG_HOME="$UPDATE_CONFIG" XDG_STATE_HOME="$UPDATE_STATE" \
  XDG_DATA_HOME="$UPDATE_DATA" XDG_CACHE_HOME="$TEMP_ROOT/update-xdg/cache" \
  "$UPDATE_ROOT/scripts/mpz" update --allow-drift --no-deps 2>&1)
assert_eq 0 "$?" 'mpz update exits successfully with the install stub'
assert_contains "$(<"$UPDATE_ARGS_FILE")" '--no-link' \
  'mpz update passes --no-link to scripts/install'
assert_contains "$(<"$UPDATE_ARGS_FILE")" '--allow-version-drift' \
  'mpz update preserves --allow-version-drift'
assert_contains "$(<"$UPDATE_ARGS_FILE")" '--no-deps' \
  'mpz update forwards user install options'
assert_eq 'regular zshrc' "$(<"$UPDATE_HOME/.zshrc")" \
  'mpz update leaves a regular startup file untouched'

# Steam 10: `mpz status` must not claim tools match deps.lock when
# scripts/install --check fails for a non-drift reason.
STATUS_ROOT="$TEMP_ROOT/status-root"
STATUS_HOME="$TEMP_ROOT/status-home"
STATUS_CONFIG="$TEMP_ROOT/status-xdg/config"
STATUS_STATE="$TEMP_ROOT/status-xdg/state"
STATUS_DATA="$TEMP_ROOT/status-xdg/data"
mkdir -p "$STATUS_ROOT/modules" "$STATUS_ROOT/scripts" "$STATUS_HOME" \
  "$STATUS_CONFIG" "$STATUS_STATE" "$STATUS_DATA"
cp -- "$MPZ" "$STATUS_ROOT/scripts/mpz"
chmod +x "$STATUS_ROOT/scripts/mpz"
cat >"$STATUS_ROOT/scripts/install" <<'EOF'
#!/usr/bin/env zsh
print -u2 -- 'install: error: vendor/powerlevel10k is writable; refusing to continue'
exit 1
EOF
chmod +x "$STATUS_ROOT/scripts/install"
STATUS_FAIL_OUTPUT=$(HOME="$STATUS_HOME" XDG_CONFIG_HOME="$STATUS_CONFIG" \
  XDG_STATE_HOME="$STATUS_STATE" XDG_DATA_HOME="$STATUS_DATA" \
  XDG_CACHE_HOME="$TEMP_ROOT/status-xdg/cache" \
  "$STATUS_ROOT/scripts/mpz" status 2>&1)
assert_eq 0 "$?" 'mpz status exits successfully when the check fails'
assert_contains "$STATUS_FAIL_OUTPUT" 'check failed (exit 1)' \
  'status reports a failed dependency check'
assert_contains "$STATUS_FAIL_OUTPUT" 'powerlevel10k is writable' \
  'status includes the check failure detail'
if [[ "$STATUS_FAIL_OUTPUT" != *'match deps.lock'* ]]; then
  pass 'status does not claim tools match deps.lock after a check failure'
else
  fail 'status does not claim tools match deps.lock after a check failure'
fi
cat >"$STATUS_ROOT/scripts/install" <<'EOF'
#!/usr/bin/env zsh
print -u2 -- 'install: error: atuin 18.29.0 differs from tested 18.24.8 (use --allow-version-drift)'
exit 1
EOF
chmod +x "$STATUS_ROOT/scripts/install"
STATUS_DRIFT_OUTPUT=$(HOME="$STATUS_HOME" XDG_CONFIG_HOME="$STATUS_CONFIG" \
  XDG_STATE_HOME="$STATUS_STATE" XDG_DATA_HOME="$STATUS_DATA" \
  XDG_CACHE_HOME="$TEMP_ROOT/status-xdg/cache" \
  "$STATUS_ROOT/scripts/mpz" status 2>&1)
assert_eq 0 "$?" 'mpz status exits successfully when tools drift'
assert_contains "$STATUS_DRIFT_OUTPUT" '1 tool(s) differ from deps.lock' \
  'status reports tool drift from the check output'

# Steam 11: a symlinked startup file snapshots the target mode (not 0777), and
# restoring replaces only the leaf symlink inside HOME even when it points at a
# repository outside HOME.
LEAF_HOME="$TEMP_ROOT/leaf-home"
LEAF_CONFIG="$TEMP_ROOT/leaf-xdg/config"
LEAF_STATE="$TEMP_ROOT/leaf-xdg/state"
LEAF_DATA="$TEMP_ROOT/leaf-xdg/data"
LEAF_CACHE="$TEMP_ROOT/leaf-xdg/cache"
LEAF_SNAPSHOTS="$LEAF_STATE/my-perfect-zsh/snapshots"
LEAF_REPO="$TEMP_ROOT/leaf-repo"
LEAF_TARGET="$LEAF_REPO/.zshrc"
mkdir -p "$LEAF_HOME" "$LEAF_CONFIG" "$LEAF_STATE" "$LEAF_DATA" "$LEAF_REPO"
printf '# linked zshrc\n' >"$LEAF_TARGET"
chmod 644 "$LEAF_TARGET"
ln -s -- "$LEAF_TARGET" "$LEAF_HOME/.zshrc"
LEAF_SNAP_OUTPUT=$(HOME="$LEAF_HOME" XDG_CONFIG_HOME="$LEAF_CONFIG" \
  XDG_STATE_HOME="$LEAF_STATE" XDG_DATA_HOME="$LEAF_DATA" \
  XDG_CACHE_HOME="$LEAF_CACHE" "$MPZ" snapshot --label linked 2>&1)
assert_eq 0 "$?" 'snapshotting a symlinked startup file exits successfully'
LEAF_SNAP_ID=$(ls "$LEAF_SNAPSHOTS" 2>/dev/null | head -1)
assert_eq 644 "$(awk -F'\t' -v d="$LEAF_HOME/.zshrc" '$1 == "file" && $3 == d { print $4 }' "$LEAF_SNAPSHOTS/$LEAF_SNAP_ID/manifest")" \
  'the snapshot records the dereferenced mode (644) of a symlinked startup file'
LEAF_RESTORE_OUTPUT=$(HOME="$LEAF_HOME" XDG_CONFIG_HOME="$LEAF_CONFIG" \
  XDG_STATE_HOME="$LEAF_STATE" XDG_DATA_HOME="$LEAF_DATA" \
  XDG_CACHE_HOME="$LEAF_CACHE" "$MPZ" restore "$LEAF_SNAP_ID" 2>&1)
assert_eq 0 "$?" 'restoring a leaf symlink to a repo outside HOME exits successfully'
if [[ -f "$LEAF_HOME/.zshrc" && ! -L "$LEAF_HOME/.zshrc" ]]; then
  pass 'restore replaced the leaf symlink with a regular startup file'
else
  fail 'restore replaced the leaf symlink with a regular startup file'
fi
assert_eq 644 "$(stat -c '%a' "$LEAF_HOME/.zshrc")" \
  'the restored startup file keeps the target mode (644)'
assert_eq '# linked zshrc' "$(<"$LEAF_HOME/.zshrc")" \
  'the restored startup file has the snapshot content'
assert_eq '# linked zshrc' "$(<"$LEAF_TARGET")" \
  'restoring the leaf symlink leaves the repo target unchanged'

# Steam 12: restore keeps symlinks that existed at snapshot time, recreates a
# captured symlink that disappeared, and prunes symlinks created after the
# snapshot, all without following them.
PRUNE_HOME="$TEMP_ROOT/prune-home"
PRUNE_CONFIG="$TEMP_ROOT/prune-xdg/config"
PRUNE_STATE="$TEMP_ROOT/prune-xdg/state"
PRUNE_DATA="$TEMP_ROOT/prune-xdg/data"
PRUNE_CACHE="$TEMP_ROOT/prune-xdg/cache"
PRUNE_SNAPSHOTS="$PRUNE_STATE/my-perfect-zsh/snapshots"
PRUNE_OUTSIDE="$TEMP_ROOT/prune-outside"
mkdir -p "$PRUNE_HOME" "$PRUNE_CONFIG/my-perfect-zsh/local.d" \
  "$PRUNE_STATE/zsh" "$PRUNE_DATA" "$PRUNE_OUTSIDE"
printf '# prune home\n' >"$PRUNE_HOME/.zshrc"
printf 'typeset -g KEEP=1\n' >"$PRUNE_CONFIG/my-perfect-zsh/local.d/10-keep.zsh"
printf 'outside keep\n' >"$PRUNE_OUTSIDE/keep"
printf 'outside preserved\n' >"$PRUNE_OUTSIDE/preserved"
printf 'outside recreated\n' >"$PRUNE_OUTSIDE/recreated"
PRE_LINK="$PRUNE_CONFIG/my-perfect-zsh/local.d/pre-snapshot-link"
RECREATE_LINK="$PRUNE_CONFIG/my-perfect-zsh/local.d/recreated-link"
ln -s -- "$PRUNE_OUTSIDE/preserved" "$PRE_LINK"
ln -s -- "$PRUNE_OUTSIDE/recreated" "$RECREATE_LINK"
run_prune_mpz() {
  HOME="$PRUNE_HOME" XDG_CONFIG_HOME="$PRUNE_CONFIG" \
    XDG_STATE_HOME="$PRUNE_STATE" XDG_DATA_HOME="$PRUNE_DATA" \
    XDG_CACHE_HOME="$PRUNE_CACHE" "$MPZ" "$@" 2>&1
}
PRUNE_SNAP=$(run_prune_mpz snapshot --label prune)
assert_eq 0 "$?" 'snapshot before symlink prune exits successfully'
PRUNE_SNAP_ID=$(ls "$PRUNE_SNAPSHOTS" 2>/dev/null | head -1)
assert_eq "$PRUNE_OUTSIDE/preserved" \
  "$(awk -F'\t' -v d="$PRE_LINK" '$1 == "symlink" && $3 == d { print $4 }' "$PRUNE_SNAPSHOTS/$PRUNE_SNAP_ID/manifest")" \
  'the snapshot records a pre-existing tree symlink without following it'
rm -f -- "$RECREATE_LINK"
ln -s -- "$PRUNE_OUTSIDE/keep" "$PRUNE_CONFIG/my-perfect-zsh/local.d/post-snapshot-link"
PRUNE_RESTORE=$(run_prune_mpz restore "$PRUNE_SNAP_ID")
assert_eq 0 "$?" 'restoring over a post-snapshot symlink exits successfully'
if [[ "$PRUNE_RESTORE" == *'removed'*'post-snapshot-link'* ]]; then
  pass 'the restore log names the pruned post-snapshot symlink'
else
  fail 'the restore log names the pruned post-snapshot symlink'
fi
if [[ -L "$PRE_LINK" && "$(readlink -- "$PRE_LINK")" == "$PRUNE_OUTSIDE/preserved" ]]; then
  pass 'restore preserves a symlink that existed at snapshot time'
else
  fail 'restore preserves a symlink that existed at snapshot time'
fi
if [[ -L "$RECREATE_LINK" && "$(readlink -- "$RECREATE_LINK")" == "$PRUNE_OUTSIDE/recreated" ]]; then
  pass 'restore recreates a captured symlink that disappeared after the snapshot'
else
  fail 'restore recreates a captured symlink that disappeared after the snapshot'
fi
assert_file_absent "$PRUNE_CONFIG/my-perfect-zsh/local.d/post-snapshot-link" \
  'restore prunes a symlink created after the snapshot'
assert_file_contains "$PRUNE_CONFIG/my-perfect-zsh/local.d/10-keep.zsh" 'KEEP=1' \
  'restore keeps a file that was in the snapshot'
assert_eq 'outside keep' "$(<"$PRUNE_OUTSIDE/keep")" \
  'pruning a symlink does not touch its target'
assert_eq 'outside preserved' "$(<"$PRUNE_OUTSIDE/preserved")" \
  'preserving a snapshot symlink does not touch its target'
assert_eq 'outside recreated' "$(<"$PRUNE_OUTSIDE/recreated")" \
  'recreating a snapshot symlink does not touch its target'

# Steam 13: `restore show` handles a destination that is a directory without
# aborting, and reports it accurately.
SHOW_SNAP="$SNAPSHOTS/show-directory"
SHOW_DIR="$TEMP_ROOT/show-destination"
mkdir -p "$SHOW_SNAP/files/shell" "$SHOW_DIR"
printf 'snapshot content\n' >"$SHOW_SNAP/files/shell/.zshrc"
printf 'file\tshell/.zshrc\t%s\t644\t%s\n' "$SHOW_DIR" \
  "$(sha256sum <"$SHOW_SNAP/files/shell/.zshrc" | cut -d' ' -f1)" \
  >"$SHOW_SNAP/manifest"
SHOW_DIR_OUTPUT=$(run_mpz restore show show-directory)
assert_eq 0 "$?" 'restore show does not abort when a destination is a directory'
assert_contains "$SHOW_DIR_OUTPUT" 'currently a directory' \
  'restore show reports a directory destination'

# Steam 14: a parent path that escapes the managed roots through .. is still
# refused, even though a leaf symlink is allowed.
DOTDOT_SNAP="$SNAPSHOTS/dotdot-escape"
DOTDOT_OUTSIDE="$TEMP_ROOT/dotdot-outside"
mkdir -p "$DOTDOT_SNAP/files/shell" "$DOTDOT_OUTSIDE"
printf 'escaped write\n' >"$DOTDOT_SNAP/files/shell/target"
printf 'outside original\n' >"$DOTDOT_OUTSIDE/target"
printf 'file\tshell/target\t%s\t644\t%s\n' "$SANDBOX/../dotdot-outside/target" \
  "$(sha256sum <"$DOTDOT_SNAP/files/shell/target" | cut -d' ' -f1)" \
  >"$DOTDOT_SNAP/manifest"
run_mpz restore dotdot-escape >/dev/null 2>&1
assert_eq 1 "$?" 'a restore whose parent escapes via .. is refused'
assert_eq 'outside original' "$(<"$DOTDOT_OUTSIDE/target")" \
  'the refused dotdot restore wrote nothing outside the roots'

# A snapshot symlink entry whose destination escapes the managed roots is
# refused during preflight and never created.
LINK_ESCAPE_SNAP="$SNAPSHOTS/symlink-dest-escape"
mkdir -p "$LINK_ESCAPE_SNAP/files"
printf 'symlink\tshell/escape\t%s\tsome-target\n' "$TEMP_ROOT/symlink-escape-dest" \
  >"$LINK_ESCAPE_SNAP/manifest"
run_mpz restore symlink-dest-escape >/dev/null 2>&1
assert_eq 1 "$?" 'a snapshot symlink outside the managed roots is refused'
assert_file_absent "$TEMP_ROOT/symlink-escape-dest" \
  'the refused symlink entry did not create a link outside the roots'

# Steam 15: a managed snapshot tree that is itself a symlink must not produce a
# bogus symlink manifest record for the tree root, and its snapshot must still
# preflight and restore.
TREE_HOME="$TEMP_ROOT/tree-home"
TREE_CONFIG="$TEMP_ROOT/tree-xdg/config"
TREE_STATE="$TEMP_ROOT/tree-xdg/state"
TREE_DATA="$TEMP_ROOT/tree-xdg/data"
TREE_CACHE="$TEMP_ROOT/tree-xdg/cache"
TREE_SNAPSHOTS="$TREE_STATE/my-perfect-zsh/snapshots"
TREE_REPO="$TEMP_ROOT/tree-repo"
mkdir -p "$TREE_HOME" "$TREE_CONFIG" "$TREE_STATE/zsh" "$TREE_DATA" \
  "$TREE_REPO/atuin"
printf '# tree home\n' >"$TREE_HOME/.zshrc"
printf 'key = "value"\n' >"$TREE_REPO/atuin/config.toml"
ln -s -- "$TREE_REPO/atuin" "$TREE_CONFIG/atuin"
run_tree_mpz() {
  HOME="$TREE_HOME" XDG_CONFIG_HOME="$TREE_CONFIG" \
    XDG_STATE_HOME="$TREE_STATE" XDG_DATA_HOME="$TREE_DATA" \
    XDG_CACHE_HOME="$TREE_CACHE" "$MPZ" "$@" 2>&1
}
TREE_SNAP=$(run_tree_mpz snapshot --label tree-link)
assert_eq 0 "$?" 'snapshotting a symlinked managed tree root exits successfully'
TREE_SNAP_ID=$(ls "$TREE_SNAPSHOTS" 2>/dev/null | head -1)
assert_eq 0 "$(awk -F'\t' '$1 == "symlink" { n++ } END { print n + 0 }' "$TREE_SNAPSHOTS/$TREE_SNAP_ID/manifest")" \
  'the snapshot excludes the symlinked tree root from symlink records'
printf 'mutated tree home\n' >"$TREE_HOME/.zshrc"
TREE_RESTORE=$(run_tree_mpz restore "$TREE_SNAP_ID")
assert_eq 0 "$?" 'restoring a snapshot with a symlinked managed tree root exits successfully'
assert_eq '# tree home' "$(<"$TREE_HOME/.zshrc")" \
  'the restore applies file entries alongside a symlinked tree root'
if [[ -L "$TREE_CONFIG/atuin" && "$(readlink -- "$TREE_CONFIG/atuin")" == "$TREE_REPO/atuin" ]]; then
  pass 'restore leaves a symlinked managed tree root in place'
else
  fail 'restore leaves a symlinked managed tree root in place'
fi
assert_eq 'key = "value"' "$(<"$TREE_REPO/atuin/config.toml")" \
  'restoring leaves a symlinked tree root target untouched'

# Steam 16: `restore show` previews captured symlinks with their current state
# and reports per-tree counts for files, symlinks, and special entries.
SHOW_LINK_HOME="$TEMP_ROOT/show-link-home"
SHOW_LINK_CONFIG="$TEMP_ROOT/show-link-xdg/config"
SHOW_LINK_STATE="$TEMP_ROOT/show-link-xdg/state"
SHOW_LINK_DATA="$TEMP_ROOT/show-link-xdg/data"
SHOW_LINK_CACHE="$TEMP_ROOT/show-link-xdg/cache"
SHOW_LINK_SNAPSHOTS="$SHOW_LINK_STATE/my-perfect-zsh/snapshots"
SHOW_LINK_OUTSIDE="$TEMP_ROOT/show-link-outside"
SHOW_LINK_TREE="$SHOW_LINK_CONFIG/my-perfect-zsh/local.d"
mkdir -p "$SHOW_LINK_HOME" "$SHOW_LINK_TREE" "$SHOW_LINK_STATE/zsh" \
  "$SHOW_LINK_DATA" "$SHOW_LINK_OUTSIDE"
printf '# show link home\n' >"$SHOW_LINK_HOME/.zshrc"
printf 'typeset -g SHOW_KEEP=1\n' >"$SHOW_LINK_TREE/10-keep.zsh"
printf 'same\n' >"$SHOW_LINK_OUTSIDE/same"
printf 'original\n' >"$SHOW_LINK_OUTSIDE/original"
printf 'other\n' >"$SHOW_LINK_OUTSIDE/other"
printf 'deleted\n' >"$SHOW_LINK_OUTSIDE/deleted"
printf 'post\n' >"$SHOW_LINK_OUTSIDE/post"
SHOW_LINK_SAME="$SHOW_LINK_TREE/same-link"
SHOW_LINK_CHANGED="$SHOW_LINK_TREE/changed-link"
SHOW_LINK_DELETED="$SHOW_LINK_TREE/deleted-link"
SHOW_LINK_POST="$SHOW_LINK_TREE/post-link"
ln -s -- "$SHOW_LINK_OUTSIDE/same" "$SHOW_LINK_SAME"
ln -s -- "$SHOW_LINK_OUTSIDE/original" "$SHOW_LINK_CHANGED"
ln -s -- "$SHOW_LINK_OUTSIDE/deleted" "$SHOW_LINK_DELETED"
run_show_link_mpz() {
  HOME="$SHOW_LINK_HOME" XDG_CONFIG_HOME="$SHOW_LINK_CONFIG" \
    XDG_STATE_HOME="$SHOW_LINK_STATE" XDG_DATA_HOME="$SHOW_LINK_DATA" \
    XDG_CACHE_HOME="$SHOW_LINK_CACHE" "$MPZ" "$@" 2>&1
}
run_show_link_mpz snapshot --label show-links >/dev/null 2>&1
assert_eq 0 "$?" 'snapshot for symlink show preview exits successfully'
SHOW_LINK_SNAP_ID=$(ls "$SHOW_LINK_SNAPSHOTS" 2>/dev/null | head -1)
rm -f -- "$SHOW_LINK_CHANGED"
ln -s -- "$SHOW_LINK_OUTSIDE/other" "$SHOW_LINK_CHANGED"
rm -f -- "$SHOW_LINK_DELETED"
ln -s -- "$SHOW_LINK_OUTSIDE/post" "$SHOW_LINK_POST"
SHOW_LINK_OUTPUT=$(run_show_link_mpz restore show "$SHOW_LINK_SNAP_ID")
assert_eq 0 "$?" 'restore show with symlink entries exits successfully'
assert_contains "$SHOW_LINK_OUTPUT" \
  "$SHOW_LINK_SAME -> $SHOW_LINK_OUTSIDE/same (already identical)" \
  'restore show reports an identical captured symlink'
assert_contains "$SHOW_LINK_OUTPUT" \
  "$SHOW_LINK_CHANGED -> $SHOW_LINK_OUTSIDE/original (currently a symlink to $SHOW_LINK_OUTSIDE/other)" \
  'restore show reports a captured symlink that now points elsewhere'
assert_contains "$SHOW_LINK_OUTPUT" \
  "$SHOW_LINK_DELETED -> $SHOW_LINK_OUTSIDE/deleted (does not exist yet)" \
  'restore show reports a captured symlink that was deleted'
assert_contains "$SHOW_LINK_OUTPUT" 'captured: 1 files, 3 symlinks, 0 special entries' \
  'restore show counts captured files and symlinks per tree'
if [[ "$SHOW_LINK_OUTPUT" != *'4 symlinks'* ]]; then
  pass 'restore show counts only captured symlinks in the prune summary'
else
  fail 'restore show counts only captured symlinks in the prune summary'
fi
if [[ "$SHOW_LINK_OUTPUT" == *"$SHOW_LINK_POST"* ]]; then
  pass 'restore show lists an unrecorded post-snapshot symlink as a prune target'
else
  fail 'restore show lists an unrecorded post-snapshot symlink as a prune target'
fi
rm -f -- "$SHOW_LINK_SAME"
mkdir -- "$SHOW_LINK_SAME"
rm -f -- "$SHOW_LINK_CHANGED"
printf 'now a regular file\n' >"$SHOW_LINK_CHANGED"
SHOW_LINK_OUTPUT2=$(run_show_link_mpz restore show "$SHOW_LINK_SNAP_ID")
assert_eq 0 "$?" 'restore show with directory and file symlink destinations exits successfully'
assert_contains "$SHOW_LINK_OUTPUT2" \
  "$SHOW_LINK_SAME -> $SHOW_LINK_OUTSIDE/same (currently a directory)" \
  'restore show reports a symlink destination that is currently a directory'
assert_contains "$SHOW_LINK_OUTPUT2" \
  "$SHOW_LINK_CHANGED -> $SHOW_LINK_OUTSIDE/original (currently a file)" \
  'restore show reports a symlink destination that is currently a file'

# Steam 17: captured FIFOs survive prerelease restore, deleted or replaced FIFOs
# are recreated with their recorded mode, and post-snapshot FIFOs are pruned.
FIFO_HOME="$TEMP_ROOT/fifo-home"
FIFO_CONFIG="$TEMP_ROOT/fifo-xdg/config"
FIFO_STATE="$TEMP_ROOT/fifo-xdg/state"
FIFO_DATA="$TEMP_ROOT/fifo-xdg/data"
FIFO_CACHE="$TEMP_ROOT/fifo-xdg/cache"
FIFO_SNAPSHOTS="$FIFO_STATE/my-perfect-zsh/snapshots"
FIFO_OUTSIDE="$TEMP_ROOT/fifo-outside"
FIFO_TREE="$FIFO_CONFIG/my-perfect-zsh/local.d"
mkdir -p "$FIFO_HOME" "$FIFO_TREE" "$FIFO_STATE/zsh" "$FIFO_DATA" \
  "$FIFO_OUTSIDE"
printf '# fifo home\n' >"$FIFO_HOME/.zshrc"
printf 'typeset -g FIFO_KEEP=1\n' >"$FIFO_TREE/10-keep.zsh"
printf 'outside fifo target\n' >"$FIFO_OUTSIDE/keep"
FIFO_LINK="$FIFO_TREE/show-link"
ln -s -- "$FIFO_OUTSIDE/keep" "$FIFO_LINK"
KEPT_FIFO="$FIFO_TREE/kept-fifo"
RECREATE_FIFO="$FIFO_TREE/recreated-fifo"
REPLACED_FIFO="$FIFO_TREE/replaced-fifo"
mkfifo -- "$KEPT_FIFO"
chmod 600 "$KEPT_FIFO"
mkfifo -- "$RECREATE_FIFO"
chmod 640 "$RECREATE_FIFO"
mkfifo -- "$REPLACED_FIFO"
chmod 620 "$REPLACED_FIFO"
run_fifo_mpz() {
  HOME="$FIFO_HOME" XDG_CONFIG_HOME="$FIFO_CONFIG" \
    XDG_STATE_HOME="$FIFO_STATE" XDG_DATA_HOME="$FIFO_DATA" \
    XDG_CACHE_HOME="$FIFO_CACHE" "$MPZ" "$@" 2>&1
}
run_fifo_mpz snapshot --label specials >/dev/null 2>&1
assert_eq 0 "$?" 'snapshot with FIFOs exits successfully'
FIFO_SNAP_ID=$(ls "$FIFO_SNAPSHOTS" 2>/dev/null | head -1)
assert_eq 'p 600' \
  "$(awk -F'\t' -v d="$KEPT_FIFO" '$1 == "special" && $3 == d { print $4 " " $5 }' "$FIFO_SNAPSHOTS/$FIFO_SNAP_ID/manifest")" \
  'the snapshot records a FIFO special entry with its type and mode'
FIFO_SHOW=$(run_fifo_mpz restore show "$FIFO_SNAP_ID")
assert_eq 0 "$?" 'restore show with special entries exits successfully'
assert_contains "$FIFO_SHOW" 'special entries (captured: 3;' \
  'restore show reports the special entry count'
assert_contains "$FIFO_SHOW" \
  "$KEPT_FIFO (fifo, mode 600; currently a fifo (already identical))" \
  'restore show lists a captured FIFO as present'
assert_contains "$FIFO_SHOW" \
  "$FIFO_LINK -> $FIFO_OUTSIDE/keep (already identical)" \
  'restore show lists captured symlinks alongside special entries'
assert_contains "$FIFO_SHOW" 'captured: 1 files, 1 symlinks, 3 special entries' \
  'restore show counts captured special entries per tree'
rm -f -- "$RECREATE_FIFO"
rm -f -- "$REPLACED_FIFO"
printf 'not a fifo\n' >"$REPLACED_FIFO"
POST_FIFO="$FIFO_TREE/post-fifo"
mkfifo -- "$POST_FIFO"
FIFO_SHOW2=$(run_fifo_mpz restore show "$FIFO_SNAP_ID")
assert_contains "$FIFO_SHOW2" \
  "$RECREATE_FIFO (fifo, mode 640; does not exist (will be recreated))" \
  'restore show reports a deleted FIFO will be recreated'
assert_contains "$FIFO_SHOW2" \
  "$REPLACED_FIFO (fifo, mode 620; currently a regular file (will be recreated))" \
  'restore show reports a wrong-type FIFO destination will be recreated'
FIFO_RESTORE=$(run_fifo_mpz restore "$FIFO_SNAP_ID")
assert_eq 0 "$?" 'restore with FIFOs exits successfully'
if [[ -p "$KEPT_FIFO" ]]; then
  pass 'restore preserves a pre-existing FIFO'
else
  fail 'restore preserves a pre-existing FIFO'
fi
assert_eq 600 "$(stat -c '%a' "$KEPT_FIFO")" \
  'restoring preserves the mode of a pre-existing FIFO'
if [[ -p "$RECREATE_FIFO" ]]; then
  pass 'restore recreates a deleted FIFO'
else
  fail 'restore recreates a deleted FIFO'
fi
assert_eq 640 "$(stat -c '%a' "$RECREATE_FIFO")" \
  'the recreated FIFO has its captured mode'
if [[ -p "$REPLACED_FIFO" ]]; then
  pass 'restore replaces a non-FIFO destination with the captured FIFO'
else
  fail 'restore replaces a non-FIFO destination with the captured FIFO'
fi
assert_eq 620 "$(stat -c '%a' "$REPLACED_FIFO")" \
  'the replaced FIFO has its captured mode'
if [[ "$FIFO_RESTORE" == *'removed'*'post-fifo'* ]]; then
  pass 'the restore log names the pruned post-snapshot FIFO'
else
  fail 'the restore log names the pruned post-snapshot FIFO'
fi
assert_file_absent "$POST_FIFO" 'restore prunes a FIFO created after the snapshot'
assert_file_contains "$FIFO_TREE/10-keep.zsh" 'FIFO_KEEP=1' \
  'restore keeps a regular file alongside FIFOs'
if [[ -L "$FIFO_LINK" && "$(readlink -- "$FIFO_LINK")" == "$FIFO_OUTSIDE/keep" ]]; then
  pass 'restore preserves a symlink alongside FIFOs'
else
  fail 'restore preserves a symlink alongside FIFOs'
fi

# Steam 18: Unix sockets are captured as special entries, preserved when
# present, pruned when created after the snapshot, and reported without failing
# the restore when missing or replaced by another file type.
SOCKET_HOME="$TEMP_ROOT/socket-home"
SOCKET_CONFIG="$TEMP_ROOT/socket-xdg/config"
SOCKET_STATE="$TEMP_ROOT/socket-xdg/state"
SOCKET_DATA="$TEMP_ROOT/socket-xdg/data"
SOCKET_CACHE="$TEMP_ROOT/socket-xdg/cache"
SOCKET_SNAPSHOTS="$SOCKET_STATE/my-perfect-zsh/snapshots"
SOCKET_TREE="$SOCKET_CONFIG/my-perfect-zsh/local.d"
mkdir -p "$SOCKET_HOME" "$SOCKET_TREE" "$SOCKET_STATE/zsh" "$SOCKET_DATA"
printf '# socket home\n' >"$SOCKET_HOME/.zshrc"
printf 'typeset -g SOCKET_KEEP=1\n' >"$SOCKET_TREE/10-keep.zsh"
run_socket_mpz() {
  HOME="$SOCKET_HOME" XDG_CONFIG_HOME="$SOCKET_CONFIG" \
    XDG_STATE_HOME="$SOCKET_STATE" XDG_DATA_HOME="$SOCKET_DATA" \
    XDG_CACHE_HOME="$SOCKET_CACHE" "$MPZ" "$@" 2>&1
}
make_unix_socket() {
  python3 -c 'import socket, sys
s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
try:
    s.bind(sys.argv[1])
finally:
    s.close()' "$1"
}
if ! command -v python3 >/dev/null 2>&1; then
  pass 'python3 unavailable; skipping Unix socket restore assertions'
else
  PRE_SOCKET="$SOCKET_TREE/pre-socket"
  POST_SOCKET="$SOCKET_TREE/post-socket"
  if ! make_unix_socket "$PRE_SOCKET" >/dev/null 2>&1 || [[ ! -S "$PRE_SOCKET" ]]; then
    pass 'python3 could not bind a Unix socket; skipping Unix socket restore assertions'
  else
    run_socket_mpz snapshot --label sockets >/dev/null 2>&1
    assert_eq 0 "$?" 'snapshot with a Unix socket exits successfully'
    SOCKET_SNAP_ID=$(ls "$SOCKET_SNAPSHOTS" 2>/dev/null | head -1)
    assert_eq 's' \
      "$(awk -F'\t' -v d="$PRE_SOCKET" '$1 == "special" && $3 == d { print $4 }' "$SOCKET_SNAPSHOTS/$SOCKET_SNAP_ID/manifest")" \
      'the snapshot records a Unix socket special entry'
    SOCKET_SHOW=$(run_socket_mpz restore show "$SOCKET_SNAP_ID")
    assert_contains "$SOCKET_SHOW" "$PRE_SOCKET (socket, mode " \
      'restore show lists a captured Unix socket'
    assert_contains "$SOCKET_SHOW" 'currently a socket' \
      'restore show reports the current Unix socket state'
    assert_contains "$SOCKET_SHOW" 'captured: 1 files, 0 symlinks, 1 special entries' \
      'restore show counts a captured Unix socket'
    make_unix_socket "$POST_SOCKET" >/dev/null 2>&1
    assert_eq 0 "$?" 'creating a post-snapshot Unix socket exits successfully'
    SOCKET_RESTORE=$(run_socket_mpz restore "$SOCKET_SNAP_ID")
    assert_eq 0 "$?" 'restoring with Unix sockets exits successfully'
    if [[ -S "$PRE_SOCKET" ]]; then
      pass 'restore preserves a pre-existing Unix socket'
    else
      fail 'restore preserves a pre-existing Unix socket'
    fi
    if [[ ! -e "$POST_SOCKET" && ! -S "$POST_SOCKET" ]]; then
      pass 'restore prunes a Unix socket created after the snapshot'
    else
      fail 'restore prunes a Unix socket created after the snapshot'
    fi
    rm -f -- "$PRE_SOCKET"
    SOCKET_MISSING=$(run_socket_mpz restore "$SOCKET_SNAP_ID")
    assert_eq 0 "$?" 'restoring a missing Unix socket does not fail the restore'
    assert_contains "$SOCKET_MISSING" \
      "cannot recreate special socket at $PRE_SOCKET" \
      'restore warns when a captured Unix socket is missing'
    assert_file_absent "$PRE_SOCKET" \
      'restore leaves a missing Unix socket path absent'
    printf 'user file at socket path\n' >"$PRE_SOCKET"
    SOCKET_WRONG=$(run_socket_mpz restore "$SOCKET_SNAP_ID")
    assert_eq 0 "$?" 'restoring over a wrong-type Unix socket destination does not fail'
    assert_contains "$SOCKET_WRONG" \
      "cannot recreate special socket at $PRE_SOCKET" \
      'restore warns when a socket destination has the wrong type'
    assert_eq 'user file at socket path' "$(<"$PRE_SOCKET")" \
      'restore leaves a wrong-type socket destination untouched'
  fi
fi

# Steam 19: an unsafe special manifest entry is refused during preflight,
# before the pre-restore snapshot and before any live write.
UNSAFE_HOME="$TEMP_ROOT/unsafe-special-home"
UNSAFE_CONFIG="$TEMP_ROOT/unsafe-special-xdg/config"
UNSAFE_STATE="$TEMP_ROOT/unsafe-special-xdg/state"
UNSAFE_DATA="$TEMP_ROOT/unsafe-special-xdg/data"
UNSAFE_CACHE="$TEMP_ROOT/unsafe-special-xdg/cache"
UNSAFE_SNAPSHOTS="$UNSAFE_STATE/my-perfect-zsh/snapshots"
UNSAFE_OUTSIDE="$TEMP_ROOT/unsafe-special-outside"
mkdir -p "$UNSAFE_HOME" "$UNSAFE_CONFIG" "$UNSAFE_STATE" "$UNSAFE_DATA" \
  "$UNSAFE_OUTSIDE"
printf 'unsafe live marker\n' >"$UNSAFE_HOME/.zshrc"
run_unsafe_mpz() {
  HOME="$UNSAFE_HOME" XDG_CONFIG_HOME="$UNSAFE_CONFIG" \
    XDG_STATE_HOME="$UNSAFE_STATE" XDG_DATA_HOME="$UNSAFE_DATA" \
    XDG_CACHE_HOME="$UNSAFE_CACHE" "$MPZ" "$@" 2>&1
}
unsafe_special_case() {
  local id="$1" rel="$2" dest="$3" type="$4" mode="$5" pattern="$6" label="$7"
  local snap="$UNSAFE_SNAPSHOTS/$id" output rc
  mkdir -p "$snap/files"
  printf 'tree\tlocal\t%s\n' "$UNSAFE_CONFIG/my-perfect-zsh" >"$snap/manifest"
  printf 'special\t%s\t%s\t%s\t%s\n' "$rel" "$dest" "$type" "$mode" >>"$snap/manifest"
  output=$(run_unsafe_mpz restore "$id" 2>&1)
  rc=$?
  assert_eq 1 "$rc" "$label is refused"
  assert_contains "$output" "$pattern" "$label reports the preflight refusal"
  assert_eq 'unsafe live marker' "$(<"$UNSAFE_HOME/.zshrc")" \
    "$label leaves the live startup file unchanged"
  assert_eq '' "$(find "$UNSAFE_SNAPSHOTS" -maxdepth 1 -name "*-auto-before-restore-of-$id" -print)" \
    "$label fails before the pre-restore snapshot"
  assert_file_absent "$dest" "$label writes no destination"
}
unsafe_special_case unsafe-rel '../escape-fifo' \
  "$UNSAFE_CONFIG/my-perfect-zsh/bad-rel-fifo" p 600 \
  'unsafe special name' 'an unsafe special rel path'
unsafe_special_case unsafe-type 'local/bad-type-fifo' \
  "$UNSAFE_CONFIG/my-perfect-zsh/bad-type-fifo" x 600 \
  'invalid special type' 'an invalid special type'
unsafe_special_case unsafe-mode 'local/bad-mode-fifo' \
  "$UNSAFE_CONFIG/my-perfect-zsh/bad-mode-fifo" p 999 \
  'invalid mode' 'an invalid special mode'
unsafe_special_case unsafe-outside 'local/bad-outside-fifo' \
  "$UNSAFE_OUTSIDE/bad-outside-fifo" p 600 \
  'refusing to write outside the managed roots' \
  'a special destination outside the managed roots'

# Steam 20: manifests may only target the exact snapshot file paths or the
# known snapshot trees. Every refusal happens in preflight, before the
# pre-restore guard snapshot and before any live write.
GUARD_HOME="$TEMP_ROOT/guard-home"
GUARD_CONFIG="$TEMP_ROOT/guard-xdg/config"
GUARD_STATE="$TEMP_ROOT/guard-xdg/state"
GUARD_DATA="$TEMP_ROOT/guard-xdg/data"
GUARD_CACHE="$TEMP_ROOT/guard-xdg/cache"
GUARD_SNAPSHOTS="$GUARD_STATE/my-perfect-zsh/snapshots"
mkdir -p "$GUARD_HOME/Documents" "$GUARD_CONFIG/atuin" \
  "$GUARD_CONFIG/my-perfect-zsh" "$GUARD_CONFIG/other" "$GUARD_STATE/zsh" \
  "$GUARD_DATA" "$GUARD_CACHE/other"
printf 'guard live zshrc\n' >"$GUARD_HOME/.zshrc"
printf 'guard bashrc\n' >"$GUARD_HOME/.bashrc"
printf 'guard document\n' >"$GUARD_HOME/Documents/note.txt"
printf 'guard history\n' >"$GUARD_STATE/zsh/history"
run_guard_mpz() {
  HOME="$GUARD_HOME" XDG_CONFIG_HOME="$GUARD_CONFIG" \
    XDG_STATE_HOME="$GUARD_STATE" XDG_DATA_HOME="$GUARD_DATA" \
    XDG_CACHE_HOME="$GUARD_CACHE" "$MPZ" "$@" 2>&1
}
guard_manifest() {
  local snap="$1"
  printf 'tree\tatuin-config\t%s\ntree\tlocal\t%s\n' \
    "$GUARD_CONFIG/atuin" "$GUARD_CONFIG/my-perfect-zsh" >"$snap/manifest"
}
guard_refusal_case() {
  local id="$1" label="$2" pattern="$3"
  local before after output rc
  before=$(find "$GUARD_SNAPSHOTS" -mindepth 1 -maxdepth 1 | wc -l)
  output=$(run_guard_mpz restore "$id" 2>&1)
  rc=$?
  after=$(find "$GUARD_SNAPSHOTS" -mindepth 1 -maxdepth 1 | wc -l)
  assert_eq 1 "$rc" "$label is refused"
  assert_contains "$output" "$pattern" "$label reports the preflight refusal"
  assert_eq "$before" "$after" "$label leaves the snapshot count unchanged"
  assert_eq '' "$(find "$GUARD_SNAPSHOTS" -maxdepth 1 -name "*-auto-before-restore-of-$id" -print)" \
    "$label fails before the pre-restore snapshot"
  assert_eq 'guard live zshrc' "$(<"$GUARD_HOME/.zshrc")" \
    "$label leaves the live startup file unchanged"
  assert_eq 'guard bashrc' "$(<"$GUARD_HOME/.bashrc")" \
    "$label leaves the unmanaged home file unchanged"
  assert_eq 'guard history' "$(<"$GUARD_STATE/zsh/history")" \
    "$label leaves the live history file unchanged"
  assert_eq 'guard document' "$(<"$GUARD_HOME/Documents/note.txt")" \
    "$label leaves the arbitrary home directory unchanged"
}

BAD_FILE_HOME_SNAP="$GUARD_SNAPSHOTS/bad-owned-file"
mkdir -p "$BAD_FILE_HOME_SNAP/files/shell"
printf 'hostile bashrc\n' >"$BAD_FILE_HOME_SNAP/files/shell/.bashrc"
guard_manifest "$BAD_FILE_HOME_SNAP"
printf 'file\tshell/.bashrc\t%s\t644\t%s\n' "$GUARD_HOME/.bashrc" \
  "$(sha256sum <"$BAD_FILE_HOME_SNAP/files/shell/.bashrc" | cut -d' ' -f1)" \
  >>"$BAD_FILE_HOME_SNAP/manifest"
guard_refusal_case bad-owned-file \
  'an owned file destination outside the snapshot paths' \
  'outside the allowed snapshot paths'

BAD_FILE_DOCS_SNAP="$GUARD_SNAPSHOTS/bad-home-subdir-file"
mkdir -p "$BAD_FILE_DOCS_SNAP/files/shell"
printf 'hostile document\n' >"$BAD_FILE_DOCS_SNAP/files/shell/note.txt"
guard_manifest "$BAD_FILE_DOCS_SNAP"
printf 'file\tshell/note.txt\t%s\t644\t%s\n' "$GUARD_HOME/Documents/note.txt" \
  "$(sha256sum <"$BAD_FILE_DOCS_SNAP/files/shell/note.txt" | cut -d' ' -f1)" \
  >>"$BAD_FILE_DOCS_SNAP/manifest"
guard_refusal_case bad-home-subdir-file \
  'a file under an arbitrary home subdirectory' \
  'outside the allowed snapshot paths'

BAD_FILE_TRAVERSE_SNAP="$GUARD_SNAPSHOTS/bad-tree-traversal"
mkdir -p "$BAD_FILE_TRAVERSE_SNAP/files/shell"
printf 'hostile traversal\n' >"$BAD_FILE_TRAVERSE_SNAP/files/shell/escape.txt"
guard_manifest "$BAD_FILE_TRAVERSE_SNAP"
printf 'file\tshell/escape.txt\t%s\t644\t%s\n' \
  "$GUARD_CONFIG/my-perfect-zsh/../other/escape.txt" \
  "$(sha256sum <"$BAD_FILE_TRAVERSE_SNAP/files/shell/escape.txt" | cut -d' ' -f1)" \
  >>"$BAD_FILE_TRAVERSE_SNAP/manifest"
guard_refusal_case bad-tree-traversal \
  'a file that traverses out of a declared tree' \
  'outside the allowed snapshot paths'
assert_file_absent "$GUARD_CONFIG/other/escape.txt" \
  'the refused tree traversal wrote no file'

BAD_SYMLINK_SNAP="$GUARD_SNAPSHOTS/bad-symlink-dir"
mkdir -p "$BAD_SYMLINK_SNAP/files"
guard_manifest "$BAD_SYMLINK_SNAP"
printf 'symlink\tlocal/escape-link\t%s\t%s\n' \
  "$GUARD_CONFIG/other/escape-link" "$GUARD_HOME/.bashrc" \
  >>"$BAD_SYMLINK_SNAP/manifest"
guard_refusal_case bad-symlink-dir \
  'a symlink under an undeclared config directory' \
  'symlink destination outside the declared trees'
assert_file_absent "$GUARD_CONFIG/other/escape-link" \
  'the refused symlink under the config directory was not created'

BAD_SPECIAL_SNAP="$GUARD_SNAPSHOTS/bad-special-dir"
mkdir -p "$BAD_SPECIAL_SNAP/files"
guard_manifest "$BAD_SPECIAL_SNAP"
printf 'special\tlocal/escape-fifo\t%s\tp\t600\n' \
  "$GUARD_CACHE/other/escape-fifo" >>"$BAD_SPECIAL_SNAP/manifest"
guard_refusal_case bad-special-dir \
  'a special entry under an undeclared cache directory' \
  'special destination outside the declared trees'
assert_file_absent "$GUARD_CACHE/other/escape-fifo" \
  'the refused special entry under the cache directory was not created'

BAD_TREE_HOME_SNAP="$GUARD_SNAPSHOTS/bad-tree-home"
mkdir -p "$BAD_TREE_HOME_SNAP/files"
printf 'tree\tlocal\t%s\n' "$GUARD_HOME/Documents" >"$BAD_TREE_HOME_SNAP/manifest"
guard_refusal_case bad-tree-home \
  'a tree rooted at an arbitrary home directory' \
  'declares an unsupported tree'

BAD_TREE_CONFIG_SNAP="$GUARD_SNAPSHOTS/bad-tree-config"
mkdir -p "$BAD_TREE_CONFIG_SNAP/files"
printf 'tree\tatuin-config\t%s\n' "$GUARD_CONFIG/other" \
  >"$BAD_TREE_CONFIG_SNAP/manifest"
guard_refusal_case bad-tree-config \
  'a tree rooted at an arbitrary config directory' \
  'declares an unsupported tree'

BAD_TREE_PAIR_SNAP="$GUARD_SNAPSHOTS/bad-tree-pairing"
mkdir -p "$BAD_TREE_PAIR_SNAP/files"
printf 'tree\tlocal\t%s\n' "$GUARD_CONFIG/atuin" >"$BAD_TREE_PAIR_SNAP/manifest"
guard_refusal_case bad-tree-pairing \
  'a tree whose name does not match its destination' \
  'declares an unsupported tree'

BAD_TREE_REL_SNAP="$GUARD_SNAPSHOTS/bad-tree-rel"
mkdir -p "$BAD_TREE_REL_SNAP/files"
printf 'tree\t../local\t%s\n' "$GUARD_CONFIG/my-perfect-zsh" \
  >"$BAD_TREE_REL_SNAP/manifest"
guard_refusal_case bad-tree-rel \
  'a tree with an unsafe name' \
  'unsafe tree name'

# A snapshot made with --with-atuin-db must restore its atuin-db tree even
# when the restoring invocation does not pass the flag.
ATUINDB_HOME="$TEMP_ROOT/atuindb-home"
ATUINDB_CONFIG="$TEMP_ROOT/atuindb-xdg/config"
ATUINDB_STATE="$TEMP_ROOT/atuindb-xdg/state"
ATUINDB_DATA="$TEMP_ROOT/atuindb-xdg/data"
ATUINDB_CACHE="$TEMP_ROOT/atuindb-xdg/cache"
ATUINDB_SNAPSHOTS="$ATUINDB_STATE/my-perfect-zsh/snapshots"
ATUINDB_TREE="$ATUINDB_DATA/atuin"
mkdir -p "$ATUINDB_HOME" "$ATUINDB_CONFIG" "$ATUINDB_STATE/zsh" \
  "$ATUINDB_TREE" "$ATUINDB_CACHE"
printf '# atuindb home\n' >"$ATUINDB_HOME/.zshrc"
printf 'db old\n' >"$ATUINDB_TREE/history.db"
printf 'post base\n' >"$ATUINDB_TREE/keep-me"
printf 'history old\n' >"$ATUINDB_STATE/zsh/history"
run_atuindb_mpz() {
  HOME="$ATUINDB_HOME" XDG_CONFIG_HOME="$ATUINDB_CONFIG" \
    XDG_STATE_HOME="$ATUINDB_STATE" XDG_DATA_HOME="$ATUINDB_DATA" \
    XDG_CACHE_HOME="$ATUINDB_CACHE" "$MPZ" "$@" 2>&1
}
run_atuindb_mpz snapshot --with-atuin-db --label db >/dev/null 2>&1
assert_eq 0 "$?" 'a snapshot with --with-atuin-db exits successfully'
ATUINDB_SNAP_ID=$(ls "$ATUINDB_SNAPSHOTS" 2>/dev/null | head -1)
assert_eq 1 \
  "$(awk -F'\t' '$1 == "tree" && $2 == "atuin-db" { n++ } END { print n + 0 }' "$ATUINDB_SNAPSHOTS/$ATUINDB_SNAP_ID/manifest")" \
  'the snapshot records the atuin-db tree'
printf 'db mutated\n' >"$ATUINDB_TREE/history.db"
rm -f -- "$ATUINDB_TREE/keep-me"
printf 'post new\n' >"$ATUINDB_TREE/post-new"
ATUINDB_RESTORE=$(run_atuindb_mpz restore "$ATUINDB_SNAP_ID")
assert_eq 0 "$?" 'a snapshot with atuin-db restores without --with-atuin-db'
assert_eq 'db old' "$(<"$ATUINDB_TREE/history.db")" \
  'the atuin-db file is restored without --with-atuin-db'
assert_eq 'post base' "$(<"$ATUINDB_TREE/keep-me")" \
  'a deleted atuin-db file is recreated without --with-atuin-db'
assert_file_absent "$ATUINDB_TREE/post-new" \
  'the atuin-db tree is pruned without --with-atuin-db'

# Steam 21: `restore show` lists the concrete prune targets it would remove and
# mirrors restore's skip rules for missing or symlinked tree roots.
SHOW_PRUNE_HOME="$TEMP_ROOT/show-prune-home"
SHOW_PRUNE_CONFIG="$TEMP_ROOT/show-prune-xdg/config"
SHOW_PRUNE_STATE="$TEMP_ROOT/show-prune-xdg/state"
SHOW_PRUNE_DATA="$TEMP_ROOT/show-prune-xdg/data"
SHOW_PRUNE_CACHE="$TEMP_ROOT/show-prune-xdg/cache"
SHOW_PRUNE_SNAPSHOTS="$SHOW_PRUNE_STATE/my-perfect-zsh/snapshots"
SHOW_PRUNE_TREE="$SHOW_PRUNE_CONFIG/my-perfect-zsh"
SHOW_PRUNE_ATUIN="$SHOW_PRUNE_CONFIG/atuin"
SHOW_PRUNE_DB="$SHOW_PRUNE_DATA/atuin"
SHOW_PRUNE_OUTSIDE="$TEMP_ROOT/show-prune-outside"
mkdir -p "$SHOW_PRUNE_HOME" "$SHOW_PRUNE_TREE/local.d" \
  "$SHOW_PRUNE_ATUIN" "$SHOW_PRUNE_DB" "$SHOW_PRUNE_STATE/zsh" \
  "$SHOW_PRUNE_CACHE" "$SHOW_PRUNE_OUTSIDE"
printf '# show prune home\n' >"$SHOW_PRUNE_HOME/.zshrc"
printf 'typeset -g SHOW_PRUNE=1\n' >"$SHOW_PRUNE_TREE/local.d/10-keep.zsh"
printf 'key = "value"\n' >"$SHOW_PRUNE_ATUIN/config.toml"
printf 'db\n' >"$SHOW_PRUNE_DB/history.db"
printf 'history\n' >"$SHOW_PRUNE_STATE/zsh/history"
printf 'outside symlink target\n' >"$SHOW_PRUNE_OUTSIDE/target"
run_show_prune_mpz() {
  HOME="$SHOW_PRUNE_HOME" XDG_CONFIG_HOME="$SHOW_PRUNE_CONFIG" \
    XDG_STATE_HOME="$SHOW_PRUNE_STATE" XDG_DATA_HOME="$SHOW_PRUNE_DATA" \
    XDG_CACHE_HOME="$SHOW_PRUNE_CACHE" "$MPZ" "$@" 2>&1
}
run_show_prune_mpz snapshot --with-atuin-db --label prune-show >/dev/null 2>&1
assert_eq 0 "$?" 'the snapshot for the prune preview exits successfully'
SHOW_PRUNE_SNAP_ID=$(ls "$SHOW_PRUNE_SNAPSHOTS" 2>/dev/null | head -1)
POST_SHOW_FILE="$SHOW_PRUNE_TREE/local.d/post file.zsh"
POST_SHOW_NEWLINE="$SHOW_PRUNE_TREE/local.d/post"$'\n'"file.zsh"
POST_SHOW_LINK="$SHOW_PRUNE_TREE/local.d/post-link"
POST_SHOW_FIFO="$SHOW_PRUNE_TREE/local.d/post-fifo"
printf 'post file\n' >"$POST_SHOW_FILE"
printf 'post newline\n' >"$POST_SHOW_NEWLINE"
ln -s -- "$SHOW_PRUNE_OUTSIDE/target" "$POST_SHOW_LINK"
mkfifo -- "$POST_SHOW_FIFO"
SHOW_PRUNE_OUTPUT=$(run_show_prune_mpz restore show "$SHOW_PRUNE_SNAP_ID")
assert_eq 0 "$?" 'restore show with prune targets exits successfully'
assert_contains "$SHOW_PRUNE_OUTPUT" "$POST_SHOW_FILE" \
  'restore show lists a post-snapshot file as a prune target'
assert_contains "$SHOW_PRUNE_OUTPUT" "$POST_SHOW_NEWLINE" \
  'restore show lists a post-snapshot file with a newline as a prune target'
assert_contains "$SHOW_PRUNE_OUTPUT" "$POST_SHOW_LINK" \
  'restore show lists a post-snapshot symlink as a prune target'
assert_contains "$SHOW_PRUNE_OUTPUT" "$POST_SHOW_FIFO" \
  'restore show lists a post-snapshot FIFO as a prune target'
assert_contains "$SHOW_PRUNE_OUTPUT" 'nothing extra to prune' \
  'restore show reports no prune targets for a clean tree'
if [[ "$SHOW_PRUNE_OUTPUT" != *"$SHOW_PRUNE_OUTSIDE/target"* ]]; then
  pass 'restore show does not follow a post-snapshot symlink into its target'
else
  fail 'restore show does not follow a post-snapshot symlink into its target'
fi
rm -rf -- "$SHOW_PRUNE_DB"
SHOW_PRUNE_MISSING=$(run_show_prune_mpz restore show "$SHOW_PRUNE_SNAP_ID")
assert_eq 0 "$?" 'restore show with a missing tree root exits successfully'
assert_contains "$SHOW_PRUNE_MISSING" 'prune skipped: destination does not exist' \
  'restore show reports a missing tree root is skipped'
rm -rf -- "$SHOW_PRUNE_ATUIN"
mkdir -p "$SHOW_PRUNE_OUTSIDE/atuin"
printf 'outside entry\n' >"$SHOW_PRUNE_OUTSIDE/atuin/outside-entry"
ln -s -- "$SHOW_PRUNE_OUTSIDE/atuin" "$SHOW_PRUNE_ATUIN"
SHOW_PRUNE_SYMLINK_ROOT=$(run_show_prune_mpz restore show "$SHOW_PRUNE_SNAP_ID")
assert_eq 0 "$?" 'restore show with a symlinked tree root exits successfully'
assert_contains "$SHOW_PRUNE_SYMLINK_ROOT" \
  'prune skipped: destination is a symlink, not a real directory' \
  'restore show reports a symlinked tree root is not a real directory'
if [[ "$SHOW_PRUNE_SYMLINK_ROOT" != *"$SHOW_PRUNE_OUTSIDE/atuin/outside-entry"* ]]; then
  pass 'restore show does not traverse a symlinked tree root'
else
  fail 'restore show does not traverse a symlinked tree root'
fi
assert_contains "$SHOW_PRUNE_SYMLINK_ROOT" 'captured: 1 files, 0 symlinks, 0 special entries' \
  'restore show keeps the captured tree counts after prune preview changes'

print -r -- "mpz: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
