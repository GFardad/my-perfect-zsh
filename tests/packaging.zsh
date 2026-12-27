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

# Version tooling and AUR metadata generation, exercised in an isolated tree.
version_tree="$tmp/version-tree"
mkdir -p -- "$version_tree"
cp -R "$ROOT/packaging" "$version_tree/packaging"
cp "$ROOT/LICENSE" "$version_tree/LICENSE"
# Establish a fixed baseline so the test is independent of the release that
# the workflow just bumped: launcher, PKGBUILD, and .SRCINFO agree on 0.1.4.
sed -i 's/^VERSION=.*/VERSION=0.1.4/' "$version_tree/packaging/my-perfect-zsh"
"$version_tree/packaging/aur-prepare" >/dev/null 2>&1
git -C "$version_tree" -c init.defaultBranch=main init -q
git -C "$version_tree" -c user.name=test -c user.email=test@example.invalid add -A
git -C "$version_tree" -c user.name=test -c user.email=test@example.invalid \
  commit -q -m 'packaging test tree'
git -C "$version_tree" tag v0.1.4
git -C "$version_tree" tag v0.9.0-rc1

version_tool="$version_tree/packaging/version"
prepare="$version_tree/packaging/aur-prepare"
aur_dir="$version_tree/packaging/aur"

assert_eq '0.1.4' "$("$version_tool" get)" 'version get reads the launcher version'
assert_eq '0.1.5' "$("$version_tool" next)" 'version next skips prerelease tags'
assert_eq 'v0.1.4' "$("$version_tool" head-tag)" 'version head-tag prints the tagged release'

sed -i 's/^pkgrel=.*/pkgrel=7/' "$aur_dir/PKGBUILD"
assert_eq '0.1.5' "$(cd "$tmp" && "$version_tool" bump)" 'version bump prints the next version'
assert_eq '0.1.5' "$("$version_tool" get)" 'version bump rewrites the launcher'
assert_eq '0.1.5' \
  "$(sed -n 's/^pkgver=//p' "$aur_dir/PKGBUILD" | head -n 1)" \
  'version bump updates the PKGBUILD version'
assert_eq '0.1.5' \
  "$(sed -n 's/^\tpkgver = //p' "$aur_dir/.SRCINFO" | head -n 1)" \
  'version bump updates the .SRCINFO version'
assert_eq '1' \
  "$(sed -n 's/^pkgrel=//p' "$aur_dir/PKGBUILD" | head -n 1)" \
  'version bump resets pkgrel in PKGBUILD'
assert_eq '1' \
  "$(sed -n 's/^\tpkgrel = //p' "$aur_dir/.SRCINFO" | head -n 1)" \
  'version bump resets pkgrel in .SRCINFO'
assert_eq '0.1.6' "$("$version_tool" next)" 'version next stays ahead of the launcher'
if "$version_tool" head-tag >/dev/null 2>&1; then
  fail 'version head-tag rejects a launcher ahead of the tag'
else
  pass 'version head-tag rejects a launcher ahead of the tag'
fi
if "$version_tool" check >/dev/null 2>&1; then
  pass 'version check accepts a consistent tree'
else
  fail 'version check accepts a consistent tree'
fi

# A tagless tree must advance the launcher, not restart from 0.0.0.
tagless_tree="$tmp/tagless-tree"
mkdir -p -- "$tagless_tree"
cp -R "$ROOT/packaging" "$tagless_tree/packaging"
cp "$ROOT/LICENSE" "$tagless_tree/LICENSE"
sed -i 's/^VERSION=.*/VERSION=0.1.4/' "$tagless_tree/packaging/my-perfect-zsh"
"$tagless_tree/packaging/aur-prepare" >/dev/null 2>&1
git -C "$tagless_tree" -c init.defaultBranch=main init -q
git -C "$tagless_tree" -c user.name=test -c user.email=test@example.invalid add -A
git -C "$tagless_tree" -c user.name=test -c user.email=test@example.invalid \
  commit -q -m 'tagless packaging tree'
tagless_tool="$tagless_tree/packaging/version"
assert_eq '0.1.5' "$("$tagless_tool" next)" 'version next uses the launcher with no tag'
assert_eq '0.1.5' "$("$tagless_tool" bump)" 'version bump advances a tagless launcher'
assert_eq '0.1.5' "$("$tagless_tool" get)" 'version bump rewrites the tagless launcher'
if "$tagless_tool" head-tag >/dev/null 2>&1; then
  fail 'version head-tag rejects an untagged HEAD'
else
  pass 'version head-tag rejects an untagged HEAD'
fi

# Negative checks: each inconsistency must fail closed.
printf '\n' >>"$aur_dir/my-perfect-zsh"
if "$version_tool" check >/dev/null 2>&1; then
  fail 'version check rejects a divergent AUR copy'
else
  pass 'version check rejects a divergent AUR copy'
fi
"$prepare" >/dev/null 2>&1

sed -i 's/^pkgver=.*/pkgver=0.0.0/' "$aur_dir/PKGBUILD"
if "$version_tool" check >/dev/null 2>&1; then
  fail 'version check rejects a stale PKGBUILD pkgver'
else
  pass 'version check rejects a stale PKGBUILD pkgver'
fi
"$prepare" >/dev/null 2>&1

zero=$(printf '%064d' 0)
sed -i "s/^sha256sums=.*/sha256sums=('$zero' '$zero')/" "$aur_dir/PKGBUILD"
if "$version_tool" check >/dev/null 2>&1; then
  fail 'version check rejects stale sha256sums'
else
  pass 'version check rejects stale sha256sums'
fi
"$prepare" >/dev/null 2>&1

rm -f "$aur_dir/LICENSE"
if "$version_tool" check >/dev/null 2>&1; then
  fail 'version check rejects a missing AUR copy'
else
  pass 'version check rejects a missing AUR copy'
fi
"$prepare" >/dev/null 2>&1

# The metadata itself must stay exact: ordered checksums and full field set.
launcher_sum=$(sha256sum "$aur_dir/my-perfect-zsh" | cut -d' ' -f1)
license_sum=$(sha256sum "$aur_dir/LICENSE" | cut -d' ' -f1)
assert_eq "sha256sums=('$launcher_sum' '$license_sum')" \
  "$(sed -n '/^sha256sums=/p' "$aur_dir/PKGBUILD" | head -n 1)" \
  'PKGBUILD lists the exact ordered sha256sums'
assert_eq "$launcher_sum"$'\n'"$license_sum" \
  "$(sed -n 's/^\tsha256sums = //p' "$aur_dir/.SRCINFO")" \
  '.SRCINFO lists the exact ordered sha256sums'

expected_srcinfo=$(printf '%s\n' \
  'pkgbase = my-perfect-zsh' \
  $'\tpkgdesc = Fast, private, reversible Zsh configuration installer' \
  $'\tpkgver = 0.1.5' \
  $'\tpkgrel = 1' \
  $'\turl = https://gfardad.github.io/my-perfect-zsh/' \
  $'\tarch = any' \
  $'\tlicense = MIT' \
  $'\tdepends = bash' \
  $'\tdepends = git' \
  $'\tdepends = zsh' \
  $'\toptdepends = atuin: fuzzy shell history' \
  $'\toptdepends = zoxide: smarter directory navigation' \
  $'\toptdepends = fzf: fuzzy finder' \
  $'\tsource = my-perfect-zsh' \
  $'\tsource = LICENSE' \
  $'\tsha256sums = '"$launcher_sum" \
  $'\tsha256sums = '"$license_sum" \
  '' \
  'pkgname = my-perfect-zsh')
assert_eq "$expected_srcinfo" "$(cat "$aur_dir/.SRCINFO")" \
  '.SRCINFO carries the full field set in order'

files_before=$(sha256sum "$aur_dir/PKGBUILD" "$aur_dir/.SRCINFO" \
  "$aur_dir/LICENSE" "$aur_dir/my-perfect-zsh")
"$prepare" --render >"$tmp/rendered.SRCINFO"
files_after=$(sha256sum "$aur_dir/PKGBUILD" "$aur_dir/.SRCINFO" \
  "$aur_dir/LICENSE" "$aur_dir/my-perfect-zsh")
assert_eq "$files_before" "$files_after" 'aur-prepare --render writes nothing'
if cmp -s "$tmp/rendered.SRCINFO" "$aur_dir/.SRCINFO"; then
  pass 'aur-prepare --render matches .SRCINFO'
else
  fail 'aur-prepare --render matches .SRCINFO'
fi

# The AUR metadata must refresh without makepkg, from any working directory.
sed -i 's/^VERSION=.*/VERSION=0.1.6/' "$version_tree/packaging/my-perfect-zsh"
printf 'local test license\n' >>"$version_tree/LICENSE"
mkdir -p -- "$tmp/no-makepkg"
cat >"$tmp/no-makepkg/makepkg" <<'EOF'
#!/bin/sh
printf 'aur-prepare must not call makepkg\n' >&2
exit 1
EOF
chmod +x "$tmp/no-makepkg/makepkg"
if (cd "$tmp" && PATH="$tmp/no-makepkg:/usr/bin:/bin" "$prepare" >/dev/null); then
  pass 'aur-prepare runs without makepkg'
else
  fail 'aur-prepare runs without makepkg'
fi
assert_eq '0.1.6' \
  "$(sed -n 's/^pkgver=//p' "$aur_dir/PKGBUILD" | head -n 1)" \
  'aur-prepare refreshes the PKGBUILD version'
assert_eq '0.1.6' \
  "$(sed -n 's/^\tpkgver = //p' "$aur_dir/.SRCINFO" | head -n 1)" \
  'aur-prepare refreshes the .SRCINFO version'
launcher_sum=$(sha256sum "$aur_dir/my-perfect-zsh" | cut -d' ' -f1)
license_sum=$(sha256sum "$aur_dir/LICENSE" | cut -d' ' -f1)
assert_eq "sha256sums=('$launcher_sum' '$license_sum')" \
  "$(sed -n '/^sha256sums=/p' "$aur_dir/PKGBUILD" | head -n 1)" \
  'aur-prepare updates the PKGBUILD checksums'
assert_eq "$launcher_sum"$'\n'"$license_sum" \
  "$(sed -n 's/^\tsha256sums = //p' "$aur_dir/.SRCINFO")" \
  'aur-prepare updates the .SRCINFO checksums'
if "$version_tool" check >/dev/null 2>&1; then
  pass 'version check accepts refreshed AUR metadata'
else
  fail 'version check accepts refreshed AUR metadata'
fi

# AUR publisher contract: local bare remote, idempotent re-run, downgrade guard.
publisher="$ROOT/packaging/aur-publish"
if ! grep -q 'AUR_REMOTE' "$publisher"; then
  fail 'aur-publish supports AUR_REMOTE'
else
  aur_remote="$tmp/aur-remote.git"
  git init -q --bare "$aur_remote"
  git -C "$aur_remote" symbolic-ref HEAD refs/heads/master
  if (
    unset AUR_SSH_KEY
    AUR_REMOTE="$aur_remote" "$publisher" >/dev/null 2>&1
  ); then
    pass 'aur-publish publishes to AUR_REMOTE'
  else
    fail 'aur-publish publishes to AUR_REMOTE'
  fi
  for file in PKGBUILD .SRCINFO my-perfect-zsh LICENSE; do
    if git -C "$aur_remote" cat-file -e "master:$file" 2>/dev/null; then
      pass "aur-publish publishes $file"
    else
      fail "aur-publish publishes $file"
    fi
  done
  first_commit=$(git -C "$aur_remote" rev-parse master 2>/dev/null)
  (
    unset AUR_SSH_KEY
    AUR_REMOTE="$aur_remote" "$publisher" >/dev/null 2>&1
  )
  rerun_rc=$?
  assert_eq '0' "$rerun_rc" 'aur-publish re-runs cleanly'
  second_commit=$(git -C "$aur_remote" rev-parse master 2>/dev/null)
  assert_eq "$first_commit" "$second_commit" 'aur-publish is a no-op when current'

  seed="$tmp/aur-seed"
  git clone -q "$aur_remote" "$seed"
  sed -i 's/^pkgver=.*/pkgver=9.9.9/' "$seed/PKGBUILD"
  sed -i 's/^\tpkgver = .*/\tpkgver = 9.9.9/' "$seed/.SRCINFO"
  git -C "$seed" -c user.name=test -c user.email=test@example.invalid \
    commit -q -am 'Seed a newer version'
  git -C "$seed" push -q origin master

  (
    unset AUR_SSH_KEY
    AUR_REMOTE="$aur_remote" "$publisher" >/dev/null 2>&1
  )
  refused_rc=$?
  if ((refused_rc != 0)); then
    pass 'aur-publish refuses a downgrade'
  else
    fail 'aur-publish refuses a downgrade'
  fi
  (
    unset AUR_SSH_KEY
    AUR_REMOTE="$aur_remote" AUR_ALLOW_DOWNGRADE=1 \
      "$publisher" >/dev/null 2>&1
  )
  allowed_rc=$?
  assert_eq '0' "$allowed_rc" 'aur-publish publishes a downgrade when allowed'
  assert_eq "$version" \
    "$(git -C "$aur_remote" show master:PKGBUILD | sed -n 's/^pkgver=//p')" \
    'aur-publish applies the allowed downgrade'
fi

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

  umask_deb=$(
    umask 077
    "$ROOT/packaging/debian/build" --output "$tmp/deb-umask"
  ) || umask_deb=''
  if [[ -n "$umask_deb" && -f "$umask_deb" ]]; then
    pass 'Debian package builds under umask 077'
    root_entry=$(dpkg-deb -c "$umask_deb" | head -n 1)
    if [[ "$root_entry" == drwxr-xr-x* ]]; then
      pass 'restrictive-umask package root is 0755'
    else
      fail "restrictive-umask package root is 0755 (got '${root_entry%% *}')"
    fi
  else
    fail 'Debian package builds under umask 077'
  fi
else
  pass 'Debian package skipped (dpkg-deb is unavailable)'
fi

# Exercise the bootstrap path against a local tag, without touching the network.
tag=$(git -C "$ROOT" tag --list 'v*' --sort=v:refname 2>/dev/null | tail -n 1)
if [[ -n "$tag" ]] && git -C "$ROOT" rev-parse --git-dir >/dev/null 2>&1; then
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

# A failed clone must fail closed and leave no partial destination behind.
failed_destination="$tmp/failed-clone/my-perfect-zsh"
if MY_PERFECT_ZSH_DIR="$failed_destination" \
  MY_PERFECT_ZSH_URL="file://$tmp/missing-source" \
  MY_PERFECT_ZSH_VERSION="$version" \
  "$launcher" install --help >/dev/null 2>&1; then
  fail 'launcher fails when the clone source is missing'
else
  pass 'launcher fails when the clone source is missing'
fi
if [[ -e "$failed_destination" || -L "$failed_destination" ]]; then
  fail 'failed clone leaves no destination'
else
  pass 'failed clone leaves no destination'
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

# Release signing: isolated GNUPGHOME, detached signatures, tamper detection.
if command -v gpg >/dev/null 2>&1; then
  sign_home="$tmp/sign-gnupg"
  mkdir -p -- "$sign_home"
  chmod 700 "$sign_home"
  if GNUPGHOME="$sign_home" gpg --batch --passphrase '' \
    --quick-gen-key 'MPZ Test <test@example.invalid>' ed25519 sign 0 \
    >/dev/null 2>&1; then
    sign_dir="$tmp/sign-files"
    mkdir -p -- "$sign_dir"
    printf 'artifact one\n' >"$sign_dir/one.tar.gz"
    printf 'artifact two\n' >"$sign_dir/two.deb"
    if (
      unset GPG_PRIVATE_KEY GPG_KEY_ID
      GNUPGHOME="$sign_home" "$ROOT/packaging/sign" \
        "$sign_dir/one.tar.gz" "$sign_dir/two.deb" >/dev/null 2>&1
    ); then
      pass 'sign creates detached signatures'
    else
      fail 'sign creates detached signatures'
    fi
    assert_file "$sign_dir/one.tar.gz.asc" 'sign writes the first .asc file'
    assert_file "$sign_dir/two.deb.asc" 'sign writes the second .asc file'
    if GNUPGHOME="$sign_home" gpg --batch --verify \
      "$sign_dir/one.tar.gz.asc" "$sign_dir/one.tar.gz" >/dev/null 2>&1 &&
      GNUPGHOME="$sign_home" gpg --batch --verify \
        "$sign_dir/two.deb.asc" "$sign_dir/two.deb" >/dev/null 2>&1; then
      pass 'sign signatures verify against their artifacts'
    else
      fail 'sign signatures verify against their artifacts'
    fi
    cp -- "$sign_dir/one.tar.gz" "$sign_dir/tampered.tar.gz"
    printf 'tampered\n' >>"$sign_dir/tampered.tar.gz"
    if GNUPGHOME="$sign_home" gpg --batch --verify \
      "$sign_dir/one.tar.gz.asc" "$sign_dir/tampered.tar.gz" >/dev/null 2>&1; then
      fail 'sign signature rejects a tampered artifact'
    else
      pass 'sign signature rejects a tampered artifact'
    fi
  else
    fail 'sign test key generation'
  fi
else
  pass 'signing skipped (gpg is unavailable)'
fi

# Mirror publication: atomic push of HEAD and the release tag to a bare remote.
if command -v git >/dev/null 2>&1; then
  mirror_dir="$tmp/mirror"
  mirror_seed="$mirror_dir/seed"
  mirror_remote="$mirror_dir/remote.git"
  mkdir -p -- "$mirror_dir"
  git init -q --bare "$mirror_remote"
  git -c init.defaultBranch=main init -q "$mirror_seed"
  printf 'release payload\n' >"$mirror_seed/README"
  git -C "$mirror_seed" -c user.name=test -c user.email=test@example.invalid add -A
  git -C "$mirror_seed" -c user.name=test -c user.email=test@example.invalid \
    commit -q -m 'seed release'
  git -C "$mirror_seed" -c user.name=test -c user.email=test@example.invalid \
    tag -a v0.1.7 -m 'Release v0.1.7'
  if (
    cd "$mirror_seed" && unset MIRROR_SSH_KEY MIRROR_SSH_KNOWN_HOSTS MIRROR_BRANCH
    MIRROR_REMOTE="$mirror_remote" MIRROR_TAG=v0.1.7 \
      "$ROOT/packaging/mirror-push" >/dev/null 2>&1
  ); then
    pass 'mirror-push publishes the release'
  else
    fail 'mirror-push publishes the release'
  fi
  assert_eq "$(git -C "$mirror_seed" rev-parse HEAD)" \
    "$(git -C "$mirror_remote" rev-parse refs/heads/main 2>/dev/null)" \
    'mirror-push publishes main from HEAD'
  assert_eq "$(git -C "$mirror_seed" rev-parse 'v0.1.7^{commit}')" \
    "$(git -C "$mirror_remote" rev-parse 'refs/tags/v0.1.7^{commit}' 2>/dev/null)" \
    'mirror-push publishes the release tag'
  missing_remote_output=$(cd "$mirror_seed" && unset MIRROR_REMOTE &&
    "$ROOT/packaging/mirror-push" 2>&1)
  missing_remote_rc=$?
  if ((missing_remote_rc != 0)); then
    pass 'mirror-push requires MIRROR_REMOTE'
  else
    fail 'mirror-push requires MIRROR_REMOTE'
  fi
  assert_contains "$missing_remote_output" 'MIRROR_REMOTE' \
    'mirror-push names MIRROR_REMOTE in the error'
  missing_host_output=$(cd "$mirror_seed" &&
    unset MIRROR_SSH_KEY MIRROR_SSH_KNOWN_HOSTS &&
    MIRROR_REMOTE='git@example.invalid:repo' "$ROOT/packaging/mirror-push" 2>&1)
  missing_host_rc=$?
  if ((missing_host_rc != 0)); then
    pass 'mirror-push rejects an SSH remote without a pinned host key'
  else
    fail 'mirror-push rejects an SSH remote without a pinned host key'
  fi
  assert_contains "$missing_host_output" 'MIRROR_SSH_KNOWN_HOSTS' \
    'mirror-push names MIRROR_SSH_KNOWN_HOSTS in the error'
else
  pass 'mirror-push skipped (git is unavailable)'
fi

print -r -- "packaging: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
