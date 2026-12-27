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

# Steam 1b: empty or relative XDG paths normalize exactly as the runtime does.
REL_ROOT="$TEMP_ROOT/relative-xdg"
mkdir -p "$REL_ROOT/home" "$REL_ROOT/cwd"
REL_OUTPUT=$(cd "$REL_ROOT/cwd" && HOME="$REL_ROOT/home" \
  XDG_CONFIG_HOME=relative XDG_STATE_HOME=relative/state \
  XDG_CACHE_HOME=relative/cache XDG_DATA_HOME=relative/data \
  MPZ_USER_CONFIG_DIR='' "$ROOT/scripts/wizard" --apply \
  --set history_size=987 2>&1)
REL_RC=$?
assert_eq 0 "$REL_RC" 'wizard applies with relative XDG paths'
REL_FILE="$REL_ROOT/home/.config/my-perfect-zsh/local.d/50-wizard.zsh"
if [[ -f "$REL_FILE" ]]; then
  pass 'relative XDG wizard file lands in the runtime-normalized config directory'
else
  fail 'relative XDG wizard file lands in the runtime-normalized config directory'
fi
if [[ ! -e "$REL_ROOT/cwd/relative" ]]; then
  pass 'relative XDG wizard run creates no repository-relative config directory'
else
  fail 'relative XDG wizard run creates no repository-relative config directory'
fi
REL_VALUE=$(HOME="$REL_ROOT/home" XDG_CONFIG_HOME=relative \
  /usr/bin/zsh -f -c "source '$REL_FILE'; print -r -- \$HISTSIZE" 2>&1)
assert_eq '987' "$REL_VALUE" 'relative XDG wizard file loads from normalized config'

# Steam 2: preview mode never changes the active file.
BEFORE=$(sha256sum <"$GENERATED")
PRINT_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --print --set history_size=4321 2>&1)
PRINT_RC=$?
AFTER=$(sha256sum <"$GENERATED")
assert_eq 0 "$PRINT_RC" 'wizard preview succeeds'
assert_eq "$BEFORE" "$AFTER" 'wizard preview leaves the managed file unchanged'
assert_contains "$PRINT_OUTPUT" '+typeset -g HISTSIZE=4321' 'wizard preview shows proposed changes'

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

# Steam 5b: a hand-edited managed file with duplicate declarations must report
# the last value, matching Zsh's evaluation order rather than the first.
DUP_DIR="$TEMP_ROOT/duplicate/my-perfect-zsh"
mkdir -p "$DUP_DIR/local.d"
printf '%s\n' 'typeset -g HISTSIZE=111' 'typeset -g HISTSIZE=222' \
  >"$DUP_DIR/local.d/50-wizard.zsh"
DUP_SHOW=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$DUP_DIR" \
  "$ROOT/scripts/wizard" --config "$DUP_DIR" --show 2>&1)
DUP_VALUE=$(printf '%s\n' "$DUP_SHOW" | awk '/history_size/ {print $NF; exit}')
assert_eq '222' "$DUP_VALUE" 'wizard reports the last duplicate declaration'

# Steam 6: invalid extended values fail closed.
for BAD_CASE in \
  'history_file=relative/path:history_file must be an absolute path' \
  "history_file=/tmp/mpz'quote:history_file cannot contain a single quote or control character" \
  "history_file=/tmp/mpz"$'\t'"tab:history_file cannot contain a single quote or control character" \
  'history_save=-1:history_save must be an integer' \
  'word_motion=maybe:word_motion must be on or off' \
  'copy_keys=\eC,,^[[1;5C:copy_keys must be a comma-separated list' \
  'copy_keys=\eC,^[[1;5C,\eC:copy_keys repeats the sequence \eC' \
  'prompt_left_elements=os_icon,dir,os_icon:prompt_left_elements repeats the element os_icon' \
  'prompt_left_elements=os_icon,dir,vcs,status,time,context,command_execution_time,background_jobs,node_version,python_version,go_version,rust_version,aws,azure,gcloud,ssh,nix_shell:prompt_left_elements accepts at most 16 elements'; do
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

# Steam 9: Powerlevel10k settings are managed through the local.d seam.
P10K_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply \
  --set p10k_mode=nerdfont-v3 \
  --set p10k_transient_prompt=always \
  --set p10k_prompt_char_ok='❯' \
  --set p10k_dir_foreground=31 \
  --set p10k_dir_max_length=4 \
  --set 'p10k_time_format=%D{%H:%M}' \
  2>&1)
P10K_RC=$?
assert_eq 0 "$P10K_RC" 'wizard applies Powerlevel10k settings'
P10K_FILE=$(<"$GENERATED")
assert_contains "$P10K_FILE" "typeset -g POWERLEVEL9K_MODE='nerdfont-v3'" \
  'wizard applies the p10k mode'
assert_contains "$P10K_FILE" "typeset -g POWERLEVEL9K_TRANSIENT_PROMPT='always'" \
  'wizard applies the transient prompt'
assert_contains "$P10K_FILE" "typeset -g POWERLEVEL9K_PROMPT_CHAR_OK_VIINS_CONTENT_EXPANSION='❯'" \
  'wizard applies the prompt character'
assert_contains "$P10K_FILE" "typeset -g POWERLEVEL9K_DIR_FOREGROUND='31'" \
  'wizard applies the directory colour'
assert_contains "$P10K_FILE" 'typeset -g POWERLEVEL9K_DIR_MAX_LENGTH=4' \
  'wizard applies the directory length'
assert_contains "$P10K_FILE" "typeset -g POWERLEVEL9K_TIME_FORMAT='%D{%H:%M}'" \
  'wizard applies the clock format'

for P10K_BAD in 'p10k_transient_prompt=bogus:p10k_transient_prompt' \
  'p10k_dir_max_length=abc:p10k_dir_max_length' \
  'p10k_prompt_char_ok=two words:p10k_prompt_char_ok'; do
  BAD_SET=${P10K_BAD%%:*}
  BAD_NEEDLE=${P10K_BAD#*:}
  BAD_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
    "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply --set "$BAD_SET" 2>&1)
  BAD_RC=$?
  assert_eq 1 "$BAD_RC" "wizard rejects $BAD_SET"
  assert_contains "$BAD_OUTPUT" "$BAD_NEEDLE" "wizard names the rejected p10k field for $BAD_SET"
done

# Steam 10: Atuin TOML settings are edited through the atuin binary.
if command -v atuin >/dev/null 2>&1; then
  ATUIN_DIR="$TEMP_ROOT/atuin"
  mkdir -p "$ATUIN_DIR"
  cp "$ROOT/config/atuin/config.toml" "$ATUIN_DIR/config.toml"
  chmod 600 "$ATUIN_DIR/config.toml"

  ATUIN_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
    ATUIN_CONFIG_DIR="$ATUIN_DIR" \
    "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply \
    --set atuin_search_mode=prefix \
    --set atuin_filter_mode=host \
    --set atuin_keymap_mode=vim-normal \
    --set atuin_inline_height=8 \
    --set atuin_show_preview=true \
    2>&1)
  ATUIN_RC=$?
  assert_eq 0 "$ATUIN_RC" 'wizard applies Atuin settings'
  assert_eq 'prefix' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get search_mode)" \
    'wizard writes the Atuin search mode'
  assert_eq 'host' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get filter_mode)" \
    'wizard writes the Atuin filter mode'
  assert_eq 'vim-normal' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get keymap_mode)" \
    'wizard writes the Atuin keymap mode'
  assert_eq '8' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get inline_height)" \
    'wizard writes the Atuin inline height'
  assert_eq 'true' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get show_preview)" \
    'wizard writes the Atuin preview flag'
  assert_eq 'false' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get auto_sync)" \
    'wizard leaves the Atuin privacy sync policy alone'
  assert_eq 'true' "$(ATUIN_CONFIG_DIR="$ATUIN_DIR" atuin config get secrets_filter)" \
    'wizard leaves the Atuin secret filter alone'
  assert_contains "$(<"$ATUIN_DIR/config.toml")" '^\\s+' \
    'wizard leaves the Atuin whitespace filter alone'
  [[ -f "$ATUIN_DIR/config.toml.pre-wizard" ]] &&
    pass 'wizard backs up the Atuin configuration' ||
    fail 'wizard backs up the Atuin configuration'

  ATUIN_BEFORE=$(sha256sum <"$ATUIN_DIR/config.toml")
  ATUIN_PRINT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
    ATUIN_CONFIG_DIR="$ATUIN_DIR" \
    "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --print \
    --set atuin_filter_mode=global 2>&1)
  ATUIN_PRINT_RC=$?
  assert_eq 0 "$ATUIN_PRINT_RC" 'wizard previews Atuin changes'
  assert_eq "$ATUIN_BEFORE" "$(sha256sum <"$ATUIN_DIR/config.toml")" \
    'wizard Atuin preview writes nothing'

  ATUIN_BAD=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
    ATUIN_CONFIG_DIR="$ATUIN_DIR" \
    "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --apply \
    --set atuin_search_mode=bogus 2>&1)
  ATUIN_BAD_RC=$?
  assert_eq 1 "$ATUIN_BAD_RC" 'wizard rejects an invalid Atuin value'
  assert_contains "$ATUIN_BAD" 'atuin rejected' 'wizard reports the Atuin rejection'
  assert_eq "$ATUIN_BEFORE" "$(sha256sum <"$ATUIN_DIR/config.toml")" \
    'wizard rejects an invalid Atuin value without changes'
else
  pass 'Atuin wizard tests skipped (atuin not installed)'
fi

# Steam 10b: unsafe Atuin targets fail in preflight before the managed Zsh
# file is written, so --apply never leaves a partial change behind.
GUARD_CONFIG="$TEMP_ROOT/atuin-guard/my-perfect-zsh"
mkdir -p "$GUARD_CONFIG/local.d"
GUARD_MANAGED="$GUARD_CONFIG/local.d/50-wizard.zsh"

ATUIN_LINK_DIR="$TEMP_ROOT/atuin-link"
ATUIN_LINK_REAL="$TEMP_ROOT/atuin-link-real.toml"
mkdir -p "$ATUIN_LINK_DIR"
cp "$ROOT/config/atuin/config.toml" "$ATUIN_LINK_REAL"
ln -s "$ATUIN_LINK_REAL" "$ATUIN_LINK_DIR/config.toml"
ATUIN_LINK_BEFORE=$(sha256sum <"$ATUIN_LINK_REAL")
ATUIN_LINK_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$GUARD_CONFIG" \
  ATUIN_CONFIG_DIR="$ATUIN_LINK_DIR" \
  "$ROOT/scripts/wizard" --config "$GUARD_CONFIG" --apply \
  --set history_size=2468 --set atuin_search_mode=prefix 2>&1)
ATUIN_LINK_RC=$?
assert_eq 1 "$ATUIN_LINK_RC" 'wizard refuses a symlinked Atuin configuration'
assert_contains "$ATUIN_LINK_OUTPUT" 'config.toml is a symlink' \
  'wizard names the symlinked Atuin configuration'
if [[ ! -e "$GUARD_MANAGED" ]]; then
  pass 'wizard writes no managed file when the Atuin configuration is a symlink'
else
  fail 'wizard writes no managed file when the Atuin configuration is a symlink'
fi
assert_eq "$ATUIN_LINK_BEFORE" "$(sha256sum <"$ATUIN_LINK_REAL")" \
  'wizard leaves a symlinked Atuin configuration untouched'

ATUIN_DIR_FILE="$TEMP_ROOT/atuin-dir-file"
printf 'not a directory\n' >"$ATUIN_DIR_FILE"
ATUIN_DIR_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$GUARD_CONFIG" \
  ATUIN_CONFIG_DIR="$ATUIN_DIR_FILE" \
  "$ROOT/scripts/wizard" --config "$GUARD_CONFIG" --apply \
  --set history_size=2468 --set atuin_search_mode=prefix 2>&1)
ATUIN_DIR_RC=$?
assert_eq 1 "$ATUIN_DIR_RC" 'wizard refuses a non-directory Atuin configuration directory'
assert_contains "$ATUIN_DIR_OUTPUT" 'is not a directory; refusing to configure Atuin' \
  'wizard names the non-directory Atuin configuration directory'
if [[ ! -e "$GUARD_MANAGED" ]]; then
  pass 'wizard writes no managed file when the Atuin configuration directory is unsafe'
else
  fail 'wizard writes no managed file when the Atuin configuration directory is unsafe'
fi

ATUIN_NONREG_DIR="$TEMP_ROOT/atuin-nonregular"
mkdir -p "$ATUIN_NONREG_DIR/config.toml"
ATUIN_NONREG_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$GUARD_CONFIG" \
  ATUIN_CONFIG_DIR="$ATUIN_NONREG_DIR" \
  "$ROOT/scripts/wizard" --config "$GUARD_CONFIG" --apply \
  --set history_size=2468 --set atuin_search_mode=prefix 2>&1)
ATUIN_NONREG_RC=$?
assert_eq 1 "$ATUIN_NONREG_RC" 'wizard refuses a non-regular Atuin configuration file'
assert_contains "$ATUIN_NONREG_OUTPUT" 'config.toml is not a regular file' \
  'wizard names the non-regular Atuin configuration file'
if [[ ! -e "$GUARD_MANAGED" ]]; then
  pass 'wizard writes no managed file when the Atuin configuration file is not regular'
else
  fail 'wizard writes no managed file when the Atuin configuration file is not regular'
fi

# Steam 11: --show and the TUI name the p10k and Atuin sections.
SHOW_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --show 2>&1)
assert_contains "$SHOW_OUTPUT" 'p10k_mode' 'wizard show includes the p10k section'
assert_contains "$SHOW_OUTPUT" 'atuin_search_mode' 'wizard show includes the Atuin section'
TUI_HEAD=$(printf 'q\n' | HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$CONFIG_DIR" \
  "$ROOT/scripts/wizard" --config "$CONFIG_DIR" --tui 2>&1)
assert_contains "$TUI_HEAD" 'Zsh policy' 'wizard TUI offers the Zsh section'
assert_contains "$TUI_HEAD" 'Powerlevel10k' 'wizard TUI offers the p10k section'
assert_contains "$TUI_HEAD" 'Atuin' 'wizard TUI offers the Atuin section'

# Steam 12: the isolated runtime pins its own history file even when TMPDIR
# contains sed-style metacharacters. The apply must succeed, the configured
# history file must stay authoritative, and validation must never touch it.
WEIRD_TMP="$TEMP_ROOT/tmp dir |& 'validation'"
WEIRD_CONFIG="$TEMP_ROOT/weird/my-perfect-zsh"
WEIRD_HISTORY="$TEMP_ROOT/weird/configured \"history\""
mkdir -p "$WEIRD_TMP" "$WEIRD_CONFIG/local.d" "$TEMP_ROOT/weird"
printf 'sentinel\n' >"$WEIRD_HISTORY"
WEIRD_OUTPUT=$(HOME="$TEMP_ROOT/weird/home" MPZ_USER_CONFIG_DIR="$WEIRD_CONFIG" \
  TMPDIR="$WEIRD_TMP" \
  "$ROOT/scripts/wizard" --config "$WEIRD_CONFIG" --apply \
  --set history_file="$WEIRD_HISTORY" \
  --set history_size=321 2>&1)
WEIRD_RC=$?
assert_eq 0 "$WEIRD_RC" 'wizard validates with | and & in TMPDIR'
WEIRD_FILE=$(<"$WEIRD_CONFIG/local.d/50-wizard.zsh")
assert_contains "$WEIRD_FILE" "typeset -g HISTFILE='$WEIRD_HISTORY'" \
  'wizard keeps the configured history file after TMPDIR validation'
if [[ "$WEIRD_FILE" != *"$WEIRD_TMP"* ]]; then
  pass 'validation history never reaches the managed file'
else
  fail 'validation history never reaches the managed file'
fi
WEIRD_SHOW=$(HOME="$TEMP_ROOT/weird/home" MPZ_USER_CONFIG_DIR="$WEIRD_CONFIG" \
  "$ROOT/scripts/wizard" --config "$WEIRD_CONFIG" --show 2>&1)
assert_contains "$WEIRD_SHOW" "history_file           $WEIRD_HISTORY" \
  'wizard reports the configured history file, not the validation history'
assert_eq 'sentinel' "$(<"$WEIRD_HISTORY")" \
  'validation never reads or writes the configured history file'

# Steam 13: preflight rejects a FIFO at the managed path before load_state can
# open it, so the wizard refuses promptly instead of blocking on the file.
FIFO_CONFIG="$TEMP_ROOT/fifo/my-perfect-zsh"
mkdir -p "$FIFO_CONFIG/local.d"
mkfifo "$FIFO_CONFIG/local.d/50-wizard.zsh"
FIFO_OUTPUT=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$FIFO_CONFIG" \
  timeout 5 "$ROOT/scripts/wizard" --config "$FIFO_CONFIG" --show 2>&1)
FIFO_RC=$?
assert_eq 1 "$FIFO_RC" 'wizard refuses a FIFO managed file instead of blocking'
assert_contains "$FIFO_OUTPUT" 'is not a regular file' \
  'wizard names the non-regular managed file'

# Steam 14: the preview is a valid unified diff that applies cleanly and matches
# the file --apply writes byte for byte.
DIFF_CONFIG="$TEMP_ROOT/diff/my-perfect-zsh"
mkdir -p "$DIFF_CONFIG/local.d"
DIFF_INITIAL=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$DIFF_CONFIG" \
  "$ROOT/scripts/wizard" --config "$DIFF_CONFIG" --apply \
  --set history_size=1000 \
  --set autosuggest_highlight=fg=9 \
  --set history_save=500 \
  --set prompt_left_elements=os_icon,dir \
  --set prompt_right_elements=status,time 2>&1)
DIFF_INITIAL_RC=$?
assert_eq 0 "$DIFF_INITIAL_RC" 'wizard prepares a managed file for the diff check'
DIFF_MANAGED="$DIFF_CONFIG/local.d/50-wizard.zsh"
DIFF_PREVIEW=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$DIFF_CONFIG" \
  "$ROOT/scripts/wizard" --config "$DIFF_CONFIG" --print \
  --set history_size=2000 2>&1)
DIFF_PREVIEW_RC=$?
assert_eq 0 "$DIFF_PREVIEW_RC" 'wizard previews a managed file change'
printf '%s\n' "$DIFF_PREVIEW" | awk '
  /^--- / { inside = 1 }
  inside && /^wizard: / { inside = 0 }
  inside { print }
' >"$TEMP_ROOT/preview.patch"
cp -- "$DIFF_MANAGED" "$TEMP_ROOT/preview-copy.zsh"
if patch --dry-run --silent "$TEMP_ROOT/preview-copy.zsh" \
  <"$TEMP_ROOT/preview.patch"; then
  pass 'wizard preview diff applies cleanly with patch'
else
  fail 'wizard preview diff applies cleanly with patch'
fi
if patch --silent -o "$TEMP_ROOT/preview-patched.zsh" "$TEMP_ROOT/preview-copy.zsh" \
  <"$TEMP_ROOT/preview.patch" >/dev/null 2>&1; then
  pass 'wizard preview diff materializes the proposed file'
else
  fail 'wizard preview diff materializes the proposed file'
fi
HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$DIFF_CONFIG" \
  "$ROOT/scripts/wizard" --config "$DIFF_CONFIG" --apply \
  --set history_size=2000 >/dev/null 2>&1
if [[ -f "$TEMP_ROOT/preview-patched.zsh" ]] &&
  cmp -s -- "$TEMP_ROOT/preview-patched.zsh" "$DIFF_MANAGED"; then
  pass 'wizard preview diff matches the applied managed file byte for byte'
else
  fail 'wizard preview diff matches the applied managed file byte for byte'
fi

# Steam 14b: removing the last managed setting previews the file removal
# instead of a header-only proposal, and --apply removes the managed file.
REMOVE_CONFIG="$TEMP_ROOT/remove/my-perfect-zsh"
mkdir -p "$REMOVE_CONFIG/local.d"
REMOVE_MANAGED="$REMOVE_CONFIG/local.d/50-wizard.zsh"
HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$REMOVE_CONFIG" \
  "$ROOT/scripts/wizard" --config "$REMOVE_CONFIG" --apply \
  --set history_size=1234 >/dev/null 2>&1
REMOVE_BEFORE=$(sha256sum <"$REMOVE_MANAGED")
REMOVE_PREVIEW=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$REMOVE_CONFIG" \
  "$ROOT/scripts/wizard" --config "$REMOVE_CONFIG" --print \
  --unset history_size 2>&1)
REMOVE_PREVIEW_RC=$?
assert_eq 0 "$REMOVE_PREVIEW_RC" 'wizard previews removal of the last managed setting'
assert_eq "$REMOVE_BEFORE" "$(sha256sum <"$REMOVE_MANAGED")" \
  'removal preview leaves the managed file unchanged'
assert_contains "$REMOVE_PREVIEW" '-typeset -g HISTSIZE=1234' \
  'removal preview removes the current declaration'
if [[ "$REMOVE_PREVIEW" != *'+typeset -g'* &&
  "$REMOVE_PREVIEW" != *'+# Machine-local policy'* &&
  "$REMOVE_PREVIEW" != *'+++ '"$REMOVE_MANAGED"' (proposed)'* ]]; then
  pass 'removal preview proposes no added declarations or header-only file'
else
  fail 'removal preview proposes no added declarations or header-only file'
fi
printf '%s\n' "$REMOVE_PREVIEW" | awk '
  /^--- / { inside = 1 }
  inside && /^wizard: / { inside = 0 }
  inside { print }
' >"$TEMP_ROOT/remove.patch"
cp -- "$REMOVE_MANAGED" "$TEMP_ROOT/remove-copy.zsh"
if patch --silent -o "$TEMP_ROOT/remove-patched.zsh" "$TEMP_ROOT/remove-copy.zsh" \
  <"$TEMP_ROOT/remove.patch" >/dev/null 2>&1 &&
  [[ -f "$TEMP_ROOT/remove-patched.zsh" ]] &&
  [[ ! -s "$TEMP_ROOT/remove-patched.zsh" ]]; then
  pass 'removal preview diff clears the managed file cleanly'
else
  fail 'removal preview diff clears the managed file cleanly'
fi
REMOVE_APPLY=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$REMOVE_CONFIG" \
  "$ROOT/scripts/wizard" --config "$REMOVE_CONFIG" --apply \
  --unset history_size 2>&1)
REMOVE_APPLY_RC=$?
assert_eq 0 "$REMOVE_APPLY_RC" 'wizard applies removal of the last managed setting'
[[ ! -e "$REMOVE_MANAGED" ]] && pass 'wizard apply removes the managed file' ||
  fail 'wizard apply removes the managed file'
assert_contains "$REMOVE_APPLY" "removed $REMOVE_MANAGED" \
  'wizard apply reports the managed file removal'

# Steam 14c: with no managed file and no requested settings, preview reports no
# changes instead of proposing a header-only file.
EMPTY_CONFIG="$TEMP_ROOT/empty/my-perfect-zsh"
mkdir -p "$EMPTY_CONFIG/local.d"
EMPTY_PREVIEW=$(HOME="$TEMP_ROOT/home" MPZ_USER_CONFIG_DIR="$EMPTY_CONFIG" \
  "$ROOT/scripts/wizard" --config "$EMPTY_CONFIG" --print 2>&1)
EMPTY_PREVIEW_RC=$?
assert_eq 0 "$EMPTY_PREVIEW_RC" 'wizard previews an empty configuration without errors'
assert_contains "$EMPTY_PREVIEW" 'no changes' \
  'wizard reports no changes when no managed file or settings exist'
if [[ "$EMPTY_PREVIEW" != *'+++'* && "$EMPTY_PREVIEW" != *'typeset -g'* &&
  "$EMPTY_PREVIEW" != *'# Machine-local policy'* ]]; then
  pass 'empty preview shows no header-only creation diff'
else
  fail 'empty preview shows no header-only creation diff'
fi
[[ ! -e "$EMPTY_CONFIG/local.d/50-wizard.zsh" ]] &&
  pass 'empty preview creates no managed file' ||
  fail 'empty preview creates no managed file'

print -r -- "wizard: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
