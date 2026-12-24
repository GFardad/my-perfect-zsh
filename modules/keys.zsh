# The final keymap is the single enforcement point for reserved keys.

_mpz_bind_all() {
  local sequence="$1"
  local widget="$2"
  local keymap
  for keymap in emacs viins vicmd; do
    bindkey -M "$keymap" "$sequence" "$widget"
  done
}

if (( $+functions[_atuin_search] )); then
  bindkey -M emacs '^R' atuin-search
  bindkey -M viins '^R' atuin-search-viins
  bindkey -M vicmd '^R' atuin-search
elif (( $+functions[fzf-history-widget] )); then
  _mpz_bind_all '^R' fzf-history-widget
else
  _mpz_bind_all '^R' undefined-key
fi

if (( $+functions[fzf-file-widget] )); then
  _mpz_bind_all '^T' fzf-file-widget
else
  _mpz_bind_all '^T' undefined-key
fi

if (( $+functions[fzf-cd-widget] )); then
  _mpz_bind_all '\ec' fzf-cd-widget
else
  _mpz_bind_all '\ec' undefined-key
fi

# Tab is a two-stage widget. The first press expands the typed prefix to the
# newest matching history entry and leaves CURSOR at its end; it then waits for
# the second press. The second press drops that inserted suffix, restores the
# typed text, and invokes the normal completion stack from the original editing
# point.
#
# State is global because ZLE discards widget locals between key presses. Any
# edit between the two presses clears the pending state and behaves like a fresh
# first press.
_mpz_smart_tab_state_reset() {
  unset _MPZ_SMART_TAB_PENDING _MPZ_SMART_TAB_TYPED \
    _MPZ_SMART_TAB_FILLED _MPZ_SMART_TAB_PREFIX_CURSOR
  _MPZ_SMART_TAB_PENDING=0
}

# Count the candidate files for the current completion word without invoking
# the completion system itself. This deliberately ignores flags: options come
# from compsys, while this guard covers the unbounded file namespace where a
# stray Tab can otherwise dump thousands of names.
_mpz_tab_file_count() {
  emulate -L zsh
  setopt null_glob no_bad_pattern
  local word=${LBUFFER##* }
  # Only a completion word can select files. An empty word or a first word with
  # no preceding command is command-name completion, not a file listing.
  [[ -z "$word" ]] && print -r -- 0 && return 0
  [[ "$LBUFFER" != *' '* ]] && print -r -- 0 && return 0
  local dir='.' pattern="$word"
  if [[ "$word" == */* ]]; then
    dir=${word%/*}
    pattern=${word##*/}
    [[ -z "$dir" ]] && dir=/
  fi
  [[ "$pattern" == -* ]] && print -r -- 0 && return 0

  local -a matches
  matches=(${~dir}/${~pattern}*(N))
  print -r -- ${#matches}
}

_mpz_tab_confirm_files() {
  local -i count=$1
  local -i yes=0
  if builtin read -q "?Show all $count file matches? (y/N) "; then
    yes=1
  fi
  zle -R
  return $(( ! yes ))
}

_mpz_smart_tab_complete() {
  local -i file_count=$(_mpz_tab_file_count)
  local -i file_limit=${MPZ_TAB_FILE_LIMIT:-200}
  if (( file_count > file_limit )) && ! _mpz_tab_confirm_files "$file_count"; then
    return 0
  fi

  if (( $+functions[_mpz_fast_complete] )); then
    zle _mpz_fast_complete
    return $?
  fi
  if (( $+commands[fzf] )) && (( $+functions[fzf-tab-complete] )); then
    zle fzf-tab-complete
  else
    zle expand-or-complete
  fi
}

_mpz_smart_tab() {
  local -i restored=0

  if (( ${_MPZ_SMART_TAB_PENDING:-0} )); then
    if [[ "$BUFFER" == "${_MPZ_SMART_TAB_FILLED-}" ]]; then
      BUFFER=$_MPZ_SMART_TAB_TYPED
      CURSOR=$_MPZ_SMART_TAB_PREFIX_CURSOR
      restored=1
    fi
    _mpz_smart_tab_state_reset
  fi

  if (( ! restored )) && (( ${#BUFFER} )); then
    local _mpz_typed=$BUFFER
    local -i _mpz_typed_cursor=$CURSOR
    if [[ -n "$LBUFFER" ]] && zle history-beginning-search-backward \
      && [[ "$BUFFER" != "$_mpz_typed" ]]; then
      _MPZ_SMART_TAB_TYPED=$_mpz_typed
      _MPZ_SMART_TAB_PREFIX_CURSOR=$_mpz_typed_cursor
      _MPZ_SMART_TAB_FILLED=$BUFFER
      CURSOR=${#BUFFER}
      _MPZ_SMART_TAB_PENDING=1
      return 0
    fi
    _mpz_smart_tab_state_reset
  fi

  _mpz_smart_tab_complete
}
zle -N _mpz_smart_tab
_mpz_bind_all '^I' _mpz_smart_tab

_mpz_smart_tab_reset_precmd() {
  _mpz_smart_tab_state_reset
}
autoload -Uz add-zsh-hook
add-zsh-hook -d precmd _mpz_smart_tab_reset_precmd 2>/dev/null || true
add-zsh-hook precmd _mpz_smart_tab_reset_precmd

# Up and Down recall adjacent history entries in order and always place the
# cursor at the end of the recalled line so follow-up editing continues at EOL.
# Wrapping up-line-or-history / down-line-or-history (instead of binding
# history-beginning-search-backward) avoids prefix-search narrowing and
# prevents the cursor from landing at the start of the buffer or end of a
# prefix. Ctrl-R remains the separate fuzzy history interface.
_mpz_up_line_or_history() {
  local -i ret=0
  zle up-line-or-history || ret=$?
  CURSOR=${#BUFFER}
  return $ret
}
zle -N _mpz_up_line_or_history
_mpz_bind_all '^[[A' _mpz_up_line_or_history
_mpz_bind_all '^[OA' _mpz_up_line_or_history

_mpz_down_line_or_history() {
  local -i ret=0
  zle down-line-or-history || ret=$?
  CURSOR=${#BUFFER}
  return $ret
}
zle -N _mpz_down_line_or_history
_mpz_bind_all '^[[B' _mpz_down_line_or_history
_mpz_bind_all '^[OB' _mpz_down_line_or_history

# Atuin's AI binding is disabled. Preserve normal insertion in insert modes and
# native vi reverse/forward history search in command mode.
bindkey -M emacs '\?' self-insert
bindkey -M viins '\?' self-insert
bindkey -M vicmd '\?' vi-history-search-forward
bindkey -M vicmd '/' vi-history-search-backward

# Portable line-editing conveniences.
# Ctrl-Left/Right arrive with different sequences per terminal: xterm speaks
# CSI 1;5 D/C, the enhanced-keyboard terminals send the same spelling, rxvt and
# some others send CSI 5 D/C, and the legacy arrows are SS3 O. Bind every
# spelling in every keymap so word motion is uniform; the native single-char
# arrows are rebound to the selection-clearing widgets in word-motion.zsh.
bindkey -M emacs '^[[1;5D' backward-word
bindkey -M emacs '^[[1;5C' forward-word
bindkey -M emacs '^[[5D' backward-word
bindkey -M emacs '^[[5C' forward-word
bindkey -M emacs '^[[1;3D' backward-word
bindkey -M emacs '^[[1;3C' forward-word
bindkey -M emacs '^H' backward-kill-word
bindkey -M emacs '^[[3;5~' kill-word
bindkey -M emacs '^[[3~' delete-char
bindkey -M emacs '^[[H' beginning-of-line
bindkey -M emacs '^[[F' end-of-line
# Vi insert mode uses the same word-motion widgets Emacs does, so the shell
# behaves identically while editing regardless of the base keymap.
bindkey -M viins '^[[1;5D' backward-word
bindkey -M viins '^[[1;5C' forward-word
bindkey -M viins '^[[5D' backward-word
bindkey -M viins '^[[5C' forward-word
# Vi command mode maps the word motions to its own widgets.
bindkey -M vicmd '^[[1;5D' vi-backward-word
bindkey -M vicmd '^[[1;5C' vi-forward-word
bindkey -M vicmd '^[[5D' vi-backward-word
bindkey -M vicmd '^[[5C' vi-forward-word

if [[ "${widgets[accept-line]:-}" == user:* ]]; then
  local original_accept_line="${widgets[accept-line]#user:}"
  functions[_mpz_original_accept_line]=$functions[$original_accept_line]
else
  unfunction _mpz_original_accept_line 2>/dev/null || true
fi
zle -N accept-line _mpz_privacy_accept_line

unfunction _mpz_bind_all
