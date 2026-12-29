-- Run on a NEW, EMPTY Supabase project BEFORE restoring a Kak Yah dump into it.
-- A new project's default privileges would otherwise give every restored table to anon and authenticated
-- in addition to the grants stored in the dump (the dump only lists the intended grants). With these
-- defaults removed, the restored copy has exactly the privileges of the source.
\set ON_ERROR_STOP on
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated, service_role;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated, service_role;
alter default privileges for role postgres in schema public revoke execute on functions from public, anon, authenticated, service_role;
select 'restore-prepare done' as status;
