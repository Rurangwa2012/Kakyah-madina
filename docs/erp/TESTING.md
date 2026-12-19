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
| `npm test` | Unit: VAT, halalas, receipt escaping and guards | — |
| `npm run test:db` | pgTAP `supabase/tests/database/*.test.sql`: 27 security checks + 18 regression checks | local Supabase |
| `npm run test:integration` | Real Auth/PostgREST/Storage + `/api/receipts` (18 tests) | local Supabase, app on `KAKYAH_TEST_APP_URL` for receipts |
| `npm run test:e2e` | Chrome: cashier login, open shift, POS sale + receipt, reprint, Arabic RTL, close shift, owner dashboard, settings MFA card, self-sign-up blocked | local Supabase, built app running, Chrome |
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
