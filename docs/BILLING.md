# Billing runbook

How Altu Draw Plus is sold on the web (Stripe), what to set up, and how the
server routes behave. The normative description of tables, functions and
rules is `docs/billing-contract.md`; this file is the operating manual.

Nothing here has been run against a real Stripe account yet. The code is
written against Stripe's documented REST API and tested against a fake of it
(`web/src/server/stripe/fakes.ts`). The section "Before launch" lists what to
verify once an account exists, and "Assumptions about Stripe" lists every
point where the code relies on documented behaviour that has not been seen
live.

## Overview

| | |
|---|---|
| Plans | Monthly 49 kr. Yearly 349 kr with a 7-day free trial. |
| Trial | Yearly only, and only for an account that has never had a subscription row (any source). |
| Prices | Consumer prices, VAT included (`tax_behavior=inclusive`). |
| Seller on the web | **Managed Payments on** (`STRIPE_MANAGED_PAYMENTS=1`): Link (Stripe) is the merchant of record. **Off**: Altu sells through plain Stripe (the fallback). |
| Self-hosted copies | Billing off (`app_config.billing_enabled = false`, the default). Without the keys every route below answers 404. |

The routes handle identifiers only: user ids, Stripe ids, statuses and dates.
No note, image or export passes through them
(`web/src/server/no-content.test.ts` keeps it so). Email addresses are sent
to Stripe when a customer is created and used to send two emails; they are
not stored in our tables and not logged.

## What to create in Stripe

Do all of it in test mode first, then repeat in live mode.

### 1. Product and prices

One product, "Altu Draw Plus", with two recurring prices:

| Price | Currency | Amount | Interval | Tax behaviour | Goes into |
|---|---|---|---|---|---|
| Monthly | SEK | 49.00 | month | **Inclusive** | `STRIPE_PRICE_MONTHLY` |
| Yearly | SEK | 349.00 | year | **Inclusive** | `STRIPE_PRICE_YEARLY` |

`tax_behavior=inclusive` is what makes 49 kr and 349 kr the amounts the
customer pays, VAT included. It cannot be changed on a price afterwards;
create a new price instead.

Do not put the trial on the price. The server asks for it per checkout
(`subscription_data[trial_period_days]=7`) only when the account is entitled
to one.

With Managed Payments the product also needs a tax code that Managed
Payments accepts for digital services (choose the SaaS / digital-service code
Stripe offers when enabling it).

### 2. Managed Payments

Enable Managed Payments in the Dashboard and set `STRIPE_MANAGED_PAYMENTS=1`.
What it changes:

- The Checkout Session is created with `managed_payments[enabled]=true`.
  Link (Stripe) is the seller: it calculates and remits VAT, sends receipts
  and handles refunds, disputes and the right of withdrawal.
- `POST /api/billing/stripe/withdraw` and `/api/billing/renewal-reminders`
  answer 404, and checkout does not ask for or store the "start right away"
  consent.
- The web client shows the Link texts (`NEXT_PUBLIC_STRIPE_MANAGED` is
  derived from the same variable in `web/next.config.ts`).

If the account's Managed Payments is still a preview feature that needs a
version header, set `STRIPE_API_VERSION` to the value Stripe documents for it
(for example `2025-09-30.clover; managed_payments_preview=v1`).

### 3. Customer Portal

Settings → Billing → Customer portal:

- **Cancel subscriptions: on**, at the end of the billing period, no
  proration. (Cancelling keeps Plus until the period ends; the row then
  shows `will_renew = false`.)
- **Update payment method: on.**
- **Invoice history: on.**
- **Switch plans: off**, unless wanted. If it is turned on, allow only the
  two prices above. The webhook follows a switch on its own (`product_id` is
  taken from the subscription's price).
- **Update email address: off.** The address belongs to the Altu Draw
  account.
- Business information: links to the Terms and the Privacy Policy.

The server opens the portal with a return URL of `/app`; no default return
URL is needed.

### 4. Webhook endpoint

URL: `https://draw.altu.se/api/billing/stripe/webhook`

Events (exactly these; the code's list is `WEBHOOK_EVENTS` in
`web/src/server/stripe/webhook.ts`):

```
checkout.session.completed
customer.subscription.created
customer.subscription.updated
customer.subscription.deleted
customer.subscription.paused
customer.subscription.resumed
customer.subscription.trial_will_end
invoice.paid
invoice.payment_failed
```

Set the endpoint's API version to the pinned one (see `STRIPE_API_VERSION`
below). The signing secret (`whsec_…`) goes into `STRIPE_WEBHOOK_SECRET`.
Any other event type is acknowledged with 200 and ignored.

### 5. Restricted API key

Create a restricted key (`rk_live_…`) for `STRIPE_SECRET_KEY` rather than
using the full secret key:

| Resource | Permission | Used by |
|---|---|---|
| Customers | Write | checkout (creates the customer) |
| Checkout Sessions | Write | checkout |
| Customer portal (Billing portal sessions) | Write | portal |
| Subscriptions | Write | webhook and reminders read; withdraw and account deletion cancel |
| Invoices | Read | withdraw (the latest invoice and its payment) |
| Refunds | Write | withdraw (plain Stripe only) |
| Prices, Products | Read | read as part of a subscription |
| PaymentIntents, Charges | Read | needed by Stripe to create a refund |

Everything else: none. With Managed Payments on, Refunds can be "none".

## Environment variables

Set on the web deployment (Vercel: Project → Settings → Environment
Variables, Production; never prefixed `NEXT_PUBLIC_`). Each route answers 404
when a variable it needs is missing, checked on every request.

| Name | Where it comes from | Needed for |
|---|---|---|
| `SUPABASE_SERVICE_ROLE_KEY` | Supabase → API settings | every server route |
| `SUPABASE_URL` (optional) | Supabase address as the server reaches it; defaults to `NEXT_PUBLIC_SUPABASE_URL` | every server route |
| `STRIPE_SECRET_KEY` | Stripe → Developers → API keys (the restricted key) | checkout, portal, webhook, withdraw, reminders |
| `STRIPE_WEBHOOK_SECRET` | Stripe → Webhooks → the endpoint's signing secret | webhook |
| `STRIPE_PRICE_MONTHLY` | the monthly price id (`price_…`) | checkout; webhook (maps it to `se.altu.draw.plus.monthly`) |
| `STRIPE_PRICE_YEARLY` | the yearly price id (`price_…`) | checkout; webhook (maps it to `se.altu.draw.plus.yearly`); reminders |
| `STRIPE_MANAGED_PAYMENTS` | `1` when Managed Payments is on; unset for plain Stripe | checkout; turns withdraw and reminders off |
| `STRIPE_API_VERSION` (optional) | overrides the pinned `Stripe-Version` (`2025-09-30.clover`) | all Stripe calls |
| `CRON_SECRET` | a long random string; Vercel Cron sends it as `Authorization: Bearer …` | reminders (and the maintenance route) |
| `SMTP_HOST` | the mail provider (EU provider, checklist D7) | withdraw, reminders |
| `SMTP_PORT` | default 587 (STARTTLS, required); 465 means TLS from the start | withdraw, reminders |
| `SMTP_USER`, `SMTP_PASS` | the mail provider; both or neither | withdraw, reminders |
| `MAIL_FROM` | the sender, e.g. `Altu Draw <no-reply@altu.se>` (SPF/DKIM/DMARC on the domain) | withdraw, reminders |
| `SITE_URL` (optional) | the public address, e.g. `https://draw.altu.se`; used for the link in the renewal reminder, else the request's own origin | reminders |

Billing is switched on in the database, not by a variable:
`update app_config set billing_enabled = true;`

The free plan's limits are in the same row: `free_max_canvases` (3) and
`free_max_bytes` (null: no limit on pictures, and no text in the app speaks
of one). **Do not set `free_max_bytes` for the hosted service without first updating terms §3 (lapse paragraph) and the pre-purchase/landing text, per ALTU DRAW LAWYER.** The same warning is the column's comment in the database.

When a subscription ends and the account has more boards than
`free_max_canvases`, the most recently edited ones stay editable and the
rest become read-only (`docs/billing-contract.md`, "Read-only canvases").
The database applies this itself on every change of `subscriptions`, so the
webhook and notification routes need no extra call; the daily maintenance
route runs `apply_plan_locks()` for accounts whose period ran out without
any event.

## Routes

All run on the Node runtime in `arn1`, are never cached, take and answer
JSON, and report errors as `{ "error": "<code>" }`. "Bearer" means
`Authorization: Bearer <Supabase access token>`. A route that is not
configured answers a bare 404 (`Not found`, no JSON). Anything unexpected is
500 `server_error`.

| Path | Method | Auth | Request | Response | Errors |
|---|---|---|---|---|---|
| `/api/billing/stripe/checkout` | POST | Bearer | `{ plan: "monthly" \| "yearly", lang?: "en" \| "sv", immediate_start?: boolean, withdrawal_info_version?: string }` | `{ url }` (Stripe Checkout) | 401 `unauthorized` · 400 `bad_request` (no valid plan) · 409 `billing_disabled` · 409 `already_entitled` (any source) · 409 `subscription_exists` (a Stripe subscription in payment retry: use the portal) · 400 `consent_required` (plain Stripe without `immediate_start: true`) · 409 `withdrawal_info_outdated` (plain Stripe: the client states a `withdrawal_info_version` other than the server's; reload) |
| `/api/billing/stripe/portal` | POST | Bearer | `{ lang?: "en" \| "sv" }` | `{ url }` (Customer Portal, returns to `/app`) | 401 `unauthorized` · 404 `no_customer` |
| `/api/billing/stripe/webhook` | POST | `Stripe-Signature` | Stripe's event, raw body | `{ received: true }`, with `duplicate: true` for a redelivery already handled, `ignored: true` for an event type or object that is not ours | 400 `bad_signature` · 400 `bad_request` · 500 `processing_failed` (Stripe retries) |
| `/api/billing/stripe/withdraw` (plain Stripe only) | POST | Bearer | step 1: `{}` or `{ confirm: false }` · step 2: `{ confirm: true, email, lang?: "en" \| "sv" }` | step 1: `{ eligible, subscription_started_at, deadline, last_day, email }` (`last_day`: `YYYY-MM-DD`, the last day of the period in Swedish time, the date to show; `deadline`: the instant that day ends, exclusive) · step 2: `{ withdrawn: true, received_at, refunded_amount, currency, refund_pending, receipt_sent }` | 401 `unauthorized` · 404 `no_subscription` · 409 `already_withdrawn` · 409 `too_late` · 400 `email_mismatch` |
| `/api/billing/renewal-reminders` (plain Stripe only) | GET, POST | `Authorization: Bearer $CRON_SECRET` | none | `{ checked, sent, already_sent, skipped, failed }`; status 500 when `failed > 0` | 401 `unauthorized` |

Notes:

- `refunded_amount` is in the currency's smallest unit (öre): 4900 is 49 kr.
- Checkout success and cancel URLs are `/app?checkout=success` and
  `/app?checkout=cancelled` on the origin the request came to.
- The Checkout Session carries `client_reference_id` = the user id, and the
  subscription `metadata.user_id` = the user id. That metadata is how the
  webhook ties a subscription to an account.

### What the webhook does

1. Verifies the signature over the raw body (`t=…,v1=…`; HMAC-SHA256 of
   `{t}.{body}` with the endpoint secret; constant-time comparison; five
   minutes' tolerance; any of several `v1` values may match).
2. Notes the event id in `billing_events`. An id that was already handled to
   the end is acknowledged and nothing happens.
3. Fetches the subscription from Stripe. Nothing in the event's own snapshot
   is used, except a checkout's `client_reference_id` when the subscription
   has no `metadata.user_id`.
4. Upserts the `subscriptions` row (`source = 'stripe'`,
   `external_id` = the subscription id):

   | Stripe status | Our status |
   |---|---|
   | `trialing`, `active` | `active` |
   | `past_due`, `unpaid` | `billing_retry` |
   | `canceled`, `incomplete_expired`, `paused` | `expired` (stays `revoked` if the contract was withdrawn) |
   | `incomplete` (or unknown) | not stored |

   `will_renew` = not `cancel_at_period_end` and status `trialing`/`active`.
   `current_period_end` from the subscription, or from its first item on
   newer API versions. `environment` = `production` in live mode, `test`
   otherwise. `product_id` = `se.altu.draw.plus.monthly` /
   `se.altu.draw.plus.yearly` by price; an unknown price is stored as its
   price id.
5. Marks the event processed, with an extract of ids, status and dates. The
   payload itself is never stored or logged. If anything failed, the event
   stays unprocessed and the answer is 500, so Stripe delivers it again.

A subscription Stripe no longer has, one without a findable account, and one
whose account has been deleted are acknowledged and skipped (the extract says
which).

## Cron

Vercel Cron calls with GET and `Authorization: Bearer $CRON_SECRET`. The
entry in `web/vercel.json` (daily, 06:23 UTC):

```json
{ "path": "/api/billing/renewal-reminders", "schedule": "23 6 * * *" }
```

Under Managed Payments the route answers 404 and the cron run shows as
failed; remove the entry then, or leave it and ignore it.

Elsewhere (self-hosted or another scheduler):

```
23 6 * * *  curl -fsS -H "Authorization: Bearer $CRON_SECRET" https://draw.altu.se/api/billing/renewal-reminders
```

## The plain-Stripe fallback (Altu as the seller)

With `STRIPE_MANAGED_PAYMENTS` unset, Altu is the seller and owes the
consumer three things itself (engineering checklist B3, B4, B5; Terms §6.3
and Appendix A must then stay in the published terms):

**Consent to start at once (B4).** Checkout refuses without
`immediate_start: true` (the unticked checkbox, text in checklist §H2). When
the session has been created, a `billing_consents` row is stored: kind
`immediate_start`, reference = the Checkout Session id, with the time.
When the checkout completes, the webhook (`checkout.session.completed`)
stores the Stripe subscription id on the rows of that session
(`stripe_subscription_id`); a withdrawal row has it from the start.

**Proof that the withdrawal information was shown.** In the same statement
a second row is stored for every checkout: kind `withdrawal_info`, the same
reference and time, `version` = `WITHDRAWAL_INFO_VERSION`
(`web/src/server/stripe/withdrawal-info.ts`, the one place it is defined)
and `details` = `{ lang, plan, surface: "web_checkout", confirmed_by_client }`.
`lang` is the language the client stated (null if none). The client should
send the version it showed as `withdrawal_info_version`; then
`confirmed_by_client` is true, and a version other than the server's is
refused with 409 `withdrawal_info_outdated` (an old tab; reload). The
version string is supplied by the legal owner of the texts (today
`"2026-12-02"`): engineering does not invent one. Change the
constant whenever the information shown before purchase, or the withdrawal
terms it points to, changes in substance, and keep the old texts findable
by version (git history). This row matters because information that was
not given extends the withdrawal period by up to twelve months; the code
does not apply such an extension, it only keeps the evidence.

**Withdrawal function (B3).** `POST /api/billing/stripe/withdraw`:

- Open for 14 days, counted as Regulation (EEC, Euratom) No 1182/71
  prescribes, on the Swedish calendar (`Europe/Stockholm`, so summer time is
  followed): the day the subscription started is not counted (the trial
  start counts as the start), day 1 is the day after, and the period ends at
  24:00 on day 14. If day 14 is a Saturday, a Sunday or a Swedish public
  holiday, it ends at 24:00 on the next working day instead. Midsummer Eve,
  Christmas Eve and New Year's Eve count as holidays here. The holidays are
  computed (`web/src/server/stripe/holidays.ts`), not listed by hand.
- 24:00 is held as the instant the following Swedish day begins, and is
  exclusive: a withdrawal received one millisecond before it is in time, one
  received at it is refused (`too_late`). Step 1 answers that instant as
  `deadline` and the last day itself as `last_day` (`YYYY-MM-DD`); show
  `last_day` ("you can withdraw until …"), not `deadline` formatted in the
  browser's time zone.
- Step 1 tells the client what to show; step 2 needs `confirm: true` and the
  account's own email address typed in.
- Then, in this order: the declaration is stored (`billing_consents`, kind
  `withdrawal`, reference = subscription id, with the time received); the
  subscription is cancelled at once in Stripe (no final invoice, no Stripe
  proration); the latest paid invoice's payment is refunded; the row becomes
  `revoked`; the receipt is emailed, stating the date and time received
  (subject "Vi har tagit emot att du ångrar avtalet" / "We received your
  withdrawal").
- Refund: in full, unless an `immediate_start` consent was given before this
  subscription started; then the days used are kept, counted as completed
  days of the paid period (`amount × used days / days in period`, rounded to
  the nearest öre). During a free trial nothing was paid and nothing is
  refunded.
- If Stripe refuses the refund, the withdrawal still stands: the answer has
  `refund_pending: true`, the receipt promises the refund within 14 days,
  and the log has a line `withdrawal of sub_…: refund of … NOT made, refund
  it by hand`. Refund it in the Dashboard. Likewise `receipt_sent: false`
  and a log line `receipt NOT sent, send it by hand` when the mail server
  refused.
- If the request failed half-way (500), asking again finishes it: the first
  time received is kept and the refund is not made twice.

**Yearly renewal reminder (B5).** The cron route emails every active,
renewing yearly Stripe subscription whose renewal is 30 to 37 days away,
once per period (`billing_events`: source `internal`, id
`renewal-reminder:{subscription}:{period end, unix seconds}`). Running daily,
a subscription is normally reminded 36 to 37 days ahead; the lower bound only
matters after an outage. The subscription is re-read from Stripe before
sending (status, cancellation, price). The address is read from Supabase Auth
at that moment and is not stored. Language: Swedish, unless the account's
`user_metadata` has `lang`, `locale` or `language` starting with `en`.
Subjects: "Din årsprenumeration på Altu Draw förnyas den {date}" / "Your
Altu Draw yearly subscription renews on {date}". A reminder that could not be
sent is tried again on the next run.

## Testing locally

No Stripe account, no network:

```
pnpm --filter altu-canvas exec vitest run src/server
```

- `web/src/server/stripe/fakes.ts` has `fakeStripe()` (the endpoints the code
  calls: customers, checkout sessions, portal sessions, subscriptions
  retrieve and cancel, invoices, refunds; it checks the key, the
  `Stripe-Version` header, the form encoding and unknown parameters, replays
  idempotency keys, and records every request) and `fakeDb()` (the billing
  tables, `is_entitled`, and the two Auth calls). `world()` wires both to a
  movable clock and a mail outbox.
- The handlers (`handleCheckout`, `handlePortal`, `handleWebhook`,
  `handleWithdraw`, `handleRenewalReminders`) take a `Request` and their
  dependencies, so a test calls them directly. The route files only pass the
  live dependencies.
- To deliver a hand-made event to a running dev server, sign it with
  `signStripePayload(body, secret, Date.now())` from
  `web/src/server/stripe/signature.ts` and send the result as
  `Stripe-Signature`.
- After a build, `node web/scripts/check-bundle-secrets.mjs` fails if a
  client bundle names a server secret.

## Before launch

Once a Stripe account exists, in test mode:

1. Create the product, prices, portal configuration, restricted key and
   webhook endpoint as above; set the variables on a preview deployment.
2. `stripe listen --forward-to localhost:3000/api/billing/stripe/webhook`
   (use the `whsec_…` it prints as `STRIPE_WEBHOOK_SECRET`), then go through
   checkout with a test card for: monthly; yearly with trial; yearly without
   trial (an account with an old row). Check the `subscriptions` row after
   each.
3. `stripe events resend <evt_id>`: the answer has `duplicate: true` and the
   row is untouched. `stripe trigger customer.subscription.updated` (a
   subscription without our metadata): acknowledged, extract says `no_user`.
4. In the portal: cancel (row keeps `active`, `will_renew` false), resume,
   change the card. With a test clock: let a trial convert, let a payment
   fail (`billing_retry`), let the subscription end (`expired`).
5. Check every item under "Assumptions about Stripe" below against what the
   account actually returns.
6. Plain Stripe only: withdraw within 14 days with and without a paid
   invoice; check the refund in the Dashboard and the receipt email. Call the
   reminders route with the cron secret against a test-clock subscription 36
   days from renewal.
7. Run `node web/scripts/check-bundle-secrets.mjs` on the production build.

### Assumptions about Stripe

Written from the documentation; not yet seen against an account.

1. `Stripe-Version: 2025-09-30.clover` is accepted by the account, and
   Managed Payments needs no preview suffix on it.
2. `managed_payments[enabled]=true` is the Checkout Session parameter for
   Managed Payments, and it can be combined with `customer`,
   `client_reference_id`, `subscription_data[metadata]`,
   `subscription_data[trial_period_days]` and `locale`.
3. On this API version the subscription's period is on
   `items.data[0].current_period_start/end` (both places are read).
4. An invoice names its subscription in
   `parent.subscription_details.subscription` (older: `subscription`), and
   its payment in `payments.data[].payment.payment_intent` when retrieved
   with `expand[]=latest_invoice.payments` (older: `payment_intent` /
   `charge`). All are read.
5. `DELETE /v1/subscriptions/{id}` accepts `invoice_now=false` and
   `prorate=false` in a form body.
6. `POST /v1/refunds` with `payment_intent`, `amount`, `reason` and
   `metadata` refunds part of a subscription payment.
7. Subscription `start_date` is when the contract began (trial start
   included).
8. A paused subscription has status `paused`; `customer.subscription.paused`
   and `.resumed` are sent for it.
9. Checkout `locale` accepts `sv` and `en`; the portal session accepts
   `locale` too.
10. The restricted-key permission names in the table above match the
    Dashboard's.

## Apple setup

The iPad app sells Altu Draw Plus through the App Store. The web server learns
about it in two ways: Apple posts **App Store Server Notifications (V2)** to
`/api/billing/apple/notifications`, and the iPad posts the signed transaction
StoreKit gave it to `/api/billing/apple/sync`. Both end in the same
`subscriptions` row (`source = 'apple'`, `external_id` = Apple's
`originalTransactionId`). Everything Apple signs is verified with Apple's own
library (`@apple/app-store-server-library`) against Apple Root CA - G3, which
is embedded in `web/src/server/apple/certs/roots.ts`; nothing is trusted
before that.

Code: `web/src/server/apple/` (`verify.ts`, `entitlement.ts`,
`notifications.ts`, `sync.ts`, `store.ts`, `api.ts`).

### Environment variables

| Variable | Needed | Value |
|---|---|---|
| `APPLE_BUNDLE_ID` | yes | `se.altu.draw` |
| `APPLE_ENVIRONMENT` | yes | `Production` or `Sandbox`. A list, `Production,Sandbox`, accepts both on one deployment (see "Sandbox purchases against production" below). `Xcode` and `LocalTesting` work only outside a production build: data from those is not signed by Apple. |
| `APPLE_APP_ID` | for `Production` | The App Apple ID, `6841857743` |
| `SUPABASE_SERVICE_ROLE_KEY` | yes | The routes write `subscriptions` and `billing_events` |
| `APPLE_ISSUER_ID`, `APPLE_KEY_ID`, `APPLE_PRIVATE_KEY` | optional | App Store Server API credentials. With them, `/apple/sync` asks Apple for the subscription's current status instead of deriving it from the one transaction. `APPLE_PRIVATE_KEY` is the text of the `.p8` file (a single line with `\n` for line breaks is accepted). |
| `APPLE_ONLINE_CHECKS` | optional | `off` skips the certificate revocation check (OCSP, an outgoing request to Apple). Default on. |

Both routes answer 404 until `APPLE_BUNDLE_ID`, `APPLE_ENVIRONMENT`,
`SUPABASE_SERVICE_ROLE_KEY` (and `APPLE_APP_ID` for Production) are set.

### App Store Connect

1. **Subscriptions.** In the app (App Apple ID 6841857743) → Subscriptions,
   subscription group **22653054** holds the two products
   `se.altu.draw.plus.monthly` and `se.altu.draw.plus.yearly`. They must be in
   the same group (a customer holds one of them at a time; yearly ranked above
   monthly so that monthly → yearly is an upgrade).
2. **Billing Grace Period.** Subscriptions → Billing Grace Period → turn on
   (16 days is the usual choice), for production and sandbox. Without it Apple
   never sends the `GRACE_PERIOD` subtype and a failed renewal goes straight
   to `billing_retry` (no access).
3. **Notifications.** App Information → App Store Server Notifications: set
   both the **Production Server URL** and the **Sandbox Server URL** to
   `https://draw.altu.se/api/billing/apple/notifications`, and choose
   **Version 2** for both.
4. **Server API key (optional, recommended).** Users and Access →
   Integrations → In-App Purchase → generate a key. The page shows the
   **Issuer ID** (`APPLE_ISSUER_ID`) and the key's **Key ID**
   (`APPLE_KEY_ID`); the downloaded `.p8` file (one download only) is
   `APPLE_PRIVATE_KEY`. Store it as a secret; never commit it.

### What the app must do

- **Set `appAccountToken` to the Supabase user id** on every purchase:
  `product.purchase(options: [.appAccountToken(UUID(uuidString: userId)!)])`.
  Notifications then find the account by themselves. The user id is already a
  UUID; pass it unchanged (letter case does not matter).
- **Call `/api/billing/apple/sync`** after every successful purchase, after
  "Restore purchases", and for each entry of `Transaction.currentEntitlements`
  at launch while signed in. This is what links a purchase that carries no
  token (bought from the App Store product page, an offer code, a restore on a
  new account) and it gives the app an immediate answer without waiting for a
  notification.
- Finish the transaction (`transaction.finish()`) whatever sync answers; show
  the 409 to the user (see below).

### How the iPad app does it

Code: `ios/Canvas/Settings/` (`PurchaseStore`, `Storefront`, `PaywallView`,
`SettingsView`), `ios/CanvasEngine/Sources/CanvasStore/Plan.swift` (what the
plan means for the screen, unit-tested) and `Api.swift` (the web server's
routes).

- **Products.** `se.altu.draw.plus.yearly` and `se.altu.draw.plus.monthly`
  of the subscription group "Altu Draw Plus", loaded with StoreKit 2
  (`Product.products`). The paywall shows the App Store's price for the
  customer's storefront — the app has no price of its own — in the web's
  wording: the price per period, for the yearly plan also per month, the
  trial's length and the price after it, "Renews automatically until you
  cancel…", what happens after cancelling, links to the Terms and the Privacy
  Policy, and **Restore purchases** (guideline 3.1.2). The free trial is
  offered when StoreKit says this Apple Account is eligible
  (`isEligibleForIntroOffer`); the web goes by `trial_eligible` of the Altu
  account, since Stripe has no such answer.
- **Buying.** `product.purchase(confirmIn:options:)` with `appAccountToken`
  set to the user id. The signed transaction, and the signed renewal info
  when StoreKit has it, go to `/api/billing/apple/sync`; the transaction is
  finished whatever the answer. Then the app reads `get_billing_state()`:
  **the server decides who has Plus, never the device.** A purchase that
  waits for approval (Ask to Buy) says so and arrives later through
  `Transaction.updates`, which the app listens to from launch.
- **Linking without a tap.** `Transaction.currentEntitlements` is handed to
  the route when an account is opened on the device, and again when the app
  comes to the front while the account has no Plus (the server was
  unreachable after a purchase). With `billing_enabled = false` nothing is
  handed over and nothing is for sale.
- **Restore purchases** runs `AppStore.sync()` and hands over the
  entitlements. 409 `belongs_to_another_account` is shown as "This Apple
  Account's subscription belongs to another Altu Draw account…".
- **Who sold it decides what Settings → Subscription offers.** Apple:
  "Manage subscription" opens Apple's list over the app
  (`AppStore.showManageSubscriptions`), and "Withdraw from contract" opens
  `reportaproblem.apple.com`; the web's withdrawal route is never offered
  for an App Store purchase. Bought on the web (Link, or the operator): the
  plan, the seller and the date are shown, with a sentence saying it is
  managed on the web, at the host of `WEB_URL` — as text, not a link, and no
  purchase is offered (guideline 3.1.1: nothing in the app leads to a
  checkout elsewhere). For a subscription the operator sold directly, the
  statutory "Withdraw from contract here" function works in the app too
  (`/api/billing/stripe/withdraw`). `STRIPE_MANAGED` in the app's build
  configuration must say the same as `STRIPE_MANAGED_PAYMENTS` on the web
  deployment: it decides which seller's name is shown for a web purchase.
- **Build configuration.** `WEB_URL` names the web server whose routes the
  app calls (`ios/Config.xcconfig` for Debug: the second local dev server on
  :3011; `ios/Config.release.xcconfig` for Release: `https://draw.altu.se`).
  Empty: purchases and account deletion say "This isn't available here right
  now."

**Testing on the simulator.** `ios/StoreKit/AltuDrawPlus.storekit` holds the
two products (349 kr with a one-week free trial, 49 kr; storefront SWE) and
is the scheme's StoreKit configuration for a run from Xcode. `node
ios/e2e-plan.mjs` runs `PlanTwinTests` and `PurchaseTests` against the local
stack and a web server that accepts StoreKit-test transactions:

```sh
cd web/e2e && APPLE_BUNDLE_ID=se.altu.draw APPLE_ENVIRONMENT=Xcode node server.mjs   # :3011
node ios/e2e-plan.mjs
```

In those tests the App Store is `ios/Canvas/Debug/TestStorefront.swift`
(Debug builds, only when the test asks): under `xcodebuild` the simulator's
`storekitd` refuses StoreKit's own test session for the app ("not installed
for development", Xcode 26.6 / iOS 26.5), and without one the simulator
fetches the real products from Apple. The stand-in reads prices and the
trial from the same `.storekit` file and makes transactions in the form
StoreKit testing in Xcode gives them (environment `Xcode`, not signed),
which the web server verifies and records as it does a real one. So the
tests cover the paywall, the app's handling of every outcome, the route, the
`subscriptions` row and `get_billing_state` end to end; **StoreKit itself,
Apple's signature and Apple's notifications are only checked with a sandbox
account on a device** ("Verify before launch" below and
`ios/REAL-DEVICE-CHECKLIST.md`).

### Sending a TEST notification

With the Server API key in place, from `web/` (sandbox shown; use
`Environment.PRODUCTION` for the production URL):

```sh
node --input-type=module -e '
import lib from "@apple/app-store-server-library";
const { AppStoreServerAPIClient, Environment } = lib;
const client = new AppStoreServerAPIClient(process.env.APPLE_PRIVATE_KEY.replace(/\\n/g, "\n"),
  process.env.APPLE_KEY_ID, process.env.APPLE_ISSUER_ID, "se.altu.draw", Environment.SANDBOX);
const { testNotificationToken } = await client.requestTestNotification();
await new Promise((r) => setTimeout(r, 5000));
console.log(JSON.stringify(await client.getTestNotificationStatus(testNotificationToken), null, 2));'
```

The second call shows what Apple received from the server
(`sendAttempts[].sendAttemptResult` should be `SUCCESS`). On our side a row
appears in `billing_events` with `source = 'apple'`, `type = 'TEST'`,
`processed_at` set; no `subscriptions` row is touched.

### `POST /api/billing/apple/notifications`

Called by Apple only. Body `{ "signedPayload": "<JWS>" }`.

| Answer | When |
|---|---|
| `200 { "applied": true }` | Verified and written to the row |
| `200 { "acknowledged": true }` | Verified; nothing to change (`TEST`, a non-subscription product, …) |
| `200 { "duplicate": true }` | Same `notificationUUID` handled before |
| `200 { "stale": true }` | Signed before a notification already applied to the same purchase |
| `200 { "ignored": "not_for_this_deployment" }` | Another bundle id, or an environment not in `APPLE_ENVIRONMENT` |
| `400 { "error": "invalid_signature" }` / `invalid_request` | Not a notification signed by Apple |
| `500 { "error": "processing_failed" }` / `verification_unavailable` | The database failed, or the revocation check did not answer |
| `404` | Not configured |

Apple sends again after any answer that is not 2xx (in production up to five
more times over about three days; check Apple's documentation for the exact
schedule), so 400 and 500 are both safe:
a real notification refused through a fault of ours comes back after the fix.

What each type does to the row:

| Notification (subtype) | Row |
|---|---|
| `SUBSCRIBED` (`INITIAL_BUY`, `RESUBSCRIBE`), `DID_RENEW` (also `BILLING_RECOVERY`) | `active`, `current_period_end` = `expiresDate` |
| `DID_CHANGE_RENEWAL_STATUS` | `will_renew` only |
| `DID_FAIL_TO_RENEW` (`GRACE_PERIOD`) | `grace`, `current_period_end` = `gracePeriodExpiresDate` |
| `DID_FAIL_TO_RENEW` (none), `GRACE_PERIOD_EXPIRED` | `billing_retry` |
| `EXPIRED` (any subtype) | `expired` |
| `REFUND`, `REVOKE` | `revoked`. A `REFUND` of an earlier period than the one the row shows as running is acknowledged only. |
| `REFUND_REVERSED` | `active` again if `expiresDate` is still ahead, else `expired` (only if the row was `revoked`) |
| `DID_CHANGE_RENEWAL_PREF`, `OFFER_REDEEMED`, `PRICE_INCREASE`, `RENEWAL_EXTENDED`, `RENEWAL_EXTENSION`, `CONSUMPTION_REQUEST`, `REFUND_DECLINED`, `ONE_TIME_CHARGE`, `TEST`, unknown types | Status kept. When the transaction shows a paid period later than the row's (an upgrade, an extended renewal date), `product_id` and `current_period_end` follow it. |

`will_renew` is `autoRenewStatus === 1`. `environment` is stored lower-cased.

**Whose row it is.** The account already on the row always stays: a
notification never moves a purchase to another account. Otherwise the account
named by `appAccountToken`, when that is the id of an existing account.
Otherwise `user_id` stays null until `/apple/sync` links it.

**Idempotent, and safe out of order.** Each notification is recorded in
`billing_events` under its `notificationUUID` before it is handled and marked
when done; a redelivery of a finished one does nothing, a redelivery of an
unfinished one is handled in full. The stored extract holds Apple's
`signedDate`; a notification signed earlier than the newest one already
applied to the same purchase changes nothing. (Events are kept 30 days; Apple
retries for three.) The extract holds ids, the status and dates only: no
signed payload, no user id, no email.

### `POST /api/billing/apple/sync`

For the iPad. `Authorization: Bearer <Supabase access token>`.

```json
{ "signedTransaction": "<Transaction.jwsRepresentation / VerificationResult.jwsRepresentation>",
  "signedRenewalInfo": "<optional: Product.SubscriptionInfo.RenewalInfo JWS for the same purchase>" }
```

`200`:

```json
{ "entitled": true, "status": "active", "product_id": "se.altu.draw.plus.yearly",
  "period_end": "2027-12-02T10:00:00.000Z", "will_renew": true }
```

`entitled` is true for `active` and `grace` (until `period_end`, plus the same
one day of slack as `is_entitled`). An expired or refunded purchase is linked
too and answers `entitled: false`. The call is safe to repeat.

| Answer | When | What the app does |
|---|---|---|
| `400 invalid_request` | No `signedTransaction` | A bug in the app |
| `400 invalid_transaction` | Not signed by Apple, another bundle id, an environment this deployment does not accept, or renewal info of another purchase | Do not retry |
| `400 not_a_subscription` | A transaction of another product type | Ignore |
| `401 unauthorized` | No valid session | Sign in again |
| `409 belongs_to_another_account` | The purchase is linked to another account, or was bought for another existing account (`appAccountToken`). Nothing changed. | Tell the user this Apple ID's subscription belongs to another Altu account |
| `503 verification_unavailable` | The revocation check did not answer | Retry later |
| `500 sync_failed` | Database failure | Retry later |
| `404` | Apple billing not configured (a self-hosted copy) | Treat as "no billing" |

Status: with the Server API credentials set, Apple is asked
(`Get All Subscription Statuses`) and its answer is used, including grace
period and billing retry. Without them, or when Apple does not answer, the
transaction decides: `revoked` with a `revocationDate`, `active` until
`expiresDate`, `expired` after; a row that a newer notification already set,
or that is in `grace`/`billing_retry`, keeps its state and only gets linked.
Send `signedRenewalInfo` when the app has it, so `will_renew` is right at once
(without it a new purchase is assumed to renew until a notification says
otherwise).

### Sandbox purchases against production

TestFlight builds and **App Review** buy in the sandbox while talking to the
production server. With `APPLE_ENVIRONMENT=Production` those purchases are
refused (`sync` answers 400, notifications are ignored) and the reviewer
never gets Plus. Before submitting for review, decide between:

- `APPLE_ENVIRONMENT=Production,Sandbox` on production: sandbox purchases
  work and are stored with `environment = 'sandbox'`. Anyone with a TestFlight
  build or a sandbox Apple account then gets Plus without paying; or
- pointing review/TestFlight builds at a separate deployment with
  `APPLE_ENVIRONMENT=Sandbox`.

### Verify before launch (a real sandbox purchase)

Nothing here has run against Apple yet; the tests use a self-made certificate
chain. With a sandbox Apple account, on a deployment with
`APPLE_ENVIRONMENT=Sandbox`:

1. Send a TEST notification (above): `SUCCESS`, and a `TEST` row in
   `billing_events`. This proves the URL, the real certificate chain, the
   revocation check from the server's network, and the bundle id.
2. Buy monthly in the app. Expect a `SUBSCRIBED` event with
   `extract.linked = true` (the token reached Apple and came back), a
   `subscriptions` row for the signed-in user, and `/apple/sync` answering
   `entitled: true`. Check that `get_billing_state()` unlocks the app.
3. Let it renew (sandbox: every few minutes): `DID_RENEW` moves
   `current_period_end`.
4. Turn off auto-renew in the sandbox account's subscription settings:
   `DID_CHANGE_RENEWAL_STATUS` sets `will_renew = false`; at the end
   `EXPIRED` sets `expired` and the app falls back to free.
5. Buy again (`SUBSCRIBED`/`RESUBSCRIBE`), upgrade monthly → yearly
   (`DID_CHANGE_RENEWAL_PREF`/`UPGRADE` plus a new transaction: `product_id`
   becomes yearly).
6. Billing failure (App Store Connect's sandbox tester settings can make
   renewals fail; check Apple's current sandbox documentation for the
   switch), then wait for a renewal:
   `DID_FAIL_TO_RENEW` with `GRACE_PERIOD` → `grace` with a later
   `current_period_end`; then `GRACE_PERIOD_EXPIRED` → `billing_retry`.
7. Request a refund in the sandbox (the app's refund sheet,
   `Transaction.beginRefundRequest`): `REFUND` → `revoked`.
8. Sign in to a second Altu account on the same iPad and restore:
   `/apple/sync` answers 409.
9. Buy without the app setting a token (or redeem an offer code from the App
   Store): the row appears with `user_id` null; opening the app links it.
10. With the Server API key set: `/apple/sync` during a grace period answers
    `status: "grace"`.
11. Look at one `billing_events.extract` by hand: ids, status and dates only.

## Maintenance and account deletion

### `GET|POST /api/maintenance/purge`

The daily clean-up, so that "deleted items are gone after 30 days" also holds
for an account that never opens the app again. Called by a scheduler with
`Authorization: Bearer $CRON_SECRET`; 401 without it, 404 when `CRON_SECRET`
or `SUPABASE_SERVICE_ROLE_KEY` is not set. It handles ids and Storage object
names only, never a board's content.

In this order:

1. **Trash.** `purge_candidates(30)`; for every canvas: check again that it
   is still in the Trash (it may have been restored a moment ago) →
   `unused_board_files(board)` (its files that no other board and no sticker
   of the account uses) → remove those objects through the Storage API →
   hard-delete the `library_nodes` row, which takes the board, its patches and
   file records with it. Then the trashed folders that have no child left.
   Asked again until nothing new is listed, so a folder goes in the same run
   as its last canvas.
2. **Orphans.** `orphan_files()` → remove through the Storage API: objects
   older than an hour that no `board_files` row and no sticker refers to.
3. **Retention.** `prune_operational_data()`: Auth's audit log and
   `billing_events` after 30 days, the deletion log after 35, and the
   consent records of deleted accounts after three years.

Storage objects are only ever removed through the Storage API, never by SQL.

Answer (counts only):

```json
{ "canvases": 2, "folders": 1, "files": 5, "orphans": 0, "errors": 0, "more": false }
```

Work per call is bounded: about 50 seconds, 500 Trash items, 2000 orphans.
`more: true` means a bound stopped it with work left; call again (the next
day's run continues anyway). `errors` counts items that failed and were left
for the next run; the reasons are in the server log (ids and error messages).

**Vercel.** In `web/vercel.json`:

```json
{ "crons": [{ "path": "/api/maintenance/purge", "schedule": "17 3 * * *" }] }
```

Vercel Cron calls with GET and sends `Authorization: Bearer $CRON_SECRET` by
itself once the `CRON_SECRET` environment variable exists in the project.

**Self-hosting.** The same code as a command that talks to Supabase directly
(the web server need not run, no `CRON_SECRET` needed). From the repository,
once a day:

```sh
SUPABASE_URL=http://127.0.0.1:8000 SUPABASE_SERVICE_ROLE_KEY=… \
  pnpm --filter @altu-canvas/tools run purge
```

It prints the counts as one line of JSON, runs again while there is more, and
exits with 1 when something failed. Or, when the web server runs with
`CRON_SECRET` set, call the route:

```sh
curl -fsS -X POST -H "Authorization: Bearer $CRON_SECRET" https://<host>/api/maintenance/purge
```

### `POST /api/account/delete`

Erases the signed-in account (Settings → Account → Delete account on both
clients). `Authorization: Bearer <Supabase access token>`; 404 when
`SUPABASE_SERVICE_ROLE_KEY` is not set.

```json
{ "confirm": true, "acknowledge_apple": false }
```

**Recent re-authentication is required.** Right before calling, the client
sends the user a one-time code by email and verifies it; that gives a session
whose token carries a fresh sign-in time (`amr`). The route accepts a sign-in
time at most 10 minutes old.

| Answer | When |
|---|---|
| `200 { "deleted": true, "apple_subscription_active": false }` | Done. The client clears its local data and signs out. |
| `400 { "error": "confirm_required" }` | `confirm` is not `true` |
| `401 { "error": "unauthorized" }` | No valid session |
| `403 { "error": "reauth_required" }` | The sign-in is older than 10 minutes: verify a new code, call again |
| `409 { "error": "apple_subscription_active" }` | The account has an App Store subscription that is `active` or `grace` and `acknowledge_apple` is not `true`. Show the Apple warning (engineering checklist H4: deleting the account does not stop Apple's billing; cancel in Apple's subscription settings) and call again with `acknowledge_apple: true`. |
| `500 { "error": "deletion_failed", "step": "check" \| "consents" \| "stripe" \| "storage" \| "log" \| "auth" }` | A step failed. Nothing is left half-done in a way that matters: call again and it finishes. |

Steps, in this order, each safe to repeat:

0. **Consent records** (only with `STRIPE_SECRET_KEY`): for every checkout
   session whose `billing_consents` rows name no Stripe subscription yet,
   `GET /v1/checkout/sessions/{id}`; when the session led to a subscription,
   its id is stored on those rows. (The webhook normally did this already.)
1. **Stripe** (only with `STRIPE_SECRET_KEY` and a `billing_customers` row):
   `DELETE /v1/customers/{id}`, which cancels the customer's subscriptions at
   once. "Already gone" counts as done.
2. **Storage:** every object under `files/{user id}/`, through the Storage
   API, listed a page at a time until the folder is empty.
3. **Deletion log:** a row in `account_deletions` (user id and time; no
   email, nothing else).
4. **Auth user:** deleted with the admin API. Every row of the account goes
   with it (library, boards, patches, file records, stickers,
   `subscriptions`, `billing_customers`), and its sessions end. The
   exception is `billing_consents`: the database keeps the rows that name a
   Stripe subscription, **pseudonymised** — `user_id` and the checkout
   session id are removed, `detached_at` is set, and the Stripe subscription
   id is the only identifier left (no email, no account id) — and deletes
   the rows of checkouts that were never completed. The kept rows are the
   operator's evidence of what was shown and agreed to; they are deleted
   three years after the account was (`prune_operational_data()`, migration
   `20261202000700_consent_retention.sql`). An access token already issued stops working for server
   routes at once and reaches no data, since there is none.

The log is written before the user is removed, so there is never a deleted
account without its log row.

What stays afterwards: the `account_deletions` row; `billing_events` extracts
(ids and dates, no user id for Apple) for up to 30 days. An App Store
subscription keeps billing until the user cancels it with Apple; if Apple
later sends a notification for it, a `subscriptions` row is created again
with `user_id` null (transaction id, product and dates only).

### The deletion log

`account_deletions (user_id, deleted_at)` exists for one purpose: a database
backup taken before a deletion still contains the account, so after a restore
the accounts in the log must be deleted again. `selfhost/reapply-erasures.sh`
does that (the restore script runs it), from the table and from the copy
`backup.sh` keeps outside the database. Rows are deleted after **35 days** by
`prune_operational_data()` (the daily purge above, and `pg_cron` where
available). Backups must therefore not be kept longer than 35 days: a backup
that could bring an account back must never be older than its log row. The table has row-level
security on and no grants to clients.
