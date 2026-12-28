#!/usr/bin/env bash
# Concurrency check (LOCAL database only): a posting holds its accounting period (FOR SHARE), so closing
# the period (FOR UPDATE) waits for it; a close in progress makes a posting wait. Two real sessions.
# Usage: scripts/db/test-period-lock.sh [psql connection string]   (default: local Supabase)
set -euo pipefail
DB="${1:-postgresql://postgres:postgres@127.0.0.1:54322/postgres}"
q() { psql "$DB" -X -q -At -v ON_ERROR_STOP=1 "$@"; }
[ "$(q -c "select public.app_environment()")" = "local" ] || { echo "Refusing: not a local database"; exit 1; }
E=c9000000-0000-4000-8000-0000000000aa
cleanup() {
  q -c "delete from public.accounting_periods where legal_entity_id = '$E';
        delete from public.account_mappings where legal_entity_id = '$E';
        delete from public.ledger_accounts where legal_entity_id = '$E';
        delete from public.legal_entities where id = '$E';" >/dev/null 2>&1 || true
}
trap cleanup EXIT
cleanup
q -c "insert into public.legal_entities (id, name, legal_name_en) values ('$E', 'Lock test entity', 'Lock test entity');
      select public.ledger_period_for('$E', current_date);" >/dev/null
fail=0

# 1. A posting is in progress (holds FOR SHARE for 3 s); a close must not get its FOR UPDATE meanwhile.
(q -c "begin; select public.ledger_period_for('$E', current_date); select pg_sleep(3); commit;" >/dev/null) &
sleep 1
if q -c "begin; set local lock_timeout = '500ms'; select id from public.accounting_periods where legal_entity_id = '$E' for update; commit;" >/dev/null 2>&1; then
  echo "FAIL 1: closing took the period while a posting was in progress"; fail=1
else
  echo "ok 1: closing waits while a posting is in progress"
fi
wait

# 2. A close is in progress (holds FOR UPDATE for 3 s); a posting must wait for it, then see the new status.
(q -c "begin; select id from public.accounting_periods where legal_entity_id = '$E' for update;
       select pg_sleep(3); update public.accounting_periods set status = 'closed' where legal_entity_id = '$E'; commit;" >/dev/null) &
sleep 1
start=$(date +%s%N)
status=$(q -c "select (public.ledger_period_for('$E', current_date)).status")
waited=$(( ($(date +%s%N) - start) / 1000000 ))
wait
if [ "$status" = "closed" ] && [ "$waited" -ge 1000 ]; then
  echo "ok 2: a posting waited ${waited} ms for the close and then saw the period as closed"
else
  echo "FAIL 2: posting saw status '$status' after ${waited} ms"; fail=1
fi
exit $fail
