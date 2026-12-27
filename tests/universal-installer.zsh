#!/usr/bin/env zsh
# Regression tests for the universal installer (scripts/installer).
#
# Every case runs the installer with a sandbox HOME and XDG tree, with the
# system package manager and the vendored checkouts disabled, so a test can
# never touch the developer's real configuration or the network.

set -u

ROOT=${0:A:h:h}
INSTALLER="$ROOT/scripts/installer"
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
  local expected="$1" actual="$2" message="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$message"
  else
    fail "$message (expected '$expected', got '$actual')"
  fi
}

assert_contains() {
  local haystack="$1" needle="$2" message="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (missing '$needle')"
  fi
}

assert_not_contains() {
  local haystack="$1" needle="$2" message="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (unexpected '$needle')"
  fi
}

assert_file_not_contains() {
  local file="$1" needle="$2" message="$3"
  if [[ ! -r "$file" ]]; then
    pass "$message"
  elif [[ "$(<"$file")" != *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (unexpected '$needle')"
  fi
}

assert_file_contains() {
  local file="$1" needle="$2" message="$3"
  if [[ -r "$file" ]] && [[ "$(<"$file")" == *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message"
  fi
}

assert_file_absent() {
  local file="$1" message="$2"
  if [[ -e "$file" || -L "$file" ]]; then
    fail "$message ($file exists)"
  else
    pass "$message"
  fi
}

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-universal-installer.XXXXXX") || exit 1
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

# A sandbox HOME with a realistic existing configuration to migrate.
fixture_home() {
  local root="$1"
  mkdir -p "$root/home" "$root/xdg"
  cat >"$root/home/.zshrc" <<'EOF'
# my old configuration
export EDITOR=code-migrated
export MPZ_MIGRATED_MARKER=from-old
export HISTFILE=/tmp/custom-history
export SAVEHIST=987
alias ll='ls -la-migrated'
alias gs='git status-migrated'
setopt AUTO_CD
bindkey -M vicmd '^X^T' transpose-words
bindkey -M menuselect '^X^N' accept-and-hold
bindkey '^R' backward-word
bindkey -M emacs '^R' backward-word
bindkey '\ec' my-widget
bindkey '/' insert-slash
bindkey -M emacs '/' emacs-slash
bindkey -M vicmd '/' vicmd-slash
bindkey -M emacs '^T' other-widget
bindkey -s '^I' 'echo replaced'
bindkey -r '^R'
bindkey -r '^X^T'
bindkey -v '^[[A' up-history
# a comment mentioning bindkey '^R' must never be read as a binding
my_func() { print -r -- migrated-function; }
eval "$(some-init-evaluated)"
[ -f ~/.other ] && source ~/.other
EOF
}

run_installer() {
  local root="$1"
  shift
  HOME="$root/home" \
    ZDOTDIR="$root/home" \
    XDG_CONFIG_HOME="$root/xdg" \
    XDG_CACHE_HOME="$root/xdg-cache" \
    XDG_STATE_HOME="$root/xdg-state" \
    XDG_DATA_HOME="$root/xdg-data" \
    "$INSTALLER" \
    --no-system-deps \
    --no-vendor \
    "$@" \
    2>&1
}

CASE_ROOT="$TEMP_ROOT/migration"
fixture_home "$CASE_ROOT"
mkdir -p "$CASE_ROOT/xdg" "$CASE_ROOT/xdg-cache" "$CASE_ROOT/xdg-state" "$CASE_ROOT/xdg-data"

MIGRATION_OUTPUT=$(run_installer "$CASE_ROOT" --yes --migration replace-plus-all)
MIGRATION_RC=$?
assert_eq 0 "$MIGRATION_RC" 'replace-plus-all migration succeeds'
assert_contains "$MIGRATION_OUTPUT" 'backed up' 'migration reports the backup'
assert_contains "$MIGRATION_OUTPUT" 'migrated settings written' 'migration reports the migrated file'
assert_contains "$MIGRATION_OUTPUT" \
  'migration = replace + keybinds + aliases/exports/options' \
  'replace-plus-all label names aliases, exports, and options'

MIGRATED="$CASE_ROOT/xdg/my-perfect-zsh/local.d/10-migrated.zsh"
assert_file_contains "$MIGRATED" 'export EDITOR=code-migrated' \
  'migrated file carries exports'
assert_file_contains "$MIGRATED" 'export HISTFILE=/tmp/custom-history' \
  'migrated file carries the custom HISTFILE'
assert_file_contains "$MIGRATED" "alias gs='git status-migrated'" 'migrated file carries aliases'
assert_file_contains "$MIGRATED" 'bindkey' 'migrated file carries bindkeys'
ZSH_BIN=$(command -v zsh)
if zsh -n "$MIGRATED" 2>/dev/null; then
  pass 'migrated file is syntactically valid Zsh'
else
  fail 'migrated file is syntactically valid Zsh'
fi

# Evaluated and conditional lines are settings-unsafe and must be dropped.
assert_not_contains "$(<"$MIGRATED")" 'eval ' \
  'migrated file drops eval lines that would run at migration time'
assert_not_contains "$(<"$MIGRATED")" 'source ~/.other' \
  'migrated file drops conditional source lines'

# Bindkeys the published keymap owns are dropped from the migrated file and
# reported, in every spelling: bare, keymap-qualified, and escape-prefixed.
assert_not_contains "$(<"$MIGRATED")" "bindkey '^R' backward-word" \
  'bare reserved bindkey is not written as a dead binding'
assert_not_contains "$(<"$MIGRATED")" "bindkey -M emacs '^R' backward-word" \
  'keymap-qualified reserved bindkey is not written as a dead binding'
assert_not_contains "$(<"$MIGRATED")" "bindkey '\\\\ec' my-widget" \
  'escape-prefixed reserved bindkey is not written as a dead binding'
# '/' is owned by keys.zsh in vicmd only. A binding in emacs or viins must be
# migrated, because the published keymap never touches that keymap's '/'.
assert_file_contains "$MIGRATED" "bindkey '/' insert-slash" \
  "bare '/' binding migrates: the keymap it writes is not clobbered"
assert_file_contains "$MIGRATED" "bindkey -M emacs '/' emacs-slash" \
  "an emacs '/' binding migrates: keys.zsh owns '/' only in vicmd"
assert_not_contains "$(<"$MIGRATED")" "bindkey -M vicmd '/' vicmd-slash" \
  "a vicmd '/' binding is dropped: the published keymap owns it"
assert_contains "$MIGRATION_OUTPUT" "'/' in the vicmd keymap" \
  'the clash report names the keymap that owns the sequence'
assert_not_contains "$MIGRATION_OUTPUT" "'/' in the emacs keymap" \
  'a sequence reserved in one keymap is not reported for another'
assert_not_contains "$(<"$MIGRATED")" "bindkey -M emacs '^T' other-widget" \
  'keymap-qualified reserved bindkey is not written as a dead binding'
assert_not_contains "$(<"$MIGRATED")" "bindkey -s '^I' 'echo replaced'" \
  'string-form reserved bindkey is not written as a dead binding'
assert_not_contains "$(<"$MIGRATED")" "bindkey -r '^R'" \
  'unbind of a reserved key is not written as a dead binding'
assert_not_contains "$(<"$MIGRATED")" "bindkey -v '^[[A' up-history" \
  'valueless-flag reserved bindkey is not written as a dead binding'
assert_file_contains "$MIGRATED" "bindkey -M vicmd '^X^T' transpose-words" \
  'migrated file keeps a non-reserved bindkey'
assert_file_contains "$MIGRATED" "bindkey -M menuselect '^X^N' accept-and-hold" \
  'menuselect bindkey migrates without aborting'
assert_not_contains "$MIGRATION_OUTPUT" 'menuselect keymap' \
  'menuselect bindkey is never reported as a reserved-key clash'
assert_file_not_contains "$MIGRATED" 'my-widget' \
  'widget bound to a reserved sequence does not appear in the migrated file'
assert_file_not_contains "$MIGRATED" 'echo replaced' \
  'replacement string of a reserved binding does not appear in the migrated file'

assert_eq 600 "$(stat -c '%a' "$MIGRATED")" 'migrated file has mode 600'

# The startup file is relinked to the repository.
assert_eq 'symbolic link' "$(stat -c '%F' "$CASE_ROOT/home/.zshrc")" \
  'migration relinks ~/.zshrc'
assert_eq "$(readlink -- "$CASE_ROOT/home/.zshrc")" "$ROOT/.zshrc" \
  'migrated ~/.zshrc points at the repository'

# A bindkey for a key the published keymap owns is reported, not written.
assert_contains "$MIGRATION_OUTPUT" 'was not migrated' \
  'reserved-key clashes are reported'
assert_contains "$MIGRATION_OUTPUT" "'^R'" \
  'the clash report names the bare reserved sequence'
assert_contains "$MIGRATION_OUTPUT" "'\\ec'" \
  'the clash report names the escape-prefixed reserved sequence'
assert_not_contains "$MIGRATION_OUTPUT" "'^X^T' was not migrated" \
  'a non-reserved bindkey is never reported as a clash'

# Rollback still works after an installer migration.
ROLLBACK_OUTPUT=$(HOME="$CASE_ROOT/home" \
  ZDOTDIR="$CASE_ROOT/home" \
  XDG_CONFIG_HOME="$CASE_ROOT/xdg" \
  XDG_CACHE_HOME="$CASE_ROOT/xdg-cache" \
  XDG_STATE_HOME="$CASE_ROOT/xdg-state" \
  XDG_DATA_HOME="$CASE_ROOT/xdg-data" \
  zsh "$ROOT/scripts/uninstall" 2>&1)
assert_contains "$ROLLBACK_OUTPUT" 'restored' 'uninstall restores after migration'
assert_contains "$(grep -E 'EDITOR|alias ll' "$CASE_ROOT/home/.zshrc" 2>/dev/null)" \
  'code-migrated' 'rollback restores the original configuration content'

# --- replace mode: no carry-over file at all -------------------------------
KEEP_ROOT="$TEMP_ROOT/replace"
fixture_home "$KEEP_ROOT"
mkdir -p "$KEEP_ROOT/xdg" "$KEEP_ROOT/xdg-cache" "$KEEP_ROOT/xdg-state" "$KEEP_ROOT/xdg-data"
REPLACE_OUTPUT=$(run_installer "$KEEP_ROOT" --yes --migration replace)
assert_eq 0 "$?" 'replace migration succeeds'
assert_file_absent "$KEEP_ROOT/xdg/my-perfect-zsh/local.d/10-migrated.zsh" \
  'replace mode writes no migrated file'
assert_eq "$(readlink -- "$KEEP_ROOT/home/.zshrc")" "$ROOT/.zshrc" \
  'replace mode relinks ~/.zshrc'

# --- the mpz command is created in every mode ------------------------------
assert_eq "$(readlink -- "$KEEP_ROOT/home/.local/bin/mpz")" "$ROOT/scripts/mpz" \
  'the installer creates the mpz command link'
assert_contains "$REPLACE_OUTPUT" 'linked' 'the installer reports the command link'

# --- keep mode: startup files are never touched ----------------------------
KEEP2_ROOT="$TEMP_ROOT/keep"
fixture_home "$KEEP2_ROOT"
mkdir -p "$KEEP2_ROOT/xdg" "$KEEP2_ROOT/xdg-cache" "$KEEP2_ROOT/xdg-state" "$KEEP2_ROOT/xdg-data"
KEEP_BEFORE=$(cksum <"$KEEP2_ROOT/home/.zshrc")
KEEP_OUTPUT=$(run_installer "$KEEP2_ROOT" --yes --migration keep)
KEEP_AFTER=$(cksum <"$KEEP2_ROOT/home/.zshrc")
assert_eq "$KEEP_BEFORE" "$KEEP_AFTER" 'keep mode leaves ~/.zshrc unchanged'
assert_eq 'regular file' "$(stat -c '%F' "$KEEP2_ROOT/home/.zshrc")" \
  'keep mode never replaces ~/.zshrc with a symlink'
assert_eq "$(readlink -- "$KEEP2_ROOT/home/.local/bin/mpz")" "$ROOT/scripts/mpz" \
  'keep mode still creates the mpz command link'

# --- --config must match the directory the runtime reads -------------------
BAD_CONFIG_OUTPUT=$(run_installer "$TEMP_ROOT/migration" --yes \
  --config "$TEMP_ROOT/elsewhere")
assert_contains "$BAD_CONFIG_OUTPUT" '--config must be the directory the runtime reads' \
  'a --config path the runtime would ignore is rejected'

# --- Re-running the installer over its own startup links --------------------
#
# A second run must recognize the symlinks it created instead of backing them
# up as if they were user configuration, and uninstall must then remove them.
RERUN_ROOT="$TEMP_ROOT/rerun"
mkdir -p "$RERUN_ROOT/home" "$RERUN_ROOT/xdg" "$RERUN_ROOT/xdg-cache" \
  "$RERUN_ROOT/xdg-state" "$RERUN_ROOT/xdg-data"
RERUN_FIRST=$(run_installer "$RERUN_ROOT" --yes --migration replace)
assert_eq 0 "$?" 'fresh install succeeds without existing startup files'
assert_eq "$ROOT/.zshrc" "$(readlink -- "$RERUN_ROOT/home/.zshrc")" \
  'fresh install links ~/.zshrc'
assert_eq "$ROOT/.zshenv" "$(readlink -- "$RERUN_ROOT/home/.zshenv")" \
  'fresh install links ~/.zshenv'
RERUN_SECOND=$(run_installer "$RERUN_ROOT" --yes --migration replace)
assert_eq 0 "$?" 'second installer run over its own links succeeds'
assert_contains "$RERUN_SECOND" 'already links to this repository' \
  'second run recognizes its own startup links'
assert_not_contains "$RERUN_SECOND" 'backed up' \
  'second run does not back up its own startup links'
typeset -a RERUN_BACKUPS
RERUN_BACKUPS=("$RERUN_ROOT/home"/.zshrc.pre-mpz*(N)
  "$RERUN_ROOT/home"/.zshenv.pre-mpz*(N)
  "$RERUN_ROOT/home"/.my-perfect-zsh-backup-*(N))
assert_eq 0 "${#RERUN_BACKUPS[@]}" \
  'second run creates no startup backup files or directories'
assert_file_absent "$RERUN_ROOT/xdg/my-perfect-zsh/rollback-.zshrc-path" \
  'second run records no rollback path for ~/.zshrc'
assert_file_absent "$RERUN_ROOT/xdg/my-perfect-zsh/rollback-.zshenv-path" \
  'second run records no rollback path for ~/.zshenv'
RERUN_UNINSTALL=$(HOME="$RERUN_ROOT/home" \
  ZDOTDIR="$RERUN_ROOT/home" \
  XDG_CONFIG_HOME="$RERUN_ROOT/xdg" \
  XDG_CACHE_HOME="$RERUN_ROOT/xdg-cache" \
  XDG_STATE_HOME="$RERUN_ROOT/xdg-state" \
  XDG_DATA_HOME="$RERUN_ROOT/xdg-data" \
  zsh "$ROOT/scripts/uninstall" 2>&1)
assert_eq 0 "$?" 'uninstall after a reinstall succeeds'
assert_file_absent "$RERUN_ROOT/home/.zshrc" \
  'uninstall after a reinstall removes the ~/.zshrc link'
assert_file_absent "$RERUN_ROOT/home/.zshenv" \
  'uninstall after a reinstall removes the ~/.zshenv link'

# --- non-interactive mode without --yes requires --migration ---------------
NO_MIGRATION_ROOT="$TEMP_ROOT/no-migration"
fixture_home "$NO_MIGRATION_ROOT"
mkdir -p "$NO_MIGRATION_ROOT/xdg" "$NO_MIGRATION_ROOT/xdg-cache" \
  "$NO_MIGRATION_ROOT/xdg-state" "$NO_MIGRATION_ROOT/xdg-data"
NO_MIGRATION_BEFORE=$(cksum <"$NO_MIGRATION_ROOT/home/.zshrc")
NO_MIGRATION_OUTPUT=$(run_installer "$NO_MIGRATION_ROOT")
NO_MIGRATION_RC=$?
assert_eq 1 "$NO_MIGRATION_RC" \
  'non-interactive run without --yes or --migration fails closed'
assert_contains "$NO_MIGRATION_OUTPUT" \
  'non-interactive install requires --migration MODE or --yes' \
  'fail-closed error explains the required flag'
assert_eq "$NO_MIGRATION_BEFORE" "$(cksum <"$NO_MIGRATION_ROOT/home/.zshrc")" \
  'fail-closed run leaves the startup file untouched'

# --- --allow-version-drift and package-manager resilience -------------------
#
# These cases copy scripts/installer into a sandbox root with a fake
# scripts/install, so the real scripts/install and the host package manager are
# never invoked. Package-manager behavior is exercised through fake executables
# on a private PATH and an os-release fixture.
sandbox_installer_root() {
  local root="$1"
  mkdir -p "$root/scripts" "$root/home" \
    "$root/xdg" "$root/xdg-cache" "$root/xdg-state" "$root/xdg-data"
  cp -- "$INSTALLER" "$root/scripts/installer"
  chmod +x "$root/scripts/installer"
}

write_fake_install() {
  local root="$1"
  cat >"$root/scripts/install" <<'EOF'
#!/usr/bin/env sh
printf 'invoked:%s\n' "$*" >> "${MPZ_FAKE_INSTALL_LOG:?}"
exit 0
EOF
  chmod +x "$root/scripts/install"
}

sandbox_run() {
  local root="$1" os_release="$2" path_prefix="$3"
  shift 3
  env \
    HOME="$root/home" \
    ZDOTDIR="$root/home" \
    XDG_CONFIG_HOME="$root/xdg" \
    XDG_CACHE_HOME="$root/xdg-cache" \
    XDG_STATE_HOME="$root/xdg-state" \
    XDG_DATA_HOME="$root/xdg-data" \
    MPZ_FAKE_INSTALL_LOG="$root/install.log" \
    MPZ_OS_RELEASE="$os_release" \
    PATH="${path_prefix:+$path_prefix:}$PATH" \
    "$root/scripts/installer" "$@" 2>&1
}

HELP_OUTPUT=$("$INSTALLER" --help 2>&1)
assert_eq 0 "$?" 'installer --help succeeds'
assert_contains "$HELP_OUTPUT" '--allow-version-drift' \
  'usage documents --allow-version-drift'
assert_contains "$HELP_OUTPUT" 'aliases, bindkeys, exports,' \
  'usage documents the implemented replace-plus-all carry-over'
assert_not_contains "$HELP_OUTPUT" 'functions' \
  'usage does not claim function migration'
assert_contains "$HELP_OUTPUT" 'non-interactive run requires an' \
  'usage states that non-interactive runs require --migration unless --yes'

# Explicit flag: forwarded in both scripts/install invocation modes.
DRIFT_ROOT="$TEMP_ROOT/drift-explicit"
sandbox_installer_root "$DRIFT_ROOT"
write_fake_install "$DRIFT_ROOT"
DRIFT_OUTPUT=$(sandbox_run "$DRIFT_ROOT" '' '' \
  --no-system-deps --yes --migration replace --allow-version-drift)
assert_eq 0 "$?" 'installer accepts --allow-version-drift'
assert_file_contains "$DRIFT_ROOT/install.log" '--allow-version-drift' \
  'replace mode forwards explicit --allow-version-drift to scripts/install'
assert_file_not_contains "$DRIFT_ROOT/install.log" '--no-link' \
  'replace mode invokes scripts/install without --no-link'

KEEP_DRIFT_ROOT="$TEMP_ROOT/drift-explicit-keep"
sandbox_installer_root "$KEEP_DRIFT_ROOT"
write_fake_install "$KEEP_DRIFT_ROOT"
KEEP_DRIFT_OUTPUT=$(sandbox_run "$KEEP_DRIFT_ROOT" '' '' \
  --no-system-deps --yes --migration keep --allow-version-drift)
assert_eq 0 "$?" 'keep mode accepts --allow-version-drift'
assert_file_contains "$KEEP_DRIFT_ROOT/install.log" '--no-link --allow-version-drift' \
  'keep mode forwards explicit --allow-version-drift with --no-link'

# Without the flag and without running a package manager, checks stay strict.
STRICT_ROOT="$TEMP_ROOT/drift-strict"
sandbox_installer_root "$STRICT_ROOT"
write_fake_install "$STRICT_ROOT"
STRICT_OUTPUT=$(sandbox_run "$STRICT_ROOT" '' '' \
  --no-system-deps --yes --migration replace)
assert_eq 0 "$?" 'installer succeeds with --no-system-deps'
assert_file_contains "$STRICT_ROOT/install.log" 'invoked:' \
  'sandbox fake scripts/install ran'
assert_file_not_contains "$STRICT_ROOT/install.log" '--allow-version-drift' \
  'no package manager and no flag keeps scripts/install strict'

# Ubuntu 24.04 apt: atuin is not in noble, and another requested package may
# also be missing. The installer must query availability after apt-get update,
# install only available packages, warn about skipped ones, and complete.
APT_ROOT="$TEMP_ROOT/apt-resilience"
sandbox_installer_root "$APT_ROOT"
write_fake_install "$APT_ROOT"
mkdir -p "$APT_ROOT/bin" "$APT_ROOT/os"
cat >"$APT_ROOT/os/os-release" <<'EOF'
ID=ubuntu
PRETTY_NAME="Ubuntu 24.04 LTS"
EOF
cat >"$APT_ROOT/unavailable" <<'EOF'
atuin
thefuck
EOF
cat >"$APT_ROOT/bin/sudo" <<'EOF'
#!/usr/bin/env sh
exec "$@"
EOF
cat >"$APT_ROOT/bin/apt-get" <<'EOF'
#!/usr/bin/env sh
printf 'apt-get %s\n' "$*" >> "$MPZ_FAKE_SYSTEM_LOG"
case "${1:-}" in
  update) exit 0 ;;
  install)
    shift 2
    for package in "$@"; do
      if grep -Fxq -- "$package" "$MPZ_FAKE_APT_UNAVAILABLE"; then
        printf 'E: Unable to locate package %s\n' "$package" >&2
        exit 100
      fi
    done
    exit 0
    ;;
esac
exit 0
EOF
cat >"$APT_ROOT/bin/apt-cache" <<'EOF'
#!/usr/bin/env sh
printf 'apt-cache %s\n' "$*" >> "$MPZ_FAKE_SYSTEM_LOG"
printf '%s\n' "${2:-}" >> "$MPZ_FAKE_APT_QUERIED"
if [ "${1:-}" = show ] && grep -Fxq -- "${2:-}" "$MPZ_FAKE_APT_UNAVAILABLE"; then
  exit 100
fi
exit 0
EOF
chmod +x "$APT_ROOT/bin/sudo" "$APT_ROOT/bin/apt-get" "$APT_ROOT/bin/apt-cache"
export MPZ_FAKE_SYSTEM_LOG="$APT_ROOT/system.log"
export MPZ_FAKE_APT_UNAVAILABLE="$APT_ROOT/unavailable"
export MPZ_FAKE_APT_QUERIED="$APT_ROOT/queried.log"
APT_OUTPUT=$(sandbox_run "$APT_ROOT" "$APT_ROOT/os/os-release" "$APT_ROOT/bin" \
  --yes --migration keep)
APT_RC=$?
assert_eq 0 "$APT_RC" 'installer tolerates unavailable apt packages and completes'
APT_SYSTEM_LOG=$(<"$APT_ROOT/system.log")
APT_QUERIED=$(<"$APT_ROOT/queried.log")
APT_INSTALL_LINE=$(grep -E '^apt-get install ' "$APT_ROOT/system.log" || print -r -- '')
assert_contains "$APT_SYSTEM_LOG" 'apt-get update' \
  'apt path runs apt-get update before filtering'
assert_contains "$APT_OUTPUT" 'skipping packages not available in apt: thefuck' \
  'apt path warns about skipped unavailable packages'
assert_not_contains "$APT_QUERIED" 'atuin' \
  'apt package plan excludes atuin before querying availability'
assert_not_contains "$APT_INSTALL_LINE" 'atuin' \
  'apt install never requests atuin'
assert_not_contains "$APT_INSTALL_LINE" 'thefuck' \
  'apt install omits packages reported unavailable'
assert_contains "$APT_INSTALL_LINE" 'zoxide' \
  'apt install still requests available packages'
assert_contains "$APT_INSTALL_LINE" 'fzf' \
  'apt install keeps fzf from the plan'
assert_not_contains "$APT_OUTPUT" 'some packages could not be installed' \
  'apt transaction succeeds after filtering'
assert_file_contains "$APT_ROOT/install.log" '--allow-version-drift' \
  'installer forwards --allow-version-drift after invoking apt'
assert_contains "$APT_OUTPUT" 'accepting distro-provided tool versions' \
  'installer explains that distro-provided tool drift is accepted'
assert_contains "$APT_OUTPUT" 'scripts/install --check stays strict' \
  'installer notes that strict checks still warn'

# An unsupported package-manager mapping (gentoo -> emerge) must not be
# treated as an attempted install, so scripts/install stays strict.
GENTOO_ROOT="$TEMP_ROOT/unsupported-manager"
sandbox_installer_root "$GENTOO_ROOT"
write_fake_install "$GENTOO_ROOT"
mkdir -p "$GENTOO_ROOT/os"
cat >"$GENTOO_ROOT/os/os-release" <<'EOF'
ID=gentoo
PRETTY_NAME="Gentoo Linux"
EOF
GENTOO_OUTPUT=$(sandbox_run "$GENTOO_ROOT" "$GENTOO_ROOT/os/os-release" '' \
  --yes --migration keep)
assert_eq 0 "$?" 'installer completes with an unsupported package-manager mapping'
assert_contains "$GENTOO_OUTPUT" "no install command for package manager 'emerge'" \
  'unsupported package-manager mapping warns instead of pretending to install'
assert_file_not_contains "$GENTOO_ROOT/install.log" '--allow-version-drift' \
  'unsupported package-manager mapping keeps scripts/install strict'

# Dry-run must not invoke apt-get, apt-cache, or scripts/install.
export MPZ_FAKE_SYSTEM_LOG="$APT_ROOT/dry-system.log"
export MPZ_FAKE_APT_QUERIED="$APT_ROOT/dry-queried.log"
: >"$APT_ROOT/install.log"
APT_DRY_OUTPUT=$(sandbox_run "$APT_ROOT" "$APT_ROOT/os/os-release" "$APT_ROOT/bin" \
  --dry-run --yes --migration keep)
assert_eq 0 "$?" 'installer dry run with apt fixture succeeds'
assert_file_absent "$APT_ROOT/dry-system.log" \
  'dry run does not invoke apt-get or apt-cache'
assert_file_not_contains "$APT_ROOT/install.log" 'invoked:' \
  'dry run does not invoke scripts/install'

# --- Reserved-key lists must stay in sync with modules/keys.zsh ------------
#
# The installer copies the sequences keys.zsh rebinds into three hand-written
# arrays. If a binding is added to keys.zsh later, a stale array would migrate a
# user binding into a keymap where it gets clobbered -- the same bug class this
# suite exists for. Derive the truth and compare, so the drift fails a test.
INSTALLER="$ROOT/scripts/installer"

normalize_reserved() {
  tr -d "()" | tr -d "'" | awk '{$1=$1};1' | tr ' ' '\n' | sed 's/^\\?/?/' | LC_ALL=C sort
}

for keymap in emacs viins vicmd; do
  truth=$(sed -e "s/['\"]//g" "$ROOT/modules/keys.zsh" |
    grep -E '^[[:space:]]*(_mpz_bind_all|bindkey)' |
    awk -v m="$keymap" '
        $1=="_mpz_bind_all" { print $2 }
        $1=="bindkey" && $2=="-M" && $3==m { print $4 }
        $1=="bindkey" && $2!="-M" && m=="emacs" { print $2 }' |
    sed 's/^\\?/?/' | LC_ALL=C sort -u)
  declared=$(sed -n "/^RESERVED_BY_KEYMAP_${keymap}=(/,/^)/p" "$INSTALLER" |
    grep -v 'RESERVED_BY_KEYMAP\|^)' | normalize_reserved)
  if diff <(print -r -- $truth) <(print -r -- $declared) >/dev/null 2>&1; then
    pass "reserved-key list for $keymap matches modules/keys.zsh"
  else
    fail "reserved-key list for $keymap drifted from modules/keys.zsh"
    diff <(print -r -- $truth) <(print -r -- $declared) | sed 's/^/      /' >&2
  fi
done

print -r -- "universal-installer: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
