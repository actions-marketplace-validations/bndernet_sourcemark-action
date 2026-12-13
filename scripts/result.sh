#!/usr/bin/env bash
# Turns the scanner's exit status into the step result, after the summary and the artifact are written.
set -euo pipefail
code=${SM_EXIT_CODE:-1}
fail_job=${INPUT_FAIL_JOB:-true}
case "$code" in
  0) echo "Sourcemark: passed."; exit 0 ;;
  4)
    if [ "$fail_job" = true ]; then
      echo "::error title=Sourcemark gate failed::A --fail-on gate was not met. The job summary lists the fields; decide them in Sourcemark (Data model), then re-run."
      exit 4
    fi
    echo "::warning title=Sourcemark gate failed::A --fail-on gate was not met (fail-job: false, so the job continues)."; exit 0 ;;
  3)
    if [ "$fail_job" = true ] && [ "${INPUT_FAIL_ON_INCOMPLETE:-true}" = true ]; then
      echo "::error title=Sourcemark scan incomplete::The scan hit its time or size budget; the report names what is missing. Narrow it with include/exclude or raise --scan-timeout, or set fail-on-incomplete: false."
      exit 3
    fi
    echo "::warning title=Sourcemark scan incomplete::The scan hit its time or size budget; the report names what is missing."; exit 0 ;;
  130) echo "::error title=Sourcemark::The scan was cancelled."; exit 130 ;;
  2) echo "::error title=Sourcemark::Invalid scanner usage (see the log of the Scan step); nothing was scanned."; exit 2 ;;
  *) echo "::error title=Sourcemark::The scanner failed with exit status $code (see the log of the Scan step)."; exit 1 ;;
esac
