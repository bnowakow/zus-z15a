---
name: fill-zus-z15
description: Fill the printable ZUS Z-15 care allowance form from local private JSON for one selected child. Use when asked to prefill the applicant, payer, bank, care period, declarations, child, other parent, or signature date on the project's Z-15 PDF.
---

# Fill ZUS Z-15

Run from the project root on macOS with Swift and the Command Line Tools installed. Pass a key from the JSON `children` object with `--child`.

For the saved `kuba` profile in `private-data.json`, run

```sh
swift skills/fill-zus-z15/scripts/fill.swift --child kuba
```

For the synthetic `child-1` profile, pass the sample data explicitly.

```sh
swift skills/fill-zus-z15/scripts/fill.swift --data private-data.example.json --child child-1 --output output/Z-15-example.pdf
```

If a profile key is unknown, the error lists the keys available in the selected data file.

`make generate` runs the script for the only child in `private-data.json`. With several children, run `make generate CHILD=<key>`. `DATA` selects another data file and `ARGS` passes extra options, such as `ARGS=--refill`. It fills the periods already in the data file and does not read eZUS; follow "All certificates not yet filled" to update them first.

`make install codex-claude-skills` links this skill into Claude Code and Codex. When the skill is used through that link, the project root is two levels above the resolved skill directory; run commands there.

| Option | Behavior |
| --- | --- |
| `--child` | Required. Selects one child profile by key. |
| `--data` | Defaults to `private-data.json`. Use `private-data.example.json` for synthetic runs. |
| `--template` | Defaults to `Z-15_pobierz i wydrukuj.pdf`. Only the verified template revision is supported. |
| `--ledger` | Defaults to `output/filled-certificates.json`. Records which PDF contains each certificate. |
| `--refill` | Includes certificates that are already in the ledger. |
| `--output` | Defaults to `output/Z-15-<child>-YYYY-MM-DD.pdf`. To set a custom directory or base name, pass a path such as `output/Z-15-child-1-review.pdf`. The script appends the date before `.pdf` unless today's suffix is already present. |

The filename date is the day of generation in the `Europe/Warsaw` time zone. Enter the date printed on the signature line separately in the JSON `date` field. If the dated filename already exists, the script saves the new PDF with the first available suffix after the date, starting at `-2.pdf`. This also applies to custom output names. Keep private data and real outputs under the project's ignore rules, using `private-data.json` and `output/`.

## All certificates not yet filled

By default, generate for every care certificate that the skill has not filled before. Do not ask which ones to pick.

1. Read the certificate list from eZUS or a ZUS export (see below).
2. Keep rows marked `TAK` for the applicant's payer. Drop numbers already listed in `output/filled-certificates.json`.
3. For each remaining certificate, check field 21 in its details to match the child. Skip cancelled certificates.
4. Put all of that child's remaining certificates in `claim.periods`, oldest first, and run the script once for the child. Repeat for each child with remaining certificates, replacing `claim.periods` each time.
5. Report the generated files and the certificate numbers in each.

The script skips certificate numbers already in the ledger. It puts as many periods as fit on one application and creates more PDFs for the rest. It records each certificate after its PDF is saved. A record means the PDF was generated, not that it was filed. Do not delete the ledger. Periods without a certificate number are not tracked. For synthetic runs, pass a separate `--ledger` path.

## JSON fields

Use `private-data.example.json` for a complete synthetic example. The `applicant` and `children` objects are required. Use strings for identifiers, dates, names, and address fields. Omit optional values or use an empty string for blank text. Use JSON `true`, `false`, or `null` for yes, no, or blank, without quotation marks.

| Section | Fields and behavior |
| --- | --- |
| `applicant` | `pesel`, `first_name`, `last_name`, `street`, `house_number`, `apartment_number`, `postal_code`, `city`, `phone`, and `country` for an address outside Poland. Use `birth_date` and `identity_document` only when PESEL is absent. |
| `payer` | `nip` and `name`. NIP is 10 digits. Spaces and hyphens are accepted. |
| `bank_account` | Polish account number with 26 digits. An optional `PL` prefix, spaces, and hyphens are accepted. |
| `declarations` | `household_member_can_provide_care`, optional `household_member_care_dates` when the answer is true, and `lives_with_care_recipient`. For `previous_payer_allowance`, use `"yes"`, `"no"`, `"unchanged"`, or `null`. Include `previous_payer_days` when applicable and the answer is `"yes"`. Optional `previous_payer_expires` (`DD.MM.YYYY`) limits the answer and its day counts to care periods in that calendar year, up to that date. Otherwise they are left blank with a warning; ask the user for the new values. Without care periods, the current date is checked. |
| `children.<key>` | `pesel`, `first_name`, `last_name`, `relationship`, and `disability_certificate`. Optional `other_parent` replaces the shared other-parent identity for this child. |
| `other_parent` | Shared `pesel`, `first_name`, and `last_name`. A profile override uses the same three fields. |
| `date` | Signing date in `DD.MM.YYYY`. An empty value leaves the form field blank. |
| `claim.periods` | An array of entries with a required `from` date, optional `to` date, and optional `certificate_number`. Use `DD.MM.YYYY`. Omit `to` for a single day. |
| `claim.other_parent_allowance` | `received` is a yes/no answer. Use `days` for the counts when `received` is true. |

The two day-count objects use `children_under8_or_sick_under14`, `sick_children_over14_or_family`, and `children_with_disability`. Enter nonnegative integer counts. A positive count fills the field and marks the corresponding box. An explicit zero writes `0` without marking the box. An omitted count leaves the category blank.

Review `claim` for the selected child and application before each run. Enter these values manually in JSON until ZUS Excel export import is implemented.

## Care period (`claim.periods`)

The form asks, under "Okres, za który ubiegasz się o zasiłek opiekuńczy":

> Podaj datę lub daty (od–do), w których będziesz sprawował opiekę oraz jeśli otrzymałeś zaświadczenie lekarskie – serię i numer tego zwolnienia (jeśli pamiętasz)

For each period, enter the care dates in `from` and `to`. When a medical certificate exists, also enter its series and number in `certificate_number`.

ZUS exports of issued certificates ("Wystawione zaswiadczenia lekarskie", CSV or XLS) can be used as the source.

| Export column | Use |
| --- | --- |
| first `od`, first `do` | `from`, `to` (converted from `YYYY-MM-DD` to `DD.MM.YYYY`) |
| `Ser. i nr zaśw.` | `certificate_number` |
| `Opieka` | Use only rows marked `TAK`. |
| `ID płatnika składek` | Must match the applicant's payer NIP. Trim padding spaces. |

The second `od`, `do` pair is the hospital stay (`Hospitalizacja`), not the care period.

The same list is in eZUS under `Konto indywidualne` → `Ubezpieczony` → `Zaświadczenia lekarskie`.

The list and export do not name the child. In eZUS, select a certificate and open `Szczegóły zaśw. ZUS ZLA`. Field 21 gives the birth date of the person cared for, and field 20 the relationship code. Compare the birth date with the child profiles. Ask the user if this does not identify exactly one child. Close the preview without sending or submitting anything.

## eZUS sign-in

Certificate data comes from [eZUS](https://www.zus.pl/ezus/logowanie?jezyk=pl). The variables are described in `.env.sample`; real values belong in the ignored `.env` file.

An agent must not type the password or a one-time code into the page, and must not print values from `.env`. Sign in with password manager autofill, or ask the user to sign in.

## PDF and verification

The result preserves all nine pages of the source and adds printable entries to pages 1, 2, 3, and 5. The script places one digit per printed box for PESEL, NIP, bank accounts, and boxed dates. It fits continuous values into the matching fields and marks selected checkboxes with `X`. Leave unavailable values blank, verify PESEL checksum warnings, and review the filled form before filing. Use only synthetic values for screenshots and visual checks. For a new template revision, verify field coordinates and update the template fingerprint.
