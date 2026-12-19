# Authorization model (Phase 2)

Last updated: 2026-12-19 (branch `erp/phase-2-central-administration`).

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

## Permissions (21)

| Code | Scope | Sensitive (needs MFA when admin MFA is required) |
| --- | --- | --- |
| `group.businesses`, `group.users`, `group.roles`, `group.security` | group | yes |
| `group.audit`, `finance.consolidated` | group | no |
| `business.users`, `business.settings`, `restaurant.admin` | business | yes |
| `business.access`, `business.audit`, `finance.reports`, `finance.summary` | business | no |
| `restaurant.sell`, `restaurant.inventory`, `restaurant.kitchen` | business | no |
| `catering.manage`, `catering.operate`, `laundry.manage`, `laundry.reception`, `laundry.operate` | business | no |

A group-wide membership applies its business permissions in every active business.

## Role and permission matrix

| Role | Scope | Permissions |
| --- | --- | --- |
| Super Admin, Group Owner | group | all 21 (locked) |
| Accountant (group) | group | finance.consolidated, finance.reports, finance.summary |
| Auditor | group | group.audit, business.audit, finance.consolidated, finance.reports, finance.summary |
| Authorized Financial Reviewer | group | finance.consolidated, finance.reports, finance.summary |
| Investor (restricted) | group | finance.summary only (totals, no transactions) |
| Restaurant Owner (backfilled owners) | restaurant | access, users, settings, audit, finance.reports/summary, sell, inventory, kitchen, admin |
| Restaurant Manager | restaurant | access, sell, inventory, kitchen. **No admin: refunds still need the owner until the manager refund limit is confirmed** |
| Cashier | restaurant | access, sell |
| Chef | restaurant | access, kitchen, inventory |
| Kitchen Employee | restaurant | access, kitchen |
| Accountant (restaurant) | restaurant | finance.reports, finance.summary |
| Catering Manager | catering | access, catering.manage, catering.operate |
| Catering Employee, Production Employee | catering | access, catering.operate |
| Laundry Manager | laundry | access, laundry.manage, laundry.reception, laundry.operate |
| Laundry Receptionist | laundry | access, laundry.reception |
| Laundry Worker | laundry | access, laundry.operate |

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
  confirms the email. The migration grants nobody group-wide access.
- Editing role permissions needs `group.roles`, holding each permission through a group membership;
  Super Admin and Group Owner are locked.
- Enabling "require MFA for administration" needs an MFA (aal2) session.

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
