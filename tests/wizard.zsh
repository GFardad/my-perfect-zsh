#!/usr/bin/env zsh
# Regression tests for the on-demand machine-local configuration wizard.

set -u

ROOT=${0:A:h:h}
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

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-wizard.XXXXXX") || exit 1
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

CONFIG_DIR="$TEMP_ROOT/config/my-perfect-zsh"
mkdir -p "$CONFIG_DIR/local.d"

# Steam 1: applying selected values produces a machine-local file that the
# runtime can source silently and that carries the user's choices.
APPLY_OUTPUT=$(HOME="$TEMP_ROOT/home" \
  MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" \
  --config "$CONFIG_DIR" \
  --apply \
  --set history_size=1234 \
  --set autosuggest_highlight=fg=9 \
  --set prompt_left_elements=os_icon,dir \
  --set prompt_right_elements=status,time \
  2>&1)
APPLY_RC=$?
assert_eq 0 "$APPLY_RC" 'wizard applies valid customizations without errors'
assert_contains "$APPLY_OUTPUT" 'wizard: wrote' 'wizard reports the managed file location'

GENERATED="$CONFIG_DIR/local.d/50-wizard.zsh"
assert_contains "$APPLY_OUTPUT" "$GENERATED" 'wizard target is under machine-local configuration'
[[ -f "$GENERATED" ]] && pass 'wizard creates the managed machine-local file' || fail 'wizard creates the managed machine-local file'
assert_eq 600 "$(stat -c '%a' "$GENERATED")" 'wizard file has mode 600'

assert_contains "$(<"$GENERATED")" 'typeset -g HISTSIZE=1234' 'wizard applies history size'
assert_contains "$(<"$GENERATED")" 'typeset -g ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE="fg=9"' 'wizard applies autosuggestion style'
assert_contains "$(<"$GENERATED")" 'typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(os_icon dir)' 'wizard applies prompt left elements'
assert_contains "$(<"$GENERATED")" 'typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(status time)' 'wizard applies prompt right elements'

SOURCE_OUTPUT=$(HOME="$TEMP_ROOT/home" /usr/bin/zsh -f -c "source '$GENERATED'; print -r -- \"\$HISTSIZE|\$ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE|\${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS[*]}\"" 2>&1)
assert_eq '1234|fg=9|os_icon dir' "$SOURCE_OUTPUT" 'wizard file is sourceable and carries user choices'

# Steam 2: preview mode never changes the active file.
BEFORE=$(sha256sum <"$GENERATED")
PRINT_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --print --set history_size=4321 2>&1)
PRINT_RC=$?
AFTER=$(sha256sum <"$GENERATED")
assert_eq 0 "$PRINT_RC" 'wizard preview succeeds'
assert_eq "$BEFORE" "$AFTER" 'wizard preview leaves the managed file unchanged'
assert_contains "$PRINT_OUTPUT" 'typeset -g HISTSIZE=4321"' 'wizard preview shows proposed changes'

# Steam 3: invalid values fail closed and do not overwrite a managed file.
INVALID_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply --set history_size=not-a-number 2>&1)
INVALID_RC=$?
assert_eq 1 "$INVALID_RC" 'wizard rejects an invalid history size'
assert_contains "$INVALID_OUTPUT" 'history_size must be a positive integer' 'wizard reports the invalid field'
assert_eq '1234' "$(grep -o 'HISTSIZE=[0-9]*' "$GENERATED" | cut -d= -f2)" 'wizard rejects an invalid value without changes'

# Steam 4: the history-file/save and word-motion/clipboard knobs are managed.
EXTENDED_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply \
  --set history_size=2345 \
  --set history_file=/tmp/mpz-wizard-history \
  --set history_save=777 \
  --set word_motion=off \
  --set clipboard=off \
  --set 'copy_keys=\eC,^[[1;5C' \
  --set 'paste_keys=\eV,^[[2;6~' \
  --set clipboard_wl_copy=/usr/bin/wl-copy \
  --set clipboard_wl_paste=wl-paste \
  --set clipboard_xclip=/usr/bin/xclip \
  --set clipboard_tty=/dev/tty \
  2>&1)
EXTENDED_RC=$?
assert_eq 0 "$EXTENDED_RC" 'wizard applies the extended settings'
EXTENDED_FILE=$(<"$GENERATED")
assert_contains "$EXTENDED_FILE" "typeset -g HISTFILE='/tmp/mpz-wizard-history'" \
  'wizard applies the history file'
assert_contains "$EXTENDED_FILE" 'typeset -g SAVEHIST=777' \
  'wizard applies the history save count'
assert_contains "$EXTENDED_FILE" 'typeset -g MPZ_WORD_MOTION=0' \
  'wizard applies word-motion state'
assert_contains "$EXTENDED_FILE" 'typeset -g MPZ_CLIPBOARD=0' \
  'wizard applies clipboard state'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_COPY_KEYS=('\\eC' '^[[1;5C')" \
  'wizard applies copy key sequences'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_PASTE_KEYS=('\\eV' '^[[2;6~')" \
  'wizard applies paste key sequences'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_CLIPBOARD_WL_COPY='/usr/bin/wl-copy'" \
  'wizard applies the wl-copy path'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_CLIPBOARD_WL_PASTE='wl-paste'" \
  'wizard applies the wl-paste path'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_CLIPBOARD_XCLIP='/usr/bin/xclip'" \
  'wizard applies the xclip path'
assert_contains "$EXTENDED_FILE" "typeset -g MPZ_CLIPBOARD_TTY='/dev/tty'" \
  'wizard applies the OSC 52 terminal path'

EXTENDED_SOURCE=$(HOME="$TEMP_ROOT/home" /usr/bin/zsh -f -c \
  "source '$GENERATED'; print -r -- \"\$HISTFILE|\$SAVEHIST|\$MPZ_WORD_MOTION|\$MPZ_CLIPBOARD|\${MPZ_COPY_KEYS[*]}|\${MPZ_PASTE_KEYS[*]}|\$MPZ_CLIPBOARD_WL_COPY|\$MPZ_CLIPBOARD_TTY\"" 2>&1)
assert_eq '/tmp/mpz-wizard-history|777|0|0|\eC ^[[1;5C|\eV ^[[2;6~|/usr/bin/wl-copy|/dev/tty' \
  "$EXTENDED_SOURCE" 'wizard extended file keeps canonical values'

# Steam 5: an unrelated apply reloads and preserves every managed field, and
# prompt element lists stay separate words instead of collapsing into one.
ROUND_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply \
  --set 'prompt_left_elements=os_icon,dir' 2>&1)
ROUND_RC=$?
assert_eq 0 "$ROUND_RC" 'wizard applies a setting over an existing managed file'
ROUND_FILE=$(<"$GENERATED")
assert_contains "$ROUND_FILE" "typeset -g HISTFILE='/tmp/mpz-wizard-history'" \
  'history file survives regeneration'
assert_contains "$ROUND_FILE" 'typeset -g SAVEHIST=777' 'history save count survives regeneration'
assert_contains "$ROUND_FILE" 'typeset -g MPZ_CLIPBOARD=0' 'clipboard state survives regeneration'
assert_contains "$ROUND_FILE" "typeset -g MPZ_COPY_KEYS=('\\eC' '^[[1;5C')" \
  'copy key sequences survive regeneration'
assert_contains "$ROUND_FILE" 'typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(os_icon dir)' \
  'prompt elements survive regeneration as separate words'
PROMPT_WORDS=$(HOME="$TEMP_ROOT/home" /usr/bin/zsh -f -c \
  "source '$GENERATED'; print -r -- \$#POWERLEVEL9K_LEFT_PROMPT_ELEMENTS" 2>&1)
assert_eq '2' "$PROMPT_WORDS" 'prompt elements reload as two array words'

# Steam 6: invalid extended values fail closed.
for BAD_CASE in \
  'history_file=relative/path:history_file must be an absolute path' \
  'history_save=-1:history_save must be an integer' \
  'word_motion=maybe:word_motion must be on or off' \
  'copy_keys=\eC,,^[[1;5C:copy_keys must be a comma-separated list'; do
  BAD_SET=${BAD_CASE%%:*}
  BAD_NEEDLE=${BAD_CASE#*:}
  BAD_BEFORE=$(sha256sum <"$GENERATED")
  BAD_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
    "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply --set "$BAD_SET" 2>&1)
  BAD_RC=$?
  assert_eq 1 "$BAD_RC" "wizard rejects $BAD_SET"
  assert_contains "$BAD_OUTPUT" "$BAD_NEEDLE" "wizard names the rejected field for $BAD_SET"
  assert_eq "$BAD_BEFORE" "$(sha256sum <"$GENERATED")" \
    "wizard rejects $BAD_SET without changes"
done

# Steam 7: unsetting an extended field drops only that declaration.
UNSET_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply --unset history_file 2>&1)
UNSET_RC=$?
assert_eq 0 "$UNSET_RC" 'wizard unsets an extended field'
UNSET_FILE=$(<"$GENERATED")
if [[ "$UNSET_FILE" != *'HISTFILE='* ]]; then
  pass 'unset removes the history file declaration'
else
  fail 'unset removes the history file declaration'
fi
assert_contains "$UNSET_FILE" 'typeset -g SAVEHIST=777' 'unset leaves other history settings alone'

# Steam 8: a legacy comma-joined array from the old round-trip bug heals on
# the next apply instead of being rewritten as one element.
LEGACY_DIR="$TEMP_ROOT/legacy/my-perfect-zsh"
mkdir -p "$LEGACY_DIR/local.d"
printf '%s\n' 'typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(os_icon,dir)' \
  >"$LEGACY_DIR/local.d/50-wizard.zsh"
LEGACY_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$LEGACY_DIR" \
  "$ROOT/scripts/wizard" --config "$LEGACY_DIR" --apply --set history_size=555 2>&1)
LEGACY_RC=$?
assert_eq 0 "$LEGACY_RC" 'wizard accepts a legacy managed file'
LEGACY_FILE=$(<"$LEGACY_DIR/local.d/50-wizard.zsh")
assert_contains "$LEGACY_FILE" 'typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(os_icon dir)' \
  'wizard heals a comma-joined legacy prompt list'

print -r -- "wizard: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
