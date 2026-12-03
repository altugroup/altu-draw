-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Runs once, when the database volume is first created. Gives the service
-- accounts the password from .env (POSTGRES_PASSWORD); the image creates
-- them without one.
\set pgpass `echo "$POSTGRES_PASSWORD"`

ALTER USER authenticator WITH PASSWORD :'pgpass';
ALTER USER supabase_auth_admin WITH PASSWORD :'pgpass';
ALTER USER supabase_storage_admin WITH PASSWORD :'pgpass';
