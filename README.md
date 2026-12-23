[![Deploy API Data to GitHub Pages](https://github.com/ddev/sponsorship-data/actions/workflows/deploy-api.yml/badge.svg)](https://ddev.github.io/sponsorship-data/)

# DDEV Sponsorship Data

Daily-updated sponsorship data for the DDEV project, published via GitHub Pages as a JSON API and SVG badges.

## Data Sources

Sponsorship totals are combined from several sources:

- **GitHub Sponsors (`ddev` org)** - fetched daily via [`scripts/github-sponsorships.sh`](scripts/github-sponsorships.sh)
- **GitHub Sponsors (`rfay` user)** - same script; a few long-time sponsors have never switched to the org account
- **Invoiced sponsors** - totals in [`data/invoiced-sponsorships.jsonc`](data/invoiced-sponsorships.jsonc)
- **PayPal** - total in [`data/paypal-sponsorships.jsonc`](data/paypal-sponsorships.jsonc)

One-time payments through GitHub Sponsors count for 12 months, at 1/12 of the amount each month. `one_time_sponsorships` in the GitHub entries holds their total, the number of payments, and the monthly equivalent, which is part of `total_monthly_average_income`. `total_monthly_sponsorship` and `total_sponsors` leave out past one-time payments.

The invoiced and PayPal files are generated from a private ledger that the maintainers keep, and hold totals only. Don't edit them by hand, and never add names or other details about a sponsor to this public repository. A PR updates them when the totals change.

## API

The combined data is published at:

| URL | Notes |
|-----|-------|
| `https://ddev.com/s/sponsorship-data.json` | Preferred short URL |
| `https://ddev.github.io/sponsorship-data/data/all-sponsorships.json` | Direct (backward compatible) |
| `https://ddev.github.io/sponsorship-data/api/all-sponsorships.json` | Direct (new path) |

See the [API index page](https://ddev.github.io/sponsorship-data/) for full documentation.

## Integrations

| Property | Source file |
|----------|-------------|
| [ddev.com](https://ddev.com) | [SponsorsBanner.astro](https://github.com/ddev/ddev.com/blob/main/src/components/SponsorsBanner.astro) |
| [addons.ddev.com](https://addons.ddev.com) | [sponsors-banner.html](https://github.com/ddev/addon-registry/blob/main/_includes/sponsors-banner.html) |
| [docs.ddev.com](https://docs.ddev.com) | [sponsors-banner.html](https://github.com/ddev/ddev/blob/main/docs/overrides/partials/sponsors-banner.html) |
| [thedroptimes.com](https://www.thedroptimes.com/) | |
| [markconroy/web-components](https://web-components.mark.ie/web-components/ddev/sponsors-banner/) | [sponsors-banner.js](https://github.com/markconroy/web-components/blob/main/web-components/ddev/sponsors-banner/sponsors-banner.js) |

The feed also drives sponsorship progress tips shown in the terminal at `ddev start`.

See the [blog post](https://ddev.com/blog/sponsorship-data-droptimes/) for a full write-up of the project and its integrations.

## SVG Badges

Two sponsorship progress badges are generated daily alongside the JSON data:

| Badge | URL |
|-------|-----|
| Light mode | `https://ddev.github.io/sponsorship-data/badges/sponsorship-badge.svg` |
| Dark mode | `https://ddev.github.io/sponsorship-data/badges/sponsorship-badge-dark.svg` |

## Scripts

| Script | Description |
|--------|-------------|
| [`scripts/github-sponsorships.sh`](scripts/github-sponsorships.sh) | Fetches GitHub Sponsors data for a given org or user via GraphQL |
| [`scripts/combine-sponsorships.sh`](scripts/combine-sponsorships.sh) | Merges all sources into `data/all-sponsorships.json`, with history from the snapshots in `HISTORY_DIR` (default `data/tmp/history`) |
| [`scripts/check-sponsorship-data.sh`](scripts/check-sponsorship-data.sh) | Fails when the invoiced totals do not match their tier lists; `combine-sponsorships.sh` runs it |
| [`scripts/generate-sponsorship-svg.sh`](scripts/generate-sponsorship-svg.sh) | Generates SVG badges from `data/all-sponsorships.json` |

To regenerate data locally (requires `strip-json-comments-cli` and `jq`):

```bash
scripts/combine-sponsorships.sh
scripts/generate-sponsorship-svg.sh
# SVGs are written to data/tmp/
```

## Sponsorship History

Each daily deploy saves a snapshot to the `history` branch under `data/history/YYYY-MM-DD.json`. The deploy also reads these snapshots to fill `historical_data` (the totals one week, one month, and one year ago) and `monthly_historical_data` (the first snapshot of each month).

```bash
git fetch origin history
git checkout history
# data/history/ contains all daily snapshots
```

Example - show total monthly income over time:

```bash
for f in data/history/*.json; do
  echo "$(basename $f .json) $(jq '.total_monthly_average_income' < "$f")"
done | sort
```

## Source Files

| File | Description |
|------|-------------|
| [`src/index.html`](src/index.html) | Source for the GitHub Pages index page |
| [`src/github-sponsors.md`](src/github-sponsors.md) | Backup of the [github.com/sponsors/ddev](https://github.com/sponsors/ddev) page description |

## Support DDEV

- [Sponsor DDEV](https://ddev.com/sponsor/)
- [GitHub Sponsors](https://github.com/sponsors/ddev)
- [DDEV Foundation](https://ddev.com/foundation)
