# Database migrations

## Files

| File | Status | Production |
| --- | --- | --- |
| `202609200000_baseline_schema.sql` | Copy of `supabase/schema.sql` (commit b2facdb) so local/staging databases can be rebuilt | Already applied by hand. **Never run in production.** |
| `202609240001_production_pos.sql` | Shifts, payments, refunds, VAT, POS functions (same as `supabase/upgrade.sql`) | Believed applied by hand. Confirm with the schema comparison below. |
| `202612190001_phase1a_prepare.sql` | Phase 1A step 1: helpers, MFA support, profile and audit guards, safe sign-up, `create_group_order`, `record_expense` | Not applied. Works with the current live app. |
| `202612190002_phase1a_lockdown.sql` | Phase 1A step 2: removes direct client writes and public function access | Not applied. Needs the Phase 1A app version live first. |
| `202612200001_phase1b_financial_integrity.sql` | Phase 1B step 1: refunds, group payments, cash closing, payment methods, settlement reports, purchases, report; backfills new columns only | Not applied. Works with the Phase 1A app. |
| `202612200002_phase1b_lockdown.sql` | Phase 1B step 2: closes direct group-order status updates and purchase writes; recognises revenue for group orders completed directly in between | Not applied. Needs the Phase 1B app version live first. |
| `202612210001_phase2_central_administration.sql` | Phase 2: legal entities, businesses, branches, roles, permissions, memberships, business/branch columns with backfill, composite FKs, membership-based policies, admin and finance functions | Not applied. Works with the Phase 1B app (proved). Needs 1A and 1B applied first. |
| `202612220001_phase3a_permission_hardening.sql` | Phase 3A: granular permissions, protected roles, environment marker | Not applied. Works with the Phase 2 app. |
| `202612280001..0003_phase3b_*.sql` | Phase 3B: ledger, posting rules, reports and controls | Not applied. Works with the 3A app. Ledger off. |
| `202612290001_phase3c_security.sql` | Phase 3C: hash-chained audit log, branch-level scope, MFA readiness | Not applied. Works with the 3B app. |
| `202612290002_phase3c_accounting.sql` | Phase 3C: activation gate, period locks, legacy expenses, credit notes, drawer purchases, owner transactions, reconciliation items, opening balances | Not applied. Works with the 3B app; ledger stays off. |
| `202612290003_phase3c_explicit_privileges.sql` | Phase 3C: explicit select/insert/update/delete grants to `authenticated` and `service_role` (no longer relying on project default privileges, which newer Supabase projects such as staging do not give); removes TRUNCATE/TRIGGER/REFERENCES from clients | Applied to staging. Not applied to production. Works with the 3B app; on production it changes only the hardening. |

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

## Phase 1B production proposal (requires the owner's explicit approval)

Nothing below has been run against production. Phase 1A must be live first (its steps E1–E3).
1A and 1B can also go out together: apply 1A prepare, 1B step 1, deploy the 1B app, then
1A lockdown and 1B lockdown.

### What changes in existing data

No existing column of any existing row is changed (proved by `npm run test:migration`: row hashes
of all 24 tables identical after step 1, all 26 after step 2). New columns are filled:

- `payments.shift_id` / `business_date` from the order; `direction='in'`, `kind='sale'`.
- `refunds`: approved legacy refunds get `settlement_status='legacy'` and a business date.
- `group_orders`: legacy `paid` orders get `legacy_paid_halalas = total` and their original
  revenue date (they were already counted as sales); VAT estimated from current settings.
- `purchases.paid_halalas = total` where `payment_status='paid'`.

Step 2 additionally bumps the legacy daily summary once for group orders that were marked
completed directly (old app) after step 1, so their revenue is not lost.

### Steps

| Step | Action | Check | If it fails |
| --- | --- | --- | --- |
| 0 | Backup and table counts (section B above); schema-only dump compared read-only (section C) | Owner confirms backup exists | Stop |
| 1 | Staging: apply both files on the staging project, run the full test suite against staging data, owner tests the Vercel preview (refund request/approve, group deposit + payment + complete, shift close + review, purchase, reconciliation, reports, Arabic, Malay) | `scripts/db/verify-phase1b.sql` all ok | Fix on the branch, repeat |
| 2 | Production SQL Editor: `begin;` + `202612200001_phase1b_financial_integrity.sql` + `commit;` | Current (1A) app: sale, receipt, group order, expense, shift close still work; table counts unchanged | Transaction rolls back on error. After commit: fix forward (new functions are additive) |
| 3 | Owner approves merge of the 1B branch; Vercel deploys | Staff log in; refund, group payment, shift close work | Vercel Instant Rollback to the 1A app (safe: step 2 is compatible with it) |
| 4 | Production: `begin;` + `202612200002_phase1b_lockdown.sql` + `commit;` | `scripts/db/verify-phase1b.sql` all ok | Fix forward. Do not re-grant direct writes |
| 5 | Table counts again; spot-check one day's report against the till | Counts = before + new live transactions | Investigate before continuing |

### Rollback

- Code: Vercel Instant Rollback to the previous deployment (works after step 2; after step 4 the
  1A app can no longer change group-order status or record purchases until rolled forward).
- Database: forward fix only. The migrations add objects and fill new columns; they delete
  nothing. Restore from backup is the last resort and discards later sales (owner decides).

## Phase 2 production proposal (requires the owner's explicit approval)

Nothing below has been run against production. Phases 1A and 1B must be live first.

### What changes in existing data

No existing column of any existing row changes (`npm run test:migration`: 26 of 26 tables
hash-identical). New columns are filled by **column defaults** (no row updates, no triggers fire):

- `business_id` = KY-RESTAURANT on all 24 restaurant tables; `branch_id` = restaurant MAIN on 9.
- `audit_logs.business_id` = restaurant for existing rows, then the default is removed.
- Memberships: each **active** profile with role `owner` → Restaurant Owner, other active profiles →
  Cashier. Inactive profiles get none. **Nobody** gets group-wide access.
- Group orders stay restaurant records. Order numbers (`S-`, `U-`, `CN-`, `P-`) and amounts unchanged.
- `group_settings.require_admin_mfa` copies the restaurant's `require_owner_mfa`.

### Steps

| Step | Action | Check | If it fails |
| --- | --- | --- | --- |
| 0 | Backup and table counts (section B); schema-only dump compared read-only (section C) | Owner confirms backup | Stop |
| 1 | Staging: apply the migration, run every suite, owner tests the Vercel preview (login, switcher, POS, refund, group payment, shift close, reconciliation, admin screens, Arabic, Malay, phone) | `scripts/db/verify-phase2.sql` all ok | Fix on the branch, repeat |
| 2 | Production SQL Editor: `begin;` + the migration + `commit;` | 1B app: sale, receipt, refund, group payment, shift close still work; table counts unchanged; verify script all ok | Transaction rolls back on error. After commit: fix forward |
| 3 | Do **not** add or change staff between step 2 and step 4 (the 1B Employees screen writes `profiles.role`, which no longer grants access) | — | If someone was added, give them a role in the new Employees screen after step 4 |
| 4 | Owner approves merge of the Phase 2 branch; Vercel deploys | Owner and a cashier log in; old bookmarks (`/pos`, `/dashboard`) redirect | Vercel Instant Rollback to the 1B app (compatible with step 2) |
| 5 | Owner confirms the group owner's email; `psql … -v email='…' -f scripts/db/grant-group-owner.sql` | Result shows exactly one Group Owner; that person sees all workspaces | Revoke the membership in Employees & access |
| 6 | Table counts again | Counts = before + new live transactions | Investigate |

### Rollback and recovery

- Code: Vercel Instant Rollback to the 1B app works after step 2 (proved with the unchanged 1B
  browser test, 18/18, against the migrated database).
- Database: forward fix only. The migration adds tables, columns, constraints and functions and
  rewrites policies to the membership model; it deletes no data. Do not restore the old
  `profiles.role` policies: they cannot separate businesses.
- Last resort: restore the backup from step 0 (discards later sales; owner decides).

## Phase 3A production proposal (requires the owner's explicit approval)

Migration: `202612220001_phase3a_permission_hardening.sql`. Not applied anywhere except local
databases. Additive: no table, column or business row is removed or rewritten.

### What changes in existing data

| Table | Change | Business records affected |
| --- | --- | --- |
| `permissions` | 15 rows added | none |
| `role_permissions` | 52 rows added (new permissions for the built-in roles; nothing removed) | none |
| `roles` | `investor` and `business_accountant` become per-business roles of any business type — **only if nobody holds them yet** (otherwise left unchanged and reported) | none |
| `businesses` | nullable `name_ar`, `name_ms` added, left empty | none |
| new `deployment_environment` | one row, `production` by default | none |
| triggers | last-group-owner guards; synthetic-account guard (production only, on insert or email change) | none; existing profiles are not re-checked |
| functions | refund, shift, expense, settlement, report functions check the specific permission; restaurant owners hold all of them, so existing owners see no difference | none |

Proven locally with synthetic data (`ALLOW_CHANGED=permissions,roles,role_permissions
scripts/db/test-migration-preserves-data.sh supabase/migrations/202612220001_phase3a_permission_hardening.sql`):
25 tables compared row by row; every business table identical; `permissions` +15, `role_permissions`
+52 (no row missing), `roles` 2 rows altered (the two role scopes above, printed in full); order
numbers `S-0001..S-0002`, order total 5,500 halalas, payments in 5,500 / out 0, refunds 500,
expenses 3,000, group orders 12,000, counters unchanged, payment and order id checksums identical.

### Exact before-and-after checks (production run)

1. **Before** (read-only), save the output: the final query of `scripts/db/verify-phase3a.sql`
   (row counts and halala totals of orders, payments, refunds, expenses, group orders, daily
   summaries, shifts, inventory, receipts, profiles, memberships) plus:
   ```sql
   select min(order_number), max(order_number), count(*), md5(string_agg(id::text, ',' order by id)) from public.orders;
   select count(*), md5(string_agg(id::text, ',' order by id)) from public.payments;
   select id, value from public.counters order by id;
   select r.code, count(*) from public.business_memberships m join public.roles r on r.id = m.role_id where m.active group by 1 order by 1;
   ```
2. Apply the migration in one transaction (`psql -1 -v ON_ERROR_STOP=1 -f ...`).
3. **After**: run `scripts/db/verify-phase3a.sql` (every check `ok = true`; environment must say
   `production`) and repeat the step 1 queries. Row counts, halala totals, order number range, id
   checksums, counters and active memberships per role must be identical.
4. Smoke check without test transactions: sign in as a restaurant owner and confirm the dashboard,
   reports, shift review and menu screens open; sign in as a cashier and confirm the POS opens.

### Steps

1. Owner approval of Phase 3A, and the Phase 2 migration already applied (3A depends on it).
2. Backup; read-only schema comparison against the local schema at this commit.
3. Staging: restore the schema, run `psql -v kind=staging -f scripts/db/mark-environment.sql`, apply,
   run the full test suites against staging (they refuse to run unless the database says staging).
4. Production: before-checks, migration, after-checks (above), in a quiet hour with the owner present.
5. Deploy the Phase 3A app afterwards. The Phase 2 app keeps working against the 3A database for
   existing roles (tested: see TESTING.md), so the order is migration first, then app.
6. Owner sets translated business names in Administration → Businesses (optional).

### Rollback and recovery

- App: redeploy the Phase 2 build; it works with the 3A database.
- Database: the migration only adds rows, columns, functions and triggers; nothing needs to be
  restored from it. If a role lacks a permission it needs, the fix is to **grant that permission to
  the role** (Administration → Roles, or a reviewed SQL insert into `role_permissions`), never to
  remove a permission check or reopen an older, broader policy.
- Full restore from the backup only if the after-checks show any business figure changed (they
  cannot by construction, and did not in the local test), and only with the owner's approval.

## Phase 3B production proposal (requires the owner's explicit approval)

Files, in order: `202612280001_phase3b_ledger_core.sql`, `202612280002_phase3b_posting_rules.sql`,
`202612280003_phase3b_reports_controls.sql`. The Phase 3A app keeps working after all three (its
`record_expense` and `record_cash_movement` calls still exist; the new app uses the wrappers
`record_market_expense` and `record_cash_transfer`), so the order is: migrations, then the app.

### What changes in existing data

| Table | Change | Existing rows |
| --- | --- | --- |
| `payments` | `kind` may also be `security_deposit` | unchanged |
| `group_orders` | new `security_deposit_held_halalas` (default 0) | unchanged values |
| `cash_movements` | new `transfer_account` (default `safe`) | unchanged values |
| `expenses` | new `approval_status`, `vat_halalas`, `tax_invoice_ref`, `supplier_name`, evidence columns | existing rows marked `legacy` (values unchanged). Phase 3C: legacy expenses dated inside the migration window are posted at activation; earlier ones are covered by opening balances |
| `legal_entities` | new `vat_status` (`unknown`), `vat_return_period`, `ledger_start_date` (empty) | ledger stays off |
| storage | new private bucket `finance-evidence` | — |
| new tables | chart, accounts, mappings, journal, queue, drafts, periods, reconciliation, investors, settings | empty except the chart template |

Triggers are added on orders, payments, refunds, group orders, shifts, cash movements, expenses,
purchases, supplier payments and settlements. They only queue a `posting_events` row; with no cutoff
date every event is `skipped` or `blocked`, and a failure can never stop a sale (tested).

### Steps

1. Backup (section B) and read-only schema comparison (section C).
2. Staging rehearsal on a separate Supabase project ([STAGING.md](STAGING.md)): apply 3A + the three 3B
   files, run every suite, run `scripts/db/verify-phase3b.sql` (every row `ok = true`).
3. `npm run test:migration` for each file (done locally: PASS for all three, 26/27/28 tables, no
   business record changed).
4. Production, quiet hour, owner present: record the counts printed by `verify-phase3b.sql`, apply the
   three files, run the verify script again and compare counts. Then deploy the app.
5. Live accounting is **not** switched on by the migration. Activation is a separate decision: verified
   legal entity, VAT status, cutoff date, accountant-approved opening balances (opening journal approved
   by a second person).

### Rollback and recovery

Every change is additive. If the new app misbehaves, redeploy the Phase 3A app: it works with the new
schema. The ledger tables can stay (empty while inactive). Do not drop columns or tables, and never
restore an older, weaker policy. If a migration fails mid-way it rolls back as one transaction. A full
restore from the backup is the last resort ([EMERGENCY_RECOVERY.md](EMERGENCY_RECOVERY.md)).

## Phase 3C production proposal (requires the owner's explicit approval)

Files: `202612290001_phase3c_security.sql`, `202612290002_phase3c_accounting.sql`, `202612290003_phase3c_explicit_privileges.sql` (found on staging: tables that relied on default privileges were unreadable there). The whole release
order, backup/restore test, acceptance tests and rollback are in [RELEASE_PLAN.md](RELEASE_PLAN.md).

| Table | Change | Existing rows |
| --- | --- | --- |
| `audit_logs` | new `chain_seq`, `prev_hash`, `row_hash`; older rows sealed by one anchor hash | unchanged values |
| `legal_entities` | new `ledger_active` (false), activation fields | ledger stays off |
| `supplier_payments` | new `shift_id` (null) | unchanged |
| `account_reconciliations` | new `explained_halalas` (0), `unexplained_halalas` (= −difference) | nothing assumed explained |
| `account_templates` / `ledger_accounts` | new account 2630 Loans from owners per entity | added only |
| new tables | owner transactions, supplier credit notes, opening balance items, reconciliation items, activation reviews | empty |

Data preservation: `npm run test:migration` PASS for both files (28 and 29 tables, no business record
changed). After applying: `scripts/db/verify-phase3c.sql` (every row `ok = true`).

Rollback: additive; redeploy the 3B app if needed. Never remove the audit chain or branch policies to
"fix" an error; grant the missing permission instead.
