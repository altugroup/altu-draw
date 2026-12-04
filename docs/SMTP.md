# Email: Brevo SMTP for Altu Draw

Altu's hosted service sends email through **Brevo** (Sendinblue SAS, France).
It has two jobs:

1. **Supabase Auth's emails**: the 6-digit sign-in code, the code for a new
   address, and the reauthentication code (`supabase/templates/*.html`;
   none of them has a link).
2. **Notices to every account**: before a material change to the legal
   texts (30 days ahead for the terms) every account address gets an email.
   `tools/src/notify-accounts/` does this (§8).

The web server's own mail (the withdrawal receipt, renewal reminders;
`docs/BILLING.md`) uses the same Brevo account through `SMTP_*` / `MAIL_FROM`.

The lawyer cleared Brevo **on five conditions**. Each is a step below and
the checklist at the end repeats them:

| # | Condition | Step |
|---|---|---|
| L1 | Open and click tracking off for transactional mail | §2.3 |
| L2 | No Brevo AI features turned on or used | §2.4 |
| L3 | Logs and previews kept for the shortest period Brevo allows | §2.5 |
| L4 | SPF, DKIM and DMARC on the sending domain | §3 |
| L5 | The sending domain registered with Apple's Private Email Relay | §7 |

Checked against Brevo's, Supabase's and Apple's documentation on
2026-12-03 (sources at the end). Brevo's help centre (help.brevo.com)
refuses automated readers, so where only search excerpts of it could be
read, the step says "check the label in the UI".

---

## 1. Sender address (decision)

**Decided: `Altu Draw <no-reply@mail.altu.se>`** (the user, 2026-12-03),
the same sender for Supabase Auth, the web server (`MAIL_FROM`, the example
in `docs/BILLING.md`) and notify-accounts.

Why a mail-only sub-domain:

- `draw.altu.se` is a **CNAME** to Vercel (checked in public DNS:
  `845ae95a2af4698d.vercel-dns-016.com`). A name with a CNAME can have no
  other record, so the `brevo-code` TXT record and an SPF record cannot be
  put on `draw.altu.se`, and Brevo cannot authenticate it.
- `altu.se` itself stays Google Workspace only: Brevo's add-domain form
  says a domain should not be shared with another mail service. The first
  draft of this file recommended `no-reply@altu.se`; it was dropped for
  this reason.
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

## 2. The Brevo account

### 2.1 Create it (the user, not an agent)

Sign up at <https://www.brevo.com/> with the company's details (Altu Group
AB). **Creating the account accepts Brevo's Terms of Use, and the Data
Processing Agreement is part of them (Appendix 3, version of
1 October 2025)**; Brevo's help centre says the DPA is in the General
Conditions of Use and there is no separate form to sign. So only the user
creates the account, as the person who accepts the DPA for Altu. Keep a
PDF of the terms page as accepted, with the date, on the company's private
drive with the other internal GDPR documents.

- **Transactional sending may need activating.** Brevo's help centre says
  an account that has never sent transactional email may have to ask
  support (a ticket from inside the account) to activate it. Do it now, in
  the same ticket as §2.3.

### 2.2 Plan and the daily limit

- **Free plan: 300 emails per day**, shared by everything the account sends
  (Brevo's pricing page and help centre); unused sends do not carry over.
  Brevo's pricing says paid plans (Starter and up) have no daily limit.
- Each sign-in on a new device is one email. 300 a day covers the soft
  launch, but a campus push (several hundred new students in a day) or a
  notice to every account would hit it: when the limit is reached, codes
  stop arriving until the next day.
- **Recommendation:** start on Free; move to **Starter** before the Chalmers
  campaign or before the first notice to all accounts, whichever comes
  first. Re-check prices at <https://www.brevo.com/pricing/> then.
- Free-plan emails may carry Brevo's branding; check a test email (§6) and
  decide if that matters.

### 2.3 Tracking off (L1)

Brevo has **no self-service switch that turns open and click tracking off**
for transactional email. What exists (checked 2026-12-03):

1. **Anonymise tracking (do this):** Settings → *Transactional emails* →
   *Tracking* → **Anonymous email tracking: Yes** → Save. Opens and clicks
   are then recorded only as anonymous totals, not per address. (Help
   centre path quoted in search results as "Settings > Automations >
   Transactional emails > Tracking"; check the label in the UI.)
2. **Ask Brevo to turn it off (do this):** open a support ticket: "Please
   disable open tracking and click tracking (link rewriting) for all
   transactional/SMTP email on this account." A Brevo community post
   (July 2024) says disabling is "available upon request and for our
   Enterprise customers", so Brevo may refuse on Free/Starter. Keep the
   answer.
3. **Per-contact pixel consent:** if Brevo offers it on the account
   (Settings → per-contact consent management, from the CNIL
   recommendation), turn it on and leave consent unknown, so opens stay
   anonymous. (The API's `contactPixelTrackingConsent` field is only for
   the HTTP API; we use SMTP.)

How our mail limits the damage while tracking cannot be fully off:

- The sign-in emails have **no links** (`supabase/templates/*.html`), so
  there is nothing to rewrite. They are HTML, so an open pixel can still be
  added; anonymised (1) or removed (2).
- notify-accounts sends **text/plain only**: there is no HTML part to put a
  pixel in. Links in the text may still be rewritten. Check with
  `--test-to` (§8) and look at the received link: if it points at a Brevo
  tracking host instead of `draw.altu.se`, write the address without a
  link-like form (e.g. "draw.altu.se/terms", which most mail apps still make
  clickable) or tell the lawyer.

**Launch gate (lawyer, 2026-12-03).** "Anonymised tracking + ticket" is
acceptable only if what users actually receive carries no tracking. A pixel is
reading/storing on the device (LEK 9:28 / ePrivacy art. 5(3)) whether or not it
is anonymised, it needs consent, and our texts say we don't track. Before
sign-ups open, test both mail types exactly as production sends them, and
inspect the **raw source** (Gmail: "Show original"):

- (a) the sign-in code email, sent by Supabase Auth through Brevo. It is HTML,
  so Brevo may inject a pixel even though it has no links. Look for `<img`
  tags you didn't write, and for Brevo/sendibt/sendinblue hosts.
- (b) a legal notice sent with `notify-accounts --test-to` (text/plain). Look
  for rewritten links.

Outcome:
- No pixel and no rewritten links in either: OK for launch; keep the ticket open.
- A pixel in (a): **blocks launch.** Fix it by sending the code email as
  text/plain (if Supabase/Brevo allow it) or by switching to Scaleway TEM, which
  doesn't track by default. A disclosure is not an acceptable fix.
- Rewritten links in (b): write the address in a non-link form (above) or tell
  the lawyer before the first notice.

### 2.4 No AI features (L2)

Brevo's AI is **Aura** (content generation in the editors, and AI
"agents" for marketing, sales, conversations and data). Brevo's release
notes describe an **Aura control center** (for all plans) where each agent
can be turned off, and the help centre says Aura can be deactivated there.

- Open the Aura control center (Aura / AI settings in the account menu;
  check the label in the UI) and make sure **every agent is off** and Aura
  is deactivated.
- Never press the Aura/"Generate with AI" buttons in the template editor,
  never connect Brevo's AI to contacts or conversations.
- We do not use Brevo's editors at all: the Auth templates live in
  Supabase and notify-accounts sends its own text, so nothing of ours
  needs Aura.
- Recheck the control center after Brevo announces new AI features.

### 2.5 Shortest log and preview retention (L3)

Account menu → **Settings → Transactional emails → Retention rules**
(help centre article "Manage the retention period of transactional logs
and email previews"):

- **Logs:** choose a limited period and set it to the **shortest offered:
  1 month** (the range is 1 month to 5 years; the default is "no time
  limit"). Apply it to all senders. Deletion runs in batches and can take
  up to 72 hours; it also applies to older logs.
- **Email previews:** **off** (do not keep previews). Turning previews off
  is not retroactive; previews stored before the change must be deleted by
  hand, so set this before the first email is sent.

The sign-in codes are in each email's body: with previews off Brevo keeps
no copy of a code beyond delivery.

### 2.6 Security

- Turn on two-factor authentication for the Brevo login.
- Optional: Settings → Security → *Authorized IPs*, and "Activate for SMTP
  keys". Supabase's and Vercel's outgoing addresses are not fixed, so do
  **not** restrict the SMTP key by IP unless that changes.

---

## 3. Authenticate `mail.altu.se` (L4)

Brevo: Settings → **Senders, domains & dedicated IPs → Domains → Add a
domain** → `mail.altu.se`. Brevo then shows the exact records; one.com
needs them added by hand. Copy the values from Brevo, not from here: the
placeholders below are per-account.

Records **at one.com, DNS for `altu.se`** (all on the `mail` sub-domain;
added 2026-12-03, Brevo shows the domain authenticated):

| Type | Host (one.com "Hostname") | Value | Purpose |
|---|---|---|---|
| TXT | `mail` | `brevo-code:<code from Brevo>` | proves the domain is ours |
| TXT | `mail` | `v=spf1 include:spf.brevo.com ~all` | SPF for the sub-domain (Apple's relay checks it, §7) |
| CNAME | `brevo1._domainkey.mail` | `b1.<id>.dkim.brevo.com` (from Brevo) | DKIM key 1 |
| CNAME | `brevo2._domainkey.mail` | `b2.<id>.dkim.brevo.com` (from Brevo) | DKIM key 2 |
| TXT | `_dmarc.mail` | `v=DMARC1; p=none; rua=mailto:rua@dmarc.brevo.com` | DMARC (reports only) |

- The host field takes only the prefix (`brevo1._domainkey.mail`), never
  the full name ending in `.altu.se`.
- The sub-domain has no MX and no mailboxes: nothing is received there.
  `altu.se`'s own records (Google Workspace) are untouched.
- Do not move DMARC beyond `p=none` before the reports have been read for
  a while.
- Brevo: Senders → **Add a sender**: name `Altu Draw`, email
  `no-reply@mail.altu.se` (done 2026-12-03; on an authenticated domain no
  confirmation mail is needed).

Check from a shell (a public resolver, if the local one has nothing):

```sh
dig +short TXT mail.altu.se @1.1.1.1          # brevo-code:… and the SPF record
dig +short CNAME brevo1._domainkey.mail.altu.se @1.1.1.1
dig +short TXT _dmarc.mail.altu.se @1.1.1.1
```

---

## 4. SMTP key

Brevo: Settings → **SMTP & API** → tab **SMTP**
(<https://app.brevo.com/settings/keys/smtp>) → **Generate a new SMTP key**,
name it `supabase-auth`. Make a second one, `vercel-web`, for the web
server and notify-accounts, so either can be revoked alone. The key is
shown once; paste it straight into its destination.

| Setting | Value |
|---|---|
| Host | `smtp-relay.brevo.com` |
| Port | `587` (STARTTLS; 2525 is the same on another port; 465 is TLS from the start) |
| Login / username | the **Login** shown on the SMTP tab: on newer accounts an address like `<id>@smtp-brevo.com`, on older ones the account's login email. It is **not** the sender address, and changing the account email does not change it |
| Password | the **SMTP key** (`xsmtpsib-…`), **not** an API key |

---

## 5. Supabase dashboard (hosted project)

Authentication → Emails → **SMTP Settings** (`/auth/smtp`):

| Field | Value |
|---|---|
| Enable custom SMTP | on |
| Sender email | `no-reply@mail.altu.se` |
| Sender name | `Altu Draw` |
| Host | `smtp-relay.brevo.com` |
| Port number | `587` |
| Minimum interval between emails | `60` seconds |
| Username | the Brevo SMTP Login (§4) |
| Password | the `supabase-auth` SMTP key |

Save. Then Authentication → **Rate Limits** (`/auth/rate-limits`):

- Supabase's built-in mail allows 2 emails an hour; **once custom SMTP is
  on, the email limit starts at 30 per hour** and becomes editable.
- On Brevo Free, leave **30/hour**: more could not be delivered anyway
  beyond 300 a day. On Starter, raise it to `100`/hour as
  `docs/SUPABASE-CLOUD-SETUP.md` §1.5 plans (and record the figure there).

The email templates and subjects are already set as in
`supabase/config.toml` (`docs/SUPABASE-CLOUD-SETUP.md`); the template
editor is usable only once custom SMTP is on.

**Do not `supabase config push`** the repository's `config.toml` to the
hosted project: its `[auth.email.smtp]` block is disabled for local use
(§9), and pushing a disabled block turns the project's custom SMTP off.

---

## 6. Vercel (web server mail)

Production environment variables of the Vercel project (pasted by the user):

```
SMTP_HOST=smtp-relay.brevo.com
SMTP_PORT=587
SMTP_USER=<Brevo SMTP Login>
SMTP_PASS=<the vercel-web SMTP key>
MAIL_FROM=Altu Draw <no-reply@mail.altu.se>
```

Test: sign in with an address outside the organisation, and send one
notify-accounts test (§8). In each received email check (Gmail: "Show
original"): `DKIM: PASS` with `d=mail.altu.se`, `DMARC: PASS`, no Brevo tracking
links, and whether Brevo branding appears.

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
must cover From. Brevo signs as `d=mail.altu.se` (§3), so DKIM
passes; the sub-domain's own SPF record makes Apple's SPF column green too
(verified 2026-12-03). Test by sending a `--test-to` to a relay
address (sign in to the app once with Apple using "Hide My Email") and
check it arrives.

Apple treats `mail.altu.se` separately from `altu.se`: a sender on any
other domain would need its own registration.

---

## 8. Notifying every account (`notify-accounts`)

For a material change to the terms (30 days ahead) or the other legal
texts. One email per address (never CC/BCC), paced, and resumable.

```sh
export SUPABASE_URL=https://<project-ref>.supabase.co
export SUPABASE_SERVICE_ROLE_KEY=…     # Supabase → API settings (secret)
export SMTP_HOST=smtp-relay.brevo.com SMTP_PORT=587
export SMTP_USER=…  SMTP_PASS=…        # the vercel-web key
export MAIL_FROM='Altu Draw <no-reply@mail.altu.se>'
export MAIL_REPLY_TO=<the privacy/support contact>

N="pnpm --filter @altu-canvas/tools -s run notify-accounts"
# 1. Dry run (the default): counts, how many are Apple relay, a masked sample.
$N --subject "Changes to the Altu Draw terms" --body ~/notices/2027-01-terms.txt
# 2. One real message to yourself; check links, DKIM, branding.
$N --subject "…" --body … --test-to you@altu.se
# 3. Send. The log is the record of who was notified when; keep it.
$N --subject "…" --body … --send --log ~/notices/2027-01-terms.sent.log --max 250
```

- **Body:** a plain-text (or Markdown-as-text) file, sent as `text/plain`
  as written; write the Swedish and English text in the one message.
- **Who:** every account with a confirmed address (`email_confirmed_at`
  set; Apple and Google accounts count). Addresses whose sign-in code was
  never entered are skipped unless `--include-unconfirmed`.
- **Resuming:** every message handed to Brevo is appended to `--log` at
  once (`<time>\t<address>`). Running the same command again skips every
  address in the log; a temporary SMTP failure (4xx, lost connection)
  stops the run so it can be resumed later. Permanent failures are printed
  (masked) and retried on the next run.
- **Pacing:** `--interval-ms` (default 1000 ms, i.e. at most 3,600 an hour).
  Brevo does not publish a per-second limit for the SMTP relay; on the
  Free plan the binding limit is 300 a day *including sign-in codes*, so
  send `--max 250` a day and rerun the next day. On Starter, `--max` can be
  dropped.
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

To try real SMTP from the local stack (rarely needed):

```sh
export SUPABASE_AUTH_EMAIL_SMTP_ENABLED=true
export SUPABASE_AUTH_EMAIL_SMTP_HOST=smtp-relay.brevo.com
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

## Checklist

- [x] Sender decided: `Altu Draw <no-reply@mail.altu.se>` (the user, 2026-12-03, after Brevo's add-domain form said the domain should not be shared with another mail service; `altu.se` stays Google Workspace only) — §1
- [x] Brevo account created by the user (terms PDF: the user to file) — §2.1
- [ ] Transactional sending activated (asked in ticket #5711250, 2026-12-03) — §2.1
- [ ] Plan: Free now, Starter before the campus push / first notice — §2.2
- [ ] **L1** anonymous tracking on (done 2026-12-03); ticket #5711250 asking to disable open + click tracking sent 2026-12-03; answer kept — §2.3
- [ ] **L1 gate** raw-source check of the sign-in code email and a `--test-to` notice: no pixel, no rewritten links — §2.3
  - 2026-12-03 result (a), sign-in code email: DKIM pass (`d=mail.altu.se`, s=brevo1), SPF pass (Brevo bounce domain), DMARC pass. **FAIL: Brevo injected an open-tracking pixel** (`<img … src="https://…sendibt2.com/tr/op/…">`, both an MSO and a `display:none` copy) and a `List-Unsubscribe` header pointing at `sendibt2.com/tr/un/…`, even with anonymous tracking on. Blocks launch until Brevo disables tracking (ticket #5711250) or mail moves to a provider without tracking (§2.3). (b) not tested yet.
- [x] **L2** Aura control center: all agents off, Aura deactivated (2026-12-03) — §2.4
- [x] **L3** retention rules: logs 1 month, all senders, previews never stored (2026-12-03) — §2.5
- [x] 2FA on the Brevo login (SMS; already on 2026-12-03) — §2.6
- [x] **L4** one.com DNS for `mail.altu.se`: `brevo-code` TXT, SPF TXT `v=spf1 include:spf.brevo.com ~all`, DKIM CNAMEs `brevo1/brevo2._domainkey.mail`, `_dmarc.mail` `p=none` (added 2026-12-03); Brevo shows the domain authenticated — §3
- [x] Sender `Altu Draw <no-reply@mail.altu.se>` added in Brevo (2026-12-03) — §3
- [ ] SMTP keys: `supabase-auth` made 2026-12-03 (expires 2027-12-03, and after 90 days unused); `vercel-web` made 2026-12-03 (same expiry); Vercel Production has SMTP_HOST, SMTP_PORT, SMTP_USER, MAIL_FROM, and SMTP_PASS (Sensitive). SMTP login `c69205001@smtp-brevo.com` — §4
- [x] Supabase SMTP settings (sender `no-reply@mail.altu.se`, port 587, interval 60 s) and email rate limit 30/hour (Free plan) — §5
- [ ] Vercel `SMTP_*` / `MAIL_FROM` — §6
- [x] **L5** Apple: `mail.altu.se` registered as email source; SPF verified green (2026-12-03) — §7
- [ ] Test emails: DKIM/DMARC pass, no tracking links, relay address delivered — §6, §7

## Sources

- Supabase, custom SMTP (fields, 2/hour built-in, 30/hour once custom SMTP is on, Brevo listed): <https://supabase.com/docs/guides/auth/auth-smtp>
- Supabase, rate limits (email limit configurable with custom SMTP; Authentication → Rate Limits): <https://supabase.com/docs/guides/auth/rate-limits>
- Brevo, Supabase SMTP guide (host, port 587/465, username, SMTP key not API key, 30/hour default): <https://developers.brevo.com/docs/supabase-smtp-integration>
- Brevo, SMTP relay integration (ports 587/2525/465, SMTP tab, SMTP key): <https://developers.brevo.com/docs/smtp-integration>
- Brevo, SMTP login format and transactional activation (help centre): <https://help.brevo.com/hc/en-us/articles/115000188150>, <https://help.brevo.com/hc/en-us/articles/7924908994450>
- Brevo, domain authentication (Brevo code, DKIM, DMARC): <https://help.brevo.com/hc/en-us/articles/12163873383186>, <https://developers.brevo.com/docs/domain-authentication-and-verification>, troubleshooting <https://help.brevo.com/hc/en-us/articles/16045394674066>
- SPF not required for Brevo (DKIM alignment): <https://easydmarc.com/blog/brevo-ex-sendinblue-spf-dkim-setup/>, <https://powerdmarc.com/?p=57341>
- Brevo, free plan limits / pricing: <https://help.brevo.com/hc/en-us/articles/208580669>, <https://help.brevo.com/hc/en-us/articles/208589409>, <https://www.brevo.com/pricing/>
- Brevo, tracking: anonymous tracking <https://help.brevo.com/hc/en-us/articles/37113920427922>; disabling on request <https://community.brevo.com/t/no-way-to-disable-by-option-tracking-in-transactional-e-mail/201/28>; API consent field <https://developers.brevo.com/changelog/2026/7/20.md>
- Brevo, Aura: <https://www.brevo.com/releases/new-release-aura-control-center/>, <https://help.brevo.com/hc/en-us/articles/25951005963666>
- Brevo, retention rules: <https://help.brevo.com/hc/en-us/articles/4415743225746>, <https://help.brevo.com/hc/en-us/articles/360021533839>
- Brevo, DPA in the terms: <https://help.brevo.com/hc/en-us/articles/15403782599570>, <https://www.brevo.com/legal/termsofuse/>
- Apple, Private Email Relay: <https://developer.apple.com/help/account/configure-app-capabilities/configure-private-email-relay-service/>
