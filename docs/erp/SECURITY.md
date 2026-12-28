# Security status

Last updated: 2026-12-19 (Phase 2, branch `erp/phase-2-central-administration`). Authorization model: `AUTHORIZATION.md`.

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

## Fixed in Phase 1B

| Issue | Fix | Proven by |
| --- | --- | --- |
| `create_refund` failed on every call; owner refunds skipped posting | Rewritten (`request_refund_internal`, `apply_refund_approval`); owner path approves through the same code | pgTAP P1–P16; integration refunds |
| Over-refunds, duplicate refunds, double payouts | Cap on pending + approved (also per method) under a row lock; idempotency keys; approval idempotent under concurrency; one payout row per refund (unique index) | pgTAP P4, P5, P11, P16, P17; integration concurrent tests |
| Cashier could approve refunds | `approve_refund` / `reject_refund` owner-only | pgTAP P6; integration |
| Card refund shown as done before the terminal processed it | `pending_confirmation` until a reference is confirmed | pgTAP P21–P23; integration |
| Group-order status changed directly by the browser | Update grant and policy removed; `complete_group_order` / `cancel_group_order` | pgTAP G7, R13; integration |
| Purchases written by three browser requests | `create_purchase` only; direct writes revoked | pgTAP U3, U6, U7; integration |
| Owner could edit shifts directly; closed shifts editable | Update policy and grant removed; trigger freezes closed shifts for everyone | pgTAP L5, C6; integration |
| Credit notes / receipts for unknown refunds | `/api/receipts` `kind=refund` only for approved refunds | integration credit-note test |
| New internal helpers | Not granted to clients (`refund_capacity`, `apply_refund_approval`, `settle_refund_internal`, `shift_cash_breakdown`, ...) | `scripts/db/verify-phase1b.sql` |

## Fixed in Phase 2

| Issue | Fix | Proven by |
| --- | --- | --- |
| Access was all-or-nothing per role column; no separation between businesses | Business memberships + permissions checked in RLS and functions; composite FKs; immutable business columns | pgTAP 003 (75 checks: B, I, L, K, M, F, D, A, R, N, X, S, Z); integration phase2 (18) |
| `finalize_sale` accepted any active profile | Also requires restaurant selling permission | pgTAP L12; integration 5 |
| A person could be given more than the granter holds | `can_grant_role`: only roles whose permissions you hold; no self-changes; last administrator protected | pgTAP A1–A4, R1–R4; integration 8 |
| Deactivation / revocation took effect only after re-login | Every check reads memberships live; app refreshes on navigation, focus and realtime | integration 9, 10; browser 9, 10 |
| `/api/employees` created owner accounts with the service role after a role check in the app | Checks `can_provision_employee` and assigns the role **as the caller**; deletes the login if the grant fails | integration 11 + creation test |
| Rate limiting was in memory per serverless instance | Shared table `rate_limits` via `hit_rate_limit` (service role only), fails closed | integration "rate limited" |
| PostCSS advisory inside Next.js 15 (GHSA-qx2v-qp2m-jg93, -6g55-p6wh-862q, -fxqj-rqcc-2cmp, -r28c-9q8g-f849) | npm `overrides` forces PostCSS 8.5.28 (same major) under Next.js 15.5.31; `npm audit --omit=dev`: 0 | build + all suites |
| No password recovery | Forgot-password (same answer whether the email exists or not) and `/reset-password` (10+ characters, signs out everywhere afterwards) | browser "password reset" |
| Administrators without MFA | Optional group rule "require MFA for administration": sensitive permissions then need an aal2 session | pgTAP S1–S3 |

## Fixed in Phase 3A

| Issue | Fix | Proven by |
| --- | --- | --- |
| `restaurant.admin` bundled menu, refunds, stock, shifts and finance | 7 specific restaurant permissions and 10 finance permissions checked by functions and RLS | pgTAP 004 H1–H22, F1–F6; browser "cashier sees no menu, dashboard…" |
| Group ownership could be given through the app by a group administrator holding all permissions; last owner removable | Protected roles; service-only grant refusing a second owner by default; last-owner triggers; activity log entry | pgTAP 004 G1–G12 |
| Investor and business accountant were group-wide | Per-business roles; investor appointment needs `finance.investor.manage` | pgTAP 004 D3, I8–I11 |
| Tests could be pointed at a production database by mistake | `deployment_environment` marker; suites refuse anything but local/staging; production refuses synthetic accounts | pgTAP 004 E1–E4; integration setup |
| Hard-coded production URL in `.env.example` | Placeholder | review |

## Added in Phase 3B

| Risk | Control | Proven by |
| --- | --- | --- |
| Ledger tampering | Journal tables have no client write grant; update, delete and truncate refused by triggers for every database role; corrections only by reversal | pgTAP 005 L, J; verify-phase3b.sql |
| Unbalanced or duplicate postings | Deferred balance trigger; unique idempotency key `source_type:source_id:event`; queue retries reuse the key | pgTAP 005 D; integration (5× repeat, parallel retries) |
| Accounting failure blocking a sale | Posting runs after the sale in a protected block; failures become `failed`/`blocked` queue rows | integration "broken mapping keeps the sale and recovers" |
| One person posting and approving | Maker–checker on journals, expenses, reopen, distributions | pgTAP 005 J, E, PC, IN; browser second-controller steps |
| Cross-business reading | Every ledger function filters by `ledger_readable_businesses()` | pgTAP 005 L; integration laundry accountant |
| Spreadsheet formula injection in exports | Every CSV cell quoted; leading `= + - @` neutralised; every export logged | unit ledger-ui; integration export logged |
| Evidence files readable by others | Private `finance-evidence` bucket, per-business folder policy, 120-second signed links | pgTAP 005 E |
| Vercel preview builds reaching production data | Build guard `scripts/check-deploy-env.mjs` (prebuild) + runtime block when a non-production build sees a production database (screen and `/api/*` 503) | unit deploy-guard, environment |

## Fixed in Phase 3C

| Risk | Control | Proven by |
| --- | --- | --- |
| Audit entries changed or deleted unnoticed | Hash chain (`chain_seq`, `prev_hash`, `row_hash`) written by a trigger; older rows sealed by one anchor hash; no client update/delete/truncate; Admin → Security verifies the chain | pgTAP 006 A1–A9 (tamper detected) |
| A branch-limited person seeing other branches | Restrictive `*_branch_scope` policies and insert guards on 11 tables; finance and admin roles cannot be branch-limited | pgTAP 006 B1–B7 |
| Finance functions callable by the wrong person | Sweep: every finance function refuses a cashier; no SECURITY DEFINER function executable by anon | pgTAP 006 C1–C5, integration phase3c 5 |
| Sensitive actions on a stolen password | MFA readiness report, backup authenticator, documented recovery (`scripts/db/owner-mfa-recovery.sql`); activation of the ledger requires aal2 | pgTAP 006 D, 007 AC9 |
| Hard-coded project addresses | `next.config.ts` derives the image host from the environment; `scripts/seed.ts` requires its variables and refuses non-local/staging databases | grep: no project ref in code |
| Vulnerable packages | vitest 5, `npm audit`: 0 vulnerabilities (all and production-only) | `npm audit` |
| Production build pointed at a test database | Build guard and runtime block in both directions (`environmentBlock`) | unit environment |
| Live ledger switched on by a client | `ledger_active` changes only through `ledger_activate_entity` (owner, aal2, different person from the verifying accountant, complete checklist) | pgTAP 007 AC1–AC10, integration phase3c 1–2 |
| Leaked credentials | Owner procedure for revoking, rotating and verifying the old key fails, and reviewing access logs | [CREDENTIAL_ROTATION.md](CREDENTIAL_ROTATION.md) |

## Remaining

| Issue | Planned | Notes |
| --- | --- | --- |
| Service-role key was inside the uploaded ZIP | **Owner action** | [CREDENTIAL_ROTATION.md](CREDENTIAL_ROTATION.md); not done without separate approval |
| Supabase "Allow new users to sign up" | Owner action | Turn off in production and staging; sign-ups are harmless either way (no role until granted) |
| Require MFA for sensitive powers | Owner action after everyone has an authenticator | Admin → Security readiness table |
| Receipts and credit notes still rendered in the browser (validated, immutable, escaped) | Phase 4 | Server-side generation |
| Refund approval limit for the Restaurant Manager role | Owner decision | Until then managers cannot approve refunds |
| Some functions say "Unknown …" before checking permission (reveals whether an id exists) | Small follow-up | Ids are random UUIDs; no data is returned |
| `create_purchase`, `record_supplier_payment` still check restaurant admin, not `restaurant.inventory.manage` | Phase 4 | Drawer payments and credit notes already use the specific permission |
| Page frames render before the client redirect | Phase 7 (server-side route guard) | No data is served without permission |
| Firebase web keys in old git history | Owner action | Public browser keys; delete the unused Firebase project |
| Staging Supabase project not yet created | Owner action ([STAGING.md](STAGING.md)) | Until then the staging workflow and Vercel previews stop on purpose |
| ZATCA Phase 2 not implemented | [ZATCA_PLAN.md](ZATCA_PLAN.md) | Phase 1 QR built; no compliance claim |

## Rules for new code

See `CLAUDE.md` → Security requirements.
