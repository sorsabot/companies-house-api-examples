# Field map

The Companies House company profile beside the company record of the free
CompanyRegistryAPI.com API.

- **Companies House side**: the
  [companyProfile resource](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/resources/companyprofile?v=latest),
  [companySearch resource](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/resources/companysearch?v=latest)
  and [officerList resource](https://developer-specs.company-information.service.gov.uk/companies-house-public-data-api/resources/officerlist?v=latest)
  in its Public Data API reference, checked 22 December 2026. These are the
  documented fields. No keyed response was read to confirm them.
- **Free API side**: real responses for six GB records (00445790, 00519500,
  03782379, FC014763, OC300001 and SC045551), read on 22 December 2026
  between 08:30 and 08:35 UTC, and its
  [OpenAPI document](https://companyregistryapi.com/api/openapi.json).

"None" means that the free API has no such field. The free API is not an
extract of the Companies House register.

## Company profile

| Companies House | Free API | Notes |
| --- | --- | --- |
| `company_name` | `name` | |
| `company_number` | `identifiers[].value` where `scheme` is `national_registry_number` and `country_scope` is `GB` | On the company record only. Search results carry no number. |
| `company_status` | `company_status.local_name`, and `company_status.category` | Companies House returns a code such as `active` or `liquidation`. The free API returns the wording (`Active`, `Liquidation`) and its own reading: `active`, `inactive` or `unknown`. |
| `company_status_detail` | None | |
| `type` | `company_type`, repeated in `legal_form` | `plc`, `ltd` and `oversea-company` were seen. The value can also be a longer label: SC045551 had `Public Limited Company` at 08:32 UTC and `plc` at 08:34 UTC, after its register check completed. |
| `subtype` | None | |
| `jurisdiction` | None | Companies House separates England and Wales, Scotland and Northern Ireland. The free API gives `identifiers[].country_scope`, which was `GB` for the Scottish number SC045551 too. |
| `date_of_creation` | None | The `summary` text of some records contains the date ("incorporated: 1968-03-25"). It is not a field, and it left that record's summary when its register check completed. |
| `date_of_cessation` | None | |
| `registered_office_address` | None | No street, town or postcode. `country_code` gives the country of the address. `operating_geography` is descriptive text and can name a county. |
| `undeliverable_registered_office_address`, `registered_office_is_in_dispute` | None | |
| `service_address` | None | |
| `sic_codes[]` | `classifications[].code` where `scheme` is `uk_sic_2008` | The free API adds the `label` of each code and `is_primary`. |
| `previous_company_names[]` | None | Only the current name. |
| `accounts`, `confirmation_statement`, `annual_return` | None | No filing dates and no overdue flags. |
| `links.filing_history` | None | No filing history. The `summary` text of some records names the latest filing's form and date. |
| `links.persons_with_significant_control`, `links.persons_with_significant_control_statements` | None | |
| `links.charges` | None | |
| `links.insolvency` | None | Only the status, such as `Liquidation`. |
| `links.exemptions`, `links.registers`, `links.overseas` | None | |
| `links.officers` | `GET /v1/companies/{company_id}/officers` | See below. |
| `branch_company_details`, `foreign_company_details` | None | `branch` is true, false or absent. |
| `external_registration_number` | None | |
| `corporate_annotation[]`, `partial_data_available` | None | |
| `can_file`, `last_full_members_list_date`, `super_secure_managing_officer_count` | None | |
| `etag`, `links.self` | None | `id` identifies the record. |

The reference marks `has_charges`, `has_insolvency_history`,
`has_been_liquidated`, `is_community_interest_company` and several `accounts`
fields as deprecated and names their replacements. The examples do not use
them.

Fields of the free API that the Companies House profile does not have:

| Free API | Meaning |
| --- | --- |
| `id` | A permanent company ID, the same form for every country. |
| `lifecycle` | Whether the record is current, redirected, split, removed or restricted. |
| `as_of_date`, `register_check` | When the register was last observed, and the state of the latest check. |
| `identifiers[]` | A list, so it can hold an LEI, a VAT number or a tax number where a source states one. Each of the six records held the company number only. |
| `country_code` | The address country as an ISO 3166-1 code. FC014763 has `US`. |
| `classifications[].label`, `.is_primary` | The title of each activity code, and which one is primary. |
| `summary`, `industry`, `business_model`, `product_category`, `operating_geography` | Descriptive text. |
| `attribution` | "Powered by Coragrid", to be shown with the data. |

## Search

| Companies House `items[]` | Free API `data[]` | Notes |
| --- | --- | --- |
| `title` | `name` | |
| `company_number` | None | Read the record by its `id` to see the number. |
| `company_status`, `company_type` | `company_status`, `company_type` | As in the profile. |
| `date_of_creation`, `date_of_cessation` | None | |
| `address`, `address_snippet` | None | |
| `description`, `snippet`, `matches` | None | `summary` is descriptive text. |
| `total_results`, `start_index`, `items_per_page` | `next_cursor`, with `limit` in the request | No total count. |

The free API matches the start of a name or a registry number, in registry
name order and with no relevance score.

## Officers

| Companies House `items[]` | Free API `data[]` | Notes |
| --- | --- | --- |
| `name` | `name` | |
| `officer_role` | `roles[]` | A code such as `director` against wording such as `Director`. |
| `appointed_on` | `appointed_on` | |
| `resigned_on` | `resigned_on` | The free API lists current officers only. |
| `date_of_birth`, `nationality`, `occupation`, `country_of_residence`, `former_names` | None | |
| `address` | None | |
| `identification` | None | |
| `links.officer.appointments` | None | No list of an officer's other appointments. |
| `active_count`, `resigned_count`, `total_results` | `has_more` | Up to 100 officers in one answer. |
| None | `source` | The publishing system, its URL and the time of observation. |
