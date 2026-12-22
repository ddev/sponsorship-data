#!/usr/bin/env bash
# Check that the hand-maintained totals in invoiced-sponsorships match their tier lists.
# Usage: scripts/check-sponsorship-data.sh <invoiced-sponsorships.json with comments stripped>

set -eu -o pipefail

file="${1:?usage: $0 <invoiced-sponsorships.json>}"

errors=$(jq -r '
  def tier_sum: to_entries | map((.key | tonumber) * .value) | add // 0;
  def tier_count: to_entries | map(.value) | add // 0;
  .monthly_invoiced_sponsorships as $m
  | .annual_invoiced_sponsorships as $a
  | [
      (if ($m.monthly_sponsors_per_tier | tier_sum) != $m.total_monthly_sponsorship
       then "monthly_invoiced_sponsorships.total_monthly_sponsorship is \($m.total_monthly_sponsorship), but the tiers add up to \($m.monthly_sponsors_per_tier | tier_sum)" else empty end),
      (if ($m.monthly_sponsors_per_tier | tier_count) != $m.total_sponsors
       then "monthly_invoiced_sponsorships.total_sponsors is \($m.total_sponsors), but the tiers list \($m.monthly_sponsors_per_tier | tier_count) sponsors" else empty end),
      (if ($a.annual_sponsors_per_tier | tier_sum) != $a.total_annual_sponsorships
       then "annual_invoiced_sponsorships.total_annual_sponsorships is \($a.total_annual_sponsorships), but the tiers add up to \($a.annual_sponsors_per_tier | tier_sum)" else empty end),
      (if ($a.annual_sponsors_per_tier | tier_count) != $a.total_sponsors
       then "annual_invoiced_sponsorships.total_sponsors is \($a.total_sponsors), but the tiers list \($a.annual_sponsors_per_tier | tier_count) sponsors" else empty end),
      (if (($a.total_annual_sponsorships / 12) | round) != $a.monthly_equivalent_sponsorship
       then "annual_invoiced_sponsorships.monthly_equivalent_sponsorship is \($a.monthly_equivalent_sponsorship), but total_annual_sponsorships / 12 rounds to \(($a.total_annual_sponsorships / 12) | round)" else empty end)
    ]
  | .[]
' "${file}")

if [ -n "${errors}" ]; then
  echo "Error: data/invoiced-sponsorships.jsonc is inconsistent:" >&2
  echo "${errors}" | sed 's/^/  - /' >&2
  exit 1
fi
