# Enable Powerlevel10k instant prompt. Should stay close to the top of .zshrc.
# Initialization code that may require console input (password prompts, [y/n]
# confirmations, etc.) must go above this block; everything else may go below.
if [[ -r "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh" ]]; then
  source "${XDG_CACHE_HOME:-$HOME/.cache}/p10k-instant-prompt-${(%):-%n}.zsh"
fi

[[ -o interactive ]] || return 0

typeset -g MPZ_ROOT="${${(%):-%N}:A:h}"

source "$MPZ_ROOT/modules/bootstrap.zsh"
source "$MPZ_ROOT/modules/options.zsh"
source "$MPZ_ROOT/modules/local.zsh"
source "$MPZ_ROOT/modules/history.zsh"
if (( ${MPZ_FAST_STARTUP:-0} )); then
  # Completion is initialized on the first completion Tab in fast-start mode.
  :
else
  source "$MPZ_ROOT/modules/completion.zsh"
fi
source "$MPZ_ROOT/modules/navigation.zsh"
if (( ${MPZ_FAST_STARTUP:-0} )); then
  # Fast-start mode omits the eager Atuin/autosuggestion layer; Ctrl-R falls
  # back to the fzf history widget loaded by the navigation module.
  :
else
  source "$MPZ_ROOT/modules/history-ui.zsh"
fi
source "$MPZ_ROOT/modules/prompt.zsh"
source "$MPZ_ROOT/modules/lazy-tools.zsh"
source "$MPZ_ROOT/modules/keys.zsh"
if (( ${MPZ_FAST_STARTUP:-0} )); then
  # Syntax highlighting is intentionally omitted in fast-start mode: the
  # highlighter wraps ZLE widgets and must load before word-motion, which would
  # force the full startup cost back into the critical path.
  :
else
  source "$MPZ_ROOT/modules/syntax.zsh"
fi
# Word motion binds after the highlighter, which wraps ZLE widgets, so the
# bindings land on this repository's own widgets rather than a wrapped copy.
source "$MPZ_ROOT/modules/word-motion.zsh"

if (( ${MPZ_FAST_STARTUP:-0} )); then
  # Fast mode initializes completion only when the user actually asks for it.
  # The key remains _mpz_smart_tab; this function is just its deferred backend.
  _mpz_fast_complete() {
    if (( ! ${MPZ_FAST_COMPLETION_READY:-0} )); then
      # fzf-tab records the current Tab widget as its native fallback and
      # wraps it. Loading it while Tab is bound to _mpz_smart_tab would make
      # fzf-tab recurse back into the smart Tab widget, so expose the native
      # completion widget during initialization and restore smart Tab after.
      local keymap
      for keymap in emacs viins vicmd; do
        bindkey -M "$keymap" '^I' expand-or-complete
      done
      source "$MPZ_ROOT/modules/completion.zsh"
      typeset -g MPZ_FAST_COMPLETION_READY=1
      # fzf-tab rebinds ^I while loading; restore the smart Tab owner after
      # sourcing so the two-stage history/completion contract survives.
      for keymap in emacs viins vicmd; do
        bindkey -M "$keymap" '^I' _mpz_smart_tab
      done
    fi
    if (( $+commands[fzf] )) && (( $+functions[fzf-tab-complete] )); then
      zle fzf-tab-complete
    else
      zle expand-or-complete
    fi
  }
  zle -N _mpz_fast_complete
fi

if (( ! ${MPZ_FAST_STARTUP:-0} )) && command -v wt >/dev/null 2>&1; then
  if (( $+functions[_mpz_cached_init] )); then
    eval "$(_mpz_cached_init worktrunk wt config shell init zsh)"
  else
    eval "$(command wt config shell init zsh)"
  fi
fi
unfunction _mpz_cached_init 2>/dev/null || true

# Keep the prompt path under the startup budget: the compact system block is
# rendered asynchronously after the prompt has appeared.
if (( ${MPZ_FAST_STARTUP:-0} && ${MPZ_STARTUP_FASTFETCH:-0} )) &&
  (( $+commands[fastfetch] )); then
  command fastfetch --logo none --structure title:os:kernel:uptime:shell &!
fi
