-- READ-ONLY: row counts for every public table (works in psql and the Supabase SQL Editor).
-- Run before and after a migration and compare the two results.
select table_name,
       (xpath('/row/c/text()',
              query_to_xml(format('select count(*) as c from public.%I', table_name), false, true, '')))[1]::text::bigint
         as row_count
from information_schema.tables
where table_schema = 'public' and table_type = 'BASE TABLE'
order by table_name;
