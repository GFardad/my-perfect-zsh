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
