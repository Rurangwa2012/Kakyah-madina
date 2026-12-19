-- Phase 1B: financial integrity (step 2 of 2). Apply AFTER the Phase 1B app is deployed.
--
-- Closes the direct client writes that the Phase 1A app still used:
--   * group order status changes  -> complete_group_order / cancel_group_order
--   * purchases and purchase lines -> create_purchase / record_supplier_payment
-- Production: only with the owner's explicit approval (docs/erp/MIGRATIONS.md).

-- Group orders marked completed directly (Phase 1A app) between step 1 and this step
-- have no recognised revenue yet: recognise it once, on their completion day.
with done as (
  update public.group_orders
  set revenue_recognized_at = updated_at,
      revenue_date = public.business_date_key(updated_at),
      completed_at = coalesce(completed_at, updated_at)
  where status = 'completed' and revenue_recognized_at is null
  returning revenue_date, total_halalas
)
select public.bump_daily_summary(revenue_date, total_halalas, 0, total_halalas, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0)
from done;

-- Group orders: no direct updates from clients.
drop policy if exists group_update on public.group_orders;
revoke update on public.group_orders from authenticated;

-- Purchases: written only by create_purchase / record_supplier_payment.
drop policy if exists purch_owner on public.purchases;
drop policy if exists purch_select on public.purchases;
create policy purch_select on public.purchases for select to authenticated using (public.is_owner());
revoke insert, update, delete, truncate on public.purchases from authenticated;

drop policy if exists purch_items_owner on public.purchase_items;
drop policy if exists purch_items_select on public.purchase_items;
create policy purch_items_select on public.purchase_items for select to authenticated using (public.is_owner());
revoke insert, update, delete, truncate on public.purchase_items from authenticated;

-- Payments and refunds: never written by clients (policies already deny; remove the grants too).
revoke insert, update, delete, truncate on public.payments from authenticated;
revoke insert, update, delete, truncate on public.refunds from authenticated;
