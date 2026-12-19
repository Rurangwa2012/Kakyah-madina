-- Kak Yah Group ERP — Phase 1A, step 2 of 2: LOCK DOWN.
--
-- Removes the direct write paths and public function access that Phase 0 found
-- exploitable. Requires 202612190001_phase1a_prepare.sql AND the Phase 1A app
-- version (which uses create_group_order / record_expense) to be live: the OLD app
-- cannot create group orders or expenses after this step.
-- No table, column or row is dropped or changed; only policies and grants.
--
-- Production: only with the owner's explicit approval, right after the Phase 1A app
-- deploy. In the SQL Editor wrap in BEGIN; ... COMMIT;

-- =====================================================================
-- 1. Financial summaries: derived only, never written by clients
-- =====================================================================

drop policy if exists summary_write on public.daily_summaries;
revoke insert, update, delete, truncate on public.daily_summaries from authenticated, anon;

-- =====================================================================
-- 2. Order counters: only server functions may number orders
-- =====================================================================

drop policy if exists counters_all on public.counters;
drop policy if exists counters_select on public.counters;
create policy counters_select on public.counters for select to authenticated using (public.is_owner());
revoke insert, update, delete, truncate on public.counters from authenticated, anon;

-- =====================================================================
-- 3. Group orders: inserts only through create_group_order; staff update status only
-- =====================================================================

drop policy if exists group_insert on public.group_orders;
create policy group_insert on public.group_orders for insert to authenticated with check (false);
-- Staff may still move an order through its workflow, but not touch money or numbering.
revoke update on public.group_orders from authenticated, anon;
grant update (status, updated_at) on public.group_orders to authenticated;

-- =====================================================================
-- 4. Expenses: inserts only through record_expense
-- =====================================================================

-- Direct expense inserts would skip the summary; clients use record_expense().
drop policy if exists expenses_all on public.expenses;
drop policy if exists expenses_select on public.expenses;
drop policy if exists expenses_update on public.expenses;
create policy expenses_select on public.expenses for select to authenticated using (public.is_owner());
revoke insert, delete, truncate on public.expenses from authenticated, anon;

-- =====================================================================
-- 5. Receipts: written only by the server route (service role), never overwritten
-- =====================================================================

drop policy if exists receipts_table_write on public.receipts;
revoke insert, update, delete, truncate on public.receipts from authenticated, anon;

drop policy if exists receipts_write on storage.objects;
drop policy if exists receipts_update on storage.objects;
-- receipts_read (active staff may read/reprint) stays.

-- =====================================================================
-- 6. Table privileges: anonymous visitors get nothing in public
-- =====================================================================

revoke all on all tables in schema public from anon;
revoke all on all sequences in schema public from anon;
alter default privileges in schema public revoke all on tables from anon;
alter default privileges in schema public revoke all on sequences from anon;

-- =====================================================================
-- 7. Function execution: deny by default, allow-list for signed-in staff
-- =====================================================================

revoke execute on all functions in schema public from public, anon, authenticated;
alter default privileges in schema public revoke execute on functions from public;
alter default privileges in schema public revoke execute on functions from anon, authenticated;
grant execute on all functions in schema public to service_role;

-- Used inside RLS policies, so the authenticated role must be able to call them.
grant execute on function public.is_owner() to authenticated;
grant execute on function public.is_staff() to authenticated;
grant execute on function public.has_inventory_access() to authenticated;
grant execute on function public.is_client_request() to authenticated;
grant execute on function public.current_aal() to authenticated;
grant execute on function public.now_ms() to authenticated;
grant execute on function public.business_date_key(bigint) to authenticated;
grant execute on function public.vat_split(integer, boolean, boolean, integer) to authenticated;

-- Business operations (each checks permissions itself).
grant execute on function public.open_shift(integer, text) to authenticated;
grant execute on function public.close_shift(integer, text) to authenticated;
grant execute on function public.record_cash_movement(text, integer, text) to authenticated;
grant execute on function public.finalize_sale(jsonb, jsonb, integer, text, text, text) to authenticated;
grant execute on function public.record_stock_change(uuid, text, numeric, text) to authenticated;
grant execute on function public.create_refund(uuid, integer, text, text, text) to authenticated;
grant execute on function public.approve_refund(uuid) to authenticated;
grant execute on function public.create_group_order(text, text, text, text, bigint, jsonb, text, text) to authenticated;
grant execute on function public.record_expense(text, text, integer, text, text, text) to authenticated;

-- Deliberately NOT granted to clients: bump_daily_summary, next_order_number,
-- current_open_shift, handle_new_user, prevent_audit_mutation, guard_* and stamp_* triggers.

