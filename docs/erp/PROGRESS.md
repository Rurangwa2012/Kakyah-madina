# Kak Yah Group ERP — progress

Update this file at the end of every work session.

## Status

| Phase | State | Notes |
| --- | --- | --- |
| 0 Assessment | Done 2026-12-19 | Owner approved architecture and roadmap |
| 1A Critical security | Done on branch `erp/phase-1-security` 2026-12-19, **awaiting owner review** | Not merged, not deployed, no production migration |
| 1B Financial integrity | Not started — needs owner approval of 1A | Scope below |
| 2–8 | Not started | See `CLAUDE.md` |

## Phase 1A — what was done

- Migrations `202612190001_phase1a_prepare.sql` and `202612190002_phase1a_lockdown.sql`
  (see `MIGRATIONS.md`, `SECURITY.md`).
- App: group orders through `create_group_order`; expenses through `record_expense`;
  `/api/receipts` validates orders, never overwrites, rejects scripts; receipt text escaped;
  no hard-coded Supabase URL; self "Set up as Owner/Cashier" removed; owner MFA (TOTP)
  enrolment in Settings, code prompt at login, optional enforcement; staff password ≥ 10 chars;
  Next.js 15.5.31; translations added for new strings (en, ar, ms).
- Tests: unit (vitest), pgTAP security/regression, integration via real local Supabase APIs,
  Chrome smoke test, migration data-preservation script. Results in `TESTING.md`.
- Local stack: `supabase/config.jsonc` (studio, analytics, SMTP and edge runtime off; TOTP on).

## Known issues (carried into 1B)

- `create_refund` fails on every call (`column reference "role" is ambiguous`); owner refunds
  skip posting; cumulative refunds not capped; refunds post to the original sale's day/shift.
- Group orders: revenue recognised only if "paid" at creation, on the pickup date; no later
  payments, deposits or balances; cancellation does not reverse revenue.
- Cash closing ignores group-order cash and refunds paid in later shifts.
- Purchases: three separate requests, UTC date.
- Browser business dates use the device clock.
- Dashboard "profit" is VAT-inclusive sales minus recorded expenses: label it a preliminary
  operational estimate until the Phase 3 ledger exists (owner instruction).
- 53 Arabic and 53 Malay translation keys were missing before 1A (unchanged by 1A).
- `postcss` advisory inside Next.js 15 (see `SECURITY.md`).

## Next: Phase 1B (after owner approval)

Repair refunds; cap cumulative refunds; correct refund dates, payments and shifts; atomic
purchases with inventory; group-order payments and balances on the server; duplicate
prevention everywhere; server-generated receipts; Asia/Riyadh business dates; cash closing and
payment reconciliation; complete Arabic and Malay; regression suite in CI; label current profit
as a preliminary estimate; preserve all historical records.

## Owner decisions still open

See the Phase 0 assessment questions (legal entities and VAT, catering data, laundry prices,
Hala report format, accountant, investors, manager refund limit, staff roles).
