# Legal documents — Altu Draw

Status: **public texts version 1.0 (2 December 2026)**, approved by Altu for
publication on 2 December 2026. Written by an AI model; **review by a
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

Site: https://draw.altu.se (decided 2026-12-02). Placeholders: `{{REPO_URL}}`, `{{EMAIL_PROVIDER}}`.

## Internal documents

Kept outside the public repository (`internal/` is git-ignored here and
will move to Altu's private drive): record of processing, processor
register, DPIA, security measures, breach and request procedures,
regulatory assessment, engineering checklist, lawyer sign-off list,
sources.

## Other

- `CLA-memo.md` — advice memo on the contributor licence agreement.

## Live and in sync (2 December 2026)

- Published at https://draw.altu.se (English) and https://draw.altu.se/sv/… (Swedish), version 1.0.
- App Store privacy label published 2026-12-02: Email Address, Photos or
  Videos, Other User Content, User ID, Purchase History — all App
  Functionality, linked to the user, no tracking. Any new data type,
  SDK, analytics or tracking requires updating the privacy policy, this
  label and internal/ropa.md **before** the change ships.
