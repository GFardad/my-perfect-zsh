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

if (( $+commands[fzf] )) && (( $+functions[fzf-tab-complete] )); then
  _mpz_bind_all '^I' fzf-tab-complete
else
  _mpz_bind_all '^I' expand-or-complete
fi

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

_mpz_down_line_or_history() {
  local -i ret=0
  zle down-line-or-history || ret=$?
  CURSOR=${#BUFFER}
  return $ret
}
zle -N _mpz_down_line_or_history
_mpz_bind_all '^[[B' _mpz_down_line_or_history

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
# arrows (:OC/:OD) stay forward-char/backward-char.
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
