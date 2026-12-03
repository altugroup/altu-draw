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
"Check" means the cloud default should already be right: look, and change
only if it differs.

## 1. Sign-in by emailed code (Authentication)

### 1.1 Providers

Authentication → Sign In / Providers.

User sign-ups section:

- [ ] **Allow new users to sign up**: on (`auth.enable_signup = true`)
- [ ] **Allow manual linking**: off (`enable_manual_linking = false`)
- [ ] **Allow anonymous sign-ins**: off (`enable_anonymous_sign_ins = false`)
- [ ] **Confirm email**: on (`auth.email.enable_confirmations = true`)

Auth Providers → **Email**:

- [ ] **Enable Email provider**: on
- [ ] **Secure email change**: **off**. This is `double_confirm_changes =
      false`: the code for a new address goes to the new address only. With
      it on, Auth mails both addresses and the apps' change-email flow
      (`PUT /auth/v1/user`, then `verify` with `type: "email_change"`) does
      not complete with one code.
- [ ] **Secure password change**: off (`secure_password_change = false`; the
      apps have no passwords)
- [ ] **Minimum password length**: 6 (`minimum_password_length = 6`), no
      required characters (`password_requirements = ""`). Check.
- [ ] **Email OTP Expiration**: `900` seconds (`otp_expiry = 900`; the
      emails say "expires in 15 minutes", and the cloud default is 3600)
- [ ] **Email OTP Length**: `6` (`otp_length = 6`; the apps' code field takes
      six digits)
- [ ] Save.

Every other provider stays off: **Phone** (`auth.sms.enable_signup =
false`), all OAuth providers (Apple included: `auth.external.apple.enabled =
false`), **Web3 Wallet** (`auth.web3.solana.enabled = false`), and third-party
auth (Firebase, Auth0, Cognito, Clerk). Check.

### 1.2 Email templates

Authentication → Emails → Templates. For each template below: set the
subject, switch the body editor to source, replace the whole body with the
file's content (the first line, the `<!-- SPDX… -->` comment, can be left
out), save. The body must show `{{ .Token }}` and must **not** contain
`{{ .ConfirmationURL }}` or any other link: sign-in is a typed code, never a
link.

| Dashboard template | Subject | Body from |
|---|---|---|
| [ ] **Confirm signup** | `Your Altu Draw sign-in code: {{ .Token }}` | `supabase/templates/code.html` |
| [ ] **Magic Link** | `Your Altu Draw sign-in code: {{ .Token }}` | `supabase/templates/code.html` |
| [ ] **Change Email Address** | `Your Altu Draw code: {{ .Token }}` | `supabase/templates/change-email.html` |
| [ ] **Reauthentication** | `Your Altu Draw code: {{ .Token }}` | `supabase/templates/reauthentication.html` |

Both "Confirm signup" (an address's first code) and "Magic Link" (every later
one) must be set; they use the same file. **Invite user** and **Reset
password** are not used by the apps; leave them.

The security notification emails (password changed, email changed, and so
on), if the dashboard lists them: off, as locally.

### 1.3 URL configuration

Authentication → URL Configuration.

- [ ] **Site URL**: `https://draw.altu.se`
- [ ] **Redirect URLs**: exactly one entry, `https://draw.altu.se/**`.
      No localhost entries (the local values in `config.toml`,
      `http://127.0.0.1:3000` and `https://127.0.0.1:3000`, are for the local
      stack only). The apps never follow a link from an email, so this list
      is only a safety net.

### 1.4 Custom SMTP

Authentication → Emails → SMTP Settings. **Required before anyone outside
the organisation can sign in**: Supabase's built-in mail service sends only
to addresses of organisation members, a couple of emails per hour.

The provider is not chosen yet (engineering checklist D7: an EU provider;
SPF, DKIM and DMARC on the sending domain). When it is:

- [ ] **Enable Custom SMTP**: on
- [ ] **Sender email**: the address chosen with the provider (BILLING.md
      uses `no-reply@altu.se` as its example for `MAIL_FROM`; use the same
      sender for both unless decided otherwise)
- [ ] **Sender name**: `Altu Draw`
- [ ] **Host**, **Port** (587, STARTTLS), **Username**, **Password**: from
      the provider
- [ ] **Minimum interval per user**: `60` seconds. (`max_frequency = "1s"`
      in `config.toml` is for local tests; `supabase/README.md` says to
      raise it for a real deployment.)
- [ ] Save, then sign in once with an address outside the organisation and
      check the email: six digits, no link, subject as above.

The web server's own mail variables (`SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`,
`SMTP_PASS`, `MAIL_FROM` in `docs/BILLING.md`) are separate: they are set on
Vercel, not here.

### 1.5 Rate limits

Authentication → Rate Limits. The local values in `[auth.rate_limit]` are
set high for tests; the columns are what to enter here.

| Dashboard field | Value | `config.toml` (local) |
|---|---|---|
| [ ] Rate limit for sending emails | `100` per hour to start (editable only once custom SMTP is on; raise it when sign-ups need it, within what the SMTP provider allows) | `email_sent = 1000` |
| [ ] Rate limit for sign-ups and sign-ins | `30` per 5 minutes per IP | `sign_in_sign_ups = 30` |
| [ ] Rate limit for token verifications | `30` per 5 minutes per IP | `token_verifications = 30` |
| [ ] Rate limit for token refreshes | `150` per 5 minutes per IP | `token_refresh = 150` |
| [ ] Rate limit for anonymous users | leave (anonymous sign-ins are off) | `anonymous_users = 30` |
| [ ] Rate limit for sending SMS | leave (phone is off) | `sms_sent = 30` |
| [ ] Rate limit for Web3 sign-ins | leave (Web3 is off) | `web3 = 30` |

The email figure is a decision, not a copy of the local value: say what was
entered when ticking it.

### 1.6 Sessions and tokens

Authentication → Sessions.

- [ ] **Detect and revoke potentially compromised refresh tokens**: on
      (`enable_refresh_token_rotation = true`)
- [ ] **Refresh token reuse interval**: `10` seconds
      (`refresh_token_reuse_interval = 10`)
- [ ] **Time-box user sessions** and **Inactivity timeout**: not set (the
      `[auth.sessions]` block is commented out). On plans where these are
      editable: leave at 0 / never.
- [ ] **Access token expiry time**: `3600` seconds (`jwt_expiry = 3600`). It
      may sit under Project Settings → JWT Keys instead. Check.

### 1.7 Multi-factor and attack protection (for app users)

- [ ] Authentication → Multi-Factor → **TOTP (App Authenticator)**:
      **disabled** (`auth.mfa.totp.enroll_enabled = false`, `verify_enabled
      = false`). The cloud default is enabled. Phone and WebAuthn factors:
      disabled.
- [ ] Authentication → Attack Protection → **Enable Captcha protection**:
      off (`[auth.captcha]` is commented out; the apps send no captcha
      token, so turning it on breaks sign-in).
- [ ] Authentication → Auth Hooks: none. OAuth Server: off
      (`auth.oauth_server.enabled = false`). Check.

## 2. Database

- [ ] Project Settings → Database (or Database → Settings) → SSL
      Configuration → **Enforce SSL on incoming connections**: on
      (`[db.ssl_enforcement] enabled = true` is the commented-out option in
      `config.toml`; the production project must have it on).
- [ ] Same page → **Network Restrictions**: no restrictions, as locally
      (`allowed_cidrs = ["0.0.0.0/0"]`). Nothing connects to Postgres
      directly in production (the apps and the server routes use the HTTP
      API), so restricting it to known addresses later is possible.
- [ ] Postgres version: 17 (`db.major_version = 17`). It is 17.12; nothing
      to do.
- [ ] Integrations → Cron → Jobs: one job, `altu-draw-prune-operational-data`,
      schedule `23 3 * * *`, active. Created by the migration; check only.
- [ ] Database → Backups: note the plan's retention. `docs/BILLING.md`
      ("The deletion log") requires that no backup is kept longer than **35
      days**; Supabase's daily backups and point-in-time recovery stay below
      that on the standard plans. Do not add a longer external backup of this
      project without `selfhost/reapply-erasures.sh` or an equivalent.

## 3. Data API

Project Settings → Data API (or API → Settings).

- [ ] **Exposed schemas**: `public`, `graphql_public`
      (`api.schemas`). Check.
- [ ] **Extra search path**: `public`, `extensions`
      (`api.extra_search_path`). Check.
- [ ] **Max rows**: `1000` (`api.max_rows`). Check.

## 4. Storage

Storage → Settings.

- [ ] **Global file size limit**: `50 MB` (`storage.file_size_limit =
      "50MiB"`). The `files` bucket has its own 20 MiB limit from the
      migration, which is the one that matters. Check.
- [ ] **S3 protocol connection**: off (`storage.s3_protocol.enabled =
      false`). Check.
- [ ] Image transformation: not used. Analytics and vector buckets: none.
- [ ] Storage → Files → bucket **files**: private, 20 MB limit, MIME types
      `image/jpeg, image/png`, three policies (`files_owner_read`,
      `files_owner_insert`, `files_owner_delete`). Created by the migration;
      check only, do not edit.

## 5. Services the apps do not use

`config.toml` turns these off locally; on Supabase Cloud they exist whether
used or not. Nothing in the schema is exposed through them.

- [ ] Realtime (`realtime.enabled = false`): no table is in a publication.
      If Realtime → Settings offers a switch for the service, it can be
      turned off; otherwise leave it.
- [ ] Edge Functions (`edge_runtime.enabled = false`): none deployed. Check.

## 6. Organisation (Altu Group AB)

- [ ] Organisation → Settings → Security → **Require MFA to access
      organization**: on. Every member needs an authenticator set up first
      (Account → Preferences → Security), or they are locked out; it applies
      to **all** projects of the organisation, and it needs a paid plan.
- [ ] Organisation → Team: only the people who need this project.

## 7. Keys for the deployments

Project Settings → API Keys.

- [ ] Web (Vercel → Project → Settings → Environment Variables):
      `NEXT_PUBLIC_SUPABASE_URL` = `https://inzflbiwtfdfawqhwsux.supabase.co`,
      `NEXT_PUBLIC_SUPABASE_ANON_KEY` = the **anon** key.
- [ ] Web, server only, never `NEXT_PUBLIC_`: `SUPABASE_SERVICE_ROLE_KEY` =
      the **service_role** key (reveal it in the dashboard, paste it
      straight into Vercel; it goes nowhere else).
- [ ] iPad release configuration: `SUPABASE_URL` and `SUPABASE_ANON_KEY`
      (the names in `ios/Config.xcconfig`; a URL's `//` is written `/$()/`
      there).

The anon key and the URL are public values. The project has both a legacy
`anon` JWT and a new `sb_publishable_…` key; the apps were tested with the
JWT form.

## 8. Migration history (before the first `supabase db push`)

The five migrations were applied through the Supabase connector, which
records its own timestamps as versions:

| Recorded in the project | File in `supabase/migrations/` |
|---|---|
| `20261202102932` canvas_schema | `20261202000000_canvas_schema.sql` |
| `20261202102944` files_bucket | `20261202000100_files_bucket.sql` |
| `20261202102956` base64_rpc | `20261202000200_base64_rpc.sql` |
| `20261202103006` trash_keeps_files | `20261202000300_trash_keeps_files.sql` |
| `20261202103210` billing | `20261202000400_billing.sql` |

The SQL is identical (the stored text has the same MD5 as each file), but the
versions differ, so `supabase db push` would refuse (remote versions it does
not know) or try to apply the five files again. Before the first push, align
the history with the CLI (it changes only the history table, not the schema):

```sh
supabase link --project-ref inzflbiwtfdfawqhwsux
supabase migration repair --status reverted 20261202102932 20261202102944 20261202102956 20261202103006 20261202103210
supabase migration repair --status applied  20261202000000 20261202000100 20261202000200 20261202000300 20261202000400
supabase migration list     # local and remote columns must match, row by row
```

- [ ] Done, and `supabase migration list` shows five matching rows.

## 9. Final check

- [ ] `app_config.billing_enabled` is still `false` (SQL Editor:
      `select billing_enabled from app_config;`). It is turned on only when
      Stripe and Apple are set up (`docs/BILLING.md`).
- [ ] Advisors → Security and Performance: the findings expected for this
      schema are four "RLS enabled, no policy" notes (the four server-only
      billing tables: intended), three "signed-in users can execute SECURITY
      DEFINER function" warnings (`append_patch`, `compact_board`,
      `get_billing_state`: intended, each checks `auth.uid()` itself), and
      informational notes about unused indexes and two foreign keys without
      their own index. Anything else is new.
