#!/usr/bin/env bash

set -eu -o pipefail

# GitHub API endpoint and token
# SPONSORSHIPS_READ_TOKEN should be a classic github PAT with "read:org" and "read:user"
# In the context of GitHub Actions, the provided GITHUB_TOKEN should be adequate.
TOKEN="${SPONSORSHIPS_READ_TOKEN:-}"
ENTITY="${SPONSORED_ENTITY_NAME:-}"        # Use ENTITY from SPONSORED_ENTITY_NAME from the environment
ENTITY_TYPE="${SPONSORED_ENTITY_TYPE:-}" # "organization" or "user"
# Tests set SPONSORSHIP_NODES_FILE to a saved list of sponsorship nodes, which skips the API.
NODES_FILE="${SPONSORSHIP_NODES_FILE:-}"
# With it, SPONSORSHIP_ACTIVITIES_FILE can hold saved sponsorsActivities nodes.
ACTIVITIES_FILE="${SPONSORSHIP_ACTIVITIES_FILE:-}"
API_URL="https://api.github.com/graphql"
OUTPUT_FILE=data/github-${ENTITY}-sponsorships.jsonc

# Ensure required environment variables are set
if [ -z "${TOKEN:-}" ] && [ -z "${NODES_FILE}" ]; then
    echo "Error: SPONSORSHIPS_READ_TOKEN is not set."
    exit 1
fi

if [ -z "${ENTITY:-}" ]; then
    echo "Error: SPONSORED_ENTITY_NAME is not set."
    exit 1
fi

# One-time payments count for a year, so look back 365 days, with GNU or BSD date
SINCE=$(date -u -d "365 days ago" +%FT00:00:00Z 2>/dev/null || date -u -v-365d +%FT00:00:00Z)

# Prepare GraphQL query templates with cursor
QUERY_TEMPLATE='query($entity: String!, $after: String) {
  %s(login: $entity) {
    sponsorshipsAsMaintainer(first: 100, after: $after, includePrivate: true) {
      totalCount
      pageInfo {
        hasNextPage
        endCursor
      }
      nodes {
        sponsorEntity {
          ... on Organization { name }
          ... on User { login }
        }
        tier {
          name
          monthlyPriceInCents
        }
        privacyLevel
      }
    }
  }
}'

# sponsorshipsAsMaintainer has one entry per sponsor and drops one-time payments
# after a short time. The activity feed has one event per payment.
ACTIVITIES_QUERY_TEMPLATE='query($entity: String!, $after: String, $since: DateTime) {
  %s(login: $entity) {
    sponsorsActivities(first: 100, after: $after, since: $since, includePrivate: true, actions: [NEW_SPONSORSHIP, REFUND]) {
      totalCount
      pageInfo {
        hasNextPage
        endCursor
      }
      nodes {
        action
        timestamp
        sponsorsTier {
          isOneTime
          monthlyPriceInCents
        }
      }
    }
  }
}'

if [ "${ENTITY_TYPE}" = "organization" ]; then
  GH_TYPE="organization"
elif [ "${ENTITY_TYPE}" = "user" ]; then
  GH_TYPE="user"
else
  echo "Invalid ENTITY_TYPE specified. Must be 'organization' or 'user'."
  exit 1
fi

WORK_DIR=$(mktemp -d)
trap 'rm -rf "${WORK_DIR}"' EXIT
ALL_NODES_FILE="${WORK_DIR}/all_sponsorship_nodes.json"

ACTIVITY_NODES_FILE="${WORK_DIR}/activity_nodes.json"

# Fetch every page of a connection into a file, and set TOTAL_COUNT
# Usage: fetch_all <connection name> <query template> <output file>
fetch_all() {
  local connection=$1 template=$2 output=$3
  local after=null nodes="[]" has_next_page=true query response page_nodes
  TOTAL_COUNT=0

  while [ "$has_next_page" = true ]; do
    # Prepare the query for this page
    query=$(jq -n \
      --arg entity "$ENTITY" \
      --arg after "$after" \
      --arg since "$SINCE" \
      --arg query "$(printf "$template" "$GH_TYPE")" \
      '{
        query: $query,
        variables: {
          entity: $entity,
          after: (if $after == "null" then null else $after end),
          since: $since
        }
      }'
    )

    if ! response=$(curl -sS --fail-with-body -H "Authorization: Bearer $TOKEN" \
                     -H "Content-Type: application/json" \
                     -d "$query" \
                     $API_URL); then
        echo "Error fetching data from GitHub API:"
        echo "$response"
        exit 1
    fi

    if echo "$response" | jq -e '.errors' >/dev/null 2>&1; then
        echo "Error fetching data from GitHub API:"
        echo "$response" | jq '.errors'
        exit 1
    fi

    # Save totalCount from the first page
    if [ "$TOTAL_COUNT" -eq 0 ]; then
      TOTAL_COUNT=$(echo "$response" | jq ".data.${GH_TYPE}.${connection}.totalCount")
    fi

    page_nodes=$(echo "$response" | jq ".data.${GH_TYPE}.${connection}.nodes")
    nodes=$(jq -s 'add' <(echo "$nodes") <(echo "$page_nodes"))

    # Check for next page
    has_next_page=$(echo "$response" | jq ".data.${GH_TYPE}.${connection}.pageInfo.hasNextPage")
    after=$(echo "$response" | jq -r ".data.${GH_TYPE}.${connection}.pageInfo.endCursor")
  done

  echo "$nodes" > "$output"
}

if [ -n "${NODES_FILE}" ]; then
  cp "${NODES_FILE}" "${ALL_NODES_FILE}"
  TOTAL_SPONSORS=$(jq length "${ALL_NODES_FILE}")
  if [ -n "${ACTIVITIES_FILE}" ]; then
    cp "${ACTIVITIES_FILE}" "${ACTIVITY_NODES_FILE}"
  else
    echo "[]" > "${ACTIVITY_NODES_FILE}"
  fi
else
  fetch_all sponsorshipsAsMaintainer "$QUERY_TEMPLATE" "${ALL_NODES_FILE}"
  TOTAL_SPONSORS=$TOTAL_COUNT
  fetch_all sponsorsActivities "$ACTIVITIES_QUERY_TEMPLATE" "${ACTIVITY_NODES_FILE}"
fi

# GitHub returns null, with no error, for events the token may not read
HIDDEN_ACTIVITIES=$(jq '[.[] | select(.sponsorsTier == null)] | length' "${ACTIVITY_NODES_FILE}")
if [ "$HIDDEN_ACTIVITIES" -gt 0 ]; then
  echo "::warning::${HIDDEN_ACTIVITIES} sponsorship events for ${ENTITY} have no tier, so one-time payments may be undercounted. Check that the token has read:user." >&2
fi

# Refunded payments do not count
ONE_TIME=$(jq --arg since "$SINCE" '
    map(select(.sponsorsTier.isOneTime and .timestamp >= $since)) |
    {
      paid: map(select(.action == "NEW_SPONSORSHIP") | .sponsorsTier.monthlyPriceInCents),
      refunded: map(select(.action == "REFUND") | .sponsorsTier.monthlyPriceInCents)
    } |
    (((.paid | add // 0) - (.refunded | add // 0)) / 100) as $total |
    {
      total_last_12_months: ($total | round),
      payments_last_12_months: ((.paid | length) - (.refunded | length)),
      monthly_equivalent_sponsorship: ($total / 12 | round)
    }
' "${ACTIVITY_NODES_FILE}")

TOTAL_MONTHLY_SPONSORSHIPS=$(jq "[.[] | select(.tier.name | test(\"a month\")) | .tier.monthlyPriceInCents] | add // 0 | . / 100" "${ALL_NODES_FILE}")
SPONSORS_PER_TIER=$(jq -r "
    . |
    map(select(.tier.name)) |
    group_by(.tier.name) |
    map({(.[0].tier.name): length}) |
    add // {}
" "${ALL_NODES_FILE}")

# Create JSON result
# Tier names above $999 contain a comma, such as "\$3,000 one time", so the
# amount pattern accepts commas and strips them before sorting.
RESULT=$(jq -n \
    --arg org "${ENTITY}" \
    --arg totalMonthly "$TOTAL_MONTHLY_SPONSORSHIPS" \
    --argjson totalSponsors "$TOTAL_SPONSORS" \
    --argjson sponsorsPerTier "$SPONSORS_PER_TIER" \
    --argjson oneTime "$ONE_TIME" \
    '{
        ("github_\($org)_sponsorships"): {
            total_monthly_sponsorship: ($totalMonthly | tonumber),
            total_sponsors: $totalSponsors,
            sponsors_per_tier: (
                $sponsorsPerTier |
                to_entries |
                map({key: .key, value: .value, num: (.key | capture("\\$(?<amount>[0-9,]+) ") | .amount | gsub(","; "") | tonumber)}) |
                sort_by(.num) |
                map({(.key): .value}) |
                add // {}
            ),
            one_time_sponsorships: $oneTime
        }
    }'
)

# Every tier must survive the sort; a tier name the pattern above cannot parse would be dropped.
if [ "$(echo "$RESULT" | jq "[.[].sponsors_per_tier | length] | add")" -ne "$(echo "$SPONSORS_PER_TIER" | jq length)" ]; then
  echo "Error: some tier names could not be parsed: $(echo "$SPONSORS_PER_TIER" | jq -c keys)"
  exit 1
fi

# Output JSON to file
printf "// dynamic github sponsors information, do not edit\n%s" "${RESULT}" > "${OUTPUT_FILE}"

echo "Sponsorship data saved to '${OUTPUT_FILE}'" >&2
