# Database migrations

## Files

| File | Status | Production |
| --- | --- | --- |
| `202609200000_baseline_schema.sql` | Copy of `supabase/schema.sql` (commit b2facdb) so local/staging databases can be rebuilt | Already applied by hand. **Never run in production.** |
| `202609240001_production_pos.sql` | Shifts, payments, refunds, VAT, POS functions (same as `supabase/upgrade.sql`) | Believed applied by hand. Confirm with the schema comparison below. |
| `202612190001_phase1a_prepare.sql` | Phase 1A step 1: helpers, MFA support, profile and audit guards, safe sign-up, `create_group_order`, `record_expense` | Not applied. Works with the current live app. |
| `202612190002_phase1a_lockdown.sql` | Phase 1A step 2: removes direct client writes and public function access | Not applied. Needs the Phase 1A app version live first. |

Rules: never edit an applied migration; add a new one. Additive changes only unless the owner
approves. Every migration is tested with `npm run test:migration -- <file>` (row hashes of all
24 tables before and after must match) and the full test suite (see `TESTING.md`).

## Phase 1A production proposal (requires the owner's explicit approval)

Nothing below has been run against production.

### A. Owner actions before anything else

1. Rotate the Supabase service-role key (Project Settings → API) and update
   `SUPABASE_SERVICE_ROLE_KEY` in Vercel. The old key was inside the uploaded ZIP.
2. Supabase → Authentication → Sign In / Providers → turn off "Allow new users to sign up".
   Review Authentication → Users and the `profiles` table for unknown accounts.

### B. Backup (owner, on their own machine, never shared in chat)

1. Supabase Dashboard → Database → Backups: confirm a backup from today exists
   (or download one). 
2. Additionally, with the Supabase CLI and the production connection string kept local:
   ```
   npx supabase db dump --db-url "$PROD_DB_URL" -f backup-schema-YYYYMMDD.sql
   npx supabase db dump --db-url "$PROD_DB_URL" --data-only -f backup-data-YYYYMMDD.sql
   ```
   Store both files privately (they contain customer phone numbers).
3. Run `scripts/db/table-counts.sql` in the SQL Editor and save the result.

### C. Read-only schema comparison

Share only `backup-schema-YYYYMMDD.sql` (schema, no data) through a private channel the owner
chooses. Claude compares it with the local schema built from the migrations, especially:
`create_refund` (broken in the repository), `profiles` policies, `handle_new_user`, grants.
Any difference becomes a new migration or a change to the Phase 1A files, re-tested locally.

### D. Staging rehearsal

1. Create a separate Supabase project for staging; apply the four migration files in order;
   load `scripts/db/synthetic-data.sql` or a masked copy of production made by the owner.
2. Point a Vercel **Preview** deployment of `erp/phase-1-security` at staging
   (Preview-only environment variables).
3. Owner tests the preview: owner login, cashier login, POS sale + receipt, reprint,
   group order, expense, shift open/close, employees screen, Arabic and Malay.
4. Run `scripts/db/verify-phase1a.sql` on staging: every row `ok = true`.

### E. Production run (quiet hour, owner present)

| Step | Action | Check | If it fails |
| --- | --- | --- | --- |
| 1 | SQL Editor: `begin;` + contents of `202612190001_phase1a_prepare.sql` + `commit;` | Live POS sale, group order and expense still work in the **current** app; table counts unchanged | Transaction rolls back by itself on error. If behaviour is wrong after commit: the prepare step only adds objects; fix forward, or drop the new triggers `profiles_guard`, `audit_logs_stamp`, `settings_guard` while investigating |
| 2 | Owner approves merge of `erp/phase-1-security` into `main`; Vercel deploys | New app loads; cashier and owner log in | Vercel Instant Rollback to the previous deployment (safe: step 1 is compatible with the old app) |
| 3 | SQL Editor: `begin;` + contents of `202612190002_phase1a_lockdown.sql` + `commit;` | `scripts/db/verify-phase1a.sql` all `ok`; live sale, receipt, group order, expense, shift close | Fix forward. Do not restore the old grants: they are the vulnerabilities. If the app must be rolled back after this step, POS sales, shifts, stock and receipts keep working; group orders and expenses wait for the fix |
| 4 | Run `scripts/db/table-counts.sql` | Same counts as B.3 plus any new live transactions | Investigate before continuing |

### F. Recovery plan

- Phase 1A changes no rows, so data recovery should never be needed for it.
- Preferred recovery is a forward fix (new migration), tested locally first.
- Full database restore from the B.1 backup is the last resort, because it discards every
  sale after the backup time. It needs the owner's decision at the moment.
- The insecure pre-1A grants and policies are never restored as a rollback.

## Phase 1B and later

To be written per phase. Phase 3 will add the ledger with a backfill and reconciliation plan
(see the Phase 0 assessment).
