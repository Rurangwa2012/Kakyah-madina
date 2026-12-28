# ZATCA e-invoicing: compliance gap analysis (restaurant)

Status: **analysis only**. Nothing here claims compliance. The system is **not connected** to ZATCA
(FATOORA) and must not be connected without the owner's separate approval. Prepared 2026-12-28 for
Phase 3B; checked against the sources listed at the end. An accountant or tax adviser must confirm
every conclusion before it is relied on.

## 1. Why this is urgent

- ZATCA announced **Wave 25** of Phase 2 (Integration) in July 2026 (Governor Decision 1448-99-238):
  resident taxpayers whose taxable turnover **exceeded SAR 187,500 in any of 2022, 2023, 2024 or 2025**
  must integrate with FATOORA **from 1 February 2027**. ZATCA notifies the taxpayers concerned.
- **Owner action:** check whether the restaurant's legal entity received a Wave 25 notification (or an
  earlier wave). If it did, the deadline is about five weeks away. The 15-digit VAT number and legal
  entity details are still not recorded in the system (never invented).

## 2. What the restaurant issues today

| Document | Where | Today |
| --- | --- | --- |
| Counter sale receipt `S-0001` | POS → `finalize_sale`, `printer.ts` | Printed HTML titled "Simplified Tax Invoice / فاتورة ضريبية مبسطة"; VAT, seller name, VAT number (if set). |
| Group/Umrah order `U-0001` | `create_group_order`, `record_group_payment`, `complete_group_order` | Group receipt; deposits and payments recorded; no separate advance-payment invoice. |
| Refund | `create_refund` → `approve_refund` | Printed "credit note" HTML referencing the order. |
| Business customer (B2B) invoice | — | Not supported: no buyer VAT number / address fields. |

Database fields that exist but are unused: `orders.invoice_uuid`, `orders.zatca_status` (`not_required`),
`orders.qr_payload`.

## 3. Gap table

Legend: ✗ missing · ◐ partial · ✓ present (present ≠ compliant).

### Phase 1 (Generation) — already mandatory since 4 December 2021

| Requirement | Status | Gap |
| --- | --- | --- |
| Electronic generation and storage by a compliant solution | ◐ | Invoices are generated electronically; receipt HTML stored privately. No formal archive of the invoice record. |
| QR code on simplified invoices (TLV, base64: seller name, VAT number, timestamp, total with VAT, VAT) | ◐ | Phase 3C: TLV/Base64 encoder (`src/lib/invoiceQr.ts`) and printed QR image (`src/lib/qrSvg.ts`), only with a valid VAT number. Still to scan with ZATCA's validation app. Plan: ZATCA_PLAN.md |
| Mandatory fields (seller name, VAT number, date/time, item, VAT, total) | ◐ | Present on the receipt when the VAT number is set; Arabic seller name depends on settings. |
| No alteration/deletion of issued invoices; corrections by credit note | ✓ | Orders are append-only for clients; refunds produce credit notes; ledger is immutable. |
| Credit note references the original invoice | ◐ | Printed note shows the order; no structured reference or reason code on the document itself. |
| Prohibited functions (anonymous access, editable logs, time changes, counter reset) | ◐ | No anonymous access, audit identity from session, counters server-side. Audit log is not hash-chained. |

### Phase 2 (Integration)

| Requirement | Status | Gap |
| --- | --- | --- |
| UBL 2.1 XML per ZATCA XML Implementation Standard | ✗ | No XML generation. |
| UUID per document | ◐ | `invoice_uuid` exists on orders; not on group orders, refunds/credit notes. |
| Invoice Counter Value (ICV), never reset, one sequence per unit | ✗ | `S-0001` numbering is per business, not an ICV per EGS unit. |
| Previous Invoice Hash (PIH) chain per unit | ✗ | None. |
| Invoice hash and cryptographic stamp (ECDSA, CSID) | ✗ | None. |
| EGS onboarding: CSR, compliance CSID, compliance checks, production CSID per device | ✗ | None; needs ERAD/FATOORA access by the owner. |
| Phase 2 QR (9 tags incl. hash, signature, public key) | ✗ | None. |
| Report simplified invoices/notes within 24 hours (reporting API) | ✗ | None. Needs durable outbox + retries + 24h monitoring. |
| Clear standard (B2B) invoices before sharing (clearance API) | ✗ | No B2B invoice type at all. |
| Advance payment invoice (type 386) and final invoice adjusting prepayments (388, BT-113, KSA-31..34) | ✗ | Group deposits produce no advance invoice. The ledger now records VAT at receipt (Phase 3B), so the accounting side is ready for it. |
| Credit/debit notes (381/383) referencing original IRN, cleared/reported | ✗ | Printed credit note only. Advance refunds need a credit note too. |
| Archive XML for the retention period; export | ✗ | No XML archive. |
| Private key never exportable; secure key storage | ✗ | No key management. Must live server-side (never in the browser). |
| Offline handling and incident notification | ✗ | POS needs a queue that keeps selling and reports later. |
| Arabic visible content | ◐ | Receipt is bilingual; must be verified per field. |

### Data that only the owner can provide (not invented)

Legal entity name (Arabic/English), commercial registration, 15-digit VAT number, VAT group status,
national address (building number, street, district, city, postal code), branch/EGS list, ERAD
access for FATOORA onboarding, and whether B2B customers need standard tax invoices.

## 4. How Phase 3B already helps

- VAT is recorded **at the tax point** for group advances (receipt of payment), matching the need for
  an advance-payment invoice at that moment; completion posts only the remaining VAT.
- Refunds are capped at the original amount and VAT; corrections are only by reversal — the same
  discipline e-invoicing requires.
- The posting outbox (retry, failed/blocked queue) is the pattern the reporting queue will reuse.

## 5. Risks if nothing is done

Penalties under the e-invoicing regulation for non-integration after the wave date; buyers cannot
deduct VAT on uncleared B2B invoices; manual invoices during failures are not VAT-deductible.

## Sources (checked 2026-12-27/28)

- ZATCA, Wave 25 announcement: https://zatca.gov.sa/en/MediaCenter/News/Pages/Wave25-E-invoicing.aspx
- EY tax alert, Wave 25 (SAR 187,500; 2022–2025; from 1 Feb 2027): https://www.ey.com/en_gl/technical/tax-alerts/saudi-arabia-announces-25th-wave-of-phase-2-e-invoicing-integration
- KPMG, threshold above SAR 187,500: https://kpmg.com/us/en/taxnewsflash/news/2026/07/saudi-arabia-e-invoicing-mandatory-for-taxpayers-with-revenue-above-sar-187500.html
- ZATCA E-Invoicing Detailed Guideline: https://zatca.gov.sa/en/E-Invoicing/Introduction/Guidelines/Documents/E-Invoicing_Detailed__Guideline.pdf
- ZATCA XML Implementation Standard (2023-05-19): https://zatca.gov.sa/ar/E-Invoicing/SystemsDevelopers/Documents/20230519_ZATCA_Electronic_Invoice_XML_Implementation_Standard_%20vF.pdf
- ZATCA Detailed Technical Guideline: https://zatca.gov.sa/en/E-Invoicing/Introduction/Guidelines/Documents/E-invoicing-Detailed-Technical-Guideline.pdf
- ZATCA Guideline for Tax Invoicing and Records: https://zatca.gov.sa/en/HelpCenter/guidelines/Documents/Guideline-for-Tax-Invoicing-and-Records-under-VAT-Provisions.pdf
