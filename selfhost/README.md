# Self-hosting Altu Draw

Run your own Altu Draw: the web app, accounts, boards and image files on a
machine you control. This folder is the whole kit — a Docker Compose file, a
few scripts and this guide. The iPad app can be built against your server
too ([below](#build-the-ipad-app-for-your-server)).

> **You are responsible for the data on your server.** If you let other
> people use your copy, you — not Altu — decide how their data is handled.
> In the EU that most likely makes you the data controller under the GDPR.
> Altu has no access to your server and is not your processor. Read
> [Open Source and Self-Hosting](../docs/legal/public/open-source-notice.en.md)
> before you invite anyone.

## What runs

The web app, and Supabase's self-host stack cut down to what Altu Draw
uses, behind Caddy.

| Container | Image | Job |
|---|---|---|
| `caddy` | `caddy:2.10.2-alpine` | The only published ports (80, 443). TLS certificates, access log. Sends `/auth/v1`, `/rest/v1` and `/storage/v1` to `kong`, everything else to `web` |
| `web` | built here from `web/Dockerfile` | The web app (Next.js), [more below](#the-web-app) |
| `kong` | `kong/kong:3.9.5` | API gateway: checks the API key, routes to the three services below |
| `auth` | `supabase/gotrue:v2.199.0` | Accounts; sign-in with a 6-digit code sent by email |
| `rest` | `postgrest/postgrest:v14.18` | The database over HTTP, under the access rules in the migrations |
| `storage` | `supabase/storage-api:v1.98.7` | Image files, on local disk |
| `db` | `supabase/postgres:17.6.1.136` | Postgres 17. Not published; Docker network only |
| `studio` + `meta` | `supabase/studio:2026.11.30-sha-2135b29`, `supabase/postgres-meta:v0.100.1` | Admin dashboard, on `127.0.0.1` only, behind a password |

Left out because nothing uses them: Realtime, Edge Functions, analytics
(Logflare), Vector, the Supavisor connection pooler and imgproxy (the apps
resize images before upload).

It idles at about 1 GB of memory. Building the web app (once, and after
each update) needs about 1 GB more for a few minutes (4 minutes on 2 cores).

## Requirements

- A Linux server (or VM / LXC container) with **2 CPU cores, 3 GB RAM and
  20 GB disk** to start with. Disk grows with your users' images.
- **Docker Engine 24+** with the Compose and Buildx plugins
  (`docker compose version`, `docker buildx version`; on Debian the
  packages `docker-compose` and `docker-buildx`). Buildx builds the web app.
- `bash`, `openssl`, `gnupg`, and `systemd` for the scheduled jobs. On
  Debian/Ubuntu: `apt install openssl gnupg`.
- For a public server: a domain name pointing at it, and ports 80 and 443
  reachable from the internet.
- An SMTP account for the sign-in emails.

## Start

```sh
git clone <this repository> altu-draw && cd altu-draw/selfhost

./init.sh --public-url https://draw.example.com   # writes .env with fresh secrets
nano .env                                         # SMTP (see below)
docker compose up -d                              # the first time also builds the web app (a few minutes)
./migrate.sh                                      # tables, access rules, the `files` bucket
./schedule.sh install                             # nightly backup, daily clean-up, log pruning (as root)
```

Then open `https://draw.example.com` in a browser. Type your email address,
then the 6-digit code that arrives by email: the first sign-in creates your
account. Make a canvas and draw; it is saved on your server and opens on
every device you sign in on.

Check it from the server:

```sh
docker compose ps                                                                   # every service "healthy" (caddy: "Up")
curl -s -o /dev/null -w '%{http_code}\n' https://draw.example.com/app              # 200 = the web app
curl -s -o /dev/null -w '%{http_code}\n' https://draw.example.com/auth/v1/health   # 401 = the API is up (no API key sent)
./test-db.sh                                                                        # the access-rule tests
```

To try it on your own network first, without a domain or SMTP:

```sh
./init.sh --public-url https://192.168.1.50 --tls-internal --mailpit   # your server's LAN address
```

`--tls-internal` gives HTTPS from Caddy's own certificate authority, which
each device must be told to trust ([Address and HTTPS](#address-and-https)).
`--mailpit` catches every email in a local mailbox instead of sending it
([Mailpit](#email-for-sign-in-codes-smtp), development only).

## `.env`

`init.sh` writes `.env` from `.env.example` and fills in the secrets with
random values: the database password, the JWT secret, the two API keys
signed with it, the Studio password, the backup passphrase and the secret
of the daily clean-up (`CRON_SECRET`). It never
uses Supabase's public demo keys, and it refuses to overwrite an existing
`.env`. Every setting is explained in `.env.example`.

- `.env` holds every secret of your install. It is readable by its owner
  only and is not committed. **Keep a copy off the server**: without
  `BACKUP_PASSPHRASE` your backups cannot be read.
- `ANON_KEY` is public: it goes into the apps. `SERVICE_ROLE_KEY` bypasses
  every access rule: it stays on the server.
- After changing `.env`: `docker compose up -d` (recreates what changed).
  The web app picks up a new `PUBLIC_URL` or `ANON_KEY` when its container
  starts; it is not rebuilt.
- The API keys are valid for ten years. To replace them, generate a new
  `JWT_SECRET` and keys, run `docker compose up -d`, and rebuild the iPad
  app with the new `ANON_KEY`; everyone is signed out.

### Address and HTTPS

`PUBLIC_URL` is the address people open; the web app and the API share it.
`SITE_ADDRESS` is what Caddy answers on.

**A public server with a domain.** `SITE_ADDRESS=draw.example.com`,
`PUBLIC_URL=https://draw.example.com` (what `./init.sh --public-url
https://draw.example.com` writes). Caddy gets a Let's Encrypt certificate by
itself and renews it. The domain must point at the server, and ports 80 and
443 must be reachable from the internet.

**A LAN address or name, no public domain.** `./init.sh --public-url
https://192.168.1.50 --tls-internal` writes:

```
SITE_ADDRESS=https://192.168.1.50
CADDY_TLS=tls internal
CADDY_GLOBAL=default_sni 192.168.1.50     # only for a bare IP address
PUBLIC_URL=https://192.168.1.50
```

The certificate then comes from an authority Caddy creates on your server.
No browser or iPad knows it, so each device shows a warning until you
install its root certificate there. The server offers it at
`https://192.168.1.50/root.crt` (only the certificate, never the key).

- **iPad / iPhone:** open that address in Safari. At the warning choose
  *Show Details* → *visit this website*, then *Allow* the download.
  Settings → *Profile Downloaded* → *Install*. Then Settings → General →
  About → *Certificate Trust Settings* → switch on *Caddy Local Authority*.
- **Mac:** download it, open it (Keychain Access), then set the certificate
  *Caddy Local Authority* to *Always Trust*.
- **Windows:** download it, open it → *Install Certificate* → *Trusted Root
  Certification Authorities*.
- **Firefox** keeps its own list: Settings → Certificates → *Import*.

Whoever installs it trusts your server to vouch for any website, so install
it only on devices of people who trust whoever runs the server. The root
certificate lives in the `caddy-data` volume and is valid for ten years;
`docker compose down -v` deletes it, and every device then needs the new
one.

**Plain HTTP** (`SITE_ADDRESS=:80`, `PUBLIC_URL=http://192.168.1.50`) is for
checking that the server runs, not for use:

- Sign-in codes, session tokens and every board cross the network
  unencrypted; anyone on it can read them and act as the user.
- The iPad app does not connect: iOS refuses plain HTTP.
- Browsers withhold some features from a page that was not loaded over
  HTTPS (or from `localhost`): among them the clipboard, coordination
  between two tabs of the same browser, and `crypto.subtle`, which the app
  uses to name image files by their SHA-256. The web app has a slower
  fallback for the hashing, and in our check with Chrome signing in,
  drawing and adding an image worked over plain HTTP; nothing beyond that
  is tested or supported.

## Email for sign-in codes (SMTP)

People sign in by typing a 6-digit code sent to their email address, so the
server must be able to send email. Any SMTP service works. Set in `.env`:

| Variable | Meaning |
|---|---|
| `SMTP_HOST`, `SMTP_PORT` | Your provider's server, usually port 587 |
| `SMTP_USER`, `SMTP_PASS` | Its credentials (single-quote a password containing `$`) |
| `SMTP_ADMIN_EMAIL` | The From address; one your provider lets you send from |
| `SMTP_SENDER_NAME` | The From name |
| `MAIL_SUBJECT`, `MAIL_SUBJECT_CONFIRM` | Subject lines: the sign-in email; the email that confirms a new address or that it is you. `{{ .Token }}` is the code |
| `OTP_EXPIRY`, `OTP_MIN_INTERVAL`, `RATE_LIMIT_EMAIL_SENT` | How long a code lasts (900 s), the pause between two codes for one address, emails per hour for the whole server |
| `DISABLE_SIGNUP` | `true` = only existing accounts can sign in |

Then `docker compose up -d auth`.

Three emails are sent, all with a 6-digit code that works once, for 15
minutes. Their text is in `../supabase/templates/`, the same files Altu's
own service uses:

| File | Sent when someone |
|---|---|
| `code.html` | signs in, and before they delete their account |
| `change-email.html` | changes their address (to the new address only) |
| `reauthentication.html` | is asked by an app to confirm it is them |

Restart `auth` after editing one (`docker compose restart auth`), and keep
"15 minutes" in step with `OTP_EXPIRY`. The sign-in settings in
`docker-compose.yml` mirror `../supabase/config.toml`, which the apps are
developed against: an address counts only after its code was entered, and a
change of address needs one code, from the new address.

Your SMTP provider sees every recipient address and code: it handles
personal data for you.

**Mailpit (development only).** `docker-compose.mailpit.yml` adds a mail
catcher: nothing is delivered, every message appears at
`http://127.0.0.1:8025` on the server (`ssh -L 8025:127.0.0.1:8025 you@server`).
Only someone with a shell on the server can read a code there, so nobody
else can sign in until real SMTP is set.
`./init.sh --mailpit` sets it up; to switch to real SMTP later, set
`COMPOSE_FILE=docker-compose.yml` and the SMTP variables, then
`docker compose up -d --remove-orphans`.

Leave `ENABLE_EMAIL_AUTOCONFIRM=false`. With `true`, anyone can create an
account for an address they do not own.

## Migrations

```sh
./migrate.sh            # apply what is new in ../supabase/migrations
./migrate.sh --status   # applied / pending
```

Runs the `.sql` files in name order, each in one transaction, and records
them in `supabase_migrations.schema_migrations` — the table the Supabase CLI
uses, so the CLI sees the same history. Running it again does nothing. It
warns when a file was edited after it was applied (the edit is not in your
database).

## Studio (admin dashboard)

Studio can read and change everything, so it is never published. It listens
on `127.0.0.1:8300` of the server, behind `DASHBOARD_USERNAME` /
`DASHBOARD_PASSWORD` from `.env`:

```sh
ssh -L 8300:127.0.0.1:8300 you@server     # then open http://localhost:8300
```

Postgres has no published port at all. For a SQL prompt:
`docker compose exec db psql -U postgres`.

## Backups

```sh
./backup.sh               # one backup now
./schedule.sh install     # every night at 02:30 (systemd timer), with the other jobs
./schedule.sh status
```

Each run writes `BACKUP_DIR/<UTC time>/`:

| File | Contents |
|---|---|
| `db.dump.gpg` | `pg_dump` of the schemas `public`, `auth`, `storage` and `supabase_migrations` |
| `storage.tar.gz.gpg` | The storage volume: every uploaded image |
| `MANIFEST` | Versions, row counts, SHA-256 of both files |

- **Encrypted** with gpg (AES-256) using `BACKUP_PASSPHRASE`.
- **Read back** after writing; a backup that does not decrypt and list fails
  the run.
- **Kept `BACKUP_RETENTION_DAYS` (30) days**, then deleted. **35 is the
  most `backup.sh` accepts**: the server remembers an erased account for 35
  days, and no backup may be older than that record
  ([below](#erased-accounts-stay-erased)).
- **Somewhere else.** By default backups land next to the stack
  (`./backups`), which does not survive losing the disk. Point `BACKUP_DIR`
  at another disk or a network share, or set `BACKUP_SYNC_COMMAND` to copy
  them after each run, for example
  `rclone sync "$BACKUP_DIR" remote:altu-draw` or
  `rsync -a --delete "$BACKUP_DIR/" backup@host:/srv/altu-draw/`. Use
  `--delete`/`sync` so the limit holds on the copy too: a copy that keeps
  backups longer than 35 days can bring back an account its owner erased.
  Whoever hosts the copy stores (encrypted) personal data for you.

### Restore

```sh
./restore.sh latest                 # or a backup's name, or a path
```

Replaces everything on the server with the backup: it checks that both files
read back, stops the services, replaces the four schemas in one transaction
and the files, starts the stack, applies newer migrations and
[re-applies account erasures](#erased-accounts-stay-erased). It works on a
running install and on an empty one.

**On a new server** you need three things: this folder, your saved `.env`,
and a backup directory. Put `.env` in place, put the backup under
`BACKUP_DIR`, and run `./restore.sh latest`. Test this once before you
depend on it.

### Erased accounts stay erased

A backup still contains accounts that were deleted after it was taken.
Restoring it must not bring them back.

- When someone deletes their account (Settings → Account → Delete account),
  the web app writes one row to `public.account_deletions`: the user id and
  the time, no email address. The daily clean-up removes the row after 35
  days.
- `backup.sh --deletion-log` (every 15 minutes) copies those rows to
  `BACKUP_DIR/deletion-log.csv`, **outside** the database backups: a
  restored database has the table as it was when the backup was taken, the
  file is current. An id stays in the file for the backup retention plus a
  week.
- `restore.sh` ends by running `reapply-erasures.sh`, which deletes every
  listed account that the backup brought back: its files, the account with
  its boards and library, and the sign-in audit entries about it.

How the three periods fit:

| What | Kept for |
|---|---|
| A backup | `BACKUP_RETENTION_DAYS`: 30 days, at most 35 |
| A row in `public.account_deletions` | 35 days |
| An id in `deletion-log.csv` | `BACKUP_RETENTION_DAYS` + 7: 37 days, at most 42 |

So every backup that still exists is younger than the record of any account
erased since it was taken. Copy `deletion-log.csv` off the server together
with the backups: a restore on a new server needs it.

## Daily clean-up

```sh
./purge.sh                # now; prints what it removed
./schedule.sh install     # every day at 03:00
```

Something deleted in the app goes to *Recently deleted* and can be restored
for 30 days. `purge.sh` is what removes it for good after that, also for
someone who never opens the app again:

- canvases and folders that have been in *Recently deleted* for 30 days,
  with their image files that no other canvas or sticker uses;
- image files that nothing refers to (an upload that was never recorded);
- sign-in audit entries after 30 days, deletion-log rows after 35.

It calls the web app's `/api/maintenance/purge` from inside the `web`
container, with `CRON_SECRET` from `.env`; nothing but Docker is needed on
the host, and the address answers 401 to anyone without the secret. It
prints the counts, for example
`{"canvases":2,"folders":1,"files":5,"orphans":0,"errors":0,"more":false}`,
and ends with an error when something failed (that is tried again the next
day; the reasons are in `docker compose logs web`).

An install made before `CRON_SECRET` existed: add
`CRON_SECRET=<output of openssl rand -hex 32>` to `.env`, then
`docker compose up -d web` and `./schedule.sh install`.

## Logs

IP addresses appear in the access log (Caddy), the Postgres and Auth logs,
and Auth's audit table.

- Every container's log is capped at 3 × 10 MB (`docker-compose.yml`).
- `prune-logs.sh` (daily at 03:30) deletes container log lines and
  `auth.audit_log_entries` rows older than `LOG_RETENTION_DAYS` (30). It
  must run as root on the Docker host.

```sh
docker compose logs -f caddy          # access log
docker compose logs --since 1h auth
journalctl -u altu-draw-backup        # the scheduled jobs: -backup, -purge, -prune-logs, -deletion-log
```

## The web app

`web` is built from `web/Dockerfile` (the build context is the repository
root): Node 24 on Alpine, the Next.js standalone server, run as a non-root
user. `docker compose up -d` builds it when there is no image yet;
`docker compose build web` rebuilds it.

- **One image for any address.** Next.js compiles the Supabase address and
  anon key into the JavaScript. The image is built with placeholders, and
  the container writes `PUBLIC_URL` and `ANON_KEY` over them each time it
  starts. So a built or downloaded image works for every install, and a
  changed `.env` needs `docker compose up -d`, not a rebuild. Caddy tells
  browsers to revalidate the app's scripts for this reason (a cheap
  "not modified" answer); if you put another proxy in front of the `web`
  container directly, make it send `Cache-Control: no-cache` for
  `/_next/static/*` as well, or browsers keep an old anon key after you
  replace it.
- **A published image instead of building:** set `WEB_IMAGE` in `.env` to
  its name, then `docker compose pull web && docker compose up -d`.
- **Deleting an account** works from Settings in the app: the web server
  asks for a fresh emailed code, then removes the account's files, the
  account with every row it owns, and records the erasure
  ([Erased accounts stay erased](#erased-accounts-stay-erased)).
- **No Altu pages, no paid plan.** `/` goes straight to the app at `/app`.
  Altu's landing page, terms and privacy policy are not shown (they are
  Altu's, not yours); `/open-source` is. The billing settings are absent, so
  the billing addresses answer 404 and every feature is unlocked.
- **Your own terms and privacy notice** are yours to publish if other
  people use your server; the app does not provide them.
- **A modified copy.** The AGPL asks you to offer your users the source of
  what you run. Set `WEB_SOURCE_URL` in `.env` to where yours is and run
  `docker compose build web`; the app's "Source code" link then points
  there.
- **Using the image on its own:**
  `docker run -p 3000:3000 -e NEXT_PUBLIC_SUPABASE_URL=https://draw.example.com -e NEXT_PUBLIC_SUPABASE_ANON_KEY=… altu-draw-web:local`.
  It stops at once with a message when either is missing.

## Updating

```sh
cd altu-draw && git pull
cd selfhost
./backup.sh
docker compose pull --ignore-buildable     # the pinned Supabase and Caddy images
docker compose build web                   # the web app, from the new source
./migrate.sh                               # new database migrations
docker compose up -d                       # restart what changed
./schedule.sh install                      # as root: adds a job a release brought
```

With a published web image (`WEB_IMAGE`), `docker compose pull` replaces the
second and third line. `./migrate.sh --status` shows what a release adds
before you apply it. The web app and the migrations of one release belong
together: run all the steps, in this order.

Image versions are pinned in `docker-compose.yml` and follow one release of
Supabase's own self-host kit (the date is at the top of the file). Change
them together, from one upstream release, never to `latest`. A new major
Postgres version needs a dump and restore, not just a new tag.

## Build the iPad app for your server

The App Store build talks to Altu's server only. For your own server, build
from source (a Mac with Xcode; see [docs/DEVELOPMENT.md](../docs/DEVELOPMENT.md)):

```sh
cd ios
cp Config.example.xcconfig Config.local.xcconfig
```

In `Config.local.xcconfig` (not committed) set:

```
SUPABASE_URL = https:/$()/draw.example.com      // PUBLIC_URL; "//" is written "/$()/"
SUPABASE_ANON_KEY = <ANON_KEY from selfhost/.env>
DEVELOPMENT_TEAM = <your Apple team id>
```

Then `pnpm ios:generate`, open `ios/Canvas.xcodeproj` and run it on your
iPad. Sign in with the same email address as in the browser: the same
library opens.

The address must be HTTPS. With `tls internal`, first install and trust the
server's root certificate on the iPad
([Address and HTTPS](#address-and-https)); without that the app cannot
connect. If you give your build to other people, it must have your own name
and icon ([TRADEMARKS.md](../TRADEMARKS.md)).

## Securing the server

- **SSH with keys only**: `PasswordAuthentication no` in
  `/etc/ssh/sshd_config`.
- **Firewall**: allow inbound 80, 443 and SSH; nothing else.
- Never publish Studio (8300), Postgres (5432) or Mailpit.
- Keep the host and Docker updated.
- Encrypt the server's disk if you can; the backups are encrypted, the live
  database and files are not.

## Scripts

| Script | Does |
|---|---|
| `init.sh` | Writes `.env` with fresh secrets (`--help` lists its options) |
| `migrate.sh` | Applies `../supabase/migrations` |
| `backup.sh` / `restore.sh` | Encrypted backup; restore |
| `reapply-erasures.sh` | Deletes erased accounts again after a restore |
| `purge.sh` | The daily clean-up: empties *Recently deleted* after 30 days |
| `prune-logs.sh` | Deletes logs older than `LOG_RETENTION_DAYS` |
| `schedule.sh` | Installs the systemd timers for these jobs |
| `test-db.sh` | Runs `../supabase/tests` (pgTAP) against your database |

`docker compose down` stops the stack and keeps the data.
`docker compose down -v` **deletes** the database and every file.

## Credits

`docker-compose.yml`, `volumes/kong/` and `volumes/db/` are adapted from
Supabase's self-host kit (github.com/supabase/supabase, `docker/`,
Apache-2.0). What the web app's image contains from other projects is
listed in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md), which is also
inside the image at `/app/THIRD_PARTY_NOTICES.md`.
