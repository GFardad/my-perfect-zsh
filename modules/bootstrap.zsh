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
