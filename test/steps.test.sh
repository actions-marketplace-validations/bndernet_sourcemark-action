#!/usr/bin/env bash
# Tests of the shell steps with a stub scanner: mode decisions, flags built from the inputs, token handling and the
# mapping of exit codes. No network except resolve's optional read of LATEST (a failure there is tolerated).
#   test/steps.test.sh
# Each check passes the status of a condition as "$(condition; echo $?)", on purpose right after the command it tests.
# shellcheck disable=SC2181,SC2319
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0 count=0

check() { # name, condition result
  count=$((count + 1))
  if [ "$2" = 0 ]; then echo "ok   $1"; else echo "FAIL $1"; failures=$((failures + 1)); fi
}
contains() { grep -qxF -- "$2" "$1"; }

fresh_env() {
  rm -rf "$work/case" && mkdir -p "$work/case/out" "$work/case/ws/app" "$work/case/bin"
  export GITHUB_OUTPUT=$work/case/output GITHUB_WORKSPACE=$work/case/ws RUNNER_TEMP=$work/case HOME=$work/case
  export GITHUB_JOB=privacy GITHUB_REPOSITORY=me/app GITHUB_EVENT_NAME=push
  : >"$GITHUB_OUTPUT"
  unset INPUT_TOKEN INPUT_PR_TOKEN SM_TOKEN_SOURCE SM_FAIL_ON INPUT_GATE_ON STUB_EXIT SOURCEMARK_INGEST_TOKEN PRIVACY_SCANNER_INGEST_TOKEN EVENT_HEAD_REPO INPUT_FAIL_ON INPUT_MANIFEST INPUT_INCLUDE \
    INPUT_EXCLUDE INPUT_LANGUAGES INPUT_INCLUDE_TESTS INPUT_ARGS INPUT_UPLOAD_SNIPPETS INPUT_REQUIRE_MANIFEST INPUT_API_BASE \
    INPUT_ARTIFACT_NAME INPUT_COMMENT_ID 2>/dev/null || true
  export INPUT_MODE=auto INPUT_VERSION=0.1.20261212074842 INPUT_PATH=. INPUT_BASE_URL=https://127.0.0.1:9/scanner
}
output() { sed -n "s/^$1=//p" "$GITHUB_OUTPUT" | tail -1; }

stub() { # a scanner that records its arguments and the token it saw
  cat >"$work/case/bin/sourcemark" <<'EOF'
#!/usr/bin/env bash
if [ "$1" = explain ]; then
  while [ $# -gt 0 ]; do [ "$1" = --output ] && echo '{"summary":{"findings":0}}' >"$2"; shift; done
  exit 0
fi
printf '%s\n' "$@" >"$STUB_ARGS"
printf '%s' "${SOURCEMARK_INGEST_TOKEN-<unset>}" >"$STUB_TOKEN"
pwd >"$STUB_CWD"
for a in "$@"; do case "$prev" in --output | --scan-report-file) echo '{}' >"$a" ;; esac; prev=$a; done
exit "${STUB_EXIT:-0}"
EOF
  chmod +x "$work/case/bin/sourcemark"
  export PATH="$work/case/bin:$PATH" STUB_ARGS=$work/case/args STUB_TOKEN=$work/case/token STUB_CWD=$work/case/cwd
}

# ---- resolve ---------------------------------------------------------------------------------------------
fresh_env
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "auto without a key on a push fails" "$([ $? -ne 0 ] && grep -q 'No scanner key' "$work/log"; echo $?)"

fresh_env
export GITHUB_EVENT_NAME=pull_request EVENT_HEAD_REPO=someone/fork
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "auto without a key on a fork pull request scans locally" "$([ "$(output mode)" = scan ] && grep -q 'from a fork' "$work/log"; echo $?)"

fresh_env
export GITHUB_EVENT_NAME=pull_request EVENT_HEAD_REPO=me/app
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "auto without a key on a same-repo pull request fails" "$([ $? -ne 0 ]; echo $?)"

fresh_env
export INPUT_TOKEN=smk1.w.s.secret
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "auto with a key runs and masks it" "$([ "$(output mode)" = run ] && grep -qxF '::add-mask::smk1.w.s.secret' "$work/log"; echo $?)"

fresh_env
export SOURCEMARK_INGEST_TOKEN=smk1.from.env.secret
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "the key may come from the environment" "$([ "$(output mode)" = run ]; echo $?)"

fresh_env
export INPUT_MODE=run
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "mode run without a key fails" "$([ $? -ne 0 ]; echo $?)"

fresh_env
export INPUT_MODE=scan INPUT_VERSION=1.2
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "an invalid version is refused" "$([ $? -ne 0 ] && grep -q 'version must look like' "$work/log"; echo $?)"

fresh_env
export INPUT_MODE=scan INPUT_BASE_URL=http://cdn.bnder.net/scanner
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "a plain-http base URL is refused" "$([ $? -ne 0 ]; echo $?)"

fresh_env
export INPUT_MODE=scan INPUT_PATH=missing
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "a missing path is refused" "$([ $? -ne 0 ] && grep -q 'actions/checkout' "$work/log"; echo $?)"

fresh_env
export INPUT_MODE=scan INPUT_PATH=app
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "names and folders for a sub path" "$([ "$(output path)" = app ] && [ "$(output artifact-name)" = sourcemark-privacy-app ] \
  && [ "$(output comment-id)" = privacy-app ] && [ "$(output cache-key)" = "sourcemark-0.1.20261212074842-$(output platform)" ] \
  && [ "$(output install-dir)" = "$HOME/.local/share/sourcemark/0.1.20261212074842" ] && [ -d "$(output out-dir)" ]; echo $?)"

fresh_env
export INPUT_MODE=scan INPUT_ARTIFACT_NAME=custom INPUT_COMMENT_ID=web
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "artifact name and comment id can be set" "$([ "$(output artifact-name)" = custom ] && [ "$(output comment-id)" = web ]; echo $?)"

fresh_env
export INPUT_TOKEN=smk1.main.key.secret INPUT_PR_TOKEN=smk1.pr.key.secret GITHUB_EVENT_NAME=pull_request EVENT_HEAD_REPO=me/app
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "pull requests use the pull request access" "$([ "$(output token-source)" = pull-request-token ] && [ "$(output mode)" = run ] \
  && grep -qxF '::add-mask::smk1.pr.key.secret' "$work/log" && grep -qxF '::add-mask::smk1.main.key.secret' "$work/log"; echo $?)"

fresh_env
export INPUT_TOKEN=smk1.main.key.secret INPUT_PR_TOKEN=smk1.pr.key.secret
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "pushes use the default-branch access" "$([ "$(output token-source)" = token ]; echo $?)"

fresh_env
export INPUT_TOKEN=smk1.main.key.secret GITHUB_EVENT_NAME=pull_request EVENT_HEAD_REPO=me/app
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "a pull request with only the default key gets a notice" "$([ "$(output token-source)" = token ] && grep -q 'pass it as pull-request-token' "$work/log"; echo $?)"

fresh_env
export INPUT_TOKEN=k INPUT_FAIL_ON='new-personal-field,new-entity-with-personal-field, write-coverage-under=medium'
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "gate-on pull-request: a push keeps only the gates without manifest" "$([ "$(output fail-on)" = write-coverage-under=medium ] \
  && [ "$(output gates-deferred)" = new-personal-field,new-entity-with-personal-field ]; echo $?)"

fresh_env
export INPUT_TOKEN=k INPUT_FAIL_ON='new-personal-field,new-entity-with-personal-field' GITHUB_EVENT_NAME=pull_request EVENT_HEAD_REPO=me/app
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "gate-on pull-request: a pull request keeps every gate" "$([ "$(output fail-on)" = new-personal-field,new-entity-with-personal-field ] && [ -z "$(output gates-deferred)" ]; echo $?)"

fresh_env
export INPUT_TOKEN=k INPUT_FAIL_ON='new-personal-field' INPUT_GATE_ON=always
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "gate-on always: a push keeps every gate" "$([ "$(output fail-on)" = new-personal-field ]; echo $?)"

fresh_env
export INPUT_TOKEN=k INPUT_GATE_ON=sometimes
"$here/scripts/resolve.sh" >"$work/log" 2>&1
check "an unknown gate-on is refused" "$([ $? -ne 0 ]; echo $?)"

# ---- scan ------------------------------------------------------------------------------------------------
fresh_env; stub
export SM_MODE=run SM_ROOT=$GITHUB_WORKSPACE/app SM_OUT=$work/case/out SM_COMMIT=abc123 INPUT_TOKEN=smk1.w.s.secret SM_TOKEN_SOURCE=token
export INPUT_MANIFEST=auto SM_FAIL_ON=$'new-personal-field,\n schema-partial=fixable' INPUT_INCLUDE=$'apps/web\npackages/db' \
  INPUT_EXCLUDE='legacy, vendor' INPUT_LANGUAGES='typescript, python' INPUT_INCLUDE_TESTS=true INPUT_UPLOAD_SNIPPETS=true \
  INPUT_REQUIRE_MANIFEST=true INPUT_API_BASE=https://api.sourcemark.bnder.dev INPUT_ARGS="--scan-timeout 20m --exclude 'a b'"
"$here/scripts/scan.sh" >"$work/log" 2>&1
a=$work/case/args
check "run: command and fixed flags" "$(head -1 "$a" | grep -qx run && contains "$a" --manifest && contains "$a" auto \
  && contains "$a" "$SM_ROOT" && contains "$a" "$SM_OUT/drift.json" && contains "$a" "$SM_OUT/report.json" && contains "$a" abc123; echo $?)"
check "run: gates, lists and switches" "$(contains "$a" 'new-personal-field,schema-partial=fixable' && contains "$a" apps/web \
  && contains "$a" packages/db && contains "$a" legacy && contains "$a" vendor && contains "$a" 'typescript,python' \
  && contains "$a" --include-tests && contains "$a" --upload-snippets && contains "$a" --require-manifest \
  && contains "$a" https://api.sourcemark.bnder.dev; echo $?)"
check "run: extra args keep quoted words together" "$(contains "$a" --scan-timeout && contains "$a" 20m && contains "$a" 'a b'; echo $?)"
check "run: the key reaches the scanner by environment only" "$([ "$(cat "$work/case/token")" = smk1.w.s.secret ] && ! grep -q secret "$a"; echo $?)"
check "run: retry bundles land in the output folder" "$([ "$(cd "$(cat "$work/case/cwd")" && pwd -P)" = "$(cd "$SM_OUT" && pwd -P)" ]; echo $?)"
check "run: exit code and explanation recorded" "$([ "$(output exit-code)" = 0 ] && [ -s "$SM_OUT/explain.json" ] && [ -e "$SM_OUT/scanner.log" ]; echo $?)"

fresh_env; stub
export SM_MODE=scan SM_ROOT=$GITHUB_WORKSPACE SM_OUT=$work/case/out SOURCEMARK_INGEST_TOKEN=smk1.leak.me.secret INPUT_MANIFEST=auto \
  INPUT_REQUIRE_MANIFEST=true INPUT_UPLOAD_SNIPPETS=true STUB_EXIT=4
"$here/scripts/scan.sh" >"$work/log" 2>&1
a=$work/case/args
check "scan: local command, no manifest service, no upload flags" "$(head -1 "$a" | grep -qx scan && contains "$a" --output && ! contains "$a" --drift-output \
  && ! contains "$a" --manifest-file && ! contains "$a" --upload-snippets && ! contains "$a" --require-manifest && ! contains "$a" auto; echo $?)"
check "scan: the key is kept away from the scanner" "$([ "$(cat "$work/case/token")" = '<unset>' ]; echo $?)"
check "scan: require-manifest without a manifest warns" "$(grep -q 'manifest gates are not evaluated' "$work/log"; echo $?)"
check "scan: exit code 4 recorded, step itself succeeds" "$([ "$(output exit-code)" = 4 ]; echo $?)"

fresh_env; stub
echo '{}' >"$GITHUB_WORKSPACE/manifest.json"
export SM_MODE=scan SM_ROOT=$GITHUB_WORKSPACE SM_OUT=$work/case/out INPUT_MANIFEST=manifest.json INPUT_REQUIRE_MANIFEST=true
"$here/scripts/scan.sh" >"$work/log" 2>&1
a=$work/case/args
check "scan: a manifest file is read relative to the workspace" "$(contains "$a" --manifest-file && contains "$a" "$GITHUB_WORKSPACE/manifest.json" && contains "$a" --require-manifest; echo $?)"

fresh_env; stub
export SM_MODE=scan SM_ROOT=$GITHUB_WORKSPACE SM_OUT=$work/case/out INPUT_MANIFEST=nope.json
"$here/scripts/scan.sh" >"$work/log" 2>&1
check "scan: a missing manifest file is a usage error" "$([ "$(output exit-code)" = 2 ] && [ ! -e "$work/case/args" ]; echo $?)"

fresh_env; stub
export SM_MODE=run SM_ROOT=$GITHUB_WORKSPACE SM_OUT=$work/case/out INPUT_TOKEN=smk1.main.key.secret INPUT_PR_TOKEN=smk1.pr.key.secret \
  SM_TOKEN_SOURCE=pull-request-token
"$here/scripts/scan.sh" >"$work/log" 2>&1
check "run: the pull request access reaches the scanner on pull requests" "$([ "$(cat "$work/case/token")" = smk1.pr.key.secret ]; echo $?)"

# ---- result ----------------------------------------------------------------------------------------------
result() { SM_EXIT_CODE=$1 INPUT_FAIL_ON_INCOMPLETE=$2 INPUT_FAIL_JOB=$3 "$here/scripts/result.sh" >/dev/null 2>&1; echo $?; }
check "result: 0 passes" "$([ "$(result 0 true true)" = 0 ]; echo $?)"
check "result: 4 fails" "$([ "$(result 4 true true)" = 4 ]; echo $?)"
check "result: 4 with fail-job false passes" "$([ "$(result 4 true false)" = 0 ]; echo $?)"
check "result: 3 fails" "$([ "$(result 3 true true)" = 3 ]; echo $?)"
check "result: 3 with fail-on-incomplete false passes" "$([ "$(result 3 false true)" = 0 ]; echo $?)"
check "result: 1 fails even with fail-job false" "$([ "$(result 1 true false)" = 1 ]; echo $?)"
check "result: 2 fails" "$([ "$(result 2 true true)" = 2 ]; echo $?)"

echo "$((count - failures)) of $count passed"
[ "$failures" = 0 ]
