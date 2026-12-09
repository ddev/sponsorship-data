#!/usr/bin/env bash
# Report sponsorships whose end date has passed, so they get removed from the totals.
# Usage: scripts/check-end-dates.sh [--warn] [data/sponsorship-end-dates.jsonc]
# Exits 1 when an end date has passed, unless --warn is given.
# Set TODAY=YYYY-MM-DD to check against another date.

set -eu -o pipefail

warn_only=false
if [ "${1:-}" = "--warn" ]; then
  warn_only=true
  shift
fi
file="${1:-data/sponsorship-end-dates.jsonc}"
today="${TODAY:-$(date -u +%F)}"

ended=$(strip-json-comments "${file}" | jq -r --arg today "${today}" '
  .sponsorship_end_dates[]
  | select(.ends < $today)
  | "\(.name) (\(.source), \(.amount)) ended \(.ends): \(.action)"')

if [ -z "${ended}" ]; then
  exit 0
fi

while IFS= read -r line; do
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "::warning title=Sponsorship ended::${line}"
  else
    echo "Warning: sponsorship ended: ${line}" >&2
  fi
done <<< "${ended}"

if [ "${warn_only}" = "false" ]; then
  exit 1
fi
