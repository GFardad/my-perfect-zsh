#!/usr/bin/env bash
# Install the exact external tool versions pinned in deps.lock for CI.
#
# Linux x86_64 only, matching the Ubuntu runners. Each release archive is
# verified by SHA-256 before its binary is installed, and the installed binary
# must report the pinned version. Pass a destination directory as $1; it
# defaults to ~/.local/bin and is appended to $GITHUB_PATH when set.

set -euo pipefail

DEST="${1:-${HOME}/.local/bin}"
ROOT=$(CDPATH='' cd -- "$(dirname -- "$0")/../.." && pwd -P)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/mpz-ci-tools.XXXXXX")
trap 'rm -rf -- "$TMP"' EXIT

ATUIN_VERSION='18.24.8'
ATUIN_SHA256='7433290f39b6c4fc9ec44f4fb0ebfbc5a574a81d4234b9a7d39741f24794edbd'
ATUIN_URL="https://github.com/atuinsh/atuin/releases/download/v${ATUIN_VERSION}/atuin-x86_64-unknown-linux-gnu.tar.gz"

ZOXIDE_VERSION='0.10.0'
ZOXIDE_SHA256='2d93385b99f3e82cf2701609a1bffcad863fbeb75aa3fe7eb6be4d29be68b1ae'
ZOXIDE_URL="https://github.com/ajeetdsouza/zoxide/releases/download/v${ZOXIDE_VERSION}/zoxide-${ZOXIDE_VERSION}-x86_64-unknown-linux-musl.tar.gz"

FZF_VERSION='0.75.0'
FZF_SHA256='0d6640f83582d991cf429754baad64b07e3a4e439a6019670f4b91da1314141c'
FZF_URL="https://github.com/junegunn/fzf/releases/download/v${FZF_VERSION}/fzf-${FZF_VERSION}-linux_amd64.tar.gz"

fetch() {
  local url="$1" name="$2" sha256="$3"

  curl -fsSL --retry 3 --retry-delay 2 -o "$TMP/$name" "$url"
  printf '%s  %s\n' "$sha256" "$TMP/$name" | sha256sum -c - >/dev/null
}

check_lock() {
  local name="$1" expected="$2" actual

  actual=$(awk -v name="$name" '$1 == "tool" && $2 == name { print $3 }' "$ROOT/deps.lock")
  if [[ "$actual" != "$expected" ]]; then
    printf 'install-pinned-tools: deps.lock pins %s %s, this script installs %s\n' \
      "$name" "$actual" "$expected" >&2
    exit 1
  fi
}

check_lock 'atuin' "$ATUIN_VERSION"
check_lock 'zoxide' "$ZOXIDE_VERSION"
check_lock 'fzf' "$FZF_VERSION"

mkdir -p "$DEST"

fetch "$ATUIN_URL" 'atuin.tar.gz' "$ATUIN_SHA256"
tar -xzf "$TMP/atuin.tar.gz" -C "$TMP"
install -m 0755 "$TMP/atuin-x86_64-unknown-linux-gnu/atuin" "$DEST/atuin"

fetch "$ZOXIDE_URL" 'zoxide.tar.gz' "$ZOXIDE_SHA256"
tar -xzf "$TMP/zoxide.tar.gz" -C "$TMP"
install -m 0755 "$TMP/zoxide" "$DEST/zoxide"

fetch "$FZF_URL" 'fzf.tar.gz' "$FZF_SHA256"
tar -xzf "$TMP/fzf.tar.gz" -C "$TMP"
install -m 0755 "$TMP/fzf" "$DEST/fzf"

check_version() {
  local name="$1" expected="$2" field="$3" actual

  actual=$("$DEST/$name" --version 2>/dev/null | head -n 1 | awk -v field="$field" '{print $field}')
  if [[ "$actual" != "$expected" ]]; then
    printf 'install-pinned-tools: %s is %s, expected %s\n' "$name" "$actual" "$expected" >&2
    exit 1
  fi
}

check_version 'atuin' "$ATUIN_VERSION" 2
check_version 'zoxide' "$ZOXIDE_VERSION" 2
check_version 'fzf' "$FZF_VERSION" 1

if [[ -n "${GITHUB_PATH:-}" ]]; then
  printf '%s\n' "$DEST" >> "$GITHUB_PATH"
fi
printf 'install-pinned-tools: installed atuin %s, zoxide %s, fzf %s in %s\n' \
  "$ATUIN_VERSION" "$ZOXIDE_VERSION" "$FZF_VERSION" "$DEST"
