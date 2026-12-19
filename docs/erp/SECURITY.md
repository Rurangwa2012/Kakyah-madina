# Security status

Last updated: 2026-12-19 (Phase 1A, branch `erp/phase-1-security`).

## Fixed in Phase 1A

| # | Issue (Phase 0 numbering) | Fix | Proven by |
| --- | --- | --- | --- |
| 1 | Staff could set their own `role`, `active`, `inventory_access` | Trigger `guard_profile_change`: non-owners may change only their own name; insert of profiles owner-only | pgTAP S1–S4, integration "cashier cannot promote", "self sign-up" |
| 2 | `bump_daily_summary` callable by anyone; `daily_summaries` writable by staff | Function revoked from `public`, `anon`, `authenticated`; table writes revoked, `summary_write` policy dropped | pgTAP S10, S13–S15; integration anon + cashier tests |
| 10 | Any new sign-up became an active cashier | `handle_new_user` creates inactive profiles with no inventory access; "Set up as Owner/Cashier" buttons removed from `/unauthorized` | pgTAP S5–S8; integration "self sign-up"; e2e stranger test |
| 11 | Every function executable without login | `revoke execute on all functions ... from public, anon, authenticated` + allow-list; default privileges changed | pgTAP S9, S12, S19 |
| 5 (part) | Group orders written by browser with client totals | Inserts only via `create_group_order` (menu prices, server numbering, idempotent); staff can update only `status` | pgTAP S16–S17, R11–R13 |
| 6 | Receipt overwrite / any order number | `/api/receipts` checks order exists, never overwrites, rejects scripts; table and storage writes for clients removed | pgTAP S22–S24; integration receipts API |
| 13 | Audit rows and counters forgeable | Trigger `stamp_audit_identity` sets actor from session, marks `source='client'`; counters writable by no client | pgTAP S18–S21; integration audit test |
| 14 | Receipt HTML not escaped | `escapeHtml` on every text field in `src/services/printer.ts` | unit tests |
| 15 | Next.js 15.5.25 critical advisories | Upgraded to 15.5.31 | `npm audit` |
| — | Hard-coded production Supabase URL fallback | Removed from `src/lib/supabase.ts` and `/unauthorized` | build + e2e with explicit local env |
| — | Expenses: 3 separate client requests | `record_expense` (owner-only, atomic, idempotent) | pgTAP R14, R17 |
| — | Owner MFA | TOTP enrolment in Settings, code prompt at login, `require_owner_mfa` setting enforced in `is_owner()`; cannot be switched on without an MFA session | pgTAP S26; e2e settings |
| — | Last owner lock-out | Last active owner cannot be demoted or deactivated | pgTAP S25 |

## Remaining (not in Phase 1A scope)

| Issue | Planned | Notes |
| --- | --- | --- |
| `create_refund` fails on every call; owner refunds skip posting; over-refunds | Phase 1B | Refunds were already broken before 1A; 1A does not change them |
| Group-order payments, deposits and balances; revenue on pickup date | Phase 1B | 1A keeps the old reporting behaviour, only server-priced |
| Receipts still generated in the browser (now validated and immutable) | Phase 1B | Server-side generation |
| Cash closing ignores group-order cash and later-shift refunds | Phase 1B | |
| Purchases are 3 separate requests | Phase 1B | Owner-only today |
| Business date in browser uses device clock | Phase 1B | New functions use Asia/Riyadh |
| Rate limiting is in-memory per serverless instance | Phase 2 | Needs a shared store |
| `postcss` advisory inside Next.js 15 (GHSA-qx2v-qp2m-jg93 and related) | Next.js 16 upgrade, Phase 2 | Affects processing of attacker-supplied CSS at build time; this app builds only its own CSS |
| Owner MFA is optional until the owner enables it | Owner action | Enrol in Settings, sign in with the code, then tick "Require MFA" |
| Service-role key was inside the uploaded ZIP | Owner action | Rotate in Supabase, update Vercel |
| Supabase "Allow new users to sign up" | Owner action | Turn off; 1A makes sign-ups harmless either way |
| Firebase web keys in old git history | Owner action | Public browser keys; delete the unused Firebase project |

## Rules for new code

See `CLAUDE.md` → Security requirements.
