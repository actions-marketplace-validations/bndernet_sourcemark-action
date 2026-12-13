#!/usr/bin/env bash
# Runs the scanner (run or scan) with the flags built from the inputs, keeps its log, writes the explanation used by
# the summary and records the exit status. The step itself never fails: the Result step decides that after the summary
# and the artifact upload.
set -uo pipefail

: "${SM_MODE:?}" "${SM_ROOT:?}" "${SM_OUT:?}"
bin=$(command -v sourcemark || true)
[ -n "$bin" ] || bin=$HOME/.local/bin/sourcemark

args=()
split_list() { # one item per line or comma separated -> lines, trimmed, empty dropped
  printf '%s\n' "$1" | tr ',' '\n' | sed -e 's/^[[:space:]]*//' -e 's/[[:space:]]*$//' | grep -v '^$' || true
}
is_true() { case "$1" in true | True | TRUE | 1 | yes) return 0 ;; *) return 1 ;; esac; }
abs_path() { case "$1" in /*) printf '%s' "$1" ;; *) printf '%s/%s' "${GITHUB_WORKSPACE:-$PWD}" "$1" ;; esac; }

manifest=${INPUT_MANIFEST:-auto}
manifest_source=none
case "$manifest" in
  auto)
    if [ "$SM_MODE" = run ]; then args+=(--manifest auto); manifest_source=service; fi ;;
  off | '') args+=(--manifest off) ;;
  *)
    file=$(abs_path "$manifest")
    if [ ! -f "$file" ]; then
      echo "::error title=Sourcemark::manifest file '$manifest' does not exist."
      echo "exit-code=2" >>"$GITHUB_OUTPUT"
      exit 0
    fi
    args+=(--manifest-file "$file"); manifest_source='file' ;;
esac

args+=(--root "$SM_ROOT")
# The drift report needs a manifest source (the scanner refuses --drift-output without one).
if [ "$manifest_source" != none ]; then args+=(--drift-output "$SM_OUT/drift.json"); fi
if [ "$SM_MODE" = run ]; then
  command=run
  args+=(--scan-report-file "$SM_OUT/report.json")
  if [ -n "${SM_COMMIT:-}" ]; then args+=(--commit "$SM_COMMIT"); fi
  if is_true "${INPUT_UPLOAD_SNIPPETS:-false}"; then args+=(--upload-snippets); fi
  if [ -n "${INPUT_API_BASE:-}" ]; then args+=(--api-base "$INPUT_API_BASE"); fi
else
  command=scan
  args+=(--output "$SM_OUT/report.json")
  if is_true "${INPUT_UPLOAD_SNIPPETS:-false}"; then
    echo "::notice title=Sourcemark::upload-snippets is ignored in mode scan (nothing is uploaded)."
  fi
fi

if [ -n "${SM_FAIL_ON:-}" ]; then args+=(--fail-on "$(split_list "$SM_FAIL_ON" | paste -sd, -)"); fi
if is_true "${INPUT_REQUIRE_MANIFEST:-false}"; then
  if [ "$manifest_source" = none ]; then
    echo "::warning title=Sourcemark::require-manifest is set, but this $command has no data manifest to read (mode scan without a manifest file): the manifest gates are not evaluated."
  else
    args+=(--require-manifest)
  fi
fi
while IFS= read -r item; do [ -n "$item" ] && args+=(--include "$item"); done < <(split_list "${INPUT_INCLUDE:-}")
while IFS= read -r item; do [ -n "$item" ] && args+=(--exclude "$item"); done < <(split_list "${INPUT_EXCLUDE:-}")
if [ -n "${INPUT_LANGUAGES:-}" ]; then args+=(--languages "$(split_list "$INPUT_LANGUAGES" | paste -sd, -)"); fi
if is_true "${INPUT_INCLUDE_TESTS:-false}"; then args+=(--include-tests); fi
if [ -n "${INPUT_ARGS:-}" ]; then
  # xargs splits like a shell (quotes keep words together) without evaluating anything.
  while IFS= read -r -d '' word; do [ -n "$word" ] && args+=("$word"); done < <(printf '%s' "$INPUT_ARGS" | xargs printf '%s\0')
fi

export SOURCEMARK_NO_UPDATE_CHECK=1 # the resolve step already compared with the newest version
case "${SM_TOKEN_SOURCE:-token}" in
  pull-request-token) token=${INPUT_PR_TOKEN:-} ;;
  *) token=${INPUT_TOKEN:-}; [ -n "$token" ] || token=${SOURCEMARK_INGEST_TOKEN:-${PRIVACY_SCANNER_INGEST_TOKEN:-}} ;;
esac
if [ "$command" = run ]; then
  export SOURCEMARK_INGEST_TOKEN="$token"
else
  unset SOURCEMARK_INGEST_TOKEN PRIVACY_SCANNER_INGEST_TOKEN # scan never needs it; keep it out of the process
fi

printf 'sourcemark %s' "$command"; printf ' %q' "${args[@]}"; printf '\n'
cd "$SM_OUT" || exit 1 # retry bundles written after an upload outage (sourcemark-retry-*.ndjson) land next to the report
"$bin" "$command" "${args[@]}" 2>&1 | tee "$SM_OUT/scanner.raw.log"
code=${PIPESTATUS[0]}
sed $'s/\x1b\\[[0-9;]*[A-Za-z]//g' "$SM_OUT/scanner.raw.log" >"$SM_OUT/scanner.log" && rm -f "$SM_OUT/scanner.raw.log"
echo "exit-code=$code" >>"$GITHUB_OUTPUT"

if [ -s "$SM_OUT/report.json" ]; then
  if ! "$bin" explain --report "$SM_OUT/report.json" --format json --output "$SM_OUT/explain.json" >/dev/null 2>"$SM_OUT/explain.log"; then
    echo "::warning title=Sourcemark::Could not explain the scan report; the summary will be shorter. $(head -c 300 "$SM_OUT/explain.log")"
  fi
fi
rm -f "$SM_OUT/explain.log"
[ -s "$SM_OUT/drift.json" ] || rm -f "$SM_OUT/drift.json"
exit 0
