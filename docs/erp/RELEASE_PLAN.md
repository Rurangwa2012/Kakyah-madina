# Controlled production release plan (Phases 1A → 3C)

Status: **plan only. Nothing here has been run against production.** Every production step needs the
owner's separate, explicit approval at the time. The live ledger stays OFF after the release; activating
it is a further decision (`/finance/setup`, accountant verification + owner with MFA).

## 0. Preconditions (owner)

| # | Precondition | Where |
| --- | --- | --- |
| P1 | Rotate the exposed service-role key and switch to the new API keys | `CREDENTIAL_ROTATION.md` |
| P2 | Public sign-up off in Supabase Auth | `SECURITY.md` |
| P3 | Staging project exists, GitHub `staging` environment and Vercel Preview variables set | `STAGING.md` |
| P4 | Owner account has two authenticator devices (backup) | Admin → Security |
| P5 | A quiet hour agreed with the restaurant manager; owner reachable throughout | — |

## 1. Backup and restore test

1. Supabase Dashboard → Database → Backups: confirm today's backup (paid plans) **and** download a logical
   dump on the owner's own machine (`MIGRATIONS.md` §B). Never share it in chat; it holds customer data.
2. **Restore test in a separate project** (never in staging or production): create a temporary Supabase
   project `kakyah-restore-test`, restore the dump, run `scripts/db/table-counts.sql` in both and compare.
   Record the time it took (this is the real recovery time). Delete the temporary project afterwards
   (owner decision; it holds real data).
3. Save the table counts of production before the release.

## 2. Read-only schema comparison

The owner exports the production **schema only** (`supabase db dump` without data) and shares it privately.
It is compared with the schema built from `supabase/migrations/` up to `202609240001`. Any difference
(functions edited by hand in the SQL editor, missing grants) becomes a reviewed fix before the release.
This is the step most likely to find surprises; nothing proceeds until it is clean.

## 3. Staging rehearsal (exactly what production will get)

1. GitHub tag `staging-migrate-N` applies every migration to staging (`.github/workflows/staging.yml`);
   `verify-phase1a/1b/2/3a/3b/3c.sql` must all be `ok = true`.
2. Tag `staging-test-N` runs lint, types, build, unit, pgTAP, integration and browser tests against staging.
3. The Vercel Preview of the release branch, pointed at staging, is used for acceptance testing (§6).
4. Dry run of the production order (§4) on a staging copy restored from a masked dump if the owner provides
   one; otherwise on synthetic data.

## 4. Production order (quiet hour)

Each migration runs inside one transaction (all or nothing). After each, check that a sale still works.

| Step | Action | Proven compatible with |
| --- | --- | --- |
| 1 | `202612190001_phase1a_prepare` | the current live app (`main`) |
| 2 | `202612200001_phase1b_financial_integrity` | the 1A app |
| 3 | `202612210001_phase2_central_administration` | the 1B app |
| 4 | `202612220001_phase3a_permission_hardening` | the Phase 2 app |
| 5 | `202612280001..0003` (Phase 3B, three files) | the 3A app |
| 6 | `202612290001_phase3c_security`, `202612290002_phase3c_accounting`, `202612290003_phase3c_explicit_privileges` | the 3B app (ledger inactive) |
| 7 | Deploy the release app (merge to `main`, owner approval) | — |
| 8 | `202612190002_phase1a_lockdown`, `202612200002_phase1b_lockdown` | release app only |
| 9 | Run every `verify-phase*.sql`; compare table counts with §1.3 | — |

Each phase was proven compatible with the app of the phase before, **not** with today's live app beyond
step 1. So the staging rehearsal must also run the current `main` build against a database migrated
through step 6. If that build fails anywhere, steps 2–7 are done together in the quiet hour with the POS
paused for those minutes (orders taken on paper and entered afterwards). Steps 8 close the old direct
writes and must come **after** the new app is live.

## 5. Data preservation

- Proven per migration with `npm run test:migration -- <file>` (row hashes of every table before and
  after; results in `PROGRESS.md`). No migration rewrites order numbers, sales, payments, receipts, stock,
  settings or expenses. Existing expenses keep their values; they are marked `legacy`.
- After step 9, compare totals: orders, payments, refunds, group orders, expenses, receipts per day for
  the last 90 days (same queries before and after; `scripts/db/table-counts.sql`).

## 6. Acceptance tests (owner and cashier, on the staging preview, then in production after step 9)

**Cashier (Arabic and English, phone and tablet):** sign in → open shift → cash sale with receipt and QR →
mada sale → split payment → reprint → request a refund → group order with deposit → record a drawer
expense with photo → close shift with counted cash → sign out.

**Owner:** sign in with authenticator → approve the refund → complete the group order and take the final
payment → review and close the shift → approve the expense → Admin → Security: verify the audit log and
MFA readiness → Admin → Employees: deactivate a test cashier and confirm they are blocked → Finance overview
(figures labelled preliminary) → Restaurant reports.

Each step is ticked with a screenshot; any failure stops the release (rollback §7 if already in production).

## 7. Rollback and recovery

| Situation | Action |
| --- | --- |
| A migration fails | The transaction rolls back by itself; stop, investigate on staging |
| New app misbehaves after step 7 | Vercel Instant Rollback to the previous deployment; steps 1–6 are compatible with it |
| Problem after the lockdowns (step 8) | Fix forward with a new migration tested on staging. Never restore the old grants or policies |
| Data damaged (not expected: all changes additive) | Last resort, owner decision: restore the §1 backup to a new project, compare, then plan the switch; sales after the backup must be re-entered from receipts |

## 8. Monitoring and incident response (first two weeks)

- Daily: Finance → overview posting queue (failed/blocked counts; stays blocked by design while the
  ledger is off), Admin → Security → audit chain verification, Supabase API and Auth logs for 401/403
  spikes, Vercel function errors.
- Restaurant: end-of-day shift difference and refunds waiting for approval.
- Incident: stop the affected action, keep selling on the POS, record what happened (who, when, which
  order), follow `EMERGENCY_RECOVERY.md`. Credentials suspected leaked → `CREDENTIAL_ROTATION.md` at once.
- Contacts and decision owner: the owner (only person who can approve production changes).

## 9. Not part of this release

Live accounting activation, ZATCA Phase 2 integration, Hala/bank automatic feeds, Phase 4–6 features.
