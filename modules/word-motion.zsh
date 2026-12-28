# Word motion, shift-selection, and clipboard copy/paste.
#
# Word rule: a word is a maximal run of non-blank characters, so '/', '-', '=',
# '_', '.', ':' and ',' stay glued to the word they sit in. `foo/bar_baz`,
# `--flag=x`, `err:12:30` and `&&` are each one unit, and ctrl+Left/Right,
# ctrl+Backspace, ctrl+Shift+Left/Right and the shift+arrow selections all move
# over that same unit. Whitespace is the only separator.
#
# Terminals spell these keys differently, so every common spelling is bound in
# all keymaps (emacs, viins, vicmd, and main):
#
#   ctrl+Left/Right        CSI 1;5 D/C   xterm and modern terminals
#                          CSI 5 D/C     rxvt-unicode and friends
#                          CSI 1;3 D/C   alt+Left/Right, the same motion
#   ctrl+Shift+Left/Right  CSI 1;6 D/C   word selection
#   Shift+Left/Right       CSI 1;2 D/C   character selection
#   ctrl+Backspace         ^H and ^W, ESC ^H, ESC DEL
#   Alt+Shift+C / Ctrl+Ins ESC C, CSI 99;4u / 67;4u, CSI 27;4;67~, CSI 2;5~,
#                          CSI 2^        copy active selection to clipboard
#   Alt+Shift+V /          ESC V, CSI 118;4u / 86;4u, CSI 27;4;86~,
#   Ctrl+Shift+Ins /       CSI 2;6~, CSI 2;3~
#   Alt+Ins                              paste system clipboard at cursor
#
# Backspace itself is never bound here: the terminals that answer Backspace
# with DEL (^?) must keep it a single-character delete, and the ones that
# answer with ^H take ctrl+Backspace from the same byte, so both readings are
# one key on a real keyboard. Forward delete keeps the standard CSI 3 ~ with
# ctrl+Delete on CSI 3;5 ~.
#
# Ctrl+Shift+C and Ctrl+Shift+V (and Shift+Insert) are intentionally NOT bound
# by default because common terminal emulators intercept those chords before
# they reach ZLE. Copy/paste default to chords terminals forward cleanly.
#
# Clipboard backend selection is lazy (zero startup cost) and cached on first
# use: Wayland (wl-copy/wl-paste) -> X11/XWayland (xclip) -> WSL2
# (clip.exe + powershell.exe, or pwsh.exe when powershell.exe is absent)
# -> OSC 52 escape (copy-only fallback over SSH or without local clipboard
# tools) -> quiet no-op. The WSL2 backend is used only when both copy and
# paste commands are available; paste runs
#   <powershell> -NoProfile -NonInteractive -Command 'Get-Clipboard -Raw'
# and trims one trailing CRLF, CR, or LF from the result.
#
# Machine-local seams (set before this module runs):
#   MPZ_WORD_MOTION=0   disable this entire module (motion, selection, clipboard)
#   MPZ_CLIPBOARD=0     disable clipboard widgets/bindings, keep word motion
#   MPZ_COPY_KEYS       array/string of key sequences for mpz-copy-region
#   MPZ_PASTE_KEYS      array/string of key sequences for mpz-paste-clipboard
#   MPZ_CLIPBOARD_WL_COPY, MPZ_CLIPBOARD_WL_PASTE, MPZ_CLIPBOARD_XCLIP,
#   MPZ_CLIPBOARD_WSL_COPY, MPZ_CLIPBOARD_WSL_PASTE, MPZ_CLIPBOARD_TTY
#                       explicit tool/tty paths (for overrides or tests);
#                       WSL defaults are clip.exe for copy and
#                       powershell.exe then pwsh.exe for paste

if [[ "${MPZ_WORD_MOTION:-1}" == 0 ]]; then
  return 0
fi

# --- Word positions ---------------------------------------------------------
# Both helpers publish their result in a global so a keypress never pays for a
# command substitution. They read BUFFER and CURSOR as ZLE leaves them, which
# is what makes the widgets safe to chain and to reuse the helpers directly.

typeset -gi _MPZ_WORD_POS=0

_mpz_word_back() {
  local i=$CURSOR buf=$BUFFER
  # CURSOR counts characters before the cursor, so the character at position
  # `i` is the one the cursor sits on and `buf[i]` is the one to its left.
  # Blank characters before the cursor belong to the previous word, so step
  # over them first; otherwise the run below would stop at a space never crossed.
  while (( i > 0 )) && [[ ${buf[i,i]} == [[:space:]] ]]; do (( i-- )); done
  while (( i > 0 )) && [[ ${buf[i,i]} != [[:space:]] ]]; do (( i-- )); done
  _MPZ_WORD_POS=$i
}

_mpz_word_fwd() {
  local i=$CURSOR n=${#BUFFER} buf=$BUFFER
  # Blanks before the cursor belong to the word just passed, so step over them
  # first, then take the run: otherwise the first loop would stop at the blank
  # and the third would swallow the following word as well.
  while (( i < n )) && [[ ${buf[i+1,i+1]} == [[:space:]] ]]; do (( i++ )); done
  while (( i < n )) && [[ ${buf[i+1,i+1]} != [[:space:]] ]]; do (( i++ )); done
  _MPZ_WORD_POS=$i
}

# --- Motion widgets ---------------------------------------------------------

mpz-backward-word() {
  _mpz_word_back
  CURSOR=$_MPZ_WORD_POS
}

mpz-forward-word() {
  _mpz_word_fwd
  CURSOR=$_MPZ_WORD_POS
}

# --- Kill widgets -----------------------------------------------------------
# Each kill goes through the kill ring (MARK + kill-region), so the text can be
# yanked and the cursor lands on the same column for both directions.

mpz-backward-kill-word() {
  _mpz_word_back
  local start=$_MPZ_WORD_POS
  if (( start >= CURSOR )); then
    zle beep
    return 0
  fi
  # shellcheck disable=SC2034  # MARK is read by ZLE's kill-region, not here.
  MARK=$start
  zle kill-region
}

mpz-kill-word() {
  _mpz_word_fwd
  local end=$_MPZ_WORD_POS
  if (( end <= CURSOR )); then
    zle beep
    return 0
  fi
  # shellcheck disable=SC2034  # MARK is read by ZLE's kill-region, not here.
  MARK=$CURSOR
  CURSOR=$end
  zle kill-region
}

# --- Selection widgets ------------------------------------------------------
# The mark is set once per selection and kept while the region grows, so
# shift+ctrl+Left then shift+ctrl+Right shrinks the selection back instead of
# restarting it.

mpz-backward-word-select() {
  if (( REGION_ACTIVE == 0 )); then
    MARK=$CURSOR
    REGION_ACTIVE=1
  fi
  _mpz_word_back
  CURSOR=$_MPZ_WORD_POS
}

mpz-forward-word-select() {
  if (( REGION_ACTIVE == 0 )); then
    MARK=$CURSOR
    REGION_ACTIVE=1
  fi
  _mpz_word_fwd
  CURSOR=$_MPZ_WORD_POS
}

mpz-backward-char-select() {
  if (( REGION_ACTIVE == 0 )); then
    MARK=$CURSOR
    REGION_ACTIVE=1
  fi
  zle backward-char
}

mpz-forward-char-select() {
  if (( REGION_ACTIVE == 0 )); then
    MARK=$CURSOR
    REGION_ACTIVE=1
  fi
  zle forward-char
}

# Plain arrows drop the selection instead of extending it. ZLE leaves the
# region active across its own motion widgets, so the arrows get a wrapper that
# clears it before moving.

mpz-backward-char() {
  zle deactivate-region
  zle backward-char
}

mpz-forward-char() {
  zle deactivate-region
  zle forward-char
}

typeset -a _mpz_widgets
_mpz_widgets=(
  mpz-backward-word mpz-forward-word
  mpz-backward-kill-word mpz-kill-word
  mpz-backward-word-select mpz-forward-word-select
  mpz-backward-char-select mpz-forward-char-select
  mpz-backward-char mpz-forward-char
)
for widget in "${_mpz_widgets[@]}"; do
  zle -N "$widget"
done
unset _mpz_widgets

# The helpers stay defined for as long as the widgets call them; unfunctioning
# them would leave every widget failing on the first keypress.

# --- Binding ----------------------------------------------------------------
# One helper over the three keymaps, so a spelling added later cannot be missed
# in one of them.

_mpz_bind_motion() {
  local keymap
  for keymap in emacs viins vicmd; do
    bindkey -M "$keymap" '^[[1;5D' mpz-backward-word
    bindkey -M "$keymap" '^[[1;5C' mpz-forward-word
    bindkey -M "$keymap" '^[[5D' mpz-backward-word
    bindkey -M "$keymap" '^[[5C' mpz-forward-word
    bindkey -M "$keymap" '^[[1;3D' mpz-backward-word
    bindkey -M "$keymap" '^[[1;3C' mpz-forward-word

    bindkey -M "$keymap" '^[[1;6D' mpz-backward-word-select
    bindkey -M "$keymap" '^[[1;6C' mpz-forward-word-select
    bindkey -M "$keymap" '^[[6D' mpz-backward-word-select
    bindkey -M "$keymap" '^[[6C' mpz-forward-word-select

    bindkey -M "$keymap" '^[[1;2D' mpz-backward-char-select
    bindkey -M "$keymap" '^[[1;2C' mpz-forward-char-select
    bindkey -M "$keymap" '^[[2D' mpz-backward-char-select
    bindkey -M "$keymap" '^[[2C' mpz-forward-char-select

    bindkey -M "$keymap" '^H' mpz-backward-kill-word
    bindkey -M "$keymap" '^W' mpz-backward-kill-word
    bindkey -M "$keymap" '\e^H' mpz-backward-kill-word
    bindkey -M "$keymap" '\e\x7f' mpz-backward-kill-word
    bindkey -M "$keymap" '^[[3;5~' mpz-kill-word
  done
}

# Plain arrows, where the terminals send them: application-cursor mode off
# gives CSI D/C, on gives SS3 D/C. The up/down arrows keep the history widgets
# modules/keys.zsh set so the reserved-key contract stays in one place.

_mpz_bind_plain_arrows() {
  local keymap
  for keymap in emacs viins; do
    bindkey -M "$keymap" '^[[D' mpz-backward-char
    bindkey -M "$keymap" '^[OD' mpz-backward-char
    bindkey -M "$keymap" '^[[C' mpz-forward-char
    bindkey -M "$keymap" '^[OC' mpz-forward-char
  done
  bindkey -M vicmd '^[[D' vi-backward-char
  bindkey -M vicmd '^[OD' vi-backward-char
  bindkey -M vicmd '^[[C' vi-forward-char
  bindkey -M vicmd '^[OC' vi-forward-char
}

_mpz_bind_motion
_mpz_bind_plain_arrows

unfunction _mpz_bind_motion _mpz_bind_plain_arrows

# --- Clipboard copy/paste ---------------------------------------------------
# Installed unless MPZ_CLIPBOARD=0. Backend detection happens lazily on first
# copy or paste and is cached in globals so startup pays no subprocess cost.

if [[ "${MPZ_CLIPBOARD:-1}" != 0 ]]; then
  typeset -g _MPZ_CLIP_BACKEND=''
  typeset -g _MPZ_CLIP_COPY_BIN=''
  typeset -g _MPZ_CLIP_PASTE_BIN=''

  _mpz_clip_find_cmd() {
    local override="$1" name="$2"
    if [[ -n "$override" ]]; then
      [[ -x "$override" ]] && { REPLY="$override"; return 0; }
      return 1
    fi
    if (( $+commands[$name] )); then
      REPLY="${commands[$name]}"
      return 0
    fi
    return 1
  }

  _mpz_clip_probe() {
    if [[ -n "$_MPZ_CLIP_BACKEND" ]]; then
      [[ "$_MPZ_CLIP_BACKEND" != none ]]
      return $?
    fi

    local copy_bin=''
    if [[ -n "${WAYLAND_DISPLAY:-}" ]] && \
      _mpz_clip_find_cmd "${MPZ_CLIPBOARD_WL_COPY:-}" wl-copy; then
      copy_bin="$REPLY"
      if _mpz_clip_find_cmd "${MPZ_CLIPBOARD_WL_PASTE:-}" wl-paste; then
        _MPZ_CLIP_BACKEND='wayland'
        _MPZ_CLIP_COPY_BIN="$copy_bin"
        _MPZ_CLIP_PASTE_BIN="$REPLY"
        REPLY=''
        return 0
      fi
    fi

    if [[ -n "${DISPLAY:-}" ]] && \
      _mpz_clip_find_cmd "${MPZ_CLIPBOARD_XCLIP:-}" xclip; then
      _MPZ_CLIP_BACKEND='xclip'
      _MPZ_CLIP_COPY_BIN="$REPLY"
      _MPZ_CLIP_PASTE_BIN="$REPLY"
      REPLY=''
      return 0
    fi

    local wsl_copy_bin='' wsl_paste_bin=''
    if _mpz_clip_find_cmd "${MPZ_CLIPBOARD_WSL_COPY:-}" clip.exe; then
      wsl_copy_bin="$REPLY"
      if [[ -n "${MPZ_CLIPBOARD_WSL_PASTE:-}" ]]; then
        if _mpz_clip_find_cmd "$MPZ_CLIPBOARD_WSL_PASTE" powershell.exe; then
          wsl_paste_bin="$REPLY"
        fi
      elif _mpz_clip_find_cmd '' powershell.exe; then
        wsl_paste_bin="$REPLY"
      elif _mpz_clip_find_cmd '' pwsh.exe; then
        wsl_paste_bin="$REPLY"
      fi
      if [[ -n "$wsl_paste_bin" ]]; then
        _MPZ_CLIP_BACKEND='wsl'
        _MPZ_CLIP_COPY_BIN="$wsl_copy_bin"
        _MPZ_CLIP_PASTE_BIN="$wsl_paste_bin"
        REPLY=''
        return 0
      fi
    fi

    local tty="${MPZ_CLIPBOARD_TTY:-/dev/tty}"
    if [[ "${TERM:-dumb}" != dumb && -w "$tty" ]] && (( $+commands[base64] )); then
      _MPZ_CLIP_BACKEND='osc52'
      _MPZ_CLIP_COPY_BIN=''
      _MPZ_CLIP_PASTE_BIN=''
      REPLY=''
      return 0
    fi

    _MPZ_CLIP_BACKEND='none'
    _MPZ_CLIP_COPY_BIN=''
    _MPZ_CLIP_PASTE_BIN=''
    REPLY=''
    return 1
  }

  _mpz_clip_copy() {
    local payload="$1"
    _mpz_clip_probe || return 1

    case "$_MPZ_CLIP_BACKEND" in
      wayland)
        print -rn -- "$payload" | "$_MPZ_CLIP_COPY_BIN" >/dev/null 2>&1
        ;;
      xclip)
        print -rn -- "$payload" | "$_MPZ_CLIP_COPY_BIN" -selection clipboard -in >/dev/null 2>&1
        ;;
      wsl)
        print -rn -- "$payload" | "$_MPZ_CLIP_COPY_BIN" >/dev/null 2>&1
        ;;
      osc52)
        local tty="${MPZ_CLIPBOARD_TTY:-/dev/tty}" b64=''
        [[ -w "$tty" ]] || return 1
        b64=$(print -rn -- "$payload" | command base64 2>/dev/null) || return 1
        b64=${b64//[[:space:]]/}
        print -rn -- $'\e]52;c;'"${b64}"$'\a' > "$tty" 2>/dev/null
        ;;
      *)
        return 1
        ;;
    esac
  }

  _mpz_clip_paste() {
    REPLY=''
    _mpz_clip_probe || return 1

    local raw=''
    local -i rc=0
    case "$_MPZ_CLIP_BACKEND" in
      wayland)
        raw=$(
          "$_MPZ_CLIP_PASTE_BIN" --no-newline 2>/dev/null
          rc=$?
          print -n -- .
          exit $rc
        )
        rc=$?
        ;;
      xclip)
        raw=$(
          "$_MPZ_CLIP_PASTE_BIN" -selection clipboard -out 2>/dev/null
          rc=$?
          print -n -- .
          exit $rc
        )
        rc=$?
        ;;
      wsl)
        raw=$(
          "$_MPZ_CLIP_PASTE_BIN" -NoProfile -NonInteractive \
            -Command 'Get-Clipboard -Raw' 2>/dev/null
          rc=$?
          print -n -- .
          exit $rc
        )
        rc=$?
        ;;
      *)
        # OSC 52 clipboard read is disabled by default in most terminals for
        # security and cannot be queried synchronously inside ZLE without
        # risking input corruption.
        return 1
        ;;
    esac

    (( rc == 0 )) || return $rc
    raw=${raw%.}
    # Strip only a single trailing line ending; preserve interior newlines.
    # Windows Get-Clipboard -Raw returns CRLF, while native tools return LF.
    if [[ "$raw" == *$'\r\n' ]]; then
      raw=${raw%$'\r\n'}
    elif [[ "$raw" == *$'\n' || "$raw" == *$'\r' ]]; then
      raw=${raw%?}
    fi
    REPLY=$raw
    return 0
  }

  mpz-copy-region() {
    if (( ${REGION_ACTIVE:-0} == 0 || ${MARK:-0} == ${CURSOR:-0} )); then
      zle && zle beep
      return 0
    fi
    local -i lo=$(( MARK < CURSOR ? MARK : CURSOR ))
    local -i hi=$(( MARK > CURSOR ? MARK : CURSOR ))
    local text="${BUFFER[lo+1,hi]}"
    if ! _mpz_clip_copy "$text"; then
      zle && zle beep
    fi
    return 0
  }

  mpz-paste-clipboard() {
    if ! _mpz_clip_paste; then
      zle && zle beep
      return 0
    fi
    local text="$REPLY"
    REPLY=''
    local head='' tail=''
    (( CURSOR > 0 )) && head="${BUFFER[1,CURSOR]}"
    (( CURSOR < ${#BUFFER} )) && tail="${BUFFER[CURSOR+1,-1]}"
    BUFFER="${head}${text}${tail}"
    (( CURSOR += ${#text} ))
    if (( ${REGION_ACTIVE:-0} != 0 )); then
      REGION_ACTIVE=0
    fi
    return 0
  }

  zle -N mpz-copy-region
  zle -N mpz-paste-clipboard

  _mpz_bind_clipboard() {
    local -a copy_keys paste_keys
    if (( $+MPZ_COPY_KEYS )); then
      copy_keys=("${MPZ_COPY_KEYS[@]}")
    else
      copy_keys=(
        '\eC'
        '^[[99;4u'
        '^[[67;4u'
        '^[[27;4;67~'
        '^[[2;5~'
        '^[[2\^'
      )
    fi
    if (( $+MPZ_PASTE_KEYS )); then
      paste_keys=("${MPZ_PASTE_KEYS[@]}")
    else
      paste_keys=(
        '\eV'
        '^[[118;4u'
        '^[[86;4u'
        '^[[27;4;86~'
        '^[[2;6~'
        '^[[2;3~'
      )
    fi

    local keymap seq
    for keymap in emacs viins vicmd main; do
      for seq in "${copy_keys[@]}"; do
        [[ -n "$seq" ]] && bindkey -M "$keymap" "$seq" mpz-copy-region
      done
      for seq in "${paste_keys[@]}"; do
        [[ -n "$seq" ]] && bindkey -M "$keymap" "$seq" mpz-paste-clipboard
      done
    done
  }

  _mpz_bind_clipboard
  unfunction _mpz_bind_clipboard
fi
