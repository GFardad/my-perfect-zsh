# Local history policy: bounded, append-only, duplicate-resistant, and private.

if [[ -z "${HISTFILE-}" ]]; then
  if [[ -d "$XDG_STATE_HOME/zsh" && -w "$XDG_STATE_HOME/zsh" ]]; then
    typeset -g HISTFILE="$XDG_STATE_HOME/zsh/history"
  else
    typeset -g HISTFILE=/dev/null
  fi
fi
typeset -g HISTSIZE=50000
typeset -g SAVEHIST=50000

# A machine-local history policy wins over the core bounds; the bounded,
# private-history policy itself stays with the core.
_mpz_reapply_local_override HISTSIZE HISTFILE SAVEHIST

setopt APPEND_HISTORY
setopt HIST_EXPIRE_DUPS_FIRST
setopt HIST_FIND_NO_DUPS
setopt HIST_IGNORE_DUPS
setopt HIST_IGNORE_SPACE
setopt HIST_REDUCE_BLANKS
setopt HIST_SAVE_NO_DUPS

unsetopt SHARE_HISTORY

# HIST_IGNORE_SPACE only covers a literal leading space. The hook closes the
# remaining gap for tabs, newlines, and other whitespace without changing
# ordinary commands. Returning non-zero prevents Zsh from adding the logical
# entry. Inspect the raw argument so a leading newline is not lost to the
# first-line extraction.
_mpz_zshaddhistory() {
  [[ "${1-}" == [[:space:]]* ]] && return 1
  return 0
}

autoload -Uz add-zsh-hook
add-zsh-hook zshaddhistory _mpz_zshaddhistory

# Zsh stores hook function names. Unsetting the function after registration
# removes the hook, so the policy must remain defined for the shell's lifetime.

# Zsh strips leading whitespace before it runs preexec hooks. Atuin records from
# preexec, so the raw line must be inspected by the ZLE accept-line wrapper
# before that transformation and communicated to the preexec wrapper through
# this one-command flag.
typeset -g MPZ_PRIVATE_LINE=0

_mpz_privacy_precmd() {
  MPZ_PRIVATE_LINE=0
}
add-zsh-hook precmd _mpz_privacy_precmd

# The original accept-line widget, if any, is installed before this widget by
# modules/keys.zsh. It preserves the line editor/syntax-highlighting chain.
_mpz_privacy_accept_line() {
  MPZ_PRIVATE_LINE=0
  if [[ "$BUFFER" == [[:space:]]* ]]; then
    MPZ_PRIVATE_LINE=1
  fi
  if (($+functions[_mpz_original_accept_line])); then
    _mpz_original_accept_line "$@"
  else
    zle .accept-line
  fi
}
