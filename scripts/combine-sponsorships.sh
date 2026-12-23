#!/usr/bin/env bash

set -eu -o pipefail

if ! command -v strip-json-comments >/dev/null; then
  echo "strip-json-comments-cli is required, 'sudo npm install -g strip-json-comments-cli'" && exit 1
fi

# Input files
inputs="github-ddev-sponsorships github-rfay-sponsorships invoiced-sponsorships paypal-sponsorships goals"

# Output file
output_file="data/all-sponsorships.json"

# Daily snapshots from the history branch, named YYYY-MM-DD.json.
# The deploy workflow extracts them here; without them the history fields only hold today.
history_dir="${HISTORY_DIR:-data/tmp/history}"

mkdir -p data/tmp

for f in ${inputs}; do
  strip-json-comments data/$f.jsonc > data/tmp/$f.json
done

# The invoiced totals must match their tier lists.
scripts/check-sponsorship-data.sh data/tmp/invoiced-sponsorships.json

github_ddev_total_monthly=$(jq -r .github_ddev_sponsorships.total_monthly_sponsorship data/tmp/github-ddev-sponsorships.json)
github_rfay_total_monthly=$(jq -r .github_rfay_sponsorships.total_monthly_sponsorship data/tmp/github-rfay-sponsorships.json)
# One-time GitHub payments from the last 12 months, divided by 12
github_one_time_monthly=$(jq -rs '[.[][] | .one_time_sponsorships.monthly_equivalent_sponsorship // 0] | add' data/tmp/github-ddev-sponsorships.json data/tmp/github-rfay-sponsorships.json)
invoiced_total_monthly=$(jq -r .monthly_invoiced_sponsorships.total_monthly_sponsorship data/tmp/invoiced-sponsorships.json)
invoiced_annual_monthly_equivalent=$(jq -r .annual_invoiced_sponsorships.monthly_equivalent_sponsorship data/tmp/invoiced-sponsorships.json)
paypal_total_monthly=$(jq -r .paypal_sponsorships data/tmp/paypal-sponsorships.json)
total_monthly_average_income=$((github_ddev_total_monthly + github_rfay_total_monthly + github_one_time_monthly + invoiced_total_monthly + invoiced_annual_monthly_equivalent + paypal_total_monthly))

current_month=$(date -u +'%Y-%m')
current_date=$(date -u +'%Y-%m-%d')

# Print the UTC date N days before today, with GNU or BSD date
days_ago() {
  date -u -d "$1 days ago" +%F 2>/dev/null || date -u -v-"$1"d +%F
}

# Collect the snapshot history as [{date, total_monthly_average_income}], oldest first
history_json="[]"
if [ -d "${history_dir}" ]; then
  snapshots=$(find "${history_dir}" -maxdepth 1 -name '????-??-??.json' | sort)
  if [ -n "${snapshots}" ]; then
    # shellcheck disable=SC2086
    history_json=$(for s in ${snapshots}; do
      jq -c --arg date "$(basename "$s" .json)" '{date: $date, total_monthly_average_income: .total_monthly_average_income} | select(.total_monthly_average_income != null)' "$s"
    done | jq -s 'sort_by(.date)')
  fi
fi

# Latest snapshot on or before a cutoff date, for comparisons such as "one week ago"
git_historical_data=$(echo "${history_json}" | jq \
  --arg w "$(days_ago 7)" --arg m "$(days_ago 30)" --arg y "$(days_ago 365)" '
  def at($cutoff): [.[] | select(.date <= $cutoff)] | last | .total_monthly_average_income;
  {one_week_ago: at($w), one_month_ago: at($m), one_year_ago: at($y)}
  | with_entries(select(.value != null))')

# First snapshot of each month, plus today for the current month when it has no snapshot yet
monthly_historical_data=$(echo "${history_json}" | jq \
  --arg month "${current_month}" --arg date "${current_date}" --argjson amount "${total_monthly_average_income}" '
  group_by(.date[0:7])
  | map({key: .[0].date[0:7], value: .[0]})
  | from_entries
  | if has($month) then . else . + {($month): {date: $date, total_monthly_average_income: $amount}} end')

# Calculate goal progress percentage
goal_target=$(jq -r .current_goal.target_amount data/tmp/goals.json)
if [ "$goal_target" != "null" ] && [ "$goal_target" -gt 0 ]; then
  goal_progress=$(echo "scale=2; $total_monthly_average_income * 100 / $goal_target" | bc)
else
  goal_progress=0
fi

# Extract and populate appreciation message template
appreciation_template=$(jq -r .appreciation_message_template data/tmp/goals.json)
progress_percent=$(printf "%.1f" "$goal_progress")

# Format numbers with commas (portable sed, no locale dependency)
format_commas() {
  printf '%s' "$1" | sed ':a;s/\(.*[0-9]\)\([0-9]\{3\}\)/\1,\2/;ta'
}
target_formatted=$(format_commas "$goal_target")
current_formatted=$(format_commas "$total_monthly_average_income")

appreciation_message=$(echo "$appreciation_template" | \
  sed "s/\${PROGRESS_PERCENT}/$progress_percent/g" | \
  sed "s/\${TARGET_AMOUNT}/\$$target_formatted/g" | \
  sed "s/\${CURRENT_AMOUNT}/\$$current_formatted/g")

## Combine the files into one and add update time.
jq -s --arg updated_datetime "$(date -u +'%Y-%m-%dT%H:%M:%SZ')" \
  --argjson total_monthly_average_income ${total_monthly_average_income} \
  --argjson goal_progress ${goal_progress} \
  --argjson git_historical_data "$git_historical_data" \
  --argjson monthly_historical_data "$monthly_historical_data" \
  --arg appreciation_message "$appreciation_message" \
  'reduce .[] as $item ({}; . * $item) | .current_goal.progress_percentage = $goal_progress | . + {total_monthly_average_income: $total_monthly_average_income} + {updated_datetime: $updated_datetime} + {historical_data: $git_historical_data} + {monthly_historical_data: $monthly_historical_data} + {appreciation_message: $appreciation_message}' \
  $(for f in ${inputs}; do echo data/tmp/$f.json; done) > "${output_file}"

echo "Combined JSONC written to $output_file" >&2
