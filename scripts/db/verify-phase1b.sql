-- READ-ONLY checks after applying the Phase 1B migrations (safe to run in production).
-- Every row should show ok = true.

select 'refund functions exist and are callable by staff' as check,
       has_function_privilege('authenticated', 'public.create_refund(uuid,integer,text,text,text,text)', 'execute')
   and has_function_privilege('authenticated', 'public.approve_refund(uuid,uuid)', 'execute')
   and has_function_privilege('authenticated', 'public.reject_refund(uuid,text)', 'execute')
   and has_function_privilege('authenticated', 'public.confirm_refund_settlement(uuid,text)', 'execute') as ok
union all
select 'internal helpers are not callable by clients',
       not has_function_privilege('authenticated', 'public.apply_refund_approval(uuid,uuid,public.profiles)', 'execute')
   and not has_function_privilege('authenticated', 'public.refund_capacity(uuid,uuid,text,uuid)', 'execute')
   and not has_function_privilege('authenticated', 'public.settle_refund_internal(uuid,uuid,text,public.profiles)', 'execute')
   and not has_function_privilege('authenticated', 'public.shift_cash_breakdown(uuid)', 'execute')
union all
select 'no public function executable by anon',
       count(*) = 0
from pg_proc p join pg_namespace n on n.oid = p.pronamespace
where n.nspname = 'public' and has_function_privilege('anon', p.oid, 'execute')
union all
select 'clients cannot write payments, refunds, purchases, shifts or group orders',
       not has_table_privilege('authenticated', 'public.payments', 'insert')
   and not has_table_privilege('authenticated', 'public.refunds', 'insert')
   and not has_table_privilege('authenticated', 'public.purchases', 'insert')
   and not has_table_privilege('authenticated', 'public.purchase_items', 'insert')
   and not has_table_privilege('authenticated', 'public.shifts', 'update')
   and not has_table_privilege('authenticated', 'public.group_orders', 'update')
union all
select 'closed shifts are frozen (trigger present)',
       exists (select 1 from pg_trigger where tgname = 'shifts_guard' and not tgisinternal)
union all
select 'no refund exceeds what was paid',
       not exists (
         select 1 from public.orders o
         where (select coalesce(sum(r.amount_halalas), 0) from public.refunds r
                where r.original_order_id = o.id and r.status in ('pending', 'approved')) > o.total_halalas)
union all
select 'group orders: paid, refunded and balance are consistent',
       not exists (
         select 1 from public.group_orders
         where paid_halalas < 0 or paid_halalas > total_halalas
            or (status <> 'cancelled' and balance_halalas <> greatest(total_halalas - paid_halalas + refunded_halalas, 0)))
union all
select 'every payment has a business date',
       not exists (select 1 from public.payments where business_date is null)
union all
select 'purchases never paid more than their total',
       not exists (select 1 from public.purchases where paid_halalas > total_halalas);
