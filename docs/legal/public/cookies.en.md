---
title: Cookies and Local Storage
product: Altu Draw
language: en
version: "1.2"
last_updated: 2026-12-03
path: /cookies
translation: cookies.sv.md
---

<!--
EDITOR NOTES (not shown; remove before publishing)
- AI-drafted, pending legal review.
- The table must match what the web app actually stores. Engineering keeps
  the list in docs/legal/internal/engineering-checklist.md (item C1); update
  this page whenever a storage key is added.
- If ANY analytics, marketing, embedded video or chat widget is added, this
  page and probably a consent banner must change first.
-->

# Cookies and Local Storage

**Altu Draw** · Version 1.2 · Last updated 3 December 2026

**Short version: Altu Draw uses no tracking, advertising or analytics
cookies, and no third-party cookies. It only stores what it needs on your
device to work, so we do not show a cookie banner.**

## What we store on your device, and why

Swedish law (lagen om elektronisk kommunikation, 9 kap. 28 §) allows
storing information on your device without consent when it is necessary
to provide a service you have asked for. Everything below is in that
category.

| What | Where | Why | How long |
|---|---|---|---|
| Sign-in session | Browser local storage (web); the iOS keychain (app) | Keeps you signed in so you don't need a new code each time | Until you sign out, or the session expires |
| Your notes, library, stickers and images | Browser IndexedDB (web); app storage (iPad) | So boards open quickly and work offline | Until you sign out, delete them, or clear site data / delete the app |
| Unsent changes ("outbox") | Same as above | So edits made offline are sent when you are back online | Until they have been sent |
| Settings | Browser local storage (web); app settings | Remembers your choices, e.g. "draw with Pencil only" and the clipboard for copy and paste between boards | Until you change them or clear site data |

None of this is sent to anyone other than our database host, Supabase in
Stockholm (your notes and session, to keep your account in step), and none of it is used to
recognise you across websites.

**Security cookie during attacks.** Our hosting provider, Vercel, sets no
cookies on draw.altu.se. Only if the site is under attack may it show a
short security check and set a security cookie (`_vcrcs`) to tell real
visitors from bots. That cookie is strictly necessary for security, is not
used to track you, and expires after a short time.
<!-- TECHNICAL verifies Set-Cookie headers on first deploy. -->

## Fonts and other content

The web app does not load fonts, scripts or images from other companies'
servers when you use it. <!-- Engineering to confirm in the production
build (item C2 of the checklist). -->

## How to remove it

- **Web:** sign out, then clear the site data for https://draw.altu.se in your
  browser settings. Note that unsent offline changes are lost if you clear
  site data before they have been sent.
- **iPad:** sign out in Settings, or delete the app.

Deleting local data does not delete your account or the notes stored on
our server. To do that, use Settings → Account → Delete account.

## Questions

See our Privacy Policy (https://draw.altu.se/privacy) or email
gustav.brochmann@altu.se.
