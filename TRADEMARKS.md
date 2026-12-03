# Trademarks

The source code of Altu Draw is open under [AGPL-3.0-or-later](LICENSE). The
names and the app icon are not part of that licence.

> **Draft.** This policy is pending review by a lawyer together with
> [CLA.md](CLA.md), and a trademark clearance search has not been done
> ([docs/legal/CLA-memo.md](docs/legal/CLA-memo.md), section 10). "Altu"
> below means Altu Group AB.

## What is covered

- the names **Altu Draw** and **Altu**;
- the Altu Draw app icon and the Altu logo;
- the bundle identifier `se.altu.draw` and the App Store listing.

These are trademarks of Altu. They identify the builds that Altu publishes:
the App Store app and the hosted web app. They tell people who made the build
they are using and who runs the service their notes are stored on.

## How this fits with the licence

The AGPL covers the source code. It does not give anyone a right to use these
names and marks; section 7(e) of the AGPL allows a project to withhold
trademark rights, and this project does. The
[contributor agreements](CLA.md) do not grant trademark rights either.

The brand image files in this repository are therefore **not** licensed under
the AGPL, although they sit next to code that is:

- `ios/Canvas/Resources/Assets.xcassets/AppIcon.appiconset/` (the iPad app
  icon);
- `web/src/app/icon.svg` (the web app icon).

You may keep them in a private, unmodified copy. Replace them in anything you
distribute or offer to others in modified form (see below).

## What you may do

- Say that your project is **based on**, **a fork of**, or **compatible with**
  Altu Draw, in plain text.
- Use the names to refer to the original project, for example in articles,
  reviews, tutorials and bug reports.
- Run an **unmodified** copy for yourself, your family or your organisation
  (self-hosting) and call it Altu Draw. Building the iPad app from source for
  your own devices, pointed at your own server, is included.

## What you may not do

- Distribute a **modified** version, or offer a hosted service to others,
  under the name Altu Draw or Altu, or under a name or icon that could be
  confused with them.
- Use the Altu Draw app icon or the Altu logo for your fork, your app-store
  listing or your service.
- Publish an app under the `se.altu.*` bundle identifier.
- Suggest that Altu endorses, supports or is responsible for your fork or
  service.

## If you publish a fork

1. Choose your own name and your own icon, and replace the brand image files
   listed above.
2. Change the app name and the bundle identifier in `ios/project.yml`.
3. Keep the licence and copyright notices; AGPL requires it.
4. Offer your users the source code of the version you run, as AGPL requires,
   and point the app's "Source code" link at it.

## Questions

If you are unsure whether a use is fine, ask the maintainers before you
publish, at [CONTACT EMAIL] (to be filled in before the repository goes
public).
