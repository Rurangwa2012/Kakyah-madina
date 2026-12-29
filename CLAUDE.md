# Kak Yah Group ERP — instructions for Claude

Read this file, then `docs/erp/PROGRESS.md`, before doing any work in this repository.

## Objective

Turn the existing Kak Yah Madina restaurant system into **Kak Yah Group ERP**: one platform,
one login, separate permissions per business, and integrated finance for:

1. Kak Yah Restaurant (exists today: POS, group/Umrah orders, menu, stock, shifts, VAT receipts)
2. Kak Yah Catering (Phase 5)
3. Kak Yah Laundry (Phase 6)
4. Kak Yah Central Finance (Phase 3: ledger, receivables/payables, reconciliation, reports)

The restaurant is live at https://kakyah-madina.vercel.app/ and must keep working throughout.
Never rebuild from scratch; extend what exists.

## Existing architecture

- Next.js 15 App Router, React 19, TypeScript, Tailwind 4. Pages are client components.
- Supabase Auth, PostgreSQL (RLS), Storage (`menu` public, `receipts` private), Realtime.
- Money-changing logic lives in SECURITY DEFINER database functions (`finalize_sale`,
  `open_shift`, `close_shift`, `record_stock_change`, `create_group_order`, `record_expense`, ...).
- Two server routes use the service role: `src/app/api/employees`, `src/app/api/receipts`.
- Languages: English, Arabic (RTL), Malay in `src/i18n/messages.ts`. All three must stay complete.
- Some files keep Firebase-era names (`src/lib/firestore.ts`, `firebaseUser`). The backend is
  Supabase. Never add Firebase back.

## Roadmap (one phase at a time, owner approval between phases)

0 Assessment (done) · 1A Critical security (done, provisionally approved) · 1B Financial
integrity (done, provisionally approved) · 2 Central administration: businesses, memberships,
workspaces (done, provisionally approved) · 3A Pre-finance hardening and accounting design (done,
design conditionally approved 2026-12-28) · 3B Ledger, posting, reports, reconciliation, periods,
investors (done on branch `erp/phase-3-central-finance`, conditionally approved as a development
milestone 2026-12-28) · 3C Security, accounting validation, release readiness (done on branch
`erp/phase-3c-release-readiness`, **awaiting approval**; no production deploy or Phase 4 until approved) · 4 Restaurant operations and kitchen production · 5 Catering · 6 Laundry ·
7 Integration and staging review · 8 Production release. Do not start a phase without the owner's
explicit approval.

## Security requirements

- Enforce permissions in the database (RLS + function checks), not only in the UI.
- Functions: deny by default. Every new function in `public` needs an explicit
  `grant execute ... to authenticated` only if clients must call it, and must check
  `is_staff()` / `is_owner()` (later: per-business permissions) itself.
- Every new table needs explicit `grant select ... to authenticated` (only what clients need) and
  `grant select, insert, update, delete ... to service_role`; never rely on project default privileges
  (newer Supabase projects, like staging, give none). Never grant anything to `anon`. Never let clients write `daily_summaries`, `counters`,
  `receipts`, `payments`, `refunds`, `orders` directly.
- Audit identity comes from the session (trigger `stamp_audit_identity`); never trust client fields.
- Never expose the service role key to the browser; never use `NEXT_PUBLIC_` for secrets.
- Never commit `.env.local`. Never ask for or use production credentials. No hard-coded project URLs.
- Never disable RLS to fix an error. Never "roll back" to an insecure policy.

## Database requirements

- Versioned migrations in `supabase/migrations/` (`YYYYMMDDNNNN_name.sql`). Never edit an applied
  migration; add a new one. `202609200000_baseline_schema.sql` is the pre-migration baseline and is
  already applied in production — never run it there.
- Additive changes only unless the owner approves otherwise. Preserve ids, order numbers
  (`S-0001`, `U-0001`), sales, payments, inventory, receipts, settings.
- Money is integer halalas (20 SAR = 2000). Business dates use Asia/Riyadh.
- Every financial write is atomic (one function call) and idempotent (idempotency key).
- Production migrations need: backup, read-only schema comparison, dry run on staging,
  data-preservation test, written rollback, owner approval. See `docs/erp/MIGRATIONS.md`.

## Businesses and permissions (Phase 2, details in `docs/erp/AUTHORIZATION.md`)

- Access comes only from `business_memberships` (person + business or whole group + role).
  Check permissions with `has_permission(business_id, 'code')` / `has_group_permission('code')`
  in policies and functions. `is_staff()` / `is_owner()` mean restaurant sell / admin.
- Every business table has `business_id` (default or parent-derived, never from the client) and
  composite FKs to parents so records cannot cross businesses. `business_id` never changes.
- Nothing is granted automatically. Financial access is explicit (`finance.*`). Group ownership only
  via `scripts/db/grant-group-owner.sql` after the owner confirms the person.
- Cashiers have restaurant access only. Restaurant Manager has no refund approval until the owner
  sets a limit. Finance is a workspace, not a business. Legal entities and VAT numbers are never
  assumed shared or invented.
- New pages live under their workspace (`/restaurant/*`, `/catering`, `/laundry`, `/finance`,
  `/admin/*`) and use `WorkspacePage` / `RoleGate`; old paths redirect in `next.config.ts`.
- New strings for group screens go in `src/i18n/group.ts` (en, ar, ms).
- Phase 3A: check the specific permission, not `is_owner()`, in new code: `restaurant.menu`,
  `restaurant.refund.request|approve|payout`, `restaurant.inventory.manage`, `restaurant.shift.close|review`,
  and the ten `finance.*` permissions (matrix in `docs/erp/AUTHORIZATION.md`). In the UI use
  `RoleGate need="..."`. Group Owner / Super Admin are protected roles: never grantable from the app;
  the last group owner cannot be removed.
- Business display names: `businessName(b, locale)` (`name_ar`, `name_ms` fall back to `name`).
- `deployment_environment` says local/staging/production. Test suites refuse anything else than
  local/staging; never mark a production database otherwise.

## Accounting (Phase 3, design in `docs/erp/ACCOUNTING.md`)

- Double-entry ledger per legal entity; business and branch are line dimensions. Debits = credits,
  integer halalas, posted entries immutable; corrections only by reversal or adjusting entries.
- Every money event posts through the shared posting service (outbox row in the same transaction,
  idempotency key `source_type:source_id:event`); accounting failures never block a sale and are
  listed as failed/blocked for retry.
- Rules use mapping keys, not account codes (`docs/erp/FINANCIAL_POSTING_RULES.md`,
  `docs/erp/CHART_OF_ACCOUNTS.md`). Never invent opening balances, costs, salaries, allocations,
  investor terms, legal entities or VAT numbers. No ZATCA compliance claims.
- Figures are "Preliminary" until their period is closed and reconciled
  (`docs/erp/RECONCILIATION.md`); only then "Reconciled" / "Accounting profit".
- Phase 3B (built): posting happens in `ledger_process_event` from `posting_events` (captured by
  triggers, processed at commit, errors swallowed). New money events need a `ledger_capture` trigger
  and a `when '<source_type>'` branch in `ledger_build_event`; never call `ledger_post` from the UI.
  Manual entries only through `ledger_prepare_journal` / `ledger_prepare_reversal` +
  `ledger_approve_journal` by another person. Journal tables are immutable; never add an update path.
- The ledger is OFF until a business has `legal_entity_id`, its entity has `ledger_start_date` **and**
  `ledger_active` (Phase 3C). `ledger_active` changes only through `ledger_activate_entity` (complete
  checklist, accountant verification by another person, owner with MFA). Never set any of these in
  production without the owner's explicit approval and verified details. While off, events wait as
  `blocked` and are posted after activation; never delete or skip them.
- Phase 3C: owner money only through `owner_transactions` (maker–checker, safe or bank, never a drawer);
  opening balances only through the evidenced workbook (`ledger_opening_*`); reconciliation differences
  are explained only by evidence items (`ledger_reconcile_account_items`), never by invented entries; a
  written explanation does not clear the `no_unexplained_differences` check. New audit rows are
  hash-chained; never update audit rows or disable the chain trigger. Branch-limited memberships cannot
  hold finance or administration powers.
- New Phase 3C strings go in `src/i18n/release.ts` (`rel.*`, en, ar, ms). Statement imports use the
  column mapper in `src/utils/statementImport.ts`; never hard-code a Hala or bank layout.
- VAT on customer advances is posted at receipt (Saudi tax point); completion posts only the remaining
  VAT. Security deposits (2440) are never advances (2410) or revenue. Settlements and cash transfers
  are never revenue or expense. COGS = periodic weighted average via `ledger_propose_cogs`.
- Maker–checker everywhere: journals, expenses, period reopening, distributions. Distributions only
  from a closed period. Combined views are "management view — not consolidated financial statements".
- Every export goes through `ledger_log_export` first; CSV through `toCsv` (formula-safe).
- Finance screens: `src/app/finance/*` with `FinanceSection`, `useLedgerScope`, `ScopeFilters`
  (`src/components/finance/ledgerUi.tsx`); strings in `src/i18n/ledger.ts` (en, ar, ms).
- Preview builds: `scripts/check-deploy-env.mjs` runs as `prebuild`; see `docs/erp/STAGING.md`.
  Emergencies: `docs/erp/EMERGENCY_RECOVERY.md` (never bypass the audit controls).
- ZATCA: plan in `docs/erp/ZATCA_PLAN.md`; Phase 1 TLV QR in `src/lib/invoiceQr.ts` (only with a valid
  VAT number). No compliance claim and no Fatoora connection (sandbox or production) without approval.
- Release: `docs/erp/RELEASE_PLAN.md`; post-migration checks up to `scripts/db/verify-phase3c.sql`.

## Financial rules (Phase 1B)

- Every money movement is a `payments` row: `direction` in/out, `kind`, `shift_id`, `business_date`.
  Cash in a drawer only through a cashier's open shift.
- Refunds only through `create_refund` / `create_group_refund` -> `approve_refund` | `reject_refund`
  -> `confirm_refund_settlement`. Never exceed what was paid; a refund belongs to its approval day.
- Group orders: payments via `record_group_payment`; revenue on `complete_group_order`; payment status
  is separate from fulfilment status.
- Settlement reports are compared, never counted as sales. No invented Hala API.
- Purchases via `create_purchase` only; a purchase is stock, never also an expense.
- Sales minus expenses is a "preliminary operational estimate"; once a period is closed and reconciled
  in the ledger, its ledger result may be called "Accounting profit".

## Testing requirements

Run before every commit that changes behaviour (details in `docs/erp/TESTING.md`):

```
npm run lint && npx tsc --noEmit && npm run build
npm test                    # unit
npm run test:db             # pgTAP security + regression (local Supabase)
npm run test:integration    # through real Supabase APIs + /api/receipts (local only)
npm run test:e2e            # browser smoke test (local only)
npm run test:migration -- supabase/migrations/<new>.sql
npm run test:concurrency    # two-session period lock test (local only)
psql … -f scripts/db/verify-phase3c.sql   # read-only post-migration checks
```

Never report a test as passing unless it was executed. Record failures in `docs/erp/PROGRESS.md`.

## Deployment restrictions

- Work on branches (`erp/<phase>`); never push to or merge into `main` without owner approval.
- Never modify the production database, run production migrations, or deploy to production
  without the owner's separate explicit approval.
- Use a local or staging Supabase with synthetic data only.
- Never delete external projects, services or business records.

## Coding standards

- TypeScript strict, ESLint clean, no unused code. Small functions, clear names.
- Business rules in database functions; UI calls them through `src/services/*`.
- Escape all text placed in HTML (`escapeHtml` in `src/utils/receiptGuard.ts`).
- Every user-visible string in all three languages.
- Do not invent prices, investor terms, VAT numbers or other business facts — ask the owner.
- Keep `docs/erp/*.md` current after each stage.
