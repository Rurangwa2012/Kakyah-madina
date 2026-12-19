# Kak Yah Group ERP — progress

Update this file at the end of every work session.

## Status

| Phase | State | Notes |
| --- | --- | --- |
| 0 Assessment | Done 2026-12-19 | Owner approved architecture and roadmap |
| 1A Critical security | Done on branch `erp/phase-1-security` 2026-12-19, provisionally approved | Not merged, not deployed, no production migration |
| 1B Financial integrity | Done on branch `erp/phase-1b-financial-integrity` 2026-12-19, **awaiting owner review** | Built on 1A; not merged, not deployed, no production migration |
| 2–8 | Not started | See `CLAUDE.md` |

## Phase 1A — what was done

- Migrations `202612190001_phase1a_prepare.sql` and `202612190002_phase1a_lockdown.sql`
  (see `MIGRATIONS.md`, `SECURITY.md`).
- App: group orders through `create_group_order`; expenses through `record_expense`;
  `/api/receipts` validates orders, never overwrites, rejects scripts; receipt text escaped;
  no hard-coded Supabase URL; self "Set up as Owner/Cashier" removed; owner MFA (TOTP)
  enrolment in Settings, code prompt at login, optional enforcement; staff password ≥ 10 chars;
  Next.js 15.5.31; translations added for new strings (en, ar, ms).
- Tests: unit (vitest), pgTAP security/regression, integration via real local Supabase APIs,
  Chrome smoke test, migration data-preservation script. Results in `TESTING.md`.
- Local stack: `supabase/config.jsonc` (studio, analytics, SMTP and edge runtime off; TOTP on).

## Phase 1B — what was done

- Migrations `202612200001_phase1b_financial_integrity.sql` (compatible with the 1A app) and
  `202612200002_phase1b_lockdown.sql` (after the 1B app is live). See `MIGRATIONS.md`.
- Refunds: `create_refund` repaired; `create_group_refund`, `approve_refund`, `reject_refund`,
  `confirm_refund_settlement`. Full and partial; cashier request -> owner approval/rejection with
  reason; owner refunds approved in one step. Cumulative cap (pending + approved <= paid, also per
  method) with the order row locked, so retries and concurrent requests cannot over-refund.
  Idempotency keys; repeated or concurrent approvals pay once. Sequential credit-note numbers
  (`CN-0001`). VAT split proportionally, last refund takes the rounding remainder. The refund
  belongs to the day it is approved; cash is paid from an open drawer (the requester's, else a
  cashier pays it later); card/other refunds stay "waiting for terminal confirmation" until a
  reference is entered. Credit note printable and stored through `/api/receipts` (`kind=refund`,
  approved refunds only). The old double posting (sales reduced on the sale day and refunds added)
  is gone: the legacy summary records refunds once, on the approval day.
- Group orders: deposit at creation, any number of later payments (`record_group_payment`),
  paid / balance / refunded amounts, payment status separate from fulfilment, payment history,
  `complete_group_order` (revenue recognised once, on the completion day), `cancel_group_order`
  (reason; paid orders need the owner; money stays as credit until an approved deposit return).
  Legacy "paid" orders keep the revenue already reported for them. Numbers `U-xxxx` unchanged.
  Group orders were not moved to catering.
- Cash closing: expected = opening + cash sales + cash group payments + cash in − cash refunds paid
  − cash expenses paid from the drawer − cash out. Every part is stored on the shift; difference
  note required; owner review (`review_shift`) with note; closed shifts cannot be changed by anyone.
- Payment methods: cash, Mada, Visa, other cards (`card`), Apple Pay, bank transfer, other
  (`mobile` kept for history). Settlement reports (Hala terminal / bank) are stored separately,
  compared per day and method (and "all methods" for bank statements), fees and differences shown;
  never counted as sales. No Hala API integration.
- Purchases: `create_purchase` (lines, VAT, stock in, movements, optional payment, audit, one
  transaction, idempotent, `P-0001` numbers), `record_supplier_payment`, supplier balances. A purchase
  creates no expense.
- Reports and dashboard use `restaurant_financial_report` (source rows): gross, discounts, VAT, net,
  group revenue, refunds, deposit returns, pending refunds, cash vs electronic, payments by method,
  refunds paid out, expenses, purchases, customer and supplier balances. Sales minus expenses is
  shown as a "Preliminary operational estimate" with an explanation.
- Business dates: browser utilities use Asia/Riyadh (UTC+3) like the database.
- Translations: the 53 Arabic and 53 Malay keys that were missing are filled; new 1B strings live
  in `src/i18n/finance.ts`; a unit test fails if any language misses a key.
- New owner page `/reconciliation`; refund panel on Orders; payment panel on Group Orders; shift
  breakdown and review; multi-line purchases; expenses can be paid from an open drawer.

## Known limitations after 1B

- Daily summaries remain a legacy counter (dashboard order counts); money figures come from the
  report function. Visa is counted in the legacy "card" bucket, bank transfer/other in "mobile".
- VAT of legacy group orders is estimated from today's VAT settings (they stored none).
- Refund VAT on credit notes is not ZATCA-certified (same as invoices today).
- Purchases do not change inventory unit cost and create no cost of goods; that is Phase 3/4.
- Settlement reports are entered by hand from the Hala/bank printout (no API).
- No owner force-close of a cashier's abandoned shift yet.
- `postcss` advisory inside Next.js 15 (see `SECURITY.md`).

## Owner decisions still open

See the Phase 0 assessment questions (legal entities and VAT, catering data, laundry prices,
Hala report format, accountant, investors, manager refund limit, staff roles).

## Next: Phase 2 (only after the owner approves 1B)

Central auth, businesses and workspaces (see `CLAUDE.md`).
