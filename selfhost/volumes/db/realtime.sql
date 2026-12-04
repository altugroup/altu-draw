-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- The schema Realtime keeps its own tables in (its tenant, its migrations).
-- From Supabase's self-host kit (docker/volumes/db/realtime.sql, Apache-2.0).
--
-- Runs once, when the database volume is first created. migrate.sh also
-- runs it on every call, for installs whose volume is older than Realtime
-- in this kit; it changes nothing the second time. POSTGRES_USER is the
-- db image's own setting (supabase_admin), the user Realtime connects as.
\set pguser `echo "$POSTGRES_USER"`

create schema if not exists _realtime;
alter schema _realtime owner to :pguser;
