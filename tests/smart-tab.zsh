#!/usr/bin/env zsh
# Regression tests for the two-stage Tab widget and its file-list guard.
#
# The widget is exercised through a real interactive ZLE session so history
# search, CURSOR placement, and the read -q confirmation are tested as the user
# experiences them.

set -u

ROOT=${0:A:h:h}
typeset -g PASSED=0
typeset -g FAILED=0

ok() {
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
    ok "$message"
  else
    fail "$message (expected '$expected', got '$actual')"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    ok "$message"
  else
    fail "$message (missing '$needle' in '$haystack')"
  fi
}

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    ok "$message"
  else
    fail "$message (unexpected '$needle' in '$haystack')"
  fi
}

if ! zmodload zsh/zpty 2>/dev/null; then
  fail 'zsh/zpty module is available for deterministic Tab testing'
  print -r -- "smart-tab: ${PASSED} passed, ${FAILED} failed"
  exit 1
fi

# Some hosts can load zsh/zpty but cannot allocate a pseudo-terminal without a
# controlling TTY. Probe the ability directly and re-exec the suite once under
# script(1) only when allocation actually fails.
if ! zpty -b mpz_zpty_probe /bin/sh -c 'exit 0' 2>/dev/null; then
  if [[ ${MPZ_ZPTY_REEXEC:-} == 1 ]]; then
    fail 'zsh/zpty can allocate a pseudo-terminal'
    print -u2 -- 'smart-tab: zpty still cannot allocate a pseudo-terminal under script(1); run from an interactive terminal or check pty support (/dev/ptmx)'
    print -r -- "smart-tab: ${PASSED} passed, ${FAILED} failed"
    exit 1
  fi
  if [[ -z ${commands[script]:-} ]]; then
    fail 'zsh/zpty can allocate a pseudo-terminal'
    print -u2 -- 'smart-tab: zpty cannot allocate a pseudo-terminal and script(1) is unavailable; install util-linux script(1) or run from an interactive terminal'
    print -r -- "smart-tab: ${PASSED} passed, ${FAILED} failed"
    exit 1
  fi
  typeset -g ZSH_BIN
  ZSH_BIN=$(command -v zsh 2>/dev/null) || ZSH_BIN=/usr/bin/zsh
  export MPZ_ZPTY_REEXEC=1
  exec ${commands[script]} -qec \
    "stty -onlcr 2>/dev/null; exec ${(q)ZSH_BIN} ${(q)0} ${(q)@}" /dev/null
fi
zpty -d mpz_zpty_probe 2>/dev/null || true

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-smart-tab.XXXXXX") || exit 1
zmodload zsh/system 2>/dev/null || true
typeset -g MPZ_TEST_MAIN_PID=${sysparams[pid]:-$$}
cleanup() {
  if [[ -n ${sysparams[pid]:-} && ${sysparams[pid]} != "$MPZ_TEST_MAIN_PID" ]]; then
    return 0
  fi
  zpty -d mpz_tab_test mpz_fast_tab_test 2>/dev/null || true
  rm -rf -- "$TEMP_ROOT"
}
trap cleanup EXIT INT TERM

HOME_DIR="$TEMP_ROOT/home"
ZDOT="$TEMP_ROOT/zdot"
WORK_DIR="$TEMP_ROOT/work"
BIG_DIR="$WORK_DIR/big"
LOG="$TEMP_ROOT/events.log"
HARNESS="$TEMP_ROOT/harness.zsh"
mkdir -p "$HOME_DIR" "$ZDOT" "$BIG_DIR"
for i in {1..12}; do
  : >"$BIG_DIR/file-$i"
done
: >"$WORK_DIR/alpha.txt"

cat >"$HARNESS" <<'EOF'
_mpz_privacy_accept_line() {
  zle .accept-line
}
bindkey -e
setopt HIST_IGNORE_ALL_DUPS
print -s 'git status'
print -s 'git checkout main'
print -s 'git commit -m test'
source "$MPZ_ROOT/modules/keys.zsh"

# The real completion stack is irrelevant here; this widget stands in for the
# backend so the test can prove which buffer and cursor reached completion.
expand-or-complete() {
  print -r -- "complete|${BUFFER}|${CURSOR}" >> "$MPZ_TEST_OUT"
}
zle -N expand-or-complete

_mpz_tab_probe() {
  print -r -- "state|${BUFFER}|${CURSOR}|${_MPZ_SMART_TAB_PENDING:-0}" >> "$MPZ_TEST_OUT"
  print -r -- "__STEP_DONE__" > /dev/tty
}
zle -N _mpz_tab_probe
bindkey '^X^P' _mpz_tab_probe
PS1='MPZ_TAB_PROMPT> '
EOF

zpty mpz_tab_test env \
  HOME="$HOME_DIR" \
  ZDOTDIR="$ZDOT" \
  XDG_CONFIG_HOME="$TEMP_ROOT/xdg/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/xdg/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/xdg/state" \
  XDG_DATA_HOME="$TEMP_ROOT/xdg/data" \
  MPZ_ROOT="$ROOT" \
  MPZ_TEST_OUT="$LOG" \
  MPZ_TAB_FILE_LIMIT=5 \
  TERM="xterm-256color" \
  /usr/bin/zsh -fi

typeset -g ZPTY_OUT=''
zpty -r mpz_tab_test ZPTY_OUT "*[%#] *"
zpty -w mpz_tab_test "source '$HARNESS'"
zpty -r mpz_tab_test ZPTY_OUT "*MPZ_TAB_PROMPT> *"

probe() {
  zpty -w -n mpz_tab_test $'\x18\x10'
  zpty -r mpz_tab_test ZPTY_OUT "*__STEP_DONE__*"
}

clear_line() {
  zpty -w -n mpz_tab_test $'\x15'
}

log_tail() {
  tail -n 1 "$LOG" 2>/dev/null || true
}

# First Tab fills the newest prefix-matching history entry and moves CURSOR to
# the end; second Tab removes the inserted suffix and calls completion from the
# original typing point.
zpty -w -n mpz_tab_test 'git ch'$'\t'
probe
assert_eq 'state|git checkout main|17|1' "$(log_tail)" \
  'first Tab fills the newest matching history entry'
zpty -w -n mpz_tab_test $'\t'
probe
assert_eq 'state|git ch|6|0' "$(log_tail)" \
  'second Tab restores the typed prefix and clears the pending state'
assert_contains "$(cat "$LOG")" 'complete|git ch|6' \
  'second Tab invokes completion from the original typing point'
clear_line

# A cursor in the middle of the buffer must restore the full original line and
# its cursor position on the second press, not just the typed prefix.
zpty -w -n mpz_tab_test 'git st extra'
zpty -w -n mpz_tab_test $'\x01\x06\x06\x06\x06\x06\x06'
zpty -w -n mpz_tab_test $'\t'
probe
assert_eq 'state|git status|10|1' "$(log_tail)" \
  'first Tab fills matching history when the cursor is mid-line'
zpty -w -n mpz_tab_test $'\t'
probe
assert_eq 'state|git st extra|6|0' "$(log_tail)" \
  'second Tab restores the full mid-line buffer and original cursor'
assert_contains "$(cat "$LOG")" 'complete|git st extra|6' \
  'second Tab completes from the mid-line cursor position'
clear_line

# A cursor at the start of a non-empty line has no history prefix to expand;
# Tab goes straight to completion.
zpty -w -n mpz_tab_test 'git st'
zpty -w -n mpz_tab_test $'\x01'
zpty -w -n mpz_tab_test $'\t'
probe
assert_eq 'state|git st|0|0' "$(log_tail)" \
  'Tab at cursor zero does not fill history'
assert_contains "$(cat "$LOG")" 'complete|git st|0' \
  'Tab at cursor zero invokes completion'
clear_line

# With no matching history, Tab goes straight to completion.
zpty -w -n mpz_tab_test 'ls'$'\t'
probe
assert_eq 'state|ls|2|0' "$(log_tail)" \
  'Tab without history stays in completion mode'
assert_contains "$(cat "$LOG")" 'complete|ls|2' \
  'a non-history Tab calls the completion backend'
clear_line

# A huge file candidate set asks first; declining leaves the buffer untouched
# and never calls completion.
big_line="cat $BIG_DIR/file-"
big_cursor=${#big_line}
complete_before=$(grep -c '^complete|' "$LOG" 2>/dev/null || true)
zpty -w -n mpz_tab_test "cat $BIG_DIR/file-"$'\t'
zpty -r mpz_tab_test ZPTY_OUT '*Show all 12 file matches*'
zpty -w -n mpz_tab_test 'n'
probe
assert_eq "state|cat $BIG_DIR/file-|$big_cursor|0" "$(log_tail)" \
  'declining the large file listing preserves the command line'
complete_after=$(grep -c '^complete|' "$LOG" 2>/dev/null || true)
assert_eq "$complete_before" "$complete_after" \
  'declining the large file listing does not invoke completion'
clear_line

# Accepting the same prompt proceeds to completion.
zpty -w -n mpz_tab_test "cat $BIG_DIR/file-"$'\t'
zpty -r mpz_tab_test ZPTY_OUT '*Show all 12 file matches*'
zpty -w -n mpz_tab_test 'y'
probe
assert_contains "$(cat "$LOG")" "complete|cat $BIG_DIR/file-|$big_cursor" \
  'accepting the large file listing proceeds to completion'

zpty -w mpz_tab_test 'exit'
zpty -d mpz_tab_test 2>/dev/null || true

# Fast-startup mode initializes completion and fzf-tab lazily on the first
# completion request, when Tab is already bound to _mpz_smart_tab. fzf-tab
# captures the current Tab widget as its fallback; if it captures smart Tab,
# free-text completion recurses until zsh hits FUNCNEST. Exercise the real
# .zshrc lazy-loading path with real fzf-tab and a fake fzf binary.
FAST_ROOT="$TEMP_ROOT/fast"
FAST_HOME="$FAST_ROOT/home"
FAST_CONFIG="$FAST_ROOT/config"
FAST_ZDOT="$FAST_ROOT/zdot"
FAST_BIN="$FAST_ROOT/bin"
FAST_WORK="$FAST_ROOT/work"
FAST_LOG="$FAST_ROOT/events.log"
FAST_BOOT="$FAST_ROOT/boot.zsh"
FAST_HARNESS="$FAST_ROOT/harness.zsh"
mkdir -p "$FAST_HOME" "$FAST_CONFIG/my-perfect-zsh" "$FAST_ZDOT" "$FAST_BIN" \
  "$FAST_WORK" "$FAST_ROOT/cache" "$FAST_ROOT/data" "$FAST_ROOT/state"
: >"$FAST_WORK/file-a"
: >"$FAST_WORK/file-b"
ln -s "$ROOT/.zshrc" "$FAST_ZDOT/.zshrc"
ln -s "$ROOT/.zshenv" "$FAST_ZDOT/.zshenv"

cat >"$FAST_CONFIG/my-perfect-zsh/local.zsh" <<'EOF'
typeset -g MPZ_FAST_STARTUP=1
typeset -g MPZ_STARTUP_FASTFETCH=0
typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(dir)
EOF

# fzf-tab runs fzf with stdin tied to its candidate file. Exit without a choice
# after printing a reliable marker to the terminal so the test does not depend
# on host SSH completion data or real interactive fzf rendering.
cat >"$FAST_BIN/fzf" <<'EOF'
#!/bin/sh
printf '%s\n' '__FAKE_FZF_CALLED__' >/dev/tty
exit 1
EOF
chmod +x "$FAST_BIN/fzf"

# fzf-tab probes typed-ahead input with `dd iflag=nonblock < /dev/tty`.
# Some coreutils builds block in a pty with no pending input, so this isolated
# PATH provides a quiet shim that exits without reading the terminal.
for _fast_dd in gdd dd; do
  printf '%s\n' '#!/bin/sh' 'exit 1' >"$FAST_BIN/$_fast_dd"
  chmod +x "$FAST_BIN/$_fast_dd"
done
unset _fast_dd

cat >"$FAST_HARNESS" <<'EOF'
_mpz_fast_tab_probe() {
  local _mpz_binding=$(bindkey '^I')
  print -r -- "probe|${BUFFER}|${CURSOR}|${_MPZ_SMART_TAB_PENDING:-0}|${_ftb_orig_widget:-none}|${_mpz_binding##* }|${MPZ_FAST_COMPLETION_READY:-0}|$(( $+functions[fzf-tab-complete] ))" >> "$MPZ_TEST_OUT"
  print -r -- "__FAST_TAB_DONE__" > /dev/tty
}
zle -N _mpz_fast_tab_probe
bindkey '^X^P' _mpz_fast_tab_probe
EOF

cat >"$FAST_BOOT" <<'EOF'
cd "$MPZ_TEST_WORK" || exit 1
print -s 'cat file-old'
source "$MPZ_TEST_HARNESS"
print -r -- "READY_${:-BOOT}"
EOF

zpty -b mpz_fast_tab_test env \
  HOME="$FAST_HOME" \
  ZDOTDIR="$FAST_ZDOT" \
  XDG_CONFIG_HOME="$FAST_CONFIG" \
  XDG_CACHE_HOME="$FAST_ROOT/cache" \
  XDG_STATE_HOME="$FAST_ROOT/state" \
  XDG_DATA_HOME="$FAST_ROOT/data" \
  PATH="$FAST_BIN:$PATH" \
  MPZ_TEST_OUT="$FAST_LOG" \
  MPZ_TEST_WORK="$FAST_WORK" \
  MPZ_TEST_HARNESS="$FAST_HARNESS" \
  TERM="xterm-256color" \
  /usr/bin/zsh -i

typeset -g FAST_OUTPUT='' FAST_UNREAD=''
fast_read() {
  local pattern="$1" chunk='' needle=''
  needle=${pattern#\*}
  needle=${needle%\*}
  local -i deadline=$((SECONDS + 15))
  while ((SECONDS < deadline)); do
    chunk=''
    zpty -r mpz_fast_tab_test chunk || true
    FAST_OUTPUT+="$chunk"
    FAST_UNREAD+="$chunk"
    if [[ "$FAST_UNREAD" == *"$needle"* ]]; then
      FAST_UNREAD=''
      return 0
    fi
    [[ -n "$chunk" ]] || sleep 0.02
  done
  fail "fast startup pty wait timed out for $needle"
  zpty -d mpz_fast_tab_test 2>/dev/null || true
  print -r -- "smart-tab: ${PASSED} passed, ${FAILED} failed"
  exit 1
}

zpty -w mpz_fast_tab_test "source '$FAST_BOOT'"
fast_read "*READY_BOOT*"
zpty -w -n mpz_fast_tab_test 'cat file-'$'\t'
zpty -w -n mpz_fast_tab_test $'\x18\x10'
fast_read "*__FAST_TAB_DONE__*"
assert_eq 'probe|cat file-old|12|1|none|_mpz_smart_tab|0|0' \
  "$(tail -n 1 "$FAST_LOG")" \
  'fast startup first Tab fills matching history without loading completion'

zpty -w -n mpz_fast_tab_test $'\t'
fast_read "*__FAKE_FZF_CALLED__*"
zpty -w -n mpz_fast_tab_test $'\x18\x10'
fast_read "*__FAST_TAB_DONE__*"
assert_not_contains "$FAST_OUTPUT" 'maximum nested function level' \
  'fast startup Tab completion does not recurse into smart Tab'
assert_eq 'probe|cat file-|9|0|expand-or-complete|_mpz_smart_tab|1|1' \
  "$(tail -n 1 "$FAST_LOG")" \
  'fast startup fzf-tab wraps native completion while smart Tab stays bound'

# A later completion cycle must reuse the already-loaded fzf-tab without
# rebinding Tab to fzf-tab-complete or recursing back into smart Tab.
zpty -w -n mpz_fast_tab_test $'\t'
zpty -w -n mpz_fast_tab_test $'\t'
fast_read "*__FAKE_FZF_CALLED__*"
zpty -w -n mpz_fast_tab_test $'\x18\x10'
fast_read "*__FAST_TAB_DONE__*"
assert_not_contains "$FAST_OUTPUT" 'maximum nested function level' \
  'repeated Tab completion does not recurse into smart Tab'
assert_eq 'probe|cat file-|9|0|expand-or-complete|_mpz_smart_tab|1|1' \
  "$(tail -n 1 "$FAST_LOG")" \
  'repeated Tab completion keeps fzf-tab and smart Tab bindings stable'

zpty -w mpz_fast_tab_test 'exit'
zpty -d mpz_fast_tab_test 2>/dev/null || true

print -r -- "smart-tab: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
