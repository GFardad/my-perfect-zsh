#!/usr/bin/env zsh
# Isolated warm/cold startup comparison across Zsh setups.
#
# Frameworks are installed into separate temporary HOME/XDG directories and
# measured interleaved with the same zsh binary, environment, and load. Each
# framework runs its default/minimal configuration; My Perfect ZSH uses the
# repository's .zshrc/.zshenv and Atuin defaults.
#
# Usage:
#   benchmarks/startup-comparison.zsh [iterations] [--ignore-load] [--json FILE]
#
# Requires: zsh, git, curl, timeout, awk, nproc. Network access is required the
# first time to clone Oh My Zsh / Prezto and download the Zim installer.

emulate -L zsh
set -u
zmodload zsh/datetime

ROOT=${0:A:h:h}
ITERATIONS=30
WARMUPS=3
TIMEOUT=10
IGNORE_LOAD=0
JSON_OUT=''

usage() {
  cat <<'EOF'
Usage: benchmarks/startup-comparison.zsh [iterations] [options]

Options:
  --ignore-load   Continue even when one-minute load exceeds twice the core count
  --json FILE     Also write machine-readable results to FILE
  -h, --help      Show this help

Environment:
  MPZ_COMPARE_TIMEOUT  Per-shell timeout in seconds (default 10)
  MPZ_COMPARE_WARMUPS  Warm-up shells per framework (default 3)
EOF
}

while (($#)); do
  case "$1" in
  --ignore-load)
    IGNORE_LOAD=1
    shift
    ;;
  --json)
    (($# >= 2)) || {
      print -u2 -- 'compare: --json needs a file path'
      exit 2
    }
    JSON_OUT=$2
    shift 2
    ;;
  -h | --help)
    usage
    exit 0
    ;;
  <->)
    ITERATIONS=$1
    shift
    ;;
  *)
    print -u2 -- "compare: unknown argument: $1"
    usage >&2
    exit 2
    ;;
  esac
done

TIMEOUT=${MPZ_COMPARE_TIMEOUT:-10}
WARMUPS=${MPZ_COMPARE_WARMUPS:-3}
[[ "$ITERATIONS" == <-> ]] && ((ITERATIONS >= 5)) || {
  print -u2 -- 'compare: iterations must be an integer of at least 5'
  exit 2
}
[[ "$TIMEOUT" == <-> ]] && ((TIMEOUT >= 1)) || {
  print -u2 -- 'compare: MPZ_COMPARE_TIMEOUT must be a positive integer'
  exit 2
}
[[ "$WARMUPS" == <-> ]] && ((WARMUPS >= 0)) || {
  print -u2 -- 'compare: MPZ_COMPARE_WARMUPS must be a non-negative integer'
  exit 2
}

for tool in git curl timeout awk sed sort; do
  command -v "$tool" >/dev/null 2>&1 || {
    print -u2 -- "compare: required tool not found: $tool"
    exit 2
  }
done

TIMEOUT_BIN=$(command -v timeout)
ZSH_BIN=$(command -v zsh)
CORES=$(command nproc 2>/dev/null || grep -c '^processor' /proc/cpuinfo 2>/dev/null) || CORES=0
LOAD_START='unavailable'
if [[ -r /proc/loadavg ]]; then
  read -r LOAD_START _ </proc/loadavg || LOAD_START='unavailable'
fi

if ((CORES >= 1)) && [[ "$LOAD_START" != unavailable ]]; then
  refuse_after=$(awk -v cores="$CORES" -v factor="${MPZ_LOAD_REFUSE_FACTOR:-2}" 'BEGIN { printf "%.1f", cores * factor }')
  warn_after=$(awk -v cores="$CORES" -v factor="${MPZ_LOAD_WARN_FACTOR:-1}" 'BEGIN { printf "%.1f", cores * factor }')
  if awk -v avg="$LOAD_START" -v limit="$refuse_after" 'BEGIN { exit !(avg > limit) }'; then
    if ((IGNORE_LOAD)); then
      print -u2 -- "compare: warning: load ${LOAD_START} exceeds ${refuse_after}; continuing because --ignore-load was given"
    else
      print -u2 -- "compare: refusing to measure: load ${LOAD_START} exceeds ${refuse_after} (${CORES} cores)"
      print -u2 -- 'compare: retry when idle, or pass --ignore-load to record a caveated result.'
      exit 1
    fi
  elif awk -v avg="$LOAD_START" -v limit="$warn_after" 'BEGIN { exit !(avg > limit) }'; then
    print -u2 -- "compare: note: load ${LOAD_START} is above ${warn_after}; numbers include some contention"
  fi
fi

WORK=$(mktemp -d "${TMPDIR:-/tmp}/mpz-compare.XXXXXX") || exit 1
trap 'rm -rf -- "$WORK"' EXIT INT TERM
export GIT_TERMINAL_PROMPT=0

typeset -A DIR VERSION COLD TIMES
typeset -a ACTIVE=()

make_home() {
  local dir=$1
  command mkdir -p "$dir/home" "$dir/config/atuin" "$dir/cache" "$dir/state" "$dir/data" "$dir/atuin-home" || return 1
}

clone_repo() {
  local url=$1 dest=$2
  command git clone --quiet --depth 1 "$url" "$dest" >/dev/null 2>>"$WORK/setup.err"
}

setup_bare() {
  local dir=$WORK/bare
  make_home "$dir" || return 1
  print -r -- 'setopt NO_GLOBAL_RCS' >"$dir/home/.zshenv"
  : >"$dir/home/.zshrc"
  DIR[bare]=$dir
}

setup_omz() {
  local dir=$WORK/omz
  make_home "$dir" || return 1
  clone_repo https://github.com/ohmyzsh/ohmyzsh.git "$dir/home/.oh-my-zsh" || return 1
  print -r -- 'setopt NO_GLOBAL_RCS' >"$dir/home/.zshenv"
  cat >"$dir/home/.zshrc" <<'EOF'
export ZSH="$HOME/.oh-my-zsh"
ZSH_THEME="robbyrussell"
plugins=(git)
zstyle ':omz:update' mode disabled
DISABLE_AUTO_UPDATE=true
DISABLE_UPDATE_PROMPT=true
source "$ZSH/oh-my-zsh.sh"
EOF
  DIR[omz]=$dir
}

setup_prezto() {
  local dir=$WORK/prezto
  make_home "$dir" || return 1
  command git clone --quiet --depth 1 --recurse-submodules --shallow-submodules \
    https://github.com/sorin-ionescu/prezto.git "$dir/home/.zprezto" >/dev/null 2>>"$WORK/setup.err" || return 1
  cp "$dir/home/.zprezto/runcoms/zpreztorc" "$dir/home/.zpreztorc" || return 1
  print -r -- 'setopt NO_GLOBAL_RCS' >"$dir/home/.zshenv"
  print -r -- 'source "${ZDOTDIR:-$HOME}/.zprezto/init.zsh"' >"$dir/home/.zshrc"
  DIR[prezto]=$dir
}

setup_zim() {
  local dir=$WORK/zim
  make_home "$dir" || return 1
  command curl -fsSL --max-time 90 https://raw.githubusercontent.com/zimfw/install/master/install.zsh -o "$WORK/zim-install.zsh" 2>>"$WORK/setup.err" || return 1
  (
    cd "$dir/home" || exit 1
    command env -i \
      HOME="$dir/home" \
      ZDOTDIR="$dir/home" \
      ZIM_HOME="$dir/home/.zim" \
      SHELL=/usr/bin/zsh \
      PATH="$PATH" \
      TERM=xterm-256color \
      LANG=C.UTF-8 \
      USER="${USER:-$(id -un)}" \
      LOGNAME="${LOGNAME:-$(id -un)}" \
      TMPDIR="${TMPDIR:-/tmp}" \
      XDG_CONFIG_HOME="$dir/config" \
      XDG_CACHE_HOME="$dir/cache" \
      XDG_STATE_HOME="$dir/state" \
      XDG_DATA_HOME="$dir/data" \
      "$TIMEOUT_BIN" -k 2 120 "$ZSH_BIN" "$WORK/zim-install.zsh" >/dev/null 2>"$dir/install.err"
  ) || return 1
  print -r -- 'setopt NO_GLOBAL_RCS' >"$dir/home/.zshenv"
  DIR[zim]=$dir
}

setup_mpz() {
  local dir=$WORK/mpz
  make_home "$dir" || return 1
  ln -s "$ROOT/.zshrc" "$dir/home/.zshrc" || return 1
  ln -s "$ROOT/.zshenv" "$dir/home/.zshenv" || return 1
  cp "$ROOT/config/atuin/config.toml" "$dir/config/atuin/config.toml" || return 1
  DIR[mpz]=$dir
}

run_shell() {
  local dir=$1
  local start=$EPOCHREALTIME end rc
  command env -i \
    HOME="$dir/home" \
    ZDOTDIR="$dir/home" \
    XDG_CONFIG_HOME="$dir/config" \
    XDG_CACHE_HOME="$dir/cache" \
    XDG_STATE_HOME="$dir/state" \
    XDG_DATA_HOME="$dir/data" \
    ATUIN_HOME="$dir/atuin-home" \
    PATH="$PATH" \
    TERM=xterm-256color \
    SHELL=/usr/bin/zsh \
    LANG=C.UTF-8 \
    USER="${USER:-$(id -un)}" \
    LOGNAME="${LOGNAME:-$(id -un)}" \
    "$TIMEOUT_BIN" -k 2 "$TIMEOUT" "$ZSH_BIN" -lic exit </dev/null >/dev/null 2>"$dir/stderr"
  rc=$?
  end=$EPOCHREALTIME
  ((rc == 0)) || return "$rc"
  printf -v REPLY '%.0f' "$(((end - start) * 1000))"
}

version_of() {
  local key=$1
  case "$key" in
  bare) print -r -- "$("$ZSH_BIN" --version | cut -d' ' -f1,2)" ;;
  omz) print -r -- "ohmyzsh@$(git -C "${DIR[omz]}/home/.oh-my-zsh" rev-parse --short HEAD 2>/dev/null || print unknown)" ;;
  prezto) print -r -- "prezto@$(git -C "${DIR[prezto]}/home/.zprezto" rev-parse --short HEAD 2>/dev/null || print unknown)" ;;
  zim) print -r -- "zim@$(git -C "${DIR[zim]}/home/.zim/modules/git" rev-parse --short HEAD 2>/dev/null || print latest)" ;;
  mpz) print -r -- "v$("$ROOT/packaging/version" get 2>/dev/null || print unknown)@$(git -C "$ROOT" rev-parse --short HEAD 2>/dev/null || print working-tree)" ;;
  esac
}

setup_bare || {
  print -u2 -- 'compare: bare Zsh setup failed'
  exit 1
}
setup_omz || {
  print -u2 -- 'compare: Oh My Zsh setup failed'
  cat "$WORK/setup.err" >&2
  exit 1
}
setup_prezto || {
  print -u2 -- 'compare: Prezto setup failed'
  cat "$WORK/setup.err" >&2
  exit 1
}
setup_zim || {
  print -u2 -- 'compare: Zim setup failed'
  sed -n '1,80p' "$WORK/zim/install.err" >&2
  exit 1
}
setup_mpz || {
  print -u2 -- 'compare: My Perfect ZSH setup failed'
  exit 1
}

typeset -a LABELS=(bare omz prezto zim mpz)
typeset -A NAME
NAME=(
  bare 'Zsh (bare)'
  omz 'Oh My Zsh (default)'
  prezto 'Prezto (default)'
  zim 'Zim (official install)'
  mpz 'My Perfect ZSH'
)

for key in $LABELS; do
  dir=${DIR[$key]}
  VERSION[$key]=$(version_of "$key")
  ACTIVE+=("$key")
done

# Cold sample: first interactive login shell with empty cache directories.
for key in $ACTIVE; do
  dir=${DIR[$key]}
  command rm -rf -- "$dir/cache" && command mkdir -p "$dir/cache" || exit 1
  if run_shell "$dir"; then
    COLD[$key]=$REPLY
  else
    print -u2 -- "compare: cold startup failed for $key"
    sed -n '1,80p' "$dir/stderr" >&2
    exit 1
  fi
  [[ ! -s "$dir/stderr" ]] || {
    print -u2 -- "compare: note: cold startup emitted diagnostics for $key (continuing)"
  }
done

# Warm-ups populate completion caches and any one-time state.
for key in $ACTIVE; do
  for ((w = 1; w <= WARMUPS; w++)); do
    run_shell "${DIR[$key]}" || {
      print -u2 -- "compare: warmup failed for $key"
      exit 1
    }
  done
done

# Interleave every framework sample so load drift affects all setups equally.
for key in $ACTIVE; do
  TIMES[$key]=''
done
for ((i = 1; i <= ITERATIONS; i++)); do
  for key in $ACTIVE; do
    if run_shell "${DIR[$key]}"; then
      TIMES[$key]+="$REPLY "
    else
      print -u2 -- "compare: warm startup failed for $key"
      sed -n '1,80p' "${DIR[$key]}/stderr" >&2
      exit 1
    fi
    [[ ! -s "${DIR[$key]}/stderr" ]] || {
      print -u2 -- "compare: note: warm startup emitted diagnostics for $key (continuing)"
    }
  done
done

LOAD_END='unavailable'
if [[ -r /proc/loadavg ]]; then
  read -r LOAD_END _ </proc/loadavg || LOAD_END='unavailable'
fi

typeset -A P50 P95 MAX
for key in $ACTIVE; do
  local -a sorted
  sorted=(${(on)${=TIMES[$key]}})
  local n=${#sorted}
  P50[$key]=${sorted[$(((n + 1) / 2))]}
  P95[$key]=${sorted[$(((95 * n + 99) / 100))]}
  MAX[$key]=${sorted[$n]}
done

print -r -- "date_utc: $(date -u +%Y-%m-%dT%H:%M:%SZ)"
print -r -- "host_cores: ${CORES}"
print -r -- "load_start: ${LOAD_START}"
print -r -- "load_end: ${LOAD_END}"
print -r -- "iterations: ${ITERATIONS}"
print -r -- "warmups: ${WARMUPS}"
print -r -- "zsh: $("$ZSH_BIN" --version)"
print -r -- ''
printf '%-24s %-34s %8s %8s %8s %8s\n' 'Framework' 'Version' 'Cold ms' 'p50 ms' 'p95 ms' 'Max ms'
printf '%-24s %-34s %8s %8s %8s %8s\n' '------------------------' '----------------------------------' '--------' '--------' '--------' '--------'
for key in $ACTIVE; do
  printf '%-24s %-34s %8s %8s %8s %8s\n' "${NAME[$key]}" "${VERSION[$key]}" "${COLD[$key]}" "${P50[$key]}" "${P95[$key]}" "${MAX[$key]}"
done

if [[ -n "$JSON_OUT" ]]; then
  json_escape() {
    REPLY=$1
    REPLY=${REPLY//\\/\\\\}
    REPLY=${REPLY//\"/\\\"}
  }
  {
    print -r -- '{'
    print -r -- "  \"dateUtc\": \"$(date -u +%Y-%m-%dT%H:%M:%SZ)\","
    print -r -- "  \"hostCores\": ${CORES},"
    print -r -- "  \"loadStart\": \"${LOAD_START}\","
    print -r -- "  \"loadEnd\": \"${LOAD_END}\","
    print -r -- "  \"iterations\": ${ITERATIONS},"
    print -r -- "  \"warmups\": ${WARMUPS},"
    json_escape "$("$ZSH_BIN" --version)"
    print -r -- "  \"zsh\": \"${REPLY}\","
    print -r -- '  "frameworks": ['
    local first=1
    for key in $ACTIVE; do
      ((first)) || print -r -- ','
      first=0
      json_escape "${NAME[$key]}"
      local name_json=$REPLY
      json_escape "${VERSION[$key]}"
      local version_json=$REPLY
      print -r -- "    {\"id\": \"${key}\", \"name\": \"${name_json}\", \"version\": \"${version_json}\", \"coldMs\": ${COLD[$key]}, \"warmP50Ms\": ${P50[$key]}, \"warmP95Ms\": ${P95[$key]}, \"warmMaxMs\": ${MAX[$key]}}"
    done
    print -r -- ''
    print -r -- '  ]'
    print -r -- '}'
  } >"$JSON_OUT"
fi
