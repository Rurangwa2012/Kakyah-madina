# Testing

All automated tests use a LOCAL Supabase stack and synthetic data. Integration and browser
tests refuse to run against any host other than `127.0.0.1` / `localhost`, and (since Phase 3A)
unless `app_environment()` says `local` or `staging` (the local seed marks the database `local`).

## One-time setup

```
npm ci
npx supabase start          # Docker required; prints local URL and local keys
```

Create `.env.local` with the LOCAL values printed by `npx supabase status`
(`NEXT_PUBLIC_SUPABASE_URL=http://127.0.0.1:54321`, the local anon key, the local service key).
Never put production keys in `.env.local` on a development machine used for tests.

## Suites

| Command | What it checks | Needs |
| --- | --- | --- |
| `npm run lint` / `npx tsc --noEmit` / `npm run build` | Static checks and production build | — |
| `npm test` | Unit: VAT, halalas, receipt escaping and guards, Riyadh dates, translation completeness (also keys built from templates), environment indicator, translated names, independent recalculation of the posting-rule examples | — |
| `npm run test:db` | pgTAP `supabase/tests/database/*.test.sql`: Phase 1A 45 + Phase 1B 78 + Phase 2 75 + Phase 3A 66 + Phase 3B 112 + Phase 3C security 25 + Phase 3C accounting 71 = 472 checks | local Supabase |
| `npm run test:integration` | Real Auth/PostgREST/Storage + `/api/receipts` + `/api/employees` (18 Phase 1A + 12 Phase 1B + 18 Phase 2 + 14 Phase 3B + 5 Phase 3C tests) | local Supabase, app on `KAKYAH_TEST_APP_URL` for receipts |
| `npm run test:e2e` | Chrome: `restaurant-smoke.mjs` (18 restaurant steps) then `group-smoke.mjs` (17 Phase 2 steps: login screens on 3 sizes and languages, switching, isolation by URL, admin screens, revoke, deactivate, password reset by email, phone/tablet; + 3 Phase 3A steps: environment banner and Preliminary badge, translated business name, cashier kept out of menu/dashboard/reports/expenses/reconciliation) then `finance-smoke.mjs` (18 Phase 3B steps: ledger overview, drill-down, every report, logged CSV, reconciliation, expense and journal maker–checker, periods, settings, Arabic RTL, Malay phone, cashier denied) then `setup-smoke.mjs` (10 Phase 3C steps: activation checklist, migration window check, opening balances with second approver, owner transaction maker–checker, settlement evidence, column-mapping statement import, supplier credit note, Arabic, Malay phone, cashier denied) | local Supabase (mail catcher on), built app running, Chrome |
| `npm run test:concurrency` | Two real database sessions: closing a period waits for a posting in progress, and a posting waits for a close and then sees it closed (`scripts/db/test-period-lock.sh`, refuses non-local databases) | local Supabase, `psql` |
| `npm run test:migration -- supabase/migrations/<file>.sql` | Loads synthetic data on the previous schema, records every row of every table, applies the migration; reports per table rows before/after/added/missing, business identifiers and halala totals. `ALLOW_CHANGED=a,b` lets named configuration tables gain rows (altered rows are printed) | local Supabase |

Environment for integration / e2e:

```
export KAKYAH_TEST_SUPABASE_URL=http://127.0.0.1:54321
export KAKYAH_TEST_ANON_KEY=<local anon key>
export KAKYAH_TEST_SERVICE_KEY=<local service key>
export KAKYAH_TEST_APP_URL=http://127.0.0.1:3100   # after: npm run build && npx next start -p 3100
export CHROME_PATH=/usr/bin/google-chrome           # e2e only
```

## Results log

### 2026-12-19 — Phase 1A (branch `erp/phase-1-security`)

| Suite | Before 1A (old schema/app) | After 1A |
| --- | --- | --- |
| pgTAP | 29 of 45 failed (all 23 relevant security checks failed; 4 regression checks need new functions; R1 failed because S25 demoted the owner) | 45 of 45 passed |
| Integration | 13 of 18 failed | 18 of 18 passed |
| Browser smoke | not run | 11 of 11 passed |
| Data preservation | — | 24 of 24 tables identical |
| Unit | — | 8 of 8 passed |
| Lint / types / build | pass | pass |

Not tested automatically: the full MFA enrolment and code-at-login flow in a browser (needs a
TOTP code generator in the test), physical receipt printers, Malay layout screenshots.

Read-only production checks: `scripts/db/verify-phase1a.sql`, `scripts/db/verify-phase1b.sql`.

### 2026-12-19 — Phase 1B (branch `erp/phase-1b-financial-integrity`)

| Suite | Before 1B | After 1B |
| --- | --- | --- |
| Phase 1A suites rerun on the new branch before any change | 45 + 18 + 11 passed | — |
| pgTAP | 1B file cannot run (functions missing); 1A R13 fails | 123 of 123 passed (45 + 78) |
| Integration | — | 30 of 30 passed (18 + 12) |
| Browser smoke | 11 of 11 (1A) | 18 of 18 passed, 4 consecutive clean runs after a test-timing fix |
| Data preservation | — | step 1: 24 of 24 tables identical; step 2: 26 of 26 identical |
| Unit | 8 of 8 | 19 of 19 |
| Lint / types / build | pass | pass |

Changed 1A tests (intended behaviour change, same intent): pgTAP R13 and the integration
"group order" test now complete the order through `complete_group_order`, because direct status
updates are closed in 1B.

Fixed during the run: the 1B pgTAP file read whole-day totals and failed when run after the other
suites had left data in the local database; it now empties the transactional tables inside its own
rolled-back transaction and passes on a fresh and on a used database. The browser test typed the counted cash before the close-shift form appeared
(1 failure in 3 runs); it now waits for the form. Refunds/payments were not in the realtime
publication, so lists did not refresh after approval; added in the migration.

Phase 1B pgTAP scenarios: VAT rounding (V1–V3), interrupted sale (T1–T2), partial and full refunds,
duplicate request, over-refund, cashier cannot approve, repeated approval, owner refund, VAT remainder,
reason required, method cap, rejection, card confirmation, anon/direct writes (P1–P27), legacy refund
(H1), refund in a later shift and on a later day, closed shift frozen (L1–L5), group deposit, payments,
overpayment, completion once, cancellation, deposit return, previous-app compatibility (G1–G14),
cash closing formula with discrepancy and review (C1–C6), settlement reports and reconciliation
(E1–E5), atomic idempotent purchases and supplier balances (U1–U7), report and permissions (R1–R6).

Not tested automatically: physical printers, a real Hala terminal or bank file, MFA code entry in a
browser, concurrency beyond 5 simultaneous requests.

### 2026-12-19 — Phase 2 (branch `erp/phase-2-central-administration`)

All results below are from the final commit on a freshly reset local database.

| Suite | Before Phase 2 (same branch, at edb3dff) | After Phase 2 |
| --- | --- | --- |
| pgTAP | 123 of 123 | 198 of 198 (45 + 78 + 75) |
| Integration | 30 of 30 | 48 of 48 (18 + 12 + 18) |
| Browser, restaurant | 18 of 18 | 18 of 18 |
| Browser, group | — | 17 of 17 |
| 1B app against the Phase 2 database (compatibility for the release order) | — | 18 of 18 |
| Data preservation | — | 26 of 26 tables identical |
| `scripts/db/verify-phase2.sql` on freshly migrated synthetic data | — | 13 of 13 ok |
| Unit | 19 of 19 | 20 of 20 |
| Lint / types / build / `npm audit --omit=dev` | pass / pass / pass / 2 advisories | pass / pass / pass / 0 |

Changed earlier tests (setup only, assertions unchanged): pgTAP 001/002 and the integration and
browser helpers give their synthetic users a restaurant membership, because access now comes from
memberships. The restaurant browser test expects the owner on the group home first (an owner has
several workspaces) and the denied cashier on `/workspace?denied=1`.

The 24 required scenarios and where each is proven (A = database/API assertion, B = browser step):

| # | Scenario | Proof |
| --- | --- | --- |
| 1 | Owner login | A integration 1; B group 1, restaurant "owner can log in" |
| 2 | Cashier login | A integration 2; B group 2 |
| 3 | Workspace switching | A integration 3, pgTAP M1–M4; B group 3 |
| 4 | Restaurant-only user cannot reach laundry | A integration 4, pgTAP I-series |
| 5 | Laundry-only user cannot reach restaurant | A integration 5, pgTAP L1–L14; B group 5 |
| 6 | Catering-only user isolated | A integration 6, pgTAP K1–K4; B group 6 |
| 7 | Unauthorized user cannot reach finance | A integration 7, pgTAP F1–F8; B group 7 |
| 8 | Cashier cannot assign own permissions | A integration 8, pgTAP I-series, R2 |
| 9 | Disabled employee blocked | A integration 9, pgTAP D1–D3; B group 9 |
| 10 | Revoked membership blocks next request | A integration 10, pgTAP R1; B group 10 |
| 11 | API rejection | A integration 11 (401/403 for strangers, cashiers, other businesses, group roles) |
| 12 | Database rejection | A pgTAP 003 (every denial asserts the reason) |
| 13 | Receipt rejection | A integration 13, pgTAP L-series (storage) |
| 14 | Cross-business relations prevented | A integration 14, pgTAP X1–X3 |
| 15 | Order numbers preserved | A data-preservation test, pgTAP B-series |
| 16 | Historical amounts unchanged | A data-preservation test (row hashes) |
| 17 | POS works | B restaurant sale/receipt/reprint, group 17; A integration 1A sale |
| 18 | Refunds work | B restaurant refund request/approval/credit note; A pgTAP 002, integration 1B |
| 19 | Group payments work | B restaurant group deposit + Mada; A integration 1B |
| 20 | Cash closing works | B restaurant close + owner review; A integration |
| 21 | Reconciliation works | B restaurant Hala report |
| 22 | New business needs no new login infrastructure | A integration 22, pgTAP N1–N4 |
| 23 | Arabic and Malay | A unit translation tests; B group 23, login screens, restaurant Arabic/Malay |
| 24 | Desktop, tablet and phone | B group login screens, 17 (tablet), 24 (phone), 23 (phone) |

Not tested automatically: MFA code entry in a browser, a Vercel preview with a staging Supabase
project (not available), more than one restaurant business.

### 2026-12-20 — Phase 3A (branch `erp/phase-3-central-finance`)

Baseline on this branch at 2c8d11d before any change: 301 of 301 (pgTAP 198, integration 48,
browser 18 + 17, unit 20). Final results on a freshly reset local database:

| Suite | Before (2c8d11d) | After Phase 3A |
| --- | --- | --- |
| pgTAP | 198 of 198 | 264 of 264 (45 + 78 + 75 + 66) |
| Integration | 48 of 48 | 48 of 48 |
| Browser, restaurant | 18 of 18 | 18 of 18 |
| Browser, group | 17 of 17 | 20 of 20 |
| Unit | 20 of 20 | 32 of 32 |
| Phase 2 app (2c8d11d build) against the Phase 3A database | — | 18 of 18 (restaurant browser test) |
| Data preservation (`ALLOW_CHANGED=permissions,roles,role_permissions`) | — | PASS: 25 tables; business tables identical; +15 permissions, +52 role permissions, 2 role scopes changed |
| `scripts/db/verify-phase3a.sql` | — | 9 of 9 ok |
| Lint / types / build / `npm audit --omit=dev` | pass | pass / pass / pass / 0 |

Total: 382 checks (301 earlier + 81 new), all executed and passing.

Earlier assertions changed on purpose (each with a comment in the test):

- pgTAP 003 I15: restaurant owner's permission count in the test business 2 → 5 (the split
  permissions); setup grants the investor per business (investor is now a per-business role).
- Integration phase2 #2: the cashier's permissions now list `restaurant.refund.request`,
  `restaurant.refund.payout`, `restaurant.shift.close` beside `business.access` and `restaurant.sell`.
- Integration and browser setup: the synthetic group owner is added with
  `p_allow_additional => true` (a second owner is refused by default since 3A).

Phase 3A checks (pgTAP 004): H1–H22 specific restaurant permissions; D1–D7 delegation within scope;
G1–G12 group ownership and last owner; F1–F6 finance permissions; I1–I11 financial isolation
(tables, functions, reports, receipts storage); N1–N4 translated names; E1–E4 environment marker
and synthetic-account guard.

Not tested automatically: a staging Supabase project and Vercel preview (not available), MFA code
entry in a browser.

### 2026-12-28 — Phase 3B (branch `erp/phase-3-central-finance`)

Full run (`lint`, `tsc`, `build`, then every suite on a freshly reset local Supabase, synthetic data):

| Suite | Result |
| --- | --- |
| Static: ESLint, TypeScript, production build | pass |
| Unit (`npm test`) | 43 passed (32 earlier + 11 new: CSV safety, statement parser, finance sections, deploy guard, production-data block) |
| pgTAP (`npm run test:db`) | 376 passed, 5 files (264 earlier + 112 new in `005_phase3b_ledger.test.sql`) |
| Integration (`npm run test:integration`) | 62 passed (48 earlier + 14 new in `phase3b.test.ts`: 20 parallel sales with gap-free numbers, 5× repeated key, parallel retries, broken mapping keeps the sale and recovers, cashier/anon/laundry denied, maker–checker, self-escalation refused, TB/BS balanced, settlement not revenue, duplicate statement refused, export logged) |
| Browser (`npm run test:e2e`) | restaurant 18, group 20, finance 18 — all passed |
| Data preservation (`npm run test:migration`) | 202612280001 PASS (26 tables), 0002 PASS (27), 0003 PASS (28); no business record changed |
| `scripts/db/verify-phase3b.sql` on a fresh migration | 10 of 10 ok |

Total: 537 automated checks (the 382 earlier checks plus 155 new), all passing. Logs and screenshots:
`/mnt/project-files/phase3b/`. A worked example (opening balances, sales, advances, completion,
purchase, expense, settlement, COGS → TB, P&L, BS, VAT) is `worked-example.sql` there; it runs in a
rolled-back transaction.

### 2026-12-28/29 — Phase 3C (branch `erp/phase-3c-release-readiness`), all executed locally

| Suite | Result |
| --- | --- |
| Lint, types, production build | pass |
| Unit (`npm test`) | 56 of 56 (new: ZATCA TLV QR 7, statement import 5) |
| pgTAP (`npm run test:db`) | 472 of 472 (new: 006 security 25, 007 accounting 71) |
| Concurrency (`npm run test:concurrency`) | 2 of 2 |
| Integration (`npm run test:integration`) | 67 of 67 (new: phase3c 5) |
| Browser (`npm run test:e2e`) | restaurant 18, group 20, finance 18, setup 10 = 66 of 66 |
| Data preservation | `202612290001` PASS (28 tables), `202612290002` PASS (29 tables) |
| `npm audit` | 0 vulnerabilities |

Total executed: 663 checks, all passing. The first full run found one failure (an admin screen showed
"Not set up" in red, which the browser test treats as an error); the colour was changed to amber and the
whole suite was run again.

pgTAP 007 covers the owner's scenarios: advances across VAT periods (AV1–3), invoice before payment and
receivables (IB1–2, RV1), partial refunds with cumulative rounding (RF1–2), cancellation (CN1–2), supplier
credit notes (SC1–3), rejected drawer expense (RE1–3), interrupted transaction and recovery (IT1–2, AC1,
AC11), duplicates and out-of-order events (DU1, OO1–2), cutoff boundaries (CB1–2, LE1–5), missing and
zero-cost stock (ZC1–2), drawer purchases (DP1–4), explained vs unexplained differences (RC1–5), owner
transactions (OT1–10), activation (AC1–10), opening balances (OB1–8), concurrency guard and integrity
(CC1, NL1–2).

Not run: anything against staging (no staging project yet), MFA code entry in the browser, physical
printers, scanning the printed QR with ZATCA's app.
