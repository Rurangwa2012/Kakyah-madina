-- Phase 3C — security remediation (additive; no business record is changed).
--   1. Audit log integrity: append-only for every role, hash chain from now on, anchor over legacy rows.
--   2. Branch-level authorization: a membership limited to a branch sees and writes only that branch.
--   3. Owner MFA readiness report (who holds sensitive permissions without a second factor).

-- ================================================================ 1. audit log integrity
revoke update, delete, truncate, references, trigger on public.audit_logs from anon, authenticated;
revoke all on public.audit_logs from anon;

create or replace function public.prevent_audit_truncate()
returns trigger language plpgsql as $$
begin
  raise exception 'Audit logs cannot be changed';
end $$;
drop trigger if exists audit_logs_no_truncate on public.audit_logs;
create trigger audit_logs_no_truncate before truncate on public.audit_logs
  for each statement execute function public.prevent_audit_truncate();

alter table public.audit_logs
  add column if not exists chain_seq bigint,
  add column if not exists prev_hash text,
  add column if not exists row_hash text;
create unique index if not exists audit_logs_chain_seq on public.audit_logs (chain_seq) where chain_seq is not null;

-- One anchor fixes the content of every row written before the chain started (legacy rows are not touched).
create table public.audit_chain_anchor (
  id text primary key default 'anchor' check (id = 'anchor'),
  legacy_rows bigint not null,
  legacy_hash text not null,
  anchored_at bigint not null default public.now_ms()
);
alter table public.audit_chain_anchor enable row level security;
revoke all on public.audit_chain_anchor from anon, authenticated;

create or replace function public.audit_row_digest(a public.audit_logs)
returns text language sql immutable set search_path = public, extensions as $$
  select encode(extensions.digest(concat_ws('|', a.id, a.action, a.message, a.actor_id, a.actor_name, a.actor_role,
    a.created_at, coalesce(a.meta::text, ''), a.source, a.business_id), 'sha256'), 'hex')
$$;

create or replace function public.audit_legacy_hash()
returns table (legacy_rows bigint, legacy_hash text) language sql stable security definer set search_path = public, extensions as $$
  select count(*), encode(extensions.digest(coalesce(string_agg(public.audit_row_digest(a), ',' order by a.created_at, a.id), ''), 'sha256'), 'hex')
  from public.audit_logs a where a.chain_seq is null
$$;

insert into public.audit_chain_anchor (legacy_rows, legacy_hash) select * from public.audit_legacy_hash();

-- Runs after the identity stamp (trigger names fire in alphabetical order: audit_logs_stamp < audit_logs_zchain).
create or replace function public.audit_chain_link()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
declare
  v_prev public.audit_logs%rowtype;
begin
  perform pg_advisory_xact_lock(hashtext('kakyah.audit_chain'));
  select * into v_prev from public.audit_logs where chain_seq is not null order by chain_seq desc limit 1;
  new.chain_seq := coalesce(v_prev.chain_seq, 0) + 1;
  new.prev_hash := coalesce(v_prev.row_hash, (select legacy_hash from public.audit_chain_anchor where id = 'anchor'));
  new.row_hash := encode(extensions.digest(new.prev_hash || '|' || public.audit_row_digest(new), 'sha256'), 'hex');
  return new;
end $$;
drop trigger if exists audit_logs_zchain on public.audit_logs;
create trigger audit_logs_zchain before insert on public.audit_logs
  for each row execute function public.audit_chain_link();

-- Recomputes the whole chain. Readable by people with group.audit or group.security.
create or replace function public.audit_verify_chain()
returns jsonb language plpgsql stable security definer set search_path = public, extensions as $$
declare
  v_anchor public.audit_chain_anchor%rowtype;
  v_legacy record;
  v_prev text;
  v_expected text;
  v_checked bigint := 0;
  v_first_bad bigint;
  r public.audit_logs%rowtype;
begin
  if not (public.has_group_permission('group.audit') or public.has_group_permission('group.security')) then
    raise exception 'Audit permission required';
  end if;
  select * into v_anchor from public.audit_chain_anchor where id = 'anchor';
  select * into v_legacy from public.audit_legacy_hash();
  v_prev := v_anchor.legacy_hash;
  for r in select * from public.audit_logs where chain_seq is not null order by chain_seq loop
    v_checked := v_checked + 1;
    v_expected := encode(extensions.digest(v_prev || '|' || public.audit_row_digest(r), 'sha256'), 'hex');
    if r.chain_seq <> v_checked or r.prev_hash is distinct from v_prev or r.row_hash is distinct from v_expected then
      v_first_bad := r.chain_seq;
      exit;
    end if;
    v_prev := r.row_hash;
  end loop;
  return jsonb_build_object(
    'ok', v_first_bad is null and v_legacy.legacy_hash = v_anchor.legacy_hash and v_legacy.legacy_rows = v_anchor.legacy_rows,
    'legacy_ok', v_legacy.legacy_hash = v_anchor.legacy_hash and v_legacy.legacy_rows = v_anchor.legacy_rows,
    'legacy_rows', v_anchor.legacy_rows,
    'chained_rows', v_checked,
    'first_broken_seq', v_first_bad,
    'anchored_at', v_anchor.anchored_at);
end $$;

-- ================================================================ 2. branch-level authorization
-- True when the signed-in person's memberships cover this branch of this business (a membership without
-- a branch covers every branch). Rows without a branch, and server work without a session, are not limited.
create or replace function public.branch_covered(p_business uuid, p_branch uuid)
returns boolean language sql stable security definer set search_path = public as $$
  select p_branch is null or auth.uid() is null or exists (
    select 1 from public.business_memberships m
    join public.profiles p on p.id = m.user_id and p.active
    join public.roles r on r.id = m.role_id and r.active
    where m.user_id = auth.uid() and m.active
      and (m.business_id is null or m.business_id = p_business)
      and (m.branch_id is null or m.branch_id = p_branch))
$$;

create or replace function public.guard_branch_write()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if not public.branch_covered(new.business_id, new.branch_id) then
    raise exception 'Your access is limited to another branch';
  end if;
  return new;
end $$;

do $$
declare
  t text;
begin
  foreach t in array array['orders', 'payments', 'refunds', 'shifts', 'cash_movements', 'expenses', 'group_orders',
                           'settlement_reports', 'terminals', 'journal_drafts', 'journal_lines'] loop
    execute format('drop policy if exists %I on public.%I', t || '_branch_scope', t);
    execute format('create policy %I on public.%I as restrictive for select to authenticated using (public.branch_covered(business_id, branch_id))',
                   t || '_branch_scope', t);
    if t not in ('journal_lines', 'journal_drafts') then
      execute format('drop trigger if exists %I on public.%I', t || '_branch_guard', t);
      execute format('create trigger %I before insert on public.%I for each row execute function public.guard_branch_write()',
                     t || '_branch_guard', t);
    end if;
  end loop;
end $$;

-- A membership limited to one branch is an operational role: it never carries finance, group or
-- user-administration powers (those need the whole business), and its branch must belong to the business.
create or replace function public.guard_branch_membership()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if new.branch_id is null then
    return new;
  end if;
  if new.business_id is null or not exists (select 1 from public.branches b where b.id = new.branch_id and b.business_id = new.business_id) then
    raise exception 'The branch must belong to the business of the membership';
  end if;
  if exists (select 1 from public.role_permissions rp where rp.role_id = new.role_id
             and (rp.permission_code like 'finance.%' or rp.permission_code like 'group.%'
                  or rp.permission_code in ('business.users', 'business.settings'))) then
    raise exception 'Finance and administration roles cannot be limited to one branch';
  end if;
  return new;
end $$;
drop trigger if exists business_memberships_branch_scope on public.business_memberships;
create trigger business_memberships_branch_scope before insert or update on public.business_memberships
  for each row execute function public.guard_branch_membership();

create or replace function public.guard_branch_role_permission()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if (new.permission_code like 'finance.%' or new.permission_code like 'group.%'
      or new.permission_code in ('business.users', 'business.settings'))
     and exists (select 1 from public.business_memberships m where m.role_id = new.role_id and m.active and m.branch_id is not null) then
    raise exception 'This role is used by branch-limited memberships; finance and administration powers cannot be added to it';
  end if;
  return new;
end $$;
drop trigger if exists role_permissions_branch_scope on public.role_permissions;
create trigger role_permissions_branch_scope before insert or update on public.role_permissions
  for each row execute function public.guard_branch_role_permission();

-- ================================================================ 3. MFA readiness
-- Everyone who holds a sensitive permission, and whether they have a verified second factor.
create or replace function public.mfa_readiness()
returns jsonb language plpgsql stable security definer set search_path = public, auth as $$
begin
  if not public.has_group_permission('group.security') then
    raise exception 'Security permission required';
  end if;
  return jsonb_build_object(
    'require_admin_mfa', coalesce((select require_admin_mfa from public.group_settings where id = 'group'), false),
    'require_owner_mfa', coalesce((select require_owner_mfa from public.settings where id = 'restaurant'), false),
    'people', coalesce((
      select jsonb_agg(x order by x->>'name')
      from (
        select jsonb_build_object(
          'user_id', p.id, 'name', p.name,
          'sensitive_permissions', count(distinct rp.permission_code),
          'group_wide', bool_or(m.business_id is null),
          'verified_factors', (select count(*) from auth.mfa_factors f where f.user_id = p.id and f.status = 'verified')) as x
        from public.profiles p
        join public.business_memberships m on m.user_id = p.id and m.active
        join public.roles r on r.id = m.role_id and r.active
        join public.role_permissions rp on rp.role_id = r.id
        join public.permissions pe on pe.code = rp.permission_code and pe.sensitive
        where p.active
        group by p.id, p.name) s), '[]'::jsonb));
end $$;

-- ================================================================ grants
revoke all on function public.audit_row_digest(public.audit_logs), public.audit_legacy_hash(), public.audit_chain_link(),
  public.audit_verify_chain(), public.branch_covered(uuid, uuid), public.guard_branch_write(),
  public.guard_branch_membership(), public.guard_branch_role_permission(), public.prevent_audit_truncate(),
  public.mfa_readiness() from public, anon, authenticated;
grant execute on function public.audit_verify_chain(), public.mfa_readiness(), public.branch_covered(uuid, uuid) to authenticated;
