#!/usr/bin/env node
// Look up a UK company with the Companies House API.
//
//   node companies-house.mjs search "TESCO PLC"
//   node companies-house.mjs profile 00445790
//   node companies-house.mjs officers 00445790
//
// With COMPANIES_HOUSE_API_KEY set, requests go to the Companies House Public
// Data API. Without it, they go to the free CompanyRegistryAPI.com API, which
// needs no key and is not the official register. --source companies-house or
// --source keyless forces one of them; --no-names leaves officers' names out.
//
// Node.js 18 or later (built-in fetch), no packages. The key is read from the
// environment and sent only to Companies House. It is never printed.

const env = process.env;
const COMPANIES_HOUSE =
  env.COMPANIES_HOUSE_API_BASE || "https://api.company-information.service.gov.uk";
const KEYLESS = env.COMPANY_REGISTRY_API_BASE || "https://api.companyregistryapi.com";

// A request failed. The message never contains the key.
class ApiError extends Error {}

async function request(name, base, path, params, headers = {}) {
  const url = new URL(base + path);
  for (const [field, value] of Object.entries(params)) url.searchParams.set(field, value);
  try {
    const response = await fetch(url, {
      headers: { accept: "application/json", ...headers },
      redirect: "manual", // report a redirect, so the key never follows one
      signal: AbortSignal.timeout(20_000),
    });
    const text = await response.text();
    if (!response.ok) return { response, text };
    return { response, body: JSON.parse(text) };
  } catch (error) {
    throw new ApiError(`${name}: no usable response (${error.name})`);
  }
}

// --------------------------------------------------------------------------
// The Companies House Public Data API.

const EXPLAIN = {
  401:
    "401 Unauthorized. The key was not accepted. Check that COMPANIES_HOUSE_API_KEY " +
    "holds an API key, not a stream key, and that its application is for this " +
    "environment (live or test).",
  404:
    "404 Not Found. No record for that company number. Check the number, including " +
    "any leading zeros.",
  429:
    "429 Too Many Requests. The default limit is 600 requests in five minutes. Stop, " +
    "and try again when the five-minute period has ended.",
};

async function companiesHouse(key, path, params = {}) {
  // HTTP Basic: the key is the user name and the password is blank.
  const authorization = `Basic ${Buffer.from(`${key}:`).toString("base64")}`;
  const { response, body } = await request(
    "Companies House API", COMPANIES_HOUSE, path, params, { authorization },
  );
  if (body) return body;
  const { status } = response;
  throw new ApiError(`Companies House API: ${EXPLAIN[status] ?? `HTTP ${status}.`}`);
}

// The officer list with every page's items, resigned officers included.
async function allOfficers(key, number) {
  const items = [];
  for (;;) {
    const page = await companiesHouse(key, `/company/${number}/officers`, {
      items_per_page: 100,
      start_index: items.length,
    });
    const found = page.items ?? [];
    items.push(...found);
    if (found.length === 0 || items.length >= (page.total_results ?? 0)) {
      return { ...page, items };
    }
  }
}

async function official(command, value, key, noNames) {
  console.log("Source: Companies House API");

  if (command === "search") {
    const page = await companiesHouse(key, "/search/companies", { q: value, items_per_page: 10 });
    const items = page.items ?? [];
    console.log(
      `Results shown: ${items.length} (total_results: ${page.total_results ?? "not given"})`,
    );
    for (const item of items) {
      row(item.company_number, item.title, item.company_status, item.company_type,
        item.date_of_creation && `created ${item.date_of_creation}`);
    }
  } else if (command === "profile") {
    const company = await companiesHouse(key, `/company/${value}`);
    const address = company.registered_office_address ?? {};
    const parts = ["care_of", "po_box", "premises", "address_line_1", "address_line_2",
      "locality", "region", "postal_code", "country"];
    show("Company number", company.company_number);
    show("Name", company.company_name);
    show("Status", company.company_status);
    show("Type", company.type);
    show("Jurisdiction", company.jurisdiction);
    show("Created", company.date_of_creation);
    show("Registered office", parts.map((part) => address[part]).filter(Boolean).join(", "));
    show("SIC codes", (company.sic_codes ?? []).join(", "));
    show("Next accounts due", company.accounts?.next_accounts?.due_on);
    show("Next confirmation statement due", company.confirmation_statement?.next_due);
  } else {
    const page = await allOfficers(key, value);
    console.log(
      `Officers: ${page.items.length} (active: ${page.active_count ?? "not given"}, ` +
        `resigned: ${page.resigned_count ?? "not given"})`,
    );
    for (const item of page.items) {
      row(noNames ? null : item.name, item.officer_role,
        item.appointed_on && `appointed ${item.appointed_on}`,
        item.resigned_on && `resigned ${item.resigned_on}`);
    }
  }
}

// --------------------------------------------------------------------------
// The free CompanyRegistryAPI.com API. No key; not the official register.

async function keylessGet(path, params = {}) {
  const { response, body, text } = await request("CompanyRegistryAPI.com", KEYLESS, path, params);
  if (body) return body;
  let problem = {};
  try {
    problem = JSON.parse(text);
  } catch {
    // Not a problem document: report the status alone.
  }
  const wait = response.headers.get("retry-after");
  throw new ApiError(
    `CompanyRegistryAPI.com: ${response.status} ${problem.code ?? "error"}. ` +
      `${problem.detail ?? "No detail."}${wait ? ` Try again in ${wait} seconds.` : ""}`,
  );
}

async function keylessCompany(id) {
  const { data } = await keylessGet(`/v1/companies/${id}`);
  const { status, canonical_id: current } = data.lifecycle;
  if (status !== "redirected" || !current) return data;
  return (await keylessGet(`/v1/companies/${current}`)).data;
}

// The current national registry number scoped to GB, if any.
function gbNumber(company) {
  return (company.identifiers ?? []).find(
    (entry) => entry.scheme === "national_registry_number" &&
      entry.country_scope?.startsWith("GB") && entry.status !== "ended",
  )?.value;
}

// The company with exactly this number. A search matches the start of a number
// and its results carry no numbers, so read each candidate and compare.
async function keylessFind(number) {
  const page = await keylessGet("/v1/search", { q: number, jurisdiction: "GB", limit: 5 });
  for (const hit of page.data) {
    const company = await keylessCompany(hit.id);
    if (gbNumber(company) === number) return company;
  }
  return null;
}

function category(company) {
  const status = company.company_status;
  return (typeof status === "string" ? status : status?.category) || "not given";
}

async function keyless(command, value, noNames) {
  console.log("Source: CompanyRegistryAPI.com, not the official register. Powered by Coragrid");

  if (command === "search") {
    const page = await keylessGet("/v1/search", { q: value, jurisdiction: "GB", limit: 10 });
    console.log(`Results shown: ${page.data.length}${page.next_cursor ? " (more exist)" : ""}`);
    for (const company of page.data) row(company.id, company.name, category(company));
    console.log(
      page.data.length > 0
        ? "Results carry no company number. Read a profile by its co_ ID to see it."
        : "An empty result does not prove that no such company exists.",
    );
    return;
  }

  const company = value.startsWith("co_") ? await keylessCompany(value) : await keylessFind(value);
  if (!company) {
    console.log(
      `No company with number ${value} was found. That does not prove that none exists.`,
    );
    process.exitCode = 1;
    return;
  }
  show("Company number", gbNumber(company));
  show("Name", company.name);
  if (command === "profile") {
    const local = company.company_status?.local_name;
    const check = company.register_check ?? {};
    const sic = (company.classifications ?? []).filter((c) => c.scheme.startsWith("uk_sic"));
    show("Status", category(company) + (local ? ` (register: ${local})` : ""));
    show("Type", company.company_type);
    show("Address country", company.country_code);
    show("SIC codes", sic.map((c) => c.code).join(", "));
    show("Register last observed", company.as_of_date);
    show("Register check",
      [check.status, check.outcome, check.checked_at].filter(Boolean).join(" "));
    show("Company ID", company.id);
  } else {
    const page = await keylessGet(`/v1/companies/${company.id}/officers`);
    console.log(
      `Current officers: ${page.data.length}${page.has_more ? " (the register lists more)" : ""}`,
    );
    for (const item of page.data) {
      row(noNames ? null : item.name, (item.roles ?? []).join(", "),
        item.appointed_on && `appointed ${item.appointed_on}`);
    }
  }
}

// --------------------------------------------------------------------------
// Output and command line.

function row(...fields) {
  console.log(`  ${fields.filter(Boolean).join("  ")}`);
}

function show(label, value) {
  console.log(`${label}: ${value || "not given"}`);
}

function usage(problem) {
  console.error(`companies-house.mjs: ${problem}`);
  console.error(
    "Usage: node companies-house.mjs [--source companies-house|keyless] [--no-names] " +
      "search|profile|officers <query or company number>",
  );
  process.exitCode = 2;
}

async function main() {
  const args = process.argv.slice(2);
  const words = [];
  let source;
  let noNames = false;
  while (args.length > 0) {
    const arg = args.shift();
    if (arg === "--source") source = args.shift() ?? "";
    else if (arg === "--no-names") noNames = true;
    else if (arg.startsWith("--")) return usage(`unknown option ${arg}`);
    else words.push(arg);
  }
  let [command, value] = words;
  if (words.length !== 2 || !["search", "profile", "officers"].includes(command)) {
    return usage("give one command and one value");
  }

  const key = (env.COMPANIES_HOUSE_API_KEY ?? "").trim();
  source ??= key ? "companies-house" : "keyless";
  if (!["companies-house", "keyless"].includes(source)) return usage("unknown source");
  if (source === "companies-house" && !key) {
    return usage("set COMPANIES_HOUSE_API_KEY to use the Companies House API");
  }
  if (command !== "search") {
    const isId = source === "keyless" && value.startsWith("co_");
    if (!isId) value = value.trim().toUpperCase();
    if (!/^(co_[0-9a-z]{26}|[0-9A-Z]+)$/.test(value)) {
      return usage("give a company number such as 00445790");
    }
  }

  try {
    if (source === "companies-house") await official(command, value, key, noNames);
    else await keyless(command, value, noNames);
  } catch (error) {
    if (!(error instanceof ApiError)) throw error;
    console.error(error.message);
    process.exitCode = 1;
  }
}

await main();
