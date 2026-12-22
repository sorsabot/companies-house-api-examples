#!/usr/bin/env python3
"""Look up a UK company with the Companies House API.

    python3 companies_house.py search "TESCO PLC"
    python3 companies_house.py profile 00445790
    python3 companies_house.py officers 00445790

With COMPANIES_HOUSE_API_KEY set, requests go to the Companies House Public
Data API. Without it, they go to the free CompanyRegistryAPI.com API, which
needs no key and is not the official register. --source forces one of them.

Python 3.8 or later, standard library only. The key is read from the
environment and sent only to Companies House. It is never printed.
"""

import argparse
import base64
import http.client
import json
import os
import re
import sys
import urllib.error
import urllib.parse
import urllib.request

COMPANIES_HOUSE = "https://api.company-information.service.gov.uk"
KEYLESS = "https://api.companyregistryapi.com"


class ApiError(Exception):
    """A request failed. The message never contains the key."""


class NoRedirect(urllib.request.HTTPRedirectHandler):
    """Report a redirect as an error, so the key never follows one."""

    def redirect_request(self, *args):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def get_json(base, path, params=None, key=None):
    url = base + path
    if params:
        url += "?" + urllib.parse.urlencode(params)
    request = urllib.request.Request(url, headers={
        "Accept": "application/json",
        "User-Agent": "companies-house-api-examples"})
    if key:
        # HTTP Basic: the key is the user name and the password is blank.
        token = base64.b64encode((key + ":").encode("utf-8")).decode("ascii")
        request.add_header("Authorization", "Basic " + token)
    with OPENER.open(request, timeout=20) as response:
        return json.loads(response.read().decode("utf-8"))


class CompaniesHouse:
    """The Companies House Public Data API. Needs an API key."""

    def __init__(self, key, base=COMPANIES_HOUSE):
        self._key = key
        self.base = base

    def search(self, query, limit=10):
        return self._get("/search/companies", {"q": query, "items_per_page": limit})

    def profile(self, number):
        return self._get("/company/" + urllib.parse.quote(number, safe=""))

    def officers(self, number):
        """The officer list with every page's items, resigned officers included."""
        path = "/company/" + urllib.parse.quote(number, safe="") + "/officers"
        items = []
        while True:
            page = self._get(path, {"items_per_page": 100, "start_index": len(items)})
            found = page.get("items") or []
            items += found
            if not found or len(items) >= page.get("total_results", 0):
                return dict(page, items=items)

    def _get(self, path, params=None):
        try:
            return get_json(self.base, path, params, self._key)
        except urllib.error.HTTPError as error:
            raise ApiError("Companies House API: " + self._explain(error.code)) from None
        except (OSError, ValueError, http.client.HTTPException) as error:
            raise ApiError("Companies House API: no usable response ({})".format(
                type(error).__name__)) from None

    @staticmethod
    def _explain(status):
        if status == 401:
            return ("401 Unauthorized. The key was not accepted. Check that "
                    "COMPANIES_HOUSE_API_KEY holds an API key, not a stream key, "
                    "and that its application is for this environment (live or test).")
        if status == 404:
            return ("404 Not Found. No record for that company number. "
                    "Check the number, including any leading zeros.")
        if status == 429:
            return ("429 Too Many Requests. The default limit is 600 requests in "
                    "five minutes. Stop, and try again when the five-minute "
                    "period has ended.")
        return "HTTP {}.".format(status)


class KeylessLookup:
    """The free CompanyRegistryAPI.com API. No key; not the official register."""

    def __init__(self, base=KEYLESS):
        self.base = base

    def search(self, query, limit=10):
        """Match the start of a name or number among companies registered in GB."""
        return self._get("/v1/search", {"q": query, "jurisdiction": "GB", "limit": limit})

    def company(self, company_id):
        company = self._get("/v1/companies/" + company_id)["data"]
        current = company["lifecycle"].get("canonical_id")
        if company["lifecycle"]["status"] == "redirected" and current:
            company = self._get("/v1/companies/" + current)["data"]
        return company

    def find(self, number):
        """The company with exactly this number, or None.

        A search matches the start of a number and its results carry no
        numbers, so read each candidate and compare.
        """
        for hit in self.search(number, limit=5)["data"]:
            company = self.company(hit["id"])
            entry = gb_number(company)
            if entry and entry["value"] == number:
                return company
        return None

    def officers(self, company_id):
        return self._get("/v1/companies/" + company_id + "/officers")

    def _get(self, path, params=None):
        try:
            return get_json(self.base, path, params)
        except urllib.error.HTTPError as error:
            raise ApiError("CompanyRegistryAPI.com: " + self._explain(error)) from None
        except (OSError, ValueError, http.client.HTTPException) as error:
            raise ApiError("CompanyRegistryAPI.com: no usable response ({})".format(
                type(error).__name__)) from None

    @staticmethod
    def _explain(error):
        try:
            problem = json.loads(error.read().decode("utf-8"))
        except (OSError, ValueError):
            problem = {}
        text = "{} {}. {}".format(error.code, problem.get("code", "error"),
                                  problem.get("detail", "No detail."))
        wait = error.headers.get("Retry-After")
        return text + (" Try again in {} seconds.".format(wait) if wait else "")


def gb_number(company):
    """The current national registry number scoped to GB, or None."""
    for entry in company.get("identifiers") or []:
        if (entry["scheme"] == "national_registry_number"
                and entry.get("country_scope", "").startswith("GB")
                and entry.get("status") != "ended"):
            return entry
    return None


def category(company):
    status = company.get("company_status") or {}
    return status if isinstance(status, str) else status.get("category", "not given")


def row(*fields):
    print("  " + "  ".join(str(field) for field in fields if field))


def show(label, value):
    print("{}: {}".format(label, value if value else "not given"))


# --------------------------------------------------------------------------
# With a key: the Companies House API.

def official(args, key):
    api = CompaniesHouse(key, os.environ.get("COMPANIES_HOUSE_API_BASE") or COMPANIES_HOUSE)
    print("Source: Companies House API")

    if args.command == "search":
        page = api.search(args.value)
        items = page.get("items") or []
        print("Results shown: {} (total_results: {})".format(
            len(items), page.get("total_results", "not given")))
        for item in items:
            row(item["company_number"], item["title"], item.get("company_status"),
                item.get("company_type"),
                item.get("date_of_creation") and "created " + item["date_of_creation"])

    elif args.command == "profile":
        company = api.profile(args.value)
        address = company.get("registered_office_address") or {}
        parts = ("care_of", "po_box", "premises", "address_line_1", "address_line_2",
                 "locality", "region", "postal_code", "country")
        show("Company number", company["company_number"])
        show("Name", company["company_name"])
        show("Status", company.get("company_status"))
        show("Type", company.get("type"))
        show("Jurisdiction", company.get("jurisdiction"))
        show("Created", company.get("date_of_creation"))
        show("Registered office", ", ".join(address[p] for p in parts if address.get(p)))
        show("SIC codes", ", ".join(company.get("sic_codes") or []))
        show("Next accounts due", ((company.get("accounts") or {}).get("next_accounts")
                                   or {}).get("due_on"))
        show("Next confirmation statement due",
             (company.get("confirmation_statement") or {}).get("next_due"))

    else:
        page = api.officers(args.value)
        print("Officers: {} (active: {}, resigned: {})".format(
            len(page["items"]), page.get("active_count", "not given"),
            page.get("resigned_count", "not given")))
        for item in page["items"]:
            row(None if args.no_names else item["name"], item["officer_role"],
                item.get("appointed_on") and "appointed " + item["appointed_on"],
                item.get("resigned_on") and "resigned " + item["resigned_on"])
    return 0


# --------------------------------------------------------------------------
# Without a key: the free CompanyRegistryAPI.com API.

def keyless(args):
    api = KeylessLookup(os.environ.get("COMPANY_REGISTRY_API_BASE") or KEYLESS)
    print("Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid")

    if args.command == "search":
        page = api.search(args.value)
        print("Results shown: {}{}".format(
            len(page["data"]), " (more exist)" if page.get("next_cursor") else ""))
        for company in page["data"]:
            row(company["id"], company.get("name"), category(company))
        if page["data"]:
            print("Results carry no company number. Read a profile by its co_ ID to see it.")
        else:
            print("An empty result does not prove that no such company exists.")
        return 0

    if re.match(r"^co_[0-9a-z]{26}$", args.value):
        company = api.company(args.value)
    else:
        company = api.find(args.value)
        if not company:
            print("No company with number {} was found. That does not prove that "
                  "none exists.".format(args.value))
            return 1

    number = gb_number(company) or {}
    show("Company number", number.get("value"))
    show("Name", company.get("name"))
    if args.command == "profile":
        local = company.get("company_status")
        local = local.get("local_name") if isinstance(local, dict) else None
        check = company.get("register_check") or {}
        show("Status", category(company) + (" (register: {})".format(local) if local else ""))
        show("Type", company.get("company_type"))
        show("Address country", company.get("country_code"))
        show("SIC codes", ", ".join(c["code"] for c in company.get("classifications") or []
                                    if c["scheme"].startswith("uk_sic")))
        show("Register last observed", company.get("as_of_date"))
        show("Register check", " ".join(filter(None, (
            check.get("status"), check.get("outcome"), check.get("checked_at")))))
        show("Company ID", company["id"])
    else:
        page = api.officers(company["id"])
        print("Current officers: {}{}".format(
            len(page["data"]), " (the register lists more)" if page["has_more"] else ""))
        for item in page["data"]:
            row(None if args.no_names else item["name"], ", ".join(item.get("roles") or []),
                item.get("appointed_on") and "appointed " + item["appointed_on"])
    return 0


def main():
    parser = argparse.ArgumentParser(
        description="Look up a UK company with the Companies House API, or without a "
                    "key with the free CompanyRegistryAPI.com API.")
    parser.add_argument("command", choices=("search", "profile", "officers"))
    parser.add_argument("value", help="a search query, or a company number such as 00445790")
    parser.add_argument("--source", choices=("companies-house", "keyless"),
                        help="default: companies-house when COMPANIES_HOUSE_API_KEY is "
                             "set, otherwise keyless")
    parser.add_argument("--no-names", action="store_true",
                        help="leave officers' names out of the output")
    args = parser.parse_args()

    key = os.environ.get("COMPANIES_HOUSE_API_KEY", "").strip()
    source = args.source or ("companies-house" if key else "keyless")
    if source == "companies-house" and not key:
        parser.error("set COMPANIES_HOUSE_API_KEY to use the Companies House API")
    if args.command != "search":
        is_id = source == "keyless" and args.value.startswith("co_")
        args.value = args.value if is_id else args.value.strip().upper()
        if not re.match(r"^(co_[0-9a-z]{26}|[0-9A-Z]+)$", args.value):
            parser.error("give a company number such as 00445790")

    sys.stdout.reconfigure(line_buffering=True)  # keep output and errors in order
    try:
        return official(args, key) if source == "companies-house" else keyless(args)
    except ApiError as error:
        print(error, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
