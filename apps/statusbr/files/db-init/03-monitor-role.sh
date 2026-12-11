#!/bin/sh
# Cluster only (StatusBR's Compose setup has no Prometheus): the "monitor"
# role that postgres_exporter logs in with.
#
# Runs by itself when a new database is created. A database created before
# this file existed needs it run once by hand (safe to repeat):
#   kubectl -n statusbr exec db-0 -- sh /docker-entrypoint-initdb.d/03-monitor-role.sh
set -e

if [ -z "${MONITOR_PASSWORD:-}" ]; then
  # The key is optional in db.yaml, so a missing password never stops the
  # database: monitoring must not be able to take the app down.
  echo "MONITOR_PASSWORD is not set; skipping the monitor role." >&2
  exit 0
fi

psql -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$POSTGRES_DB" <<'SQL'
-- psql reads the password from the environment itself, so it never appears
-- on a command line, where ps could show it.
\getenv monitor_pw MONITOR_PASSWORD
SELECT 'CREATE ROLE monitor' WHERE NOT EXISTS
  (SELECT FROM pg_roles WHERE rolname = 'monitor')\gexec
ALTER ROLE monitor WITH LOGIN CONNECTION LIMIT 3 PASSWORD :'monitor_pw';

-- No GRANT at all: monitor cannot read a single check result. It only reads
-- Postgres's own statistics (rows inserted per table, table sizes), which
-- every role can see.
ALTER ROLE monitor SET default_transaction_read_only = on;
-- A monitoring query must never hold the database up (the OOM drill showed
-- what one bad query can do).
ALTER ROLE monitor SET statement_timeout = '5s';
SQL
