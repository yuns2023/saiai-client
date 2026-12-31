#!/usr/bin/env bash

set -euo pipefail

script_dir="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# Only this script chooses the wrapper's PATH (see run_setup).
unset SAIAI_TEST_PATH SAIAI_TEST_INSTALL_DIR
temporary="$(mktemp -d)"
trap 'rm -rf "${temporary}"' EXIT

fixtures="${temporary}/fixtures"
fake_bin="${temporary}/fake-bin"
home="${temporary}/home"
install_dir="${temporary}/install"
output="${temporary}/output"
invoked="${temporary}/binary-invoked"
curl_log="${temporary}/curl-log"
mkdir -p "${fixtures}" "${fake_bin}" "${home}" "${install_dir}"

asset="${fixtures}/saiai-linux-x86_64"
cat >"${asset}" <<'SH'
#!/usr/bin/env bash
if [ "${1:-}" = "uninstall" ] && [ "${2:-}" = "--dry-run" ] && [ "${3:-}" = "--yes" ]; then
  printf 'SAIAI uninstall plan\nSAIAI home: test\n'
  exit 0
fi
printf 'UPDATED=%s\n' "${SAIAI_BINARY_UPDATED:-}" >>"${SAIAI_TEST_BINARY_INVOKED:?}"
printf 'CALL\n' >>"${SAIAI_TEST_BINARY_INVOKED:?}"
printf '%s\n' "$@" >>"${SAIAI_TEST_BINARY_INVOKED:?}"
# Like saiai init: --brief drops the informational lines, never a warning or
# an error.
brief=0
for argument in "$@"; do
  [ "${argument}" != --brief ] || brief=1
done
# Like saiai init: an option at the end without its value is an error.
last=""
for argument in "$@"; do
  last="${argument}"
done
if [ "${last}" = --api-key ] || [ "${last}" = --base-url ]; then
  printf 'Error: Missing value for %s\n' "${last}" >&2
  exit 1
fi
[ "${brief}" = 1 ] || printf 'TEST_INFO_LINE configured\n'
printf 'TEST_WARNING_LINE\n' >&2
if [ "${SAIAI_TEST_EXIT:-0}" != 0 ]; then
  printf 'Error: TEST_ERROR_LINE\n' >&2
fi
exit "${SAIAI_TEST_EXIT:-0}"
SH
chmod +x "${asset}"
sha256="$(sha256sum "${asset}" | awk '{print $1}')"
size="$(wc -c <"${asset}" | tr -d '[:space:]')"
printf '{"client_mode":"local-proxy","configuration_schema_version":1,"manifest_schema":1,"version":"1.1.25","assets":{"saiai-linux-x86_64":{"sha256":"%s","size":%s},"saiai-macos-aarch64":{"sha256":"%s","size":%s}}}\n' \
  "${sha256}" "${size}" "${sha256}" "${size}" >"${fixtures}/manifest.json"

cat >"${fake_bin}/uname" <<'SH'
#!/usr/bin/env bash
case "${1:-}" in
  -s) printf '%s\n' "${SAIAI_TEST_UNAME_S:-Linux}" ;;
  -m) printf '%s\n' "${SAIAI_TEST_UNAME_M:-x86_64}" ;;
  *) exit 1 ;;
esac
SH
chmod +x "${fake_bin}/uname"

cat >"${fake_bin}/curl" <<'SH'
#!/usr/bin/env bash
set -euo pipefail
destination=""
url=""
while [ "$#" -gt 0 ]; do
  case "$1" in
    -o) destination="$2"; shift 2 ;;
    --proto) shift 2 ;;
    -*) shift ;;
    *) url="$1"; shift ;;
  esac
done
printf '%s\n' "${url}" >>"${SAIAI_TEST_CURL_LOG:?}"
if [ "${SAIAI_TEST_CURL_FAIL:-}" = 1 ]; then
  exit 22
fi
case "${url}" in
  */manifest.json) cp "${SAIAI_TEST_FIXTURES:?}/manifest.json" "${destination}" ;;
  */saiai-linux-x86_64|*/saiai-macos-aarch64) cp "${SAIAI_TEST_FIXTURES:?}/saiai-linux-x86_64" "${destination}" ;;
  *) echo "unexpected wrapper URL: ${url}" >&2; exit 1 ;;
esac
SH
chmod +x "${fake_bin}/curl"

# Shadows any real SAIAI client on PATH. An uninstall case that once fell
# through to `command -v saiai` ran the developer's real client with
# `uninstall --yes` and deleted it; every run of this guard is a failure.
path_guard_log="${temporary}/path-guard-invoked"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\nexit 1\n' "${path_guard_log}" >"${fake_bin}/saiai"
chmod +x "${fake_bin}/saiai"

run_setup() {
  rm -f "${output}" "${invoked}"
  local scope_environment=()
  if [ "${SAIAI_TEST_CODEX_HOME+x}" = x ]; then
    scope_environment=("CODEX_HOME=${SAIAI_TEST_CODEX_HOME}")
  fi
  env -u CODEX_HOME -u CLAUDE_CONFIG_DIR "${scope_environment[@]}" \
    HOME="${home}" \
    SAIAI_HOME="${home}/.saiai" \
    PATH="${SAIAI_TEST_PATH:-${fake_bin}:${PATH}}" \
    SAIAI_DOWNLOAD_BASE="https://download.example.test/client" \
    SAIAI_INSTALL_DIR="${SAIAI_TEST_INSTALL_DIR-${install_dir}}" \
    SAIAI_TEST_FIXTURES="${fixtures}" \
    SAIAI_TEST_BINARY_INVOKED="${invoked}" \
    SAIAI_TEST_CURL_LOG="${curl_log}" \
    bash "${script_dir}/setup.sh" "$@" >"${output}" 2>&1
}

first_key="TEST_ONLY_KEY_WITH_'_AND_SPACE"
run_setup "https://gateway.example.test" "${first_key}"
test -x "${install_dir}/saiai"
cmp -s "${asset}" "${install_dir}/saiai"
mapfile -t first_invocation <"${invoked}"
test "${first_invocation[0]}" = "UPDATED=1"
test "${first_invocation[1]}" = "CALL"
test "${first_invocation[2]}" = "init"
# --brief right after the subcommand, before the user's arguments.
test "${first_invocation[3]}" = "--brief"
test "${first_invocation[4]}" = "https://gateway.example.test"
test "${first_invocation[5]}" = "${first_key}"
test "${#first_invocation[@]}" -eq 6
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq 1
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1
if grep -Fq "${first_key}" "${output}"; then
  echo "wrapper printed the API key" >&2
  exit 1
fi
# The default output: the short summary, the PATH hint and the client's
# warning; none of the wrapper steps or the client's informational lines.
expected_output="$(printf '%s\n' \
  "Installing SAIAI 1.1.25 ..." \
  "Add ${install_dir} to PATH when you want to run saiai directly." \
  "TEST_WARNING_LINE" \
  "Done: Claude Code now goes through the SAIAI local proxy." \
  "Next: run claude" \
  "Check: ${install_dir}/saiai doctor claude    Remove: ${install_dir}/saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected default setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

second_key="TEST_ONLY_REPLACEMENT_KEY"
run_setup "https://new-gateway.example.test" "${second_key}"
mapfile -t second_invocation <"${invoked}"
test "${second_invocation[0]}" = "UPDATED=0"
test "${second_invocation[1]}" = "CALL"
test "${second_invocation[2]}" = "init"
test "${second_invocation[3]}" = "--brief"
test "${second_invocation[4]}" = "https://new-gateway.example.test"
test "${second_invocation[5]}" = "${second_key}"
test "${#second_invocation[@]}" -eq 6
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq 2
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1
# Nothing to install: no "Installing" line.
expected_output="$(printf '%s\n' \
  "Add ${install_dir} to PATH when you want to run saiai directly." \
  "TEST_WARNING_LINE" \
  "Done: Claude Code now goes through the SAIAI local proxy." \
  "Next: run claude" \
  "Check: ${install_dir}/saiai doctor claude    Remove: ${install_dir}/saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected default repeat setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

# --verbose, anywhere: the wrapper steps and the full client output, as before
# the short summary; the option itself is not passed on.
for position in last first; do
  if [ "${position}" = last ]; then
    run_setup "https://new-gateway.example.test" "${second_key}" --verbose
  else
    run_setup --verbose "https://new-gateway.example.test" "${second_key}"
  fi
  mapfile -t verbose_invocation <"${invoked}"
  test "${verbose_invocation[2]}" = "init"
  test "${verbose_invocation[3]}" = "https://new-gateway.example.test"
  test "${verbose_invocation[4]}" = "${second_key}"
  test "${#verbose_invocation[@]}" -eq 5
  expected_output="$(printf '%s\n' \
    "Checking SAIAI client release metadata..." \
    "SAIAI 1.1.25 is already installed; binary download skipped." \
    "Add ${install_dir} to PATH when you want to run saiai directly." \
    "TEST_INFO_LINE configured" \
    "TEST_WARNING_LINE")"
  if [ "$(cat "${output}")" != "${expected_output}" ]; then
    echo "unexpected --verbose (${position}) setup output:" >&2
    cat "${output}" >&2
    exit 1
  fi
done

# A failing client: its exit status, warning and error, and how to see more.
export SAIAI_TEST_EXIT=7
set +e
run_setup "https://new-gateway.example.test" "${second_key}"
failed_status=$?
set -e
test "${failed_status}" -eq 7
grep -Fxq 'TEST_WARNING_LINE' "${output}"
grep -Fxq 'Error: TEST_ERROR_LINE' "${output}"
grep -Fxq 'SAIAI setup failed (exit 7). Run the same command with --verbose to see every step.' "${output}"
if grep -Fq 'Done:' "${output}"; then
  echo "failed setup printed the success summary" >&2
  exit 1
fi
set +e
run_setup "https://new-gateway.example.test" "${second_key}" --verbose
failed_status=$?
set -e
test "${failed_status}" -eq 7
grep -Fxq 'Error: TEST_ERROR_LINE' "${output}"
grep -Fxq 'TEST_INFO_LINE configured' "${output}"
if grep -Fq 'SAIAI setup failed' "${output}"; then
  echo "--verbose setup printed the short-output hint" >&2
  exit 1
fi
unset SAIAI_TEST_EXIT

# A failed download: the short output still says how to see the steps.
export SAIAI_TEST_CURL_FAIL=1
if run_setup "https://new-gateway.example.test" "${second_key}"; then
  echo "setup succeeded without the release manifest" >&2
  exit 1
fi
unset SAIAI_TEST_CURL_FAIL
grep -Fq 'Run the same command with --verbose to see every step.' "${output}"
test ! -e "${invoked}"

# SAIAI_SKIP_START=1: the summary does not claim a running proxy. With the
# install directory on PATH the summary names saiai by name.
SAIAI_SKIP_START=1 SAIAI_TEST_PATH="${install_dir}:${fake_bin}:${PATH}" \
  run_setup "https://new-gateway.example.test" "${second_key}"
expected_output="$(printf '%s\n' \
  "TEST_WARNING_LINE" \
  "Done: Claude Code is set up for the SAIAI local proxy; setup did not start it." \
  "Next: saiai --environment claude start, then run claude" \
  "Check: saiai doctor claude    Remove: saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected SAIAI_SKIP_START=1 setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

manifest_before="$(grep -Fc '/manifest.json' "${curl_log}")"
run_setup init-codex "https://gateway.example.test/v1" "TEST_ONLY_CODEX_KEY" --websockets
mapfile -t codex_invocation <"${invoked}"
test "${codex_invocation[0]}" = "UPDATED=0"
test "${codex_invocation[1]}" = "CALL"
test "${codex_invocation[2]}" = "init-codex"
test "${codex_invocation[3]}" = "--brief"
test "${codex_invocation[4]}" = "https://gateway.example.test/v1"
test "${codex_invocation[5]}" = "TEST_ONLY_CODEX_KEY"
test "${codex_invocation[6]}" = "--websockets"
test "${#codex_invocation[@]}" -eq 7
expected_output="$(printf '%s\n' \
  "Add ${install_dir} to PATH when you want to run saiai directly." \
  "TEST_WARNING_LINE" \
  "Done: Codex is set up for the SAIAI local proxy." \
  "Next: run ${install_dir}/saiai codex" \
  "Check: ${install_dir}/saiai doctor codex    Remove: ${install_dir}/saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected default Codex setup output:" >&2
  cat "${output}" >&2
  exit 1
fi
SAIAI_SKIP_START=1 run_setup init-codex "https://gateway.example.test/v1" "TEST_ONLY_CODEX_KEY"
grep -Fxq 'Done: Codex is set up for the SAIAI local proxy; setup did not start it.' "${output}"
grep -Fxq "Next: run ${install_dir}/saiai codex" "${output}"
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq "$((manifest_before + 2))"
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1

# Antigravity Gateway mode: exact lowercase subcommand, --brief after subcommand,
# no secret leakage, no saved-config reuse, and mixed-case guard before curl/binary.
manifest_before="$(grep -Fc '/manifest.json' "${curl_log}")"
agy_key="TEST_ONLY_AGY_KEY_WITH_'_AND_SPACE"
run_setup init-antigravity "https://gateway.example.test" "${agy_key}" --replace
mapfile -t agy_invocation <"${invoked}"
test "${agy_invocation[0]}" = "UPDATED=0"
test "${agy_invocation[1]}" = "CALL"
test "${agy_invocation[2]}" = "init-antigravity"
test "${agy_invocation[3]}" = "--brief"
test "${agy_invocation[4]}" = "https://gateway.example.test"
test "${agy_invocation[5]}" = "${agy_key}"
test "${agy_invocation[6]}" = "--replace"
test "${#agy_invocation[@]}" -eq 7
if grep -Fq "${agy_key}" "${output}"; then
  echo "wrapper printed the Antigravity API key" >&2
  exit 1
fi
expected_output="$(printf '%s\n' \
  "Add ${install_dir} to PATH when you want to run saiai directly." \
  "TEST_WARNING_LINE" \
  "Done: Antigravity now goes through the SAIAI local proxy." \
  "Next: run agy (in a new terminal) or ${install_dir}/saiai agy" \
  "Check: ${install_dir}/saiai doctor antigravity    Disable: ${install_dir}/saiai agy logout    Remove all: ${install_dir}/saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected default Antigravity setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

run_setup init-antigravity "https://gateway.example.test" "${agy_key}" --verbose
mapfile -t agy_verbose_invocation <"${invoked}"
test "${agy_verbose_invocation[2]}" = "init-antigravity"
test "${agy_verbose_invocation[3]}" = "https://gateway.example.test"
test "${agy_verbose_invocation[4]}" = "${agy_key}"
test "${#agy_verbose_invocation[@]}" -eq 5
grep -Fxq 'TEST_INFO_LINE configured' "${output}"
if grep -Fq 'Done:' "${output}"; then
  echo "--verbose Antigravity setup printed the short summary" >&2
  exit 1
fi

SAIAI_SETUP_VERBOSE=1 run_setup init-antigravity "https://gateway.example.test" "${agy_key}"
mapfile -t agy_env_verbose <"${invoked}"
test "${agy_env_verbose[2]}" = "init-antigravity"
test "${agy_env_verbose[3]}" = "https://gateway.example.test"
grep -Fxq 'Checking SAIAI client release metadata...' "${output}"

SAIAI_SKIP_START=1 SAIAI_TEST_PATH="${install_dir}:${fake_bin}:${PATH}" \
  run_setup init-antigravity "https://gateway.example.test" "${agy_key}"
expected_output="$(printf '%s\n' \
  "TEST_WARNING_LINE" \
  "Done: Antigravity is set up for the SAIAI local proxy; setup did not start it." \
  "Next: saiai --environment default start, then run agy (in a new terminal) or saiai agy" \
  "Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected SAIAI_SKIP_START=1 Antigravity setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

# Named/equals forms and swapped order for init-antigravity.
run_setup init-antigravity --api-key="${agy_key}" --base-url "https://gateway.example.test"
mapfile -t agy_named <"${invoked}"
test "${agy_named[*]:2}" = "init-antigravity --brief --api-key=${agy_key} --base-url https://gateway.example.test"
run_setup init-antigravity --base-url="https://gateway.example.test" --api-key "${agy_key}"
mapfile -t agy_named <"${invoked}"
test "${agy_named[*]:2}" = "init-antigravity --brief --base-url=https://gateway.example.test --api-key ${agy_key}"

# Dangling --api-key and --base-url stay errors for init-antigravity.
for opt in --api-key --base-url; do
  set +e; run_setup init-antigravity "https://gateway.example.test" "${opt}"; dangling_status=$?; set -e
  test "${dangling_status}" -eq 1
  grep -Fxq "Error: Missing value for ${opt}" "${output}"
  if grep -Fq 'Done:' "${output}"; then
    echo "init-antigravity with dangling ${opt} printed Done:" >&2
    exit 1
  fi
done
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq "$((manifest_before + 8))"
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1

# Bare init-antigravity never reuses saved config.json, even when present.
mkdir -p "${home}/.saiai"
printf '%s\n' '{"base_url":"https://reuse.example.test","api_key":"TEST_ONLY_NEVER_REUSE_AGY"}' >"${home}/.saiai/config.json"
curl_before="$(wc -l <"${curl_log}")"
set +e; run_setup init-antigravity; agy_bare_status=$?; set -e
test "${agy_bare_status}" -eq 2
test ! -e "${invoked}"
test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
grep -Fq 'Usage:' "${output}"

# Grok Gateway mode: exact lowercase subcommand, --brief after subcommand,
# no secret leakage, no saved-config reuse, and mixed-case guard.
manifest_before="$(grep -Fc '/manifest.json' "${curl_log}")"
grok_key="TEST_ONLY_GROK_KEY_WITH_'_AND_SPACE"
run_setup init-grok "https://gateway.example.test" "${grok_key}" --replace
mapfile -t grok_invocation <"${invoked}"
test "${grok_invocation[0]}" = "UPDATED=0"
test "${grok_invocation[1]}" = "CALL"
test "${grok_invocation[2]}" = "init-grok"
test "${grok_invocation[3]}" = "--brief"
test "${grok_invocation[4]}" = "https://gateway.example.test"
test "${grok_invocation[5]}" = "${grok_key}"
test "${grok_invocation[6]}" = "--replace"
test "${#grok_invocation[@]}" -eq 7
if grep -Fq "${grok_key}" "${output}"; then
  echo "wrapper printed the Grok API key" >&2
  exit 1
fi
expected_output="$(printf '%s\n' \
  "Add ${install_dir} to PATH when you want to run saiai directly." \
  "TEST_WARNING_LINE" \
  "Done: Grok now goes through the SAIAI local proxy." \
  "Next: run grok (in a new terminal) or ${install_dir}/saiai grok" \
  "Check: ${install_dir}/saiai doctor grok    Disable: ${install_dir}/saiai grok logout    Remove all: ${install_dir}/saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected default Grok setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

run_setup init-grok "https://gateway.example.test" "${grok_key}" --verbose
mapfile -t grok_verbose_invocation <"${invoked}"
test "${grok_verbose_invocation[2]}" = "init-grok"
test "${grok_verbose_invocation[3]}" = "https://gateway.example.test"
test "${grok_verbose_invocation[4]}" = "${grok_key}"
test "${#grok_verbose_invocation[@]}" -eq 5
grep -Fxq 'TEST_INFO_LINE configured' "${output}"
if grep -Fq 'Done:' "${output}"; then
  echo "--verbose Grok setup printed the short summary" >&2
  exit 1
fi

SAIAI_SETUP_VERBOSE=1 run_setup init-grok "https://gateway.example.test" "${grok_key}"
mapfile -t grok_env_verbose <"${invoked}"
test "${grok_env_verbose[2]}" = "init-grok"
test "${grok_env_verbose[3]}" = "https://gateway.example.test"
grep -Fxq 'Checking SAIAI client release metadata...' "${output}"

SAIAI_SKIP_START=1 SAIAI_TEST_PATH="${install_dir}:${fake_bin}:${PATH}" \
  run_setup init-grok "https://gateway.example.test" "${grok_key}"
expected_output="$(printf '%s\n' \
  "TEST_WARNING_LINE" \
  "Done: Grok is set up for the SAIAI local proxy; setup did not start it." \
  "Next: saiai --environment default start, then run grok (in a new terminal) or saiai grok" \
  "Check: saiai doctor grok    Disable: saiai grok logout    Remove all: saiai uninstall")"
if [ "$(cat "${output}")" != "${expected_output}" ]; then
  echo "unexpected SAIAI_SKIP_START=1 Grok setup output:" >&2
  cat "${output}" >&2
  exit 1
fi

run_setup init-grok --api-key="${grok_key}" --base-url "https://gateway.example.test"
mapfile -t grok_named <"${invoked}"
test "${grok_named[*]:2}" = "init-grok --brief --api-key=${grok_key} --base-url https://gateway.example.test"
run_setup init-grok --base-url="https://gateway.example.test" --api-key "${grok_key}"
mapfile -t grok_named <"${invoked}"
test "${grok_named[*]:2}" = "init-grok --brief --base-url=https://gateway.example.test --api-key ${grok_key}"

for opt in --api-key --base-url; do
  set +e; run_setup init-grok "https://gateway.example.test" "${opt}"; dangling_status=$?; set -e
  test "${dangling_status}" -eq 1
  grep -Fxq "Error: Missing value for ${opt}" "${output}"
  if grep -Fq 'Done:' "${output}"; then
    echo "init-grok with dangling ${opt} printed Done:" >&2
    exit 1
  fi
done
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq "$((manifest_before + 8))"
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1

curl_before="$(wc -l <"${curl_log}")"
set +e; run_setup init-grok; grok_bare_status=$?; set -e
test "${grok_bare_status}" -eq 2
test ! -e "${invoked}"
test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
grep -Fq 'Usage:' "${output}"

# Mixed-case init-antigravity, init-grok, and init-codex are refused immediately before curl/binary
# (including with leading or trailing --verbose) without echoing secrets.
for mixed in Init-Antigravity INIT-ANTIGRAVITY init-Antigravity Init-Grok INIT-GROK init-Grok Init-Codex INIT-CODEX init-Codex; do
  for mode in plain leading_verbose trailing_verbose; do
    canary="TEST_ONLY_CANARY_MIXED_${mixed}_${mode}"
    curl_before="$(wc -l <"${curl_log}")"
    set +e
    case "${mode}" in
      plain) run_setup "${mixed}" "https://gateway.example.test" "${canary}" ;;
      leading_verbose) run_setup --verbose "${mixed}" "https://gateway.example.test" "${canary}" ;;
      trailing_verbose) run_setup "${mixed}" "https://gateway.example.test" "${canary}" --verbose ;;
    esac
    mixed_status=$?
    set -e
    test "${mixed_status}" -eq 2
    test ! -e "${invoked}"
    test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
    grep -Fq 'Usage:' "${output}"
    if grep -Fq "${canary}" "${output}"; then
      echo "mixed-case ${mixed} (${mode}) leaked secret canary in output" >&2
      exit 1
    fi
  done
done

mkdir -p "${home}/.saiai"
printf '%s\n' '{"base_url":"https://reuse.example.test","api_key":"TEST_ONLY_REUSED_CODEX_KEY"}' >"${home}/.saiai/config.json"
manifest_before="$(grep -Fc '/manifest.json' "${curl_log}")"
run_setup init-codex
mapfile -t reused_invocation <"${invoked}"
test "${reused_invocation[0]}" = "UPDATED=0"
test "${reused_invocation[1]}" = "CALL"
test "${reused_invocation[2]}" = "init-codex"
test "${reused_invocation[3]}" = "--brief"
test "${reused_invocation[4]}" = "https://reuse.example.test"
test "${reused_invocation[5]}" = "TEST_ONLY_REUSED_CODEX_KEY"
test "${#reused_invocation[@]}" -eq 6
test "$(grep -Fc '/manifest.json' "${curl_log}")" -eq "$((manifest_before + 1))"
# The saved-config form takes --verbose too.
run_setup init-codex --verbose
mapfile -t reused_invocation <"${invoked}"
test "${reused_invocation[2]}" = "init-codex"
test "${reused_invocation[3]}" = "https://reuse.example.test"
test "${#reused_invocation[@]}" -eq 5
grep -Fxq 'TEST_INFO_LINE configured' "${output}"
test "$(grep -Fc '/saiai-linux-x86_64' "${curl_log}")" -eq 1

# macOS as root: refused before any download or client call.
root_bin="${temporary}/root-bin"
mkdir -p "${root_bin}"
printf '#!/usr/bin/env bash\necho 0\n' >"${root_bin}/id"
chmod +x "${root_bin}/id"
curl_calls_before="$(wc -l <"${curl_log}")"
if SAIAI_TEST_UNAME_S=Darwin SAIAI_TEST_UNAME_M=arm64 SAIAI_TEST_PATH="${root_bin}:${fake_bin}:${PATH}" \
  run_setup "https://gateway.example.test" "TEST_ONLY_ROOT_KEY"; then
  echo "setup ran as root on macOS" >&2
  exit 1
fi
grep -Fq 'Do not run SAIAI setup as root' "${output}"
test ! -e "${invoked}"
test "$(wc -l <"${curl_log}")" -eq "${curl_calls_before}"
# Linux root is unaffected by this check.
SAIAI_TEST_PATH="${root_bin}:${fake_bin}:${PATH}" run_setup "https://gateway.example.test" "TEST_ONLY_ROOT_KEY"
test -s "${invoked}"

# macOS without the Command Line Tools: /usr/bin/python3 is an installer stub
# and must not run. With Node available the wrapper uses Node.
real_node="$(command -v node)"
real_python="$(command -v python3)"
mac_bin="${temporary}/mac-bin"
mkdir -p "${mac_bin}"
for tool in bash env awk sed sha256sum wc tr mktemp mkdir cp mv chmod rm cat grep; do
  ln -s "$(command -v "${tool}")" "${mac_bin}/${tool}"
done
ln -s "${fake_bin}/uname" "${mac_bin}/uname"
ln -s "${fake_bin}/curl" "${mac_bin}/curl"
printf '#!/usr/bin/env bash\nexit 2\n' >"${mac_bin}/xcode-select"
chmod +x "${mac_bin}/xcode-select"
node_log="${temporary}/node-log"
printf '#!/usr/bin/env bash\necho node >>"%s"\nexec "%s" "$@"\n' "${node_log}" "${real_node}" >"${mac_bin}/node"
chmod +x "${mac_bin}/node"
# The PATH below resolves python3 to /usr/bin/python3, standing in for the stub.
test -x /usr/bin/python3
export SAIAI_TEST_UNAME_S=Darwin SAIAI_TEST_UNAME_M=arm64
SAIAI_TEST_PATH="${mac_bin}:/usr/bin" run_setup init-codex "https://mac.example.test/v1" "TEST_ONLY_MAC_KEY"
test -s "${node_log}"
mapfile -t mac_node_invocation <"${invoked}"
test "${mac_node_invocation[2]}" = "init-codex"
test "${mac_node_invocation[3]}" = "--brief"
test "${mac_node_invocation[4]}" = "https://mac.example.test/v1"

# macOS with neither a usable Python nor Node: plutil reads the manifest and
# the saved config. The fake plutil mirrors `plutil -extract KEY raw -o - FILE`.
rm -f "${mac_bin}/node"
cat >"${mac_bin}/plutil" <<SH
#!/usr/bin/env bash
exec "${real_python}" -I - "\$@" <<'PY'
import json, sys
args = sys.argv[1:]
if args[0] == "-convert":
    assert args[1:4] == ["json", "-o", "/dev/null"], args
    try:
        json.load(open(args[4]))
    except ValueError:
        sys.exit(1)
    sys.exit(0)
if args[0] == "-type":
    path = args[2]
else:
    assert args[0] == "-extract" and args[2] == "raw" and args[3:5] == ["-o", "-"], args
    path = args[5]
value = json.load(open(path))
for part in args[1].split("."):
    if not isinstance(value, dict) or part not in value:
        print(path + ": Could not extract value, error: No value at that key path")
        sys.exit(1)
    value = value[part]
if args[0] == "-type":
    kinds = [(bool, "bool"), (int, "integer"), (float, "float"), (str, "string"), (dict, "dictionary"), (list, "array")]
    print(next(name for kind, name in kinds if isinstance(value, kind)))
elif isinstance(value, bool):
    print("true" if value else "false")
elif isinstance(value, (dict, list)):
    print("\n".join(value))
else:
    print(value)
PY
SH
chmod +x "${mac_bin}/plutil"
plutil_path="${mac_bin}"
if PATH="${plutil_path}" command -v node >/dev/null || PATH="${plutil_path}" command -v python3 >/dev/null; then
  echo "test PATH still exposes node or python3" >&2
  exit 1
fi
printf '%s\n' '{"base_url":"https://plutil.example.test","api_key":"TEST_ONLY_PLUTIL_KEY"}' >"${home}/.saiai/config.json"
SAIAI_TEST_PATH="${plutil_path}" run_setup init-codex
mapfile -t plutil_invocation <"${invoked}"
test "${plutil_invocation[2]}" = "init-codex"
test "${plutil_invocation[3]}" = "--brief"
test "${plutil_invocation[4]}" = "https://plutil.example.test"
test "${plutil_invocation[5]}" = "TEST_ONLY_PLUTIL_KEY"
test "${#plutil_invocation[@]}" -eq 6

# plutil rejects a bad manifest the same way Python and Node do.
cp "${fixtures}/manifest.json" "${temporary}/manifest.good"
sed -i 's/"local-proxy"/"other"/' "${fixtures}/manifest.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "plutil path accepted a non-local-proxy manifest" >&2
  exit 1
fi
grep -Fq 'release is not a SAIAI local-proxy client' "${output}"
cp "${temporary}/manifest.good" "${fixtures}/manifest.json"
sed -i 's/"saiai-macos-aarch64":{"sha256":"[0-9a-f]*"/"saiai-macos-aarch64":{"sha256":"bad"/' "${fixtures}/manifest.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "plutil path accepted an invalid sha256" >&2
  exit 1
fi
grep -Fq 'manifest sha256 is invalid for saiai-macos-aarch64' "${output}"
cp "${temporary}/manifest.good" "${fixtures}/manifest.json"
sed -i 's/"saiai-macos-aarch64":{"sha256":"\([0-9a-f]*\)","size":\([0-9]*\)/"saiai-macos-aarch64":{"sha256":"\1","size":"\2"/' "${fixtures}/manifest.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "plutil path accepted a string size" >&2
  exit 1
fi
grep -Fq 'manifest size is invalid for saiai-macos-aarch64' "${output}"
sed -i 's/"manifest_schema":1/"manifest_schema":"1"/' "${temporary}/manifest.good"
cp "${temporary}/manifest.good" "${fixtures}/manifest.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "plutil path accepted a string manifest schema" >&2
  exit 1
fi
grep -Fq 'unsupported SAIAI manifest schema' "${output}"
sed -i 's/"manifest_schema":"1"/"manifest_schema":1/; s/"saiai-macos-aarch64"/"saiai-macos-other"/' "${fixtures}/manifest.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "plutil path accepted a manifest without the asset" >&2
  exit 1
fi
grep -Fq 'manifest does not contain saiai-macos-aarch64' "${output}"
sed -i 's/"manifest_schema":"1"/"manifest_schema":1/' "${temporary}/manifest.good"
cp "${temporary}/manifest.good" "${fixtures}/manifest.json"
printf '{broken' >"${home}/.saiai/config.json"
if SAIAI_TEST_PATH="${plutil_path}" run_setup init-codex </dev/null; then
  echo "plutil path accepted a broken config" >&2
  exit 1
fi
grep -Fq "Could not read ${home}/.saiai/config.json." "${output}"
unset SAIAI_TEST_UNAME_S SAIAI_TEST_UNAME_M

before_invalid="$(wc -l <"${curl_log}")"
if run_setup "only-one-argument"; then
  echo "wrapper accepted a missing API key" >&2
  exit 1
fi
after_invalid="$(wc -l <"${curl_log}")"
test "${before_invalid}" -eq "${after_invalid}"
grep -Fq 'Usage:' "${output}"

for wrapper in setup.sh setup.ps1 setup.cmd; do
  test -s "${script_dir}/${wrapper}"
  grep -Fq 'https://api.saiai.top/saiai-cli' "${script_dir}/${wrapper}"
  grep -Fq 'local-proxy' "${script_dir}/${wrapper}"
  if grep -Fq 'bootstrap_schema_version' "${script_dir}/${wrapper}"; then
    echo "${wrapper} still depends on the withdrawn V2 bootstrap contract" >&2
    exit 1
  fi
done

grep -Fq 'installed_matches=1' "${script_dir}/setup.sh"
grep -Fq 'binary download skipped' "${script_dir}/setup.sh"
grep -Fq '$installedMatches' "${script_dir}/setup.ps1"
grep -Fq 'binary download skipped' "${script_dir}/setup.ps1"
grep -Fq 'INSTALLED_MATCHES=1' "${script_dir}/setup.cmd"
grep -Fq 'binary download skipped' "${script_dir}/setup.cmd"


# An interactive project setup must not silently reuse the default Key.
mkdir -p "${home}/.saiai"
printf '%s\n' '{"base_url":"https://default.example.test","api_key":"TEST_ONLY_DEFAULT_SCOPE_KEY"}' >"${home}/.saiai/config.json"
printf 'https://project.example.test\nTEST_ONLY_PROJECT_SCOPE_KEY\n' | \
  SAIAI_TEST_CODEX_HOME="${home}/project-codex" run_setup init-codex
mapfile -t project_invocation <"${invoked}"
test "${project_invocation[2]}" = "init-codex"
test "${project_invocation[3]}" = "--brief"
test "${project_invocation[4]}" = "https://project.example.test"
test "${project_invocation[5]}" = "TEST_ONLY_PROJECT_SCOPE_KEY"

if grep -Fq 'TEST_ONLY_DEFAULT_SCOPE_KEY' "${invoked}"; then
  echo "interactive project setup reused the default Key" >&2
  exit 1
fi

# No saved Key and nothing typed: say what is missing.
if SAIAI_TEST_CODEX_HOME="${home}/other-project-codex" run_setup init-codex </dev/null; then
  echo "interactive setup succeeded without input" >&2
  exit 1
fi
grep -Fq 'No SAIAI Gateway URL was entered' "${output}"
test ! -e "${invoked}"

# A trailing option without its value stays an error: --brief, added by the
# wrapper, never follows the user's arguments.
for form in init init-codex; do
  if [ "${form}" = init ]; then
    set +e; run_setup "https://gateway.example.test" --api-key; dangling_status=$?; set -e
    expected_call="init --brief https://gateway.example.test --api-key"
  else
    set +e; run_setup init-codex "https://gateway.example.test/v1" --api-key; dangling_status=$?; set -e
    expected_call="init-codex --brief https://gateway.example.test/v1 --api-key"
  fi
  test "${dangling_status}" -eq 1
  mapfile -t dangling_invocation <"${invoked}"
  test "${dangling_invocation[*]:2}" = "${expected_call}"
  grep -Fxq 'Error: Missing value for --api-key' "${output}"
  if grep -Fq 'Done:' "${output}"; then
    echo "setup with a dangling --api-key printed the success summary" >&2
    exit 1
  fi
done

# The value after --api-key / --base-url is passed on as given, even when it
# reads --verbose (and it does not turn on verbose output).
run_setup --base-url "--verbose" --api-key "--verbose"
mapfile -t role_invocation <"${invoked}"
test "${#role_invocation[@]}" -eq 8
test "${role_invocation[*]:2}" = "init --brief --base-url --verbose --api-key --verbose"
grep -Fq 'Done:' "${output}"
run_setup "https://gateway.example.test" --api-key "--verbose" --verbose
mapfile -t role_invocation <"${invoked}"
test "${role_invocation[*]:2}" = "init https://gateway.example.test --api-key --verbose"
grep -Fxq 'TEST_INFO_LINE configured' "${output}"

# SAIAI_SETUP_VERBOSE=1 is the same as --verbose.
SAIAI_SETUP_VERBOSE=1 run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
mapfile -t env_invocation <"${invoked}"
test "${env_invocation[*]:2}" = "init https://gateway.example.test TEST_ONLY_KEY"
grep -Fxq 'Checking SAIAI client release metadata...' "${output}"

# A failure before the release check (no temporary directory) also says how
# to see every step.
if TMPDIR="${temporary}/missing-tmp" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"; then
  echo "setup succeeded without a temporary directory" >&2
  exit 1
fi
grep -Fq 'Run the same command with --verbose to see every step.' "${output}"
test ! -e "${invoked}"

# An older saiai first on PATH: the summary names the installed program by
# its path.
older_bin="${temporary}/older-bin"
mkdir -p "${older_bin}"
printf '#!/usr/bin/env bash\nexit 0\n' >"${older_bin}/saiai"
chmod +x "${older_bin}/saiai"
SAIAI_TEST_PATH="${older_bin}:${install_dir}:${fake_bin}:${PATH}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
grep -Fxq "Check: ${install_dir}/saiai doctor claude    Remove: ${install_dir}/saiai uninstall" "${output}"

# --verbose is not an uninstall option: refused before anything runs.
curl_before="$(wc -l <"${curl_log}")"
if run_setup --verbose uninstall --yes; then
  echo "wrapper ran --verbose uninstall" >&2
  exit 1
fi
test ! -e "${invoked}"
test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
grep -Fq 'Usage:' "${output}"

# Uninstall: the wrapper only selects a capable native executor.
curl_before="$(wc -l <"${curl_log}")"
export SAIAI_TEST_EXIT=3
if run_setup uninstall --yes --forget-unknown-environments; then
  echo "wrapper did not pass the uninstall exit code through" >&2
  exit 1
fi
unset SAIAI_TEST_EXIT
mapfile -t uninstall_invocation <"${invoked}"
test "${uninstall_invocation[1]}" = "CALL"
test "${uninstall_invocation[2]}" = "uninstall"
test "${uninstall_invocation[3]}" = "--yes"
test "${uninstall_invocation[4]}" = "--forget-unknown-environments"
test "${#uninstall_invocation[@]}" -eq 5
test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
test -x "${install_dir}/saiai"

if run_setup uninstall --force; then
  echo "wrapper accepted an unknown uninstall option" >&2
  exit 1
fi
test ! -e "${invoked}"
grep -Fq 'uninstall [--yes] [--dry-run] [--forget-unknown-environments]' "${output}"

# An installed client that does not know a requested option is not chosen.
printf '#!/usr/bin/env bash\nfor a in "$@"; do [ "$a" = --forget-unknown-environments ] && exit 1; done\nprintf "SAIAI uninstall plan\\n"\n' >"${install_dir}/saiai"
chmod +x "${install_dir}/saiai"
curl_before="$(wc -l <"${curl_log}")"
run_setup uninstall --yes --forget-unknown-environments
mapfile -t option_invocation <"${invoked}"
test "${option_invocation[2]}" = "uninstall"
test "${option_invocation[4]}" = "--forget-unknown-environments"
test "$(wc -l <"${curl_log}")" -eq "$((curl_before + 2))"

# An installed client without uninstall support: use a verified temporary copy.
curl_before="$(wc -l <"${curl_log}")"
printf '#!/usr/bin/env bash\necho "Unknown command: $1" >&2\nexit 1\n' >"${install_dir}/saiai"
cp "${install_dir}/saiai" "${temporary}/old-client"
run_setup uninstall --dry-run
mapfile -t temporary_invocation <"${invoked}"
test "${temporary_invocation[2]}" = "uninstall"
test "${temporary_invocation[3]}" = "--dry-run"
test "$(wc -l <"${curl_log}")" -eq "$((curl_before + 2))"
cmp -s "${install_dir}/saiai" "${temporary}/old-client"

export SAIAI_TEST_CURL_FAIL=1
if run_setup uninstall --yes; then
  echo "wrapper reported success without an uninstall executor" >&2
  exit 1
fi
unset SAIAI_TEST_CURL_FAIL
test ! -e "${invoked}"
grep -Fq 'Could not download a SAIAI client that supports uninstall' "${output}"
cmp -s "${install_dir}/saiai" "${temporary}/old-client"

# A capable client found only on PATH, outside the redirected HOME and
# SAIAI_INSTALL_DIR, stands for the account's real install: never run, not
# even for the dry-run probe.
outside_bin="${temporary}/outside-bin"
outside_log="${temporary}/outside-invoked"
mkdir -p "${outside_bin}"
printf '#!/usr/bin/env bash\nprintf "%%s\\n" "$*" >>"%s"\nprintf "SAIAI uninstall plan\\n"\n' "${outside_log}" >"${outside_bin}/saiai"
chmod +x "${outside_bin}/saiai"
export SAIAI_TEST_CURL_FAIL=1
if SAIAI_TEST_PATH="${outside_bin}:${fake_bin}:${PATH}" run_setup uninstall --yes; then
  echo "wrapper used a client from PATH outside the redirected HOME" >&2
  exit 1
fi
unset SAIAI_TEST_CURL_FAIL
test ! -e "${outside_log}"
test ! -e "${invoked}"
grep -Fq "Not using ${outside_bin}/saiai from PATH: HOME or SAIAI_INSTALL_DIR is overridden" "${output}"
grep -Fq 'Could not download a SAIAI client that supports uninstall' "${output}"
test -x "${outside_bin}/saiai"
# The same with only HOME redirected (empty SAIAI_INSTALL_DIR means unset).
export SAIAI_TEST_CURL_FAIL=1
if SAIAI_TEST_INSTALL_DIR="" SAIAI_TEST_PATH="${outside_bin}:${fake_bin}:${PATH}" run_setup uninstall --yes; then
  echo "wrapper used a client from PATH with only HOME redirected" >&2
  exit 1
fi
unset SAIAI_TEST_CURL_FAIL
test ! -e "${outside_log}"
test ! -e "${invoked}"
grep -Fq "Not using ${outside_bin}/saiai from PATH: HOME or SAIAI_INSTALL_DIR is overridden" "${output}"

# SAIAI_INSTALL_DIR follows `saiai uninstall`'s rule (kernel src/uninstall.rs
# explicit_install_dir_ok, src/lib.rs env_dir_override): a value it would
# refuse is refused by setup and by uninstall, before any download or client
# run (exit 2); one it accepts installs there; only whitespace is unset.
rm -f "${install_dir}/saiai"
for refused in "relative" "./install" "../install" "." ".." "~/install" "C:\\install" \
  "/opt/../install" "${temporary}/a/.." "${temporary}/a/../install" "/.." "${temporary}//../install" \
  " ${temporary}/install"; do
  for form in setup uninstall; do
    curl_before="$(wc -l <"${curl_log}")"
    set +e
    if [ "${form}" = setup ]; then
      SAIAI_TEST_INSTALL_DIR="${refused}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
    else
      SAIAI_TEST_INSTALL_DIR="${refused}" run_setup uninstall --yes
    fi
    refused_status=$?
    set -e
    if [ "${refused_status}" -ne 2 ] ||
      ! grep -Fxq "SAIAI_INSTALL_DIR must be an absolute path without \`..\` components, got ${refused}; nothing was changed." "${output}"; then
      echo "${form} did not refuse SAIAI_INSTALL_DIR=${refused} (exit ${refused_status}):" >&2
      cat "${output}" >&2
      exit 1
    fi
    test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
    test ! -e "${invoked}"
  done
done
test ! -e "${install_dir}/saiai"
for accepted in "${temporary}/accepted/./a" "${temporary}/accepted/..b" "${temporary}/accepted/b.." \
  "${temporary}/accepted/..." "${temporary}//accepted/c/" "${temporary}/accepted/d "; do
  SAIAI_TEST_INSTALL_DIR="${accepted}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
  test -x "${accepted}/saiai"
  SAIAI_TEST_INSTALL_DIR="${accepted}" run_setup uninstall --dry-run
  mapfile -t accepted_invocation <"${invoked}"
  test "${accepted_invocation[*]:2}" = "uninstall --dry-run"
done
# Only ASCII whitespace is blank, read as bytes whatever the locale: a value
# of non-ASCII spaces (U+3000, U+00A0, U+0085) or of bytes that are not
# UTF-8 (EUC-JP's full-width space \xA1\xA1) is refused like any relative
# path, in a UTF-8 locale too (where Bash counts U+3000 as a space).
utf8_locale=""
if locale -a 2>/dev/null | grep -Eqix 'C\.utf-?8'; then
  utf8_locale="$(locale -a | grep -Eix 'C\.utf-?8' | sed -n 1p)"
fi
for refused in $'\xa1\xa1' $'\xe3\x80\x80' $'\xc2\xa0' $'\xc2\x85' $' \xe3\x80\x80\t'; do
  for form in setup uninstall; do
    curl_before="$(wc -l <"${curl_log}")"
    set +e
    if [ "${form}" = setup ]; then
      LC_ALL="${utf8_locale:-C}" SAIAI_TEST_INSTALL_DIR="${refused}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
    else
      LC_ALL="${utf8_locale:-C}" SAIAI_TEST_INSTALL_DIR="${refused}" run_setup uninstall --yes
    fi
    refused_status=$?
    set -e
    if [ "${refused_status}" -ne 2 ] ||
      ! LC_ALL=C grep -Fxq "SAIAI_INSTALL_DIR must be an absolute path without \`..\` components, got ${refused}; nothing was changed." "${output}"; then
      echo "${form} did not refuse SAIAI_INSTALL_DIR=$(printf '%q' "${refused}") (exit ${refused_status}, locale ${utf8_locale:-C}):" >&2
      cat -v "${output}" >&2
      exit 1
    fi
    test "$(wc -l <"${curl_log}")" -eq "${curl_before}"
    test ! -e "${invoked}"
  done
done
# Only whitespace: the default directory, as the native client reads it.
for unset_value in " " "$(printf '\t \t')"; do
  rm -rf "${home}/.local/bin"
  SAIAI_TEST_INSTALL_DIR="${unset_value}" run_setup "https://gateway.example.test" "TEST_ONLY_KEY"
  test -x "${home}/.local/bin/saiai"
  SAIAI_TEST_INSTALL_DIR="${unset_value}" run_setup uninstall --dry-run
  mapfile -t unset_invocation <"${invoked}"
  test "${unset_invocation[*]:2}" = "uninstall --dry-run"
done

if [ -e "${path_guard_log}" ]; then
  echo "the wrapper ran a SAIAI client found on PATH:" >&2
  cat "${path_guard_log}" >&2
  exit 1
fi

echo "SAIAI local-proxy wrapper checks passed"
