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

## Step 3b — Let the automated tests open the protected preview (about 3 minutes)

Vercel protects Preview deployments with Vercel Authentication (a visitor who is not signed in to Vercel
is redirected, HTTP 302). Keep that protection, and give the test job a bypass instead:

1. Vercel → project → **Settings → Deployment Protection → Protection Bypass for Automation** → **Add
   secret** (let Vercel generate it).
2. Copy it into GitHub → **Settings → Environments → staging → Add environment secret**, named
   `VERCEL_AUTOMATION_BYPASS_SECRET`.

The job sends it only to the preview's own address (never to Supabase) and never prints it.

## Step 4 — Tell Claude "staging is ready"

Claude then (no keys involved) pushes a branch `staging-run/all-N`, which starts the **Staging** workflow:
1. **check**: proves the secrets are not production and that the database connection works;
2. **migrate**: applies every migration, marks the empty database `staging`, runs `verify-phase3b.sql`
   and `verify-phase3c.sql`;
3. **test**: pgTAP, lint, types, unit, build, integration and the four browser suites against staging;
4. **backup**: dumps staging, restores the dump into a throwaway Supabase on the runner, compares the row
   count of every table and runs the verify scripts on the copy;
5. **preview**: finds the Vercel Preview of the same commit, proves its code contains the staging
   Supabase host and not the production one, and runs the four browser suites on it.

Results appear as notices/errors on the job (connection strings are masked). Single steps:
`staging-run/check-N`, `migrate-N`, `test-N`, `backup-N`, `preview-N`. The older tags
`staging-check-*`, `staging-migrate-*`, `staging-test-*` still work where tag pushes are allowed.

### If the job says "password authentication failed"

`STAGING_DB_URL` must be the **Session pooler** URI of the staging project with the real database password
in place of `[YOUR-PASSWORD]` (no square brackets). If the password contains `@ : / ? # [ ] %` or spaces,
either URL-encode those characters (for example `@` → `%40`, `#` → `%23`) or reset the database password
(staging project → **Database → Settings → Reset database password**) to one made of letters and digits
only, then paste the URI again into the GitHub `staging` environment secret.

## What stops mistakes

| Risk | Control |
| --- | --- |
| Preview build reaches production | Build guard `scripts/check-deploy-env.mjs` fails a Preview build without `NEXT_PUBLIC_APP_ENV=staging` or pointing at the production host |
| Test build meets production data at run time | Full-screen block and `/api/*` 503 when a non-production build sees a database marked production |
| Production build uses staging keys | Staging is marked `staging`; a production build that meets a database marked staging or local is blocked (full screen and `/api/*` 503), and the build guard refuses a Production build marked non-production |
| Tests hit production | Suites refuse remote hosts unless `KAKYAH_TEST_TARGET=staging`, refuse the production host, and refuse a database not marked local/staging |
| Workflow relabels production | `mark-fresh-staging.sql` refuses any database that holds orders, payments, group orders or expenses |
| Test accounts leak to production | Production refuses synthetic addresses (`.test`, `.example`, `.invalid`); staging has sign-up off |
