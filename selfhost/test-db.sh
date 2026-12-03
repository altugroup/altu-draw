#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Runs the repository's access-rule tests (../supabase/tests/*.test.sql,
# pgTAP) against this install's database. Each test file runs in a
# transaction that is rolled back; nothing is left behind.
#
#   ./test-db.sh
#
# TESTS_DIR overrides the folder.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env
wait_for_db

tests=${TESTS_DIR:-$SELFHOST_DIR/../supabase/tests}
[[ -d $tests ]] || die "tests folder not found: $tests"
tests=$(cd "$tests" && pwd)
network="$(project_name)_default"

docker run --rm --network "$network" \
  -e PGPASSWORD="$(env_get POSTGRES_PASSWORD)" \
  -v "$tests:/tests:ro" \
  supabase/pg_prove:3.36 \
  pg_prove -h db -p 5432 -U postgres -d postgres --ext .sql -r /tests
