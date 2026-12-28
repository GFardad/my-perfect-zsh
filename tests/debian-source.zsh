#!/usr/bin/env zsh
# Debian source package checks: 3.0 (quilt) PPA build, extraction, and upload gate.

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

assert_no_ubuntu_vendor_warning() {
  local log="$1"
  local message="$2"
  local text=''
  [[ -f "$log" ]] && text=$(<"$log")
  if [[ "$text" == *'warning: version number suggests Ubuntu vendor changes'* ||
    "$text" == *'warning: version number suggests Ubuntu changes'* ]]; then
    fail "$message"
  else
    pass "$message"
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

assert_changes_checksum() {
  local changes_file="$1"
  local artifact="$2"
  local message="$3"
  local name declared actual
  name=$(basename -- "$artifact")
  declared=$(awk -v name="$name" '
    /^Checksums-Sha256:/ { section = 1; next }
    /^Checksums-Sha1:/ { section = 0 }
    section && $3 == name { print $1; exit }
  ' "$changes_file")
  actual=$(sha256sum -- "$artifact" | cut -d' ' -f1)
  assert_eq "$actual" "$declared" "$message"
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
source_version="${version}-1ppa1~noble"
if dpkg --compare-versions "$source_version" gt "${version}-1"; then
  pass 'PPA source version is newer than the .deb version'
else
  fail "PPA source version '${source_version}' is newer than the .deb version '${version}-1'"
fi
if dpkg --compare-versions "${version}-1ppa1~noble" lt "${version}-1ppa1~resolute" &&
  dpkg --compare-versions "${version}-1ppa1~resolute" lt "${version}-1ppa1~stonking"; then
  pass 'per-series PPA versions sort in Ubuntu series order'
else
  fail 'per-series PPA versions sort in Ubuntu series order'
fi

tmp=$(mktemp -d "${TMPDIR:-/tmp}/mpz-debian-source.XXXXXX") || exit 1
trap 'rm -rf -- "$tmp"' EXIT

# The build must not depend on, or touch, the invoking user's keyring.
export GNUPGHOME="$tmp/gnupg"
mkdir -m 700 -- "$GNUPGHOME"
unset GPG_PRIVATE_KEY GPG_KEY_ID LAUNCHPAD_PPA PPA_DISTRIBUTION \
  PPA_VERIFY_TIMEOUT_SECONDS PPA_VERIFY_INTERVAL_SECONDS \
  PPA_UPLOAD_ATTEMPTS PPA_UPLOAD_RETRY_DELAY_SECONDS

out="$tmp/ppa"
if PPA_OUTPUT="$out" "$builder" >"$tmp/build.log" 2>&1; then
  pass 'PPA source package builds'
else
  fail 'PPA source package builds'
  sed -n '1,20p' "$tmp/build.log" >&2
fi
assert_no_ubuntu_vendor_warning "$tmp/build.log" \
  'PPA source build emits no Ubuntu vendor version warning'

dsc="$out/my-perfect-zsh_${source_version}.dsc"
orig="$out/my-perfect-zsh_${version}.orig.tar.xz"
debian_tarball="$out/my-perfect-zsh_${source_version}.debian.tar.xz"
changes="$out/my-perfect-zsh_${source_version}_source.changes"
assert_file "$dsc" '.dsc is written'
assert_file "$orig" '.orig.tar.xz is written'
assert_file "$debian_tarball" '.debian.tar.xz is written'
assert_file "$changes" '.changes is written'
if [[ -f "$dsc" ]]; then
  assert_contains "$(<"$dsc")" 'Format: 3.0 (quilt)' '.dsc uses the 3.0 (quilt) format'
  assert_contains "$(<"$dsc")" "Version: ${source_version}" \
    '.dsc carries the Ubuntu source version'
fi
if [[ -f "$orig" ]]; then
  expected_orig=$(printf '%s\n' \
    "my-perfect-zsh-${version}/" \
    "my-perfect-zsh-${version}/LICENSE" \
    "my-perfect-zsh-${version}/packaging/" \
    "my-perfect-zsh-${version}/packaging/my-perfect-zsh")
  assert_eq "$expected_orig" "$(tar -tJf "$orig" | sort)" \
    '.orig.tar.xz holds only the upstream tree'
fi
if [[ -f "$debian_tarball" ]]; then
  debian_listing=$(tar -tJf "$debian_tarball")
  assert_contains "$debian_listing" 'debian/control' \
    '.debian.tar.xz carries debian/control'
  assert_contains "$debian_listing" 'debian/source/format' \
    '.debian.tar.xz carries debian/source/format'
fi
if [[ -f "$changes" ]]; then
  assert_contains "$(<"$changes")" 'Architecture: source' '.changes is source-only'
  assert_contains "$(<"$changes")" "Version: ${source_version}" \
    '.changes carries the Ubuntu source version'
  assert_contains "$(<"$changes")" 'Distribution: noble' 'PPA upload targets an Ubuntu series'
fi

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
  assert_eq "$source_version" "$changelog_version" \
    'changelog version matches the Ubuntu source version'
else
  fail 'source package extracts'
  sed -n '1,20p' "$tmp/extract.log" >&2
fi

# PPA_DISTRIBUTION selects the Ubuntu series while each build stays isolated.
sleep 1
for series in resolute stonking; do
  series_out="$tmp/ppa-$series"
  series_version="${version}-1ppa1~${series}"
  if PPA_OUTPUT="$series_out" PPA_DISTRIBUTION="$series" \
    "$builder" >"$tmp/$series.log" 2>&1; then
    pass "PPA source package builds for $series"
    series_changes="$series_out/my-perfect-zsh_${series_version}_source.changes"
    series_dsc="$series_out/my-perfect-zsh_${series_version}.dsc"
    assert_file "$series_changes" "$series .changes is written"
    assert_file "$series_dsc" "$series .dsc is written"
    if [[ -f "$series_changes" ]]; then
      assert_contains "$(<"$series_changes")" "Distribution: $series" \
        "PPA upload targets $series"
      assert_contains "$(<"$series_changes")" "Version: ${series_version}" \
        "$series .changes carries the per-series source version"
    fi
    if [[ -f "$series_dsc" ]]; then
      assert_contains "$(<"$series_dsc")" "Version: ${series_version}" \
        "$series .dsc carries the per-series source version"
    fi
    series_orig="$series_out/my-perfect-zsh_${version}.orig.tar.xz"
    assert_file "$series_orig" "$series .orig.tar.xz is written"
    if [[ -f "$orig" && -f "$series_orig" ]]; then
      assert_eq "$(sha256sum -- "$orig" | cut -d' ' -f1)" \
        "$(sha256sum -- "$series_orig" | cut -d' ' -f1)" \
        "$series .orig.tar.xz matches the noble orig tarball"
    fi
  else
    fail "PPA source package builds for $series"
    sed -n '1,20p' "$tmp/$series.log" >&2
  fi
  assert_no_ubuntu_vendor_warning "$tmp/$series.log" \
    "$series build emits no Ubuntu vendor version warning"
done

workflow="$ROOT/.github/workflows/release.yml"
assert_file "$workflow" 'release workflow exists'
if [[ -f "$workflow" ]]; then
  workflow_text=$(<"$workflow")
  assert_contains "$workflow_text" 'for series in noble resolute stonking' \
    'release workflow uploads noble, resolute, and stonking'
  assert_contains "$workflow_text" \
    'PPA_OUTPUT="dist/ppa-$series" PPA_DISTRIBUTION="$series"' \
    'release workflow isolates output and series per upload'
  assert_contains "$workflow_text" 'PPA_VERIFY_TIMEOUT_SECONDS: "300"' \
    'release workflow enables Launchpad acceptance verification'
  assert_contains "$workflow_text" 'PPA_VERIFY_INTERVAL_SECONDS: "10"' \
    'release workflow sets the verification poll interval'
  assert_contains "$workflow_text" 'timeout-minutes: 25' \
    'release workflow allows 25 minutes for PPA verification'
fi

# Invalid configuration fails before building or uploading.
if PPA_OUTPUT="$tmp/ppa-invalid-series" PPA_DISTRIBUTION='Noble!' \
  "$builder" >"$tmp/invalid-series.log" 2>&1; then
  fail 'invalid PPA_DISTRIBUTION is rejected'
else
  pass 'invalid PPA_DISTRIBUTION is rejected'
  assert_contains "$(<"$tmp/invalid-series.log")" 'PPA_DISTRIBUTION' \
    'invalid series failure names PPA_DISTRIBUTION'
fi
if PPA_OUTPUT="$tmp/ppa-invalid-timeout" PPA_VERIFY_TIMEOUT_SECONDS=soon \
  "$builder" >"$tmp/invalid-timeout.log" 2>&1; then
  fail 'non-integer PPA_VERIFY_TIMEOUT_SECONDS is rejected'
else
  pass 'non-integer PPA_VERIFY_TIMEOUT_SECONDS is rejected'
  assert_contains "$(<"$tmp/invalid-timeout.log")" 'PPA_VERIFY_TIMEOUT_SECONDS' \
    'invalid timeout failure names PPA_VERIFY_TIMEOUT_SECONDS'
fi
if PPA_OUTPUT="$tmp/ppa-invalid-interval" PPA_VERIFY_INTERVAL_SECONDS=fast \
  "$builder" >"$tmp/invalid-interval.log" 2>&1; then
  fail 'non-integer PPA_VERIFY_INTERVAL_SECONDS is rejected'
else
  pass 'non-integer PPA_VERIFY_INTERVAL_SECONDS is rejected'
  assert_contains "$(<"$tmp/invalid-interval.log")" 'PPA_VERIFY_INTERVAL_SECONDS' \
    'invalid interval failure names PPA_VERIFY_INTERVAL_SECONDS'
fi
if PPA_OUTPUT="$tmp/ppa-invalid-attempts" PPA_UPLOAD_ATTEMPTS=0 \
  "$builder" >"$tmp/invalid-attempts.log" 2>&1; then
  fail 'non-positive PPA_UPLOAD_ATTEMPTS is rejected'
else
  pass 'non-positive PPA_UPLOAD_ATTEMPTS is rejected'
  assert_contains "$(<"$tmp/invalid-attempts.log")" 'PPA_UPLOAD_ATTEMPTS' \
    'invalid attempts failure names PPA_UPLOAD_ATTEMPTS'
fi
if PPA_OUTPUT="$tmp/ppa-invalid-retry-delay" PPA_UPLOAD_RETRY_DELAY_SECONDS=soon \
  "$builder" >"$tmp/invalid-retry-delay.log" 2>&1; then
  fail 'non-integer PPA_UPLOAD_RETRY_DELAY_SECONDS is rejected'
else
  pass 'non-integer PPA_UPLOAD_RETRY_DELAY_SECONDS is rejected'
  assert_contains "$(<"$tmp/invalid-retry-delay.log")" 'PPA_UPLOAD_RETRY_DELAY_SECONDS' \
    'invalid retry delay failure names PPA_UPLOAD_RETRY_DELAY_SECONDS'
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
    -name "my-perfect-zsh_${source_version}_all.deb" -print -quit)
  if [[ -n "$built_deb" ]]; then
    pass 'binary package is produced'
    built_version=$(dpkg-deb -f "$built_deb" Version)
    assert_eq "$source_version" "$built_version" \
      'binary package uses the Ubuntu source version'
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
      signed_dsc="$signed_out/my-perfect-zsh_${source_version}.dsc"
      signed_orig="$signed_out/my-perfect-zsh_${version}.orig.tar.xz"
      signed_debian_tarball="$signed_out/my-perfect-zsh_${source_version}.debian.tar.xz"
      signed_changes="$signed_out/my-perfect-zsh_${source_version}_source.changes"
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
      if [[ -f "$signed_dsc" && -f "$signed_changes" ]]; then
        assert_changes_checksum "$signed_changes" "$signed_dsc" \
          '.changes checksum covers the signed .dsc'
        assert_changes_checksum "$signed_changes" "$signed_orig" \
          '.changes checksum covers the orig tarball'
        assert_changes_checksum "$signed_changes" "$signed_debian_tarball" \
          '.changes checksum covers the debian tarball'
      fi
      if [[ -e "$signed_dsc.asc" ]]; then
        fail 'no detached .dsc.asc is produced'
      else
        pass 'no detached .dsc.asc is produced'
      fi
    else
      fail 'signed PPA source package builds'
      sed -n '1,20p' "$tmp/signed.log" >&2
    fi
    assert_no_ubuntu_vendor_warning "$tmp/signed.log" \
      'signed PPA source build emits no Ubuntu vendor version warning'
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
  dpkg-source dpkg-genchanges dpkg-parsechangelog dpkg-gencontrol dpkg-deb tar gzip xz unxz \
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

# Launchpad acceptance verification: success, timeout, and missing curl.
if [[ -f "${key_file:-}" && -d "${import_home:-}" ]]; then
  verify_shim="$tmp/verify-shim"
  mkdir -p -- "$verify_shim"
  cat >"$verify_shim/dput" <<'EOF'
#!/usr/bin/env bash
printf 'uploaded\n' >>"${VERIFY_DPUT_LOG:?}"
exit 0
EOF
  cat >"$verify_shim/curl" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$@" >"${CURL_ARGS_LOG:?}"
if [[ -n "${GPG_PRIVATE_KEY:-}" ]]; then
  printf 'present\n' >"${CURL_ENV_LOG:?}"
else
  printf 'absent\n' >"${CURL_ENV_LOG:?}"
fi
case "${CURL_MODE:-accept}" in
  accept)
    if [[ -s "${VERIFY_DPUT_LOG:-}" ]]; then
      printf '{"entries": [{"source_package_version": "%s"}]}\n' \
        "${CURL_VERSION:?}"
    else
      printf '{"entries": []}\n'
    fi
    ;;
  published)
    printf '{"entries": [{"source_package_version": "%s"}]}\n' \
      "${CURL_VERSION:?}"
    ;;
  reject)
    printf '{"entries": []}\n'
    ;;
  *)
    printf 'curl: simulated request failure\n' >&2
    exit 22
    ;;
esac
EOF
  chmod 755 -- "$verify_shim/dput" "$verify_shim/curl"

  verify_out="$tmp/ppa-verify-ok"
  curl_args_log="$tmp/verify-curl-args"
  curl_env_log="$tmp/verify-curl-env"
  verify_dput_log="$tmp/verify-dput"
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$verify_shim:$PATH" \
    CURL_ARGS_LOG="$curl_args_log" CURL_ENV_LOG="$curl_env_log" \
    CURL_MODE=accept CURL_VERSION="$source_version" \
    VERIFY_DPUT_LOG="$verify_dput_log" \
    LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=noble \
    PPA_VERIFY_TIMEOUT_SECONDS=1 PPA_VERIFY_INTERVAL_SECONDS=0 \
    PPA_OUTPUT="$verify_out" \
    "$builder" >"$tmp/verify-ok.out" 2>"$tmp/verify-ok.log"; then
    pass 'PPA verification accepts a published source'
    assert_file "$verify_dput_log" 'PPA upload precedes acceptance verification'
    assert_eq 'absent' "$(<"$curl_env_log")" \
      'PPA verification does not expose GPG_PRIVATE_KEY to curl'
    curl_args=$(<"$curl_args_log")
    assert_contains "$curl_args" 'ws.op=getPublishedSources' \
      'verification requests published sources'
    assert_contains "$curl_args" 'Cache-Control: no-cache' \
      'verification bypasses cached Launchpad responses'
    assert_contains "$curl_args" 'Pragma: no-cache' \
      'verification sends legacy cache bypass'
    assert_contains "$curl_args" 'exact_match=true' \
      'verification matches the source name exactly'
    assert_contains "$curl_args" 'source_name=my-perfect-zsh' \
      'verification filters by source package'
    assert_contains "$curl_args" 'distro_series=/ubuntu/noble' \
      'verification filters by Ubuntu series'
    assert_contains "$curl_args" \
      'https://api.launchpad.net/1.0/~mpz/+archive/ubuntu/ppa' \
      'verification queries the parsed Launchpad archive API'
    assert_contains "$(<"$tmp/verify-ok.log")" \
      "Launchpad accepted my-perfect-zsh ${source_version} in noble" \
      'verification reports Launchpad acceptance'
  else
    fail 'PPA verification accepts a published source'
    sed -n '1,20p' "$tmp/verify-ok.log" >&2
  fi

  skip_out="$tmp/ppa-verify-skip"
  skip_dput_log="$tmp/verify-skip-dput"
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$verify_shim:$PATH" \
    CURL_ARGS_LOG="$tmp/verify-skip-args" \
    CURL_ENV_LOG="$tmp/verify-skip-env" \
    CURL_MODE=published CURL_VERSION="$source_version" \
    VERIFY_DPUT_LOG="$skip_dput_log" \
    LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=noble \
    PPA_VERIFY_TIMEOUT_SECONDS=1 PPA_VERIFY_INTERVAL_SECONDS=0 \
    PPA_OUTPUT="$skip_out" \
    "$builder" >"$tmp/verify-skip.out" 2>"$tmp/verify-skip.log"; then
    pass 'PPA retry skips an already-published series'
    if [[ ! -e "$skip_dput_log" ]]; then
      pass 'already-published series does not invoke dput'
    else
      fail 'already-published series does not invoke dput'
    fi
    assert_contains "$(<"$tmp/verify-skip.log")" \
      "Launchpad already publishes my-perfect-zsh ${source_version} in noble; skipping upload" \
      'retry reports the skipped series'
  else
    fail 'PPA retry skips an already-published series'
    sed -n '1,20p' "$tmp/verify-skip.log" >&2
  fi

  retry_shim="$tmp/retry-shim"
  mkdir -p -- "$retry_shim"
  cat >"$retry_shim/dput" <<'EOF'
#!/usr/bin/env bash
printf '%s\n' "$*" >>"${RETRY_DPUT_LOG:?}"
count=$(wc -l <"$RETRY_DPUT_LOG")
if [[ "${RETRY_DPUT_MODE:-once}" == always || "$count" -eq 1 ]]; then
  printf '550 Requested action not taken: internal server error\n' >&2
  exit 3
fi
exit 0
EOF
  chmod 755 -- "$retry_shim/dput"

  retry_once_out="$tmp/ppa-retry-once"
  retry_once_dput="$tmp/retry-once-dput"
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$retry_shim:$PATH" \
    RETRY_DPUT_LOG="$retry_once_dput" RETRY_DPUT_MODE=once \
    LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=stonking \
    PPA_UPLOAD_ATTEMPTS=3 PPA_UPLOAD_RETRY_DELAY_SECONDS=0 \
    PPA_OUTPUT="$retry_once_out" \
    "$builder" >"$tmp/retry-once.out" 2>"$tmp/retry-once.log"; then
    pass 'transient dput failure is retried'
    assert_eq '2' "$(wc -l <"$retry_once_dput" | tr -d ' ')" \
      'transient upload retries once before succeeding'
    assert_contains "$(<"$tmp/retry-once.log")" \
      'dput attempt 1/3 failed for stonking; retrying in 0s' \
      'retry reports the failed upload attempt'
    assert_contains "$(<"$retry_once_dput")" '-f' \
      'retry uses dput --force after a failed attempt'
  else
    fail 'transient dput failure is retried'
    sed -n '1,20p' "$tmp/retry-once.log" >&2
  fi

  retry_fail_out="$tmp/ppa-retry-fail"
  retry_fail_dput="$tmp/retry-fail-dput"
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$retry_shim:$PATH" \
    RETRY_DPUT_LOG="$retry_fail_dput" RETRY_DPUT_MODE=always \
    LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=stonking \
    PPA_UPLOAD_ATTEMPTS=2 PPA_UPLOAD_RETRY_DELAY_SECONDS=0 \
    PPA_OUTPUT="$retry_fail_out" \
    "$builder" >"$tmp/retry-fail.out" 2>"$tmp/retry-fail.log"; then
    fail 'dput upload failure after all attempts fails'
  else
    pass 'dput upload failure after all attempts fails'
    assert_eq '2' "$(wc -l <"$retry_fail_dput" | tr -d ' ')" \
      'upload stops after configured attempts'
    assert_contains "$(<"$tmp/retry-fail.log")" 'after 2 attempts' \
      'exhausted upload retries report the attempt count'
  fi

  timeout_out="$tmp/ppa-verify-timeout"
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$verify_shim:$PATH" \
    CURL_ARGS_LOG="$tmp/verify-timeout-args" \
    CURL_ENV_LOG="$tmp/verify-timeout-env" \
    CURL_MODE=reject CURL_VERSION="$source_version" \
    VERIFY_DPUT_LOG="$tmp/verify-timeout-dput" \
    LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=noble \
    PPA_VERIFY_TIMEOUT_SECONDS=1 PPA_VERIFY_INTERVAL_SECONDS=0 \
    PPA_OUTPUT="$timeout_out" \
    "$builder" >"$tmp/verify-timeout.out" 2>"$tmp/verify-timeout.log"; then
    fail 'Launchpad verification times out without acceptance'
  else
    pass 'Launchpad verification times out without acceptance'
    timeout_log=$(<"$tmp/verify-timeout.log")
    assert_contains "$timeout_log" 'timeout' \
      'timeout failure identifies itself as a timeout'
    assert_contains "$timeout_log" 'timed out after 1s' \
      'timeout failure names the timeout'
    assert_contains "$timeout_log" 'noble' \
      'timeout failure names the series'
    assert_contains "$timeout_log" "$source_version" \
      'timeout failure names the source version'
    assert_contains "$timeout_log" \
      'https://api.launchpad.net/1.0/~mpz/+archive/ubuntu/ppa' \
      'timeout failure names the API URL'
  fi

  nocurl_shim="$tmp/path-no-curl"
  mkdir -p -- "$nocurl_shim"
  for dir in ${(s.:.)PATH}; do
    [[ -d "$dir" ]] || continue
    ln -sf -t "$nocurl_shim" "$dir"/*(N.) 2>/dev/null
  done
  rm -f -- "$nocurl_shim/curl"
  cat >"$nocurl_shim/dput" <<'EOF'
#!/usr/bin/env bash
exit 0
EOF
  chmod 755 -- "$nocurl_shim/dput"
  for tool in awk sha256sum dirname basename date mktemp head cut \
    dpkg-source dpkg-genchanges dpkg-parsechangelog dpkg-gencontrol dpkg-deb tar gzip xz unxz \
    perl bash env gpg grep sed install chmod mv cat rm mkdir cp sleep; do
    tool_path=$(command -v "$tool") || continue
    ln -sf -- "$tool_path" "$nocurl_shim/$tool"
  done
  if GNUPGHOME="$import_home" GPG_PRIVATE_KEY="$(<"$key_file")" GPG_KEY_ID='' \
    PATH="$nocurl_shim" LAUNCHPAD_PPA='ppa:mpz/ppa' PPA_DISTRIBUTION=noble \
    PPA_VERIFY_TIMEOUT_SECONDS=1 PPA_VERIFY_INTERVAL_SECONDS=0 \
    PPA_OUTPUT="$tmp/ppa-verify-nocurl" \
    "$builder" >"$tmp/verify-nocurl.out" 2>"$tmp/verify-nocurl.log"; then
    fail 'PPA verification without curl fails'
  else
    pass 'PPA verification without curl fails'
    assert_contains "$(<"$tmp/verify-nocurl.log")" 'curl' \
      'missing-curl failure names curl'
  fi
else
  pass 'PPA verification tests skipped (gpg signing key unavailable)'
fi

print -r -- "debian-source: ${PASSED} passed, ${FAILED} failed"
((FAILED == 0))
