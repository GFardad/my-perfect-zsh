# Bootstrap establishes the runtime paths and the dependency seam.

if [[ -z ${MPZ_ROOT-} ]]; then
  typeset -g MPZ_ROOT="${${(%):-%N}:A:h:h}"
fi

typeset -g MPZ_VENDOR_DIR="$MPZ_ROOT/vendor"
typeset -g MPZ_CONFIG_DIR="$MPZ_ROOT/config"

# Normalize the XDG base directories before deriving any path from them: unset,
# empty, and relative values fall back to the documented defaults under HOME.
_mpz_normalize_xdg() {
  local name="$1"
  local fallback="$2"
  local current="${(P)name-}"
  [[ "$current" == /* ]] || current="$fallback"
  typeset -gx "$name=$current"
}
_mpz_normalize_xdg XDG_CONFIG_HOME "$HOME/.config"
_mpz_normalize_xdg XDG_CACHE_HOME "$HOME/.cache"
_mpz_normalize_xdg XDG_STATE_HOME "$HOME/.local/state"
unfunction _mpz_normalize_xdg

typeset -g MPZ_USER_CONFIG_DIR="$XDG_CONFIG_HOME/my-perfect-zsh"

for _mpz_dir in \
  "$XDG_CACHE_HOME/zsh" \
  "$XDG_STATE_HOME/zsh" \
  "$MPZ_USER_CONFIG_DIR"; do
  if [[ ! -d "$_mpz_dir" ]]; then
    command mkdir -p -m 700 -- "$_mpz_dir" 2>/dev/null || continue
  fi
  if zmodload -F zsh/stat b:zstat 2>/dev/null &&
    zstat -H _mpz_dir_stat -- "$_mpz_dir" 2>/dev/null; then
    (((_mpz_dir_stat[mode] & 8#777) == 8#700)) ||
      command chmod 700 -- "$_mpz_dir" 2>/dev/null || true
  else
    command chmod 700 -- "$_mpz_dir" 2>/dev/null || true
  fi
done
unset _mpz_dir _mpz_dir_stat

_mpz_prepend_path() {
  local directory="$1"
  [[ -d "$directory" ]] || return 0
  case ":$PATH:" in
  *":$directory:"*) return 0 ;;
  esac
  typeset -g PATH="$directory:$PATH"
}

_mpz_prepend_path "$HOME/.local/bin"
_mpz_prepend_path "$HOME/.cargo/bin"
_mpz_prepend_path "$HOME/go/bin"
unfunction _mpz_prepend_path

# New users receive the repository's privacy-safe Atuin defaults. An existing
# user configuration remains authoritative; the installer updates only the
# documented privacy keys.
if [[ -z ${ATUIN_CONFIG_DIR-} ]]; then
  if [[ -r "$XDG_CONFIG_HOME/atuin/config.toml" ]]; then
    typeset -g ATUIN_CONFIG_DIR="$XDG_CONFIG_HOME/atuin"
  else
    typeset -g ATUIN_CONFIG_DIR="$MPZ_CONFIG_DIR/atuin"
  fi
  export ATUIN_CONFIG_DIR
fi

# Cache trusted shell-init output rendered by local tools. The generated code
# depends on the resolved binary and arguments, so a private cache keyed by
# binary metadata avoids starting the tool on every warm shell.
_mpz_cached_init() {
  local cache_name="$1"
  shift
  local program="$1"
  shift
  local cache_dir="$XDG_CACHE_HOME/my-perfect-zsh"
  local cache_file="$cache_dir/${cache_name}-init.zsh"
  local tool_path="${commands[$program]-}"
  local key='' header='' init='' tmp=''
  local -i dir_private=0
  local -A _mpz_init_stat

  case "$cache_name" in
    ''|*[^a-zA-Z0-9_-]*) return 1 ;;
  esac

  if [[ -n "$tool_path" && -x "$tool_path" ]] &&
    zmodload -F zsh/stat b:zstat 2>/dev/null &&
    zstat -L -H _mpz_init_stat -- "$tool_path" 2>/dev/null; then
    key="${cache_name}|${program}|${tool_path}|${_mpz_init_stat[size]}|${_mpz_init_stat[mtime]}|${_mpz_init_stat[ctime]}|${_mpz_init_stat[inode]}|${ZSH_VERSION}|${(j:|:)@}"
  fi

  if [[ -n "$key" && -d "$cache_dir" && ! -L "$cache_dir" && -w "$cache_dir" ]] &&
    zstat -H _mpz_init_stat -- "$cache_dir" 2>/dev/null &&
    (( _mpz_init_stat[uid] == EUID &&
      (_mpz_init_stat[mode] & 8#777) == 8#700 )); then
    dir_private=1
    if [[ -f "$cache_file" && ! -L "$cache_file" && -r "$cache_file" ]]; then
      IFS= read -r header < "$cache_file" 2>/dev/null
      if [[ "$header" == "# mpz-init:$key" ]]; then
        print -r -- "$(<"$cache_file")"
        return 0
      fi
    fi
  fi

  if [[ -n "$tool_path" ]]; then
    init=$(command "$program" "$@")
  fi

  if [[ -n "$key" && -n "$init" ]]; then
    if (( ! dir_private )); then
      [[ -d "$cache_dir" ]] ||
        command mkdir -p -m 700 -- "$cache_dir" 2>/dev/null || true
      if [[ -d "$cache_dir" && ! -L "$cache_dir" && -w "$cache_dir" ]] &&
        zstat -H _mpz_init_stat -- "$cache_dir" 2>/dev/null; then
        if (( _mpz_init_stat[uid] == EUID )); then
          if (( (_mpz_init_stat[mode] & 8#777) != 8#700 )); then
            command chmod 700 -- "$cache_dir" 2>/dev/null || true
            zstat -H _mpz_init_stat -- "$cache_dir" 2>/dev/null || true
          fi
          if (( _mpz_init_stat[uid] == EUID &&
            (_mpz_init_stat[mode] & 8#777) == 8#700 )); then
            dir_private=1
          fi
        fi
      fi
    fi
    if (( dir_private )); then
      tmp="$cache_file.tmp.$$"
      if (umask 077; print -r -- "# mpz-init:$key"$'\n'"$init" >| "$tmp") \
        2>/dev/null &&
        command mv -f -- "$tmp" "$cache_file" 2>/dev/null; then
        :
      else
        command rm -f -- "$tmp" 2>/dev/null || true
      fi
    fi
  fi

  print -r -- "$init"
}
