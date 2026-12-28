# Kak Yah Group ERP — progress

Update this file at the end of every work session.

## Status

| Phase | State | Notes |
| --- | --- | --- |
| 0 Assessment | Done 2026-12-19 | Owner approved architecture and roadmap |
| 1A Critical security | Done on branch `erp/phase-1-security` 2026-12-19, provisionally approved | Not merged, not deployed, no production migration |
| 1B Financial integrity | Done on branch `erp/phase-1b-financial-integrity` 2026-12-19, provisionally approved | Built on 1A; not merged, not deployed, no production migration |
| 2 Central administration | Done on branch `erp/phase-2-central-administration` 2026-12-19, provisionally approved 2026-12-20 | Built on 1B; local only; not merged, not deployed, no production migration |
| 3A Pre-finance hardening + accounting design | Done 2026-12-20; design conditionally approved 2026-12-28 | Commits 751d0ee, ed6befb |
| 3B Ledger, posting, reports, reconciliation, periods, investors | Done on branch `erp/phase-3-central-finance` 2026-12-28; conditionally approved 2026-12-28 as a development milestone | Not deployed; live accounting off |
| 3C Security, accounting validation, release readiness | Done on branch `erp/phase-3c-release-readiness` 2026-12-29, **awaiting owner approval** | Local only, synthetic data; staging waits for the owner's project; not merged, not deployed, no production migration, live accounting off |
| 4–8 | Not started | |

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

## Phase 3A — what was done (2026-12-20)

Migration `202612220001_phase3a_permission_hardening.sql` (additive; no business record changed —
`scripts/db/test-migration-preserves-data.sh`, 25 tables, identifiers and halala totals identical).

1. **Specific restaurant permissions**: `restaurant.menu`, `.refund.request`, `.refund.approve`,
   `.refund.payout`, `.inventory.manage`, `.shift.close`, `.shift.review`. Functions and policies check
   them (approve/reject refund, cancel a paid group order, confirm payout, close/review shift, menu,
   recipes, menu images, stock items). Restaurant owners keep every power they had; cashiers and
   managers keep request, payout and shift close; managers still cannot approve (limit 0 SAR).
2. **Delegation within scope**: unchanged rule "grant only what you hold" now also covers the new
   permissions; appointing an investor needs `finance.investor.manage`.
3. **Group ownership**: Group Owner and Super Admin are protected roles — not grantable or revocable
   from the app. `bootstrap_group_owner` refuses a second owner unless `p_allow_additional => true`,
   and writes `GROUP_OWNER_GRANTED` to the activity log. Triggers refuse removing, deactivating or
   deleting the last group owner.
4. **Ten finance permissions** (`finance.summary`, `.reports`, `.expense.record`, `.expense.approve`,
   `.journal.post`, `.adjustment.approve`, `.payment.reconcile`, `.period.close`, `.investor.manage`,
   `.distribution.approve`); approvals, journals, period close and investor powers are sensitive.
   Expenses need `finance.expense.record`; settlement reports and electronic reconciliation need
   `finance.payment.reconcile`; the restaurant financial report needs `finance.reports`.
5. **Isolation**: investor and business accountant are per-business roles (no automatic group-wide
   view); tests prove a laundry accountant reads nothing of the restaurant through tables, functions,
   reports or receipts storage.
6–7. **Terms and labels**: "Sales after discounts (incl. VAT)", "Net sales (excl. VAT, after refunds)",
   "Preliminary operational estimate"; a Preliminary/Reconciled badge on financial figures (all
   Preliminary until Phase 3 periods are closed). Glossary: `ACCOUNTING.md` §2.
8. **Translated business names**: `businesses.name_ar`, `name_ms`, set in Administration → Businesses;
   screens show the name in the current language, falling back to the registered name. None invented.
9. **Synthetic data separation**: `deployment_environment` marker (default `production`; the local
   seed sets `local`; `scripts/db/mark-environment.sql` sets `staging`). Production refuses synthetic
   test accounts (`.test`, `.example`, `.invalid`). Integration and browser suites refuse to run unless
   the database says local or staging.
10. **Environment indicator**: banner on every screen for local/staging builds, and a warning when
   the app and database disagree (`NEXT_PUBLIC_APP_ENV`).
11. **Tests**: all 301 earlier checks pass (four expectations updated on purpose: the cashier's
   permission list, the investor granted per business, the count of restaurant-owner powers, the test
   group owners now added with `p_allow_additional`). New: pgTAP 66, browser 3, unit 4 + 8.
12. **Before/after migration checks**: `MIGRATIONS.md` → Phase 3A.

Design documents for approval: `ACCOUNTING.md`, `CHART_OF_ACCOUNTS.md`,
`FINANCIAL_POSTING_RULES.md`, `RECONCILIATION.md`.

## Known limitations after Phase 3A

- `record_expense` still also requires restaurant selling access (drawer expenses); accountants
  record expenses through the Phase 3B finance functions.
- Purchases and supplier payments still use `restaurant.admin`; they move to finance permissions with
  the posting rules in 3B.
- Branch-level restriction is still not enforced.
- The environment marker defaults to `production`; a staging database must be marked with
  `scripts/db/mark-environment.sql` before tests run against it.

## Phase 3B — what was done (2026-12-28)

Owner decisions applied: one ledger per legal entity (business and branch as line dimensions); entity,
CR and VAT status configurable; chart provisional; VAT on advances at the tax point; periodic weighted
average; drawer expenses recorded then approved; configurable cutoff; granular accountant permissions.

- Migrations `202612280001_phase3b_ledger_core.sql`, `…0002_phase3b_posting_rules.sql`,
  `…0003_phase3b_reports_controls.sql` (MIGRATIONS.md → Phase 3B). Data preservation: PASS for all three.
- Chart of accounts (65 accounts, CHART_OF_ACCOUNTS.md), mapping keys, double-entry journal,
  automatic posting queue with retry, manual journals with approval and reversal, opening-balance and
  adjustment journals (second person), monthly periods with close checklist and reopening by a second
  person.
- Reports: trial balance, P&L, balance sheet, cash flow, receivables, payables, customer advances,
  security deposits, VAT working report, inventory valuation and COGS; filters by legal entity,
  business, branch; drill-down to the source; logged, formula-safe CSV and print.
- Market expenses with VAT only on a tax invoice, evidence upload, limits, approval after the fact.
- Cash transfers (drawer, safe, bank, owner), bank deposits, refundable security deposits.
- Reconciliation: clearing (Hala, mada, Visa, wallets), daily cash, statement CSV import and matching,
  account reconciliation.
- Investors: agreements per business without built-in terms; distributions from closed periods only,
  approved by another person, posted as a payable.
- Finance workspace screens (`/finance`, `/finance/ledger`, `/journals`, `/reports`, `/reconciliation`,
  `/expenses`, `/periods`, `/investors`, `/settings`) in English, Arabic and Malay.
- Staging: build guard and runtime block (STAGING.md); emergency procedures (EMERGENCY_RECOVERY.md).
- ZATCA: ZATCA_GAP_ANALYSIS.md and ZATCA_IMPLEMENTATION_PROPOSAL.md (no implementation, no claim).
- Tests: see TESTING.md → Phase 3B.

## Known limitations after Phase 3B

- The ledger is off until legal entity details and a cutoff are set; no real figures exist yet.
- No staging Supabase project exists yet (owner action); Vercel previews fail the build guard until
  the Preview variables are set.
- Branch dimension is recorded but branch-level permissions are still not enforced.
- Statement import reads one simple CSV layout; real Hala/bank formats need a sample from the owner.
- COGS needs a month-end stock count with unit costs; items without cost are listed, never guessed.
- Receipts remain browser-rendered and are not ZATCA Phase 2 e-invoices; the QR is not TLV.
- `scripts/seed.ts` hard-coded URL fallback and `next.config.ts` image host are pre-existing.
- Combined multi-entity view is a management view, not consolidated statements (no eliminations).

## Phase 3C — what was done (2026-12-28/29)

- Security (`202612290001_phase3c_security.sql`): hash-chained audit log with verification screen;
  branch-level scope on 11 tables; finance and admin roles cannot be branch-limited; MFA readiness report,
  backup authenticator, owner MFA recovery script; hard-coded project URLs removed; `npm audit` 0;
  credential rotation procedure (CREDENTIAL_ROTATION.md, owner action, nothing rotated).
- Staging: owner step-by-step guide (STAGING.md), GitHub Actions workflow started by tags, guards in both
  directions (test tools refuse production; production builds refuse test databases).
- Accounting (`202612290002_phase3c_accounting.sql`): activation gate (accountant verifies, a different
  owner with MFA activates); period locks against close/posting races; legacy expenses inside the window
  posted; cutoff report and `history_complete` check; supplier credit notes; purchases paid from the drawer;
  owner transactions (capital, drawings, reimbursements, loans, other) with maker–checker and account 2630;
  explained vs unexplained reconciliation differences with evidence; opening balance workbook; zero-cost
  stock flagged; supplier balances net of credit notes.
- Screens: `/finance/setup`, `/finance/opening`, `/finance/owners`; settlement evidence and column-mapping
  import in reconciliation; credit notes and "pay from my drawer" on purchases (EN/AR/MS).
- ZATCA: ZATCA_PLAN.md (Wave 25 deadline 1 Feb 2027, document types, numbering, Phase 2 readiness, build vs
  provider); Phase 1 TLV QR encoder and printed QR (unit-tested; no compliance claim).
- Release: RELEASE_PLAN.md (backup and restore test, schema comparison, staging rehearsal, order,
  acceptance scripts, rollback, monitoring); `scripts/db/verify-phase3c.sql`.
- Tests: TESTING.md → Phase 3C (663 executed checks, all passing locally).

## Known limitations after Phase 3C

- Staging not yet created (owner); nothing has run against a hosted database. The staging workflow and
  Vercel previews stop on purpose until it exists.
- Hala and bank import cannot be confirmed against real files until the owner sends anonymised samples.
- Opening balance form takes group-order and supplier ids as text (a picker is a small follow-up).
- Phase 1 QR not yet scanned with ZATCA's validation app; ZATCA Phase 2 not started.
- MFA enrolment at login is not browser-tested (needs a TOTP generator in the test).
- `create_purchase` / `record_supplier_payment` still check restaurant admin (Phase 4).

## Next (only after the owner approves Phase 3C)

Owner actions (key rotation, sign-up off, staging project), staging run of every suite, then the production
release per RELEASE_PLAN.md with separate approval. Phase 4 not started.
