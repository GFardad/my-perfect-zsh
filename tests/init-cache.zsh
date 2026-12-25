#!/usr/bin/env zsh
# Cached tool-init regression tests: warm shells reuse Atuin and worktrunk
# init output without launching those binaries, while binary changes or
# corrupted cache files regenerate it.

set -u

ROOT=${0:A:h:h}
typeset -g PASSED=0
typeset -g FAILED=0

ok() {
  (( PASSED++ ))
  print -r -- "ok - $1"
}

fail() {
  (( FAILED++ ))
  print -u2 -- "not ok - $1"
}

assert_eq() {
  local expected="$1" actual="$2" message="$3"
  if [[ "$expected" == "$actual" ]]; then
    ok "$message"
  else
    fail "$message (expected '$expected', got '$actual')"
  fi
}

unset MPZ_FAST_STARTUP MPZ_STARTUP_FASTFETCH MPZ_FAST_COMPLETION_READY

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-init-cache.XXXXXX") || exit 1
trap 'rm -rf -- "$TEMP_ROOT"' EXIT INT TERM

HOME_DIR="$TEMP_ROOT/home"
ZDOT_DIR="$TEMP_ROOT/zdot"
CONFIG_DIR="$TEMP_ROOT/config"
CACHE_DIR="$TEMP_ROOT/cache"
STATE_DIR="$TEMP_ROOT/state"
DATA_DIR="$TEMP_ROOT/data"
ATUIN_HOME_DIR="$TEMP_ROOT/atuin-home"
BIN_DIR="$TEMP_ROOT/bin"
ATUIN_LOG_FILE="$TEMP_ROOT/atuin-shim.log"
WT_LOG_FILE="$TEMP_ROOT/wt-shim.log"
ERR_FILE="$TEMP_ROOT/startup.err"
ATUIN_CACHE="$CACHE_DIR/my-perfect-zsh/atuin-init.zsh"
WT_CACHE="$CACHE_DIR/my-perfect-zsh/worktrunk-init.zsh"

mkdir -p "$HOME_DIR" "$ZDOT_DIR" "$CONFIG_DIR/atuin" "$CACHE_DIR" \
  "$STATE_DIR" "$DATA_DIR" "$ATUIN_HOME_DIR" "$BIN_DIR"
ln -s "$ROOT/.zshenv" "$ZDOT_DIR/.zshenv"
ln -s "$ROOT/.zshrc" "$ZDOT_DIR/.zshrc"
cp "$ROOT/config/atuin/config.toml" "$CONFIG_DIR/atuin/config.toml"
: > "$ATUIN_LOG_FILE"
: > "$WT_LOG_FILE"

write_atuin_shim() {
  local token="$1"
  cat > "$BIN_DIR/atuin" <<EOF
#!/bin/sh
printf 'call\n' >> "$ATUIN_LOG_FILE"
if [ "\$1" = init ]; then
  printf 'typeset -g ATUIN_TEST_INIT=%s\n' '$token'
  printf '%s\n' '_atuin_search() { :; }' '_atuin_search_viins() { :; }' 'zle -N atuin-search _atuin_search' 'zle -N atuin-search-viins _atuin_search_viins' 'zle -N atuin-search-vicmd _atuin_search_viins'
fi
EOF
  chmod +x "$BIN_DIR/atuin"
}

write_wt_shim() {
  local token="$1"
  cat > "$BIN_DIR/wt" <<EOF
#!/bin/sh
printf 'call\n' >> "$WT_LOG_FILE"
if [ "\$1" = config ] && [ "\$2" = shell ] && [ "\$3" = init ]; then
  printf 'typeset -g MPZ_TEST_WT_INIT=%s\n' '$token'
fi
EOF
  chmod +x "$BIN_DIR/wt"
}

run_shell() {
  : > "$ERR_FILE"
  HOME="$HOME_DIR" \
    XDG_CONFIG_HOME="$CONFIG_DIR" \
    XDG_CACHE_HOME="$CACHE_DIR" \
    XDG_STATE_HOME="$STATE_DIR" \
    XDG_DATA_HOME="$DATA_DIR" \
    ATUIN_HOME="$ATUIN_HOME_DIR" \
    ATUIN_CONFIG_DIR="$CONFIG_DIR/atuin" \
    ZDOTDIR="$ZDOT_DIR" \
    PATH="$BIN_DIR:$PATH" \
    /usr/bin/zsh -lic 'print -r -- "atuin=${ATUIN_TEST_INIT:-none}|wt=${MPZ_TEST_WT_INIT:-none}"' 2>"$ERR_FILE"
}

line_count() {
  wc -l < "$1" | tr -d ' '
}

assert_mode() {
  local file="$1" message="$2" mode
  mode=$(stat -c '%a' "$file" 2>/dev/null)
  assert_eq '600' "$mode" "$message"
}

write_atuin_shim 'atuin-first'
write_wt_shim 'wt-first'

FIRST=$(run_shell)
assert_eq 'atuin=atuin-first|wt=wt-first' "$FIRST" 'first shell loads fake Atuin and worktrunk init'
assert_eq '1' "$(line_count "$ATUIN_LOG_FILE")" 'first shell invokes atuin init once'
assert_eq '1' "$(line_count "$WT_LOG_FILE")" 'first shell invokes worktrunk init once'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'first shell emits no startup stderr'
[[ -f "$ATUIN_CACHE" ]] && ok 'Atuin init cache is written' || fail 'Atuin init cache is written'
[[ -f "$WT_CACHE" ]] && ok 'worktrunk init cache is written' || fail 'worktrunk init cache is written'
assert_mode "$ATUIN_CACHE" 'Atuin init cache has mode 600'
assert_mode "$WT_CACHE" 'worktrunk init cache has mode 600'

SECOND=$(run_shell)
assert_eq 'atuin=atuin-first|wt=wt-first' "$SECOND" 'second shell uses both cached inits'
assert_eq '1' "$(line_count "$ATUIN_LOG_FILE")" 'second shell does not invoke atuin init again'
assert_eq '1' "$(line_count "$WT_LOG_FILE")" 'second shell does not invoke worktrunk init again'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'second shell emits no startup stderr'

write_atuin_shim 'atuin-second-version-longer'
THIRD=$(run_shell)
assert_eq 'atuin=atuin-second-version-longer|wt=wt-first' "$THIRD" \
  'changed Atuin binary regenerates its init only'
assert_eq '2' "$(line_count "$ATUIN_LOG_FILE")" 'changed Atuin binary invokes atuin init again'
assert_eq '1' "$(line_count "$WT_LOG_FILE")" 'unchanged worktrunk cache stays warm'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'changed Atuin binary shell emits no startup stderr'

write_wt_shim 'wt-second-version-longer'
FOURTH=$(run_shell)
assert_eq 'atuin=atuin-second-version-longer|wt=wt-second-version-longer' "$FOURTH" \
  'changed worktrunk binary regenerates its init only'
assert_eq '2' "$(line_count "$ATUIN_LOG_FILE")" 'unchanged Atuin cache stays warm'
assert_eq '2' "$(line_count "$WT_LOG_FILE")" 'changed worktrunk binary invokes worktrunk init again'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'changed worktrunk binary shell emits no startup stderr'

printf 'corrupt cache\n' > "$ATUIN_CACHE"
FIFTH=$(run_shell)
assert_eq 'atuin=atuin-second-version-longer|wt=wt-second-version-longer' "$FIFTH" \
  'corrupt Atuin cache is regenerated'
assert_eq '3' "$(line_count "$ATUIN_LOG_FILE")" 'corrupt Atuin cache causes a fresh atuin init'
assert_eq '2' "$(line_count "$WT_LOG_FILE")" 'corrupt Atuin cache does not affect worktrunk cache'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'Atuin regeneration shell emits no startup stderr'

printf 'corrupt cache\n' > "$WT_CACHE"
SIXTH=$(run_shell)
assert_eq 'atuin=atuin-second-version-longer|wt=wt-second-version-longer' "$SIXTH" \
  'corrupt worktrunk cache is regenerated'
assert_eq '3' "$(line_count "$ATUIN_LOG_FILE")" 'corrupt worktrunk cache does not affect Atuin cache'
assert_eq '3' "$(line_count "$WT_LOG_FILE")" 'corrupt worktrunk cache causes a fresh worktrunk init'
assert_eq '0' "$(wc -c < "$ERR_FILE")" 'worktrunk regeneration shell emits no startup stderr'

print -r -- "init-cache: ${PASSED} passed, ${FAILED} failed"
(( FAILED == 0 ))
