#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Applies ../supabase/migrations/*.sql to the running stack, in file-name
# order, skipping the ones already applied. Safe to run any number of times.
# Around the migrations it also sets up Realtime (its schema, private
# channels only, the access rules on realtime.messages) and copies
# SHARING_ENABLED from .env into the database.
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

# SHARING_ENABLED: checked now, written after the migrations (below).
# Missing or empty means true: in a self-hosted copy billing is off and
# everything is unlocked, sharing included (spec/collaboration.md §9).
sharing=$(env_get SHARING_ENABLED true)
[[ $sharing == true || $sharing == false ]] || die "SHARING_ENABLED in .env must be true or false, not '$sharing'."

if ! $status_only; then
  # Realtime's keys came with a later version of this kit than some .env
  # files. Without them the realtime container does not start.
  if [[ -z $(env_get SECRET_KEY_BASE) || -z $(env_get REALTIME_DB_ENC_KEY) ]]; then
    die "SECRET_KEY_BASE / REALTIME_DB_ENC_KEY are missing from .env (it predates Realtime in this kit). Run ./init.sh --upgrade, then docker compose up -d, then ./migrate.sh again."
  fi
  enc_key=$(env_get REALTIME_DB_ENC_KEY)
  (( ${#enc_key} == 16 )) || die "REALTIME_DB_ENC_KEY in .env must be exactly 16 characters (openssl rand -hex 8)."

  # Realtime keeps its own tables in the _realtime schema
  # (volumes/db/realtime.sql). The db image runs that file only when the
  # volume is first created, so a volume older than Realtime in this kit
  # never got it; until it exists, Realtime fails at start and Docker keeps
  # restarting it. Running the file again changes nothing.
  db_psql < "$SELFHOST_DIR/volumes/db/realtime.sql"

  # Start Realtime if it is not running, or recreate it if its settings or
  # image changed: README.md "Updating" runs this script before
  # `docker compose up -d`. Realtime alone (--no-deps), so Postgres is not
  # restarted under us.
  dc --progress quiet up -d --no-deps realtime || die "could not start the realtime container (docker compose logs realtime)."

  # Realtime creates realtime.messages (in its first start's migrations).
  # Our migrations put the boards' access rules on that table, so they wait
  # for it, and for Realtime to answer its health check.
  realtime_ready() {
    [[ $(dc ps --format '{{.Health}}' realtime 2>/dev/null) == healthy ]] &&
      [[ $(echo "select to_regclass('realtime.messages') is not null and to_regclass('_realtime.tenants') is not null" | db_psql -At) == t ]]
  }
  say "waiting for Realtime"
  for i in $(seq 1 90); do
    realtime_ready && break
    [[ $i == 90 ]] && die "Realtime is not healthy, or has not created realtime.messages. Is it running (docker compose up -d)? See docker compose logs realtime."
    sleep 2
  done

  # Private channels only: a client must join with private: true, so every
  # join goes through the access rules on realtime.messages (the setting
  # "Allow public access to channels" off, as on Supabase's hosted service).
  # In Realtime v2.177.1 this is the tenant's private_only column
  # (lib/realtime/api/tenant.ex; a public join is refused with PrivateOnly).
  # SEED_SELF_HOST deletes and re-creates the tenant at every start of the
  # container, with private_only false, so setting the column once is not
  # enough: a trigger keeps it true on every insert and update. The running
  # Realtime caches the tenant, so it is restarted when the value changed.
  changed=$(db_psql -At <<'SQL'
create or replace function _realtime.altu_private_only() returns trigger
language plpgsql as $$
begin
  new.private_only := true;
  return new;
end
$$;
create or replace trigger altu_private_only
  before insert or update on _realtime.tenants
  for each row execute function _realtime.altu_private_only();
with c as (update _realtime.tenants set private_only = true where not private_only returning 1)
select count(*) from c;
SQL
)
  if [[ $changed != 0 ]]; then
    say "Realtime: private channels only; restarting it to apply"
    dc restart realtime >/dev/null
  fi
fi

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

# The access rules on realtime.messages. The migration creates them when
# the table exists; this function (from the migrations) creates any that
# are missing, for a database where the migration ran before Realtime had
# made the table. As supabase_admin: the table belongs to Realtime's role.
if [[ $(echo "select to_regprocedure('public.ensure_realtime_board_policies()') is not null" | psql_postgres -At) == t ]]; then
  echo "select public.ensure_realtime_board_policies()" | db_psql -At >/dev/null
fi

# SHARING_ENABLED from .env (checked above) into the database, once the
# migration that adds the column has run. .env is the source: a change made
# in Studio is undone by the next ./migrate.sh.
if [[ $(echo "select exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'app_config' and column_name = 'sharing_enabled')" | psql_postgres -At) == t ]]; then
  echo "update public.app_config set sharing_enabled = $sharing where id and sharing_enabled is distinct from $sharing" | psql_postgres
  say "sharing: $sharing (SHARING_ENABLED in .env)"
fi

# Tell PostgREST about new tables and functions.
echo "notify pgrst, 'reload schema'" | psql_postgres
say "$count applied, $(grep -c . <<<"$applied" || true) were already in place."
