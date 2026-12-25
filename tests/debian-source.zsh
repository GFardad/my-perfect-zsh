#!/usr/bin/env zsh
# Debian source package checks: native PPA build, extraction, and upload gate.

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
  local file="$1"
  local message="$2"
  if [[ -f "$file" ]]; then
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

assert_mode() {
  local file="$1"
  local expected="$2"
  local message="$3"
  local actual
  actual=$(stat -c '%a' -- "$file" 2>/dev/null)
  assert_eq "$expected" "$actual" "$message"
}

if ! command -v dpkg-source >/dev/null 2>&1 ||
  ! command -v dpkg-genchanges >/dev/null 2>&1; then
  pass 'Debian source package skipped (dpkg-source, dpkg-genchanges, or -S support is unavailable)'
  print -r -- "debian-source: ${PASSED} passed, ${FAILED} failed"
  exit 0
fi

builder="$ROOT/packaging/debian/ppa"
assert_file "$builder" 'PPA source builder exists'
version=$("$ROOT/packaging/version" get)
[[ -n "$version" ]] || fail 'packaging/version prints a version'

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mpz-debian-source.XXXXXX") || exit 1
trap 'rm -rf -- "$tmp"' EXIT

# The build must not depend on, or touch, the invoking user's keyring.
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 -- "$GNUPGHOME"
unset GPG_PRIVATE_KEY GPG_KEY_ID LAUNCHPAD_PPA

out="$tmp/ppa"
if PPA_OUTPUT="$out" "$builder" >"$tmp/build.log" 2>&1; then
  pass 'PPA source package builds'
else
  fail 'PPA source package builds'
  sed -n '1,20p' "$tmp/build.log" >&2
fi

dsc="$out/my-perfect-zsh_${version}.dsc"
tarball="$out/my-perfect-zsh_${version}.tar.xz"
changes="$out/my-perfect-zsh_${version}_source.changes"
assert_file "$dsc" '.dsc is written'
assert_file "$tarball" '.tar.xz is written'
assert_file "$changes" '.changes is written'
assert_contains "$(<"$dsc")" 'Format: 3.0 (native)' '.dsc uses the native format'
assert_contains "$(<"$changes")" 'Architecture: source' '.changes is source-only'
assert_contains "$(<"$changes")" 'Distribution: noble' 'PPA upload targets an Ubuntu series'

extract="$tmp/extract"
if [[ -f "$dsc" ]] && dpkg-source -x "$dsc" "$extract" >"$tmp/extract.log" 2>&1; then
  pass 'source package extracts'
  assert_file "$extract/debian/control" 'extracted tree has debian/control'
  assert_contains "$(<"$extract/debian/control")" 'Source: my-perfect-zsh' \
    'control names the source package'
  assert_mode "$extract/packaging/my-perfect-zsh" 755 \
    'extracted launcher keeps mode 755'
  assert_contains "$(<"$extract/debian/my-perfect-zsh.install")" 'LICENSE usr/share/doc/my-perfect-zsh/' \
    'install mapping places LICENSE in the doc directory'
  changelog_version=$(sed -n '1s/^my-perfect-zsh (\([^)]*\)).*/\1/p' \
    "$extract/debian/changelog")
  assert_eq "$version" "$changelog_version" \
    'changelog version matches packaging/version'
else
  fail 'source package extracts'
  sed -n '1,20p' "$tmp/extract.log" >&2
fi

# Build the actual binary package when the host has debhelper; this catches
# Launchpad-only install/rules failures (for example, a bad .install path).
if command -v dpkg-buildpackage >/dev/null 2>&1 &&
  command -v dh >/dev/null 2>&1 &&
  command -v fakeroot >/dev/null 2>&1; then
  if (cd -- "$extract" && dpkg-buildpackage -us -uc -b -d \
    >"$tmp/binary.log" 2>&1); then
    pass 'PPA source package builds a binary package'
  else
    fail 'PPA source package builds a binary package'
    sed -n '1,40p' "$tmp/binary.log" >&2
  fi
  built_deb=$(find "$tmp" -maxdepth 1 \
    -name "my-perfect-zsh_${version}*_all.deb" -print -quit)
  if [[ -n "$built_deb" ]]; then
    pass 'binary package is produced'
    contents=$(dpkg-deb -c "$built_deb")
    assert_contains "$contents" 'usr/bin/my-perfect-zsh' \
      'binary package installs the launcher'
    assert_contains "$contents" 'usr/share/doc/my-perfect-zsh/copyright' \
      'binary package installs the copyright file'
    assert_contains "$contents" 'usr/share/doc/my-perfect-zsh/LICENSE' \
      'binary package installs the license file'
  else
    fail 'binary package is produced'
  fi
else
  pass 'binary package build skipped (dpkg-buildpackage, debhelper, or fakeroot is unavailable)'
fi

# Signed path: the .dsc and .changes are clearsigned and the .changes checksum
# covers the signed .dsc (dput/Launchpad would reject a stale checksum).
if command -v gpg >/dev/null 2>&1; then
  signed_home="$tmp/signed-gnupg"
  mkdir -m 700 -- "$signed_home"
  export GNUPGHOME="$signed_home"
  if gpg --batch --passphrase '' --quick-gen-key \
    'MPZ Test <test@example.invalid>' ed25519 sign 0 >/dev/null 2>&1; then
    signed_out="$tmp/ppa-signed"
    if PPA_OUTPUT="$signed_out" LAUNCHPAD_PPA='' GPG_KEY_ID='' \
      "$builder" >"$tmp/signed.log" 2>&1; then
      pass 'signed PPA source package builds'
      signed_dsc="$signed_out/my-perfect-zsh_${version}.dsc"
      signed_changes="$signed_out/my-perfect-zsh_${version}_source.changes"
      assert_file "$signed_dsc" 'signed .dsc is written'
      assert_file "$signed_changes" 'signed .changes is written'
      if gpg --batch --verify "$signed_dsc" >/dev/null 2>&1; then
        pass 'signed .dsc verifies'
      else
        fail 'signed .dsc verifies'
      fi
      if gpg --batch --verify "$signed_changes" >/dev/null 2>&1; then
        pass 'signed .changes verifies'
      else
        fail 'signed .changes verifies'
      fi
      assert_contains "$(<"$signed_dsc")" 'BEGIN PGP SIGNED MESSAGE' \
        '.dsc is clearsigned in place'
      signed_name=$(basename -- "$signed_dsc")
      declared=$(awk -v name="$signed_name" '
        /^Checksums-Sha256:/ { section = 1; next }
        /^Checksums-Sha1:/ { section = 0 }
        section && $3 == name { print $1; exit }
      ' "$signed_changes")
      actual=$(sha256sum -- "$signed_dsc" | cut -d' ' -f1)
      assert_eq "$actual" "$declared" '.changes checksum covers the signed .dsc'
      if [[ -e "$signed_dsc.asc" ]]; then
        fail 'no detached .dsc.asc is produced'
      else
        pass 'no detached .dsc.asc is produced'
      fi
    else
      fail 'signed PPA source package builds'
      sed -n '1,20p' "$tmp/signed.log" >&2
    fi
  else
    pass 'signed PPA source package skipped (gpg key generation failed)'
  fi
else
  pass 'signed PPA source package skipped (gpg is unavailable)'
fi

# A supplied signing key must be imported for signing but not inherited by
# dput or any later child process.
if command -v gpg >/dev/null 2>&1; then
  leak_home="$tmp/leak-gnupg"
  mkdir -m 700 -- "$leak_home"
  if GNUPGHOME="$leak_home" gpg --batch --passphrase '' --quick-gen-key \
    'MPZ Leak Test <test@example.invalid>' ed25519 sign 0 >/dev/null 2>&1; then
    key_file="$tmp/leak-key.asc"
    GNUPGHOME="$leak_home" gpg --batch --armor --export-secret-keys \
      'MPZ Leak Test <test@example.invalid>' >"$key_file" 2>/dev/null
    import_home="$tmp/import-gnupg"
    mkdir -m 700 -- "$import_home"
    dput_log="$tmp/dput-env"
    dput_shim="$tmp/dput-shim"
    mkdir -p -- "$dput_shim"
    cat >"$dput_shim/dput" <<'EOF'
#!/usr/bin/env bash
if [[ -n "${GPG_PRIVATE_KEY:-}" ]]; then
  printf 'present\n' >"${DPUT_ENV_LOG:?}"
else
  printf 'absent\n' >"${DPUT_ENV_LOG:?}"
fi
exit 0
EOF
    chmod 755 -- "$dput_shim/dput"
    if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" \
      GPG_KEY_ID='' PATH="$dput_shim:$PATH" DPUT_ENV_LOG="$dput_log" \
      LAUNCHPAD_PPA='ppa:test/ppa' PPA_OUTPUT="$tmp/ppa-leak" \
      "$builder" >"$tmp/leak.log" 2>&1; then
      pass 'PPA builder imports a supplied signing key and uploads'
      assert_eq 'absent' "$(<"$dput_log")" \
        'PPA builder does not expose GPG_PRIVATE_KEY to dput'
    else
      fail 'PPA builder imports a supplied signing key and uploads'
      sed -n '1,20p' "$tmp/leak.log" >&2
    fi
  else
    pass 'PPA private-key upload path skipped (gpg key generation failed)'
  fi
else
  pass 'PPA private-key upload path skipped (gpg is unavailable)'
fi
export GNUPGHOME="$tmp/gnupg"

# Upload is gated: no dput means a clear failure and no upload attempt.
# A symlink farm of PATH without dput keeps the check host-independent.
shim="$tmp/path-no-dput"
mkdir -p -- "$shim"
for dir in ${(s.:.)PATH}; do
  [[ -d "$dir" ]] || continue
  ln -sf -t "$shim" "$dir"/*(N.) 2>/dev/null
done
rm -f -- "$shim/dput"
# Keep the builder's runtime tools available in the synthetic PATH so the
# missing-dput gate is what fails, even when a host's binaries are symlinks.
for tool in awk sha256sum dirname basename date mktemp head cut \
  dpkg-source dpkg-genchanges dpkg-parsechangelog dpkg-gencontrol dpkg-deb tar gzip xz \
  perl bash env gpg grep sed install chmod mv cat rm mkdir cp; do
  tool_path=$(command -v "$tool") || continue
  ln -sf -- "$tool_path" "$shim/$tool"
done
if PATH="$shim" LAUNCHPAD_PPA='ppa:example/ppa' PPA_OUTPUT="$tmp/ppa-upload" \
  "$builder" >"$tmp/upload.out" 2>"$tmp/upload.err"; then
  fail 'LAUNCHPAD_PPA without dput fails'
else
  pass 'LAUNCHPAD_PPA without dput fails'
  if [[ "$(<"$tmp/upload.err")" != *'dput'* ]]; then
    sed -n '1,10p' "$tmp/upload.err" >&2
  fi
  assert_contains "$(<"$tmp/upload.err")" 'dput' 'upload failure names dput'
fi

print -r -- "debian-source: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
