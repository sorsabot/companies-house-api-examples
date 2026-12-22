#!/usr/bin/env bash
# Look up a UK company with the Companies House API, curl and jq.
#
#   ./companies-house.sh search "TESCO PLC"
#   ./companies-house.sh profile 00445790
#   ./companies-house.sh officers 00445790
#
# With COMPANIES_HOUSE_API_KEY set, requests go to the Companies House Public
# Data API. Without it, they go to the free CompanyRegistryAPI.com API, which
# needs no key and is not the official register. --source companies-house or
# --source keyless forces one of them; --no-names leaves officers' names out.
{ set +x; } 2>/dev/null # keep the key out of the trace of "bash -x"
set -euo pipefail

COMPANIES_HOUSE=${COMPANIES_HOUSE_API_BASE:-https://api.company-information.service.gov.uk}
KEYLESS=${COMPANY_REGISTRY_API_BASE:-https://api.companyregistryapi.com}

usage() {
  echo "companies-house.sh: $1" >&2
  echo "Usage: companies-house.sh [--source companies-house|keyless] [--no-names]" \
    "search|profile|officers <query or company number>" >&2
  exit 2
}

fail() {
  echo "$1" >&2
  exit 1
}

# In every request, -q ignores ~/.curlrc, where a "verbose" line would print
# the Authorization header, and -w adds the HTTP status as a last line.

# official PATH [CURL OPTION...]: GET from Companies House. The key is the
# HTTP Basic user name and the password after the colon is blank.
official() {
  local path=$1 reply status
  shift
  reply=$(curl -q -sS --max-time 20 -w '\n%{http_code}' \
    -u "$COMPANIES_HOUSE_API_KEY:" -G "$@" "$COMPANIES_HOUSE$path") ||
    fail "Companies House API: no usable response"
  status=${reply##*$'\n'}
  case $status in
    200) printf '%s\n' "${reply%$'\n'*}" ;;
    401) fail "Companies House API: 401 Unauthorized. The key was not accepted. Check that COMPANIES_HOUSE_API_KEY holds an API key, not a stream key, and that its application is for this environment (live or test)." ;;
    404) fail "Companies House API: 404 Not Found. No record for that company number. Check the number, including any leading zeros." ;;
    429) fail "Companies House API: 429 Too Many Requests. The default limit is 600 requests in five minutes. Stop, and try again when the five-minute period has ended." ;;
    *) fail "Companies House API: HTTP $status." ;;
  esac
}

# keyless PATH [CURL OPTION...]: GET from the free API. Errors are problem
# documents with a code and a detail; 429 also has a Retry-After header.
keyless() {
  local path=$1 reply status wait
  shift
  reply=$(curl -q -sS --max-time 20 -w '\n%{http_code}' -D "$headers" \
    -G "$@" "$KEYLESS$path") || fail "CompanyRegistryAPI.com: no usable response"
  status=${reply##*$'\n'}
  reply=${reply%$'\n'*}
  if [ "$status" = 200 ]; then
    printf '%s\n' "$reply"
  else
    wait=$(tr -d '\r' <"$headers" | sed -n 's/^[Rr]etry-[Aa]fter: *//p')
    fail "CompanyRegistryAPI.com: $status $(jq -r '"\(.code // "error"). \(.detail // "No detail.")"' \
      <<<"$reply" 2>/dev/null || echo "error. No detail.")${wait:+ Try again in $wait seconds.}"
  fi
}

official_search() {
  official /search/companies --data-urlencode "q=$1" -d items_per_page=10 | jq -r '
    "Results shown: \(.items // [] | length) (total_results: \(.total_results // "not given"))",
    (.items[]? | "  " + ([.company_number, .title, .company_status, .company_type,
      (.date_of_creation // empty | "created " + .)] | map(select(.)) | join("  ")))'
}

# Two jq functions: "Label: value", and the current national registry number
# that a keyless company record has in GB.
SHOW='def show(title; value):
  "\(title): \(value | if . == null or . == "" then "not given" else . end)";'
GB_NUMBER='def gb_number: first(.data.identifiers[]? | select(
  .scheme == "national_registry_number" and .status != "ended"
  and (.country_scope // "" | startswith("GB"))) | .value) // null;'

official_profile() {
  official "/company/$1" | jq -r "$SHOW"'
    show("Company number"; .company_number),
    show("Name"; .company_name),
    show("Status"; .company_status),
    show("Type"; .type),
    show("Jurisdiction"; .jurisdiction),
    show("Created"; .date_of_creation),
    show("Registered office"; .registered_office_address // {} |
      [.care_of, .po_box, .premises, .address_line_1, .address_line_2,
       .locality, .region, .postal_code, .country] | map(select(.)) | join(", ")),
    show("SIC codes"; .sic_codes // [] | join(", ")),
    show("Next accounts due"; .accounts.next_accounts.due_on),
    show("Next confirmation statement due"; .confirmation_statement.next_due)'
}

# The officer list comes in pages: ask for the next one until all are read.
official_officers() {
  local pages="" page seen=0 found total
  while :; do
    page=$(official "/company/$1/officers" -d items_per_page=100 -d "start_index=$seen")
    pages+=$page$'\n'
    found=$(jq '.items // [] | length' <<<"$page")
    total=$(jq '.total_results // 0' <<<"$page")
    seen=$((seen + found))
    if [ "$found" -eq 0 ] || [ "$seen" -ge "$total" ]; then break; fi
  done
  jq -rs --argjson names "$2" '
    "Officers: \(map(.items // []) | add | length) (active: \(last.active_count // "not given"), resigned: \(last.resigned_count // "not given"))",
    (.[].items[]? | "  " + ([(if $names then .name else null end), .officer_role,
      (.appointed_on // empty | "appointed " + .), (.resigned_on // empty | "resigned " + .)]
      | map(select(.)) | join("  ")))' <<<"$pages"
}

keyless_search() {
  keyless /v1/search --data-urlencode "q=$1" -d jurisdiction=GB -d limit=10 | jq -r '
    "Results shown: \(.data | length)\(if .next_cursor then " (more exist)" else "" end)",
    (.data[] | "  " + ([.id, .name, (.company_status
      | if type == "object" then .category else . end) // "not given"]
      | map(select(.)) | join("  "))),
    if .data == [] then "An empty result does not prove that no such company exists."
    else "Results carry no company number. Read a profile by its co_ ID to see it." end'
}

keyless_company() {
  local reply current
  reply=$(keyless "/v1/companies/$1") || exit
  current=$(jq -r '.data.lifecycle | select(.status == "redirected") | .canonical_id // empty' <<<"$reply")
  if [ -n "$current" ]; then reply=$(keyless "/v1/companies/$current") || exit; fi
  printf '%s\n' "$reply"
}

# A search matches the start of a number and its results carry no numbers, so
# read each candidate and compare. Prints nothing when none has the number.
keyless_find() {
  local ids id reply
  ids=$(keyless /v1/search --data-urlencode "q=$1" -d jurisdiction=GB -d limit=5 | jq -r '.data[].id') || exit
  for id in $ids; do
    reply=$(keyless_company "$id") || exit
    if [ "$(jq -r "$GB_NUMBER gb_number" <<<"$reply")" = "$1" ]; then
      printf '%s\n' "$reply"
      return
    fi
  done
}

keyless_read() { # LOOKUP NUMBER_OR_ID NAMES
  local reply id
  if [[ $2 == co_* ]]; then reply=$(keyless_company "$2"); else reply=$(keyless_find "$2"); fi
  if [ -z "$reply" ]; then
    echo "No company with number $2 was found. That does not prove that none exists."
    exit 1
  fi
  jq -r --arg lookup "$1" "$SHOW $GB_NUMBER"'
    show("Company number"; gb_number), (.data | show("Name"; .name),
    if $lookup == "officers" then empty else
      show("Status"; .company_status | if type == "object" then
        (.category // "not given") + (if .local_name then " (register: \(.local_name))" else "" end)
        else . end),
      show("Type"; .company_type),
      show("Address country"; .country_code),
      show("SIC codes"; [.classifications[]? | select(.scheme | startswith("uk_sic")) | .code] | join(", ")),
      show("Register last observed"; .as_of_date),
      show("Register check"; .register_check // {} | [.status, .outcome, .checked_at] | map(select(.)) | join(" ")),
      show("Company ID"; .id)
    end)' <<<"$reply"
  if [ "$1" = officers ]; then
    id=$(jq -r .data.id <<<"$reply")
    keyless "/v1/companies/$id/officers" | jq -r --argjson names "$3" '
      "Current officers: \(.data | length)\(if .has_more then " (the register lists more)" else "" end)",
      (.data[] | "  " + ([(if $names then .name else null end), (.roles // [] | join(", ")),
        (.appointed_on // empty | "appointed " + .)] | map(select(. != null and . != "")) | join("  ")))'
  fi
}

for tool in curl jq; do
  command -v "$tool" >/dev/null || usage "$tool is needed on PATH"
done

source="" names=true words=()
while [ $# -gt 0 ]; do
  case $1 in
    --source) source=${2:-none}; shift ;;
    --no-names) names=false ;;
    --*) usage "unknown option $1" ;;
    *) words+=("$1") ;;
  esac
  if [ $# -gt 0 ]; then shift; fi
done
[ ${#words[@]} -eq 2 ] || usage "give one command and one value"
lookup=${words[0]} value=${words[1]}
case $lookup in search | profile | officers) ;; *) usage "give one command and one value" ;; esac

COMPANIES_HOUSE_API_KEY=${COMPANIES_HOUSE_API_KEY:-}
COMPANIES_HOUSE_API_KEY=${COMPANIES_HOUSE_API_KEY//[[:space:]]/}
if [ -z "$source" ]; then
  if [ -n "$COMPANIES_HOUSE_API_KEY" ]; then source=companies-house; else source=keyless; fi
fi
if [ "$lookup" != search ]; then
  if [ "$source" != keyless ] || [[ $value != co_* ]]; then
    value=$(tr '[:lower:]' '[:upper:]' <<<"$value")
  fi
  [[ $value =~ ^(co_[0-9a-z]{26}|[0-9A-Z]+)$ ]] || usage "give a company number such as 00445790"
fi

case $source in
  companies-house)
    [ -n "$COMPANIES_HOUSE_API_KEY" ] ||
      usage "set COMPANIES_HOUSE_API_KEY to use the Companies House API"
    echo "Source: Companies House API"
    case $lookup in
      search) official_search "$value" ;;
      profile) official_profile "$value" ;;
      officers) official_officers "$value" "$names" ;;
    esac
    ;;
  keyless)
    echo "Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid"
    headers=$(mktemp)
    trap 'rm -f "$headers"' EXIT
    case $lookup in
      search) keyless_search "$value" ;;
      *) keyless_read "$lookup" "$value" "$names" ;;
    esac
    ;;
  *) usage "unknown source" ;;
esac
