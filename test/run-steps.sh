#!/usr/bin/env bash
# Runs the action's shell steps in order, the way the composite runner does, outside GitHub Actions.
# The cache and artifact steps (actions/cache, actions/upload-artifact) are skipped.
#
#   test/run-steps.sh [KEY=VALUE ...]     inputs as INPUT_* variables, e.g. INPUT_MODE=scan INPUT_PATH=test/demo-repo
#
# Prints the step outputs, the job summary and the exit status of the Result step. Uses a throwaway HOME under
# $SM_TEST_DIR (default: a new temp folder), so nothing is installed into your own home.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
for assignment in "$@"; do export "${assignment?}"; done

work=${SM_TEST_DIR:-$(mktemp -d)}
mkdir -p "$work/home" "$work/tmp"
export HOME=$work/home RUNNER_TEMP=$work/tmp GITHUB_ACTION_PATH=$here
export GITHUB_WORKSPACE=${GITHUB_WORKSPACE:-$here} GITHUB_JOB=${GITHUB_JOB:-test} GITHUB_EVENT_NAME=${GITHUB_EVENT_NAME:-push}
export GITHUB_REPOSITORY=${GITHUB_REPOSITORY:-example/app}
export GITHUB_OUTPUT=$work/output GITHUB_STEP_SUMMARY=$work/summary.md GITHUB_PATH=$work/path
: >"$GITHUB_OUTPUT"; : >"$GITHUB_STEP_SUMMARY"; : >"$GITHUB_PATH"

: "${INPUT_MODE:=auto}" "${INPUT_VERSION:=latest}" "${INPUT_PATH:=.}" "${INPUT_BASE_URL:=https://cdn.bnder.net/scanner}"
: "${INPUT_FAIL_ON:=new-personal-field,new-entity-with-personal-field}" "${INPUT_MANIFEST:=auto}" "${INPUT_ANNOTATIONS:=drift}" "${INPUT_COMMENT:=false}"
export INPUT_MODE INPUT_VERSION INPUT_PATH INPUT_BASE_URL INPUT_FAIL_ON INPUT_MANIFEST INPUT_ANNOTATIONS INPUT_COMMENT

output() { sed -n "s/^$1=//p" "$GITHUB_OUTPUT" | tail -1; }

echo "== resolve"
"$here/scripts/resolve.sh" || { echo "resolve failed: $?"; exit 90; }

echo "== install"
SM_VERSION=$(output version) SM_BASE_URL=$INPUT_BASE_URL SM_INSTALL_DIR=$(output install-dir) SM_BIN_DIR=$(output bin-dir) \
  "$here/scripts/install.sh" || { echo "install failed: $?"; exit 91; }
PATH="$(cat "$GITHUB_PATH"):$PATH"

echo "== scan"
SM_MODE=$(output mode) SM_ROOT=$(output root) SM_OUT=$(output out-dir) SM_COMMIT=${SM_COMMIT:-} SM_FAIL_ON=$(output fail-on) \
  SM_TOKEN_SOURCE=$(output token-source) "$here/scripts/scan.sh"

echo "== report"
SM_MODE=$(output mode) SM_OUT=$(output out-dir) SM_PATH=$(output path) SM_VERSION=$(output version) SM_LATEST=$(output latest) \
  SM_EXIT_CODE=$(output exit-code) SM_FAIL_ON=$(output fail-on) SM_GATES_DEFERRED=$(output gates-deferred) SM_MODE_REASON=$(output mode-reason) SM_BASE_URL=$INPUT_BASE_URL \
  SM_COMMENT_ID=$(output comment-id) INPUT_SUMMARY=true node "$here/scripts/report.mjs"

echo "== result"
SM_EXIT_CODE=$(output exit-code) INPUT_FAIL_ON_INCOMPLETE=${INPUT_FAIL_ON_INCOMPLETE:-true} INPUT_FAIL_JOB=${INPUT_FAIL_JOB:-true} \
  "$here/scripts/result.sh"
result=$?

echo "== outputs"; cat "$GITHUB_OUTPUT"
echo "== files"; ls "$(output out-dir)"
echo "== summary"; cat "$GITHUB_STEP_SUMMARY"
echo "== result exit $result"
exit "$result"
