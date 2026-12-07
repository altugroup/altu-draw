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
| `caddy` | `caddy:2.10.2-alpine` | The only published ports (80, 443). TLS certificates, access log. Sends `/auth/v1`, `/rest/v1`, `/storage/v1` and `/realtime/v1` to `kong`, everything else to `web` |
| `web` | built here from `web/Dockerfile` | The web app (Next.js), [more below](#the-web-app) |
| `kong` | `kong/kong:3.9.5` | API gateway: checks the API key, routes to the four services below |
| `auth` | `supabase/gotrue:v2.199.0` | Accounts; sign-in with a 6-digit code sent by email |
| `rest` | `postgrest/postgrest:v14.18` | The database over HTTP, under the access rules in the migrations |
| `storage` | `supabase/storage-api:v1.98.7` | Image files, on local disk |
| `realtime` | `supabase/realtime:v2.177.1` | Live shared boards: who is on a board, changes pushed at once. Private channels only, under the access rules in the migrations; stores nothing ([more below](#sharing-and-live-boards)) |
| `db` | `supabase/postgres:17.6.1.136` | Postgres 17. Not published; Docker network only |
| `studio` + `meta` | `supabase/studio:2026.11.30-sha-2135b29`, `supabase/postgres-meta:v0.100.1` | Admin dashboard, on `127.0.0.1` only, behind a password |

Left out because nothing uses them: Edge Functions, analytics (Logflare),
Vector, the Supavisor connection pooler and imgproxy (the apps resize
images before upload).

It idles at about 1.2–1.3 GB of memory (about 1 GB, plus an estimated
200–300 MB for Realtime; not yet measured). Building the web app (once, and after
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
signed with it, the Studio password, the backup passphrase, the secret
of the daily clean-up (`CRON_SECRET`) and Realtime's two keys
(`SECRET_KEY_BASE`, 96 characters, and `REALTIME_DB_ENC_KEY`, exactly 16).
It never uses Supabase's public demo keys, and it refuses to overwrite an
existing `.env`. Every setting is explained in `.env.example`.

- **An `.env` from an older version of this kit** lacks the settings added
  since. `./init.sh --upgrade` adds the missing ones (Realtime's keys,
  `CRON_SECRET`, `SHARING_ENABLED`) and changes nothing else; then
  `docker compose up -d` and `./migrate.sh`. `migrate.sh` stops with this
  advice when Realtime's keys are missing.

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
personal data for you. Any SMTP provider works. Altu's own service uses
Amazon SES; `../docs/SMTP.md` walks through that setup (sender domain,
SPF/DKIM/DMARC, tracking off, log retention, Apple's relay) and most of it
applies to any provider. If
you offer Sign in with Apple, register your sending domain with Apple's
Private Email Relay or mail to "Hide My Email" addresses bounces
(`../docs/SMTP.md` §7).

To email every account on your server (for example before you change your
terms), use the same SMTP settings with
`pnpm --filter @altu-canvas/tools run notify-accounts` from a checkout of
this repository: `SUPABASE_URL` is your `PUBLIC_URL`, the key is
`SERVICE_ROLE_KEY` from `.env`, and `MAIL_FROM` is your From address with
its name (`../docs/SMTP.md` §8).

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

## Sign in with Apple and Google (optional)

Off unless you set it up; the sign-in page then looks exactly as without
it. Each provider learns that a person uses your server when they choose
it, so describe it in your privacy policy first.

1. **Google**: in Google Cloud, an OAuth client of type *Web application*
   with the authorised redirect URI `$PUBLIC_URL/auth/v1/callback`. Put its
   id and secret in `.env` as `GOOGLE_CLIENT_ID`, `GOOGLE_SECRET`, and set
   `GOOGLE_ENABLED=true`.
2. **Apple** (a paid Apple developer account): an App ID with Sign in with
   Apple, a Services ID whose domain is your `PUBLIC_URL` host and whose
   return URL is `$PUBLIC_URL/auth/v1/callback`, and a Sign in with Apple
   key (`.p8`). `APPLE_CLIENT_ID` is the Services ID, then a comma and your
   app's bundle id if you build the iPad app; `APPLE_SECRET` is the client
   secret JWT made from the key (Supabase's Apple guide has a generator; it
   expires after at most six months, so make a new one in time);
   `APPLE_ENABLED=true`. For Apple's rule that deleting an account ends Sign
   in with Apple, also set `APPLE_SIWA_TEAM_ID`, `APPLE_SIWA_KEY_ID`,
   `APPLE_SIWA_PRIVATE_KEY` (the `.p8` text), `APPLE_SIWA_CLIENT_ID` (the
   Services ID) and, for the iPad app, `APPLE_SIWA_BUNDLE_ID`. Without them
   an account is still deleted and the web log says the grant was not
   revoked.
3. Add `$PUBLIC_URL/**` to `ADDITIONAL_REDIRECT_URLS` (and
   `se.altu.draw://auth-callback`, or your build's scheme, for the iPad
   app's Google sign-in).
4. Set `AUTH_PROVIDERS=apple,google` (or one of them): the buttons the web
   app shows. `docker compose up -d` — no rebuild; the web container writes
   the list into its JavaScript at start.
5. For your iPad build, `AUTH_PROVIDERS = apple,google` in
   `Config.local.xcconfig`.

What a provider says about a person beyond their id and address (Google
sends the name and picture) is removed by the database before it is stored.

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

Around the migrations it also:

- creates Realtime's `_realtime` schema if the database volume is older
  than Realtime in this kit, starts the `realtime` container if it is not
  running, and waits until it is healthy and has created
  `realtime.messages` (the migrations put the boards' access rules on it);
- keeps Realtime at private channels only (below);
- makes sure the access rules on `realtime.messages` exist;
- writes `SHARING_ENABLED` from `.env` into the database.

## Sharing and live boards

Sharing is **on** in a self-hosted copy (`SHARING_ENABLED=true` in `.env`):
billing is off, so every feature is unlocked, sharing included. People share
a board or folder with other accounts on your server, by email address or
by link. `migrate.sh` copies the setting into the database
(`app_config.sharing_enabled`) each time it runs, so change it in `.env`,
not in Studio, then run `./migrate.sh`. `false` hides sharing; nothing
already shared is deleted.

While a shared board is open, the apps talk through **Realtime**
(`wss://<your address>/realtime/v1/websocket`): who else is on the board,
and their changes as soon as they are saved. Nothing sent through it is
stored. If Realtime is down, sharing still works: boards catch up every few
seconds instead of at once.

- **Private channels only.** A device can join a board's channel only with
  a valid session, and only if the access rules in the migrations let that
  account read the board; only editors may send. In Realtime v2.177.1 this
  is the `private_only` flag of the tenant in `_realtime.tenants`. Realtime
  re-creates its tenant at every start (`SEED_SELF_HOST`), so `migrate.sh`
  installs a trigger (`_realtime.altu_private_only`) that keeps the flag on.
  Check it: `echo "select external_id, private_only from _realtime.tenants" | docker compose exec -T db psql -U supabase_admin -d postgres`.
- `container_name: realtime-dev.supabase-realtime` is fixed (Realtime reads
  its tenant id from that name), so one Docker host runs one copy of this
  stack.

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
./init.sh --upgrade                        # adds settings a release brought; changes nothing else
./migrate.sh                               # new database migrations (starts Realtime if needed)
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
Postgres version needs a dump and restore, not just a new tag. When
Realtime's version changes, check that its tenant still has the
`private_only` column (`lib/realtime/api/tenant.ex` in
github.com/supabase/realtime): the trigger `migrate.sh` installs sets it.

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
// AUTH_PROVIDERS = apple,google     // optional: see "Sign in with Apple and Google"
```

The app is signed with the Sign in with Apple entitlement. A free Apple
developer team cannot have that capability, so on one add
`CANVAS_ENTITLEMENTS =` to `Config.local.xcconfig` (and leave `apple` out of
`AUTH_PROVIDERS`); otherwise Xcode refuses to sign the build for a device.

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
| `init.sh` | Writes `.env` with fresh secrets (`--help` lists its options); `--upgrade` adds what an older `.env` lacks |
| `migrate.sh` | Applies `../supabase/migrations`; sets up Realtime and `SHARING_ENABLED` |
| `backup.sh` / `restore.sh` | Encrypted backup; restore |
| `reapply-erasures.sh` | Deletes erased accounts again after a restore |
| `purge.sh` | The daily clean-up: empties *Recently deleted* after 30 days |
| `prune-logs.sh` | Deletes logs older than `LOG_RETENTION_DAYS` |
| `schedule.sh` | Installs the systemd timers for these jobs |
| `test-db.sh` | Runs `../supabase/tests` (pgTAP) against your database |

`docker compose down` stops the stack and keeps the data.
`docker compose down -v` **deletes** the database and every file.

## Credits

`docker-compose.yml`, `volumes/kong/`, `volumes/db/` and `volumes/realtime/` are adapted from
Supabase's self-host kit (github.com/supabase/supabase, `docker/`,
Apache-2.0). What the web app's image contains from other projects is
listed in [THIRD_PARTY_NOTICES.md](../THIRD_PARTY_NOTICES.md), which is also
inside the image at `/app/THIRD_PARTY_NOTICES.md`.
