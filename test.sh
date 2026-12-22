#!/usr/bin/env bash
# Checks the three clients. Prints PASS, FAIL or SKIPPED per check and exits
# non-zero when any check fails.
#
#   ./test.sh            everything, in about ten seconds
#   ./test.sh offline    only the checks against the local stand-in
#
# Offline: every client against test/stand_in.py, with an invented key.
# Live: one request to the Companies House API without credentials, and about
# 13 paced requests to the free CompanyRegistryAPI.com API (limit: 60 a
# minute). With COMPANIES_HOUSE_API_KEY set, also about ten requests to the
# Companies House API with that key.
#
# Needs python3, node 18 or later, curl and jq.
set -uo pipefail
cd "$(dirname "$0")" || exit 2

for tool in python3 node curl jq; do
  command -v "$tool" >/dev/null || { echo "test.sh needs $tool on PATH" >&2; exit 2; }
done

# Take the real key, if any, out of the environment of the offline checks.
live_key=${COMPANIES_HOUSE_API_KEY:-}
live_key=${live_key//[[:space:]]/}
unset COMPANIES_HOUSE_API_KEY COMPANIES_HOUSE_API_BASE COMPANY_REGISTRY_API_BASE
export NO_PROXY=127.0.0.1 no_proxy=127.0.0.1

test_key=invented-test-key
basic() { printf '%s:' "$1" | base64 | tr -d '\n'; }
secrets=("$test_key" "$(basic "$test_key")")
if [ -n "$live_key" ]; then secrets+=("$live_key" "$(basic "$live_key")"); fi

tmp=$(mktemp -d)
server=""
stop() {
  if [ -n "$server" ]; then
    kill "$server"
    wait "$server"
  fi 2>/dev/null
  rm -rf "$tmp"
}
trap stop EXIT

leaks() { # TEXT: does it contain a key, plain or as a Basic credential?
  local secret
  for secret in "${secrets[@]}"; do
    case $1 in *"$secret"*) return 0 ;; esac
  done
  return 1
}

# expect NAME STATUS PATTERNS COMMAND...: PASS if COMMAND exits with STATUS,
# its output matches every line of PATTERNS (extended regular expressions; a
# leading "!" means it must not match) and no key appears in it.
expect() {
  local name=$1 want=$2 patterns=$3 output got=0 pattern problem=""
  shift 3
  output=$("$@" 2>&1) || got=$?
  if leaks "$output"; then
    echo "FAIL     $name: a key appears in the output (withheld)"
    return
  fi
  [ "$got" -eq "$want" ] || problem="exit status $got, expected $want"
  while IFS= read -r pattern; do
    case $pattern in
      !*) ! grep -Eq -- "${pattern#!}" <<<"$output" || problem="unwanted match for /${pattern#!}/" ;;
      *) grep -Eq -- "$pattern" <<<"$output" || problem="no match for /$pattern/" ;;
    esac
  done <<<"$patterns"
  if [ -z "$problem" ]; then
    echo "PASS     $name"
  else
    echo "FAIL     $name: $problem"
    printf '%s\n' "$output" | tail -n 12 | sed 's/^/           | /'
  fi
}

client() { # NAME ARGUMENT...
  local name=$1
  shift
  case $name in
    python) python3 python/companies_house.py "$@" ;;
    node) node node/companies-house.mjs "$@" ;;
    curl) ./curl/companies-house.sh "$@" ;;
  esac
}

with_key() { # KEY COMMAND...: a subshell, so the key is on no command line
  (export COMPANIES_HOUSE_API_KEY=$1 && shift && "$@")
}

label='^Source: CompanyRegistryAPI\.com, not the official register\. Powered by Coragrid$'

# --------------------------------------------------------------------------

offline_client() {
  local c=$1 n=$'\n'
  export COMPANIES_HOUSE_API_BASE=$stand_in COMPANY_REGISTRY_API_BASE=$stand_in

  expect "$c, key: search" 0 \
    "^Source: Companies House API$n^Results shown: 2 \(total_results: 2\)$n^  ZZ000001  INVENTED EXAMPLE LIMITED  active  ltd  created 2020-01-02$" \
    with_key "$test_key" client "$c" search "invented example"
  expect "$c, key: search without a match" 0 "^Results shown: 0 " \
    with_key "$test_key" client "$c" search "nothing like this"
  expect "$c, key: profile" 0 \
    "^Name: INVENTED EXAMPLE LIMITED$n^Registered office: 1 Invented Street, Exampletown, ZZ1 1ZZ, England$n^SIC codes: 62012, 62020$n^Next accounts due: 2027-09-30$" \
    with_key "$test_key" client "$c" profile zz000001
  expect "$c, key: officers, over two pages" 0 \
    "^Officers: 3 \(active: 2, resigned: 1\)$n^  INVENTED NOMINEES LIMITED  corporate-nominee-director  appointed 2020-01-02  resigned 2021-03-04$" \
    with_key "$test_key" client "$c" officers ZZ000001
  expect "$c, key: officers without names" 0 "^  corporate-secretary  appointed 2020-01-02$" \
    with_key "$test_key" client "$c" officers ZZ000001 --no-names
  expect "$c, key: 401 is reported" 1 "^Companies House API: 401 Unauthorized\." \
    with_key a-wrong-key client "$c" profile ZZ000001
  expect "$c, key: 404 is reported" 1 "^Companies House API: 404 Not Found\." \
    with_key "$test_key" client "$c" profile ZZ000404
  expect "$c, key: 429 is reported" 1 "^Companies House API: 429 Too Many Requests\. .*five-minute" \
    with_key invented-over-limit client "$c" search "once-$c"
  expect "$c, key: 429 is not retried" 0 "^1$" grep -c "q=once-$c" "$tmp/requests"
  expect "$c, key: a redirect is not followed" 1 "^Companies House API: HTTP 302\.$" \
    with_key "$test_key" client "$c" profile ZZ000302
  expect "$c, --source companies-house without a key" 2 "set COMPANIES_HOUSE_API_KEY" \
    client "$c" --source companies-house profile ZZ000001

  expect "$c, no key: search" 0 "$label$n^  co_00000000000000000invented1  INVENTED EXAMPLE LIMITED  active$" \
    client "$c" search "invented example"
  expect "$c, no key: profile" 0 "$label$n^Company number: ZZ000001$n^Status: active \(register: Active\)$" \
    client "$c" profile ZZ000001
  expect "$c, no key: officers" 0 "$label$n^Current officers: 1$n^  INVENTED DIRECTORS LIMITED  Corporate Director  appointed 2021-03-04$" \
    client "$c" officers ZZ000001
  expect "$c, no key: the start of a number is not a match" 1 "$label$n^No company with number ZZ0000 was found\." \
    client "$c" profile ZZ0000
  expect "$c, no key: 404 is reported" 1 "$label$n^CompanyRegistryAPI\.com: 404 not_found\." \
    client "$c" profile co_00000000000000000invented2
  expect "$c, no key: 429 is reported with its wait" 1 "$label$n^CompanyRegistryAPI\.com: 429 rate_limited\. .*30 seconds\.$" \
    client "$c" search "OVER LIMIT"
  expect "$c, no key: a failed search is not reported as no match" 1 "429 rate_limited$n!No company" \
    client "$c" profile ZZ000429
  expect "$c, --source keyless sends no credentials" 0 "$label" \
    with_key "$test_key" client "$c" --source keyless profile ZZ000001

  COMPANIES_HOUSE_API_BASE=http://127.0.0.1:1
  expect "$c, key: no connection is reported" 1 "^Companies House API: no usable response" \
    with_key "$test_key" client "$c" profile ZZ000001
}

# snippet LANGUAGE COMMAND...: run the README's official requests in LANGUAGE
# against the stand-in, with the invented company in place of the real one.
snippet() {
  local language=$1
  shift
  awk -v fence="\`\`\`$language" '
    $0 == fence { inside = 1; block = ""; next }
    /^```$/ && inside { inside = 0
      if (block ~ /api\.company-information/) printf "%s", block; next }
    inside { block = block $0 "\n" }' README.md |
    sed -e "s#https://api.company-information.service.gov.uk#$stand_in#" \
      -e 's/00445790/ZZ000001/g; s/TESCO PLC/invented example/g' | "$@"
}

readme_curl() { # print each request's status and address instead of its body
  {
    printf '%s\n' 'curl() { command curl -q -s -o /dev/null -w "%{http_code} %{url_effective}\n" "$@"; }'
    snippet bash cat
  } | bash
}

same_output() {
  cmp "$tmp/same.python" "$tmp/same.node" && cmp "$tmp/same.python" "$tmp/same.curl"
}

offline_shared() {
  local lookup c n=$'\n'
  export COMPANIES_HOUSE_API_BASE=$stand_in COMPANY_REGISTRY_API_BASE=$stand_in
  for lookup in search profile officers; do
    for source in companies-house keyless; do
      for c in python node curl; do
        with_key "$test_key" client "$c" --source "$source" "$lookup" ZZ000001 >"$tmp/same.$c" 2>&1
      done
      expect "the three clients print the same: $lookup, $source" 0 "" \
        same_output
    done
  done

  expect "stand-in: 401 without credentials" 0 '"error": "Empty Authorization header".*401$' \
    curl -q -sS -w '%{http_code}' "$stand_in/company/ZZ000001"

  expect "the README's Python snippet" 0 "^INVENTED EXAMPLE LIMITED active$" \
    with_key "$test_key" snippet python python3 -
  expect "the README's Node.js snippet" 0 "^INVENTED EXAMPLE LIMITED active$" \
    with_key "$test_key" snippet javascript node --input-type=module -
  expect "the README's curl requests" 0 \
    "^200 .*/search/companies\?q=$n^200 .*/company/ZZ000001$n^200 .*/company/ZZ000001/officers\?$n!^[^2]" \
    with_key "$test_key" readme_curl

  # Debug output must not show the key either. expect looks for it.
  printf 'verbose\n' >"$tmp/.curlrc"
  expect "curl: bash -x and a verbose .curlrc do not show the key" 0 "INVENTED EXAMPLE LIMITED" \
    with_key "$test_key" env HOME="$tmp" CURL_HOME="$tmp" \
    bash -x curl/companies-house.sh profile ZZ000001
  expect "node: NODE_DEBUG does not show the key" 0 "INVENTED EXAMPLE LIMITED" \
    with_key "$test_key" env NODE_DEBUG='*' node node/companies-house.mjs profile ZZ000001
  expect "python: development mode does not show the key" 0 "INVENTED EXAMPLE LIMITED" \
    with_key "$test_key" python3 -X dev python/companies_house.py profile ZZ000001
}

live_shared() {
  expect "Companies House API without credentials answers 401" 0 "401$" \
    curl -q -sS --max-time 20 -w '\n%{http_code}' \
    https://api.company-information.service.gov.uk/company/00445790

  local c n=$'\n'
  for c in python node curl; do
    expect "$c, no key, live: search" 0 "$label$n^  co_[0-9a-z]{26}  TESCO PLC  active$" \
      client "$c" search "TESCO PLC"
    sleep 1
    expect "$c, no key, live: profile" 0 "$label$n^Company number: 00445790$n^Name: TESCO PLC$" \
      client "$c" profile 00445790
    sleep 1
  done
  expect "python, no key, live: officers" 0 "$label$n^Current officers: [1-9]$n^  Director  appointed " \
    client python officers 00445790 --no-names
  sleep 1
  expect "node, no key, live: unknown number" 1 "$label$n^No company with number ZZ999999 was found\." \
    client node profile ZZ999999
}

live_key_checks() {
  local c n=$'\n' reason="COMPANIES_HOUSE_API_KEY is not set"
  for c in python node curl; do
    if [ -z "$live_key" ]; then
      echo "SKIPPED  $c, key, live: search, profile and officers ($reason)"
      continue
    fi
    expect "$c, key, live: search" 0 "^  00445790  TESCO PLC  active  plc  " \
      with_key "$live_key" client "$c" search "TESCO PLC"
    expect "$c, key, live: profile" 0 "^Company number: 00445790$n^Name: TESCO PLC$" \
      with_key "$live_key" client "$c" profile 00445790
    expect "$c, key, live: officers" 0 "^Officers: [1-9]$n^  director  appointed " \
      with_key "$live_key" client "$c" officers 00445790 --no-names
    sleep 1
  done
}

# --------------------------------------------------------------------------
# The parts are independent of each other, so run them side by side.

: >"$tmp/requests"
python3 test/stand_in.py "$tmp/port" "$tmp/requests" &
server=$!
for _ in $(seq 100); do [ -s "$tmp/port" ] && break; sleep 0.1; done
[ -s "$tmp/port" ] || { echo "FAIL     the stand-in server did not start"; exit 1; }
stand_in=http://127.0.0.1:$(cat "$tmp/port")

parts=()
start() { # PART COMMAND...
  local part=$1
  shift
  "$@" >"$tmp/$part.txt" 2>&1 &
  parts+=("$part:$!")
}
for c in python node curl; do start "offline-$c" offline_client "$c"; done
start offline-shared offline_shared
if [ "${1:-}" = offline ]; then
  echo "SKIPPED  every live check (offline was asked for)" >"$tmp/live.txt"
  parts+=("live:")
else
  start live live_shared
  start live-key live_key_checks
fi
for part in "${parts[@]}"; do
  if [ -n "${part#*:}" ]; then wait "${part#*:}"; fi
  tee -a "$tmp/report" <"$tmp/${part%%:*}.txt"
done

{
  expect "the free API never receives credentials" 1 "^0$" \
    grep -c '^credentials /v1/' "$tmp/requests"
  if leaks "$(cat "$tmp/report" "$tmp"/same.*)"; then
    echo "FAIL     a key appears in the output of the checks"
  else
    echo "PASS     no key appears in any output"
  fi
} | tee -a "$tmp/report"

passed=$(grep -c '^PASS' "$tmp/report")
failed=$(grep -c '^FAIL' "$tmp/report")
skipped=$(grep -c '^SKIPPED' "$tmp/report")
echo
echo "$passed passed, $failed failed, $skipped skipped."
[ "$failed" -eq 0 ]
