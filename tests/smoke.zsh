#!/usr/bin/env zsh
# Interface, privacy, fallback, and parent-shell regression tests.

set -u

# The default smoke suite covers full startup; a caller's fast-mode opt-in is
# exercised explicitly by the dedicated fast-start assertions below.
unset MPZ_FAST_STARTUP MPZ_STARTUP_FASTFETCH MPZ_FAST_COMPLETION_READY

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

assert_not_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" != *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (unexpected '$needle')"
  fi
}

assert_no_stderr() {
  local file="$1" message="$2" bytes text

  bytes=$(wc -c <"$file" 2>/dev/null || print -r -- 0)
  if ((bytes == 0)); then
    pass "$message"
  else
    text=$(tr '\n' ' ' <"$file")
    fail "$message (bytes=$bytes: $text)"
  fi
}

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-smoke.XXXXXX") || exit 1
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

typeset -g HAVE_ATUIN=0
typeset -g HAVE_FZF=0
typeset -g HAVE_ZOXIDE=0
(($+commands[atuin])) && HAVE_ATUIN=1
(($+commands[fzf])) && HAVE_FZF=1
(($+commands[zoxide])) && HAVE_ZOXIDE=1

export ATUIN_HOME="$TEMP_ROOT/atuin-home"
export ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin"
export XDG_DATA_HOME="$TEMP_ROOT/data"
mkdir -p "$ATUIN_HOME" "$TEMP_ROOT/config/atuin" "$TEMP_ROOT/data"
cp "$ROOT/config/atuin/config.toml" "$TEMP_ROOT/config/atuin/config.toml"

mkdir -p \
  "$TEMP_ROOT/home" \
  "$TEMP_ROOT/zdot" \
  "$TEMP_ROOT/config" \
  "$TEMP_ROOT/cache" \
  "$TEMP_ROOT/state" \
  "$TEMP_ROOT/shims" \
  "$TEMP_ROOT/config/my-perfect-zsh"
cat >"$TEMP_ROOT/config/my-perfect-zsh/local.zsh" <<'EOF'
typeset -g POWERLEVEL9K_LEFT_PROMPT_ELEMENTS=(dir)
typeset -g POWERLEVEL9K_MPZ_LOCAL_PROMPT_MARKER=preserved
EOF
ln -s "$ROOT/.zshrc" "$TEMP_ROOT/zdot/.zshrc"
ln -s "$ROOT/.zshenv" "$TEMP_ROOT/zdot/.zshenv"

# Instrument commands that must never run during startup. The shims are
# discoverable so optional integrations initialize, but they log any call. The
# bun shim also makes a host without Bun exercise the deferred completion path.
for command_name in fetch fastfetch bun thefuck python python3 fzf curl wget; do
  cat >"$TEMP_ROOT/shims/$command_name" <<'EOF'
#!/bin/sh
printf '%s\n' "${0##*/}" >> "$MPZ_TEST_LOG"
exit 127
EOF
  chmod +x "$TEMP_ROOT/shims/$command_name"
done

run_test_shell() {
  HOME="$TEMP_ROOT/home" \
    XDG_CONFIG_HOME="$TEMP_ROOT/config" \
    XDG_CACHE_HOME="$TEMP_ROOT/cache" \
    XDG_STATE_HOME="$TEMP_ROOT/state" \
    XDG_DATA_HOME="$TEMP_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$TEMP_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/startup.log" \
    command /usr/bin/zsh -lic "$1"
}

run_fast_shell() {
  HOME="$TEMP_ROOT/home" \
    XDG_CONFIG_HOME="$TEMP_ROOT/config" \
    XDG_CACHE_HOME="$TEMP_ROOT/cache" \
    XDG_STATE_HOME="$TEMP_ROOT/state" \
    XDG_DATA_HOME="$TEMP_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$TEMP_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/fast-startup.log" \
    MPZ_FAST_STARTUP=1 \
    MPZ_STARTUP_FASTFETCH=0 \
    command /usr/bin/zsh -lic "$1"
}

run_test_shell 'exit' >"$TEMP_ROOT/startup.out" 2>"$TEMP_ROOT/startup.err"
STARTUP_RC=$?
assert_eq 0 "$STARTUP_RC" 'isolated startup exits successfully'
assert_eq 0 "$(wc -c <"$TEMP_ROOT/startup.out")" 'startup emits no stdout'
assert_no_stderr "$TEMP_ROOT/startup.err" 'startup emits no stderr'
assert_eq 700 "$(stat -c '%a' "$TEMP_ROOT/config/my-perfect-zsh")" \
  'machine-local configuration directory has mode 700'
assert_eq 600 "$(stat -c '%a' "$TEMP_ROOT/cache/fast-syntax-highlighting/secondary_theme.zsh")" \
  'fast-syntax-highlighting theme cache has mode 600'
if [[ -s "$TEMP_ROOT/startup.log" ]]; then
  fail 'startup does not run fetch, fastfetch, Bun, Python, fzf, thefuck, curl, or wget'
else
  pass 'startup does not run fetch, fastfetch, Bun, Python, fzf, thefuck, curl, or wget'
fi

# Fast-start mode must be quiet, skip eager integrations, and bind Tab to the
# lazy completion loader without initializing compinit at startup.
run_fast_shell 'exit' >"$TEMP_ROOT/fast-startup.out" 2>"$TEMP_ROOT/fast-startup.err"
FAST_STARTUP_RC=$?
assert_eq 0 "$FAST_STARTUP_RC" 'fast startup exits successfully'
assert_eq 0 "$(wc -c <"$TEMP_ROOT/fast-startup.out")" 'fast startup emits no stdout'
assert_no_stderr "$TEMP_ROOT/fast-startup.err" 'fast startup emits no stderr'
FAST_PROBE=$(run_fast_shell '
  print -r -- "atuin=${+functions[_atuin_search]} syntax=${+functions[fast_syntax]} complete=${+functions[_main_complete]} fast=${+functions[_mpz_fast_complete]}"
  print -r -- "tab=$(bindkey -M emacs "^I")"
' 2>"$TEMP_ROOT/fast-probe.err")
FAST_PROBE_RC=$?
assert_eq 0 "$FAST_PROBE_RC" 'fast startup probe exits successfully'
assert_no_stderr "$TEMP_ROOT/fast-probe.err" 'fast startup probe emits no stderr'
assert_contains "$FAST_PROBE" 'atuin=0 syntax=0 complete=0 fast=1' \
  'fast startup defers optional integrations and installs the lazy completion loader'
assert_contains "$FAST_PROBE" 'tab="^I" _mpz_smart_tab' \
  'fast startup binds Tab to smart Tab with the lazy completion backend'

# A state path that cannot be created must degrade quietly instead of printing
# mkdir errors or trying to write history into a nonexistent directory.
UNWRITABLE_ROOT="$TEMP_ROOT/unwritable"
mkdir -p \
  "$UNWRITABLE_ROOT/home" \
  "$UNWRITABLE_ROOT/zdot" \
  "$UNWRITABLE_ROOT/config" \
  "$UNWRITABLE_ROOT/cache" \
  "$UNWRITABLE_ROOT/data"
ln -s "$ROOT/.zshrc" "$UNWRITABLE_ROOT/zdot/.zshrc"
ln -s "$ROOT/.zshenv" "$UNWRITABLE_ROOT/zdot/.zshenv"
: >"$UNWRITABLE_ROOT/state-file"
UNWRITABLE_OUT=$(
  HOME="$UNWRITABLE_ROOT/home" \
    XDG_CONFIG_HOME="$UNWRITABLE_ROOT/config" \
    XDG_CACHE_HOME="$UNWRITABLE_ROOT/cache" \
    XDG_STATE_HOME="$UNWRITABLE_ROOT/state-file" \
    XDG_DATA_HOME="$UNWRITABLE_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$UNWRITABLE_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/unwritable.log" \
    /usr/bin/zsh -lic 'print -r -- "HFILE=$HISTFILE"' \
    2>"$UNWRITABLE_ROOT/startup.err"
)
UNWRITABLE_RC=$?
assert_eq 0 "$UNWRITABLE_RC" 'startup succeeds when the state directory is unavailable'
assert_eq 'HFILE=/dev/null' "$UNWRITABLE_OUT" \
  'unavailable state directory falls back to a safe history file'
assert_no_stderr "$UNWRITABLE_ROOT/startup.err" \
  'unavailable state directory emits no startup diagnostics'

# An unwritable cache directory must similarly skip the optional syntax theme
# quietly instead of leaking mkdir/chmod diagnostics into startup.
UNWRITABLE_CACHE_ROOT="$TEMP_ROOT/unwritable-cache"
mkdir -p \
  "$UNWRITABLE_CACHE_ROOT/home" \
  "$UNWRITABLE_CACHE_ROOT/zdot" \
  "$UNWRITABLE_CACHE_ROOT/config" \
  "$UNWRITABLE_CACHE_ROOT/state" \
  "$UNWRITABLE_CACHE_ROOT/data"
ln -s "$ROOT/.zshrc" "$UNWRITABLE_CACHE_ROOT/zdot/.zshrc"
ln -s "$ROOT/.zshenv" "$UNWRITABLE_CACHE_ROOT/zdot/.zshenv"
: >"$UNWRITABLE_CACHE_ROOT/cache-file"
UNWRITABLE_CACHE_OUT=$(
  HOME="$UNWRITABLE_CACHE_ROOT/home" \
    XDG_CONFIG_HOME="$UNWRITABLE_CACHE_ROOT/config" \
    XDG_CACHE_HOME="$UNWRITABLE_CACHE_ROOT/cache-file" \
    XDG_STATE_HOME="$UNWRITABLE_CACHE_ROOT/state" \
    XDG_DATA_HOME="$UNWRITABLE_CACHE_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$UNWRITABLE_CACHE_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/unwritable-cache.log" \
    /usr/bin/zsh -lic 'print -r -- OK' \
    2>"$UNWRITABLE_CACHE_ROOT/startup.err"
)
UNWRITABLE_CACHE_RC=$?
assert_eq 0 "$UNWRITABLE_CACHE_RC" 'startup succeeds when the cache directory is unavailable'
assert_eq 'OK' "$UNWRITABLE_CACHE_OUT" 'unavailable cache directory still starts the shell'
assert_no_stderr "$UNWRITABLE_CACHE_ROOT/startup.err" \
  'unavailable cache directory emits no startup diagnostics'

# Unset, empty, and relative XDG base directories normalize to absolute values
# under HOME before the runtime derives MPZ_USER_CONFIG_DIR from them.
XDG_ISOLATED_HOME="$TEMP_ROOT/xdg-home"
mkdir -p "$XDG_ISOLATED_HOME"
XDG_NORMALIZED=$(
  cd "$TEMP_ROOT" || exit 1
  env -u XDG_CACHE_HOME \
    HOME="$XDG_ISOLATED_HOME" \
    XDG_CONFIG_HOME='relative/path' \
    XDG_STATE_HOME='' \
    XDG_DATA_HOME="$TEMP_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$TEMP_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/xdg.log" \
    /usr/bin/zsh -lic \
    'print -r -- "$XDG_CONFIG_HOME|$XDG_CACHE_HOME|$XDG_STATE_HOME|$MPZ_USER_CONFIG_DIR"' \
    2>"$TEMP_ROOT/xdg-normalize.err"
)
assert_no_stderr "$TEMP_ROOT/xdg-normalize.err" \
  'XDG normalization emits no startup diagnostics'
XDG_CONFIG_VALUE=${XDG_NORMALIZED%%|*}
XDG_REMAINDER=${XDG_NORMALIZED#*|}
XDG_CACHE_VALUE=${XDG_REMAINDER%%|*}
XDG_REMAINDER=${XDG_REMAINDER#*|}
XDG_STATE_VALUE=${XDG_REMAINDER%%|*}
XDG_MPZ_VALUE=${XDG_REMAINDER#*|}
assert_eq "$XDG_ISOLATED_HOME/.config" "$XDG_CONFIG_VALUE" \
  'relative XDG_CONFIG_HOME normalizes to an absolute path under HOME'
assert_eq "$XDG_ISOLATED_HOME/.cache" "$XDG_CACHE_VALUE" \
  'unset XDG_CACHE_HOME normalizes to an absolute path under HOME'
assert_eq "$XDG_ISOLATED_HOME/.local/state" "$XDG_STATE_VALUE" \
  'empty XDG_STATE_HOME normalizes to an absolute path under HOME'
assert_eq "$XDG_ISOLATED_HOME/.config/my-perfect-zsh" "$XDG_MPZ_VALUE" \
  'MPZ_USER_CONFIG_DIR derives from the normalized XDG_CONFIG_HOME'

# An absolute custom XDG base directory remains authoritative.
XDG_CUSTOM=$(
  cd "$TEMP_ROOT" || exit 1
  HOME="$XDG_ISOLATED_HOME" \
    XDG_CONFIG_HOME="$TEMP_ROOT/xdg-custom/config" \
    XDG_CACHE_HOME="$TEMP_ROOT/xdg-custom/cache" \
    XDG_STATE_HOME="$TEMP_ROOT/xdg-custom/state" \
    XDG_DATA_HOME="$TEMP_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$TEMP_ROOT/zdot" \
    PATH="$TEMP_ROOT/shims:$PATH" \
    MPZ_TEST_LOG="$TEMP_ROOT/xdg-custom.log" \
    /usr/bin/zsh -lic \
    'print -r -- "$XDG_CONFIG_HOME|$XDG_CACHE_HOME|$XDG_STATE_HOME|$MPZ_USER_CONFIG_DIR"' \
    2>/dev/null
)
assert_eq "$TEMP_ROOT/xdg-custom/config|$TEMP_ROOT/xdg-custom/cache|$TEMP_ROOT/xdg-custom/state|$TEMP_ROOT/xdg-custom/config/my-perfect-zsh" \
  "$XDG_CUSTOM" 'absolute custom XDG base directories are preserved'

cat >"$TEMP_ROOT/probe.zsh" <<'EOF'
for keymap in emacs viins vicmd; do
  for entry in 'ctrl_r|^R' 'ctrl_t|^T' 'alt_c|\ec' 'tab|^I' 'up|^[[A' 'down|^[[B' 'question|\?' 'slash|/'; do
    key_name=${entry%%|*}
    sequence=${entry#*|}
    binding=$(bindkey -M "$keymap" "$sequence")
    print -r -- "binding|$keymap|$key_name|${binding##* }"
  done
done
zmodload zsh/zleparameter 2>/dev/null || true
fzf_history_widget="${widgets[fzf-history-widget]-}"
if [[ "$fzf_history_widget" == user:*fzf-history-widget ]]; then
  print -r -- "widget|fzf_history|registered"
elif [[ -z "$fzf_history_widget" ]]; then
  print -r -- "widget|fzf_history|none"
else
  print -r -- "widget|fzf_history|$fzf_history_widget"
fi
print -r -- "function|atuin|$(( $+functions[_atuin_search] ))"
print -r -- "function|zoxide|$(( $+functions[z] ))"
print -r -- "function|lazy_fuck|$(( $+functions[fuck] ))"
print -r -- "function|lazy_extract|$(( $+functions[extract] ))"
print -r -- "function|bun|$(( $+functions[_bun] ))"
print -r -- "function|fzf_history|$(( $+functions[fzf-history-widget] ))"
print -r -- "function|fzf_completion|$(( $+functions[fzf-completion] ))"
print -r -- "completion|mpz|${_comps[mpz]-none}"
print -r -- "completion|atuin|${_comps[atuin]-none}"
print -r -- "completion|zoxide|${_comps[zoxide]-none}"
print -r -- "completion|bun|${_comps[bun]-none}"
print -r -- "function|fast_syntax|$(( $+functions[_zsh_highlight] ))"
print -r -- "function|gitstatus_daemon|$(( $+functions[gitstatus_start_p9k_] ))"
print -r -- "setting|gitstatus_auto_install|${GITSTATUS_AUTO_INSTALL-unset}"
print -r -- "setting|disable_gitstatus|${POWERLEVEL9K_DISABLE_GITSTATUS-unset}"
print -r -- "local|prompt_marker|${POWERLEVEL9K_MPZ_LOCAL_PROMPT_MARKER-unset}"
print -r -- "local|left_prompt|${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS[*]}"
EOF
run_test_shell "source '$TEMP_ROOT/probe.zsh'" >"$TEMP_ROOT/probe.out" 2>"$TEMP_ROOT/probe.err"
PROBE=$(<"$TEMP_ROOT/probe.out")

typeset -a EXPECTED_BINDINGS
EXPECTED_BINDINGS=(
  'binding|emacs|up|_mpz_up_line_or_history'
  'binding|viins|up|_mpz_up_line_or_history'
  'binding|vicmd|up|_mpz_up_line_or_history'
  'binding|emacs|down|_mpz_down_line_or_history'
  'binding|viins|down|_mpz_down_line_or_history'
  'binding|vicmd|down|_mpz_down_line_or_history'
  'binding|emacs|question|self-insert'
  'binding|viins|question|self-insert'
  'binding|vicmd|question|vi-history-search-forward'
  'binding|vicmd|slash|vi-history-search-backward'
)
if ((HAVE_ATUIN)); then
  EXPECTED_BINDINGS+=(
    'binding|emacs|ctrl_r|atuin-search'
    'binding|viins|ctrl_r|atuin-search-viins'
    'binding|vicmd|ctrl_r|atuin-search'
  )
elif ((HAVE_FZF)); then
  EXPECTED_BINDINGS+=(
    'binding|emacs|ctrl_r|fzf-history-widget'
    'binding|viins|ctrl_r|fzf-history-widget'
    'binding|vicmd|ctrl_r|fzf-history-widget'
  )
else
  EXPECTED_BINDINGS+=(
    'binding|emacs|ctrl_r|undefined-key'
    'binding|viins|ctrl_r|undefined-key'
    'binding|vicmd|ctrl_r|undefined-key'
  )
fi
if ((HAVE_FZF)); then
  EXPECTED_BINDINGS+=(
    'binding|emacs|ctrl_t|fzf-file-widget'
    'binding|viins|ctrl_t|fzf-file-widget'
    'binding|vicmd|ctrl_t|fzf-file-widget'
    'binding|emacs|alt_c|fzf-cd-widget'
    'binding|viins|alt_c|fzf-cd-widget'
    'binding|vicmd|alt_c|fzf-cd-widget'
  )
else
  EXPECTED_BINDINGS+=(
    'binding|emacs|ctrl_t|undefined-key'
    'binding|viins|ctrl_t|undefined-key'
    'binding|vicmd|ctrl_t|undefined-key'
    'binding|emacs|alt_c|undefined-key'
    'binding|viins|alt_c|undefined-key'
    'binding|vicmd|alt_c|undefined-key'
  )
fi
EXPECTED_BINDINGS+=(
  'binding|emacs|tab|_mpz_smart_tab'
  'binding|viins|tab|_mpz_smart_tab'
  'binding|vicmd|tab|_mpz_smart_tab'
)
for expected_line in "${EXPECTED_BINDINGS[@]}"; do
  assert_contains "$PROBE" "$expected_line" "binding ownership: $expected_line"
done
if ((HAVE_ATUIN)); then
  assert_contains "$PROBE" 'function|atuin|1' 'Atuin state exists in the parent shell'
else
  assert_contains "$PROBE" 'function|atuin|0' 'Atuin state is absent without Atuin'
fi
if ((HAVE_ZOXIDE)); then
  assert_contains "$PROBE" 'function|zoxide|1' 'zoxide state exists in the parent shell'
else
  assert_contains "$PROBE" 'function|zoxide|0' 'zoxide state is absent without zoxide'
fi
assert_contains "$PROBE" 'function|lazy_fuck|1' 'lazy fuck wrapper exists in the parent shell'
assert_contains "$PROBE" 'function|lazy_extract|1' 'lazy extract wrapper exists in the parent shell'
assert_contains "$PROBE" 'function|bun|1' \
  'deferred Bun completion exists when Bun is discoverable'
if ((HAVE_FZF)); then
  assert_contains "$PROBE" 'function|fzf_history|1' 'fzf history fallback function is available'
  assert_contains "$PROBE" 'widget|fzf_history|registered' \
    'fzf history fallback is registered as a ZLE widget'
else
  assert_contains "$PROBE" 'function|fzf_history|0' 'fzf history fallback is absent without fzf'
  assert_contains "$PROBE" 'widget|fzf_history|none' \
    'fzf history fallback widget is absent without fzf'
fi
assert_contains "$PROBE" 'function|fzf_completion|0' 'fzf completion widget is absent'
assert_contains "$PROBE" 'completion|mpz|_mpz' 'MPZ registers its own CLI completion'
assert_contains "$PROBE" 'function|fast_syntax|1' \
  'fast-syntax-highlighting is active in the parent shell'
assert_contains "$PROBE" 'function|gitstatus_daemon|0' \
  'Powerlevel10k does not load the gitstatus daemon'
assert_contains "$PROBE" 'setting|gitstatus_auto_install|0' \
  'Powerlevel10k gitstatus auto-installation is disabled'
assert_contains "$PROBE" 'setting|disable_gitstatus|true' \
  'Powerlevel10k uses the local vcs_info fallback'
assert_contains "$PROBE" 'local|prompt_marker|preserved' \
  'machine-local prompt policy survives the project baseline'
assert_contains "$PROBE" 'local|left_prompt|dir' \
  'machine-local prompt elements remain authoritative'
assert_not_contains "$PROBE" 'atuin-ai' 'Atuin AI is not bound'

# Inherited prompt globals must be cleared by p10k.zsh without leaking the
# EXTENDED_GLOB option it needs for `~` exclusions, while preserving the
# gitstatus directory override.
P10K_PROBE=$(/usr/bin/zsh -fc '
  typeset -g POWERLEVEL9K_STALE_SETTING=stale
  typeset -g DEFAULT_USER=stale-user
  typeset -g POWERLEVEL9K_GITSTATUS_DIR=/keep/gitstatus
  source "$1" || exit 1
  print -r -- "stale=${POWERLEVEL9K_STALE_SETTING-unset}"
  print -r -- "user=${DEFAULT_USER-unset}"
  print -r -- "gitstatus=${POWERLEVEL9K_GITSTATUS_DIR-unset}"
  print -r -- "elements=${POWERLEVEL9K_LEFT_PROMPT_ELEMENTS[*]}"
  print -r -- "extended=${options[extendedglob]}"
' zsh "$ROOT/config/p10k.zsh" 2>&1)
P10K_PROBE_RC=$?
assert_eq 0 "$P10K_PROBE_RC" 'p10k prompt config probe succeeds'
assert_contains "$P10K_PROBE" 'stale=unset' \
  'p10k prompt config clears inherited Powerlevel10k parameters'
assert_contains "$P10K_PROBE" 'user=unset' \
  'p10k prompt config clears inherited DEFAULT_USER'
assert_contains "$P10K_PROBE" 'gitstatus=/keep/gitstatus' \
  'p10k prompt config preserves POWERLEVEL9K_GITSTATUS_DIR'
assert_contains "$P10K_PROBE" 'elements=os_icon dir vcs newline prompt_char' \
  'p10k prompt config restores repository prompt elements'
assert_contains "$P10K_PROBE" 'extended=off' \
  'p10k prompt config localizes EXTENDED_GLOB'

# Atuin's absence activates the fzf history fallback.
mkdir -p "$TEMP_ROOT/no-atuin"
cat >"$TEMP_ROOT/no-atuin/atuin" <<'EOF'
#!/bin/sh
exit 127
EOF
chmod +x "$TEMP_ROOT/no-atuin/atuin"
FALLBACK=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  XDG_DATA_HOME="$TEMP_ROOT/data" \
  ATUIN_HOME="$TEMP_ROOT/atuin-home" \
  ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/no-atuin:$TEMP_ROOT/shims:$PATH" \
  MPZ_TEST_LOG="$TEMP_ROOT/fallback.log" \
  /usr/bin/zsh -lic 'bindkey -M emacs "^R"' 2>/dev/null)
if ((HAVE_FZF)); then
  assert_contains "$FALLBACK" 'fzf-history-widget' 'Ctrl-R falls back to fzf history without Atuin'
else
  assert_contains "$FALLBACK" 'undefined-key' 'Ctrl-R is unbound without Atuin or fzf'
fi

# A minimal PATH proves every external integration degrades cleanly.
mkdir -p "$TEMP_ROOT/essential-path"
for command_name in awk sed grep mkdir chmod cp mv rm date sort tail head uname git ps pgrep \
  mktemp ln touch stat id tr cut basename dirname readlink find env bash sh tput hostname realpath; do
  source_path=$(command -v "$command_name" 2>/dev/null) || continue
  ln -s "$source_path" "$TEMP_ROOT/essential-path/$command_name"
done
HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/essential-path" \
  /usr/bin/zsh -lic 'exit' >"$TEMP_ROOT/minimal.out" 2>"$TEMP_ROOT/minimal.err"
MINIMAL_RC=$?
assert_eq 0 "$MINIMAL_RC" 'startup succeeds without optional integrations'
assert_no_stderr "$TEMP_ROOT/minimal.err" 'missing optional integrations emit no stderr'
MINIMAL_BINDINGS=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  XDG_DATA_HOME="$TEMP_ROOT/data" \
  ATUIN_HOME="$TEMP_ROOT/atuin-home" \
  ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/essential-path" \
  /usr/bin/zsh -lic '
    for keymap in emacs viins vicmd; do
      print -r -- "${keymap}|$(bindkey -M $keymap "^R")|$(bindkey -M $keymap "^T")|$(bindkey -M $keymap "\\ec")|$(bindkey -M $keymap "^I")"
    done
  ' 2>/dev/null)
assert_contains "$MINIMAL_BINDINGS" \
  'emacs|"^R" undefined-key|"^T" undefined-key|"^[c" undefined-key|"^I" _mpz_smart_tab' \
  'missing optional integrations unbind navigation keys and keep smart Tab'
assert_contains "$MINIMAL_BINDINGS" \
  'vicmd|"^R" undefined-key|"^T" undefined-key|"^[c" undefined-key|"^I" _mpz_smart_tab' \
  'missing optional integrations unbind reserved keys and keep smart Tab in vi command mode'

# Thefuck keeps its wrapper after a transient failure, then replaces it in the
# parent shell when initialization succeeds.
cat >"$TEMP_ROOT/shims/thefuck" <<'EOF'
#!/bin/sh
if [ "${1-}" = '--shell' ] && [ -f "${MPZ_THEFUCK_READY-}" ]; then
  printf '%s\n' 'fuck() { print -r -- THEFUCK_DEFERRED_OK; }'
  exit 0
fi
exit 127
EOF
chmod +x "$TEMP_ROOT/shims/thefuck"
THEFUCK_RESULT=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/shims:$PATH" \
  MPZ_TEST_LOG="$TEMP_ROOT/lazy.log" \
  MPZ_THEFUCK_READY="$TEMP_ROOT/thefuck.ready" \
  /usr/bin/zsh -lic '
    fuck
    print -r -- "first=$?"
    print -r -- "defined=${+functions[fuck]}"
    touch "$MPZ_THEFUCK_READY"
    fuck
    print -r -- "second=$?"
  ' 2>/dev/null)
assert_contains "$THEFUCK_RESULT" 'first=127' 'thefuck reports a transient initialization failure'
assert_contains "$THEFUCK_RESULT" 'defined=1' 'thefuck wrapper remains available for retry'
assert_contains "$THEFUCK_RESULT" 'THEFUCK_DEFERRED_OK' \
  'thefuck replaces its wrapper after a successful retry'
assert_contains "$THEFUCK_RESULT" 'second=0' 'thefuck retry succeeds'

# Bun completion also remains retryable after a transient initializer failure.
cat >"$TEMP_ROOT/shims/bun" <<'EOF'
#!/bin/sh
if [ "${1-}" = 'completions' ] && [ -f "${MPZ_BUN_READY-}" ]; then
  printf '%s\n' '_bun() { print -r -- BUN_DEFERRED_OK; }' 'compdef _bun bun'
  exit 0
fi
exit 127
EOF
chmod +x "$TEMP_ROOT/shims/bun"
BUN_RESULT=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/shims:$PATH" \
  MPZ_TEST_LOG="$TEMP_ROOT/lazy.log" \
  MPZ_BUN_READY="$TEMP_ROOT/bun.ready" \
  /usr/bin/zsh -lic '
    _bun
    print -r -- "first=$?"
    print -r -- "defined=${+functions[_bun]}"
    touch "$MPZ_BUN_READY"
    _bun
    print -r -- "second=$?"
    print -r -- "registered=${_comps[bun]-none}"
  ' 2>/dev/null)
assert_contains "$BUN_RESULT" 'first=1' 'Bun completion reports a transient initialization failure'
assert_contains "$BUN_RESULT" 'defined=1' 'Bun completion stub remains available for retry'
assert_contains "$BUN_RESULT" 'BUN_DEFERRED_OK' \
  'Bun completion replaces its stub after a successful retry'
assert_contains "$BUN_RESULT" 'second=0' 'Bun completion retry succeeds'
assert_contains "$BUN_RESULT" 'registered=_bun' 'Bun completion registers after deferred initialization'

# Extract initializes in the parent shell and extracts a real archive.
mkdir -p "$TEMP_ROOT/archive-source"
print -r -- payload >"$TEMP_ROOT/archive-source/payload"
tar -czf "$TEMP_ROOT/archive.tar.gz" -C "$TEMP_ROOT/archive-source" payload
EXTRACT_RESULT=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/shims:$PATH" \
  MPZ_TEST_LOG="$TEMP_ROOT/lazy.log" \
  /usr/bin/zsh -lic "cd '$TEMP_ROOT'; extract '$TEMP_ROOT/archive.tar.gz'" 2>/dev/null)
assert_eq '' "$EXTRACT_RESULT" 'extract wrapper produces no unexpected stdout'
if [[ -f "$TEMP_ROOT/archive/payload" ]]; then
  pass 'extract wrapper initializes and extracts in the parent shell'
else
  fail 'extract wrapper initializes and extracts in the parent shell'
fi

# PTY-backed tests verify that leading-space commands are absent from both
# Zsh and Atuin history and that the reserved keys work under ZLE.
if ((HAVE_ATUIN)); then
  assert_eq false "$(ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" atuin config get auto_sync)" \
    'Atuin automatic sync is disabled by default'
  assert_eq false "$(ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" atuin config get update_check)" \
    'Atuin update checks are disabled by default'
  assert_eq true "$(ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" atuin config get secrets_filter)" \
    'Atuin secret filtering is enabled by default'
  assert_eq 'history_filter = ["^\\s+"]' \
    "$(grep -E '^[[:space:]]*history_filter[[:space:]]*=' "$TEMP_ROOT/config/atuin/config.toml")" \
    'Atuin default uses the exact anchored whitespace filter'
  ATUIN_PRIVACY_HOME="$TEMP_ROOT/atuin-privacy-home"
  mkdir -p "$ATUIN_PRIVACY_HOME"
  ATUIN_TAB_ID=$(HOME="$ATUIN_PRIVACY_HOME" \
    ATUIN_HOME="$ATUIN_PRIVACY_HOME/.atuin" \
    XDG_DATA_HOME="$ATUIN_PRIVACY_HOME/data" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    atuin history start --hook -- $'\techo MPZ_ATUIN_TAB_SECRET' 2>/dev/null)
  assert_eq '' "$ATUIN_TAB_ID" 'Atuin excludes tab-prefixed commands'
  ATUIN_VISIBLE_ID=$(HOME="$ATUIN_PRIVACY_HOME" \
    ATUIN_HOME="$ATUIN_PRIVACY_HOME/.atuin" \
    XDG_DATA_HOME="$ATUIN_PRIVACY_HOME/data" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    atuin history start --hook -- 'echo MPZ_ATUIN_VISIBLE' 2>/dev/null)
  if [[ -n "$ATUIN_VISIBLE_ID" ]]; then
    pass 'Atuin accepts an ordinary command'
  else
    fail 'Atuin accepts an ordinary command'
  fi
fi

HISTORY_HOOK_RESULT=$(HOME="$TEMP_ROOT/home" \
  XDG_CONFIG_HOME="$TEMP_ROOT/config" \
  XDG_CACHE_HOME="$TEMP_ROOT/cache" \
  XDG_STATE_HOME="$TEMP_ROOT/state" \
  ZDOTDIR="$TEMP_ROOT/zdot" \
  PATH="$TEMP_ROOT/shims:$PATH" \
  MPZ_TEST_LOG="$TEMP_ROOT/lazy.log" \
  /usr/bin/zsh -lic '
    print -r -- "defined=${+functions[_mpz_zshaddhistory]}"
    print -r -- "registered=${zshaddhistory_functions[(r)_mpz_zshaddhistory]:-}"
  ' 2>/dev/null)
assert_contains "$HISTORY_HOOK_RESULT" 'defined=1' \
  'Zsh history hook function remains defined after startup'
assert_contains "$HISTORY_HOOK_RESULT" 'registered=_mpz_zshaddhistory' \
  'Zsh history hook remains registered after startup'

# The machine-local seam must let local values win without weakening the core
# baseline, and the core baseline must apply when nothing local sets a value.
# Zsh defines a default HISTSIZE before startup files run, so a parameter that
# exists without a local file is not an override.
LOCAL_OVERRIDE_CONFIG="$TEMP_ROOT/override-config"
mkdir -p "$LOCAL_OVERRIDE_CONFIG/my-perfect-zsh/local.d"
run_override_shell() {
  HOME="$TEMP_ROOT/home" \
    XDG_CONFIG_HOME="$LOCAL_OVERRIDE_CONFIG" \
    XDG_CACHE_HOME="$TEMP_ROOT/cache" \
    XDG_STATE_HOME="$TEMP_ROOT/state" \
    XDG_DATA_HOME="$TEMP_ROOT/data" \
    ATUIN_HOME="$TEMP_ROOT/atuin-home" \
    ATUIN_CONFIG_DIR="$TEMP_ROOT/config/atuin" \
    ZDOTDIR="$TEMP_ROOT/zdot" \
    command /usr/bin/zsh -lic "$1"
}
CORE_HISTORY=$(run_override_shell 'print -r -- "$HISTSIZE|$SAVEHIST|${ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE-unset}"' 2>/dev/null)
assert_eq '50000|50000|fg=8' "$CORE_HISTORY" \
  'core history and autosuggestion defaults apply without local overrides'
cat >"$LOCAL_OVERRIDE_CONFIG/my-perfect-zsh/local.d/60-override.zsh" <<'EOF'
typeset -g HISTSIZE=4321
typeset -g ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE='fg=110,bold'
EOF
OVERRIDDEN_HISTORY=$(run_override_shell 'print -r -- "$HISTSIZE|$SAVEHIST|$ZSH_AUTOSUGGEST_HIGHLIGHT_STYLE"' 2>/dev/null)
assert_eq '4321|50000|fg=110,bold' "$OVERRIDDEN_HISTORY" \
  'machine-local history size and autosuggestion style win over the core baseline'

# The published runtime contains no machine-specific policy.
MACHINE_MATCHES=''
for runtime_file in \
  "$ROOT/.zshrc" "$ROOT/.zshenv" "$ROOT"/modules/*.zsh "$ROOT"/lib/*.zsh \
  "$ROOT/config/p10k.zsh" "$ROOT/config/atuin/config.toml" "$ROOT/config/local.zsh.example"; do
  file_matches=$(grep -Eni '/home/gfardad|/opt/cuda|/opt/miniconda|nordvpn|(^|[^[:alnum:]_])opam([^[:alnum:]_]|$)|pasted\.ir|pycharm|kitty|GOPROXY=direct|GOSUMDB=off|(^|[^[:alnum:]_])conda([^[:alnum:]_]|$)' "$runtime_file" 2>/dev/null) || true
  if [[ -n "$file_matches" ]]; then
    MACHINE_MATCHES+="$file_matches"$'\n'
  fi
done
assert_eq '' "$MACHINE_MATCHES" 'runtime files contain no machine-specific policy'

# Syntax and dependency lock checks.
for runtime_file in \
  "$ROOT/.zshrc" "$ROOT/.zshenv" "$ROOT"/modules/*.zsh "$ROOT"/lib/*.zsh \
  "$ROOT"/tests/*.zsh; do
  if zsh -n "$runtime_file"; then
    pass "syntax: ${runtime_file:t}"
  else
    fail "syntax: ${runtime_file:t}"
  fi
done
INSTALL_CHECK_ARGS=(--check)
if [[ ${MPZ_TEST_ALLOW_VERSION_DRIFT:-} == 1 ]]; then
  INSTALL_CHECK_ARGS+=(--allow-version-drift)
fi
if "$ROOT/scripts/install" "${INSTALL_CHECK_ARGS[@]}" >"$TEMP_ROOT/install-check.out" 2>&1; then
  pass 'vendored dependencies match deps.lock'
else
  fail 'vendored dependencies match deps.lock'
  sed -n '1,120p' "$TEMP_ROOT/install-check.out" >&2
fi

# The on-demand wizard writes machine-local configuration only.
WIZARD_CONFIG="$TEMP_ROOT/wizard-config/my-perfect-zsh"
CORE_FILES=("$ROOT/.zshrc" "$ROOT/.zshenv" "$ROOT"/modules/*.zsh "$ROOT"/config/*.zsh)
CORE_BEFORE=$(sha256sum "${CORE_FILES[@]}" 2>/dev/null | sha256sum | cut -d' ' -f1)

WIZARD_HELP=$("$ROOT/scripts/wizard" --help 2>&1)
assert_eq 0 "$?" 'wizard help exits successfully'
assert_contains "$WIZARD_HELP" '--set S=V' 'wizard documents its settings interface'

WIZARD_SHOW=$(HOME="$TEMP_ROOT/home" \
  "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --show 2>&1)
assert_eq 0 "$?" 'wizard reports an unmanaged machine-local configuration'
assert_contains "$WIZARD_SHOW" 'no managed file yet' 'wizard reports core defaults when nothing is managed'

WIZARD_PREVIEW=$(HOME="$TEMP_ROOT/home" \
  "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --print --set history_size=99 2>&1)
assert_eq 0 "$?" 'wizard preview succeeds'
assert_contains "$WIZARD_PREVIEW" '+typeset -g HISTSIZE=99' 'wizard preview shows the proposed change'
if [[ ! -e "$WIZARD_CONFIG/local.d/50-wizard.zsh" ]]; then
  pass 'wizard preview writes nothing'
else
  fail 'wizard preview writes nothing'
fi

assert_eq 2 "$(
  "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --set bogus=1 --apply >/dev/null 2>&1
  print $?
)" \
  'wizard rejects an unknown setting'
assert_eq 1 "$(
  HOME="$TEMP_ROOT/home" "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --apply --set history_size=nope >/dev/null 2>&1
  print $?
)" \
  'wizard rejects an invalid value'

WIZARD_APPLY=$(HOME="$TEMP_ROOT/home" \
  "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --apply \
  --set prompt_right_elements=status,time 2>&1)
assert_eq 0 "$?" 'wizard applies a machine-local change'
assert_contains "$WIZARD_APPLY" 'wizard: wrote' 'wizard reports the managed file location'
assert_eq 600 "$(stat -c '%a' "$WIZARD_CONFIG/local.d/50-wizard.zsh")" 'wizard file has mode 600'
assert_contains "$(<"$WIZARD_CONFIG/local.d/50-wizard.zsh")" \
  'typeset -g POWERLEVEL9K_RIGHT_PROMPT_ELEMENTS=(status time)' \
  'wizard file carries the chosen value'

WIZARD_TUI=$(printf '1\n3\n\nstatus,time\na\ny\nb\nq\n' |
  HOME="$TEMP_ROOT/home" "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --tui 2>&1)
assert_eq 0 "$?" 'wizard interactive session succeeds'
assert_contains "$WIZARD_TUI" 'write ' 'wizard interactive session confirms before writing'
assert_contains "$WIZARD_TUI" 'wizard: wrote' 'wizard interactive session applies the staged change'
WIZARD_SHOW_AFTER=$(HOME="$TEMP_ROOT/home" \
  "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --show 2>&1)
assert_contains "$WIZARD_SHOW_AFTER" 'prompt_left_elements' 'wizard interactive change is reported'
assert_contains "$WIZARD_SHOW_AFTER" 'status,time' 'wizard interactive change keeps the chosen value'

# The menu shows a one-line description for every managed setting, and the
# description also appears in the help text.
assert_contains "$WIZARD_TUI" 'segments on the left of the prompt' \
  'wizard menu describes each managed setting'
assert_contains "$WIZARD_HELP" 'how many commands Zsh keeps in memory' \
  'wizard help describes each managed setting'

# Declining the confirmation writes nothing, including the first apply.
WIZARD_CANCEL=$(printf '1\n1\n\n777\na\n\nb\nq\n' |
  HOME="$TEMP_ROOT/home" "$ROOT/scripts/wizard" --config "$WIZARD_CONFIG" --tui 2>&1)
assert_contains "$WIZARD_CANCEL" 'wizard: cancelled; nothing was written' \
  'wizard interactive session cancels a declined confirmation'
WIZARD_CANCEL_CONFIG="$TEMP_ROOT/wizard-cancel-config"
WIZARD_CANCEL_OUT=$(printf '1\n1\n\n777\na\n\nb\nq\n' |
  HOME="$TEMP_ROOT/home" "$ROOT/scripts/wizard" --config "$WIZARD_CANCEL_CONFIG" --tui 2>&1)
assert_eq 0 "$?" 'wizard declined confirmation succeeds'
if [[ -e "$WIZARD_CANCEL_CONFIG/local.d/50-wizard.zsh" ]]; then
  fail 'wizard declined confirmation writes no managed file'
else
  pass 'wizard declined confirmation writes no managed file'
fi

CORE_AFTER=$(sha256sum "${CORE_FILES[@]}" 2>/dev/null | sha256sum | cut -d' ' -f1)
assert_eq "$CORE_BEFORE" "$CORE_AFTER" 'wizard does not modify published runtime files'

print -r -- "smoke: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
