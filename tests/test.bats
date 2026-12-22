#!/usr/bin/env bats

# Bats is a testing framework for Bash
# Documentation https://bats-core.readthedocs.io/en/stable/
# Bats libraries documentation https://github.com/ztombol/bats-docs

# For local tests, install bats-core, bats-assert, bats-file, bats-support
# And run this in the repository root directory:
#   bats ./tests/test.bats
# For debugging:
#   bats ./tests/test.bats --show-output-of-passing-tests --verbose-run --print-output-on-failure

setup() {
  set -eu -o pipefail

  TEST_BREW_PREFIX="$(brew --prefix 2>/dev/null || true)"
  export BATS_LIB_PATH="${BATS_LIB_PATH}:${TEST_BREW_PREFIX}/lib:/usr/lib/bats"
  bats_load_library bats-assert
  bats_load_library bats-file
  bats_load_library bats-support

  export DIR="$(cd "$(dirname "${BATS_TEST_FILENAME}")/.." >/dev/null 2>&1 && pwd)"
  export TESTDIR=$(mktemp -d)

  # Copy repository to test directory to avoid modifying original
  cp -r "${DIR}"/* "${TESTDIR}"/
  cd "${TESTDIR}"

  # Ensure required tools are available
  if ! command -v jq >/dev/null; then
    skip "jq is required but not installed"
  fi
  if ! command -v strip-json-comments >/dev/null; then
    skip "strip-json-comments-cli is required but not installed"
  fi
  if ! command -v bc >/dev/null; then
    skip "bc is required but not installed"
  fi

}

teardown() {
  set -eu -o pipefail
  [ "${TESTDIR}" != "" ] && rm -rf "${TESTDIR}"
}

@test "all required input files exist" {
  assert_file_exists "data/github-ddev-sponsorships.jsonc"
  assert_file_exists "data/github-rfay-sponsorships.jsonc"
  assert_file_exists "data/invoiced-sponsorships.jsonc"
  assert_file_exists "data/paypal-sponsorships.jsonc"
  assert_file_exists "data/goals.jsonc"
  assert_file_exists "scripts/combine-sponsorships.sh"
  assert_file_exists "scripts/github-sponsorships.sh"
}

@test "input JSONC files have valid JSON structure" {
  for file in data/*.jsonc; do
    echo "# Validating ${file}" >&3
    run strip-json-comments "${file}"
    assert_success
    run bash -c "strip-json-comments '${file}' | jq ."
    assert_success
  done
}

@test "goals.jsonc has required structure" {
  run bash -c "strip-json-comments data/goals.jsonc | jq -e '.current_goal.target_amount > 0'"
  assert_success

  run bash -c "strip-json-comments data/goals.jsonc | jq -e '.sponsorship_goals | length > 0'"
  assert_success

  run bash -c "strip-json-comments data/goals.jsonc | jq -e '.sponsorship_goals[0] | has(\"goal_id\") and has(\"target_amount\") and has(\"goal_creation_date\")'"
  assert_success
}

@test "combine-sponsorships.sh produces valid output" {
  run bash scripts/combine-sponsorships.sh
  assert_success
  assert_output --partial "Combined JSONC written to data/all-sponsorships.json"

  # Verify output file exists and is valid JSON
  assert_file_exists "data/all-sponsorships.json"
  run jq . data/all-sponsorships.json
  assert_success
}

@test "all-sponsorships.json has required fields" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Check required top-level fields
  run jq -e '.total_monthly_average_income | type == "number"' data/all-sponsorships.json
  assert_success

  run jq -e '.updated_datetime | type == "string"' data/all-sponsorships.json
  assert_success

  run jq -e '.current_goal | has("target_amount") and has("progress_percentage")' data/all-sponsorships.json
  assert_success

  run jq -e '.monthly_historical_data | type == "object"' data/all-sponsorships.json
  assert_success

  run jq -e '.appreciation_message | type == "string"' data/all-sponsorships.json
  assert_success
}

@test "goal progress percentage is calculated correctly" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Extract values and verify calculation
  total=$(jq -r '.total_monthly_average_income' data/all-sponsorships.json)
  target=$(jq -r '.current_goal.target_amount' data/all-sponsorships.json)
  progress=$(jq -r '.current_goal.progress_percentage' data/all-sponsorships.json)

  # Calculate expected progress (with bc for precision)
  expected=$(echo "scale=2; $total * 100 / $target" | bc)

  echo "# Total: $total, Target: $target, Progress: $progress, Expected: $expected" >&3
  [ "$progress" = "$expected" ]
}

@test "monthly historical data has correct structure" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Check that current month is captured
  current_month=$(date -u +'%Y-%m')
  run jq -e --arg month "$current_month" '.monthly_historical_data | has($month)' data/all-sponsorships.json
  assert_success

  # Check structure of monthly data
  run jq -e --arg month "$current_month" '.monthly_historical_data[$month] | has("date") and has("total_monthly_average_income")' data/all-sponsorships.json
  assert_success
}

@test "updated_datetime is recent" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Get timestamp from file
  updated_time=$(jq -r '.updated_datetime' data/all-sponsorships.json)

  # Convert to epoch seconds for comparison
  updated_epoch=$(date -d "$updated_time" +%s 2>/dev/null || date -j -f "%Y-%m-%dT%H:%M:%SZ" "$updated_time" +%s)
  current_epoch=$(date +%s)

  # Should be within last 60 seconds
  age=$((current_epoch - updated_epoch))
  echo "# Timestamp age: ${age} seconds" >&3
  [ "$age" -lt 60 ]
}

@test "total calculation matches sum of components" {

  run bash scripts/combine-sponsorships.sh
  assert_success

  # Extract component values
  github_ddev=$(jq -r '.github_ddev_sponsorships.total_monthly_sponsorship' data/all-sponsorships.json)
  github_rfay=$(jq -r '.github_rfay_sponsorships.total_monthly_sponsorship' data/all-sponsorships.json)
  monthly_invoiced=$(jq -r '.monthly_invoiced_sponsorships.total_monthly_sponsorship' data/all-sponsorships.json)
  annual_equivalent=$(jq -r '.annual_invoiced_sponsorships.monthly_equivalent_sponsorship' data/all-sponsorships.json)
  paypal=$(jq -r '.paypal_sponsorships' data/all-sponsorships.json)
  total=$(jq -r '.total_monthly_average_income' data/all-sponsorships.json)

  # Calculate expected total
  expected=$((github_ddev + github_rfay + monthly_invoiced + annual_equivalent + paypal))

  echo "# Components: $github_ddev + $github_rfay + $monthly_invoiced + $annual_equivalent + $paypal = $expected, Got: $total" >&3
  [ "$total" -eq "$expected" ]
}

@test "script doesn't duplicate monthly data on repeated runs" {
  # Run script twice
  run bash scripts/combine-sponsorships.sh
  assert_success

  run bash scripts/combine-sponsorships.sh
  assert_success

  # Check that current month entry exists exactly once (not duplicated)
  current_month=$(date -u +'%Y-%m')
  has_current_month=$(jq --arg month "$current_month" '.monthly_historical_data | has($month)' data/all-sponsorships.json)

  echo "# Current month ($current_month) exists in historical data: $has_current_month" >&3
  [ "$has_current_month" = "true" ]
}

@test "github-sponsorships.sh validates required environment variables" {
  # Test missing SPONSORSHIPS_READ_TOKEN
  unset SPONSORSHIPS_READ_TOKEN || true
  run bash -c "SPONSORED_ENTITY_NAME=test SPONSORED_ENTITY_TYPE=user scripts/github-sponsorships.sh"
  assert_failure
  assert_output --partial "Error: SPONSORSHIPS_READ_TOKEN is not set"

  # Test missing SPONSORED_ENTITY_NAME
  run bash -c "SPONSORSHIPS_READ_TOKEN=fake_token SPONSORED_ENTITY_TYPE=user scripts/github-sponsorships.sh"
  assert_failure
  assert_output --partial "Error: SPONSORED_ENTITY_NAME is not set"

  # Test invalid SPONSORED_ENTITY_TYPE
  run bash -c "SPONSORSHIPS_READ_TOKEN=fake_token SPONSORED_ENTITY_NAME=test SPONSORED_ENTITY_TYPE=invalid scripts/github-sponsorships.sh"
  assert_failure
  assert_output --partial "Invalid ENTITY_TYPE specified"
}

@test "data freshness validation" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Check that timestamp is in ISO format
  run jq -e '.updated_datetime | test("^[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9]{2}:[0-9]{2}:[0-9]{2}Z$")' data/all-sponsorships.json
  assert_success

  # Verify data looks reasonable (not negative, within expected ranges)
  run jq -e '.total_monthly_average_income >= 0' data/all-sponsorships.json
  assert_success

  run jq -e '.current_goal.progress_percentage >= 0' data/all-sponsorships.json
  assert_success

  run jq -e '.current_goal.progress_percentage <= 200' data/all-sponsorships.json  # Allow for over-goal
  assert_success
}

@test "calculation with test fixtures" {
  # Copy test fixtures to data directory
  for file in tests/testdata/mock-*.jsonc; do
    target="data/$(basename "$file" | sed 's/^mock-//')"
    cp "$file" "$target"
  done
  # Run script with predictable test data
  run bash scripts/combine-sponsorships.sh
  assert_success

  # With test fixtures: 1000 + 200 + 500 + 100 + 50 = 1850
  run jq -e '.total_monthly_average_income == 1850' data/all-sponsorships.json
  assert_success

  # Goal progress: 1850 / 2000 * 100 = 92.50
  run jq -e '.current_goal.progress_percentage == 92.50' data/all-sponsorships.json
  assert_success

  # Verify test appreciation message is dynamically generated with progress data
  run jq -e '.appreciation_message | test("Thank you for supporting our test project!")' data/all-sponsorships.json
  assert_success

  echo "# Test appreciation message: $(jq -r '.appreciation_message' data/all-sponsorships.json)" >&3
  # Test for either format (Linux uses no commas, macOS may use commas)
  message=$(jq -r '.appreciation_message' data/all-sponsorships.json)
  if [[ $message =~ "92.5% of our \$2,000/month goal (\$1,850/month)" ]] || [[ $message =~ "92.5% of our \$2000/month goal (\$1850/month)" ]]; then
    true
  else
    false
  fi

  # Verify all components are included
  run jq -e '.github_ddev_sponsorships.total_monthly_sponsorship == 1000' data/all-sponsorships.json
  assert_success

  run jq -e '.github_rfay_sponsorships.total_monthly_sponsorship == 200' data/all-sponsorships.json
  assert_success

  run jq -e '.monthly_invoiced_sponsorships.total_monthly_sponsorship == 500' data/all-sponsorships.json
  assert_success

  run jq -e '.annual_invoiced_sponsorships.monthly_equivalent_sponsorship == 100' data/all-sponsorships.json
  assert_success

  run jq -e '.paypal_sponsorships == 50' data/all-sponsorships.json
  assert_success
}

@test "generate-sponsorship-svg.sh produces valid SVG files" {
  # Use test fixtures for predictable values
  for file in tests/testdata/mock-*.jsonc; do
    target="data/$(basename "$file" | sed 's/^mock-//')"
    cp "$file" "$target"
  done
  run bash scripts/combine-sponsorships.sh
  assert_success

  run bash scripts/generate-sponsorship-svg.sh data/all-sponsorships.json
  assert_success

  assert_file_exists "data/tmp/sponsorship-badge.svg"
  assert_file_exists "data/tmp/sponsorship-badge-dark.svg"

  # Both files should be valid SVG
  run grep -q '<svg' data/tmp/sponsorship-badge.svg
  assert_success
  run grep -q '<svg' data/tmp/sponsorship-badge-dark.svg
  assert_success

  # Light SVG should contain correct percentage and goal (1850/2000*100 = 92.5%)
  run grep -q '92.5% towards \$2,000/month goal' data/tmp/sponsorship-badge.svg
  assert_success

  # Both SVGs should contain the formatted total amount
  run grep -q '\$1,850' data/tmp/sponsorship-badge.svg
  assert_success
  run grep -q '\$1,850' data/tmp/sponsorship-badge-dark.svg
  assert_success

  # Light and dark should use different text colors
  run grep -q '#24292e' data/tmp/sponsorship-badge.svg
  assert_success
  run grep -q '#e6edf3' data/tmp/sponsorship-badge-dark.svg
  assert_success
}

@test "appreciation message is properly extracted from goals" {
  run bash scripts/combine-sponsorships.sh
  assert_success

  # Check that appreciation message exists and is non-empty
  run jq -e '.appreciation_message | length > 0' data/all-sponsorships.json
  assert_success

  # Check that it contains expected content (emoji and friendly text)
  run jq -e '.appreciation_message | test("❤️|🚀|sponsors|support")' data/all-sponsorships.json
  assert_success
}

# Print the UTC date N days before today, with GNU or BSD date
days_ago() {
  date -u -d "$1 days ago" +%F 2>/dev/null || date -u -v-"$1"d +%F
}

@test "historical fields come from history snapshots" {
  export HISTORY_DIR="${TESTDIR}/history"
  mkdir -p "${HISTORY_DIR}"
  echo '{"total_monthly_average_income": 1000}' > "${HISTORY_DIR}/$(days_ago 400).json"
  echo '{"total_monthly_average_income": 2000}' > "${HISTORY_DIR}/$(days_ago 40).json"
  echo '{"total_monthly_average_income": 3000}' > "${HISTORY_DIR}/$(days_ago 10).json"
  echo '{"total_monthly_average_income": 4000}' > "${HISTORY_DIR}/$(days_ago 1).json"

  run bash scripts/combine-sponsorships.sh
  assert_success

  run jq -c '.historical_data' data/all-sponsorships.json
  assert_output '{"one_week_ago":3000,"one_month_ago":2000,"one_year_ago":1000}'

  # Each snapshot month has an entry dated by its first snapshot
  first_month=$(days_ago 400 | cut -c1-7)
  run jq -r --arg m "${first_month}" '.monthly_historical_data[$m].total_monthly_average_income' data/all-sponsorships.json
  assert_output "1000"

  current_month=$(date -u +'%Y-%m')
  run jq -e --arg m "${current_month}" '.monthly_historical_data | has($m)' data/all-sponsorships.json
  assert_success
}

@test "historical fields are empty without history snapshots" {
  export HISTORY_DIR="${TESTDIR}/no-such-dir"
  run bash scripts/combine-sponsorships.sh
  assert_success

  run jq -c '.historical_data' data/all-sponsorships.json
  assert_output '{}'

  run jq -r '.monthly_historical_data | keys | join(",")' data/all-sponsorships.json
  assert_output "$(date -u +'%Y-%m')"
}

@test "combine-sponsorships.sh fails when invoiced totals do not match tiers" {
  jq_edit='.monthly_invoiced_sponsorships.total_monthly_sponsorship = 999'
  strip-json-comments data/invoiced-sponsorships.jsonc | jq "${jq_edit}" > data/invoiced.tmp
  mv data/invoiced.tmp data/invoiced-sponsorships.jsonc

  run bash scripts/combine-sponsorships.sh
  assert_failure
  assert_output --partial "total_monthly_sponsorship is 999"
}

@test "committed invoiced totals match their tiers" {
  strip-json-comments data/invoiced-sponsorships.jsonc > invoiced.json
  run scripts/check-sponsorship-data.sh invoiced.json
  assert_success
}

@test "check-end-dates.sh reports entries past their end date" {
  cat > end-dates.jsonc <<'JSON'
{
  "sponsorship_end_dates": [
    {"name": "Example", "source": "data/paypal-sponsorships.jsonc", "amount": "$10/month", "ends": "2027-01-31", "action": "subtract 10"}
  ]
}
JSON
  run env TODAY=2027-01-31 scripts/check-end-dates.sh end-dates.jsonc
  assert_success

  run env TODAY=2027-02-01 scripts/check-end-dates.sh end-dates.jsonc
  assert_failure
  assert_output --partial "Example (data/paypal-sponsorships.jsonc, \$10/month) ended 2027-01-31"

  run env TODAY=2027-02-01 scripts/check-end-dates.sh --warn end-dates.jsonc
  assert_success
  assert_output --partial "Example"

  run env TODAY=2027-01-31 scripts/check-end-dates.sh --json end-dates.jsonc
  assert_success
  assert_output '[]'

  run bash -c "TODAY=2027-02-01 scripts/check-end-dates.sh --json end-dates.jsonc | jq -r '.[].name'"
  assert_success
  assert_output 'Example'
}

@test "check-end-dates.sh rejects invalid end dates" {
  # No date, no zero padding, a day that does not exist, trailing text, not a string
  for ends in null '"2027-8-1"' '"2027-02-30"' '"2027-08-01x"' 20270801; do
    echo "{\"sponsorship_end_dates\": [{\"name\": \"Example\", \"ends\": ${ends}}]}" > end-dates.jsonc
    run scripts/check-end-dates.sh --json end-dates.jsonc
    assert_failure
    assert_output --partial "Example has ${ends}, expected YYYY-MM-DD"

    # The deploy uses --warn, which must not stop the feed
    run scripts/check-end-dates.sh --warn end-dates.jsonc
    assert_success
    assert_output --partial "Example has ${ends}, expected YYYY-MM-DD"
  done
}

@test "committed end dates are valid" {
  run env TODAY=2000-01-01 scripts/check-end-dates.sh data/sponsorship-end-dates.jsonc
  assert_success
}

@test "github-sponsorships.sh keeps tiers of \$1,000 and more" {
  run env SPONSORSHIP_NODES_FILE=tests/testdata/mock-sponsorship-nodes.json \
    SPONSORED_ENTITY_NAME=mock SPONSORED_ENTITY_TYPE=organization scripts/github-sponsorships.sh
  assert_success

  run bash -c "strip-json-comments data/github-mock-sponsorships.jsonc | jq -c '.github_mock_sponsorships'"
  assert_output '{"total_monthly_sponsorship":1030,"total_sponsors":4,"sponsors_per_tier":{"$5 a month":1,"$25 a month":1,"$1,000 a month":1,"$3,000 one time":1}}'
}
