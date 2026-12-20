-- Grants whole-group ownership to ONE confirmed person. Run manually, as the database owner,
-- only after the owner has confirmed the email address in writing. Never run it from the app.
--
--   psql "$DATABASE_URL" -v email='owner@example.com' -f scripts/db/grant-group-owner.sql
--
-- If a group owner already exists the script stops. Adding a second owner is a separate decision:
-- then call  select public.bootstrap_group_owner('<email>', p_allow_additional => true);
--
-- The person must already have an active profile. Afterwards, check the result rows below.
\set ON_ERROR_STOP on
select public.bootstrap_group_owner(:'email') as membership_id;
select u.email, r.code as role, m.granted_at
from public.business_memberships m
join public.roles r on r.id = m.role_id
join public.profiles u on u.id = m.user_id
where m.active and r.code = 'group_owner';
