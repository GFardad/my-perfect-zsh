#!/usr/bin/env zsh
# Word-motion regression tests.
#
# The helpers are the whole contract, so they are exercised directly: the
# widgets and key bindings only publish their result, and the pty smoke tests
# cover the binding side. One call from one cursor, against three lines whose
# word boundaries exercise every rule: a symbol group stays whole, blanks
# between words belong to neither, and a run at the buffer edge is a word.
#
# Cursor convention: CURSOR counts characters before the cursor, so the
# character at index CURSOR is the one the cursor sits on and buf[i] is the
# one to its left. Verified against Zsh's own emacs-forward-word, which stops
# at the same positions.

set -u

ROOT=${0:A:h:h}
typeset -gi _MPZ_WORD_POS=0
eval "$(sed -n '/^_mpz_word_back()/,/^}/p;/^_mpz_word_fwd()/,/^}/p' \
  "$ROOT/modules/word-motion.zsh")"

typeset -gi PASSED=0 FAILED=0
ok() {
  ((PASSED++))
  print -r -- "ok - $1"
}
bad() {
  ((FAILED++))
  print -u2 -r -- "not ok - $1 (got '$2' want '$3')"
}

# One step from one cursor. Word boundaries for the three probe lines, from
# Zsh's own forward-word:
#   'echo aa:1:2 bb/gamma cc'   words at 0, 5, 12, 21, ends 4, 11, 20, 23
#   'cmd && pipe | x'           words at 0, 4, 7, 12, 13, ends 3, 6, 11, 12, 14, 15
#   'path/to/file --opt=v x'    words at 0, 13, 20, ends 12, 19, 22
bw_chk() {
  local line=$1 cursor=$2 want=$3
  BUFFER=$line
  CURSOR=$cursor
  _mpz_word_back
  [[ "$_MPZ_WORD_POS" == "$want" ]] && ok "bw $cursor->$want" ||
    bad "bw $cursor->$want" "$_MPZ_WORD_POS" "$want"
}
fw_chk() {
  local line=$1 cursor=$2 want=$3
  BUFFER=$line
  CURSOR=$cursor
  _mpz_word_fwd
  [[ "$_MPZ_WORD_POS" == "$want" ]] && ok "fw $cursor->$want" ||
    bad "fw $cursor->$want" "$_MPZ_WORD_POS" "$want"
}

line='echo aa:1:2 bb/gamma cc'
for pair in 23:21 21:12 12:5 5:0; do
  bw_chk "$line" "${pair%%:*}" "${pair##*:}"
done
for pair in 0:4 4:11 11:20 20:23; do
  fw_chk "$line" "${pair%%:*}" "${pair##*:}"
done

# '&&' and '|' are single-symbol groups, so each is one word.
line='cmd && pipe | x'
for pair in 15:14 14:12 12:7 7:4 4:0; do
  bw_chk "$line" "${pair%%:*}" "${pair##*:}"
done
for pair in 0:3 3:6 6:11 11:13 13:15; do
  fw_chk "$line" "${pair%%:*}" "${pair##*:}"
done

# Slashes, dashes and '=' keep the word whole.
line='path/to/file --opt=v x'
for pair in 22:21 21:13 13:0; do
  bw_chk "$line" "${pair%%:*}" "${pair##*:}"
done
for pair in 0:12 12:20 20:22; do
  fw_chk "$line" "${pair%%:*}" "${pair##*:}"
done

# A colon group is one word in both directions.
BUFFER='err:12:30'
CURSOR=0
_mpz_word_fwd
[[ "$_MPZ_WORD_POS" == 9 ]] && ok "colon group forward" ||
  bad "colon group forward" "$_MPZ_WORD_POS" "9"
BUFFER='err:12:30'
CURSOR=9
_mpz_word_back
[[ "$_MPZ_WORD_POS" == 0 ]] && ok "colon group backward" ||
  bad "colon group backward" "$_MPZ_WORD_POS" "0"

# Blank handling: leading blanks are skipped backward, trailing ones forward.
BUFFER='  spaced'
CURSOR=8
_mpz_word_back
[[ "$_MPZ_WORD_POS" == 2 ]] && ok "leading blanks skipped" ||
  bad "leading blanks skipped" "$_MPZ_WORD_POS" "2"
BUFFER='trailing  '
CURSOR=10
_mpz_word_back
[[ "$_MPZ_WORD_POS" == 0 ]] && ok "trailing blanks skipped" ||
  bad "trailing blanks skipped" "$_MPZ_WORD_POS" "0"
BUFFER='  lead'
CURSOR=2
_mpz_word_fwd
[[ "$_MPZ_WORD_POS" == 6 ]] && ok "forward skips leading blanks" ||
  bad "forward skips leading blanks" "$_MPZ_WORD_POS" "6"

# Buffer edges are words.
BUFFER='x'
CURSOR=0
_mpz_word_fwd
[[ "$_MPZ_WORD_POS" == 1 ]] && ok "single character forward" ||
  bad "single character forward" "$_MPZ_WORD_POS" "1"
BUFFER=''
CURSOR=0
_mpz_word_fwd
[[ "$_MPZ_WORD_POS" == 0 ]] && ok "empty buffer forward" ||
  bad "empty buffer forward" "$_MPZ_WORD_POS" "0"
BUFFER=''
CURSOR=0
_mpz_word_back
[[ "$_MPZ_WORD_POS" == 0 ]] && ok "empty buffer backward" ||
  bad "empty buffer backward" "$_MPZ_WORD_POS" "0"

# --- Clipboard widgets, bindings, backend probe, and local seams ------------
# Every clipboard check runs in an isolated subshell with fake backend scripts
# under mktemp -d so the real system clipboard is never read or modified.

CLIP_TMP=$(mktemp -d "${TMPDIR:-/tmp}/mpz-clip-test.XXXXXX") || exit 1
trap 'rm -rf -- "$CLIP_TMP"' EXIT INT TERM

CLIP_STORE="$CLIP_TMP/wayland.clip"
XCLIP_STORE="$CLIP_TMP/xclip.clip"
WSL_STORE="$CLIP_TMP/wsl.clip"
OSC52_TTY="$CLIP_TMP/osc52.tty"
: >"$OSC52_TTY"

cat >"$CLIP_TMP/wl-copy" <<'EOF'
#!/bin/sh
cat > "$MPZ_TEST_CLIP_STORE"
EOF
chmod +x "$CLIP_TMP/wl-copy"

cat >"$CLIP_TMP/wl-paste" <<'EOF'
#!/bin/sh
if [ "${1-}" != '--no-newline' ]; then
  exit 2
fi
[ -f "$MPZ_TEST_CLIP_STORE" ] || exit 1
cat "$MPZ_TEST_CLIP_STORE"
EOF
chmod +x "$CLIP_TMP/wl-paste"

cat >"$CLIP_TMP/xclip" <<'EOF'
#!/bin/sh
mode=''
while [ $# -gt 0 ]; do
  case "$1" in
    -i|-in) mode='in' ;;
    -o|-out) mode='out' ;;
    -selection) shift ;;
  esac
  shift
done
if [ "$mode" = 'in' ]; then
  cat > "$MPZ_TEST_XCLIP_STORE"
elif [ "$mode" = 'out' ]; then
  [ -f "$MPZ_TEST_XCLIP_STORE" ] || exit 1
  cat "$MPZ_TEST_XCLIP_STORE"
else
  exit 2
fi
EOF
chmod +x "$CLIP_TMP/xclip"

cat >"$CLIP_TMP/clip.exe" <<'EOF'
#!/bin/sh
cat > "$MPZ_TEST_WSL_STORE"
EOF
chmod +x "$CLIP_TMP/clip.exe"

cat >"$CLIP_TMP/powershell.exe" <<'EOF'
#!/bin/sh
if [ "$#" -ne 4 ] ||
   [ "$1" != '-NoProfile' ] ||
   [ "$2" != '-NonInteractive' ] ||
   [ "$3" != '-Command' ] ||
   [ "$4" != 'Get-Clipboard -Raw' ]; then
  exit 2
fi
[ -f "$MPZ_TEST_WSL_STORE" ] || exit 1
cat "$MPZ_TEST_WSL_STORE"
EOF
chmod +x "$CLIP_TMP/powershell.exe"

# Alternate fake WSL layouts: pwsh.exe only (no powershell.exe), one WSL
# command missing at a time, and custom override binaries.
mkdir -p "$CLIP_TMP/pwsh-only" "$CLIP_TMP/wsl-no-copy" "$CLIP_TMP/wsl-no-paste" \
  "$CLIP_TMP/wsl-custom"
cp "$CLIP_TMP/clip.exe" "$CLIP_TMP/pwsh-only/clip.exe"
cp "$CLIP_TMP/powershell.exe" "$CLIP_TMP/pwsh-only/pwsh.exe"
cp "$CLIP_TMP/powershell.exe" "$CLIP_TMP/wsl-no-copy/powershell.exe"
cp "$CLIP_TMP/clip.exe" "$CLIP_TMP/wsl-no-paste/clip.exe"
cp "$CLIP_TMP/clip.exe" "$CLIP_TMP/wsl-custom/custom-clip"
cp "$CLIP_TMP/powershell.exe" "$CLIP_TMP/wsl-custom/custom-pwsh.exe"

# Helper for running a snippet in a fresh subshell with word-motion loaded.
clip_eval() {
  /usr/bin/zsh -fc "set -u; $1"
}

# 1. Regression: copy and paste widgets exist, are registered with ZLE, and are
# bound to the expected terminal-forwarded sequences in emacs/viins/vicmd/main.
typeset -a COPY_EXPECTED_BINDINGS=(
  '"^[C" mpz-copy-region'
  '"^[[99;4u" mpz-copy-region'
  '"^[[67;4u" mpz-copy-region'
  '"^[[27;4;67~" mpz-copy-region'
  '"^[[2;5~" mpz-copy-region'
  '"^[[2\^" mpz-copy-region'
)
typeset -a PASTE_EXPECTED_BINDINGS=(
  '"^[V" mpz-paste-clipboard'
  '"^[[118;4u" mpz-paste-clipboard'
  '"^[[86;4u" mpz-paste-clipboard'
  '"^[[27;4;86~" mpz-paste-clipboard'
  '"^[[2;6~" mpz-paste-clipboard'
  '"^[[2;3~" mpz-paste-clipboard'
)

WIDGET_PROBE=$(clip_eval "
  source ${(q)ROOT}/modules/word-motion.zsh
  print -r -- \"fn_copy=\${+functions[mpz-copy-region]}\"
  print -r -- \"fn_paste=\${+functions[mpz-paste-clipboard]}\"
  zle -l | grep -E '^mpz-(copy-region|paste-clipboard)\$' | sort | sed 's/^/zle=/'
  print -r -- \"startup_backend=\${_MPZ_CLIP_BACKEND:-unset}\"
  for km in emacs viins vicmd main; do
    bindkey -M \"\$km\" | grep -E ' mpz-(copy-region|paste-clipboard)\$' | sed \"s/^/bind|\$km|/\"
  done
")

[[ "$WIDGET_PROBE" == *'fn_copy=1'* ]] &&
  ok "mpz-copy-region function exists" ||
  bad "mpz-copy-region function exists" "$WIDGET_PROBE" "fn_copy=1"
[[ "$WIDGET_PROBE" == *'fn_paste=1'* ]] &&
  ok "mpz-paste-clipboard function exists" ||
  bad "mpz-paste-clipboard function exists" "$WIDGET_PROBE" "fn_paste=1"
[[ "$WIDGET_PROBE" == *'zle=mpz-copy-region'* ]] &&
  ok "mpz-copy-region registered as ZLE widget" ||
  bad "mpz-copy-region registered as ZLE widget" "$WIDGET_PROBE" "zle=mpz-copy-region"
[[ "$WIDGET_PROBE" == *'zle=mpz-paste-clipboard'* ]] &&
  ok "mpz-paste-clipboard registered as ZLE widget" ||
  bad "mpz-paste-clipboard registered as ZLE widget" "$WIDGET_PROBE" "zle=mpz-paste-clipboard"
[[ "$WIDGET_PROBE" == *'startup_backend=unset'* ]] &&
  ok "clipboard backend is not probed at startup" ||
  bad "clipboard backend is not probed at startup" "$WIDGET_PROBE" "startup_backend=unset"

for km in emacs viins vicmd main; do
  for binding in "${COPY_EXPECTED_BINDINGS[@]}"; do
    needle="bind|${km}|${binding}"
    [[ "$WIDGET_PROBE" == *"$needle"* ]] &&
      ok "copy bound in $km: $binding" ||
      bad "copy bound in $km: $binding" "missing" "$needle"
  done
  for binding in "${PASTE_EXPECTED_BINDINGS[@]}"; do
    needle="bind|${km}|${binding}"
    [[ "$WIDGET_PROBE" == *"$needle"* ]] &&
      ok "paste bound in $km: $binding" ||
      bad "paste bound in $km: $binding" "missing" "$needle"
  done
done

# Ctrl-Shift-C / Ctrl-Shift-V must NOT be dead-bound by default.
if [[ "$WIDGET_PROBE" == *'99;6u'* || "$WIDGET_PROBE" == *'67;6u'* ||
  "$WIDGET_PROBE" == *'118;6u'* || "$WIDGET_PROBE" == *'86;6u'* ]]; then
  bad "ctrl+shift+c/v not dead-bound by default" "$WIDGET_PROBE" "absent"
else
  ok "ctrl+shift+c/v not dead-bound by default"
fi

# 2. Backend probe: prefers wl-copy/wl-paste on Wayland and caches the result,
# falls back to xclip on X11, then OSC 52, then none.
PROBE_WL=$(
  WAYLAND_DISPLAY=wayland-test \
    DISPLAY=:99 \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    print -r -- \"before=\${_MPZ_CLIP_BACKEND:-empty}\"
    _mpz_clip_probe
    print -r -- \"first=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}\"
    # Mutate environment after first probe: cached backend must remain unchanged.
    unset WAYLAND_DISPLAY
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy
    _mpz_clip_probe
    print -r -- \"cached=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}\"
  "
)
[[ "$PROBE_WL" == *'before=empty'* ]] &&
  ok "wayland probe stays empty until first use" ||
  bad "wayland probe stays empty until first use" "$PROBE_WL" "before=empty"
[[ "$PROBE_WL" == *"first=0|wayland|$CLIP_TMP/wl-copy"* ]] &&
  ok "probe prefers wl-copy on Wayland" ||
  bad "probe prefers wl-copy on Wayland" "$PROBE_WL" "first=0|wayland|$CLIP_TMP/wl-copy"
[[ "$PROBE_WL" == *"cached=0|wayland|$CLIP_TMP/wl-copy"* ]] &&
  ok "probe caches Wayland decision across calls" ||
  bad "probe caches Wayland decision across calls" "$PROBE_WL" "cached=0|wayland|$CLIP_TMP/wl-copy"

PROBE_XCLIP=$(
  WAYLAND_DISPLAY='' \
    DISPLAY=:99 \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"rc=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}\"
  "
)
[[ "$PROBE_XCLIP" == *"rc=0|xclip|$CLIP_TMP/xclip"* ]] &&
  ok "probe falls back to xclip when Wayland is unavailable" ||
  bad "probe falls back to xclip when Wayland is unavailable" "$PROBE_XCLIP" "rc=0|xclip|$CLIP_TMP/xclip"

PROBE_OSC52=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=xterm-256color \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_WSL_COPY=/nonexistent/clip.exe \
    MPZ_CLIPBOARD_WSL_PASTE=/nonexistent/powershell.exe \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
    BUFFER='echo hello world'; MARK=5; CURSOR=10; REGION_ACTIVE=1
    mpz-copy-region
    print -r -- \"after_copy=\${BUFFER}|\${CURSOR}|\${MARK}|\${REGION_ACTIVE}\"
    mpz-paste-clipboard
    print -r -- \"after_paste=\${BUFFER}|\${CURSOR}|\${REGION_ACTIVE}\"
  "
)
[[ "$PROBE_OSC52" == *'probe=0|osc52'* ]] &&
  ok "probe falls back to OSC 52 without Wayland or X11 tools" ||
  bad "probe falls back to OSC 52 without Wayland or X11 tools" "$PROBE_OSC52" "probe=0|osc52"
[[ "$PROBE_OSC52" == *'after_copy=echo hello world|10|5|1'* ]] &&
  ok "OSC 52 copy keeps buffer, cursor, and active selection unchanged" ||
  bad "OSC 52 copy keeps buffer, cursor, and active selection unchanged" "$PROBE_OSC52" "after_copy=echo hello world|10|5|1"
[[ "$PROBE_OSC52" == *'after_paste=echo hello world|10|1'* ]] &&
  ok "OSC 52 paste fails quietly without corrupting buffer" ||
  bad "OSC 52 paste fails quietly without corrupting buffer" "$PROBE_OSC52" "after_paste=echo hello world|10|1"
OSC52_EXPECTED=$'\e]52;c;aGVsbG8=\a'
OSC52_ACTUAL=$(<"$OSC52_TTY")
[[ "$OSC52_ACTUAL" == "$OSC52_EXPECTED" ]] &&
  ok "OSC 52 writes exact base64 escape sequence to tty" ||
  bad "OSC 52 writes exact base64 escape sequence to tty" "${(qq)OSC52_ACTUAL}" "${(qq)OSC52_EXPECTED}"

PROBE_NONE=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_WSL_COPY=/nonexistent/clip.exe \
    MPZ_CLIPBOARD_WSL_PASTE=/nonexistent/powershell.exe \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
    BUFFER='keep me'; MARK=0; CURSOR=4; REGION_ACTIVE=1
    mpz-copy-region
    mpz-paste-clipboard
    print -r -- \"state=\${BUFFER}|\${CURSOR}|\${MARK}|\${REGION_ACTIVE}\"
  " 2>"$CLIP_TMP/none.err"
)
[[ "$PROBE_NONE" == *'probe=1|none'* ]] &&
  ok "probe caches none when no backend exists" ||
  bad "probe caches none when no backend exists" "$PROBE_NONE" "probe=1|none"
[[ "$PROBE_NONE" == *'state=keep me|4|0|1'* ]] &&
  ok "missing backend fails quietly without corrupting buffer" ||
  bad "missing backend fails quietly without corrupting buffer" "$PROBE_NONE" "state=keep me|4|0|1"
[[ ! -s "$CLIP_TMP/none.err" ]] &&
  ok "missing backend emits no stderr" ||
  bad "missing backend emits no stderr" "$(<"$CLIP_TMP/none.err")" ""

# 3. Copy and paste behavior: selection stays intact on copy; paste inserts
# literally at CURSOR, strips only one trailing newline, keeps interior
# newlines, moves CURSOR to end of inserted text, and leaks nothing.
rm -f "$CLIP_STORE"
ROUNDTRIP_OUT=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh

    # Select backward over a symbol-bearing word, then copy.
    BUFFER='echo foo/bar_baz --flag=1'
    CURSOR=16
    MARK=0
    REGION_ACTIVE=0
    mpz-backward-word-select
    mpz-copy-region
    print -r -- \"copy_state=\${BUFFER}|\${CURSOR}|\${MARK}|\${REGION_ACTIVE}\"

    # Paste at the middle of another buffer (CURSOR=3 in 'ab cd').
    BUFFER='ab cd'
    CURSOR=3
    MARK=0
    REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"paste_mid=\${BUFFER}|\${CURSOR}\"

    # Paste at CURSOR=0 (buffer start) and at EOL.
    BUFFER='tail'
    CURSOR=0
    mpz-paste-clipboard
    print -r -- \"paste_start=\${BUFFER}|\${CURSOR}\"

    BUFFER='head:'
    CURSOR=5
    mpz-paste-clipboard
    print -r -- \"paste_end=\${BUFFER}|\${CURSOR}\"
  " 2>"$CLIP_TMP/rt.err"
)
[[ "$ROUNDTRIP_OUT" == *'copy_state=echo foo/bar_baz --flag=1|5|16|1'* ]] &&
  ok "copy preserves buffer, cursor, mark, and active selection" ||
  bad "copy preserves buffer, cursor, mark, and active selection" "$ROUNDTRIP_OUT" "copy_state=echo foo/bar_baz --flag=1|5|16|1"
CLIP_WRITTEN=''
[[ -f "$CLIP_STORE" ]] && CLIP_WRITTEN=$(<"$CLIP_STORE")
[[ "$CLIP_WRITTEN" == 'foo/bar_baz' ]] &&
  ok "copy writes exact selected region to clipboard backend" ||
  bad "copy writes exact selected region to clipboard backend" "$CLIP_WRITTEN" "foo/bar_baz"
[[ "$ROUNDTRIP_OUT" == *'paste_mid=ab foo/bar_bazcd|14'* ]] &&
  ok "paste inserts payload at cursor and advances cursor to end" ||
  bad "paste inserts payload at cursor and advances cursor to end" "$ROUNDTRIP_OUT" "paste_mid=ab foo/bar_bazcd|14"
[[ "$ROUNDTRIP_OUT" == *'paste_start=foo/bar_baztail|11'* ]] &&
  ok "paste at cursor 0 inserts at start and advances cursor" ||
  bad "paste at cursor 0 inserts at start and advances cursor" "$ROUNDTRIP_OUT" "paste_start=foo/bar_baztail|11"
[[ "$ROUNDTRIP_OUT" == *'paste_end=head:foo/bar_baz|16'* ]] &&
  ok "paste at end of buffer appends and advances cursor" ||
  bad "paste at end of buffer appends and advances cursor" "$ROUNDTRIP_OUT" "paste_end=head:foo/bar_baz|16"
[[ ! -s "$CLIP_TMP/rt.err" ]] &&
  ok "copy/paste emits no stderr" ||
  bad "copy/paste emits no stderr" "$(<"$CLIP_TMP/rt.err")" ""

# Paste newline & literal-character edge cases.
printf 'one\ntwo\n' >"$CLIP_STORE"
PASTE_NL_SINGLE=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${CURSOR}|\${(qq)BUFFER}\"
  "
)
EXPECTED_SINGLE=$'[one\ntwo]'
WANT_SINGLE="8|${(qq)EXPECTED_SINGLE}"
[[ "$PASTE_NL_SINGLE" == "$WANT_SINGLE" ]] &&
  ok "paste strips one trailing newline and keeps interior newlines" ||
  bad "paste strips one trailing newline and keeps interior newlines" "$PASTE_NL_SINGLE" "$WANT_SINGLE"

printf 'line\n\n' >"$CLIP_STORE"
PASTE_NL_DOUBLE=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${CURSOR}|\${(qq)BUFFER}\"
  "
)
EXPECTED_DOUBLE=$'[line\n]'
WANT_DOUBLE="6|${(qq)EXPECTED_DOUBLE}"
[[ "$PASTE_NL_DOUBLE" == "$WANT_DOUBLE" ]] &&
  ok "paste strips only a single trailing newline when multiple exist" ||
  bad "paste strips only a single trailing newline when multiple exist" "$PASTE_NL_DOUBLE" "$WANT_DOUBLE"

printf '%s' '$HOME `id` -n -- \t' >"$CLIP_STORE"
PASTE_LITERAL=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='<>'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${CURSOR}|\${BUFFER}\"
  "
)
[[ "$PASTE_LITERAL" == '20|<$HOME `id` -n -- \t>' ]] &&
  ok "paste inserts metacharacters and flags literally" ||
  bad "paste inserts metacharacters and flags literally" "$PASTE_LITERAL" '20|<$HOME `id` -n -- \t>'

# Copy with no active selection must not overwrite clipboard.
printf '%s' 'sentinel' >"$CLIP_STORE"
NOSEL_OUT=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='echo hi'; MARK=0; CURSOR=4; REGION_ACTIVE=0
    mpz-copy-region
    print -r -- \"\${BUFFER}|\${CURSOR}|\${REGION_ACTIVE}\"
  " 2>"$CLIP_TMP/nosel.err"
)
[[ "$NOSEL_OUT" == 'echo hi|4|0' && "$(<"$CLIP_STORE")" == 'sentinel' && ! -s "$CLIP_TMP/nosel.err" ]] &&
  ok "copy without active selection leaves buffer and clipboard untouched" ||
  bad "copy without active selection leaves buffer and clipboard untouched" "$NOSEL_OUT|$(<"$CLIP_STORE")" "echo hi|4|0|sentinel"

# Copy and paste must never leak clipboard payload to stdout or stderr, and a
# failing clipboard read (e.g. empty Wayland clipboard) leaves BUFFER intact.
rm -f "$CLIP_STORE"
WAYLAND_DISPLAY=wayland-test \
  MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
  MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
  MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
  clip_eval "
  source ${(q)ROOT}/modules/word-motion.zsh
  BUFFER='SECRET_TOKEN_42'; MARK=0; CURSOR=15; REGION_ACTIVE=1
  mpz-copy-region
  mpz-paste-clipboard
" >"$CLIP_TMP/leak.out" 2>"$CLIP_TMP/leak.err"
[[ ! -s "$CLIP_TMP/leak.out" && ! -s "$CLIP_TMP/leak.err" ]] &&
  ok "copy and paste emit zero stdout and stderr" ||
  bad "copy and paste emit zero stdout and stderr" "$(<"$CLIP_TMP/leak.out")|$(<"$CLIP_TMP/leak.err")" "empty"

rm -f "$CLIP_STORE"
EMPTY_PASTE=$(
  WAYLAND_DISPLAY=wayland-test \
    MPZ_TEST_CLIP_STORE="$CLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='unchanged'; CURSOR=4; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${BUFFER}|\${CURSOR}\"
  " 2>"$CLIP_TMP/empty.err"
)
[[ "$EMPTY_PASTE" == 'unchanged|4' && ! -s "$CLIP_TMP/empty.err" ]] &&
  ok "failed clipboard read leaves buffer and cursor intact without stderr" ||
  bad "failed clipboard read leaves buffer and cursor intact without stderr" "$EMPTY_PASTE" "unchanged|4"

# Wayland session without wl-copy falls through cleanly to xclip when DISPLAY is set.
PROBE_WL_FALLTHROUGH=$(
  WAYLAND_DISPLAY=wayland-test \
    DISPLAY=:99 \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"\$?|\${_MPZ_CLIP_BACKEND}\"
  "
)
[[ "$PROBE_WL_FALLTHROUGH" == '0|xclip' ]] &&
  ok "probe falls through to xclip when WAYLAND_DISPLAY is set but wl-copy is absent" ||
  bad "probe falls through to xclip when WAYLAND_DISPLAY is set but wl-copy is absent" "$PROBE_WL_FALLTHROUGH" "0|xclip"

# xclip backend round-trip.
rm -f "$XCLIP_STORE"
XCLIP_RT=$(
  WAYLAND_DISPLAY='' \
    DISPLAY=:99 \
    MPZ_TEST_XCLIP_STORE="$XCLIP_STORE" \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='alpha beta'; MARK=0; CURSOR=5; REGION_ACTIVE=1
    mpz-copy-region
    BUFFER='->'; CURSOR=2; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${_MPZ_CLIP_BACKEND}|\${BUFFER}|\${CURSOR}\"
  "
)
[[ "$XCLIP_RT" == 'xclip|->alpha|7' ]] &&
  ok "xclip fallback round-trips copied selection into paste" ||
  bad "xclip fallback round-trips copied selection into paste" "$XCLIP_RT" 'xclip|->alpha|7'

# 3b. WSL2 clipboard backend: selected after xclip and before OSC 52 only when
# both copy and paste commands exist; default lookup is clip.exe plus
# powershell.exe (preferring it over pwsh.exe); explicit overrides replace the
# defaults; paste trims one trailing CRLF/CR/LF and preserves interior newlines.
rm -f "$WSL_STORE"
PROBE_WSL_DEFAULT=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=xterm-256color \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    print -r -- \"before=\${_MPZ_CLIP_BACKEND:-empty}\"
    _mpz_clip_probe
    print -r -- \"first=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}|\${_MPZ_CLIP_PASTE_BIN}\"
    PATH=/nonexistent
    _mpz_clip_probe
    print -r -- \"cached=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}|\${_MPZ_CLIP_PASTE_BIN}\"
  " 2>"$CLIP_TMP/wslprobe.err"
)
[[ "$PROBE_WSL_DEFAULT" == *'before=empty'* ]] &&
  ok "WSL clipboard backend is not probed at startup" ||
  bad "WSL clipboard backend is not probed at startup" "$PROBE_WSL_DEFAULT" "before=empty"
[[ "$PROBE_WSL_DEFAULT" == *"first=0|wsl|$CLIP_TMP/clip.exe|$CLIP_TMP/powershell.exe"* ]] &&
  ok "probe selects WSL when clip.exe and powershell.exe are available" ||
  bad "probe selects WSL when clip.exe and powershell.exe are available" "$PROBE_WSL_DEFAULT" "first=0|wsl|$CLIP_TMP/clip.exe|$CLIP_TMP/powershell.exe"
[[ "$PROBE_WSL_DEFAULT" == *"cached=0|wsl|$CLIP_TMP/clip.exe|$CLIP_TMP/powershell.exe"* ]] &&
  ok "probe caches WSL decision and prefers WSL over OSC 52" ||
  bad "probe caches WSL decision and prefers WSL over OSC 52" "$PROBE_WSL_DEFAULT" "cached=0|wsl|..."
[[ ! -s "$CLIP_TMP/wslprobe.err" ]] &&
  ok "WSL probe emits no stderr" ||
  bad "WSL probe emits no stderr" "$(<"$CLIP_TMP/wslprobe.err")" ""

PROBE_WSL_PWSH=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP/pwsh-only:/usr/bin:/bin" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}|\${_MPZ_CLIP_PASTE_BIN}\"
  "
)
[[ "$PROBE_WSL_PWSH" == "probe=0|wsl|$CLIP_TMP/pwsh-only/clip.exe|$CLIP_TMP/pwsh-only/pwsh.exe" ]] &&
  ok "probe falls back to pwsh.exe when powershell.exe is absent" ||
  bad "probe falls back to pwsh.exe when powershell.exe is absent" "$PROBE_WSL_PWSH" "probe=0|wsl|$CLIP_TMP/pwsh-only/clip.exe|$CLIP_TMP/pwsh-only/pwsh.exe"

PREC_WSL_VS_WL=$(
  WAYLAND_DISPLAY=wayland-test \
    DISPLAY=:99 \
    TERM=xterm-256color \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_CLIPBOARD_WL_COPY="$CLIP_TMP/wl-copy" \
    MPZ_CLIPBOARD_WL_PASTE="$CLIP_TMP/wl-paste" \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}\"
  "
)
[[ "$PREC_WSL_VS_WL" == "probe=0|wayland|$CLIP_TMP/wl-copy" ]] &&
  ok "Wayland takes precedence over WSL" ||
  bad "Wayland takes precedence over WSL" "$PREC_WSL_VS_WL" "probe=0|wayland|$CLIP_TMP/wl-copy"

PREC_WSL_VS_XCLIP=$(
  WAYLAND_DISPLAY='' \
    DISPLAY=:99 \
    TERM=xterm-256color \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_CLIPBOARD_WL_COPY=/nonexistent/wl-copy \
    MPZ_CLIPBOARD_WL_PASTE=/nonexistent/wl-paste \
    MPZ_CLIPBOARD_XCLIP="$CLIP_TMP/xclip" \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}\"
  "
)
[[ "$PREC_WSL_VS_XCLIP" == "probe=0|xclip|$CLIP_TMP/xclip" ]] &&
  ok "xclip takes precedence over WSL" ||
  bad "xclip takes precedence over WSL" "$PREC_WSL_VS_XCLIP" "probe=0|xclip|$CLIP_TMP/xclip"

PROBE_WSL_NOCOPY=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=xterm-256color \
    PATH="$CLIP_TMP/wsl-no-copy:/usr/bin:/bin" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
  "
)
[[ "$PROBE_WSL_NOCOPY" == 'probe=0|osc52' ]] &&
  ok "missing WSL copy command falls through to OSC 52" ||
  bad "missing WSL copy command falls through to OSC 52" "$PROBE_WSL_NOCOPY" "probe=0|osc52"

PROBE_WSL_NOPASTE=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=xterm-256color \
    PATH="$CLIP_TMP/wsl-no-paste:/usr/bin:/bin" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
  "
)
[[ "$PROBE_WSL_NOPASTE" == 'probe=0|osc52' ]] &&
  ok "missing WSL paste command falls through to OSC 52" ||
  bad "missing WSL paste command falls through to OSC 52" "$PROBE_WSL_NOPASTE" "probe=0|osc52"

PROBE_WSL_NONE=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP/wsl-no-copy:/usr/bin:/bin" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
  "
)
[[ "$PROBE_WSL_NONE" == 'probe=1|none' ]] &&
  ok "missing WSL command falls through to none when OSC 52 is unavailable" ||
  bad "missing WSL command falls through to none when OSC 52 is unavailable" "$PROBE_WSL_NONE" "probe=1|none"

PROBE_WSL_BAD_OVERRIDE=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=xterm-256color \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_CLIPBOARD_WSL_COPY=/nonexistent/clip.exe \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY="$OSC52_TTY" \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}\"
  "
)
[[ "$PROBE_WSL_BAD_OVERRIDE" == 'probe=0|osc52' ]] &&
  ok "non-executable WSL override disables WSL instead of falling back to defaults" ||
  bad "non-executable WSL override disables WSL instead of falling back to defaults" "$PROBE_WSL_BAD_OVERRIDE" "probe=0|osc52"

rm -f "$WSL_STORE"
WSL_OVERRIDE=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_TEST_WSL_STORE="$WSL_STORE" \
    MPZ_CLIPBOARD_WSL_COPY="$CLIP_TMP/wsl-custom/custom-clip" \
    MPZ_CLIPBOARD_WSL_PASTE="$CLIP_TMP/wsl-custom/custom-pwsh.exe" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    _mpz_clip_probe
    print -r -- \"probe=\$?|\${_MPZ_CLIP_BACKEND}|\${_MPZ_CLIP_COPY_BIN}|\${_MPZ_CLIP_PASTE_BIN}\"
    BUFFER='abc def'; MARK=0; CURSOR=3; REGION_ACTIVE=1
    mpz-copy-region
    BUFFER='<>'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"rt=\${BUFFER}|\${CURSOR}\"
  " 2>"$CLIP_TMP/wsloverride.err"
)
[[ "$WSL_OVERRIDE" == *"probe=0|wsl|$CLIP_TMP/wsl-custom/custom-clip|$CLIP_TMP/wsl-custom/custom-pwsh.exe"* ]] &&
  ok "MPZ_CLIPBOARD_WSL_COPY and MPZ_CLIPBOARD_WSL_PASTE override default lookup" ||
  bad "MPZ_CLIPBOARD_WSL_COPY and MPZ_CLIPBOARD_WSL_PASTE override default lookup" "$WSL_OVERRIDE" "probe=0|wsl|$CLIP_TMP/wsl-custom/custom-clip|$CLIP_TMP/wsl-custom/custom-pwsh.exe"
[[ "$WSL_OVERRIDE" == *'rt=<abc>|4'* && ! -s "$CLIP_TMP/wsloverride.err" ]] &&
  ok "WSL override commands round-trip copy/paste without stderr" ||
  bad "WSL override commands round-trip copy/paste without stderr" "$WSL_OVERRIDE|$(<"$CLIP_TMP/wsloverride.err")" "rt=<abc>|4|"

rm -f "$WSL_STORE"
WSL_RT=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_TEST_WSL_STORE="$WSL_STORE" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='echo foo/bar_baz --flag=1'
    MARK=0
    CURSOR=16
    REGION_ACTIVE=1
    mpz-copy-region
    print -r -- \"copy=\${BUFFER}|\${CURSOR}|\${MARK}|\${REGION_ACTIVE}\"
    BUFFER='ab cd'
    CURSOR=3
    REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"paste=\${BUFFER}|\${CURSOR}\"
  " 2>"$CLIP_TMP/wslrt.err"
)
WSL_WRITTEN=''
[[ -f "$WSL_STORE" ]] && WSL_WRITTEN=$(<"$WSL_STORE")
[[ "$WSL_WRITTEN" == 'echo foo/bar_baz' ]] &&
  ok "WSL copy writes exact selected region to clip.exe stdin" ||
  bad "WSL copy writes exact selected region to clip.exe stdin" "$WSL_WRITTEN" "echo foo/bar_baz"
[[ "$WSL_RT" == *'copy=echo foo/bar_baz --flag=1|16|0|1'* ]] &&
  ok "WSL copy preserves buffer, cursor, mark, and active selection" ||
  bad "WSL copy preserves buffer, cursor, mark, and active selection" "$WSL_RT" "copy=echo foo/bar_baz --flag=1|16|0|1"
[[ "$WSL_RT" == *'paste=ab echo foo/bar_bazcd|19'* ]] &&
  ok "WSL paste inserts clipboard text at cursor and advances cursor" ||
  bad "WSL paste inserts clipboard text at cursor and advances cursor" "$WSL_RT" "paste=ab echo foo/bar_bazcd|19"
[[ ! -s "$CLIP_TMP/wslrt.err" ]] &&
  ok "WSL copy/paste emits no stderr" ||
  bad "WSL copy/paste emits no stderr" "$(<"$CLIP_TMP/wslrt.err")" ""

rm -f "$WSL_STORE"
WSL_EMPTY=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_TEST_WSL_STORE="$WSL_STORE" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    BUFFER='unchanged'; CURSOR=4; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"\${BUFFER}|\${CURSOR}|\${_MPZ_CLIP_BACKEND}\"
  " 2>"$CLIP_TMP/wslempty.err"
)
[[ "$WSL_EMPTY" == 'unchanged|4|wsl' && ! -s "$CLIP_TMP/wslempty.err" ]] &&
  ok "failed WSL paste leaves buffer intact without stderr" ||
  bad "failed WSL paste leaves buffer intact without stderr" "$WSL_EMPTY|$(<"$CLIP_TMP/wslempty.err")" "unchanged|4|wsl|"

WSL_NEWLINES=$(
  WAYLAND_DISPLAY='' \
    DISPLAY='' \
    TERM=dumb \
    PATH="$CLIP_TMP:/usr/bin:/bin" \
    MPZ_TEST_WSL_STORE="$WSL_STORE" \
    MPZ_CLIPBOARD_XCLIP=/nonexistent/xclip \
    MPZ_CLIPBOARD_TTY=/nonexistent/tty \
    clip_eval "
    source ${(q)ROOT}/modules/word-motion.zsh
    print -rn -- \$'one\\r\\ntwo\\r\\n' > \"\$MPZ_TEST_WSL_STORE\"
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"crlf=\${CURSOR}|\${(qq)BUFFER}\"
    print -rn -- \$'one\\rtwo\\r' > \"\$MPZ_TEST_WSL_STORE\"
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"cr=\${CURSOR}|\${(qq)BUFFER}\"
    print -rn -- \$'one\\ntwo\\n' > \"\$MPZ_TEST_WSL_STORE\"
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"lf=\${CURSOR}|\${(qq)BUFFER}\"
    print -rn -- \$'line\\r\\n\\r\\n' > \"\$MPZ_TEST_WSL_STORE\"
    BUFFER='[]'; CURSOR=1; REGION_ACTIVE=0
    mpz-paste-clipboard
    print -r -- \"double=\${CURSOR}|\${(qq)BUFFER}\"
  " 2>"$CLIP_TMP/wslnl.err"
)
EXPECTED_WSL_CRLF=$'[one\r\ntwo]'
EXPECTED_WSL_CR=$'[one\rtwo]'
EXPECTED_WSL_LF=$'[one\ntwo]'
EXPECTED_WSL_DOUBLE=$'[line\r\n]'
[[ "$WSL_NEWLINES" == *"crlf=9|${(qq)EXPECTED_WSL_CRLF}"* ]] &&
  ok "WSL paste strips one trailing CRLF and keeps interior CRLF" ||
  bad "WSL paste strips one trailing CRLF and keeps interior CRLF" "$WSL_NEWLINES" "crlf=9|${(qq)EXPECTED_WSL_CRLF}"
[[ "$WSL_NEWLINES" == *"cr=8|${(qq)EXPECTED_WSL_CR}"* ]] &&
  ok "WSL paste strips one trailing CR and keeps interior CR" ||
  bad "WSL paste strips one trailing CR and keeps interior CR" "$WSL_NEWLINES" "cr=8|${(qq)EXPECTED_WSL_CR}"
[[ "$WSL_NEWLINES" == *"lf=8|${(qq)EXPECTED_WSL_LF}"* ]] &&
  ok "WSL paste strips one trailing LF and keeps interior LF" ||
  bad "WSL paste strips one trailing LF and keeps interior LF" "$WSL_NEWLINES" "lf=8|${(qq)EXPECTED_WSL_LF}"
[[ "$WSL_NEWLINES" == *"double=7|${(qq)EXPECTED_WSL_DOUBLE}"* ]] &&
  ok "WSL paste strips only one trailing CRLF when multiple exist" ||
  bad "WSL paste strips only one trailing CRLF when multiple exist" "$WSL_NEWLINES" "double=7|${(qq)EXPECTED_WSL_DOUBLE}"
[[ ! -s "$CLIP_TMP/wslnl.err" ]] &&
  ok "WSL newline-trimming paste emits no stderr" ||
  bad "WSL newline-trimming paste emits no stderr" "$(<"$CLIP_TMP/wslnl.err")" ""

# 4. Machine-local seams: MPZ_WORD_MOTION=0, MPZ_CLIPBOARD=0, and custom keys.
DISABLE_ALL=$(clip_eval "
  typeset -g MPZ_WORD_MOTION=0
  source ${(q)ROOT}/modules/word-motion.zsh
  print -r -- \"fn_word=\${+functions[mpz-backward-word]}\"
  print -r -- \"fn_copy=\${+functions[mpz-copy-region]}\"
  print -r -- \"fn_paste=\${+functions[mpz-paste-clipboard]}\"
  print -r -- \"bind_copy=\$(bindkey -M emacs '\eC')\"
")
[[ "$DISABLE_ALL" == *'fn_word=0'* && "$DISABLE_ALL" == *'fn_copy=0'* && "$DISABLE_ALL" == *'fn_paste=0'* && "$DISABLE_ALL" != *'mpz-copy-region'* ]] &&
  ok "MPZ_WORD_MOTION=0 disables word motion and clipboard" ||
  bad "MPZ_WORD_MOTION=0 disables word motion and clipboard" "$DISABLE_ALL" "all disabled"

DISABLE_CLIP=$(clip_eval "
  typeset -g MPZ_CLIPBOARD=0
  source ${(q)ROOT}/modules/word-motion.zsh
  print -r -- \"fn_word=\${+functions[mpz-backward-word]}\"
  print -r -- \"fn_copy=\${+functions[mpz-copy-region]}\"
  print -r -- \"fn_paste=\${+functions[mpz-paste-clipboard]}\"
  print -r -- \"bind_copy=\$(bindkey -M emacs '\eC')\"
")
[[ "$DISABLE_CLIP" == *'fn_word=1'* && "$DISABLE_CLIP" == *'fn_copy=0'* && "$DISABLE_CLIP" == *'fn_paste=0'* && "$DISABLE_CLIP" != *'mpz-copy-region'* ]] &&
  ok "MPZ_CLIPBOARD=0 disables clipboard while keeping word motion" ||
  bad "MPZ_CLIPBOARD=0 disables clipboard while keeping word motion" "$DISABLE_CLIP" "word=1 copy=0 paste=0"

CUSTOM_KEYS=$(clip_eval "
  typeset -ga MPZ_COPY_KEYS=('^[[99;6u')
  typeset -ga MPZ_PASTE_KEYS=('^[[118;6u')
  source ${(q)ROOT}/modules/word-motion.zsh
  for km in emacs viins vicmd main; do
    print -r -- \"\$km|copy=\$(bindkey -M \$km '^[[99;6u')\"
    print -r -- \"\$km|paste=\$(bindkey -M \$km '^[[118;6u')\"
    print -r -- \"\$km|default_copy=\$(bindkey -M \$km '\eC')\"
  done
")
[[ "$CUSTOM_KEYS" == *'emacs|copy="^[[99;6u" mpz-copy-region'* &&
  "$CUSTOM_KEYS" == *'viins|copy="^[[99;6u" mpz-copy-region'* &&
  "$CUSTOM_KEYS" == *'vicmd|copy="^[[99;6u" mpz-copy-region'* &&
  "$CUSTOM_KEYS" == *'main|copy="^[[99;6u" mpz-copy-region'* &&
  "$CUSTOM_KEYS" == *'emacs|paste="^[[118;6u" mpz-paste-clipboard'* &&
  "$CUSTOM_KEYS" == *'main|paste="^[[118;6u" mpz-paste-clipboard'* &&
  "$CUSTOM_KEYS" != *'default_copy="^[C" mpz-copy-region'* ]] &&
  ok "MPZ_COPY_KEYS and MPZ_PASTE_KEYS override default bindings across all keymaps" ||
  bad "MPZ_COPY_KEYS and MPZ_PASTE_KEYS override default bindings across all keymaps" "$CUSTOM_KEYS" "custom bindings only"

print -r -- "word-motion: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
