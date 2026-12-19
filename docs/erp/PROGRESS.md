# Kak Yah Group ERP — progress

Update this file at the end of every work session.

## Status

| Phase | State | Notes |
| --- | --- | --- |
| 0 Assessment | Done 2026-12-19 | Owner approved architecture and roadmap |
| 1A Critical security | Done on branch `erp/phase-1-security` 2026-12-19, provisionally approved | Not merged, not deployed, no production migration |
| 1B Financial integrity | Done on branch `erp/phase-1b-financial-integrity` 2026-12-19, provisionally approved | Built on 1A; not merged, not deployed, no production migration |
| 2 Central administration | Done on branch `erp/phase-2-central-administration` 2026-12-19, **awaiting owner review** | Built on 1B; local only; not merged, not deployed, no production migration |
| 3–8 | Not started | Phase 3 (ledger) only after the owner approves Phase 2 |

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
- ~~`postcss` advisory inside Next.js 15~~ fixed in Phase 2 with an npm override (see `SECURITY.md`).

## Owner decisions still open

See the Phase 0 assessment questions (legal entities and VAT, catering data, laundry prices,
Hala report format, accountant, investors, manager refund limit, staff roles).

## Phase 2 — what was done

- Migration `202612210001_phase2_central_administration.sql` (one file; compatible with the 1B app,
  proved by running the unchanged 1B browser test, 18/18, against the migrated database).
  Model, matrix and routing: `AUTHORIZATION.md`.
- Registry: `legal_entities` (none seeded, no invented VAT/CR numbers), `businesses`
  (KY-RESTAURANT "Kak Yah Nasi Kandar Restaurant", KY-CATERING "Kak Yah Catering", KY-LAUNDRY
  "Kak Yah Laundry"), `branches` (restaurant MAIN), `permissions` (21), `roles` (18),
  `role_permissions`, `business_memberships`, `group_settings`, `rate_limits`.
- Backfill: `business_id` on 24 restaurant tables and `branch_id` on 9 through column defaults (no row
  rewritten: 26/26 tables hash-identical); group orders stay in the restaurant. Active owners became
  Restaurant Owner, active cashiers Cashier; inactive profiles got nothing; nobody got group access.
- Isolation: composite foreign keys, immutable business columns, every restaurant policy rewritten to
  `has_permission(business_id, …)`, `finalize_sale` now also requires selling permission, storage and
  realtime follow the same rules, finance functions per business and consolidated.
- Administration functions: assign/revoke membership, activate/deactivate, update employee, save
  business / branch / legal entity, create role, set role permissions, group settings; service-only
  `bootstrap_group_owner`, `service_grant_membership`, `hit_rate_limit`.
- App: group login (split brand panel, forgot password, reset page), `/workspace` group home with
  real figures only, workspace switcher in every page, `/restaurant/*` routes with redirects from the
  old paths, `/catering` and `/laundry` foundations ("pending development"), `/finance` (restaurant,
  catering, laundry, consolidated; preliminary label; no ledger), `/admin` (businesses and branches,
  employees and access, roles and permissions, activity, group settings, security).
- `/api/employees` creates a login and assigns its role as the caller (no more than the caller holds);
  rate limiting moved from memory to the database for both server routes.
- UI fixes: compact POS cards; normal-size checkboxes; language selector inside the layout (no
  overlap); untranslated labels translated (stock movement types, printer options, error box, dates);
  explicit payment-method picker; reports regrouped into sections.
- Translations for all new screens in `src/i18n/group.ts` (en, ar, ms); unit test checks keys that
  are built from templates too.
- Dependencies: Next.js's bundled PostCSS overridden to 8.5.28 (npm audit 0); no major upgrade.

## Known limitations after Phase 2

- Pages are client-rendered: a person without access may see the page frame for a moment before the
  redirect, but receives no data (the database refuses it). Proven by the browser and API tests.
- The restaurant functions assume one restaurant business (`restaurant_business_id()`); a second
  restaurant needs those functions to take a business parameter (Phase 4).
- Branch is recorded but not yet used to restrict access within a business.
- Restaurant Manager has no owner powers until the owner confirms a refund limit.
- People with only one workspace skip the group home (cashier speed); others land on `/workspace`.
- Catering and Laundry have access, profiles and roles only; their operations are phases 5 and 6.
- Vercel preview with a staging Supabase project was not available: everything was verified locally.
- Granting group ownership is not written to the activity log (it is a manual service script).

## Next: Phase 3 (only after the owner approves Phase 2)

Central finance ledger (see `CLAUDE.md`).
