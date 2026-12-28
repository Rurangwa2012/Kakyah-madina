# ZATCA e-invoicing: practical plan (Phase 3C)

Status: **plan only. Nothing here is a claim of ZATCA compliance.** No connection to Fatoora (sandbox,
simulation or production) has been made. Compliance can only be stated after ZATCA's compliance checks
pass for each device (EGS unit) and the owner has onboarded through the Fatoora portal.
Detailed gaps: `ZATCA_GAP_ANALYSIS.md`. Earlier build/buy note: `ZATCA_IMPLEMENTATION_PROPOSAL.md`.

## 1. Deadline that matters

ZATCA's Wave 25 covers taxpayers whose VAT-subject revenue exceeded **SAR 187,500 in any of 2022, 2023,
2024 or 2025**; notified taxpayers must integrate with Fatoora **by 1 February 2027** (ZATCA news, checked
2026-12-28). ZATCA notifies each taxpayer at least six months before its date. **Owner action:** check the
ZATCA portal/e-mail for a Wave 25 (or earlier) notification. If one exists, the integration (Phase 2) date
is the binding constraint and a provider is the only realistic route to meet it.

## 2. Phase 1 (generation) — mandatory since 4 December 2021

| Item | What we do | Status on this branch |
| --- | --- | --- |
| QR on simplified invoices | TLV (tag, 1-byte length, UTF-8 value), Base64; tags 1 seller name, 2 VAT number, 3 timestamp, 4 total with VAT, 5 VAT | **Built**: `src/lib/invoiceQr.ts` + inline SVG QR (`src/lib/qrSvg.ts`) on the printed receipt. Unit tests check the binary layout, Arabic byte lengths and the start of the guideline's own example. Printed only when a valid 15-digit VAT number is configured. Must still be scanned with ZATCA's validation app on a real printed receipt before relying on it. |
| Mandatory fields | Seller name (Arabic), VAT number, date/time, items, VAT, total incl. VAT, invoice number | Receipt has them when Settings hold the verified legal name and VAT number. |
| Arabic | Invoices must be in Arabic (other languages may appear beside it) | Receipt is bilingual; Arabic seller name is used for QR tag 1 when set. |
| No editing/deleting issued invoices; corrections by credit/debit note | Orders immutable to clients; refunds go through approval and a credit-note printout | In place since Phase 1B. |
| Prohibited functions (anonymous access, editable logs, time tampering, counter reset) | RLS, session identity, server counters, **hash-chained audit log (Phase 3C)** | In place. |

## 3. Document types needed

| Document | ZATCA type (Phase 2 code) | Kak Yah source | Work needed |
| --- | --- | --- | --- |
| Simplified tax invoice (B2C) | 388, subtype 02 | Counter sale `S-xxxx` | XML, hash chain, stamp, reporting within 24 h |
| Standard tax invoice (B2B) | 388, subtype 01 | Not supported today (no buyer VAT/address) | Buyer fields; **clearance before giving it to the buyer** |
| Advance payment invoice | 386 | Group/Umrah deposits (`record_group_payment`) — ledger already posts VAT at receipt | Issue a document per advance |
| Final invoice adjusting advances | 388 with prepayment lines | `complete_group_order` | Reference each advance invoice (ID, date, VAT) |
| Credit note | 381 | Approved refunds, advance refunds, cancellations | Reference the original invoice; reason |
| Debit note | 383 | Not used today | Only if price increases after issue occur |

## 4. Numbering, storage and integrity

- One **Invoice Counter Value (ICV)** per EGS unit (each POS device/terminal), never reset; plus a
  **UUID** per document and the **previous invoice hash (PIH)** chain per unit.
- Keep the existing human numbers (`S-0001`, `U-0001`) as the invoice number; add ICV/UUID/PIH beside them
  (additive columns; existing records untouched).
- Archive every signed XML (private storage, retention per VAT law) with a checksum; never editable.
- Private signing keys **server-side only** (never in the browser, never in `NEXT_PUBLIC_*`), per EGS unit.
- An outbox (same pattern as `posting_events`) for reporting/clearance with retries and a 24-hour alarm;
  sales must never stop if Fatoora is unreachable.

## 5. Phase 2 (integration) readiness checklist

1. Owner: Fatoora portal access (ERAD), legal entity data, VAT number, national address, list of devices.
2. Per EGS unit: CSR → compliance CSID (OTP from portal) → compliance checks with sample documents of each
   type → production CSID.
3. UBL 2.1 XML per the XML Implementation Standard; canonicalisation, SHA-256 hash, ECDSA signature,
   Phase 2 QR (tags 6–9).
4. Reporting API (simplified, ≤ 24 h) and clearance API (standard, before issue).
5. Error handling, renewal of certificates, incident notification, monitoring.
6. Test in ZATCA's developer sandbox and simulation, never production, until the owner approves.

## 6. Build in-house vs a ZATCA-qualified provider

Effort figures are this project's engineering estimates, not quotes. Provider prices are **not invented**:
the owner should request quotes from providers in ZATCA's Solution Providers Directory.

| | Build in-house | Qualified provider (API/middleware) |
| --- | --- | --- |
| Effort to first compliant document | 6–10 weeks of one developer (XML, signing, onboarding, APIs, outbox, tests) | 1–3 weeks (map our sale/refund/advance data to their API, store their response) |
| Meets 1 Feb 2027 if notified | Unlikely, with no slack for ZATCA rejections | Realistic |
| Running cost | Hosting + developer time for every ZATCA spec change | Subscription per device/invoice volume (quote needed) |
| Risk | Signing/canonicalisation errors → rejected invoices; key management burden; spec updates | Vendor dependency; data sharing agreement; vendor outage (needs our queue anyway) |
| Maintenance | Ongoing: ZATCA publishes updated standards and SDK versions | Vendor maintains XML/signing/onboarding |
| What stays ours either way | Invoice data, numbering, Arabic content, credit-note rules, outbox/retries, archive copy, ledger | same |

**Recommendation:** use a ZATCA-qualified provider for XML, signing, onboarding and the Fatoora APIs, behind
a small adapter (`zatca_documents` table + outbox), and keep invoice data, numbering, archive and ledger in
Kak Yah. Revisit in-house only after the deadline, if volume makes subscription cost significant.

## 7. Proposed sequence (needs owner approval; can run beside Phase 4)

| Step | Content | Needs |
| --- | --- | --- |
| Z0 | Owner confirms wave/notification, legal data, devices; picks provider after quotes | Owner |
| Z1 | Phase 1 QR validated on printed receipts with ZATCA's app; fix findings | Real VAT number on staging receipt |
| Z2 | `zatca_documents` (UUID, ICV, PIH, type, status, XML ref), advance-payment and credit-note documents | Migration + tests |
| Z3 | Provider adapter in the sandbox; reporting outbox with 24 h monitoring | Provider sandbox credentials (never in chat or git) |
| Z4 | Compliance checks per device; owner approval; production onboarding | Owner, separate explicit approval |

## Sources (checked 2026-12-28)

- ZATCA, Wave 25 criteria: https://zatca.gov.sa/en/MediaCenter/News/Pages/Wave25-E-invoicing.aspx
- ZATCA, E-invoicing Detailed Technical Guideline (QR TLV tags 1–9, encoding): https://zatca.gov.sa/en/E-Invoicing/Introduction/Guidelines/Documents/E-invoicing-Detailed-Technical-Guideline.pdf
- ZATCA, Electronic Invoice XML Implementation Standard: https://zatca.gov.sa/ar/E-Invoicing/SystemsDevelopers/Documents/20230519_ZATCA_Electronic_Invoice_XML_Implementation_Standard_%20vF.pdf
- ZATCA, Security Features Implementation Standards: https://zatca.gov.sa/ar/E-Invoicing/SystemsDevelopers/Documents/20230519_ZATCA_Electronic_Invoice_Security_Features_Implementation_Standards_vF.pdf
- ZATCA, Guideline for Tax Invoicing and Records: https://zatca.gov.sa/en/HelpCenter/guidelines/Documents/Guideline-for-Tax-Invoicing-and-Records-under-VAT-Provisions.pdf
- ZATCA, Solution Providers Directory: https://zatca.gov.sa/en/E-Invoicing/SolutionProviders/Pages/SolutionProvidersDirectory.aspx
