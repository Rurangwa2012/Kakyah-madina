# Staging environment (Phase 3B)

Status: **prepared, not created.** Claude has no access to the owner's Supabase or Vercel accounts and
must not ask for credentials, so the staging project itself has to be created by the owner (or someone
the owner trusts) following these steps. Until then, every test runs on a local Supabase on the
developer's machine with synthetic data only.

## Why

- Rehearse each production migration on a copy of the schema before touching the live restaurant.
- Give Vercel **Preview** builds (every pushed branch) a database that is not production.
- Let the owner and accountant try the finance screens with synthetic data.

## 1. Create the staging Supabase project (owner)

1. In Supabase, create a **new, separate project** (for example "kakyah-staging"), same region as
   production. Do not use a branch of the production project and do not copy production data.
2. In the new project: Authentication → turn **off** "Allow new users to sign up"; enable email.
3. On your own machine (never in chat), apply the schema in order:
   `supabase link --project-ref <staging-ref>` then `supabase db push` — this applies
   `202609200000_baseline_schema.sql` and every later migration. (The baseline is only skipped in
   **production**, where it already exists.)
4. Mark it as staging, so the app shows the staging banner and the test suites accept it:
   `psql "$STAGING_DATABASE_URL" -v kind=staging -f scripts/db/mark-environment.sql`
5. Run `psql "$STAGING_DATABASE_URL" -f scripts/db/verify-phase3b.sql`: every row must be `t`.
6. Create staff accounts with **synthetic** emails only (`*.test`, `*.example`); production refuses
   those addresses, staging accepts them.

## 2. Configure Vercel (owner)

| Variable | Production | Preview | Secret? |
| --- | --- | --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | production project URL | **staging** project URL | no |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | production anon key | staging anon key | no (public) |
| `SUPABASE_SERVICE_ROLE_KEY` | production service key | **staging** service key | **yes**, server only |
| `NEXT_PUBLIC_APP_ENV` | `production` (or unset) | `staging` | no |
| `KAKYAH_PRODUCTION_SUPABASE_HOST` | production host, e.g. `abcd.supabase.co` | same value | no |

Set each variable per environment in Vercel → Project → Settings → Environment Variables. Never give the
Preview environment the production service-role key.

## 3. What stops a preview from reaching production

1. **Build guard** (`scripts/check-deploy-env.mjs`, runs before every `next build`): a Preview or
   Development build fails unless `NEXT_PUBLIC_APP_ENV=staging`, `KAKYAH_PRODUCTION_SUPABASE_HOST` is
   set, and the Supabase URL is **not** that host. It also fails if any `NEXT_PUBLIC_*` variable name
   looks like a secret, and if a production build is marked as non-production. It never prints values.
2. **Runtime block**: if a non-production build still meets a database marked `production`, every
   screen shows a full-page "This test build is connected to production data" block, and
   `/api/receipts` and `/api/employees` answer 503 before using the service role.
3. **Database marker**: the integration and browser suites refuse any database not marked `local` or
   `staging`.

Consequence today: **until the Preview variables above are set, Vercel previews of this branch fail
to build. That is intended.** The production build (`VERCEL_ENV=production`) is unaffected.

## 4. Verification after setup

1. Push a branch; the Preview build must succeed and show the yellow "Staging" banner.
2. Temporarily set the Preview `NEXT_PUBLIC_SUPABASE_URL` to the production URL in a test deployment:
   the build must fail with "points at the production Supabase project". Restore the staging URL.
3. Run the suites against staging with the staging keys in your shell only:
   `KAKYAH_TEST_SUPABASE_URL=… KAKYAH_TEST_ANON_KEY=… KAKYAH_TEST_SERVICE_KEY=… npm run test:integration`.
