#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Applies ../supabase/migrations/*.sql to the running stack, in file-name
# order, skipping the ones already applied. Safe to run any number of times.
#
#   ./migrate.sh              apply what is new
#   ./migrate.sh --status     list applied / pending, change nothing
#
# Applied versions are recorded in supabase_migrations.schema_migrations, the
# table the Supabase CLI uses, so `supabase migration list` and
# `supabase db push --db-url …` see the same history. Each migration runs in
# one transaction together with its record: it applies fully or not at all.
#
# MIGRATIONS_DIR overrides the folder.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env

status_only=false
[[ ${1-} == --status ]] && status_only=true

dir=${MIGRATIONS_DIR:-$SELFHOST_DIR/../supabase/migrations}
[[ -d $dir ]] || die "migrations folder not found: $dir"

# Migrations run as `postgres`, as the Supabase CLI runs them, so tables get
# the same owner on every kind of install.
psql_postgres() {
  dc exec -T db psql -U postgres -h localhost -d postgres -v ON_ERROR_STOP=1 -X -q "$@"
}

wait_for_db

# The files bucket migration needs Storage's own tables, which the storage
# service creates when it first starts.
for i in $(seq 1 60); do
  [[ $(echo "select to_regclass('storage.buckets') is not null and to_regclass('auth.users') is not null" | psql_postgres -At) == t ]] && break
  [[ $i == 60 ]] && die "auth.users / storage.buckets do not exist yet. Is the stack up (docker compose up -d)?"
  sleep 2
done

psql_postgres <<'SQL'
set client_min_messages = warning;
create schema if not exists supabase_migrations;
create table if not exists supabase_migrations.schema_migrations (version text not null primary key);
alter table supabase_migrations.schema_migrations add column if not exists statements text[];
alter table supabase_migrations.schema_migrations add column if not exists name text;
SQL

applied=$(echo "select version from supabase_migrations.schema_migrations order by 1" | psql_postgres -At)

md5_of() { if command -v md5sum >/dev/null; then md5sum | cut -d' ' -f1; else md5 -q; fi; }

shopt -s nullglob
changed=0
count=0
pending=0
for file in "$dir"/*.sql; do
  base=$(basename "$file" .sql)
  version=${base%%_*}
  name=${base#*_}
  [[ $version =~ ^[0-9]+$ ]] || die "migration file name must start with a numeric version: $base.sql"
  [[ $name =~ ^[A-Za-z0-9_.-]+$ ]] || die "unexpected characters in migration name: $base.sql"

  if grep -qx "$version" <<<"$applied"; then
    # An applied migration is never run again. If its file was edited
    # afterwards, the database no longer matches the repository: say so.
    # (Only checked for migrations this script applied; the Supabase CLI
    # records them statement by statement.)
    stored=$(echo "select case when array_length(statements, 1) = 1 then md5(statements[1]) else '' end from supabase_migrations.schema_migrations where version = '$version'" | psql_postgres -At)
    now=$({ echo; cat "$file"; } | md5_of)
    note=""
    if [[ -n $stored && $stored != "$now" ]]; then
      note="  (file changed since it was applied)"
      changed=$((changed + 1))
      say "warning: $base.sql was edited after it was applied here; the edit is NOT in this database. Put changes in a new migration file."
    fi
    $status_only && echo "applied  $base$note"
    continue
  fi
  pending=$((pending + 1))
  if $status_only; then echo "pending  $base"; continue; fi

  # A dollar-quote tag that cannot occur in the file.
  tag="altu_migration_$(openssl rand -hex 8)"
  say "applying $base"
  {
    echo "begin;"
    cat "$file"
    echo
    echo "insert into supabase_migrations.schema_migrations (version, name, statements)"
    echo "values ('$version', '$name', array[\$$tag\$"
    cat "$file"
    echo "\$$tag\$]);"
    echo "commit;"
  } | psql_postgres || die "migration $base failed; nothing of it was applied."
  count=$((count + 1))
done

if $status_only; then
  say "$pending pending."
  exit 0
fi

# Tell PostgREST about new tables and functions.
echo "notify pgrst, 'reload schema'" | psql_postgres
say "$count applied, $(grep -c . <<<"$applied" || true) were already in place."
