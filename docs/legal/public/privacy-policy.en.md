---
title: Privacy Policy
product: Altu Draw
language: en
version: "1.2"
last_updated: 2026-12-03
path: /privacy
translation: privacy-policy.sv.md
---

<!--
EDITOR NOTES (HTML comments are not shown on the page; remove before publishing)
- Status: AI-drafted, not yet reviewed by a Swedish-qualified lawyer. See docs/legal/README.md.
- https://draw.altu.se = public web address, not decided yet.
- Sections marked "DECIDE" must be settled before publishing.
-->

# Privacy Policy

**Altu Draw** · Version 1.2 · Last updated 3 December 2026

This policy explains what personal data Altu Draw handles, why, and what
rights you have. It covers the Altu Draw app for iPad (from the App
Store) and the web app at https://draw.altu.se.

**In short**

- You sign in with your email address. We store that address, your notes
  and the images you add, and whether you have a subscription.
- We use your data only to run Altu Draw for you. We do not sell it, show
  ads, track you across apps or websites, or use analytics tools.
- Altu Draw has no AI features. We do not analyse your notes or use them to
  train AI.
- You can export your notes and delete your account yourself, in the app.
- Your account, notes and files are stored with our database host,
  Supabase, in its Stockholm data centre (EU).

## 1. Who is responsible

The controller of your personal data is **Altu Group AB**, Swedish
company registration number 559546-5823, Kungsgatan 4, 411 19 Göteborg,
Sweden ("Altu", "we").

Contact for privacy questions and requests: **gustav.brochmann@altu.se**.
We have not appointed a data protection officer; this address reaches the
person responsible for data protection at Altu.

**Self-hosted copies are not ours.** Altu Draw is open-source software.
Anyone may run their own copy on their own server. If you use a copy that
someone else runs (for example your school's or a friend's server), that
operator is responsible for your data, not Altu, and this policy does not
apply. Our service is the App Store app and the web app at https://draw.altu.se.

## 2. What we collect, why, and on what legal basis

| What | Examples | Why | Legal basis (GDPR) | How long |
|---|---|---|---|---|
| **Account** | Email address, account ID, when the account was created, when you last signed in | To create your account, send you sign-in codes and keep your notes tied to you | Contract (art. 6(1)(b)) | Until you delete your account |
| **Your content** | Boards (drawings, text, formulas), folder and canvas names, stickers, images and PDF pages you import; with each edit, a sequence number and a random ID for the sign-in session that made it, so edits from different devices can be merged | To store your notes and keep them in step between your devices | Contract (art. 6(1)(b)) | Until you delete it or your account (see section 5) |
| **Subscription** | Whether you subscribe, plan, status, renewal or end date, where you bought it (Apple or web), the purchase or subscription ID, and for web purchases the payment provider's customer ID | To give you the features you paid for, and to handle cancellations, refunds and withdrawals | Contract (art. 6(1)(b)) | While your account exists; see section 5 for records we must keep |
| **Security logs** | IP address, device/browser type, time of sign-in and of requests to our server | To keep the service secure, stop abuse and fix faults | Legitimate interest in a secure, working service (art. 6(1)(f)) | 30 days |
| **Messages to us** | Your email to support, and what you tell us | To answer you | Contract (art. 6(1)(b)) or legitimate interest in answering questions (art. 6(1)(f)) | Up to 24 months after the matter is closed |
| **Requests and legal records** | Your privacy requests, withdrawal or complaint notices, and our replies; for web purchases, a record that you were shown the withdrawal information and whether you asked for the subscription to start immediately (kept without your email address, also after account deletion) | To show that we handled them as the law requires | Legal obligation (art. 6(1)(c)) and legitimate interest in defending legal claims (art. 6(1)(f)) | Up to 3 years; bookkeeping records 7 years |

We need your email address to provide an account. Without it you cannot
use the hosted service.

**What we do not collect:** your name (unless you write it to us), phone
number, location, contacts, advertising IDs or device IDs. We do not use
analytics, advertising or crash-reporting tools in the apps or on the
website.

### Sensitive content in your notes

Your notes are yours. They may contain anything you choose to write or
import, including information about health, beliefs or other people. We
do not look at, scan or analyse your content; we only store it and send it
back to your devices. Please think about whether you need to store very
sensitive information, and about other people's privacy when you write
about them.

Your content is protected by access rules so that only your account can
read it, and it is encrypted in transit. It is **not end-to-end
encrypted**: a small number of Altu staff who administer the service, and
our database host's staff when needed to keep the database running, can
technically access stored data. They do so only when needed to run the
service, fix a fault or meet a legal obligation, and never to read your
notes for any other reason. Stored data is encrypted on our host's
disks.

## 3. Payments

We never see or store your card details.

- **In the App Store app**, subscriptions are sold by **Apple**. Apple
  handles payment, billing, renewals, refunds and cancellation, and
  processes your data under Apple's own privacy policy
  (apple.com/legal/privacy) as an independent controller. Apple tells us
  that a subscription exists and its status, not who you are.
<!-- IF !altu-seller -->
- **On the web**, subscriptions are sold through **Link**, part of
  **Stripe** ("Sold through Link"). Stripe/Link is the seller, handles
  payment, tax, receipts, refunds and cancellation, and processes your
  payment data as an independent controller under the Stripe Privacy
  Policy (stripe.com/privacy). We receive your subscription status, a
  customer ID and the email address you used at checkout, so we can link
  the purchase to your account.
<!-- ENDIF -->

<!-- IF altu-seller -->
- On the web, Altu sells the subscription and uses Stripe as payment
  processor. Stripe processes payment data on our behalf, and for its own
  fraud-prevention and legal obligations as an independent controller
  (stripe.com/privacy). We keep receipts and bookkeeping records for 7
  years as Swedish law requires.
<!-- ENDIF -->

## 4. Who else gets your data

We do not sell or rent your data, and we do not share it for marketing.
We share it only with:

| Recipient | Role | What | Where |
|---|---|---|---|
| Supabase Inc. | Processor (database host) | Your account, notes, images, stickers, subscription status and security logs; sign-in | Stored in Stockholm, Sweden (EU); Supabase is a US company |
| {{EMAIL_PROVIDER}} | Processor (sends sign-in codes for us) | Your email address and the code | EU/EEA |
| Vercel Inc. | Processor (hosts the website and web app at draw.altu.se, and our payment-notification endpoint) | Requests to the website, including IP address and browser type; subscription status messages; account deletion and the daily clean-up of the Trash (account and item IDs and file names, not their content). Your notes, images and exports do not pass through Vercel: the apps exchange them directly with our database host | US company; our server functions run in Stockholm; pages are delivered from Vercel's worldwide network |
| Apple | Independent controller | App Store purchases (see section 3) | Apple's terms |
| Stripe / Link | Independent controller (seller on the web) | Web purchases (see section 3) | EU and USA |
| Authorities, courts | — | Only when the law requires it | — |

<!-- DECIDE before publishing:
- {{EMAIL_PROVIDER}}: name the chosen EU sending service (e.g. "Amazon Web Services EMEA SARL (Amazon SES, Stockholm region)").
- Vercel chosen 2026-12-02 (Pro plan, functions pinned to arn1). Supabase Cloud: project altu-draw, eu-north-1, Pro plan (created 2026-12-02).
 -->

Processors may use only the data we give them to provide their service to
us, under data processing agreements.

**Transfers outside the EU/EEA.** Some recipients are in the USA. Where
your data goes there, we rely on the EU–US Data Privacy Framework for
companies certified under it, and on the European Commission's standard
contractual clauses. You can ask us for a copy of the safeguards.

**If Altu is sold or merged,** your data may pass to the new owner, who
must keep following this policy or tell you before changing it.

## 5. How long we keep data, and deletion

- **Your content** stays until you delete it. When you delete a folder or
  canvas it moves to Recently deleted, where you can restore it for 30
  days (on the free plan, a restored board counts towards your board
  limit).
  After that, or when you empty it, it is erased from our server.
- **Your account**: you can delete it at any time in the app (Settings →
  Account → Delete account) or on the web. This erases your account, your
  notes, images and stickers from our live systems at once, and cancels a
  web subscription. **App Store subscriptions must be cancelled in your
  Apple account settings**; deleting your Altu account does not stop
  Apple's billing.
- **Backups** of the database are kept for up to 30 days. Deleted data disappears
  from backups when they expire. If we ever have to restore a backup, we
  delete again anything you had deleted.
- **Records we must keep**: if Altu is the seller of a purchase, bookkeeping
  law requires us to keep the accounting records for 7 years. These hold
  the transaction, not your notes.
- A **free plan or an ended subscription never blocks** you from reading,
  exporting or deleting your notes.

## 6. Your rights

You have the right to:

- **access** your data and get a copy (art. 15);
- **correct** wrong data (art. 16), for example change your email address;
- **erase** your data (art. 17);
- **restrict** processing (art. 18);
- **data portability** (art. 20): you can export all your boards, the
  library and your images in an open, documented format from the app at
  any time;
- **object** to processing based on legitimate interest (art. 21);
- **complain** to the Swedish Authority for Privacy Protection
  (Integritetsskyddsmyndigheten, IMY), imy.se, Box 8114, 104 20
  Stockholm, or to the authority where you live or work.

Most of this you can do yourself in the app. For anything else, email
**gustav.brochmann@altu.se** from the address on your account. We reply
within one month (in complex cases we may extend this by two more months
and will tell you why). We may ask you to confirm a code sent to your
account email to check that the request is yours. Requests are free.

## 7. Children

Altu Draw can be used for school work, so we expect some users to be
young.

- From **13 years**, you can create your own account.
- **Under 13**, a parent or guardian must create the account or agree to
  it. If we learn that a child under 13 has an account without that, we
  will ask for a guardian's approval or delete the account.
- **Under 18**, you need a parent's or guardian's permission to buy a
  subscription. On Apple devices, Family Sharing's "Ask to Buy" can handle
  this.

A parent or guardian can exercise a child's rights by contacting us. We
never use children's data for marketing or profiling.

**Schools:** if a school or teacher wants to require pupils to use Altu
Draw, contact us first. The school may need its own agreement with us, or
can run its own copy (see section 1).

## 8. No AI, no profiling

Altu Draw contains no artificial intelligence features. We do not use
your content or any other data to train AI models, and we make no
automated decisions or profiles about you. If we ever add an AI feature,
we will update this policy first, tell you what the feature does, and keep
it optional.

## 9. Storage on your device

The apps keep a copy of your notes on your device so they work offline,
and keep you signed in. The web app uses your browser's storage for the
same purpose. This is necessary for the service you ask for, so we do not
ask for cookie consent. Details: Cookies and local storage notice
(https://draw.altu.se/cookies).

## 10. Security

Data travels encrypted (TLS). Each account can only reach its own data,
enforced by the database itself. Your data is stored encrypted in an EU
data centre, and admin access is limited to a few named people using
two-factor sign-in. The database is backed up daily, and backups are kept
for up to 30 days. If a personal data
breach is likely to put you at risk, we will tell you and IMY as the law
requires.

## 11. Changes to this policy

When we change this policy we update the date and version above. If a
change matters to you, for example a new kind of data or a new recipient,
we tell you by email before it takes effect.

Earlier versions are available on request. <!-- or link to the version
history in the public repository -->
