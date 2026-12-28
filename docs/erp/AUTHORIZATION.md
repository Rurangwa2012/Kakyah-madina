# Authorization model (Phase 2, hardened in Phase 3A)

Last updated: 2026-12-20 (branch `erp/phase-3-central-finance`, Phase 3A).

## Principles

- One Supabase Auth account per person. A person's access comes only from **business memberships**.
- A membership = person + business (or the whole group) + role (+ optional branch). Nothing is granted
  automatically: a new login has no access until someone allowed to do so assigns a role.
- Every check runs in the database (`has_permission`, RLS, function checks). Screens only hide
  what the database would refuse anyway. A client-supplied `business_id` is never trusted: rows get
  their business from the column default or the parent record, and policies check the row's business.
- Finance is a **workspace**, not a business. Financial access is explicit (`finance.*` permissions).

## Tables and relationships

```
legal_entities 1─* businesses 1─* branches
                      │
                      ├─* business_memberships *─1 roles *─* permissions (via role_permissions)
                      │          │
                      │          └─ user_id → auth.users / profiles
                      │
                      └─* every restaurant table (business_id NOT NULL)
group_settings (one row)   rate_limits (server routes only)
```

- `business_memberships.business_id` null = group-wide membership (group roles only).
- Composite foreign keys `(parent_id, business_id) → parent(id, business_id)` on payments, refunds,
  cash movements, expenses, stock counts, purchases and lines, supplier payments, recipes and
  ingredients (and NOT VALID ones on orders/group orders → shifts, stock movements → inventory):
  a child row cannot point at a parent of another business.
- `business_id` can never change after insert (trigger `guard_business_column`); business `code` and
  `business_type` are immutable; restaurant tables accept only restaurant-type businesses.
- Role scope must match: a group role has no business type; a business role is only assignable in a
  business of its type; a business role cannot hold a group permission.

## Permissions (36)

| Code | Scope | Sensitive (needs MFA when admin MFA is required) |
| --- | --- | --- |
| `group.businesses`, `group.users`, `group.roles`, `group.security` | group | yes |
| `group.audit`, `finance.consolidated` | group | no |
| `business.users`, `business.settings`, `restaurant.admin` | business | yes |
| `business.access`, `business.audit` | business | no |
| `restaurant.sell`, `restaurant.inventory`, `restaurant.kitchen` | business | no |
| `restaurant.menu`, `restaurant.refund.request`, `restaurant.refund.payout`, `restaurant.inventory.manage`, `restaurant.shift.close` (3A) | business | no |
| `restaurant.refund.approve`, `restaurant.shift.review` (3A) | business | yes |
| `finance.summary`, `finance.reports`, `finance.expense.record`, `finance.payment.reconcile` | business | no |
| `finance.expense.approve`, `finance.journal.post`, `finance.adjustment.approve`, `finance.period.close`, `finance.investor.manage`, `finance.distribution.approve` (3A) | business | yes |
| `catering.manage`, `catering.operate`, `laundry.manage`, `laundry.reception`, `laundry.operate` | business | no |

A group-wide membership applies its business permissions in every active business.
`restaurant.admin` remains for purchases, suppliers, settings and other owner screens not yet split.

### What each Phase 3A restaurant permission controls

| Permission | Database checks |
| --- | --- |
| `restaurant.menu` | menu, recipes, recipe ingredients (RLS); menu images (storage) |
| `restaurant.refund.request` | `create_refund`, `create_group_refund` |
| `restaurant.refund.approve` | `approve_refund`, `reject_refund`, cancelling a paid group order, auto-approval on request |
| `restaurant.refund.payout` | `confirm_refund_settlement` (cash from the caller's open shift) |
| `restaurant.inventory.manage` | creating and editing stock items (RLS) |
| `restaurant.shift.close` | `close_shift` |
| `restaurant.shift.review` | `review_shift`; reading other people's shifts |
| `finance.expense.record` | `record_expense`; reading expenses |
| `finance.payment.reconcile` | `record_settlement_report`, `electronic_reconciliation`; reading settlement reports |
| `finance.reports` | `restaurant_financial_report`, `finance_business_report`; dashboard and reports screens |

## Role and permission matrix

| Role | Scope | Permissions |
| --- | --- | --- |
| Super Admin, Group Owner | group | all 36 (locked; protected — cannot be granted or revoked from the app) |
| Accountant (group) | group | finance.consolidated, reports, summary, expense.record, journal.post, payment.reconcile |
| Auditor | group | group.audit, business.audit, finance.consolidated, finance.reports, finance.summary |
| Authorized Financial Reviewer | group | finance.consolidated, finance.reports, finance.summary |
| Investor (restricted) | **business** (3A) | finance.summary only, for the business it is granted in |
| Accountant (business) | **business, any type** (3A) | finance.reports, summary, expense.record, journal.post, payment.reconcile |
| Restaurant Owner | restaurant | access, users, settings, audit, admin, sell, inventory, kitchen, the 7 restaurant permissions, finance.reports, summary, expense.record, expense.approve, payment.reconcile |
| Restaurant Manager | restaurant | access, sell, inventory, kitchen, refund.request, refund.payout, shift.close. **No approval: manager refund limit is 0 SAR until the owner sets one** |
| Cashier | restaurant | access, sell, refund.request, refund.payout, shift.close |
| Chef | restaurant | access, kitchen, inventory |
| Kitchen Employee | restaurant | access, kitchen |
| Catering Manager | catering | access, catering.manage, catering.operate |
| Catering Employee, Production Employee | catering | access, catering.operate |
| Laundry Manager | laundry | access, laundry.manage, laundry.reception, laundry.operate |
| Laundry Receptionist | laundry | access, laundry.reception |
| Laundry Worker | laundry | access, laundry.operate |

No role except Group Owner/Super Admin holds `finance.adjustment.approve`, `finance.period.close`,
`finance.investor.manage` or `finance.distribution.approve`; the owner grants them deliberately.

Old helpers keep working on top of this: `is_staff()` = `restaurant.sell`, `is_owner()` =
`restaurant.admin` in the restaurant, so every Phase 1A/1B function and policy is unchanged in meaning.
`profiles.role` is now a legacy mirror ('owner' iff the person holds `restaurant.admin`).

## Delegation rules

- Granting: you can only grant a role whose permissions you hold yourself in that business;
  group roles need `group.users`. Nobody can change their own access.
- Revoking, (de)activating and renaming someone needs `group.users`, or `business.users` in **every**
  business that person belongs to. The last holder of `group.users`, and of `business.users` in a
  business, cannot be removed or deactivated.
- Group ownership is granted only by `scripts/db/grant-group-owner.sql` (service role), after the owner
  confirms the email. The migration grants nobody group-wide access. Since 3A: Group Owner and Super
  Admin are protected roles (never granted or revoked through the app); a second group owner needs
  `p_allow_additional => true`; every grant is in the activity log (`GROUP_OWNER_GRANTED`); the last
  active group owner cannot be revoked, deactivated or deleted (database triggers).
- Appointing an investor needs `finance.investor.manage` in that business (3A).
- Editing role permissions needs `group.roles`, holding each permission through a group membership;
  Super Admin and Group Owner are locked.
- Enabling "require MFA for administration" needs an MFA (aal2) session.

## Phase 3B ledger permissions (no new permission codes)

The ledger uses the ten `finance.*` permissions from 3A, checked per business; an entity-wide action
(chart, mappings, VAT settings, statement import, period close) needs the permission through a group
membership or in **every** active business of that legal entity (`ledger_entity_can`).

| Action | Permission | Separation of duties |
| --- | --- | --- |
| Read ledger, reports, drill-down, exports (logged) | `finance.reports` (or `finance.summary` for the dashboard) | Only businesses where the person holds it; entity totals only with entity-wide access |
| Prepare a journal, a reversal, retry the posting queue | `finance.journal.post` | — |
| Approve any journal (manual, adjustment, opening, COGS, reversal) | `finance.adjustment.approve` | Never the preparer; MFA when required |
| Edit chart, mappings, entity VAT status and cutoff | `finance.adjustment.approve`, entity-wide | — |
| Record a market expense / attach evidence | drawer: restaurant selling + open shift; finance: `finance.expense.record` | — |
| Approve or reject an expense | `finance.expense.approve` | Never the person who recorded it |
| Expense limits and receipt rule | `business.settings` | — |
| Import statements, match lines, bank deposits, reconcile accounts | `finance.payment.reconcile` | — |
| Close a period | `finance.period.close`, entity-wide | Checklist must be complete |
| Reopen a closed period | `finance.period.close`, entity-wide, for the request and the decision | Decided by someone other than the requester; reason required |
| Investor agreements, distribution proposals | `finance.investor.manage` | — |
| Approve a distribution | `finance.distribution.approve` | Never the proposer; closed period only |

Cashiers hold none of these: every ledger table and function refuses them (pgTAP 005 L1–L4, integration).
Nobody can change their own access (Phase 2 rule), so an accountant cannot widen their own scope
(integration "self-escalation denied"). Sensitive finance permissions need MFA when the owner requires it
(`admin_mfa_ok`, unchanged).

## Phase 3C additions (no new permission codes)

| Action | Permission | Separation of duties |
| --- | --- | --- |
| Enter or remove opening balance items, prepare the opening journal | `finance.journal.post` | Approved by someone else with `finance.adjustment.approve` |
| Record an owner transaction | `finance.journal.post` | Approved or rejected by a different person with `finance.adjustment.approve` |
| Verify the ledger setup | `finance.adjustment.approve`, entity-wide | — |
| Activate live posting | `group.businesses` + authenticator (aal2) | Never the person who made the latest verification |
| Cutoff report | `finance.reports` | — |
| Reconcile with evidence items | `finance.payment.reconcile`, entity-wide | — |
| Supplier credit note | `finance.expense.record` or `restaurant.inventory.manage` | — |
| Pay a supplier from the drawer | `restaurant.inventory.manage` (or restaurant admin) + own open shift | Drawer limit applies |

Branch scope: a membership may name a branch; operational and journal rows of other branches are then
invisible and cannot be inserted. Finance (`finance.*`), group and business administration roles cannot be
branch-limited (`guard_branch_membership`, `guard_branch_role_permission`).

## Where isolation is enforced

| Layer | How |
| --- | --- |
| Database tables | RLS on every table via `has_permission(business_id, …)`; new registry tables readable only by members (`can_see_business`) |
| Database functions | Each function checks the permission for the business it touches; restaurant functions also require `is_staff`/`is_owner` |
| Storage | `receipts` bucket readable only with restaurant selling access |
| Realtime | Same RLS as the tables; memberships, businesses, branches published so revocations apply live |
| Server routes | `/api/employees` and `/api/receipts` authenticate the bearer token, rate-limit per user (database table, fails closed), and check permissions **as the caller** before using the service role |
| Navigation | `RoleGate` / `WorkspacePage` and `my_access()`; refreshed on navigation, focus and membership changes |
| Reports | `finance_business_report`, `finance_summary`, `finance_consolidated` check `finance.*` per business |

## Routing

| Path | Who |
| --- | --- |
| `/login`, `/reset-password` | everyone |
| `/workspace` | group home for people with more than one workspace (others go straight to theirs) |
| `/restaurant/{dashboard,pos,orders,group-orders,shifts,menu,inventory,purchases,buffet,expenses,reports,reconciliation,settings}`, `/restaurant/kitchen` | restaurant permissions as before (owner pages need `restaurant.admin`) |
| `/catering`, `/laundry` | members of that business (foundation; operations in phases 5 and 6) |
| `/finance` | `finance.reports`/`finance.summary` in a business or `finance.consolidated` |
| `/admin`, `/admin/{businesses,employees,roles,activity,settings,security}` | administrators (each page checks its permission) |
| Old paths (`/pos`, `/dashboard`, `/orders`, … , `/employees`, `/activity`) | temporary redirects to the new paths |

Denied pages send people to `/workspace?denied=1` (or `/unauthorized` if they have no workspace).
