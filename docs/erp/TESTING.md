# Testing

All automated tests use a LOCAL Supabase stack and synthetic data. Integration and browser
tests refuse to run against any host other than `127.0.0.1` / `localhost`.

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
| `npm test` | Unit: VAT, halalas, receipt escaping and guards, Riyadh dates, translation completeness (also keys built from templates) | — |
| `npm run test:db` | pgTAP `supabase/tests/database/*.test.sql`: Phase 1A 45 + Phase 1B 78 + Phase 2 75 checks | local Supabase |
| `npm run test:integration` | Real Auth/PostgREST/Storage + `/api/receipts` + `/api/employees` (18 Phase 1A + 12 Phase 1B + 18 Phase 2 tests) | local Supabase, app on `KAKYAH_TEST_APP_URL` for receipts |
| `npm run test:e2e` | Chrome: `restaurant-smoke.mjs` (18 restaurant steps) then `group-smoke.mjs` (17 Phase 2 steps: login screens on 3 sizes and languages, switching, isolation by URL, admin screens, revoke, deactivate, password reset by email, phone/tablet) | local Supabase (mail catcher on), built app running, Chrome |
| `npm run test:migration -- supabase/migrations/<file>.sql` | Loads synthetic data on the previous schema, hashes every row of every table, applies the migration, compares | local Supabase |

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
