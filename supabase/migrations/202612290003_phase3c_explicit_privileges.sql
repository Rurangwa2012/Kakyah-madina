-- Phase 3C: explicit table privileges (staging compatibility).
-- Older Supabase projects (production, local) give every new table in public to `authenticated` and
-- `service_role` through default privileges. Newer projects (the staging project) do not, so tables that
-- relied on those defaults (for example settlement_reports) were unreadable there. This migration states
-- the privileges the application was tested with, so behaviour no longer depends on how a project was
-- created. On production and local it changes nothing except the hardening at the end.
-- * Only select/insert/update/delete are granted; row level security still decides which rows.
-- * Nothing is granted to anon.
-- * Hardening: authenticated and anon lose TRUNCATE, TRIGGER and REFERENCES on public tables (never used by
--   the app; TRUNCATE is not governed by row level security).
-- Generated from the privileges of the fully migrated, tested schema (all 663 checks passed with them).

grant select on table public.account_mappings to authenticated;
grant delete, insert, select, update on table public.account_mappings to service_role;
grant select on table public.account_reconciliations to authenticated;
grant delete, insert, select, update on table public.account_reconciliations to service_role;
grant select on table public.account_templates to authenticated;
grant delete, insert, select, update on table public.account_templates to service_role;
grant select on table public.accounting_periods to authenticated;
grant delete, insert, select, update on table public.accounting_periods to service_role;
grant delete, insert, select, update on table public.audit_chain_anchor to service_role;
grant insert, select on table public.audit_logs to authenticated;
grant delete, insert, select, update on table public.audit_logs to service_role;
grant select on table public.bank_deposits to authenticated;
grant delete, insert, select, update on table public.bank_deposits to service_role;
grant select on table public.branches to authenticated;
grant delete, insert, select, update on table public.branches to service_role;
grant delete, insert, select, update on table public.buffet_tracking to authenticated;
grant delete, insert, select, update on table public.buffet_tracking to service_role;
grant select on table public.business_memberships to authenticated;
grant delete, insert, select, update on table public.business_memberships to service_role;
grant select on table public.businesses to authenticated;
grant delete, insert, select, update on table public.businesses to service_role;
grant delete, insert, select, update on table public.cash_movements to authenticated;
grant delete, insert, select, update on table public.cash_movements to service_role;
grant select on table public.counters to authenticated;
grant delete, insert, select, update on table public.counters to service_role;
grant select on table public.daily_summaries to authenticated;
grant delete, insert, select, update on table public.daily_summaries to service_role;
grant delete, insert, select, update on table public.deployment_environment to service_role;
grant select on table public.distribution_proposals to authenticated;
grant delete, insert, select, update on table public.distribution_proposals to service_role;
grant select, update on table public.expenses to authenticated;
grant delete, insert, select, update on table public.expenses to service_role;
grant select on table public.finance_settings to authenticated;
grant delete, insert, select, update on table public.finance_settings to service_role;
grant delete, insert, select on table public.group_orders to authenticated;
grant delete, insert, select, update on table public.group_orders to service_role;
grant select on table public.group_settings to authenticated;
grant delete, insert, select, update on table public.group_settings to service_role;
grant delete, insert, select, update on table public.inventory to authenticated;
grant delete, insert, select, update on table public.inventory to service_role;
grant select on table public.inventory_valuations to authenticated;
grant delete, insert, select, update on table public.inventory_valuations to service_role;
grant select on table public.investor_agreements to authenticated;
grant delete, insert, select, update on table public.investor_agreements to service_role;
grant delete, insert, select, update on table public.journal_counters to service_role;
grant select on table public.journal_drafts to authenticated;
grant delete, insert, select, update on table public.journal_drafts to service_role;
grant select on table public.journal_entries to authenticated;
grant delete, insert, select, update on table public.journal_entries to service_role;
grant select on table public.journal_lines to authenticated;
grant delete, insert, select, update on table public.journal_lines to service_role;
grant select on table public.ledger_accounts to authenticated;
grant delete, insert, select, update on table public.ledger_accounts to service_role;
grant select on table public.ledger_activation_reviews to authenticated;
grant delete, insert, select, update on table public.ledger_activation_reviews to service_role;
grant select on table public.legal_entities to authenticated;
grant delete, insert, select, update on table public.legal_entities to service_role;
grant delete, insert, select, update on table public.menu to authenticated;
grant delete, insert, select, update on table public.menu to service_role;
grant select on table public.opening_balance_items to authenticated;
grant delete, insert, select, update on table public.opening_balance_items to service_role;
grant delete, insert, select, update on table public.orders to authenticated;
grant delete, insert, select, update on table public.orders to service_role;
grant select on table public.owner_transactions to authenticated;
grant delete, insert, select, update on table public.owner_transactions to service_role;
grant select on table public.payments to authenticated;
grant delete, insert, select, update on table public.payments to service_role;
grant select on table public.period_reopen_requests to authenticated;
grant delete, insert, select, update on table public.period_reopen_requests to service_role;
grant select on table public.permissions to authenticated;
grant delete, insert, select, update on table public.permissions to service_role;
grant select on table public.posting_events to authenticated;
grant delete, insert, select, update on table public.posting_events to service_role;
grant delete, insert, select, update on table public.profiles to authenticated;
grant delete, insert, select, update on table public.profiles to service_role;
grant select on table public.purchase_items to authenticated;
grant delete, insert, select, update on table public.purchase_items to service_role;
grant select on table public.purchases to authenticated;
grant delete, insert, select, update on table public.purchases to service_role;
grant delete, insert, select, update on table public.rate_limits to service_role;
grant select on table public.receipts to authenticated;
grant delete, insert, select, update on table public.receipts to service_role;
grant delete, insert, select, update on table public.recipe_ingredients to authenticated;
grant delete, insert, select, update on table public.recipe_ingredients to service_role;
grant delete, insert, select, update on table public.recipes to authenticated;
grant delete, insert, select, update on table public.recipes to service_role;
grant select on table public.reconciliation_items to authenticated;
grant delete, insert, select, update on table public.reconciliation_items to service_role;
grant select on table public.refunds to authenticated;
grant delete, insert, select, update on table public.refunds to service_role;
grant select on table public.role_permissions to authenticated;
grant delete, insert, select, update on table public.role_permissions to service_role;
grant select on table public.roles to authenticated;
grant delete, insert, select, update on table public.roles to service_role;
grant delete, insert, select, update on table public.settings to authenticated;
grant delete, insert, select, update on table public.settings to service_role;
grant select on table public.settlement_reports to authenticated;
grant delete, insert, select, update on table public.settlement_reports to service_role;
grant insert, select on table public.shifts to authenticated;
grant delete, insert, select, update on table public.shifts to service_role;
grant select on table public.statement_imports to authenticated;
grant delete, insert, select, update on table public.statement_imports to service_role;
grant select on table public.statement_lines to authenticated;
grant delete, insert, select, update on table public.statement_lines to service_role;
grant delete, insert, select, update on table public.stock_counts to authenticated;
grant delete, insert, select, update on table public.stock_counts to service_role;
grant delete, insert, select, update on table public.stock_movements to authenticated;
grant delete, insert, select, update on table public.stock_movements to service_role;
grant select on table public.supplier_credit_notes to authenticated;
grant delete, insert, select, update on table public.supplier_credit_notes to service_role;
grant select on table public.supplier_payments to authenticated;
grant delete, insert, select, update on table public.supplier_payments to service_role;
grant delete, insert, select, update on table public.suppliers to authenticated;
grant delete, insert, select, update on table public.suppliers to service_role;
grant delete, insert, select, update on table public.terminals to authenticated;
grant delete, insert, select, update on table public.terminals to service_role;

grant select, update, usage on sequence public.posting_events_id_seq to authenticated;
grant select, update, usage on sequence public.posting_events_id_seq to service_role;

do $$
declare t record;
begin
  for t in select tablename from pg_tables where schemaname = 'public' loop
    execute format('revoke truncate, trigger, references on table public.%I from authenticated, anon', t.tablename);
  end loop;
end $$;
