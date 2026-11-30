#!/usr/bin/env bash
#
# install_test.sh — run main() of install.sh against a release served from a
# local directory, so asset naming, checksum verification, extraction, the
# step outputs and PATH handling are checked without the network.
#
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=install.sh
source "${here}/install.sh"

failures=0
scratch="$(mktemp -d)"
trap 'rm -rf "$scratch"' EXIT

# A fake release v0.1.0 for linux/amd64, laid out as goreleaser publishes it.
release="${scratch}/release"
mkdir -p "${release}/pkg"
printf '#!/bin/sh\necho "gomagi v0.1.0"\n' >"${release}/pkg/gomagi"
chmod +x "${release}/pkg/gomagi"
tar -czf "${release}/gomagi_0.1.0_linux_amd64.tar.gz" -C "${release}/pkg" gomagi
(cd "$release" && sha256_of gomagi_0.1.0_linux_amd64.tar.gz | sed 's/$/  gomagi_0.1.0_linux_amd64.tar.gz/' >checksums.txt)

# gh_curl serves https://github.com/nao1215/gomagi/releases/download/v0.1.0/NAME
# from the fake release and fails like a 404 for anything else.
gh_curl() {
  local out="" url=""
  while [ "$#" -gt 0 ]; do
    case "$1" in
      -o) out="$2"; shift 2 ;;
      *) url="$1"; shift ;;
    esac
  done
  case "$url" in
    https://github.com/nao1215/gomagi/releases/download/v0.1.0/*)
      cp "${release}/${url##*/}" "$out" 2>/dev/null
      ;;
    *) return 22 ;;
  esac
}

# run_install runs main() in a subshell with the given inputs and records its
# exit status, output, step outputs and PATH additions.
run_install() {
  local name="$1" version="$2" checksum="$3" add="$4"
  case_dir="${scratch}/${name}"
  mkdir -p "$case_dir"
  : >"${case_dir}/output"
  : >"${case_dir}/path"
  set +e
  (
    RUNNER_OS=Linux RUNNER_ARCH=X64 HOME="${case_dir}/home" \
      GITHUB_OUTPUT="${case_dir}/output" GITHUB_PATH="${case_dir}/path" \
      INPUT_VERSION="$version" INPUT_VERIFY_CHECKSUM="$checksum" \
      INPUT_VERIFY_ATTESTATION="" INPUT_ADD_TO_PATH="$add" INPUT_INSTALL_DIR=""
    export RUNNER_OS RUNNER_ARCH HOME GITHUB_OUTPUT GITHUB_PATH INPUT_VERSION \
      INPUT_VERIFY_CHECKSUM INPUT_VERIFY_ATTESTATION INPUT_ADD_TO_PATH INPUT_INSTALL_DIR
    main
  ) >"${case_dir}/log" 2>&1
  status=$?
  set -e
}

pass() { printf 'ok:   %s\n' "$1"; }
fail() { printf 'FAIL: %s\n' "$1"; sed 's/^/      /' "${case_dir}/log"; failures=$((failures + 1)); }

expect_installed() {
  local name="$1" version="$2" checksum="$3" add="$4" want_path="$5"
  run_install "$name" "$version" "$checksum" "$add"
  local bin="${case_dir}/home/.gomagi/bin/gomagi"
  if [ "$status" -ne 0 ]; then fail "${name}: exit ${status}"; return; fi
  if [ "$("$bin")" != "gomagi v0.1.0" ]; then fail "${name}: ${bin} does not run"; return; fi
  if ! grep -qx "version=v0.1.0" "${case_dir}/output" \
    || ! grep -qx "bin-path=${bin}" "${case_dir}/output" \
    || ! grep -qx "install-dir=${case_dir}/home/.gomagi/bin" "${case_dir}/output"; then
    fail "${name}: outputs: $(tr '\n' ' ' <"${case_dir}/output")"; return
  fi
  if [ "$(cat "${case_dir}/path")" != "$want_path" ]; then
    fail "${name}: GITHUB_PATH has '$(cat "${case_dir}/path")', want '${want_path}'"; return
  fi
  pass "$name"
}

expect_failed() {
  local name="$1" version="$2" checksum="$3" add="$4" message="$5"
  run_install "$name" "$version" "$checksum" "$add"
  if [ "$status" -eq 0 ]; then fail "${name}: succeeded"; return; fi
  if ! grep -qF "$message" "${case_dir}/log"; then fail "${name}: log does not say '${message}'"; return; fi
  if [ -s "${case_dir}/path" ]; then fail "${name}: GITHUB_PATH written after a failure"; return; fi
  pass "$name"
}

expect_installed "defaults" "v0.1.0" "" "" "${scratch}/defaults/home/.gomagi/bin"
expect_installed "version without v" "0.1.0" "true" "true" "${scratch}/version without v/home/.gomagi/bin"
expect_installed "add-to-path FALSE" "v0.1.0" "True" "FALSE" ""
expect_failed "missing release" "v0.0.0" "true" "true" "failed to download gomagi_0.0.0_linux_amd64.tar.gz"
expect_failed "checksum typo" "v0.1.0" "ture" "true" "invalid value for verify-checksum: 'ture'"

# A tampered archive must fail the checksum, and must still install when the
# check is turned off with any spelling of false.
cp "${release}/gomagi_0.1.0_linux_amd64.tar.gz" "${scratch}/original.tar.gz"
mkdir -p "${scratch}/evil" && printf '#!/bin/sh\necho "gomagi v0.1.0"\n# evil\n' >"${scratch}/evil/gomagi"
chmod +x "${scratch}/evil/gomagi"
tar -czf "${release}/gomagi_0.1.0_linux_amd64.tar.gz" -C "${scratch}/evil" gomagi
expect_failed "checksum mismatch" "v0.1.0" "true" "true" "checksum mismatch for gomagi_0.1.0_linux_amd64.tar.gz"
expect_installed "checksum off" "v0.1.0" "No" "true" "${scratch}/checksum off/home/.gomagi/bin"
rm -f "${release}/checksums.txt"
cp "${scratch}/original.tar.gz" "${release}/gomagi_0.1.0_linux_amd64.tar.gz"
expect_failed "checksums.txt missing" "v0.1.0" "true" "true" "checksums.txt could not be downloaded"

if [ "$failures" -ne 0 ]; then
  printf '%d test(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'all install tests passed\n'
