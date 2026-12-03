#!/usr/bin/env bash
# SPDX-License-Identifier: AGPL-3.0-or-later
#
# Writes .env from .env.example with fresh random secrets: the database
# password, the JWT secret and the two API keys signed with it, the Studio
# password, the backup passphrase and the secret of the daily clean-up.
#
#   ./init.sh [--public-url URL] [--site-address ADDR] [--tls-internal] [--mailpit] [--set KEY=VALUE]...
#
#   --public-url URL     address people will open, e.g. https://draw.example.com
#   --site-address ADDR  what Caddy answers on (default :80, or the host of
#                        an https:// --public-url)
#   --tls-internal       HTTPS without a public domain (a LAN address or
#                        name): certificates from Caddy's own authority,
#                        which each device must be told to trust
#   --mailpit            development only: catch emails in Mailpit instead of
#                        sending them
#   --set KEY=VALUE      set any other line of .env (may be repeated)
#
# Refuses to overwrite an existing .env: new secrets would lock you out of
# an existing database and of its backups.

set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")"

public_url=""
site_address=""
mailpit=false
tls_internal=false
sets=()
while [[ $# -gt 0 ]]; do
  case $1 in
    --public-url) public_url=${2:?}; shift 2 ;;
    --site-address) site_address=${2:?}; shift 2 ;;
    --tls-internal) tls_internal=true; shift ;;
    --mailpit) mailpit=true; shift ;;
    --set) [[ ${2-} == *=* ]] || { echo "--set needs KEY=VALUE" >&2; exit 1; }; sets+=("$2"); shift 2 ;;
    -h|--help) sed -n '3,21p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
    *) echo "unknown option: $1" >&2; exit 1 ;;
  esac
done

[[ -e .env ]] && { echo "error: .env already exists; not touching it." >&2; exit 1; }
command -v openssl >/dev/null || { echo "error: openssl is required." >&2; exit 1; }

b64url() { openssl enc -base64 -A | tr '+/' '-_' | tr -d '='; }
rand_hex() { openssl rand -hex "$1"; }

jwt() { # jwt ROLE — HS256 token for a Supabase API role
  local header payload unsigned signature
  header=$(printf '%s' '{"alg":"HS256","typ":"JWT"}' | b64url)
  payload=$(printf '{"role":"%s","iss":"supabase","iat":%s,"exp":%s}' "$1" "$iat" "$exp" | b64url)
  unsigned="$header.$payload"
  signature=$(printf '%s' "$unsigned" | openssl dgst -binary -sha256 -hmac "$jwt_secret" | b64url)
  printf '%s.%s' "$unsigned" "$signature"
}

jwt_secret=$(rand_hex 32)
iat=$(date +%s)
exp=$((iat + 10 * 365 * 24 * 3600)) # ten years
anon_key=$(jwt anon)
service_role_key=$(jwt service_role)

set_var() { # set_var KEY VALUE — replace the KEY= line in .env
  local key=$1 value=$2 tmp
  tmp=$(mktemp)
  awk -v k="$key" -v v="$value" 'BEGIN { FS = OFS = "=" }
    $1 == k { print k "=" v; done = 1; next } { print }
    END { if (!done) print k "=" v }' .env > "$tmp"
  cat "$tmp" > .env
  rm -f "$tmp"
}

( umask 077; cp .env.example .env )
chmod 600 .env

set_var POSTGRES_PASSWORD "$(rand_hex 24)"
set_var JWT_SECRET "$jwt_secret"
set_var ANON_KEY "$anon_key"
set_var SERVICE_ROLE_KEY "$service_role_key"
set_var DASHBOARD_PASSWORD "$(rand_hex 16)"
set_var PG_META_CRYPTO_KEY "$(rand_hex 24)"
set_var BACKUP_PASSPHRASE "$(rand_hex 32)"
set_var CRON_SECRET "$(rand_hex 32)"

if [[ -n $public_url ]]; then
  public_url=${public_url%/}
  set_var PUBLIC_URL "$public_url"
  if [[ -z $site_address && $public_url == https://* ]]; then
    site_address=${public_url#https://}
  fi
fi
if $tls_internal; then
  [[ $public_url == https://* ]] || { rm -f .env; echo "error: --tls-internal needs --public-url https://…" >&2; exit 1; }
  host=${public_url#https://}; host=${host%%/*}; host=${host%%:*}
  # Caddy listens on 443 in its container whatever port is published.
  [[ $site_address == "${public_url#https://}" ]] && site_address="https://$host"
  set_var CADDY_TLS "tls internal"
  # A bare IPv4 address: clients send no server name for it, so Caddy must
  # be told which certificate to answer with.
  [[ $host =~ ^[0-9]+(\.[0-9]+){3}$ ]] && set_var CADDY_GLOBAL "default_sni $host"
fi
[[ -n $site_address ]] && set_var SITE_ADDRESS "$site_address"

if $mailpit; then
  set_var COMPOSE_FILE "docker-compose.yml:docker-compose.mailpit.yml"
  set_var SMTP_HOST mailpit
  set_var SMTP_PORT 1025
  set_var SMTP_ADMIN_EMAIL no-reply@altu-draw.invalid
fi

for kv in ${sets[@]+"${sets[@]}"}; do set_var "${kv%%=*}" "${kv#*=}"; done

cat >&2 <<MSG
Wrote $(pwd)/.env (readable by you only).

Next:
  1. Edit .env: the address section and SMTP.
  2. docker compose up -d      (the first time also builds the web app)
  3. ./migrate.sh
  4. ./schedule.sh install     (as root: backup, clean-up of the Trash, log pruning)

Keep a copy of .env off this server. Without BACKUP_PASSPHRASE the backups
cannot be read.
MSG
