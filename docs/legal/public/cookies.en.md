---
title: Cookies and Local Storage
product: Altu Draw
language: en
version: "1.4"
last_updated: 2026-12-04
path: /cookies
translation: cookies.sv.md
---

# Cookies and Local Storage

**Altu Draw** · Version 1.4 · Last updated 4 December 2026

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
| Sign-in with Apple or Google in progress (web) | The browser tab's session storage | A random value that proves the returning sign-in belongs to this tab | Until you return, at most 15 minutes, or until you close the tab |
| Sign-in session | Browser local storage (web); the iOS keychain (app) | Keeps you signed in so you don't need a new code each time | Until you sign out, or the session expires |
| Your notes, library, stickers and images, including boards shared with you | Browser IndexedDB (web); app storage (iPad) | So boards open quickly and work offline | Until you sign out, delete them, or clear site data / delete the app; boards shared with you are also removed when your access ends |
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

## Fonts and other content

The web app does not load fonts, scripts or images from other companies'
servers when you use it.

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
