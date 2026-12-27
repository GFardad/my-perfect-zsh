#!/usr/bin/env zsh
# Regression tests for the completion ladder and _mpz completion behavior.
#
# Runs an isolated `zsh -fi` session under Zsh's builtin `zsh/zpty` module so
# real completion builtins (compadd, compdescribe, comparguments, comptags)
# execute inside ZLE completion widgets without touching the user's HOME,
# XDG directories, or startup files.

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
  fail 'zsh/zpty module is available for deterministic completion testing'
  print -r -- "completion: ${PASSED} passed, ${FAILED} failed"
  exit 1
fi

# Some hosts can load zsh/zpty but cannot allocate a pseudo-terminal without a
# controlling TTY. Probe the ability directly and re-exec the suite once under
# script(1) only when allocation actually fails.
if ! zpty -b mpz_zpty_probe /bin/sh -c 'exit 0' 2>/dev/null; then
  if [[ ${MPZ_ZPTY_REEXEC:-} == 1 ]]; then
    fail 'zsh/zpty can allocate a pseudo-terminal'
    print -u2 -- 'completion: zpty still cannot allocate a pseudo-terminal under script(1); run from an interactive terminal or check pty support (/dev/ptmx)'
    print -r -- "completion: ${PASSED} passed, ${FAILED} failed"
    exit 1
  fi
  if [[ -z ${commands[script]:-} ]]; then
    fail 'zsh/zpty can allocate a pseudo-terminal'
    print -u2 -- 'completion: zpty cannot allocate a pseudo-terminal and script(1) is unavailable; install util-linux script(1) or run from an interactive terminal'
    print -r -- "completion: ${PASSED} passed, ${FAILED} failed"
    exit 1
  fi
  typeset -g ZSH_BIN
  ZSH_BIN=$(command -v zsh 2>/dev/null) || ZSH_BIN=/usr/bin/zsh
  export MPZ_ZPTY_REEXEC=1
  exec ${commands[script]} -qec \
    "stty -onlcr 2>/dev/null; exec ${(q)ZSH_BIN} ${(q)0} ${(q)@}" /dev/null
fi
zpty -d mpz_zpty_probe 2>/dev/null || true

TEMP_ROOT=$(mktemp -d "${TMPDIR:-/tmp}/mpz-completion.XXXXXX") || exit 1
cleanup() {
  zpty -d mpz_comp_test 2>/dev/null || true
  rm -rf -- "$TEMP_ROOT"
}
trap cleanup EXIT INT TERM

SANDBOX_HOME="$TEMP_ROOT/home"
XDG_CONFIG="$TEMP_ROOT/xdg/config"
XDG_CACHE="$TEMP_ROOT/xdg/cache"
XDG_STATE="$TEMP_ROOT/xdg/state"
XDG_DATA="$TEMP_ROOT/xdg/data"
ZDOT="$TEMP_ROOT/zdot"
WORK_DIR="$TEMP_ROOT/work"
SNAPSHOT_DIR="$XDG_STATE/my-perfect-zsh/snapshots"

mkdir -p \
  "$SANDBOX_HOME" \
  "$XDG_CONFIG" \
  "$XDG_CACHE/zsh" \
  "$XDG_STATE/zsh" \
  "$XDG_DATA" \
  "$ZDOT" \
  "$WORK_DIR/mpz-cwd-sentinel-dir" \
  "$SNAPSHOT_DIR/2026-01-01-baseline" \
  "$SNAPSHOT_DIR/2026-01-02-upgrade"

print -r -- 'sentinel' >"$WORK_DIR/mpz-cwd-sentinel-alpha.txt"

HARNESS="$TEMP_ROOT/harness.zsh"
META_LOG="$TEMP_ROOT/meta.log"
CASES_LOG="$TEMP_ROOT/cases.log"
DIRECT_SPEC="$TEMP_ROOT/direct.zsh"

cat >"$HARNESS" <<'EOF'
source "$MPZ_ROOT/modules/options.zsh"
source "$MPZ_ROOT/modules/completion.zsh"

typeset -a _mpz_test_completers
zstyle -a ':completion:*' completer _mpz_test_completers
{
  print -r -- "completer=${_mpz_test_completers[*]}"
  print -r -- "compdef_mpz=${_comps[mpz]-none}"
} > "$MPZ_TEST_META"

# Shadow compadd inside completion widgets to record actual candidates while
# delegating filter-only (-O/-A/-D) probes and real match insertion unchanged.
_mpz_test_install_compadd_recorder() {
  compadd() {
    local -a _probe_opts _hits
    local -a _args=("$@")
    zparseopts -D -E -K -a _probe_opts O: A: D:
    if (( $#_probe_opts == 0 )); then
      builtin compadd -A _hits "${_args[@]}" 2>/dev/null
      if (( $#_hits > 0 )); then
        _mpz_recorded_hits+=("${_hits[@]}")
      fi
    fi
    builtin compadd "${_args[@]}"
  }
}

_mpz_test_run_main_complete() {
  local -a _mpz_recorded_hits=()
  _mpz_test_install_compadd_recorder
  _main_complete
  local rc=$?
  unfunction compadd 2>/dev/null || true
  print -r -- "MAIN|${BUFFER}|${rc}|${compstate[nmatches]}|${(j:,:)_mpz_recorded_hits}" >> "$MPZ_TEST_CASES"
  print -r -- "__STEP_DONE__" > /dev/tty
}

_mpz_test_run_direct_mpz() {
  local -a _mpz_recorded_hits=()
  local _mpz_case_label=""
  source "$MPZ_TEST_DIRECT"
  _mpz_test_install_compadd_recorder
  _mpz
  local rc=$?
  unfunction compadd 2>/dev/null || true
  print -r -- "DIRECT|${_mpz_case_label}|${rc}|${compstate[nmatches]}|${(j:,:)_mpz_recorded_hits}" >> "$MPZ_TEST_CASES"
  print -r -- "__STEP_DONE__" > /dev/tty
}

zle -C _mpz_test_main_w list-choices _mpz_test_run_main_complete
zle -C _mpz_test_direct_w list-choices _mpz_test_run_direct_mpz
bindkey -e
bindkey '^X^P' _mpz_test_main_w
bindkey '^X^N' _mpz_test_direct_w

cd "$MPZ_TEST_WORK"
PS1='MPZ_TEST_PROMPT> '
EOF

zpty mpz_comp_test env \
  HOME="$SANDBOX_HOME" \
  ZDOTDIR="$ZDOT" \
  XDG_CONFIG_HOME="$XDG_CONFIG" \
  XDG_CACHE_HOME="$XDG_CACHE" \
  XDG_STATE_HOME="$XDG_STATE" \
  XDG_DATA_HOME="$XDG_DATA" \
  MPZ_ROOT="$ROOT" \
  MPZ_VENDOR_DIR="$TEMP_ROOT/no-vendor" \
  MPZ_TEST_META="$META_LOG" \
  MPZ_TEST_CASES="$CASES_LOG" \
  MPZ_TEST_DIRECT="$DIRECT_SPEC" \
  MPZ_TEST_WORK="$WORK_DIR" \
  TERM="xterm-256color" \
  /usr/bin/zsh -fi

typeset -g ZPTY_OUT=''
zpty -r mpz_comp_test ZPTY_OUT "*[%#] *"
zpty -w mpz_comp_test "source '$HARNESS'"
zpty -r mpz_comp_test ZPTY_OUT "*MPZ_TEST_PROMPT> *"

run_main_case() {
  local buf="$1"
  zpty -w -n mpz_comp_test "${buf}"$'\x18\x10'
  zpty -r mpz_comp_test ZPTY_OUT "*__STEP_DONE__*"
  zpty -w -n mpz_comp_test $'\x15'
}

run_direct_case() {
  local label="$1"
  local spec="$2"
  {
    print -r -- "_mpz_case_label=${(q)label}"
    print -r -- "$spec"
  } >"$DIRECT_SPEC"
  zpty -w -n mpz_comp_test $'\x18\x0e'
  zpty -r mpz_comp_test ZPTY_OUT "*__STEP_DONE__*"
  zpty -w -n mpz_comp_test $'\x15'
}

# Drive full _main_complete ladder (exercises completer zstyle + compdef + _mpz).
run_main_case 'mpz '
run_main_case 'mpz snapshot '
run_main_case 'mpz snapshot -'
run_main_case 'mpz snapshot --label '
run_main_case 'mpz check '
run_main_case 'mpz restore show '
run_main_case 'mpz bogus '
run_main_case 'mpz help '
run_main_case 'mpz restore list '
run_main_case 'cat '
run_main_case 'ls '
run_main_case 'ls -'

# Drive _mpz directly with controlled words/CURRENT/PREFIX parameters.
run_direct_case 'mpz_cmd' 'words=(mpz ""); CURRENT=2; PREFIX=""; SUFFIX=""; IPREFIX=""; ISUFFIX=""; curcontext=":complete:mpz:"'
run_direct_case 'mpz_snapshot' 'words=(mpz snapshot ""); CURRENT=3; PREFIX=""; SUFFIX=""; IPREFIX=""; ISUFFIX=""; curcontext=":complete:mpz:"'
run_direct_case 'mpz_bogus' 'words=(mpz bogus ""); CURRENT=3; PREFIX=""; SUFFIX=""; IPREFIX=""; ISUFFIX=""; curcontext=":complete:mpz:"'
run_direct_case 'mpz_restore_show' 'words=(mpz restore show ""); CURRENT=4; PREFIX=""; SUFFIX=""; IPREFIX=""; ISUFFIX=""; curcontext=":complete:mpz:"'

zpty -w mpz_comp_test 'exit'
zpty -d mpz_comp_test 2>/dev/null || true

typeset -A META_MAP
while IFS='=' read -r k v; do
  [[ -n "$k" ]] && META_MAP[$k]="$v"
done <"$META_LOG"

typeset -A CASE_RC CASE_NMATCHES CASE_HITS
while IFS='|' read -r mode label rc nmatches hits; do
  [[ -n "$mode" ]] || continue
  key="${mode}:${label}"
  CASE_RC[$key]="$rc"
  CASE_NMATCHES[$key]="$nmatches"
  CASE_HITS[$key]="$hits"
done <"$CASES_LOG"

# (d) completer zstyle order and compdef registration.
assert_eq '_complete _match _files' "${META_MAP[completer]-}" \
  'completer zstyle uses the ordered _complete _match _files ladder'
assert_eq '_mpz' "${META_MAP[compdef_mpz]-}" \
  'mpz completion remains registered to _mpz'

# (a) `mpz <TAB>` offers command names and NOT cwd filenames.
for key in 'MAIN:mpz ' 'DIRECT:mpz_cmd'; do
  hits="${CASE_HITS[$key]-}"
  assert_eq '0' "${CASE_RC[$key]-}" "$key succeeds"
  assert_contains ",$hits," ',install,' "$key offers install"
  assert_contains ",$hits," ',update,' "$key offers update"
  assert_contains ",$hits," ',check,' "$key offers check"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-alpha.txt' "$key does not dump cwd files"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-dir' "$key does not dump cwd directories"
done

# (b) `mpz snapshot <TAB>` offers `--label` and NOT cwd filenames.
for key in 'MAIN:mpz snapshot ' 'MAIN:mpz snapshot -' 'DIRECT:mpz_snapshot'; do
  hits="${CASE_HITS[$key]-}"
  assert_eq '0' "${CASE_RC[$key]-}" "$key succeeds"
  assert_contains ",$hits," ',--label,' "$key offers --label"
  assert_contains ",$hits," ',--with-atuin-db,' "$key offers --with-atuin-db"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-alpha.txt' "$key does not dump cwd files"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-dir' "$key does not dump cwd directories"
done

# Subcommand options and restore-point completion stay intact without cwd dumps.
assert_contains ",${CASE_HITS[MAIN:mpz check ]-}," ',--allow-drift,' \
  'mpz check <TAB> offers --allow-drift'
assert_not_contains "${CASE_HITS[MAIN:mpz check ]-}" 'mpz-cwd-sentinel-alpha.txt' \
  'mpz check <TAB> does not dump cwd files'
assert_eq '0' "${CASE_NMATCHES[MAIN:mpz snapshot --label ]-}" \
  'mpz snapshot --label <TAB> emits no file candidates while awaiting a label'
assert_not_contains "${CASE_HITS[MAIN:mpz snapshot --label ]-}" 'mpz-cwd-sentinel-alpha.txt' \
  'mpz snapshot --label <TAB> does not dump cwd files'

for key in 'MAIN:mpz restore show ' 'DIRECT:mpz_restore_show'; do
  hits="${CASE_HITS[$key]-}"
  assert_eq '0' "${CASE_RC[$key]-}" "$key succeeds"
  assert_contains ",$hits," ',latest,' "$key offers latest"
  assert_contains ",$hits," ',2026-01-01-baseline,' "$key offers baseline restore point"
  assert_contains ",$hits," ',2026-01-02-upgrade,' "$key offers upgrade restore point"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-alpha.txt' "$key does not dump cwd files"
done

# (c) Unknown/unhandled mpz states refuse and emit no cwd filenames, even
# through _main_complete where _files sits last in the completer ladder.
for key in 'MAIN:mpz bogus ' 'MAIN:mpz help ' 'MAIN:mpz restore list ' 'DIRECT:mpz_bogus'; do
  hits="${CASE_HITS[$key]-}"
  assert_eq '1' "${CASE_RC[$key]-}" "$key refuses unhandled state"
  assert_eq '0' "${CASE_NMATCHES[$key]-}" "$key produces zero matches"
  assert_eq '' "$hits" "$key records no candidate names"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-alpha.txt' "$key emits no cwd filenames"
  assert_not_contains "$hits" 'mpz-cwd-sentinel-dir' "$key emits no cwd directory names"
done

# (e) Genuine file-taking positions still complete files, while flag positions
# keep offering options first.
for key in 'MAIN:cat ' 'MAIN:ls '; do
  hits="${CASE_HITS[$key]-}"
  assert_eq '0' "${CASE_RC[$key]-}" "$key completes files successfully"
  assert_contains ",$hits," ',mpz-cwd-sentinel-alpha.txt,' "$key completes sentinel file"
  assert_contains ",$hits," ',mpz-cwd-sentinel-dir,' "$key completes sentinel directory"
done

ls_opt_hits="${CASE_HITS[MAIN:ls -]-}"
assert_eq '0' "${CASE_RC[MAIN:ls -]-}" 'ls -<TAB> succeeds'
if [[ ",$ls_opt_hits," == *',--all,'* || ",$ls_opt_hits," == *',-a,'* ]]; then
  pass 'ls -<TAB> offers the all option'
else
  fail "ls -<TAB> offers the all option (hits: $ls_opt_hits)"
fi
assert_contains ",$ls_opt_hits," ',-l,' 'ls -<TAB> offers -l option'
assert_not_contains "$ls_opt_hits" 'mpz-cwd-sentinel-alpha.txt' 'ls -<TAB> does not dump cwd files'

print -r -- "completion: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
