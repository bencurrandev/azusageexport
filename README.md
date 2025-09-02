# azusageexport

Export Azure hourly usage aggregates to a JSON file suitable for Power BI / Excel analysis.

This repository provides a small Bash script, `export-usage-aggregates.sh`, which fetches hourly usage aggregates from the Microsoft.Commerce usage API and writes a clean JSON file with a `value` array of usage records.

# Prerequisites
- Bash (Linux/macOS/WSL)
- Azure CLI (`az`) and authenticated session (interactive `az login` or service principal in CI)
- `curl`
- `jq` (to parse JSON)
- `date` (the script supports GNU `date` and BSD/macOS `date -j -v` for date math)

# Usage

```
./export-usage-aggregates.sh [subscriptionId] [startDate] [endDate] [outputFile]
```

Arguments (optional)
- `subscriptionId` — Azure subscription GUID. If omitted, the script attempts to use the current subscription from `az account show`.
- `startDate` — `YYYY-MM-DD`. If omitted, defaults to one month before `endDate` (the script tries GNU `date` or BSD/macOS `date` and falls back to a 30-day approximation).
- `endDate` — `YYYY-MM-DD`. If omitted, defaults to today's date (UTC).
- `outputFile` — path for the output JSON. If omitted, defaults to `usage_all.json`.

# Examples

- Run with defaults (current `az` subscription, last month, `usage_all.json`):

```
./export-usage-aggregates.sh
```

- Run for a single explicit month:

```
./export-usage-aggregates.sh "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" "2025-08-01" "2025-08-31" "usage.json"
```

# Authentication & Automation
- Local interactive: `az login` then run the script.
- Automation / CI: create a service principal and store its JSON in a CI secret (GitHub Actions `AZURE_CREDENTIALS`) using:

```
az ad sp create-for-rbac --name "azusageexport-automation" --role Reader --scopes /subscriptions/<SUBSCRIPTION_ID> --sdk-auth
```

# Security notes
- Never commit real credentials or output data. Use `.env` or CI secrets for credentials; `.env.example` is provided to show required keys.
- The repository includes `SECURITY.md` with instructions for reporting vulnerabilities.
- A gitleaks-based scan runs in CI to catch accidental secrets before merging.
- If credentials were accidentally committed in history, remove them before public publishing (use `git-filter-repo` or `BFG`).

# CI and Pre-commit
- The repo includes a simple GitHub Actions workflow in `.github/workflows/ci.yml` to run `shellcheck` and a gitleaks scan.
- A `.pre-commit-config.yaml` is provided to run shellcheck and basic pre-commit hooks locally.

# Files of interest
- `export-usage-aggregates.sh` — the main script (has input checks, dependency checks, defaulting, safe temp files and robust HTTP handling).
- `.env.example` — sample environment variable template (do not commit secrets).
- `examples/usage-sample.json` — sanitized and prettified example output. Actual output is compacted via `jq -s -c` to output a minified form to reduce file size and IO.
- `LICENSE` — MIT license.

# Contributing
- See `CONTRIBUTING.md` and `CODE_OF_CONDUCT.md` for instructions on contributing and expected behavior.

# License
- MIT. See `LICENSE` for details.
