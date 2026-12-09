#!/usr/bin/env bash
# Report sponsorships whose end date has passed, so they get removed from the totals.
# Usage: scripts/check-end-dates.sh [--warn|--json] [data/sponsorship-end-dates.jsonc]
#   (default)  print each ended entry and exit 1 when there is one
#   --warn     print each ended entry and exit 0
#   --json     print the ended entries as a JSON array and exit 0
# Set TODAY=YYYY-MM-DD to check against another date.

set -eu -o pipefail

mode=fail
case "${1:-}" in
  --warn) mode=warn; shift ;;
  --json) mode=json; shift ;;
esac
file="${1:-data/sponsorship-end-dates.jsonc}"
today="${TODAY:-$(date -u +%F)}"

ended_json=$(strip-json-comments "${file}" | jq -c --arg today "${today}" '
  [.sponsorship_end_dates[] | select(.ends < $today)]')

if [ "${mode}" = "json" ]; then
  echo "${ended_json}"
  exit 0
fi

ended=$(echo "${ended_json}" | jq -r '.[] | "\(.name) (\(.source), \(.amount)) ended \(.ends): \(.action)"')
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

if [ "${mode}" = "fail" ]; then
  exit 1
fi
