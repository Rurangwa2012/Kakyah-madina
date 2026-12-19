#!/usr/bin/env bash
# Proves a migration keeps existing business data unchanged.
# LOCAL ONLY: runs against the `supabase start` database container with synthetic data.
#
#   scripts/db/test-migration-preserves-data.sh supabase/migrations/<new-migration>.sql
#
# 1. resets the local DB to the migrations BEFORE the given one,
# 2. loads synthetic data (scripts/db/synthetic-data.sql),
# 3. hashes every row of every public table (columns that exist before the migration),
# 4. applies the migration and hashes again; any difference fails the test.
set -euo pipefail
MIGRATION="${1:?path to migration}"
CONTAINER="${SUPABASE_DB_CONTAINER:-supabase_db_kakyah-erp-local}"
SUPABASE="${SUPABASE_BIN:-npx supabase}"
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

hash_sql=$(psql_local -c "
select string_agg(format(
  'select %L, count(*) || '':'' || coalesce(md5(string_agg(x, ''|'' order by x)), ''-'') from (select (%s)::text x from public.%I r) s',
  table_name,
  (select 'row(' || string_agg('r.' || quote_ident(column_name), ',' order by ordinal_position) || ')'
     from information_schema.columns c where c.table_schema = 'public' and c.table_name = t.table_name),
  table_name), ' union all ' order by table_name) || ';'
from information_schema.tables t where table_schema = 'public' and table_type = 'BASE TABLE';")

before="$(psql_local -c "$hash_sql")"
psql_local < "$MIGRATION" >/dev/null
after="$(psql_local -c "$hash_sql")"

echo "$before" | sed 's/^/before /'
if [ "$before" == "$after" ]; then
  echo "PASS: $(echo "$before" | wc -l) tables identical after $name"
else
  diff <(echo "$before") <(echo "$after") || true
  echo "FAIL: data changed by $name"; exit 1
fi
