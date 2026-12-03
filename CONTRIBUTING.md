# Contributing to Altu Draw

Thank you for wanting to help. Altu Draw is an infinite whiteboard for your own
notes, with a native iPad app and a web app that must look, feel and behave
the same.

## Before you start

- **Licence, and what the CLA adds.** Altu Draw is published under
  [AGPL-3.0-or-later](LICENSE). Altu also distributes it under other terms:
  the iPad app in the App Store (Apple's terms do not fit the GPL family),
  the hosted version, and possibly commercial licences. The
  [Contributor Licence Agreement](CLA.md) is what gives Altu that right for
  your contribution, including the right to release it under proprietary
  terms. You keep your copyright. In return Altu promises that a contribution
  it includes in Altu Draw stays available to everyone under the AGPL or another
  recognised open-source licence (CLA section 5). Please read the CLA before
  you write code.
- **Signing.** You sign once, through the CLA bot, with your GitHub account.
  On your first pull request the bot posts a comment asking you to sign; you
  sign by replying with the sentence it gives you. It remembers you for later
  pull requests. Every pull request needs a signature from each commit
  author, however small the change, and we ask you to sign again if the CLA
  text changes. The CLA ends with a privacy notice that says what is recorded
  when you sign and how long it is kept.
- **Work your employer or someone else may own.** In many countries,
  including Sweden, your employer owns the software you write as part of your
  job. If your employer, a client or a university may have rights in what you
  contribute, they need to sign the
  [Entity Contributor Licence Agreement](CLA-corporate.md) and list you, or
  give you written permission (CLA section 8). The entity agreement is signed
  outside the bot: write to [CONTACT EMAIL]. You still sign the individual
  CLA yourself.
- **Under 18.** Do not sign the CLA yourself. Write to [CONTACT EMAIL] before
  you submit anything; a parent or legal guardian has to accept it for you.
- **Name and icon.** The code is open; the Altu Draw and Altu names and the app
  icon are not. See [TRADEMARKS.md](TRADEMARKS.md) if you publish a fork.
- **Larger changes.** Open an issue first so we can agree on the behaviour
  before you write code.

## How changes are made

The two apps are kept the same by rule (docs/PLAN.md §2):

1. **Spec and tests change first.** Behaviour lives in
   [spec/rebuild-spec.md](spec/rebuild-spec.md); update it, and
   [spec/conformance.md](spec/conformance.md), before the code.
2. **Then both apps, in the same pull request.** A behaviour change that
   lands in only one app is not finished. If you can only do one platform, say
   so in the pull request and mark the other column in the conformance doc.
3. **Never type a token by hand.** Colours, sizes, radii, shadows and
   durations come from [spec/tokens.json](spec/tokens.json) through
   `pnpm codegen`. Icons come from the pinned lucide version in
   [spec/icons](spec/icons).
4. **Mirror the names.** Swift files and functions keep the TypeScript names,
   so a fix in one is easy to find in the other.

## Setting up

See [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) for the local Supabase stack,
codegen, the web app, the iOS app and all the test commands.

## Before you open a pull request

```sh
pnpm codegen:check     # generated tokens and icons are up to date
pnpm spdx:check        # every source file has its licence line
pnpm check-types       # TypeScript
pnpm web:build         # the web app builds
pnpm db:reset && pnpm db:test          # migrations apply; access rules hold
(cd ios/CanvasEngine && swift test)    # engine tests
```

and the browser checks in `web/e2e` (see docs/DEVELOPMENT.md).

Every new source file starts with

```
SPDX-License-Identifier: AGPL-3.0-or-later
```

in a comment; `pnpm spdx` adds it for you. That line is the only header we
ask for. Do not add a "Copyright Altu" line to files you wrote: you keep your
copyright. If you want a copyright line, use "Copyright the Altu Draw
contributors".

## Your commits

The name and email address in your commits are public and become a permanent
part of the project's history. You may use a pseudonym and GitHub's no-reply
email address. We do not ask for a `Signed-off-by` line; the CLA covers what
it would say.

## Third-party code and dependencies

Everything you submit is treated as your own work unless you say otherwise.
If you add a dependency or copy anything you did not write (code, a font, an
icon, an image):

1. Put it in its own commit, or mark clearly which parts it is.
2. Say in the pull request where it comes from, who owns it and its licence,
   and label it "Submitted on behalf of a third party: [name]" (CLA
   section 9).
3. Add it to [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).

What we can accept:

- **In the iPad app** (anything linked into or bundled with it): only
  permissive licences such as MIT, ISC, BSD, Apache-2.0 and, for fonts,
  OFL-1.1. Nothing under GPL, AGPL, LGPL, SSPL, a Creative Commons
  NonCommercial or NoDerivatives licence, or an unknown licence. The CLA does
  not cover third-party code, so each dependency in the App Store build must
  itself allow App Store distribution. MPL-2.0 is looked at case by case.
- **In the web app and on the server:** the licence must be compatible with
  AGPL-3.0-or-later. Ask before adding anything that is not permissive.
- **Copied GPL or AGPL code from another project** is declined, in either
  app, because Altu would hold it under that licence only.

## AI assistance

You may use AI tools. You are responsible for the whole contribution as if
you had written all of it: review the output, check that the tool's terms let
you submit it under the CLA, and make sure it does not reproduce someone
else's code. If a substantial part of a pull request was generated by an AI
tool, say so in the pull request (CLA section 10).

## The "Source code" link

The web app's menu gets a "Source code" link, and the iPad app's About screen
a link to the repository (docs/PLAN.md §8; not built yet). These are legal
notices under the AGPL. Do not remove or hide them. If you run a modified copy of Altu Draw as a
service for others, AGPL section 13 requires you to offer those users the
source of the version you run, so the link in your copy must lead to your
source, not to ours.

## Security

Please do not open a public issue for a security problem. Write to the
maintainers privately at [SECURITY CONTACT EMAIL] (to be filled in before the
repository goes public).
