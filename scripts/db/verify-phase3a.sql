-- READ-ONLY checks after applying the Phase 3A migration (safe to run in staging or production).
-- Every row should show ok = true. Run the "before" counts in docs/erp/MIGRATIONS.md first and
-- compare them with the counts printed at the end.

select 'the seven specific restaurant permissions and ten finance permissions exist' as check,
       (select count(*) from public.permissions where code in ('restaurant.menu', 'restaurant.refund.request',
          'restaurant.refund.approve', 'restaurant.refund.payout', 'restaurant.inventory.manage',
          'restaurant.shift.close', 'restaurant.shift.review')) = 7
   and (select count(*) from public.permissions where code in ('finance.summary', 'finance.reports',
          'finance.expense.record', 'finance.expense.approve', 'finance.journal.post', 'finance.adjustment.approve',
          'finance.payment.reconcile', 'finance.period.close', 'finance.investor.manage',
          'finance.distribution.approve')) = 10 as ok
union all
select 'approvals, journals, period closing and investor powers are sensitive (MFA when required)',
       (select bool_and(sensitive) from public.permissions where code in ('restaurant.refund.approve',
          'restaurant.shift.review', 'finance.expense.approve', 'finance.journal.post', 'finance.adjustment.approve',
          'finance.period.close', 'finance.investor.manage', 'finance.distribution.approve'))
union all
select 'cashiers and managers cannot approve refunds or review shifts',
       not exists (select 1 from public.role_permissions rp join public.roles r on r.id = rp.role_id
                   where r.code in ('restaurant_cashier', 'restaurant_manager')
                     and rp.permission_code in ('restaurant.refund.approve', 'restaurant.shift.review', 'restaurant.menu'))
union all
select 'no cashier holds any finance permission',
       not exists (select 1 from public.role_permissions rp join public.roles r on r.id = rp.role_id
                   where r.code = 'restaurant_cashier' and rp.permission_code like 'finance.%')
union all
select 'every person who could approve refunds before still can (restaurant owners)',
       not exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                   where m.active and r.code = 'restaurant_owner'
                     and not exists (select 1 from public.role_permissions rp where rp.role_id = r.id
                                     and rp.permission_code = 'restaurant.refund.approve'))
union all
select 'group ownership cannot be granted from the app; the service grant is not client-callable',
       public.is_protected_role((select id from public.roles where code = 'group_owner'))
   and not has_function_privilege('authenticated', 'public.bootstrap_group_owner(text,boolean)', 'execute')
union all
select 'last-group-owner guards are installed',
       (select count(*) from pg_trigger where tgname in ('business_memberships_last_owner',
          'business_memberships_last_owner_delete', 'profiles_last_owner')) = 3
union all
select 'environment marker exists and is not writable by clients',
       (select count(*) from public.deployment_environment) = 1
   and not has_table_privilege('authenticated', 'public.deployment_environment', 'update')
   and not has_table_privilege('anon', 'public.deployment_environment', 'select')
union all
select 'no public function executable by anon',
       count(*) = 0
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');

-- Informational: environment kind (production must say production), translated names, owners.
select 'environment' as item, kind as value from public.deployment_environment
union all
select 'business ' || code, coalesce(name_ar, '(no Arabic name)') || ' / ' || coalesce(name_ms, '(no Malay name)')
from public.businesses
union all
select 'active group owners', count(*)::text
from public.business_memberships m join public.roles r on r.id = m.role_id
where m.active and r.code = 'group_owner';

-- After counts: must equal the before counts taken just before the migration.
select 'orders' as table_name, count(*) as row_count, coalesce(sum(total_halalas), 0) as halalas from public.orders
union all select 'payments', count(*), coalesce(sum(amount_halalas), 0) from public.payments
union all select 'refunds', count(*), coalesce(sum(amount_halalas), 0) from public.refunds
union all select 'expenses', count(*), coalesce(sum(amount_halalas), 0) from public.expenses
union all select 'group_orders', count(*), coalesce(sum(total_halalas), 0) from public.group_orders
union all select 'daily_summaries', count(*), null from public.daily_summaries
union all select 'shifts', count(*), null from public.shifts
union all select 'inventory', count(*), null from public.inventory
union all select 'receipts', count(*), null from public.receipts
union all select 'profiles', count(*), null from public.profiles
union all select 'business_memberships', count(*), null from public.business_memberships;
