#!/usr/bin/env bash
#
# bool_input_test.sh — check how the boolean inputs (verify-checksum,
# verify-attestation, add-to-path) are spelled and what a typo does.
#
set -euo pipefail

here="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source-path=SCRIPTDIR
# shellcheck source=install.sh
source "${here}/install.sh"

failures=0

# check feeds bool_input one spelling and expects the normalized word.
check() {
  local value="$1" default="$2" want="$3" got
  if ! got="$(bool_input verify-checksum "$value" "$default" 2>&1)"; then
    printf 'FAIL: %-10q (default %s) -> failed: %s\n' "$value" "$default" "$got"
    failures=$((failures + 1))
  elif [ "$got" != "$want" ]; then
    printf 'FAIL: %-10q (default %s) -> %s (want %s)\n' "$value" "$default" "$got" "$want"
    failures=$((failures + 1))
  else
    printf 'ok:   %-10q (default %s) -> %s\n' "$value" "$default" "$got"
  fi
}

# check_rejected expects the install to stop and name the input, instead of a
# typo silently reading as false and turning a verification off.
check_rejected() {
  local value="$1" out status
  set +e
  out="$(bool_input verify-checksum "$value" true 2>&1)"
  status=$?
  set -e
  case "$status:$out" in
    0:*)
      printf 'FAIL: %-10q was accepted as %s\n' "$value" "$out"
      failures=$((failures + 1))
      ;;
    *"invalid value for verify-checksum"*)
      printf 'ok:   %-10q rejected\n' "$value"
      ;;
    *)
      printf 'FAIL: %-10q failed without naming the input: %s\n' "$value" "$out"
      failures=$((failures + 1))
      ;;
  esac
}

# check_read runs read_bool_inputs with the three inputs as the action passes
# them and compares the three results.
check_read() {
  local checksum="$1" attestation="$2" add="$3" want="$4" got
  INPUT_VERIFY_CHECKSUM="$checksum" INPUT_VERIFY_ATTESTATION="$attestation" INPUT_ADD_TO_PATH="$add"
  VERIFY_CHECKSUM="" VERIFY_ATTESTATION="" ADD_TO_PATH=""
  read_bool_inputs
  got="${VERIFY_CHECKSUM} ${VERIFY_ATTESTATION} ${ADD_TO_PATH}"
  if [ "$got" != "$want" ]; then
    printf 'FAIL: read_bool_inputs %q %q %q -> %s (want %s)\n' "$checksum" "$attestation" "$add" "$got" "$want"
    failures=$((failures + 1))
  else
    printf 'ok:   read_bool_inputs %q %q %q -> %s\n' "$checksum" "$attestation" "$add" "$got"
  fi
}

# check_read_rejected expects read_bool_inputs to stop on the input it names.
check_read_rejected() {
  local checksum="$1" attestation="$2" add="$3" name="$4" out status
  set +e
  out="$(INPUT_VERIFY_CHECKSUM="$checksum" INPUT_VERIFY_ATTESTATION="$attestation" INPUT_ADD_TO_PATH="$add" read_bool_inputs 2>&1)"
  status=$?
  set -e
  case "$status:$out" in
    0:*)
      printf 'FAIL: read_bool_inputs %q %q %q succeeded\n' "$checksum" "$attestation" "$add"
      failures=$((failures + 1))
      ;;
    *"invalid value for ${name}"*)
      printf 'ok:   read_bool_inputs %q %q %q rejected %s\n' "$checksum" "$attestation" "$add" "$name"
      ;;
    *)
      printf 'FAIL: read_bool_inputs %q %q %q failed without naming %s: %s\n' "$checksum" "$attestation" "$add" "$name" "$out"
      failures=$((failures + 1))
      ;;
  esac
}

check "true" false true
check "True" false true
check "TRUE" false true
check "yes" false true
check "on" false true
check "1" false true
check "false" true false
check "False" true false
check "FALSE" true false
check "no" true false
check "off" true false
check "0" true false
check " true " false true      # surrounding whitespace is trimmed
check $'false\n' true false    # a trailing newline from a multi-line YAML value
check "" true true             # an empty input means the default
check "" false false
check "   " true true          # whitespace only means the default too

check_rejected "ture"          # typo
check_rejected "flase"         # typo
check_rejected "enabled"
check_rejected "2"
check_rejected "t"
check_rejected "tr ue"         # inner whitespace is not a word gomagi knows either

check_read "" "" "" "true false true" # the defaults of action.yml
check_read "False" "YES" "off" "false true false"
check_read_rejected "true" "ture" "true" verify-attestation
check_read_rejected "true" "false" "nope" add-to-path

if [ "$failures" -ne 0 ]; then
  printf '%d test(s) failed\n' "$failures" >&2
  exit 1
fi
printf 'all boolean-input tests passed\n'
