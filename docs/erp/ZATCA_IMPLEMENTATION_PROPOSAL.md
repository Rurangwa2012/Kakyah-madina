# ZATCA e-invoicing: implementation proposal (separate from Phase 3B)

Status: **proposal for the owner's decision**. Nothing in it is built or connected. It does not claim
compliance; the result must pass ZATCA's own compliance checks and be reviewed by a tax adviser.
Gap analysis: `docs/erp/ZATCA_GAP_ANALYSIS.md`.

## Decision 1: build or buy

| Option | What it means | Fit |
| --- | --- | --- |
| **A. Certified e-invoicing provider (recommended)** | The ERP sends each invoice/note as data to a provider already integrated with FATOORA; the provider signs, reports/clears and returns the QR and status. | Fastest route to the 1 February 2027 date; keys and ZATCA protocol changes handled by the provider. Monthly cost; provider chosen by the owner. |
| B. Build the EGS ourselves | Generate UBL XML, hash chain, ECDSA signing, CSID onboarding, reporting/clearance APIs, archive. | 6–10 weeks of work plus ZATCA compliance testing; ongoing maintenance of ZATCA specification changes. |

Either way the ERP part below is the same; only the "transmitter" differs.

## Proposed work (phase "Z", needs owner approval; can run beside Phase 4)

1. **Invoice documents as records** (database, additive): `einvoice_documents` with type
   (388 simplified/standard, 386 advance, 381 credit, 383 debit), UUID, ICV per EGS unit, PIH, hash,
   status (`draft → signed → reported/cleared → rejected → resubmitted`), links to order / group order /
   refund, original IRN for notes, and the archived XML path. Created in the same transaction as the
   sale, payment or refund (outbox pattern already used by the ledger), so selling never waits.
2. **Document types from existing flows**
   - Counter sale → simplified tax invoice (388, subtype simplified).
   - Group order deposit/payment before completion → **advance payment invoice (386)**, matching the
     Phase 3B ledger VAT at receipt.
   - Group completion → final invoice (388) with prepayment lines (BT-113, KSA-31..34) referencing the
     advance invoices.
   - Refund / advance refund → credit note (381) referencing the original IRN and reason.
   - Optional B2B: standard tax invoice with buyer VAT number and address → **clearance before sharing**.
3. **Phase 1 fix now (low risk)**: replace the `|`-joined text with the TLV base64 QR and print a real
   QR image on receipts — only once the owner records the verified VAT number.
4. **Transmitter** (server-only route with the service role, never the browser): picks pending
   documents, sends to the provider (A) or FATOORA (B), stores the response, retries with back-off,
   alerts before the 24-hour reporting limit, and never modifies an accepted document.
5. **Onboarding**: one EGS unit per POS terminal/branch; owner performs ERAD/FATOORA OTP steps;
   keys held by the provider (A) or in a server-side secret store (B), never exportable.
6. **Screens** (EN/AR/MS): e-invoice status per sale, rejected/late list, resubmission, archive export.
7. **Tests**: XML schema and business-rule validation against ZATCA's SDK in a sandbox, hash chain
   continuity under concurrency, no counter reset, 24-hour reporting monitor, offline POS queue.
8. **Rollout**: ZATCA sandbox (simulation) only → owner sign-off → production onboarding with the
   owner's credentials and separate approval.

## What the owner must provide or decide

- Whether a Wave 25 (or earlier) notification was received and the exact deadline.
- Option A (and which provider) or option B.
- Verified legal entity data: names (AR/EN), CR, 15-digit VAT number, national address, branches.
- Whether B2B (standard) invoices are needed for Umrah agencies/hotels.
- ERAD/FATOORA access for onboarding (done by the owner; credentials never shared in chat).

## Not done in Phase 3B (by instruction)

No connection to ZATCA or a provider, no keys, no submissions, no compliance claim.
