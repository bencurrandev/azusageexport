#!/bin/bash
set -euo pipefail
# Usage: ./export-usage-aggregates.sh <subscriptionId> <startDate> <endDate> <outputFile>
# Example: ./export-usage-aggregates.sh "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" "2025-08-01" "2025-08-31" "usage.json"

# Ensure required commands are installed
for cmd in az curl jq; do
  if ! command -v "$cmd" >/dev/null 2>&1; then
    echo "Error: $cmd is required but not installed. Please install $cmd and re-run the script." >&2
    exit 1
  fi
done

usage() {
  cat <<'USAGE' >&2
Usage: $0 [subscriptionId] [startDate] [endDate] [outputFile]

If any argument is omitted defaults will be used:
  subscriptionId - current subscription selected in 'az account' (requires az login)
  startDate      - one month before endDate (format YYYY-MM-DD)
  endDate        - today's date (format YYYY-MM-DD)
  outputFile     - defaults to 'usage_all.json'

Example (all defaults):
  $0

Example (explicit):
  $0 "xxxxxxxx-xxxx-xxxx-xxxx-xxxxxxxxxxxx" "2025-08-01" "2025-08-31" "usage.json"
USAGE
}

# Show help if requested
if [ "${1:-}" = "-h" ] || [ "${1:-}" = "--help" ]; then
  usage
  exit 0
fi

# Assign positional args or defaults
SUBSCRIPTION_ID="${1:-}"
START_DATE="${2:-}"
END_DATE="${3:-}"
OUTPUT_FILE="${4:-}"

# Default output file
if [ -z "${OUTPUT_FILE}" ]; then
  OUTPUT_FILE="usage_all.json"
fi

# Default END_DATE to today (UTC if date available)
if [ -z "${END_DATE}" ]; then
  if command -v date >/dev/null 2>&1; then
    END_DATE=$(date -u +%Y-%m-%d)
  else
    echo "Error: date command not found and endDate not provided." >&2
    exit 1
  fi
fi

# Default START_DATE to one month before END_DATE (pure shell: prefer GNU date, then BSD/macOS date)
if [ -z "${START_DATE}" ]; then
  # Try GNU date (most Linux)
  if date -d "${END_DATE} -1 month" >/dev/null 2>&1; then
    START_DATE=$(date -d "${END_DATE} -1 month" +%Y-%m-%d)
  # Try BSD/macOS date (-j -f with -v)
  elif date -j -f "%Y-%m-%d" "${END_DATE}" -v -1m +%Y-%m-%d >/dev/null 2>&1; then
    START_DATE=$(date -j -f "%Y-%m-%d" "${END_DATE}" -v -1m +%Y-%m-%d)
  # Fallback: 30-day subtraction with GNU date if available
  elif date -d "${END_DATE} -30 days" >/dev/null 2>&1; then
    START_DATE=$(date -d "${END_DATE} -30 days" +%Y-%m-%d)
  else
    # As a last resort use END_DATE (same day)
    START_DATE="${END_DATE}"
  fi
fi

# Default SUBSCRIPTION_ID to currently selected subscription in az
if [ -z "${SUBSCRIPTION_ID}" ]; then
  if command -v az >/dev/null 2>&1; then
    SUBSCRIPTION_ID=$(az account show --query id -o tsv 2>/dev/null || true)
  fi
fi

if [ -z "${SUBSCRIPTION_ID}" ]; then
  echo "Error: subscriptionId not provided and could not be retrieved from 'az account'. Please run 'az login' or pass a subscriptionId." >&2
  exit 1
fi

# Basic date format sanity check (YYYY-MM-DD)
date_re='^[0-9]{4}-[0-9]{2}-[0-9]{2}$'
if ! [[ "${START_DATE}" =~ ${date_re} ]]; then
  echo "Error: startDate must be YYYY-MM-DD (was: ${START_DATE})" >&2
  usage
  exit 1
fi
if ! [[ "${END_DATE}" =~ ${date_re} ]]; then
  echo "Error: endDate must be YYYY-MM-DD (was: ${END_DATE})" >&2
  usage
  exit 1
fi

API_VERSION="2015-06-01-preview"

# Get an Azure access token (exit if az fails or returns empty)
if ! ACCESS_TOKEN=$(az account get-access-token --query accessToken -o tsv 2>/dev/null); then
  echo "Error: 'az account get-access-token' failed. Ensure az is installed and you are logged in (az login), or that a service principal is configured." >&2
  exit 1
fi

if [ -z "${ACCESS_TOKEN}" ] || [ "${ACCESS_TOKEN}" = "null" ]; then
  echo "Error: 'az account get-access-token' returned an empty access token. Make sure the account has the required permissions." >&2
  exit 1
fi

# Initial URL
URL="https://management.azure.com/subscriptions/${SUBSCRIPTION_ID}/providers/Microsoft.Commerce/UsageAggregates?api-version=${API_VERSION}&reportedStartTime=${START_DATE}&reportedEndTime=${END_DATE}&aggregationGranularity=Hourly&showDetails=true"

# Temp file for raw pages (use mktemp when available)
if command -v mktemp >/dev/null 2>&1; then
  TMP_FILE=$(mktemp)
else
  TMP_FILE="$(pwd)/raw_usage.json"
fi

# Ensure temporary file is cleaned up on exit
cleanup() {
  if [ -n "${TMP_FILE:-}" ] && [ -f "${TMP_FILE}" ]; then
    rm -f "${TMP_FILE}"
  fi
}
trap cleanup EXIT

# Initialize/clear the temp file
: > "$TMP_FILE"

echo "Fetching usage data from Azure..."
while [ -n "$URL" ]; do
    # Print the URL (will append count after the call completes)
    printf "Calling: %s" "$URL"

    # Call the API and capture body + HTTP status code. Fail if curl itself fails.
    HTTP_RESPONSE=$(curl -sS -w "\n%{http_code}" -H "Authorization: Bearer $ACCESS_TOKEN" -H "Content-Type: application/json" "$URL") || {
        echo "Error: Network request failed when calling $URL" >&2
        exit 1
    }

    # Split body and status
    HTTP_STATUS=$(printf "%s" "$HTTP_RESPONSE" | tail -n1)
    RESPONSE=$(printf "%s" "$HTTP_RESPONSE" | sed '$d')

    # Check HTTP status
    if [ "$HTTP_STATUS" -ge 400 ]; then
        echo "Error: HTTP $HTTP_STATUS returned from $URL" >&2
        echo "Response:" >&2
        echo "$RESPONSE" >&2
        exit 1
    fi

    # Validate JSON
    if ! printf "%s" "$RESPONSE" | jq -e . >/dev/null 2>&1; then
        echo "Error: Invalid JSON returned from $URL" >&2
        echo "$RESPONSE" >&2
        exit 1
    fi

    # Count values returned (safe fallback to 0 on jq errors)
    COUNT=$(printf "%s" "$RESPONSE" | jq -r 'if (.value == null) then 0 else (.value | length) end' 2>/dev/null || echo 0)

    # Append count to the previously printed Calling line and newline
    printf " (%s items)\n" "$COUNT"

    # Extract "value" array items and append to temp file
    printf "%s" "$RESPONSE" | jq '.value[]' >> "$TMP_FILE"

    # Get nextLink if exists
    URL=$(printf "%s" "$RESPONSE" | jq -r '.nextLink // empty')
done

echo "Wrapping into JSON array for Excel/Power BI..."

# If no data was collected, produce an empty value array. Otherwise use jq -s -c to assemble a compact JSON output.
if [ ! -s "$TMP_FILE" ]; then
  echo '{"value":[]}' > "$OUTPUT_FILE"
else
  if ! jq -s -c '{value: .}' "$TMP_FILE" > "$OUTPUT_FILE"; then
    echo "Error: failed to assemble final JSON from temporary file $TMP_FILE" >&2
    exit 1
  fi
fi

# Cleanup temporary file
rm -f "$TMP_FILE"

echo "Done! Output file: $OUTPUT_FILE"