#!/bin/bash
# =============================================================================
# create-grafana-users.sh
#
# Creates (or updates) Grafana's two read-only database users on the Mini,
# step 10 of observability-plan.md. Run it on the Mini, by hand:
#
#   ~/scripts/observability/create-grafana-users.sh
#
# - The passwords live in grafana.env beside the log stack's compose file
#   (GRAFANA_MYSQL_PASSWORD, GRAFANA_PAPERLESS_PASSWORD). A missing one is
#   generated (32 hex characters) and appended; none is ever printed.
# - MySQL (mysql-mini): user grafana_ro@'%', SELECT on cl_prod only, at most
#   3 connections. No time limit: MySQL has none per user, and Grafana strips
#   the comments a /*+ MAX_EXECUTION_TIME */ hint would need (see mysql.yaml).
#   It asks for the password of a MySQL user that may create users (jesper).
# - Paperless's Postgres (paperless-db-1): role grafana_ro, SELECT on the
#   three tables the dashboards use and nothing else (since 2026-12-19; every
#   table before, the API token, sessions, password hashes and the mail
#   account's password included): documents_tag, documents_document_tags, and
#   documents_document without its column content (the documents' text).
#   Every other right is taken away, the one for future tables too. A new
#   dashboard that needs another table gets it added here. At most
#   3 connections, read-only transactions, statements stopped after 30 s.
#   It connects as paperless over the container's local socket, which needs
#   no password.
#
# Safe to run again: it sets the same rights and the current passwords.
# Passwords reach the databases over stdin, never on a command line.
# =============================================================================

set -euo pipefail

export PATH="/opt/homebrew/bin:/Applications/Docker.app/Contents/Resources/bin:$PATH"
ENV_FILE="/Volumes/Media/production/log-retention/grafana.env"

if [ ! -f "$ENV_FILE" ]; then
  echo "ERROR: $ENV_FILE not found" >&2
  exit 1
fi

read_or_create_password() {
  local name="$1"
  local value
  value="$(grep -E "^$name=" "$ENV_FILE" | cut -d= -f2- || true)"
  if [ -z "$value" ]; then
    value="$(openssl rand -hex 16)"
    if [ -n "$(tail -c 1 "$ENV_FILE")" ]; then
      echo >> "$ENV_FILE"
    fi
    echo "$name=$value" >> "$ENV_FILE"
    echo "Generated $name and added it to grafana.env" >&2
  fi
  if [[ ! "$value" =~ ^[A-Za-z0-9]{16,}$ ]]; then
    echo "ERROR: $name in grafana.env must be at least 16 letters or digits (no quotes or symbols)" >&2
    exit 1
  fi
  printf '%s' "$value"
}

MYSQL_RO_PASSWORD="$(read_or_create_password GRAFANA_MYSQL_PASSWORD)"
PAPERLESS_RO_PASSWORD="$(read_or_create_password GRAFANA_PAPERLESS_PASSWORD)"

echo "== Paperless Postgres"
docker exec -i paperless-db-1 psql -U paperless -d paperless -v ON_ERROR_STOP=1 -q <<SQL
DO \$\$
BEGIN
  IF NOT EXISTS (SELECT FROM pg_roles WHERE rolname = 'grafana_ro') THEN
    CREATE ROLE grafana_ro LOGIN;
  END IF;
END
\$\$;
ALTER ROLE grafana_ro WITH LOGIN PASSWORD '$PAPERLESS_RO_PASSWORD' CONNECTION LIMIT 3;
ALTER ROLE grafana_ro SET statement_timeout = '30s';
ALTER ROLE grafana_ro SET default_transaction_read_only = on;
GRANT CONNECT ON DATABASE paperless TO grafana_ro;
GRANT USAGE ON SCHEMA public TO grafana_ro;
-- Nothing but what the dashboards read (Activity: documents, the inbox, documents added).
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM grafana_ro;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM grafana_ro;
ALTER DEFAULT PRIVILEGES FOR ROLE paperless IN SCHEMA public REVOKE ALL ON TABLES FROM grafana_ro;
REVOKE SELECT (content) ON documents_document FROM grafana_ro;
GRANT SELECT ON documents_tag, documents_document_tags TO grafana_ro;
-- documents_document column by column, every column but content: a Paperless upgrade that adds a column needs
-- this script run again before a dashboard can use it.
DO \$\$
DECLARE
  cols text;
BEGIN
  SELECT string_agg(quote_ident(column_name), ', ' ORDER BY ordinal_position) INTO cols
    FROM information_schema.columns
   WHERE table_schema = 'public' AND table_name = 'documents_document' AND column_name <> 'content';
  EXECUTE format('GRANT SELECT (%s) ON documents_document TO grafana_ro', cols);
END
\$\$;
SQL
docker exec paperless-db-1 psql -U paperless -d paperless -Atc \
  "SELECT 'grafana_ro: connection limit ' || rolconnlimit || ', settings ' || array_to_string(rolconfig, ' ')
     FROM pg_roles WHERE rolname = 'grafana_ro';
   SELECT 'whole tables readable: ' || coalesce(string_agg(table_name, ', '), 'none') FROM information_schema.role_table_grants
     WHERE grantee = 'grafana_ro' AND privilege_type = 'SELECT';
   SELECT 'columns readable in ' || table_name || ': ' || count(*) || CASE WHEN bool_or(column_name = 'content') THEN ', content INCLUDED' ELSE ', not content' END
     FROM information_schema.column_privileges
     WHERE grantee = 'grafana_ro' AND privilege_type = 'SELECT' AND table_name = 'documents_document' GROUP BY table_name;
   SELECT 'rights for future tables: ' || count(*) FROM pg_default_acl a JOIN pg_namespace n ON n.oid = a.defaclnamespace
     WHERE n.nspname = 'public' AND array_to_string(a.defaclacl, ',') LIKE '%grafana_ro%';"

echo "== MySQL"
read -r -s -p "MySQL password for jesper: " MYSQL_ADMIN_PASSWORD
echo
# MYSQL_PWD is handed to docker by name only (-e MYSQL_PWD), so it is not on a command line.
MYSQL_PWD="$MYSQL_ADMIN_PASSWORD" docker exec -i -e MYSQL_PWD mysql-mini mysql -u jesper --table <<SQL
CREATE USER IF NOT EXISTS 'grafana_ro'@'%' IDENTIFIED BY '$MYSQL_RO_PASSWORD';
ALTER USER 'grafana_ro'@'%' IDENTIFIED BY '$MYSQL_RO_PASSWORD' WITH MAX_USER_CONNECTIONS 3;
GRANT SELECT ON cl_prod.* TO 'grafana_ro'@'%';
SHOW GRANTS FOR 'grafana_ro'@'%';
SELECT user, host, max_user_connections FROM mysql.user WHERE user = 'grafana_ro';
SQL

echo "Done. The new rights apply to Grafana's next query: no restart needed (only a new data source needs one)."
