-- OWNER MFA RECOVERY (lost authenticator). Run only after a second trusted person has confirmed the
-- owner's identity in person or by a call to a known number. Never run because of a chat or e-mail request.
-- Run in the Supabase SQL editor of the affected project, replacing the three values below.
-- Effect: removes that person's authenticator factors, signs them out everywhere, and writes an
-- MFA_RECOVERY entry to the tamper-evident audit log. It changes no business or financial record.
begin;  -- the whole script is one transaction: any error undoes everything
create temp table recovery_input as
select 'owner@example.com'::text as email,                 -- the account that lost its authenticator
       'Phone lost on 2027-01-05'::text as reason,         -- why
       'Name of the person who confirmed identity'::text as confirmed_by;

do $$
declare
  v_input record;
  v_user uuid;
  v_factors int;
begin
  select * into v_input from recovery_input;
  select id into v_user from auth.users where lower(email) = lower(v_input.email);
  if v_user is null then raise exception 'No account with that e-mail'; end if;
  if length(trim(v_input.reason)) < 5 or length(trim(v_input.confirmed_by)) < 3 then
    raise exception 'Reason and confirming person are required';
  end if;
  select count(*) into v_factors from auth.mfa_factors where user_id = v_user;
  delete from auth.mfa_factors where user_id = v_user;
  delete from auth.sessions where user_id = v_user;
  insert into public.audit_logs (action, message, actor_name, actor_role, source, meta)
  values ('MFA_RECOVERY', 'Authenticator removed after identity confirmation', 'database operator', 'service', 'server',
          jsonb_build_object('user_id', v_user, 'factors_removed', v_factors, 'reason', v_input.reason,
                             'confirmed_by', v_input.confirmed_by));
  raise notice 'Removed % factor(s); the person must sign in with the password and enrol a new authenticator now.', v_factors;
end $$;
commit;
