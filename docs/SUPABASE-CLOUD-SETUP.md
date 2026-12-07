# Supabase Cloud setup: dashboard checklist

What has to be set by hand in the Supabase dashboard so that the hosted
project behaves like the local stack (`supabase/config.toml`) and like
`docs/BILLING.md` expects. The database side (migrations, bucket, policies,
the `pg_cron` job) is already applied and verified; nothing in this file is
SQL except the one check at the end.

| | |
|---|---|
| Project | **altu-draw** |
| Ref | `inzflbiwtfdfawqhwsux` |
| Region | eu-north-1 |
| Organisation | Altu Group AB |
| Dashboard | `https://supabase.com/dashboard/project/inzflbiwtfdfawqhwsux` |
| API URL | `https://inzflbiwtfdfawqhwsux.supabase.co` |

The same organisation holds other production projects. Before changing
anything, check that the project name in the dashboard's top bar is
**altu-draw** and the address contains `inzflbiwtfdfawqhwsux`.

The click-paths below are written from the dashboard's layout as documented;
none of them was clicked through while writing this. If a label has moved,
the setting's name is the thing to search for. Tick each box when done.

**Status 2026-12-03:** §1.1–1.3, §1.5 (except the email limit) and §1.6–1.7 done in the dashboard. Changed from the cloud defaults: secure email change off, OTP 900 s and 6 digits (was 3600 s / 8 digits), all four templates, Site URL (was `http://localhost:3000`), both redirect URLs, TOTP disabled. §1.4 custom SMTP on (`no-reply@mail.altu.se`, 2026-12-03, on the previous provider; switching to Amazon SES once SES production access is approved, docs/SMTP.md §10); email rate limit 30/hour until then. §1.8: Apple provider on (client IDs `se.altu.draw.web,se.altu.draw`; secret generated 2026-12-03, **expires 2027-06-01**, make a new one before then); Google provider on 2026-12-03 (web client "Altu Draw (Supabase)", app published). §2: SSL enforcement turned on 2026-12-03; cron, bucket, policies, Postgres 17.12 and Data API settings checked.
"Check" means the cloud default should already be right: look, and change
only if it differs.

## 1. Sign-in by emailed code (Authentication)

### 1.1 Providers

Authentication → Sign In / Providers.

User sign-ups section:

- [x] **Allow new users to sign up**: on (`auth.enable_signup = true`)
- [x] **Allow manual linking**: off (`enable_manual_linking = false`)
- [x] **Allow anonymous sign-ins**: off (`enable_anonymous_sign_ins = false`)
- [x] **Confirm email**: on (`auth.email.enable_confirmations = true`)

Auth Providers → **Email**:

- [x] **Enable Email provider**: on
- [x] **Secure email change**: **off**. This is `double_confirm_changes =
      false`: the code for a new address goes to the new address only. With
      it on, Auth mails both addresses and the apps' change-email flow
      (`PUT /auth/v1/user`, then `verify` with `type: "email_change"`) does
      not complete with one code.
- [x] **Secure password change**: off (`secure_password_change = false`; the
      apps have no passwords)
- [x] **Minimum password length**: 6 (`minimum_password_length = 6`), no
      required characters (`password_requirements = ""`). Check.
- [x] **Email OTP Expiration**: `900` seconds (`otp_expiry = 900`; the
      emails say "expires in 15 minutes", and the cloud default is 3600)
- [x] **Email OTP Length**: `6` (`otp_length = 6`; the apps' code field takes
      six digits)
- [x] Save.

**Apple** and **Google** are set up in §1.8 (Sign in with Apple / Google).
Every other provider stays off: **Phone** (`auth.sms.enable_signup =
false`), every other OAuth provider, **Web3 Wallet**
(`auth.web3.solana.enabled = false`), and third-party auth (Firebase,
Auth0, Cognito, Clerk). Check.

### 1.2 Email templates

Authentication → Emails → Templates. For each template below: set the
subject, switch the body editor to source, replace the whole body with the
file's content (the first line, the `<!-- SPDX… -->` comment, can be left
out), save. The body must show `{{ .Token }}` and must **not** contain
`{{ .ConfirmationURL }}` or any other link: sign-in is a typed code, never a
link.

| Dashboard template | Subject | Body from |
|---|---|---|
| [x] **Confirm signup** | `Your Altu Draw sign-in code: {{ .Token }}` | `supabase/templates/code.html` |
| [x] **Magic Link** | `Your Altu Draw sign-in code: {{ .Token }}` | `supabase/templates/code.html` |
| [x] **Change Email Address** | `Your Altu Draw code: {{ .Token }}` | `supabase/templates/change-email.html` |
| [x] **Reauthentication** | `Your Altu Draw code: {{ .Token }}` | `supabase/templates/reauthentication.html` |

Both "Confirm signup" (an address's first code) and "Magic Link" (every later
one) must be set; they use the same file. **Invite user** and **Reset
password** are not used by the apps; leave them.

The security notification emails (password changed, email changed, and so
on), if the dashboard lists them: off, as locally.

### 1.3 URL configuration

Authentication → URL Configuration.

- [x] **Site URL**: `https://draw.altu.se`
- [x] **Redirect URLs**: exactly these two entries:
      - `https://draw.altu.se/**` — the web app comes back to the page it
        left after Sign in with Apple / Google (§1.8);
      - `se.altu.draw://auth-callback` — the iPad app comes back here after
        Sign in with Google (the system's sign-in sheet hands the address
        to the app; nothing else can receive it).

      No localhost entries (the local values in `config.toml` are for the
      local stack only). The emails carry codes, never links.

### 1.4 Custom SMTP

Authentication → Emails → SMTP Settings. **Required before anyone outside
the organisation can sign in**: Supabase's built-in mail service sends only
to addresses of organisation members, a couple of emails per hour.

The provider is Amazon SES (eu-north-1): account, domain records and the
exact values are in [docs/SMTP.md](SMTP.md) (§5, cutover §10). In the dashboard:

- [x] **Enable Custom SMTP**: on
- [x] **Sender email**: `no-reply@mail.altu.se` (decided 2026-12-03,
      docs/SMTP.md §1; the same sender as `MAIL_FROM` on Vercel)
- [x] **Sender name**: `Altu Draw`
- [ ] **Host** `email-smtp.eu-north-1.amazonaws.com`, **Port** (587,
      STARTTLS), **Username**, **Password**: the SES SMTP credentials
      (docs/SMTP.md §4; set at cutover, §10)
- [x] **Minimum interval per user**: `60` seconds. (`max_frequency = "1s"`
      in `config.toml` is for local tests; `supabase/README.md` says to
      raise it for a real deployment.)
- [ ] Save, then sign in once with an address outside the organisation and
      check the email: six digits, no link, subject as above. Check the
      raw source too: DKIM/DMARC pass, no `<img` tags or tracking hosts
      (docs/SMTP.md §10).

The web server's own mail variables (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`,
`SMTP_PASS`, `MAIL_FROM` in `docs/BILLING.md`) are separate: they are set on
Vercel, not here.

### 1.5 Rate limits

Authentication → Rate Limits. The local values in `[auth.rate_limit]` are
set high for tests; the columns are what to enter here.

| Dashboard field | Value | `config.toml` (local) |
|---|---|---|
| [ ] Rate limit for sending emails | `100` per hour to start (editable only once custom SMTP is on; raise it when sign-ups need it, within what the SMTP provider allows) | `email_sent = 1000` |
| [x] Rate limit for sign-ups and sign-ins | `30` per 5 minutes per IP | `sign_in_sign_ups = 30` |
| [x] Rate limit for token verifications | `30` per 5 minutes per IP | `token_verifications = 30` |
| [x] Rate limit for token refreshes | `150` per 5 minutes per IP | `token_refresh = 150` |
| [x] Rate limit for anonymous users | leave (anonymous sign-ins are off) | `anonymous_users = 30` |
| [x] Rate limit for sending SMS | leave (phone is off) | `sms_sent = 30` |
| [x] Rate limit for Web3 sign-ins | leave (Web3 is off) | `web3 = 30` |

The email figure is a decision, not a copy of the local value: say what was
entered when ticking it.

### 1.6 Sessions and tokens

Authentication → Sessions.

- [x] **Detect and revoke potentially compromised refresh tokens**: on
      (`enable_refresh_token_rotation = true`)
- [x] **Refresh token reuse interval**: `10` seconds
      (`refresh_token_reuse_interval = 10`)
- [x] **Time-box user sessions** and **Inactivity timeout**: not set (the
      `[auth.sessions]` block is commented out). On plans where these are
      editable: leave at 0 / never.
- [x] **Access token expiry time**: `3600` seconds (`jwt_expiry = 3600`). It
      may sit under Project Settings → JWT Keys instead. Check.

### 1.7 Multi-factor and attack protection (for app users)

- [x] Authentication → Multi-Factor → **TOTP (App Authenticator)**:
      **disabled** (`auth.mfa.totp.enroll_enabled = false`, `verify_enabled
      = false`). The cloud default is enabled. Phone and WebAuthn factors:
      disabled.
- [x] Authentication → Attack Protection → **Enable Captcha protection**:
      off (`[auth.captcha]` is commented out; the apps send no captcha
      token, so turning it on breaks sign-in).
- [x] Authentication → Auth Hooks: none. OAuth Server: off
      (`auth.oauth_server.enabled = false`). Check.

### 1.8 Sign in with Apple and Sign in with Google

Beside the emailed code, never instead of it. The apps show the buttons
only when told to: web `NEXT_PUBLIC_AUTH_PROVIDERS=apple,google` (Vercel →
Project → Settings → Environment Variables, Production; a rebuild is needed
because `NEXT_PUBLIC_*` is compiled in) and iPad `AUTH_PROVIDERS =
apple,google` in `ios/Config.release.xcconfig`. **Both are off today**
(Vercel variable unset, xcconfig empty): switch them on only after the
privacy policy describes social sign-in (`docs/legal/internal/social-login-note.md`).
The dashboard side can be set up before that: a provider that is switched
on but has no button is never used.

Checked against Supabase's docs (auth-apple, auth-google) on 2026-12-03.

**Google** (Google Cloud console, project `altu-draw` in the altu.se
organisation; done 2026-12-03, client ID
`161050443467-tieki9sa6i3ece9la60qi7bg254nqcvb.apps.googleusercontent.com`):

- [x] Google Auth Platform → **Branding**: app name *Altu Draw*, support
      email, logo optional, app domain `draw.altu.se`, privacy policy
      `https://draw.altu.se/privacy`, terms `https://draw.altu.se/terms`,
      authorised domains `altu.se` and `inzflbiwtfdfawqhwsux.supabase.co` (the
      consent screen shows it as the redirect host unless a custom Auth domain
      is set; Google refuses the bare `supabase.co`, a public suffix).
- [x] **Audience**: External; publish the app (In production). Only the
      basic scopes are used, so Google does not require verification.
- [x] **Data Access (scopes)**: `openid`, `.../auth/userinfo.email`,
      `.../auth/userinfo.profile`. Nothing else. (Supabase Auth always asks
      for `email profile`; the name and picture it is given are removed
      before they are stored: migration `20261203000000_minimal_identity_data.sql`.)
- [x] **Clients → Create client → Web application**, name "Altu Draw
      (Supabase)":
      - Authorised JavaScript origins: `https://draw.altu.se`
      - Authorised redirect URIs: `https://inzflbiwtfdfawqhwsux.supabase.co/auth/v1/callback`
      - Copy the **Client ID** and **Client secret**.
- [x] Supabase → Authentication → Sign In / Providers → **Google**: enable;
      **Client IDs**: the web client id (first, and the only one: the iPad
      app signs in with Google through the same web flow, not with a
      native Google client); **Client Secret**: the secret; **Skip nonce
      check**: off. Save.

**Apple** (developer.apple.com, team of Altu Group AB):

- [x] Certificates, Identifiers & Profiles → Identifiers → App ID
      `se.altu.draw` → Capabilities → **Sign in with Apple**: on, "Enable as
      a primary App ID". Leave the server-to-server notification endpoint
      empty (Supabase does not support it). Regenerate the provisioning
      profiles (Xcode's automatic signing does this).
- [x] Identifiers → **+ → Services IDs**: description "Altu Draw web",
      identifier `se.altu.draw.web`. Enable Sign in with Apple → Configure:
      primary App ID `se.altu.draw`; **Domains**: `inzflbiwtfdfawqhwsux.supabase.co`;
      **Return URLs**: `https://inzflbiwtfdfawqhwsux.supabase.co/auth/v1/callback`.
- [x] Keys → **+**: name "Altu Draw Sign in with Apple", enable Sign in with
      Apple (primary App ID `se.altu.draw`). Download the `.p8` once; note the
      **Key ID** and the **Team ID**. Keep the `.p8` in the password manager,
      never in the repository.
- [x] Services → **Sign in with Apple for Email Communication**: register
      the sending domain/address of the SMTP service (§1.4) so that email to
      private relay addresses (`…@privaterelay.appleid.com`) is delivered.
      Without it, sign-in codes and receipts to "Hide My Email" accounts are
      dropped by Apple. (`mail.altu.se` registered, SPF green, 2026-12-03.)
- [x] Make the **client secret** for the web flow: Supabase's Apple page
      has a generator (Chrome or Firefox, not Safari) that takes the Team
      ID, Key ID, Services ID and the `.p8`. The secret is a JWT that Apple
      accepts for at most **six months**: put a calendar reminder five
      months out to make a new one and paste it here. When it lapses, web
      Sign in with Apple fails (the iPad's native sign-in does not use it).
      (Made 2026-12-03, expires 2027-06-01; Google Calendar reminder on
      2027-05-15.)
- [x] Supabase → Sign In / Providers → **Apple**: enable; **Client IDs**:
      `se.altu.draw.web,se.altu.draw` — the Services ID **first** (Supabase:
      with the bundle id first, web sign-in is rejected), then the bundle
      id, which lets the iPad's native id-token sign-in through; **Secret
      Key (for OAuth)**: the generated secret. Save.

**Account deletion revokes Sign in with Apple** (Apple's rule; the web
server's `/api/account/delete`, `web/src/server/apple/siwa.ts`). Vercel →
Environment Variables, Production, sensitive:

| Variable | Value |
|---|---|
| `APPLE_SIWA_TEAM_ID` | the Team ID |
| `APPLE_SIWA_KEY_ID` | the Key ID of the key above |
| `APPLE_SIWA_PRIVATE_KEY` | the `.p8` file's text (line breaks as `\n` are fine) |
| `APPLE_SIWA_CLIENT_ID` | `se.altu.draw.web` |
| `APPLE_SIWA_BUNDLE_ID` | `se.altu.draw` (optional: defaults to `APPLE_BUNDLE_ID`) |

The server makes its own five-minute client secret from these for each
revocation, so nothing here needs rotating. Unset, deletion still works and
logs a warning that the grant at Apple was not revoked. If Apple is
unreachable, the apps retry once and then offer "Delete anyway", which
deletes without revoking (logged).

**Linking.** Supabase links a provider sign-in to an existing account when
the provider's address is verified and the same (manual linking stays off,
§1.1). An Apple "Hide My Email" address is a different address, so it is a
different account; the apps say so under the buttons.

### 1.9 App Review sign-in (demo account)

Apple's reviewers cannot read the emailed code, so one account signs in
with a fixed code (spec §17.1 "App Review sign-in"). Nothing changes in
the Supabase dashboard: the web server makes the session with the
service-role key (`/api/auth/review-code`, `web/src/server/auth/review.ts`),
and creates the account (confirmed) the first time it is used.

Vercel → Environment Variables, Production:

| Variable | Value |
|---|---|
| `REVIEW_EMAIL` | the demo account's address, e.g. a mailbox Altu reads (sensitive) |
| `REVIEW_CODE` | six digits, not guessable (sensitive) |
| `NEXT_PUBLIC_REVIEW_SIGNIN` | `1` — lets the web page try the route; a switch only |
| `SUPABASE_SERVICE_ROLE_KEY` | already set (§7) |

The iPad Release build tries the route by itself (`REVIEW_SIGNIN = 1` and
`WEB_URL` in `ios/Config.release.xcconfig`). In App Store Connect → App
Review Information → Sign-in required: the same address, and as the
password the code, with the note "Enter the email, tap Email me a code,
then type this code".

The route answers 404 while any of the three server values is unset,
401 for any other address or code (exactly as a wrong code), and allows
10 tries per IP address per 15 minutes. It logs neither the address nor
the code. To turn it off after review, remove `REVIEW_CODE` and
redeploy; to end the demo account's sessions, sign it out everywhere or
delete it in Authentication → Users. Change the code after every review
round if it may have been seen elsewhere.

## 2. Database

- [x] Project Settings → Database (or Database → Settings) → SSL
      Configuration → **Enforce SSL on incoming connections**: on
      (`[db.ssl_enforcement] enabled = true` is the commented-out option in
      `config.toml`; the production project must have it on).
- [x] Same page → **Network Restrictions**: no restrictions, as locally
      (`allowed_cidrs = ["0.0.0.0/0"]`). Nothing connects to Postgres
      directly in production (the apps and the server routes use the HTTP
      API), so restricting it to known addresses later is possible.
- [x] Postgres version: 17 (`db.major_version = 17`). It is 17.12; nothing
      to do.
- [x] Integrations → Cron → Jobs: one job, `altu-draw-prune-operational-data`,
      schedule `23 3 * * *`, active. Created by the migration; check only.
- [x] Database → Backups: note the plan's retention. (2026-12-03: Pro
      plan, daily physical backups, kept 7 days; point-in-time recovery not
      added.) `docs/BILLING.md`
      ("The deletion log") requires that no backup is kept longer than **35
      days**; Supabase's daily backups and point-in-time recovery stay below
      that on the standard plans. Do not add a longer external backup of this
      project without `selfhost/reapply-erasures.sh` or an equivalent.

## 3. Data API

Project Settings → Data API (or API → Settings).

- [x] **Exposed schemas**: `public`, `graphql_public`
      (`api.schemas`). Check.
- [x] **Extra search path**: `public`, `extensions`
      (`api.extra_search_path`). Check.
- [x] **Max rows**: `1000` (`api.max_rows`). Check.

## 4. Storage

Storage → Settings.

- [x] **Global file size limit**: `50 MB` (`storage.file_size_limit =
      "50MiB"`). The `files` bucket has its own 20 MiB limit from the
      migration, which is the one that matters. Check.
- [ ] **S3 protocol connection**: off (`storage.s3_protocol.enabled =
      false`). Check. **2026-12-03: it is ON in the dashboard** (no access
      keys exist, so nothing can use it yet). Turn it off.
- [ ] Image transformation: not used. Analytics and vector buckets: none.
      **2026-12-03: image transformation is ON.** Turn it off.
- [x] Storage → Files → bucket **files**: private, 20 MB limit, MIME types
      `image/jpeg, image/png`, three policies (`files_owner_read`,
      `files_owner_insert`, `files_owner_delete`). Created by the migration;
      check only, do not edit.

## 5. Services the apps do not use

`config.toml` turns these off locally; on Supabase Cloud they exist whether
used or not. Nothing in the schema is exposed through them.

- [x] Realtime (`realtime.enabled = false`): no table is in a publication.
      If Realtime → Settings offers a switch for the service, it can be
      turned off; otherwise leave it.
- [x] Edge Functions (`edge_runtime.enabled = false`): none deployed. Check.

## 6. Organisation (Altu Group AB)

- [x] Organisation → Settings → Security → **Require MFA to access
      organization**: on (2026-12-03; both members already had MFA). Every member needs an authenticator set up first
      (Account → Preferences → Security), or they are locked out; it applies
      to **all** projects of the organisation, and it needs a paid plan.
- [x] Organisation → Team: only the people who need this project
      (2026-12-03: the owner and one developer).

## 7. Keys for the deployments

Project Settings → API Keys.

- [x] Web (Vercel → Project → Settings → Environment Variables):
      `NEXT_PUBLIC_SUPABASE_URL` = `https://inzflbiwtfdfawqhwsux.supabase.co`,
      `NEXT_PUBLIC_SUPABASE_ANON_KEY` = the **anon** key. (Both set for
      Production; values not decrypted to check.)
- [ ] Web, server only, never `NEXT_PUBLIC_`: `SUPABASE_SERVICE_ROLE_KEY` =
      the **service_role** key (reveal it in the dashboard, paste it
      straight into Vercel; it goes nowhere else). **2026-12-03: not set on
      Vercel.** Every server route that writes needs it (`web/src/server/core.ts`),
      account deletion included. `CRON_SECRET` is not set either.
- [x] iPad release configuration: `SUPABASE_URL` and `SUPABASE_ANON_KEY`
      (the names in `ios/Config.xcconfig`; a URL's `//` is written `/$()/`
      there). Set: the project URL and the `sb_publishable_…` key.

The anon key and the URL are public values. The project has both a legacy
`anon` JWT and a new `sb_publishable_…` key; the apps were tested with the
JWT form.

## 8. Migration history (before the first `supabase db push`)

Eight migrations were applied through the Supabase connector, which
records its own timestamps as versions (checked 2026-12-03):

| Recorded in the project | File in `supabase/migrations/` |
|---|---|
| `20261202102932` canvas_schema | `20261202000000_canvas_schema.sql` |
| `20261202102944` files_bucket | `20261202000100_files_bucket.sql` |
| `20261202102956` base64_rpc | `20261202000200_base64_rpc.sql` |
| `20261202103006` trash_keeps_files | `20261202000300_trash_keeps_files.sql` |
| `20261202103210` billing | `20261202000400_billing.sql` |
| `20261203071020` plan_lock | `20261202000500_plan_lock.sql` |
| `20261203071023` withdrawal_info | `20261202000600_withdrawal_info.sql` |
| `20261203071027` consent_retention | `20261202000700_consent_retention.sql` |

**Not applied:** `20261203000000_minimal_identity_data.sql` (the
allow-list that strips name and picture from social sign-ins). Apply it
before Apple or Google sign-in is switched on: the privacy policy 1.3 says
these are discarded.

The SQL is identical: the first five have the same MD5 as their files;
the last three were stored with comment lines removed and match once
comments and blank lines are stripped from both. But the versions differ, so `supabase db push` would refuse (remote versions it does
not know) or try to apply the five files again. Before the first push, align
the history with the CLI (it changes only the history table, not the schema):

```sh
supabase link --project-ref inzflbiwtfdfawqhwsux
supabase migration repair --status reverted 20261202102932 20261202102944 20261202102956 20261202103006 20261202103210 20261203071020 20261203071023 20261203071027
supabase migration repair --status applied  20261202000000 20261202000100 20261202000200 20261202000300 20261202000400 20261202000500 20261202000600 20261202000700
supabase migration list     # local and remote columns must match, row by row
```

- [ ] Done, and `supabase migration list` shows eight matching rows (nine once
      `minimal_identity_data` is pushed).

## 9. Final check

- [x] `app_config.billing_enabled` is still `false` (SQL Editor:
      `select billing_enabled from app_config;`). It is turned on only when
      Stripe and Apple are set up (`docs/BILLING.md`).
- [x] Advisors → Security and Performance: the findings expected for this
      schema are six "RLS enabled, no policy" notes (the server-only tables
      `billing_customers`, `billing_events`, `billing_consents`,
      `account_deletions`, `plan_locks`, `legacy_imports`: intended), five
      "signed-in users can execute SECURITY DEFINER function" warnings
      (`append_patch`, `compact_board`, `get_billing_state`,
      `legacy_import_begin`, `legacy_import_end`: intended, each checks
      `auth.uid()` itself), informational notes about unused indexes and two
      foreign keys without their own index, and three Auth notes: leaked
      password protection off and too few MFA options (the apps use no
      passwords and TOTP is off by design, §1.7), and the Auth server's
      absolute connection count. Anything else is new. (Checked 2026-12-03:
      exactly these.)
