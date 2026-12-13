#!/usr/bin/env bash
# Decides the scanner version, the mode (run or scan), the folders and the names used by the later steps.
# Writes them to $GITHUB_OUTPUT. Reads only inputs and the GitHub context; the token is checked for presence and masked.
set -euo pipefail

say() { printf '%s\n' "$*"; }
fail() { say "::error title=Sourcemark::$*"; exit 1; }
out() { printf '%s=%s\n' "$1" "$2" >>"$GITHUB_OUTPUT"; }

is_pr=false
case "${GITHUB_EVENT_NAME:-}" in pull_request | pull_request_target | pull_request_review | pull_request_review_comment) is_pr=true ;; esac

# Which key: a "Pull request" access on pull requests (never registers fields), the default-branch access otherwise.
default_token=${INPUT_TOKEN:-}
if [ -z "$default_token" ]; then default_token=${SOURCEMARK_INGEST_TOKEN:-${PRIVACY_SCANNER_INGEST_TOKEN:-}}; fi
token='' token_source=none
if [ "$is_pr" = true ] && [ -n "${INPUT_PR_TOKEN:-}" ]; then
  token=$INPUT_PR_TOKEN token_source=pull-request-token
elif [ -n "$default_token" ]; then
  token=$default_token token_source=token
  if [ "$is_pr" = true ]; then
    say "::notice title=Sourcemark::This pull request uses the token input. If that key is a \"Default branch\" access, it registers the pull request's new fields in the data manifest as \"open\" before anyone reviewed them. Create a \"Pull request\" access in Sourcemark and pass it as pull-request-token."
  fi
fi
if [ -n "${INPUT_PR_TOKEN:-}" ]; then say "::add-mask::$INPUT_PR_TOKEN"; fi
if [ -n "$default_token" ]; then say "::add-mask::$default_token"; fi
if [ "${GITHUB_EVENT_NAME:-}" = pull_request_target ]; then
  say "::warning title=Sourcemark::pull_request_target runs with secrets in the context of the base branch. Check out and scan the pull request's code only if you trust it; the scanner reads code and never runs it, but your workflow's other steps might."
fi

# ---- platform -------------------------------------------------------------------------------------------
os=$(uname -s) arch=$(uname -m)
case "$os/$arch" in
  Linux/x86_64 | Linux/amd64) platform=linux-amd64 ;;
  Linux/aarch64 | Linux/arm64) platform=linux-arm64 ;;
  Darwin/arm64) platform=darwin-arm64 ;;
  Darwin/*) fail "macOS on Intel is not supported yet. Use runs-on: ubuntu-latest or macos-latest (Apple silicon)." ;;
  MINGW* | MSYS* | CYGWIN* | Windows*) fail "Windows runners are not supported. Use runs-on: ubuntu-latest; the scan result does not depend on the runner's OS." ;;
  *) fail "Unsupported runner platform $os/$arch. Supported: Linux x86-64 and arm64 (glibc), macOS on Apple silicon." ;;
esac
if [ "$os" = Linux ] && { [ -f /etc/alpine-release ] || ldd --version 2>&1 | grep -qi musl; }; then
  fail "This job runs in a musl (Alpine) container, which the scanner installer does not support. Run the job on the runner itself or in a Debian/Ubuntu image."
fi

# ---- mode -----------------------------------------------------------------------------------------------
mode=${INPUT_MODE:-auto} reason=
is_fork_pr=false
if [ "$is_pr" = true ] && [ -n "${EVENT_HEAD_REPO:-}" ] && [ "$EVENT_HEAD_REPO" != "${GITHUB_REPOSITORY:-}" ]; then is_fork_pr=true; fi
case "$mode" in
  auto)
    if [ -n "$token" ]; then
      mode=run reason="scanner key present"
    elif [ "$is_fork_pr" = true ]; then
      mode=scan reason="pull request from a fork: GitHub gives it no secrets, so the scan ran locally and nothing was uploaded"
      say "::notice title=Sourcemark::Pull request from a fork: scanning locally only (no scanner key available, nothing is uploaded)."
    else
      fail "No scanner key for this event. Create the repository secret SOURCEMARK_INGEST_TOKEN with a scanner key from Sourcemark (Set up the scanner) and pass it as token: \${{ secrets.SOURCEMARK_INGEST_TOKEN }} (and a pull request access as pull-request-token), or set mode: scan to analyse locally without uploading."
    fi ;;
  run)
    [ -n "$token" ] || fail "mode: run needs a scanner key (token, pull-request-token or SOURCEMARK_INGEST_TOKEN). Pull requests from forks get no secrets; use mode: auto to scan them locally."
    reason="mode: run" ;;
  scan) reason="mode: scan (local analysis, nothing uploaded)" ;;
  *) fail "mode must be auto, run or scan, not '$mode'." ;;
esac

# ---- gates ----------------------------------------------------------------------------------------------
# Design D10 of Sourcemark: a pull request run gates on drift; a default-branch run registers new fields as "open"
# and never fails on them. gate-on: always keeps every gate on every event.
fail_on='' deferred=''
set -f
for gate in $(printf '%s' "${INPUT_FAIL_ON:-}" | tr ',\n' '  '); do
  case "$gate" in
    new-personal-field | new-entity-with-personal-field | suggestion-changed)
      if [ "${INPUT_GATE_ON:-pull-request}" != always ] && [ "$is_pr" != true ]; then deferred=${deferred:+$deferred,}$gate; continue; fi ;;
  esac
  fail_on=${fail_on:+$fail_on,}$gate
done
set +f
case "${INPUT_GATE_ON:-pull-request}" in pull-request | always) ;; *) fail "gate-on must be pull-request or always, not '$INPUT_GATE_ON'." ;; esac

# ---- version --------------------------------------------------------------------------------------------
base_url=${INPUT_BASE_URL%/}
case "$base_url" in https://*) ;; *) fail "base-url must start with https://" ;; esac
valid_version() { printf '%s' "$1" | grep -Eq '^[0-9]+\.[0-9]+\.[0-9]+$'; }
latest=
fetch_latest() {
  curl -fsSL --proto '=https' --retry 3 --retry-delay 2 --max-time 20 "$base_url/LATEST" 2>/dev/null | sed -n '1{s/[[:space:]]*$//;p;}'
}
version=${INPUT_VERSION:-latest}
if [ "$version" = latest ]; then
  version=$(fetch_latest) || true
  valid_version "$version" || fail "Could not read the newest scanner version from $base_url/LATEST."
  latest=$version
else
  valid_version "$version" || fail "version must look like 0.1.20261212074842 or be 'latest', not '$version'."
  latest=$(fetch_latest) || true
  valid_version "${latest:-x}" || latest=
fi

# ---- folders and names ----------------------------------------------------------------------------------
workspace=${GITHUB_WORKSPACE:-$PWD}
path=${INPUT_PATH:-.}
case "$path" in /*) root=$path ;; *) root=$workspace/$path ;; esac
[ -d "$root" ] || fail "path '$path' is not a directory in the workspace. Did the job run actions/checkout first?"
root=$(cd "$root" && pwd -P)
ws_real=$(cd "$workspace" && pwd -P)
case "$root" in
  "$ws_real") rel=. ;;
  "$ws_real"/*) rel=${root#"$ws_real"/} ;;
  *) rel=$root ;;
esac

slug() { printf '%s' "$1" | tr -c 'A-Za-z0-9._-' '-' | sed -e 's/--*/-/g' -e 's/^-//' -e 's/-$//'; }
suffix=
if [ "$rel" != . ]; then suffix=-$(slug "$rel"); fi
artifact_name=${INPUT_ARTIFACT_NAME:-sourcemark-$(slug "${GITHUB_JOB:-scan}")$suffix}
comment_id=${INPUT_COMMENT_ID:-$(slug "${GITHUB_JOB:-scan}")$suffix}

home=${HOME:?HOME is not set}
install_dir=$home/.local/share/sourcemark/$version
bin_dir=$home/.local/bin
out_dir=$(mktemp -d "${RUNNER_TEMP:-${TMPDIR:-/tmp}}/sourcemark.XXXXXX")

out mode "$mode"
out token-source "$token_source"
out fail-on "$fail_on"
out gates-deferred "$deferred"
out mode-reason "$reason"
out version "$version"
out latest "$latest"
out platform "$platform"
out install-dir "$install_dir"
out bin-dir "$bin_dir"
out cache-key "sourcemark-$version-$platform"
out root "$root"
out path "$rel"
out out-dir "$out_dir"
out artifact-name "$artifact_name"
out comment-id "$comment_id"

say "Sourcemark scanner $version ($platform), mode $mode: $reason; key: $token_source; gates: ${fail_on:-none}"
if [ -n "$latest" ] && [ "$latest" != "$version" ]; then
  say "::notice title=Sourcemark::Scanner $latest is available (this job pins $version). Update the version input when you are ready."
fi
