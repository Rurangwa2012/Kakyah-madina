# Staging environment — step-by-step setup (Phase 3C)

Status: **waiting for the owner.** Creating the project needs your Supabase, GitHub and Vercel
accounts. Claude never asks for keys or passwords in chat: you paste them only into the Supabase,
GitHub and Vercel settings screens. Everything below uses a **new, empty** project with synthetic data.

Production project host (already public in the code): `dspwrfcjdcowuymjazze.supabase.co`.

## Step 1 — Create the staging Supabase project (about 5 minutes)

1. Supabase dashboard → **New project**. Name: `kakyah-staging`. Same organization and region as
   production. Choose a strong database password and keep it in your password manager.
2. Wait until the project is ready.
3. **Authentication → Sign In / Providers → Email**: keep Email enabled; turn **off**
   "Allow new users to sign up".
4. **Authentication → URL Configuration**: Site URL = your Vercel preview domain
   (for example `https://kakyah-madina-git-erp-phase-3c-release-readiness-<team>.vercel.app`) and add
   `https://*-<team>.vercel.app/**` to Redirect URLs (password reset links).

## Step 2 — Give GitHub the staging keys (about 5 minutes)

GitHub repository → **Settings → Environments → New environment** → name it `staging`.

Add these **environment secrets** (values come from the *staging* project only):

| Secret | Where to copy it in the staging project |
| --- | --- |
| `STAGING_SUPABASE_URL` | Settings → Data API (or the **Connect** button): Project URL |
| `STAGING_ANON_KEY` | Settings → API Keys: the publishable key (or legacy `anon`) |
| `STAGING_SERVICE_ROLE_KEY` | Settings → API Keys: a secret key (or legacy `service_role`) |
| `STAGING_DB_URL` | **Connect** → Connection string → **Session pooler** URI, with the database password filled in |

Then **Settings → Secrets and variables → Actions → Variables → New repository variable**:
`KAKYAH_PRODUCTION_SUPABASE_HOST` = `dspwrfcjdcowuymjazze.supabase.co` (not a secret).

## Step 3 — Configure Vercel Preview (about 5 minutes)

Vercel → project → **Settings → Environment Variables**. For each row, edit the **Preview** value only
(untick Production and Development when adding):

| Variable | Preview value |
| --- | --- |
| `NEXT_PUBLIC_SUPABASE_URL` | staging Project URL |
| `NEXT_PUBLIC_SUPABASE_ANON_KEY` | staging publishable / anon key |
| `SUPABASE_SERVICE_ROLE_KEY` | staging secret / service_role key (mark Sensitive) |
| `NEXT_PUBLIC_APP_ENV` | `staging` |
| `KAKYAH_PRODUCTION_SUPABASE_HOST` | `dspwrfcjdcowuymjazze.supabase.co` (also add to Production) |

Check that the **Production** values still point at the production project and that
`NEXT_PUBLIC_APP_ENV` is `production` or unset for Production.

## Step 4 — Tell Claude "staging is ready"

Claude then (no keys involved):
1. pushes tag `staging-check-1` → GitHub Actions proves the secrets are not production;
2. pushes `staging-migrate-1` → applies every migration, marks the empty database `staging`, runs
   `verify-phase3b.sql`;
3. pushes `staging-test-1` → runs pgTAP, integration and browser suites against staging;
4. redeploys the preview and checks the ERP through the staging URL.

## What stops mistakes

| Risk | Control |
| --- | --- |
| Preview build reaches production | Build guard `scripts/check-deploy-env.mjs` fails a Preview build without `NEXT_PUBLIC_APP_ENV=staging` or pointing at the production host |
| Test build meets production data at run time | Full-screen block and `/api/*` 503 when a non-production build sees a database marked production |
| Production build uses staging keys | Staging is marked `staging`; a production build that meets a database marked staging or local is blocked (full screen and `/api/*` 503), and the build guard refuses a Production build marked non-production |
| Tests hit production | Suites refuse remote hosts unless `KAKYAH_TEST_TARGET=staging`, refuse the production host, and refuse a database not marked local/staging |
| Workflow relabels production | `mark-fresh-staging.sql` refuses any database that holds orders, payments, group orders or expenses |
| Test accounts leak to production | Production refuses synthetic addresses (`.test`, `.example`, `.invalid`); staging has sign-up off |
