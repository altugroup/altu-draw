# Legal documents — Altu Draw

Status: **public texts version 1.4 (4 December 2026)**: privacy, terms,
cookies and support 1.4 (shared boards, plus the 1.3 Google/Apple sign-in
changes); open-source notice 1.0. Approved by the user on 4 December 2026
("I've signed off on v1.4"); earlier versions approved 2 and 3 December 2026. Written by an AI model; **review by a
Swedish-qualified lawyer is still outstanding** (internal/sign-off-list.md).
Changes after review are published as 1.1 etc. with a new `last_updated`.

## Public texts (`public/`)

English is the master; each has a Swedish translation (`*.sv.md`). Every
file starts with YAML front matter (`title`, `version`, `last_updated`,
`path`, `translation`). HTML comments are editor notes and must be removed
or resolved before publishing.

| File | Web path | Used for |
|---|---|---|
| privacy-policy | /privacy | App Store "Privacy Policy URL", in-app links |
| terms | /terms | Terms of Use link required for subscriptions (App Store 3.1.2), checkout |
| cookies | /cookies | Local-storage notice (no banner needed) |
| support | /support | App Store "Support URL"; contact, data-subject requests, cancellation and withdrawal, DSA contact points |
| open-source-notice | /open-source | Altu's service vs. self-hosted copies |

Site: https://draw.altu.se (decided 2026-12-02). Placeholder: `{{REPO_URL}}` (repo exists, private). Email provider: Amazon SES, eu-north-1 (from privacy 1.6; Brevo 2026-12-03 to the cutover).

## Internal documents

Kept outside the public repository (`internal/` is git-ignored here and
will move to Altu's private drive): record of processing, processor
register, DPIA, security measures, breach and request procedures,
regulatory assessment, engineering checklist, lawyer sign-off list,
sources.

## Other

- `CLA-memo.md` — advice memo on the contributor licence agreement.

## Live and in sync (4 December 2026: privacy, terms, cookies, support 1.4 live, deployment altu-draw-wwhljitit; open-source 1.0)

- Published at https://draw.altu.se (English) and https://draw.altu.se/sv/… (Swedish).
- 1.4 covers shared boards and folders (issue #11) and Google/Apple sign-in
  (drafts/1.3 was never published on its own; 1.4 carries it). Published
  before launch, with no users, so no notice email was sent.
- **1.6 (privacy only, approved by the user on 7 December 2026 ("I approve PP 1.6");
  not yet published):** the email processor changes from Brevo to Amazon Web
  Services EMEA SARL (Amazon SES, sending from Stockholm, no open/click
  tracking), because Brevo could not turn tracking off (ticket #5711250).
  Publish it together with the SMTP cutover, and set `last_updated` to the
  publication date. Before launch there are no users outside the team, so,
  as with 1.4, no notice email is needed; after launch a new recipient
  needs notice by email before it takes effect (privacy §11).
- Flags: `invite-email` stays **off** until the SES cutover (the invite email
  was blocked by Brevo's open tracking); `altu-seller` and `inactivity-closure` stay off.
- Open items carried from the 1.4 review (internal/sign-off-list.md A17–A23):
  review by a Swedish-qualified lawyer; in-app Report action before App
  Review (guideline 1.2); optional expiry for "Anyone with the link".
- App Store privacy label published 2026-12-02: Email Address, Photos or
  Videos, Other User Content, User ID, Purchase History — all App
  Functionality, linked to the user, no tracking. 2026-12-04: **Name** added and published (the
  display name on shared boards; linked, App Functionality, no tracking);
  live presence gets no entry (not stored). If the share dialog ever reads
  the device's address book, **Contacts** must be added. Any new data type,
  SDK, analytics or tracking requires updating the privacy policy, this
  label and internal/ropa.md **before** the change ships.
