#!/usr/bin/env bash
# Retry only temporary artifact/network failures; never hide compile errors.
set -euo pipefail
log=$(mktemp)
trap 'rm -f "$log"' EXIT
for attempt in 1 2 3; do
  set +e
  "$@" 2>&1 | tee "$log"
  statuses=("${PIPESTATUS[@]}")
  set -e
  rc=${statuses[0]}
  if (( statuses[1] != 0 )); then exit "${statuses[1]}"; fi
  if (( rc == 0 )); then exit 0; fi
  if (( attempt == 3 )) ||
    grep -Eiq 'Error: (The |A |Method |Type |Undefined|Expected)|Compilation failed|Execution failed for task.*compile' "$log" ||
    ! grep -Eiq '429 Too Many Requests|status code (429|500|502|503|504)|HTTP (429|500|502|503|504)|Connection reset|Read timed out|Connect timed out|Temporary failure in name resolution' "$log"; then
    exit "$rc"
  fi
  echo "Temporary network error; retry $((attempt + 1))/3."
  sleep "$((attempt * ${BUILD_RETRY_DELAY_SECONDS:-20}))"
done
