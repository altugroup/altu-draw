# Email: Amazon SES for Altu Draw

Altu's hosted service sends email through **Amazon Simple Email Service
(SES)**, region **eu-north-1 (Stockholm)**, in the AWS account of Altu
Group AB. The contracting party and processor is **Amazon Web Services EMEA
SARL** (Luxembourg). It has two jobs:

1. **Supabase Auth's emails**: the 6-digit sign-in code, the code for a new
   address, and the reauthentication code (`supabase/templates/*.html`;
   none of them has a link).
2. **Notices to every account**: before a material change to the legal
   texts (30 days ahead for the terms) every account address gets an email.
   `tools/src/notify-accounts/` does this (§8).

The web server's own mail (the withdrawal receipt, renewal reminders, the
board invitation email; `docs/BILLING.md`) uses the same SES identity
through `SMTP_*` / `MAIL_FROM`.

**Status 2026-12-07:** SES is set up (§2–§4) but still in the **sandbox**;
production access was requested 2026-12-07 and is pending. Until it is
approved, Supabase and Vercel keep sending through Brevo (the previous
provider). The cutover (§10) and Brevo's removal (§11) follow approval.

The lawyer's conditions for the mail provider, and how SES as configured
meets them:

| # | Condition | How it is met | Step |
|---|---|---|---|
| L1 | No open or click tracking | The configuration set has open and click tracking off and no event destinations; SES adds nothing to the message otherwise | §2.2 |
| L2 | No AI features on the mail | SES has no AI features that touch the mail; we use no other AWS service with it | §2.3 |
| L3 | Minimal logs and previews | SES keeps no copy of the content beyond delivery; with no event destinations we keep no per-message logs | §2.3 |
| L4 | SPF, DKIM and DMARC on the sending domain | Easy DKIM, custom MAIL FROM, DMARC | §3 |
| L5 | The sending domain registered with Apple's Private Email Relay | `mail.altu.se` registered (2026-12-03) | §7 |

### Why not Brevo

The service first used Brevo (Sendinblue SAS, France). Brevo injected an
open-tracking pixel and a tracking `List-Unsubscribe` header into the
sign-in code email even with "anonymous tracking" on (raw-source check
2026-12-03), and has no self-service switch to turn tracking off for
transactional mail. Brevo support confirmed in ticket **#5711250** that it
could not be disabled for this account. A pixel is reading/storing on the
device (LEK 9:28 / ePrivacy art. 5(3)), our texts say we don't track, and
the lawyer ruled a disclosure is not an acceptable fix, so the mail moved
to SES, which tracks nothing unless told to.

---

## 1. Sender address (decision)

**Decided: `Altu Draw <no-reply@mail.altu.se>`** (the user, 2026-12-03),
the same sender for Supabase Auth, the web server (`MAIL_FROM`, the example
in `docs/BILLING.md`) and notify-accounts. Unchanged by the move to SES.

Why a mail-only sub-domain:

- `draw.altu.se` is a **CNAME** to Vercel (checked in public DNS:
  `845ae95a2af4698d.vercel-dns-016.com`). A name with a CNAME can have no
  other record, so an SPF record cannot be put on `draw.altu.se`.
- `altu.se` itself stays Google Workspace only: the transactional sender
  should not share a domain (or its reputation) with the company's own mail.
- `mail.altu.se` keeps the bulk sender's reputation apart from the
  company's own mail. It needs its own Apple registration (§7).

What it touches: `altu.se`'s DNS is at **one.com**; its mail is Google
Workspace (MX `smtp.google.com`). The records in §3 are all on the
`mail` sub-domain, so nothing changes for the company's own mail on
`altu.se`.

`no-reply@` is not a mailbox, so the notices set **Reply-To** to an address
a person reads (`MAIL_REPLY_TO`; the privacy/support contact in the legal
texts). Supabase's Auth emails have no Reply-To setting; they say nothing
that invites a reply.

---

## 2. The SES setup (AWS)

### 2.1 Account and terms

SES runs in Altu Group AB's AWS account, region **eu-north-1**. Using AWS
accepts the AWS Customer Agreement and Service Terms; AWS's GDPR Data
Processing Addendum is incorporated in the Service Terms, with **Amazon
Web Services EMEA SARL** as the contracting entity for an EU customer. No
separate form is signed. (The legal texts are updated separately, under
`docs/legal/`.)

- **Sandbox:** a new SES account can send only to verified addresses, with
  a small daily quota. **Production access was requested 2026-12-07**
  (SES console → Account dashboard → Request production access); pending.
  Until approved, a test can go only to an address verified as an identity
  in SES.
- **Quota:** after approval the console (Account dashboard) shows the daily
  quota and the maximum send rate. Check both before the Chalmers campaign
  or a notice to all accounts, and ask for more in the console if needed.
- **Cost:** SES bills per message sent; there is no plan to change.

### 2.2 Configuration set: no tracking (L1)

Configuration set **`altu-draw-transactional`** (done 2026-12-07):

- **TLS required** (delivery only over TLS).
- **No open or click tracking**: SES adds an open pixel and rewrites links
  only when a configuration set has an event destination with open/click
  events and tracking on. This set has **no event destinations**, so there
  is nothing to track with.
- **Suppression:** account-level suppression list for **BOUNCE** and
  **COMPLAINT**, so a hard-bouncing or complaining address is not mailed
  again.
- It is the **default configuration set** of the `mail.altu.se` identity,
  so every message from that identity uses it without a header.

Do not add an event destination (CloudWatch, Firehose, SNS, EventBridge)
or turn on tracking without asking the lawyer first.

### 2.3 AI features and logs (L2, L3)

- SES has no AI features that read or write our mail; we do not use any
  other AWS service on it.
- SES keeps no copy of a message's content once delivery is done. With no
  event destinations, no per-message send, delivery, bounce or open events
  are stored anywhere of ours. The account-level suppression list holds
  only the addresses that bounced or complained.
- The sign-in codes are in each email's body: nobody keeps a copy beyond
  delivery.

### 2.4 Security

- The SMTP credentials belong to the IAM user **`altu-draw-ses-smtp`**
  (no console access). Its only (inline) policy allows `ses:SendRawEmail`
  and `ses:SendEmail` on the `mail.altu.se` identity and the
  `altu-draw-transactional` configuration set, with the condition
  `ses:FromAddress` like `*@mail.altu.se`. A leaked password can send only
  as that domain, and nothing else in the account.
- Keep MFA on the AWS root user and on every person's console login.
- Supabase's and Vercel's outgoing addresses are not fixed, so do **not**
  restrict the IAM policy by source IP unless that changes.

---

## 3. Authenticate `mail.altu.se` (L4)

SES console → **Identities → Create identity → Domain** → `mail.altu.se`,
Easy DKIM **RSA-2048**, custom MAIL FROM `bounce.mail.altu.se`. SES then
shows the exact records; one.com needs them added by hand. Copy the values
from SES, not from here: the tokens below are per-identity.

Records **at one.com, DNS for `altu.se`** (all on the `mail` sub-domain;
added 2026-12-07, SES shows the identity verified):

| Type | Host (one.com "Hostname") | Value | Purpose |
|---|---|---|---|
| CNAME | `<token1>._domainkey.mail` | `<token1>.dkim.amazonses.com` | DKIM key 1 |
| CNAME | `<token2>._domainkey.mail` | `<token2>.dkim.amazonses.com` | DKIM key 2 |
| CNAME | `<token3>._domainkey.mail` | `<token3>.dkim.amazonses.com` | DKIM key 3 |
| MX | `bounce.mail` | `10 feedback-smtp.eu-north-1.amazonses.com` | custom MAIL FROM (bounces come back to SES) |
| TXT | `bounce.mail` | `v=spf1 include:amazonses.com ~all` | SPF for the MAIL FROM domain |
| TXT | `mail` | `v=spf1 include:spf.brevo.com include:amazonses.com ~all` until §11, then `v=spf1 include:amazonses.com ~all` | SPF for the sub-domain (Apple's relay checks it, §7); `amazonses.com` added 2026-12-07 |
| TXT | `_dmarc.mail` | `v=DMARC1; p=none; rua=mailto:<an address we read>` | DMARC (reports only); `rua` repointed in §11 |

- The host field takes only the prefix (`<token>._domainkey.mail`), never
  the full name ending in `.altu.se`.
- DKIM signs as `d=mail.altu.se`; the envelope sender is
  `bounce.mail.altu.se`, which aligns with `mail.altu.se` under DMARC's
  relaxed SPF alignment. Either passing is enough for DMARC.
- The only MX on the sub-domain is the MAIL FROM one, which goes to SES.
  There are no mailboxes: nothing is received by us there. `altu.se`'s own
  records (Google Workspace) are untouched.
- Do not move DMARC beyond `p=none` before the reports have been read for
  a while.

Check from a shell (a public resolver, if the local one has nothing):

```sh
dig +short TXT mail.altu.se @1.1.1.1          # the SPF record
dig +short CNAME <token1>._domainkey.mail.altu.se @1.1.1.1
dig +short MX bounce.mail.altu.se @1.1.1.1
dig +short TXT bounce.mail.altu.se @1.1.1.1
dig +short TXT _dmarc.mail.altu.se @1.1.1.1
```

---

## 4. SMTP credentials

SES SMTP credentials are an IAM access key of `altu-draw-ses-smtp` (§2.4):
the **username** is the access key ID, and the **password** is derived
from the secret access key with SES's SigV4 SMTP algorithm (the SES
console's "Create SMTP credentials" does this; the secret key itself is
**not** the password). The values live outside the repository (the user's
password manager and the destinations below); never write them here.

| Setting | Value |
|---|---|
| Host | `email-smtp.eu-north-1.amazonaws.com` |
| Port | `587` (STARTTLS; `465` is TLS from the start and also works) |
| Username | the SMTP username (the IAM access key ID) |
| Password | the derived SMTP password |

To rotate: create the user's second access key, derive its SMTP password,
put it in Supabase (§5) and Vercel (§6), test, then deactivate and delete
the old key.

---

## 5. Supabase dashboard (hosted project)

Authentication → Emails → **SMTP Settings** (`/auth/smtp`):

| Field | Value |
|---|---|
| Enable custom SMTP | on |
| Sender email | `no-reply@mail.altu.se` |
| Sender name | `Altu Draw` |
| Host | `email-smtp.eu-north-1.amazonaws.com` |
| Port number | `587` |
| Minimum interval between emails | `60` seconds |
| Username | the SES SMTP username (§4) |
| Password | the SES SMTP password (§4) |

Save. Then Authentication → **Rate Limits** (`/auth/rate-limits`):

- Supabase's built-in mail allows 2 emails an hour; **once custom SMTP is
  on, the email limit starts at 30 per hour** and becomes editable.
- Once SES is out of the sandbox, raise it to `100`/hour as
  `docs/SUPABASE-CLOUD-SETUP.md` §1.5 plans (and record the figure there),
  staying well under the SES quota (§2.1).

The email templates and subjects are already set as in
`supabase/config.toml` (`docs/SUPABASE-CLOUD-SETUP.md`); the template
editor is usable only once custom SMTP is on.

**Do not `supabase config push`** the repository's `config.toml` to the
hosted project: its `[auth.email.smtp]` block is disabled for local use
(§9), and pushing a disabled block turns the project's custom SMTP off.

---

## 6. Vercel (web server mail)

Production environment variables of the Vercel project (pasted by the user;
`SMTP_PASS` as Sensitive):

```
SMTP_HOST=email-smtp.eu-north-1.amazonaws.com
SMTP_PORT=587
SMTP_USER=<SES SMTP username>
SMTP_PASS=<SES SMTP password>
MAIL_FROM=Altu Draw <no-reply@mail.altu.se>
```

Redeploy after changing them. Test: see §10.

---

## 7. Apple's Private Email Relay (L5)

People who use Sign in with Apple can hide their address; Apple then gives
the app an address `…@privaterelay.appleid.com`. **Apple only forwards
mail to it from registered sources; anything else bounces**, so without
this step those people get no notices (and no renewal reminders).

Apple Developer → **Certificates, Identifiers & Profiles → Services →
Sign in with Apple for Email Communication → Configure** → **Email
Sources (+)** → enter `mail.altu.se` → Next → Register (done 2026-12-03). (Organisations can
register up to 100 sources; individuals 32.)

Apple's rules: mail through the relay must pass **SPF and/or DKIM**; for
DKIM the `d=` domain must equal the From domain exactly and the signature
must cover From. SES signs as `d=mail.altu.se` (§3), so DKIM passes. The
sub-domain's own SPF record (`mail.altu.se` TXT) makes Apple's SPF column
green: it **includes `amazonses.com`** (since 2026-12-07, beside Brevo's until §11), and
Apple's "Configure" page should then be re-checked. Test by sending a
`--test-to` to a relay address (sign in to the app once with Apple using
"Hide My Email") and check it arrives.

Apple treats `mail.altu.se` separately from `altu.se`: a sender on any
other domain would need its own registration.

---

## 8. Notifying every account (`notify-accounts`)

For a material change to the terms (30 days ahead) or the other legal
texts. One email per address (never CC/BCC), paced, and resumable.

```sh
export SUPABASE_URL=https://<project-ref>.supabase.co
export SUPABASE_SERVICE_ROLE_KEY=…     # Supabase → API settings (secret)
export SMTP_HOST=email-smtp.eu-north-1.amazonaws.com SMTP_PORT=587
export SMTP_USER=…  SMTP_PASS=…        # the SES SMTP credentials (§4)
export MAIL_FROM='Altu Draw <no-reply@mail.altu.se>'
export MAIL_REPLY_TO=<the privacy/support contact>

N="pnpm --filter @altu-canvas/tools -s run notify-accounts"
# 1. Dry run (the default): counts, how many are Apple relay, a masked sample.
$N --subject "Changes to the Altu Draw terms" --body ~/notices/2027-01-terms.txt
# 2. One real message to yourself; check links, DKIM, no tracking.
$N --subject "…" --body … --test-to you@altu.se
# 3. Send. The log is the record of who was notified when; keep it.
$N --subject "…" --body … --send --log ~/notices/2027-01-terms.sent.log --max 250
```

- **Body:** a plain-text (or Markdown-as-text) file, sent as `text/plain`
  as written; write the Swedish and English text in the one message.
- **Who:** every account with a confirmed address (`email_confirmed_at`
  set; Apple and Google accounts count). Addresses whose sign-in code was
  never entered are skipped unless `--include-unconfirmed`.
- **Resuming:** every message handed to SES is appended to `--log` at
  once (`<time>\t<address>`). Running the same command again skips every
  address in the log; a temporary SMTP failure (4xx, lost connection)
  stops the run so it can be resumed later. Permanent failures are printed
  (masked) and retried on the next run.
- **Pacing:** `--interval-ms` (default 1000 ms, i.e. at most 3,600 an hour,
  within SES's per-second send rate). The binding limit is the SES daily
  quota (§2.1) *including sign-in codes*: keep `--max` well under what the
  console shows for a day and rerun the next day. Suppressed addresses
  (§2.2) are refused by SES and reported as permanent failures.
- **The log holds addresses.** Keep it outside the repository, with the
  notice text, on the private company drive as evidence of when each
  account was told; delete it when the evidence is no longer needed.
- Addresses come from Supabase Auth's admin API
  (`GET /auth/v1/admin/users`, 1,000 per page), the same call as
  supabase-js's `auth.admin.listUsers`.

Code: `tools/src/notify-accounts/cli.ts` (I/O) and `lib.ts` (pure:
pagination, the sent log, pacing, arguments), tested by
`pnpm --filter @altu-canvas/tools test`.

---

## 9. Local development (`supabase/config.toml`)

`[auth.email.smtp]` is present but `enabled = false`, so `pnpm db:start`
keeps sending every email to Mailpit (<http://127.0.0.1:44324>). How the
Supabase CLI (v2.122) treats the block:

- **Commented out:** no SMTP block; local mail goes to Mailpit, and
  `config push` leaves the hosted project's SMTP alone.
- **Present with `enabled = false`:** local mail goes to Mailpit; the CLI
  does not check the other fields. `config push` would **disable** the
  hosted project's custom SMTP (§5).
- **Present without an `enabled` line:** the CLI assumes `enabled = true`.
- `env(NAME)` works only in string fields, and an unset variable stays the
  literal text `env(NAME)`. Any setting can also be given as
  `SUPABASE_<SECTION>_<KEY>`, which is how the boolean and the port are set.

To try real SMTP from the local stack (rarely needed; while SES is in the
sandbox, only to verified addresses):

```sh
export SUPABASE_AUTH_EMAIL_SMTP_ENABLED=true
export SUPABASE_AUTH_EMAIL_SMTP_HOST=email-smtp.eu-north-1.amazonaws.com
export SUPABASE_AUTH_EMAIL_SMTP_PORT=587          # optional, 587 is the file's value
export SUPABASE_AUTH_EMAIL_SMTP_USER=…
export SUPABASE_AUTH_EMAIL_SMTP_PASS=…
export SUPABASE_AUTH_EMAIL_SMTP_ADMIN_EMAIL=no-reply@mail.altu.se
export SUPABASE_AUTH_EMAIL_SMTP_SENDER_NAME='Altu Draw'
pnpm db:stop && pnpm db:start
```

Set all five strings: with only `ENABLED=true`, Auth gets the literal
`env(…)` texts and mail fails. Self-hosting: `selfhost/README.md`, "Email
for sign-in codes (SMTP)".

---

## 10. Cutover (after production access is approved)

1. **Supabase:** Authentication → Emails → SMTP Settings: host, port,
   username and password as §5 (sender name `Altu Draw`, sender
   `no-reply@mail.altu.se` unchanged). Save.
2. **Vercel:** Production `SMTP_HOST`, `SMTP_PORT`, `SMTP_USER`,
   `SMTP_PASS` as §6 (`MAIL_FROM` unchanged), then **redeploy**.
3. **Test, before sign-ups open** (the lawyer's gate from 2026-12-03 still
   applies): sign in with an address outside the organisation, and send one
   notify-accounts `--test-to` (§8). In each received email open the
   **raw source** (Gmail: "Show original") and check:
   - `DKIM: PASS` with `d=mail.altu.se`, `DMARC: PASS`;
   - **no `<img` tags** you didn't write and no tracking hosts (nothing
     but `draw.altu.se` in any URL; no `List-Unsubscribe` pointing at a
     tracker);
   - (b) in the text/plain notice, links not rewritten.
   - A Hide My Email relay address receives the `--test-to` (§7).
   A pixel or rewritten link **blocks launch**; a disclosure is not an
   acceptable fix.
4. Raise the Supabase email rate limit (§5).
5. Then remove Brevo (§11), and after that the **`invite-email` flag** can
   be turned on (spec/collaboration.md §1.7).

---

## 11. Removing Brevo

Only after §10's test has passed:

1. one.com DNS for `altu.se`:
   - delete the **`brevo-code`** TXT on `mail`;
   - replace the `mail` SPF TXT (`v=spf1 include:spf.brevo.com include:amazonses.com ~all`)
     with **`v=spf1 include:amazonses.com ~all`** (one SPF record only);
   - edit `_dmarc.mail`: repoint `rua` away from `dmarc.brevo.com` to an
     address we read (or drop `rua`), keep `p=none`;
   - delete the Brevo DKIM CNAMEs `brevo1._domainkey.mail` and
     `brevo2._domainkey.mail`, if present.
2. Re-check Apple's Email Sources page (§7): SPF and DKIM green for
   `mail.altu.se`.
3. Brevo: revoke the SMTP keys (`supabase-auth`, `vercel-web`), then close
   the Brevo account. Keep ticket #5711250 and the terms PDF with the
   internal GDPR documents as long as they are needed as records.

---

## Checklist

- [x] Sender decided: `Altu Draw <no-reply@mail.altu.se>` (the user, 2026-12-03; `altu.se` stays Google Workspace only) — §1
- [x] SES in eu-north-1, Altu Group AB's AWS account (2026-12-07) — §2.1
- [ ] Production access (requested 2026-12-07, pending) — §2.1
- [x] **L1** configuration set `altu-draw-transactional`: TLS required, no open/click tracking, no event destinations, default for the identity; account suppression for bounces and complaints (2026-12-07) — §2.2
- [x] **L2/L3** no AI features, no event destinations, no content kept beyond delivery — §2.3
- [x] IAM user `altu-draw-ses-smtp` with send-only policy limited to the identity, the configuration set and `*@mail.altu.se` (2026-12-07) — §2.4
- [x] **L4** one.com DNS: 3 Easy DKIM CNAMEs, MAIL FROM `bounce.mail` MX + SPF TXT (2026-12-07); SES shows the identity verified — §3
- [x] **L4** `mail` SPF includes `amazonses.com` (2026-12-07, beside Brevo's) — §3
- [ ] **L4** `mail` SPF without Brevo, DMARC `rua` off Brevo — §11
- [x] SMTP credentials derived; stored outside the repository — §4
- [ ] Supabase SMTP settings switched to SES — §5, §10
- [ ] Vercel `SMTP_*` switched to SES and redeployed — §6, §10
- [x] **L5** Apple: `mail.altu.se` registered as email source (2026-12-03) — §7
- [ ] **L1 gate** raw-source check of the sign-in code email and a `--test-to` notice: DKIM/DMARC pass, no pixel, no rewritten links, relay address delivered — §10
- [ ] Brevo removed: DNS records, SMTP keys revoked, account closed — §11
- [ ] `invite-email` flag on — §10

## Sources

- Supabase, custom SMTP (fields, 2/hour built-in, 30/hour once custom SMTP is on): <https://supabase.com/docs/guides/auth/auth-smtp>
- Supabase, rate limits (email limit configurable with custom SMTP; Authentication → Rate Limits): <https://supabase.com/docs/guides/auth/rate-limits>
- SES, SMTP endpoints and credentials (SigV4-derived password): <https://docs.aws.amazon.com/ses/latest/dg/smtp-credentials.html>, <https://docs.aws.amazon.com/general/latest/gr/ses.html>
- SES, Easy DKIM: <https://docs.aws.amazon.com/ses/latest/dg/send-email-authentication-dkim-easy.html>
- SES, custom MAIL FROM domain: <https://docs.aws.amazon.com/ses/latest/dg/mail-from.html>
- SES, configuration sets and open/click tracking: <https://docs.aws.amazon.com/ses/latest/dg/using-configuration-sets.html>
- SES, account-level suppression list: <https://docs.aws.amazon.com/ses/latest/dg/sending-email-suppression-list.html>
- SES, sandbox and production access: <https://docs.aws.amazon.com/ses/latest/dg/request-production-access.html>
- AWS, GDPR Data Processing Addendum: <https://aws.amazon.com/compliance/gdpr-center/>
- Apple, Private Email Relay: <https://developer.apple.com/help/account/configure-app-capabilities/configure-private-email-relay-service/>
