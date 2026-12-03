#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# The daily clean-up. Removes for good:
#   - canvases and folders that have been in "Recently deleted" for 30 days,
#     with their image files that nothing else uses;
#   - image files in Storage that no canvas and no sticker refers to;
#   - Auth's audit entries older than 30 days and deletion-log rows older
#     than 35 days.
#
#   ./purge.sh
#
# It asks the web app to do it: /api/maintenance/purge, called from inside
# the `web` container with CRON_SECRET (which never leaves the container).
# Nothing is needed on the host but Docker. Prints the counts as one line of
# JSON. Exit code 1 when something failed; what failed is tried again on the
# next run. Scheduled by ./schedule.sh install.

set -euo pipefail
source "$(dirname "${BASH_SOURCE[0]}")/lib.sh"
require_env

[[ -n $(env_get CRON_SECRET) ]] || die "CRON_SECRET is empty in .env. Put the output of 'openssl rand -hex 32' there, then: docker compose up -d web"
[[ -n $(dc ps -q --status running web 2>/dev/null) ]] || die "the web app is not running (docker compose up -d)."

# The route does a bounded amount of work per call and says when there is
# more, so it is called again (at most ten times).
dc exec -T web node - <<'JS'
(async () => {
  const secret = process.env.CRON_SECRET;
  const url = `http://127.0.0.1:${process.env.PORT || 3000}/api/maintenance/purge`;
  const total = { canvases: 0, folders: 0, files: 0, orphans: 0, errors: 0, more: false };
  const stop = (message) => { console.error(`purge: ${message}`); process.exit(1); };
  if (!secret) stop("the web container has no CRON_SECRET. Set it in .env, then: docker compose up -d web");
  for (let round = 0; round < 10; round += 1) {
    const response = await fetch(url, { method: "POST", headers: { authorization: `Bearer ${secret}` } }).catch((error) => stop(`the web app did not answer (${error.cause?.code ?? error.message}).`));
    if (response.status !== 200) stop(`the web app answered HTTP ${response.status}.`);
    const result = await response.json();
    for (const key of ["canvases", "folders", "files", "orphans", "errors"]) total[key] += Number(result[key] ?? 0);
    total.more = result.more === true;
    if (!total.more || total.errors > 0) break;
  }
  console.log(JSON.stringify(total));
  if (total.errors > 0) stop(`${total.errors} item(s) failed and were left for the next run; the reasons are in 'docker compose logs web'.`);
})();
JS
