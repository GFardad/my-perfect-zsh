#!/usr/bin/env zsh
# Distribution package checks: launcher, AUR tree, .deb contents, bootstrap.

set -u

ROOT=${0:A:h:h}
typeset -g PASSED=0
typeset -g FAILED=0

pass() {
  ((PASSED++))
  print -r -- "ok - $1"
}

fail() {
  ((FAILED++))
  print -u2 -- "not ok - $1"
}

assert_eq() {
  local expected="$1"
  local actual="$2"
  local message="$3"
  if [[ "$expected" == "$actual" ]]; then
    pass "$message"
  else
    fail "$message (expected '$expected', got '$actual')"
  fi
}

assert_file() {
  local path="$1"
  local message="$2"
  if [[ -f "$path" ]]; then
    pass "$message"
  else
    fail "$message"
  fi
}

assert_contains() {
  local haystack="$1"
  local needle="$2"
  local message="$3"
  if [[ "$haystack" == *"$needle"* ]]; then
    pass "$message"
  else
    fail "$message (missing '$needle')"
  fi
}

launcher="$ROOT/packaging/my-perfect-zsh"
version=$(sed -n 's/^VERSION=//p' "$launcher" | head -n 1)

assert_file "$launcher" 'packaging launcher exists'
assert_eq "$version" "$("$launcher" --version)" 'launcher prints its version'
assert_contains "$("$launcher" --help 2>&1)" 'Usage: my-perfect-zsh' \
  'launcher prints usage'

# The AUR tree must carry byte-identical copies of the launcher and license.
if cmp -s "$launcher" "$ROOT/packaging/aur/my-perfect-zsh"; then
  pass 'AUR launcher matches the canonical copy'
else
  fail 'AUR launcher matches the canonical copy'
fi
if cmp -s "$ROOT/LICENSE" "$ROOT/packaging/aur/LICENSE"; then
  pass 'AUR license matches the canonical copy'
else
  fail 'AUR license matches the canonical copy'
fi
aur_version=$(sed -n 's/^pkgver=//p' "$ROOT/packaging/aur/PKGBUILD" | head -n 1)
assert_eq "$version" "$aur_version" 'AUR PKGBUILD uses the packaged version'
srcinfo_version=$(sed -n 's/^\tpkgver = //p' "$ROOT/packaging/aur/.SRCINFO" | head -n 1)
assert_eq "$version" "$srcinfo_version" 'AUR .SRCINFO uses the packaged version'

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mpz-packaging.XXXXXX") || exit 1
trap 'rm -rf -- "$tmp"' EXIT

if command -v dpkg-deb >/dev/null 2>&1; then
  deb=$("$ROOT/packaging/debian/build" --output "$tmp/deb") || deb=''
  if [[ -n "$deb" && -f "$deb" ]]; then
    pass 'Debian package builds'
    dpkg-deb -x "$deb" "$tmp/root"
    assert_file "$tmp/root/usr/bin/my-perfect-zsh" 'Debian package ships the launcher'
    assert_eq "$version" "$("$tmp/root/usr/bin/my-perfect-zsh" --version)" \
      'packaged launcher prints the packaged version'
  else
    fail 'Debian package builds'
  fi
else
  pass 'Debian package skipped (dpkg-deb is unavailable)'
fi

# Exercise the bootstrap path against a local tag, without touching the network.
tag=$(git -C "$ROOT" tag --list 'v*' --sort=v:refname 2>/dev/null | tail -n 1)
if [[ -n "$tag" && -d "$ROOT/.git" ]]; then
  destination="$tmp/bootstrap/my-perfect-zsh"
  if MY_PERFECT_ZSH_DIR="$destination" \
    MY_PERFECT_ZSH_URL="file://$ROOT" \
    MY_PERFECT_ZSH_VERSION="${tag#v}" \
    MPZ_XDG_HOME="$tmp/xdg" \
    "$launcher" install --help >/dev/null 2>&1; then
    pass 'launcher clones the tagged release'
    assert_file "$destination/scripts/installer" 'bootstrap checkout contains the installer'
    expected=$(git -C "$ROOT" rev-parse "$tag^{commit}")
    actual=$(git -C "$destination" rev-parse HEAD 2>/dev/null)
    assert_eq "$expected" "$actual" 'bootstrap checkout is the tagged commit'
  else
    fail 'launcher clones the tagged release'
  fi
else
  pass 'bootstrap clone skipped (no release tag available)'
fi

# Upgrade path: a clean checkout follows the packaged tag, a dirty one stays.
upgrade_source="$tmp/upgrade-source"
git -c init.defaultBranch=main init -q "$upgrade_source"
mkdir -p "$upgrade_source/scripts"
cat >"$upgrade_source/scripts/installer" <<'EOF'
#!/bin/sh
printf 'Usage: installer\n'
EOF
chmod +x "$upgrade_source/scripts/installer"
printf 'one\n' >"$upgrade_source/README"
git -C "$upgrade_source" -c user.name=test -c user.email=test@example.invalid add -A
git -C "$upgrade_source" -c user.name=test -c user.email=test@example.invalid \
  commit -q -m one
git -C "$upgrade_source" tag v0.1.0
printf 'two\n' >"$upgrade_source/README"
git -C "$upgrade_source" -c user.name=test -c user.email=test@example.invalid \
  commit -q -am two
git -C "$upgrade_source" tag v0.1.1

upgrade_destination="$tmp/upgrade-dest"
MY_PERFECT_ZSH_DIR="$upgrade_destination" \
  MY_PERFECT_ZSH_URL="file://$upgrade_source" \
  MY_PERFECT_ZSH_VERSION=0.1.0 \
  "$launcher" install --help >/dev/null 2>&1
old_commit=$(git -C "$upgrade_source" rev-parse 'v0.1.0^{commit}')
assert_eq "$old_commit" "$(git -C "$upgrade_destination" rev-parse HEAD)" \
  'bootstrap starts at the requested tag'

MY_PERFECT_ZSH_DIR="$upgrade_destination" \
  MY_PERFECT_ZSH_URL="file://$upgrade_source" \
  MY_PERFECT_ZSH_VERSION=0.1.1 \
  "$launcher" install --help >/dev/null 2>&1
new_commit=$(git -C "$upgrade_source" rev-parse 'v0.1.1^{commit}')
assert_eq "$new_commit" "$(git -C "$upgrade_destination" rev-parse HEAD)" \
  'launcher upgrades a clean checkout'

printf 'local edit\n' >>"$upgrade_destination/README"
dirty_output=$(MY_PERFECT_ZSH_DIR="$upgrade_destination" \
  MY_PERFECT_ZSH_URL="file://$upgrade_source" \
  MY_PERFECT_ZSH_VERSION=0.1.0 \
  "$launcher" install --help 2>&1)
assert_contains "$dirty_output" 'local changes' \
  'dirty checkout is not switched'
assert_eq "$new_commit" "$(git -C "$upgrade_destination" rev-parse HEAD)" \
  'dirty checkout keeps its commit'

passthrough=$(MY_PERFECT_ZSH_DIR="$upgrade_destination" \
  MY_PERFECT_ZSH_URL="file://$upgrade_source" \
  MY_PERFECT_ZSH_VERSION=0.1.1 \
  "$launcher" --dry-run 2>&1)
passthrough_rc=$?
assert_eq '0' "$passthrough_rc" 'leading installer option passes through'
assert_contains "$passthrough" 'Usage: installer' \
  'installer receives options without an install word'

print -r -- "packaging: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
