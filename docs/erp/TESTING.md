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
| `npm test` | Unit: VAT, halalas, receipt escaping and guards, Riyadh dates, translation completeness | — |
| `npm run test:db` | pgTAP `supabase/tests/database/*.test.sql`: Phase 1A 45 checks + Phase 1B 78 checks | local Supabase |
| `npm run test:integration` | Real Auth/PostgREST/Storage + `/api/receipts` (18 Phase 1A + 12 Phase 1B tests, incl. concurrent requests) | local Supabase, app on `KAKYAH_TEST_APP_URL` for receipts |
| `npm run test:e2e` | Chrome, 18 steps: 1A flow plus refund request -> owner approval -> credit note, group deposit + Mada balance, shift breakdown + owner review, Hala report, reports estimate label, Malay and Arabic | local Supabase, built app running, Chrome |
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
