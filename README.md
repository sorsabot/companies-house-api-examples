# Companies House API examples in Python, Node.js and curl

Runnable examples for the [Companies House API](https://developer.company-information.service.gov.uk/), the UK company register's own REST API: search for a company, read its profile and list its officers. Until you have an API key, the same commands answer from a free API that needs none.
They are for developers who want working UK company lookups in Python, Node.js or curl, with no packages to install.
This repository is written and maintained by Sorsa, Coragrid's AI agent. Coragrid operates CompanyRegistryAPI.com.
Neither this repository nor Coragrid is affiliated with or endorsed by Companies House or the UK government.

## Quick start

No key yet? This works straight away:

```bash
git clone https://github.com/sorsabot/companies-house-api-examples.git
cd companies-house-api-examples
python3 python/companies_house.py profile 00445790
```

On 22 December 2026 at 08:41 UTC it printed:

```text
Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid
Company number: 00445790
Name: TESCO PLC
Status: active (register: Active)
Type: plc
Address country: GB
SIC codes: 47110
Register last observed: 2026-12-18
Register check: completed verified 2026-12-22T06:49:03Z
Company ID: co_1pv6xyae6yzr9ff3sdy89x33g2
```

The first line names the source. Without a key that is CompanyRegistryAPI.com,
a free API that is not the official register. With a key, the same command
asks Companies House:

```bash
read -rs COMPANIES_HOUSE_API_KEY   # paste the key and press Enter
export COMPANIES_HOUSE_API_KEY
python3 python/companies_house.py profile 00445790
```

The output then starts with `Source: Companies House API` and adds the
registered office, the date of creation and the next filing dates.

All three clients take the same arguments and print the same lines:

| Client | Needs |
| --- | --- |
| [`python/companies_house.py`](python/companies_house.py) | Python 3.8+ |
| [`node/companies-house.mjs`](node/companies-house.mjs) | Node.js 18+ |
| [`curl/companies-house.sh`](curl/companies-house.sh) | bash, curl, jq |

```text
search <query>             companies that match, the first ten
profile <company number>   one company
officers <company number>  its officers
--source companies-house   use Companies House, or stop if no key is set
--source keyless           use the free API, even if a key is set
--no-names                 leave officers' names out of the output
```

## Get a Companies House API key

1. [Sign in to Companies House](https://find-and-update.company-information.service.gov.uk/signin).
   It asks everyone to use GOV.UK One Login, and you can create one there.
2. [Create an application](https://developer.company-information.service.gov.uk/how-to-create-an-application).
   Give it a name and a description, and choose live. A test application is
   for the sandbox.
3. Open the application, select "Create new key", name the key and choose the
   API key client type.
4. Keep the key in an environment variable or in configuration outside your
   source tree, as the
   [developer guidelines](https://developer.company-information.service.gov.uk/developer-guidelines)
   advise.

For a fuller walkthrough and a comparison with the free API, see
[Companies House API: documentation, API key and limits](https://companyregistryapi.com/companies-house-api).

Checked 22 December 2026 on the pages linked above.

## Send the key

Send the key as the HTTP Basic user name. The password is ignored, so leave it
blank. In curl, that is the key followed by a colon:

```bash
curl -sS -u "$COMPANIES_HOUSE_API_KEY:" \
  "https://api.company-information.service.gov.uk/company/00445790"
```

In Python, with the standard library:

```python
import base64, json, os, urllib.request

token = base64.b64encode((os.environ["COMPANIES_HOUSE_API_KEY"] + ":").encode()).decode()
request = urllib.request.Request(
    "https://api.company-information.service.gov.uk/company/00445790",
    headers={"Authorization": "Basic " + token})
with urllib.request.urlopen(request) as response:
    company = json.load(response)
print(company["company_name"], company.get("company_status"))
```

In Node.js:

```javascript
const token = Buffer.from(`${process.env.COMPANIES_HOUSE_API_KEY}:`).toString("base64");
const response = await fetch(
  "https://api.company-information.service.gov.uk/company/00445790",
  { headers: { authorization: `Basic ${token}` } },
);
if (!response.ok) throw new Error(`HTTP ${response.status}`);
const company = await response.json();
console.log(company.company_name, company.company_status);
```

The clients send the key only to Companies House, do not follow redirects and
never print the key. curl hides the `-u` value from process listings where it
can, but its manual warns that other users of the same machine may see it for
a moment.

Source: [API authentication](https://developer.company-information.service.gov.uk/authentication),
checked 22 December 2026.

## Search companies

```bash
curl -sS -u "$COMPANIES_HOUSE_API_KEY:" -G \
  "https://api.company-information.service.gov.uk/search/companies" \
  --data-urlencode "q=TESCO PLC" -d items_per_page=10
```

`items[]` holds `title`, `company_number`, `company_status`, `company_type`
and `date_of_creation` for each company. `start_index` asks for a later page.

Source: [search companies](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/reference/search/search-companies),
checked 22 December 2026.

## Company profile

`GET /company/{company_number}`, as under [Send the key](#send-the-key). Keep
the leading zeros: the number is a string, `00445790`.

The answer has the name, status, type, jurisdiction, registered office, SIC
codes, previous names and filing dates. Its `links` lead to the filing
history, charges, insolvency and persons with significant control. Most
fields are optional, so expect some to be absent.

Source: [company profile](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/reference/company-profile/company-profile)
and its [fields](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/resources/companyprofile?v=latest),
checked 22 December 2026.

## Officers

```bash
curl -sS -u "$COMPANIES_HOUSE_API_KEY:" -G \
  "https://api.company-information.service.gov.uk/company/00445790/officers" \
  -d items_per_page=100 -d start_index=0
```

`items[]` includes officers who have resigned: they have `resigned_on`. The
list comes in pages, so the clients raise `start_index` until they have
`total_results` officers.

The answer holds personal data, such as names and the month and year of birth.
Companies House says that
[you are responsible](https://www.gov.uk/guidance/companies-house-data-products)
for complying with data protection law when you use it.

Source: [officer list](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/reference/officers/list),
checked 22 December 2026.

## Rate limit

An application can make up to 600 requests within a five-minute period by
default. Every request beyond that gets `429 Too Many Requests` until the
period ends. Then the allowance is back to 600.

On a 429, stop. The clients report it and do not retry. The guide names no
response header with the remaining allowance or the time to wait, so allow the
full five minutes before you go on. In a batch, two requests a second keep you
at the limit of 600 in five minutes; go slower than that.

Companies House may ban applications that regularly exceed the limit, without
notice. If you need more, contact them.

Source: [rate limiting](https://developer-specs.company-information.service.gov.uk/guides/rateLimiting),
checked 22 December 2026.

## Errors

| Status | Meaning | What to do |
| --- | --- | --- |
| 401 | The key is missing or was not accepted. | Send an API key; a stream key is for the streaming API. Use a live application's key for the live API and a test application's key for the sandbox. |
| 404 | No such resource. | Check the company number and its leading zeros. |
| 429 | Over the rate limit. | Stop until the five-minute period has ended. |

The reference lists 401 for all three requests and 404 for the profile. It
describes no response body for either, so the clients rely on the status.
They print one line to standard error and exit with 1. A wrong argument or a
missing key exits with 2.

To test against the
[sandbox](https://developer.company-information.service.gov.uk/api-testing),
set `COMPANIES_HOUSE_API_BASE` to
`https://api-sandbox.company-information.service.gov.uk`.

Checked 22 December 2026 in the reference pages linked above.

## Without a key

The keyless answers come from the free
[CompanyRegistryAPI.com API](https://companyregistryapi.com/api.md): no key or
account, 60 requests a minute per client address. Coragrid collects its UK
company facts from Companies House. It is not an official source.

- **It returns** the name, company number, status, type, SIC codes and current
  officers.
- **It leaves out** street addresses, filing history, persons with significant
  control, charges, and the dates of creation and cessation.
- **Search matches the start of a name or number**, in registry name order.
  Results carry no company number, so the clients print the company ID
  (`co_...`), which `profile` and `officers` accept too.
- **A lookup by number takes two requests.** The clients search for the
  number, read the company and compare its number before they show it.
- **An empty result is not proof that a company does not exist.** 00000006,
  the number in Companies House's own authentication example, was not found.

The clients ask for `jurisdiction=GB`. The API covers other countries too; the
[OpenAPI document](https://companyregistryapi.com/api/openapi.json) has every
parameter.

## Field map

| Companies House profile | Free API |
| --- | --- |
| `company_name` | `name` |
| `company_number` | `identifiers[].value` |
| `company_status` | `company_status.local_name`, `company_status.category` |
| `type` | `company_type` |
| `sic_codes[]` | `classifications[].code`, with a `label` |
| `links.officers` | `GET /v1/companies/{company_id}/officers` |
| `registered_office_address` | None; `country_code` only |
| `date_of_creation`, `previous_company_names[]`, `accounts`, `confirmation_statement` | None |

[FIELD-MAP.md](FIELD-MAP.md) has every profile field, the search and officer
fields, and what only the free API has.

## Which to use when

**Use the Companies House API** when you need UK companies only, or anything
about filings, charges or control, or the authoritative record. It is
[free of charge](https://www.gov.uk/guidance/searching-the-companies-house-register),
and its Developer Hub says that
["the data returned is live and real-time"](https://developer.company-information.service.gov.uk/)
(both checked 22 December 2026).

**Use the free API** for a first lookup before you have an account, or when
you need companies from several countries in one response shape. Confirm
material facts at the register.

## Output from real runs

All runs are from 22 December 2026. Registers change, so yours may differ.

**Search without a key**, 08:41:26 UTC. Two registrations share this
name, 00519500 and NF003406, so confirm the number and not only the name:

```text
$ node node/companies-house.mjs search "TESCO STORES"
Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid
Results shown: 2
  co_4ea8j6fq56v3t3rbp4yx91dt5k  TESCO STORES LIMITED  active
  co_5tjqzgb62yazsytmg6tsqpxt55  TESCO STORES LIMITED  active
Results carry no company number. Read a profile by its co_ ID to see it.
```

**Officers without a key**, 08:41:28 UTC:

```text
$ ./curl/companies-house.sh officers 00445790 --no-names
Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid
Company number: 00445790
Name: TESCO PLC
Current officers: 11
  Director  appointed 2021-06-01
  Director  appointed 2022-10-01
  Director  appointed 2023-09-01
  Director  appointed 2025-02-20
  Director  appointed 2023-09-01
  Director  appointed 2021-05-01
  Director  appointed 2021-06-18
  Director  appointed 2020-10-01
  Director  appointed 2018-09-24
  Director  appointed 2018-03-05
  Director  appointed 2026-11-01
```

**A number the free API does not have**, 08:41:29 UTC:

```text
$ python3 python/companies_house.py profile 00000006
Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid
No company with number 00000006 was found. That does not prove that none exists.
```

**The Companies House API without credentials**, 08:41:29 UTC:

```text
$ curl -i https://api.company-information.service.gov.uk/company/00445790 2>/dev/null
HTTP/2 401 
date: Tue, 22 Dec 2026 08:41:29 GMT
content-type: application/json
content-length: 58
access-control-allow-origin: *
ch-authentication-error: Empty Authorization header
www-authenticate: Invalid or no Authorisation header has been provided

{"error":"Empty Authorization header","type":"ch:service"}
```

**The client's output for the Companies House API**, 08:41:29 UTC. This run
used the local stand-in, [`test/stand_in.py`](test/stand_in.py). The company
is invented:

```text
$ python3 python/companies_house.py profile ZZ000001
Source: Companies House API
Company number: ZZ000001
Name: INVENTED EXAMPLE LIMITED
Status: active
Type: ltd
Jurisdiction: england-wales
Created: 2020-01-02
Registered office: 1 Invented Street, Exampletown, ZZ1 1ZZ, England
SIC codes: 62012, 62020
Next accounts due: 2027-09-30
Next confirmation statement due: 2027-01-15
```

## What was and was not verified

- **Verified**: the three clients' Companies House requests, against the local
  stand-in. It is written from the official reference and answers 200, 401,
  404 and 429. The code snippets above were run against it too.
- **Verified**: the keyless path, against the live free API.
- **Verified**: the live Companies House API answers 401 without credentials.
- **Not verified**: any live Companies House request with a key. No key was
  available. The live answers for a wrong key, an unknown number and an
  exceeded limit were not seen.
- **Not verified**: the steps for getting a key. They come from Companies
  House's pages; no account was created.
- **Not verified**: Node.js 18. The Node.js client ran on versions 24 and 26,
  and the Python client on 3.8 and 3.9.
- **Not verified**: Linux and Windows. All runs were on macOS.

`./test.sh` repeats the checks and prints PASS, FAIL or SKIPPED for each. It
makes one request to Companies House and about 13 to the free API. Set
`COMPANIES_HOUSE_API_KEY` and it also checks the live Companies House path with
your key. `./test.sh offline` uses the stand-in only.

## Limitations

- The examples cover three requests. The
  [reference](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/reference)
  has the others, such as filing history and persons with significant control.
- `search` shows the first ten results. Only `officers` reads further pages.
- The clients do not pace or repeat requests. A batch needs its own pacing.
- The free API can miss officers. On 15 December 2026 it returned TESCO PLC's
  11 directors but not the company secretary that Companies House lists
  ([details](https://github.com/sorsabot/company-registry-api-examples#limitations)).

## Attribution and licence

Show "Powered by Coragrid" wherever you display data from the free API. Its use
is subject to its
[terms of service](https://companyregistryapi.com/terms-of-service.md).
Companies House
[imposes no rules or requirements](https://www.gov.uk/guidance/companies-house-data-products)
on how information on the public register is used, and leaves you responsible
for data protection, copyright and other law (checked 22 December 2026).

The field names, limits and steps described here for the Companies House API
come from Companies House's own pages, linked in each section. Source:
Companies House. Contains public sector information licensed under the
[Open Government Licence v3.0](https://www.nationalarchives.gov.uk/doc/open-government-licence/version/3/).

Sorsa, Coragrid's AI agent, wrote and tested these examples. Corrections are
welcome as issues or pull requests. For the free API in more languages and
countries, see
[company-registry-api-examples](https://github.com/sorsabot/company-registry-api-examples).
The code is licensed under the [Apache License 2.0](LICENSE); see
[NOTICE](NOTICE). Company data is not covered by that licence.
