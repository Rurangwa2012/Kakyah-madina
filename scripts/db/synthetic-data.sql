-- Synthetic data for LOCAL tests only. No real customers, staff or prices.
-- Uses the pre-Phase-1A workflows so it can be loaded before a migration is applied.
insert into auth.users (id, email, raw_user_meta_data) values
  ('e0000000-0000-4000-8000-000000000001', 'owner@synthetic.test',   '{"name":"Synthetic Owner"}'),
  ('e0000000-0000-4000-8000-000000000002', 'cashier@synthetic.test', '{"name":"Synthetic Cashier"}')
on conflict (id) do nothing;
update public.profiles set role = 'owner', active = true, inventory_access = true where id = 'e0000000-0000-4000-8000-000000000001';
update public.profiles set role = 'cashier', active = true, inventory_access = true where id = 'e0000000-0000-4000-8000-000000000002';
-- From Phase 2 on, access comes from memberships: give the synthetic staff restaurant roles when they exist.
do $$
begin
  if to_regprocedure('public.service_grant_membership(uuid,text,text)') is not null then
    perform public.service_grant_membership('e0000000-0000-4000-8000-000000000001', 'KY-RESTAURANT', 'restaurant_owner');
    perform public.service_grant_membership('e0000000-0000-4000-8000-000000000002', 'KY-RESTAURANT', 'restaurant_cashier');
  end if;
end $$;

insert into public.menu (id, name, price_halalas) values
  ('f0000000-0000-4000-8000-000000000001', 'Synthetic Nasi Lemak', 2000),
  ('f0000000-0000-4000-8000-000000000002', 'Synthetic Teh Tarik', 500)
on conflict (id) do nothing;
insert into public.inventory (id, name, quantity, unit, min_stock) values
  ('f1000000-0000-4000-8000-000000000001', 'Synthetic Rice', 50, 'kg', 5)
on conflict (id) do nothing;
insert into public.suppliers (id, name) values ('f2000000-0000-4000-8000-000000000001', 'Synthetic Supplier')
on conflict (id) do nothing;

-- cashier sales through the existing server function
select set_config('request.jwt.claims', '{"sub":"e0000000-0000-4000-8000-000000000002","role":"authenticated"}', false);
select public.open_shift(10000);
select public.finalize_sale('[{"menu_id":"f0000000-0000-4000-8000-000000000001","quantity":2}]',
  '[{"method":"cash","amount_halalas":4000}]', 0, 'synthetic-sale-0001');
select public.finalize_sale('[{"menu_id":"f0000000-0000-4000-8000-000000000002","quantity":3}]',
  '[{"method":"mada","amount_halalas":1500}]', 0, 'synthetic-sale-0002');
select public.record_stock_change('f1000000-0000-4000-8000-000000000001', 'use', 3, 'synthetic use');
select public.record_cash_movement('cash_out', 500, 'synthetic petty cash');

-- the old client-side workflows (direct inserts) for group orders, expenses and receipts
insert into public.group_orders (order_number, group_name, contact_number, total_halalas, payment_status, date_key, cashier_id)
values ('U-0001', 'Synthetic Umrah group', '0500000000', 12000, 'paid', '2026-12-01', 'e0000000-0000-4000-8000-000000000002');
insert into public.expenses (category, description, amount_halalas, payment_method, date_key)
values ('utilities', 'Synthetic electricity', 3000, 'cash', '2026-12-01');
select public.bump_daily_summary('2026-12-01', 12000, 0, 12000, 0, 0, 0, 1, 0, 1, 3000);
insert into public.receipts (order_number, kind, html, storage_path)
values ('S-0001', 'student', '<p>synthetic receipt S-0001</p>', 'S-0001-receipt.html');
insert into public.refunds (original_order_id, refund_number, amount_halalas, status, created_at)
select id, 'R-SYNTH-1', 500, 'pending', public.now_ms() from public.orders where idempotency_key = 'synthetic-sale-0001';
insert into public.audit_logs (action, message, actor_id, actor_name, actor_role)
values ('LOGIN', 'synthetic login', 'e0000000-0000-4000-8000-000000000002', 'Synthetic Cashier', 'cashier');
select set_config('request.jwt.claims', '', false);
