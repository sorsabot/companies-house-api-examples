#!/usr/bin/env python3
"""A local stand-in for the two APIs, for test.sh. Standard library only.

    python3 stand_in.py PORT_FILE LOG_FILE

Companies House paths follow the Public Data API reference
(https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/reference):
/search/companies, /company/{number} and /company/{number}/officers, with
200, 401 and 404. The rate limiting guide adds 429. The reference names no
response body for 401 and 404 and the guide names no header or body for 429,
so those answers are empty here and a client can rely on the status only. One
exception: without an Authorization header the 401 carries the body and
headers that the live API sent on 22 December 2026.

/v1/... stands in for the CompanyRegistryAPI.com API and follows its OpenAPI
document. It refuses any request that carries credentials.

Every company, number and officer in fixtures/ is invented.
"""

import base64
import json
import pathlib
import sys
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlsplit

KEY = "invented-test-key"           # accepted
OVER_LIMIT = "invented-over-limit"  # always answered 429
PAGE = 2  # at most this many officers a page, so that clients must ask twice
FIXTURES = pathlib.Path(__file__).parent / "fixtures"


def fixture(name):
    return json.loads((FIXTURES / (name + ".json")).read_text(encoding="utf-8"))


class Handler(BaseHTTPRequestHandler):
    def do_GET(self):
        url = urlsplit(self.path)
        query = {name: values[0] for name, values in parse_qs(url.query).items()}
        authorization = self.headers.get("Authorization")
        with open(sys.argv[2], "a", encoding="utf-8") as log:
            log.write("{} {}\n".format(
                "credentials" if authorization else "no-credentials", self.path))
        if url.path.startswith("/v1/"):
            self.keyless(url.path, query, authorization)
        else:
            self.companies_house(url.path, query, authorization)

    def companies_house(self, path, query, authorization):
        if not authorization:
            return self.answer(401, {"error": "Empty Authorization header",
                                     "type": "ch:service"}, {
                "ch-authentication-error": "Empty Authorization header",
                "www-authenticate": "Invalid or no Authorisation header has been provided"})
        sent = {self.basic(key): key for key in (KEY, OVER_LIMIT)}.get(authorization)
        if not sent:
            return self.answer(401)
        if sent == OVER_LIMIT:
            return self.answer(429)

        if path == "/search/companies" and query.get("q"):
            page = fixture("companies-house-search")
            if query["q"].lower() not in page["items"][0]["title"].lower():
                page.update(items=[], total_results=0)
            return self.answer(200, page)
        if path == "/company/ZZ000302":  # not in the reference: a redirect
            return self.answer(302, headers={"Location": "/v1/redirected"})
        if path == "/company/ZZ000001":
            return self.answer(200, fixture("companies-house-profile"))
        if path == "/company/ZZ000001/officers":
            page = fixture("companies-house-officers")
            start = int(query.get("start_index", 0))
            size = min(PAGE, int(query.get("items_per_page", PAGE)))
            page.update(items=page["items"][start:start + size],
                        start_index=start, items_per_page=size)
            return self.answer(200, page)
        return self.answer(404)

    def keyless(self, path, query, authorization):
        if authorization:
            return self.problem(400, "invalid_request", "Credentials were sent.")
        company = fixture("keyless-company")
        path_of_company = "/v1/companies/" + company["data"]["id"]
        if path == "/v1/search":
            if query.get("q") in ("OVER LIMIT", "ZZ000429"):
                return self.problem(429, "rate_limited", "Too many requests.",
                                    {"Retry-After": "30"})
            page = fixture("keyless-search")
            names = ("ZZ000001", page["data"][0]["name"])
            if not any(name.startswith(query.get("q", "").upper()) for name in names):
                page["data"] = []
            return self.answer(200, page)
        if path == path_of_company:
            return self.answer(200, company)
        if path == path_of_company + "/officers":
            return self.answer(200, fixture("keyless-officers"))
        return self.problem(404, "not_found", "The requested resource was not found.")

    @staticmethod
    def basic(key):
        return "Basic " + base64.b64encode((key + ":").encode()).decode()

    def problem(self, status, code, detail, headers=None):
        self.answer(status, {"status": status, "code": code, "detail": detail}, headers)

    def answer(self, status, body=None, headers=None):
        data = b"" if body is None else json.dumps(body).encode()
        self.send_response(status)
        if data:
            self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        for name, value in (headers or {}).items():
            self.send_header(name, value)
        self.end_headers()
        self.wfile.write(data)

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    pathlib.Path(sys.argv[1]).write_text(str(server.server_port), encoding="utf-8")
    server.serve_forever()
