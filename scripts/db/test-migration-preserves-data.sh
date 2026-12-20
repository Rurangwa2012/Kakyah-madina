#!/usr/bin/env bash
# Proves a migration keeps existing business data unchanged.
# LOCAL ONLY: runs against the `supabase start` database container with synthetic data.
#
#   scripts/db/test-migration-preserves-data.sh supabase/migrations/<new-migration>.sql
#   ALLOW_CHANGED=roles,role_permissions,permissions scripts/db/test-migration-preserves-data.sh <migration>
#
# 1. resets the local DB to the migrations BEFORE the given one,
# 2. loads synthetic data (scripts/db/synthetic-data.sql),
# 3. records every row of every public table (only the columns that exist before the migration),
# 4. applies the migration and records again, then for every table reports:
#      rows before, rows after, rows added, original rows missing or altered.
#    A table passes when no original row is missing or altered and the row count is unchanged.
#    Tables named in ALLOW_CHANGED (configuration the migration deliberately extends, never business
#    records) may gain rows; any original row altered there is printed in full for review.
# 5. prints identifier and money checks for the business tables (order numbers, halala totals).
set -euo pipefail
MIGRATION="${1:?path to migration}"
CONTAINER="${SUPABASE_DB_CONTAINER:-supabase_db_kakyah-erp-local}"
SUPABASE="${SUPABASE_BIN:-npx supabase}"
ALLOW_CHANGED="${ALLOW_CHANGED:-}"
psql_local() { docker exec -i "$CONTAINER" psql -v ON_ERROR_STOP=1 -U postgres -d postgres -At "$@"; }

name="$(basename "$MIGRATION")"
dir="$(dirname "$MIGRATION")"
hold="$(mktemp -d)"
# set aside the migration under test and every later one
for f in "$dir"/*.sql; do
  if [[ "$(basename "$f")" > "$name" || "$(basename "$f")" == "$name" ]]; then mv "$f" "$hold/"; fi
done
trap 'mv "$hold"/*.sql "$dir"/ 2>/dev/null || true' EXIT
$SUPABASE db reset >/dev/null 2>&1
mv "$hold"/*.sql "$dir"/

psql_local < "$(dirname "$0")/synthetic-data.sql" >/dev/null

# One SELECT that returns (table, row as text) for every row, using the columns that exist now.
rows_sql=$(psql_local -c "
select string_agg(format('select %L, (%s)::text from public.%I r', table_name,
  (select 'row(' || string_agg('r.' || quote_ident(column_name), ',' order by ordinal_position) || ')'
     from information_schema.columns c where c.table_schema = 'public' and c.table_name = t.table_name),
  table_name), ' union all ' order by table_name)
from information_schema.tables t where table_schema = 'public' and table_type = 'BASE TABLE';")

# Business figures that must be identical before and after (identifiers, counts and halala totals).
figures_sql="
select 'orders', count(*) || ' rows; numbers ' || coalesce(min(order_number), '-') || '..' || coalesce(max(order_number), '-')
       || '; total_halalas ' || coalesce(sum(total_halalas), 0) || '; md5(ids) ' || coalesce(md5(string_agg(id::text, ',' order by id)), '-') from public.orders
union all select 'payments', count(*) || ' rows; in ' || coalesce(sum(amount_halalas) filter (where direction = 'in'), 0)
       || '; out ' || coalesce(sum(amount_halalas) filter (where direction = 'out'), 0) || '; md5(ids) ' || coalesce(md5(string_agg(id::text, ',' order by id)), '-') from public.payments
union all select 'refunds', count(*) || ' rows; amount_halalas ' || coalesce(sum(amount_halalas), 0) from public.refunds
union all select 'expenses', count(*) || ' rows; amount_halalas ' || coalesce(sum(amount_halalas), 0) from public.expenses
union all select 'group_orders', count(*) || ' rows; total_halalas ' || coalesce(sum(total_halalas), 0) from public.group_orders
union all select 'daily_summaries', count(*) || ' rows' from public.daily_summaries
union all select 'shifts', count(*) || ' rows' from public.shifts
union all select 'inventory', count(*) || ' rows' from public.inventory
union all select 'receipts', count(*) || ' rows' from public.receipts
union all select 'counters', string_agg(id || '=' || value, ', ' order by id) from public.counters;"

psql_local -c "drop table if exists public.zz_migration_check;
  create unlogged table public.zz_migration_check (tbl text, txt text);
  insert into public.zz_migration_check $rows_sql;" >/dev/null
figures_before="$(psql_local -c "$figures_sql")"

psql_local < "$MIGRATION" >/dev/null

figures_after="$(psql_local -c "$figures_sql")"
report="$(psql_local -c "
with before as (select tbl, txt from public.zz_migration_check where tbl <> 'zz_migration_check'),
     after as ($rows_sql),
     a as (select * from after x(tbl, txt) where tbl <> 'zz_migration_check'),
     tables as (select distinct tbl from before union select distinct tbl from a)
select t.tbl,
       (select count(*) from before b where b.tbl = t.tbl),
       (select count(*) from a where a.tbl = t.tbl),
       (select count(*) from (select txt from before b where b.tbl = t.tbl except all select txt from a where a.tbl = t.tbl) m)
from tables t order by t.tbl;")"
altered="$(psql_local -c "
select b.tbl || ': ' || b.txt from public.zz_migration_check b
where b.tbl = any(string_to_array('$ALLOW_CHANGED', ','))
  and not exists (select 1 from ($rows_sql) x(tbl, txt) where x.tbl = b.tbl and x.txt = b.txt);")"
psql_local -c "drop table public.zz_migration_check;" >/dev/null

fail=0
printf '%-32s %8s %8s %8s %8s  %s\n' table before after added missing result
while IFS='|' read -r tbl before after missing; do
  [ -z "$tbl" ] && continue
  added=$(( after - before + missing ))
  allowed=0; [[ ",$ALLOW_CHANGED," == *",$tbl,"* ]] && allowed=1
  result=ok
  if [ "$allowed" = 1 ]; then
    [ "$missing" -gt 0 ] && result="altered (allowed, listed below)"
    [ "$after" -lt "$before" ] && { result="FAIL rows removed"; fail=1; }
    [ "$added" -gt 0 ] && [ "$result" = ok ] && result="extended (allowed)"
  elif [ "$missing" -gt 0 ] || [ "$after" -ne "$before" ]; then
    result="FAIL"; fail=1
  fi
  printf '%-32s %8s %8s %8s %8s  %s\n' "$tbl" "$before" "$after" "$added" "$missing" "$result"
done <<< "$report"

echo
echo "Business identifiers and halala totals (before | after):"
paste -d'\n' <(echo "$figures_before" | sed 's/^/before /') <(echo "$figures_after" | sed 's/^/after  /')
[ "$figures_before" == "$figures_after" ] || { echo "FAIL: business figures changed"; fail=1; }

if [ -n "$altered" ]; then
  echo
  echo "Original configuration rows the migration altered (review each):"
  echo "$altered"
fi

echo
if [ "$fail" = 0 ]; then
  echo "PASS: $(echo "$report" | grep -c .) tables checked; no business record changed by $name"
else
  echo "FAIL: data changed by $name"; exit 1
fi
