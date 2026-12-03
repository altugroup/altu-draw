-- SPDX-License-Identifier: AGPL-3.0-or-later
--
-- Runs once, when the database volume is first created.
\set jwt_exp `echo "$JWT_EXP"`

ALTER DATABASE postgres SET "app.settings.jwt_exp" TO :'jwt_exp';
