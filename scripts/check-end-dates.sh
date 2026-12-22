#!/usr/bin/env bash
# Report sponsorships whose end date has passed, so they get removed from the totals.
# Usage: scripts/check-end-dates.sh [--warn|--json] [data/sponsorship-end-dates.jsonc]
#   (default)  print each ended entry and exit 1 when there is one
#   --warn     print each ended entry and exit 0
#   --json     print the ended entries as a JSON array and exit 0
# An entry whose "ends" is not a real YYYY-MM-DD date is an error, or a warning with --warn.
# Set TODAY=YYYY-MM-DD to check against another date.

set -eu -o pipefail

mode=fail
case "${1:-}" in
  --warn) mode=warn; shift ;;
  --json) mode=json; shift ;;
esac
file="${1:-data/sponsorship-end-dates.jsonc}"
today="${TODAY:-$(date -u +%F)}"

# Print a warning, as an annotation in GitHub Actions
warn() {
  if [ "${GITHUB_ACTIONS:-}" = "true" ]; then
    echo "::warning title=$1::$2"
  else
    echo "Warning: $1: $2" >&2
  fi
}

entries=$(strip-json-comments "${file}" | jq -c '
  # Only a real, zero-padded date survives the round trip
  def valid_date: . as $d | try (strptime("%Y-%m-%d") | mktime | strftime("%Y-%m-%d") == $d) catch false;
  .sponsorship_end_dates | map(. + {valid: (.ends | valid_date)})')

invalid=$(echo "${entries}" | jq -r '.[] | select(.valid | not) | "\(.name) has \(.ends | tojson), expected YYYY-MM-DD"')
if [ -n "${invalid}" ]; then
  if [ "${mode}" != "warn" ]; then
    echo "Error: invalid end dates in ${file}:" >&2
    echo "${invalid}" | sed 's/^/  - /' >&2
    exit 1
  fi
  while IFS= read -r line; do
    warn "Invalid sponsorship end date" "${line}"
  done <<< "${invalid}"
fi

ended_json=$(echo "${entries}" | jq -c --arg today "${today}" '
  map(select(.valid and .ends < $today) | del(.valid))')

if [ "${mode}" = "json" ]; then
  echo "${ended_json}"
  exit 0
fi

ended=$(echo "${ended_json}" | jq -r '.[] | "\(.name) (\(.source), \(.amount)) ended \(.ends): \(.action)"')
if [ -z "${ended}" ]; then
  exit 0
fi

while IFS= read -r line; do
  warn "Sponsorship ended" "${line}"
done <<< "${ended}"

if [ "${mode}" = "fail" ]; then
  exit 1
fi
