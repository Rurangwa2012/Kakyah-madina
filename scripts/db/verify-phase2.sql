-- READ-ONLY checks after applying the Phase 2 migration (safe to run in production).
-- Every row should show ok = true.

select 'the three businesses exist with their codes' as check,
       (select count(*) from public.businesses where code in ('KY-RESTAURANT', 'KY-CATERING', 'KY-LAUNDRY')) = 3 as ok
union all
select 'finance is not registered as a business',
       not exists (select 1 from public.businesses where code ilike '%FINANCE%')
union all
select 'no legal entity or VAT number was invented',
       (select count(*) from public.legal_entities) = 0
       or (select bool_and(vat_number is null or vat_number ~ '^\d{15}$') from public.legal_entities)
union all
select 'every restaurant record belongs to the restaurant',
       not exists (select 1 from public.orders where business_id <> public.restaurant_business_id())
   and not exists (select 1 from public.group_orders where business_id <> public.restaurant_business_id())
   and not exists (select 1 from public.payments where business_id <> public.restaurant_business_id())
   and not exists (select 1 from public.refunds where business_id <> public.restaurant_business_id())
   and not exists (select 1 from public.shifts where business_id <> public.restaurant_business_id())
union all
select 'group orders were not reclassified as catering',
       not exists (select 1 from public.group_orders g join public.businesses b on b.id = g.business_id
                   where b.business_type <> 'restaurant')
union all
select 'every active profile kept restaurant access matching its old role',
       not exists (
         select 1 from public.profiles p
         where p.active
           and not exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                           where m.user_id = p.id and m.active
                             and r.code = case when p.role = 'owner' then 'restaurant_owner' else 'restaurant_cashier' end))
union all
select 'nobody received group ownership automatically (expect true until bootstrap_group_owner is run)',
       not exists (select 1 from public.business_memberships m join public.roles r on r.id = m.role_id
                   where m.active and r.code in ('group_owner', 'super_admin'))
union all
select 'cashiers have restaurant access only',
       not exists (
         select 1 from public.business_memberships m
         join public.roles r on r.id = m.role_id
         where m.active and r.code = 'restaurant_cashier'
           and exists (select 1 from public.business_memberships o
                       where o.user_id = m.user_id and o.active and o.id <> m.id
                         and (o.business_id is null or o.business_id <> public.restaurant_business_id())))
union all
select 'restaurant managers do not hold owner (refund) powers',
       not exists (select 1 from public.role_permissions rp join public.roles r on r.id = rp.role_id
                   where r.code = 'restaurant_manager' and rp.permission_code = 'restaurant.admin')
union all
select 'RLS is on for every new table',
       (select bool_and(c.relrowsecurity) from pg_class c join pg_namespace n on n.oid = c.relnamespace
        where n.nspname = 'public' and c.relname in ('legal_entities', 'businesses', 'branches', 'roles', 'permissions',
              'role_permissions', 'business_memberships', 'group_settings', 'rate_limits'))
union all
select 'clients cannot write memberships, roles or permissions directly',
       not has_table_privilege('authenticated', 'public.business_memberships', 'insert')
   and not has_table_privilege('authenticated', 'public.business_memberships', 'update')
   and not has_table_privilege('authenticated', 'public.roles', 'insert')
   and not has_table_privilege('authenticated', 'public.role_permissions', 'insert')
   and not has_table_privilege('authenticated', 'public.businesses', 'update')
union all
select 'service-only functions are not callable by clients',
       not has_function_privilege('authenticated',
         coalesce(to_regprocedure('public.bootstrap_group_owner(text,boolean)'), to_regprocedure('public.bootstrap_group_owner(text)')), 'execute')
   and not has_function_privilege('authenticated', 'public.service_grant_membership(uuid,text,text)', 'execute')
   and not has_function_privilege('authenticated', 'public.hit_rate_limit(text,integer,bigint)', 'execute')
union all
select 'no public function executable by anon',
       count(*) = 0
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute');
