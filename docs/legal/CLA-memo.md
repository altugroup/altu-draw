# Advice memo: contributor licence agreement for Altu Draw

Date: 2026-12-02. To: Altu. Re: `docs/PLAN.md` §8.

**Status of this advice.** This memo and the two proposed agreements were
drafted by an AI model. They are a careful first draft, not legal advice
from a qualified lawyer. Section 10 lists what a Swedish-qualified lawyer
must confirm before the repository goes public. Points I could not check
against a primary source today are marked "not verified".

Files (as merged on 2026-12-02; see "Merge note" below):

- `CLA.md`: the individual CLA proposed with this memo. It replaced an
  earlier root draft (a lightly edited Apache ICLA).
- `CLA-corporate.md`: the entity CLA, signed outside the bot.
- `CONTRIBUTING.md`, `TRADEMARKS.md`, `THIRD_PARTY_NOTICES.md` and
  `.github/workflows/cla.yml`: edited to meet sections 4, 7 and 8.

The former `docs/legal/CLA.proposed.md` and
`docs/legal/CLA-corporate.proposed.md` were deleted after the merge; the
root files are the only copies. Section numbers cited in this memo
("section 5.5", "section 14.3" and so on) are sections of `CLA.md`.

### Merge note

This memo was written without sight of the first drafts at the repository
root. They have since been merged with it. Where the two differed:

1. **CLA text.** The root draft kept the Apache grant "to Altu and to
   recipients", promised AGPL only "for as long as [Altu] distributes" the
   contribution, with later versions "at Altu's option", and had no
   moral-rights, minors, AI, governing-law or privacy terms. The text
   proposed here replaced it in full, for the reasons in section 3.
2. **How a contributor signs.** The proposed CLA assumed a hosted bot with
   an "I agree" button. The repository's workflow uses the CLA Assistant
   Lite GitHub Action, where the contributor signs by posting a fixed
   comment on the pull request. `CLA.md` (introduction, section 15.1 and
   privacy notice) now covers either method and leaves the operator and
   storage details in brackets. The workflow stays as the in-repository
   Action; the choice between it, a self-hosted bot and cla-assistant.io is
   not made here (section 10, B3).
3. **Fields recorded.** Section 4 recommends custom fields (full name,
   email, an age and section 8 checkbox). The Action cannot collect them:
   it records the GitHub username, numeric account ID, time, pull request
   and comment ID. The bot's prompt therefore points to section 8 and the
   age rule, the signing sentence names the CLA version, and the privacy
   notice lists name and email only "if the bot asks for them". Whether
   that record is enough is a point for the lawyer (section 10, A10).
4. **Public list of signers.** The proposed privacy notice said the list of
   signers is not published. As the workflow is configured, signatures are
   stored on a branch of the same repository, which is public once the
   repository is. The privacy notice now has a bracketed line instead of
   the statement, and the workflow shows how to use a private repository
   (section 10, B3).
5. **Bypass list.** The root workflow told maintainers to add themselves to
   the allowlist. That is removed: bots only, as section 4 advises.
6. **Using the name for unmodified copies.** `TRADEMARKS.md` already allowed
   an unmodified self-hosted copy to be called Altu Draw. Section 8 leaves that
   to Altu, so the draft position is kept and listed for confirmation
   (section 10, B5).

Not done, because they are code or files outside this merge: the
`NEXT_PUBLIC_SOURCE_URL`-style setting and the "Source code" link itself
(section 8), a placeholder icon and build settings for the app name and
bundle identifier (section 8), a licence scanner in CI (section 7.2), and a
line in `README.md`/`LICENSE` saying the brand image files are not under
AGPL (`TRADEMARKS.md` now says so; `README.md` says the name and icon "are
not open").

## 1. Conclusions

1. **Base: Apache ICLA v2.2**, restructured in plain English, with an
   outbound open-source commitment (as in Signal's CLA and Harmony) and
   additions for Swedish law.
2. **The plan's central claim is right, with one condition.** Altu can ship
   an App Store build of AGPL-published code if it owns, or holds a broad
   enough licence to, every line in that build, and every third-party
   dependency in the build is under a permissive licence. The CLA secures
   the first half. The second half needs a dependency rule (section 7).
3. **A separate entity CLA is needed.** Under Swedish law an employee cannot
   license software their employer owns, and an individual's statement that
   "my employer agreed" gives Altu a claim against the individual, not a
   licence from the employer.
4. **Most serious remaining risks:** (a) provenance of the existing web code
   and of any contractor-written code; (b) the mandatory right to reasonable
   remuneration in 29 § of the Copyright Act, which applies to non-software
   contributions; (c) the "Altu Draw" name as a trademark; (d) the hosted CLA
   Assistant service as a data processor with no contract.

## 2. Choice of base

| Option | What it does | Why not, or why |
|---|---|---|
| **Apache ICLA v2.2** | Non-exclusive copyright licence with the right to sublicense, plus a patent licence, to the Foundation and its downstream recipients. Contributor keeps copyright. | **Chosen.** The best-known text; contributors and employers' legal departments recognise it. Its grant ("sublicense, and distribute") is commonly read as allowing relicensing, but it does not say so in terms, and it is silent on moral rights, law, forum, minors and AI. |
| **Signal CLA** | Apache ICLA with the grant made conditional on Signal releasing the contribution under an OSI-approved licence. | Used as the model for the outbound promise. It has no moral-rights or governing-law clause (confirmed on signal.org/cla today), and it makes the promise a *condition* of the licence, which I advise against (section 3.3). |
| **Harmony CLA 1.0** | Template with explicit moral-rights waiver and a choice of five outbound-licence options. | Good ideas, borrowed in substance (moral rights, outbound choice). The text is long, US-styled and less familiar, and the project is dormant. The five options are from memory; harmonyagreements.org document pages returned 404 today (not verified). |
| **FSF-style copyright assignment** | Contributor transfers ownership. | Gives the cleanest title and standing to sue, but deters contributors, and under Swedish law a full transfer brings more of chapter 3 of the Copyright Act into play (29 d § rescission for non-use applies to exclusive transfers). Not needed: a broad non-exclusive licence is enough to relicense. |
| **DCO only** | Contributor certifies they may submit "under the open source license indicated in the file". | **Does not solve the problem.** The DCO (v1.1) contains no licence grant of its own. Altu would receive the contribution under AGPL only, exactly like any other user, and would then be bound by the AGPL for that code. It could not put it in the App Store build or a proprietary edition. |

## 3. Key drafting decisions, and how the text differs from the Apache ICLA

### 3.1 The grant (sections 3 and 4)

- **Explicit relicensing.** Swedish courts read copyright grants narrowly in
  the author's favour (the "specification principle"): what is not clearly
  granted stays with the author. So section 3.3 names proprietary terms, app
  stores including Apple's, and hosted services without source, and states
  that Altu's own use is governed by the CLA and not the AGPL. Apache leaves
  this to inference.
- **Right to modify and to pass on.** 28 § of the Copyright Act says that,
  unless agreed, an acquirer may not alter the work or transfer the right
  onward. Sections 3.2 and 3.4 agree otherwise expressly.
- **Duration.** 30 § sets a three-year, non-exclusive default for grants of
  the right to make a work available to the public. It is a default rule
  (27 §), displaced by "perpetual ... for the full term of copyright".
- **Licensee.** The copyright licence runs to Altu, which sublicenses.
  Apache also grants directly to "recipients of software distributed by the
  Foundation"; that is unnecessary here and confuses the point that
  downstream users get the AGPL from Altu. The patent licence keeps the
  Apache structure and reaches recipients directly, with the same defensive
  termination.
- **Scope of "Contribution".** Covers documentation, designs, graphics and
  translations, and past contributions, not only code.

### 3.2 Moral rights (section 6)

3 § third paragraph: the author can waive moral rights with binding effect
only for a use "limited in kind and extent". A blanket waiver (as in
Harmony's "to the maximum extent permitted by law") risks being worth
nothing in Sweden. The draft therefore:

- does not purport to transfer or generally waive;
- agrees *how* the attribution right is satisfied (version history), which
  works with the "proper usage" standard in 3 § first paragraph rather than
  against it;
- gives consent to a described category of changes (normal software
  development and maintenance); and
- waives only for those described uses, keeping the right to object to
  reputation-damaging use beyond them.

Whether "all uses under this agreement" is limited enough in kind and extent
is a judgment call for the Swedish lawyer. For code the practical risk is
low. It is higher for artwork and prose.

### 3.3 Altu's promises (section 5): recommended

I recommend an outbound commitment. It is what makes a relicensing CLA
acceptable to an AGPL community, and it costs Altu little, because the plan
is to publish everything anyway.

- **Content.** Contributions that Altu includes stay available under
  AGPL-3.0-or-later; if the project licence changes, under another
  OSI-approved licence. Altu keeps the freedom to move to, say, Apache-2.0
  or MPL-2.0. If Altu wants to reassure contributors further, narrow this
  to "AGPL-3.0-or-later or a later version of the GPL family"; that is a
  business choice.
- **Covenant, not condition.** Signal's wording makes the whole grant
  conditional on the promise. If Altu slipped (for example a private hotfix
  shipped to the App Store before the public push), a conditional grant
  could be argued to have lapsed, making the App Store build infringing.
  Section 5.5 makes it a promise the contributor can enforce, without the
  licence falling away. Some contributors will prefer the Signal form;
  expect the question.
- **What it does not promise.** It does not require Altu to publish
  proprietary additions, to keep the repository online for ever, or to
  merge anything.

### 3.4 Employment and the entity CLA (section 8)

- 40 a § of the Copyright Act: copyright in a computer program created by an
  employee as part of their duties or on the employer's instructions passes
  to the employer unless agreed otherwise. Other countries have similar
  rules. For non-software works Swedish law has no statutory rule, and the
  employer's rights depend on the contract and practice.
- A person who does not own the right cannot license it, and copyright is
  not acquired in good faith. Apache handles this with a statement by the
  individual plus a separate corporate CLA. The draft does the same but
  asks for something concrete: either the entity CLA, or written permission
  the contributor can produce.
- **Process.** The employer signs `CLA-corporate.md` by e-signature
  or PDF and lists permitted contributors. Each person still accepts
  the individual CLA in the bot (CLA Assistant has no entity-signing flow).
  Keep signed entity CLAs with the signature records.
- **Altu's own people.** Employees are covered by 40 a § for code written in
  their duties. **Consultants, freelancers and founders working before they
  were employed are not.** Their work needs a written assignment or licence
  to Altu at least as broad as the CLA. This applies to
  `altu-canvas-rebuild`, the starting point of the web app. Confirm who
  wrote it and under what contract before publishing.

### 3.5 Minors (sections 7.1 and 8.3)

Under chapter 9 of the Parental Code (föräldrabalken) a person under 18 has
limited capacity to bind themselves, and an agreement made without the
guardian's consent can generally be undone. GitHub allows accounts from age
13. The draft requires 18, and routes younger contributors to a guardian's
acceptance by email. If Altu learns that a signer was under 18, treat the
contribution as unlicensed until the guardian confirms.

### 3.6 AI-assisted contributions (section 10)

The contributor stays responsible, confirms the tool's terms allow the
grant, discloses substantial AI generation, and the licence covers "whatever
rights you do have", since purely machine-generated output may not be
protected in the EU (the "author's own intellectual creation" standard).
Unprotected material is not a problem for the App Store plan: nobody can
assert AGPL against Altu over it. The real risk is output that reproduces
someone else's copyleft code, which section 7 and 9 put on the contributor.
A representation does not cure infringement; review is the control.

### 3.7 Third-party material (section 9)

Follows Apache section 7, and adds the acceptance test that matters here:
the third-party licence must allow everything in section 3, including app
stores. Copyleft material is declined by default.

### 3.8 Payment (section 11.1) and 29 § of the Copyright Act

- Since 1 January 2023 (SFS 2022:1712, implementing articles 18 to 22 of
  Directive (EU) 2019/790), 29 § gives an author who transfers rights to
  someone who will use them commercially a right to reasonable remuneration,
  and to more if the agreed amount later proves disproportionately low.
  Terms restricting this are void (27 §).
- **Computer programs are excluded** (27 §: "Bestämmelserna tillämpas inte
  på överlåtelse av upphovsrätt till datorprogram"; directive article
  23(2)). So code contributions are unaffected.
- **Documentation, graphics, icons, translations and designs are not
  excluded.** Recital 82 of the directive says the rules do not prevent
  authors from licensing for free, and the usual view is that a voluntary,
  free contribution to an open project is consistent with "reasonable"
  remuneration of zero. I could not locate the passage in prop. 2021/22:278
  dealing with free licences today (not verified). Section 11.1 records
  that the contribution is voluntary and free and preserves mandatory
  rights. Residual risk: a contributor of significant artwork that ends up
  in a paid product could claim remuneration. Practical control: commission
  significant brand and design work under a paid contract instead of
  accepting it through the CLA.

### 3.9 Liability

Apache gives an "as is" disclaimer. The draft keeps it but makes clear the
confirmations in sections 7 to 10 stand, and adds a mutual exclusion of
indirect loss except for intent or gross negligence, which is the standard
Swedish carve-out and keeps the term defensible under 36 § of the Contracts
Act.

## 4. Is a click-through enforceable?

- **No form requirement.** Swedish law does not require a copyright licence
  to be in writing or signed. A contract is formed by offer and acceptance
  under the Contracts Act (1915:218), and Swedish courts assess evidence
  freely.
- **Electronic signatures.** Regulation (EU) 910/2014 (eIDAS) article 25(1):
  an electronic signature may not be denied legal effect only because it is
  electronic. A click tied to a GitHub login is a simple electronic
  signature. Its weight is a question of evidence.
- **Click-wrap in the CJEU.** Case C-322/14 *El Majdoub* accepted
  click-wrapping as a durable record of a jurisdiction agreement where the
  text could be saved and printed before acceptance. That was a business
  case, but it supports the method.
- **Weak points.** (a) Identity: a GitHub account is not a verified person.
  (b) Incorporation: the signer must have had a real chance to read the
  exact text. (c) Surprising or onerous terms need to be brought to the
  signer's attention under Swedish doctrine. The summary box at the top of
  the CLA and a plain statement in `CONTRIBUTING.md` that Altu can relicense
  under proprietary terms deal with (c).

**Record to keep**, in Altu's own storage, not only in the bot:

1. GitHub username **and numeric account ID** (usernames can be renamed or
   reused), and the name and email given;
2. timestamp of acceptance and the pull request that triggered it;
3. the exact CLA text accepted: version number plus the gist revision or
   commit hash;
4. signed entity CLAs and their contributor lists, with dates of changes;
5. a regular export (the hosted service offers CSV export) and a copy of
   every past CLA version.

**Bot configuration.** Require re-signing when the CLA text changes (CLA
Assistant does this per gist revision). Add custom fields: full name
(required), email (required), and a required checkbox "I am 18 or over and
I have read section 8 about employer-owned work". Do not exempt "trivial"
changes: the App Store argument needs every line covered. Exempt only bots
that produce no copyrightable work, and review what they do.

**Which bot.** The hosted cla-assistant.io is run by SAP and, per its
README, stores data in Azure in Europe. Altu would be using it as a
processor of personal data. I found no data processing agreement on offer
(not verified). Options: (a) confirm terms with the operator; (b) self-host
CLA Assistant; (c) use the "CLA Assistant Lite" GitHub Action, which stores
signatures in a repository Altu controls. Option (c) with a **private**
signatures repository gives the best evidence and the simplest GDPR
position. Fill in the bracketed operator line in the privacy notice once
this is decided.

*As merged:* the workflow uses option (c) with signatures on a branch of the
same repository, which is the simplest setup but makes the signer list
public. The Action has no custom fields; re-signing on a new CLA version is
done by changing the signature file path and the signing sentence, as the
comments in `.github/workflows/cla.yml` describe. The choice of bot and
storage remains open (section 10, B3).

## 5. Governing law, forum and consumers

- **Swedish law, Swedish courts** (Stockholm District Court, where the
  Patent and Market Court sits and has exclusive competence in copyright
  cases). Altu is the party that needs certainty about the scope of its
  rights, and the moral-rights and employment clauses are drafted against
  Swedish law. A "neutral" law would add cost and no trust. Arbitration is
  inappropriate against individuals.
- **Consumer wrinkle.** A hobbyist contributor is arguably a consumer for
  the purposes of Regulation (EU) 1215/2012 articles 17 to 19 and Regulation
  (EC) 593/2008 article 6, although those rules were written for people
  buying goods and services, and here the individual is the one supplying.
  If they apply: Altu can sue the contributor only where the contributor
  lives, the contributor can sue at home, and the choice of Swedish law
  cannot remove mandatory protection of the home country. Section 14.3
  concedes this in terms, which also protects the clause from being struck
  as unfair under Directive 93/13/EEC and the Swedish Consumer Contract
  Terms Act (1994:1512). In practice Altu will rarely sue a contributor; the
  clause matters mostly for interpreting the grant.
- **What the choice of law does not do.** Infringement, ownership,
  first-ownership in employment and moral rights are largely governed by the
  law of each country where protection is claimed (Rome II article 8), not
  by the contract. A contributor's moral rights under French or German law
  survive whatever the CLA says. The draft's "to the extent the law allows"
  wording accepts that.

## 6. GDPR

The CLA ends with a privacy notice kept outside the contract terms, so it
can be updated without re-signing. Points: controller is the Altu entity;
legal bases article 6(1)(b) and 6(1)(f); long retention is justified because
the licence is perpetual and the record is the proof of title (erasure can
be refused under article 17(3)(e)); the signer list is not published; Git
history is public and separate. Add the CLA record to Altu's record of
processing, and document the legitimate-interest assessment in a few lines.
GitHub, Inc. is in the US; rely on the EU–US Data Privacy Framework or
standard contractual clauses as applicable when this goes live (not
verified today).

## 7. The App Store and GPL question, and the dependency check

### 7.1 Is the plan's reasoning right?

Yes, with precision about why.

- **The conflict is real.** The FSF's position (fsf.org, "More about the App
  Store GPL Enforcement") is that Apple's usage rules are "further
  restrictions" on recipients, which the GPL family forbids. Apple's
  standard end-user licence still grants only a "nontransferable license"
  and says the user "may not transfer, redistribute or sublicense" the app
  (checked today). The AGPL has the same no-further-restrictions rule
  (section 10).
- **Why Altu can still ship.** The AGPL binds licensees. A copyright owner,
  or someone holding a broad separate licence, does not need the AGPL to
  distribute and is not bound by it (GNU GPL FAQ, "DeveloperViolate"; the
  FAQ returned HTTP 429 today, not re-verified). Altu ships the App Store
  binary under Apple's end-user terms as owner or CLA licensee, and
  separately publishes the source under AGPL. That is ordinary dual
  licensing.
- **Apple's side.** The Apple Developer Program License Agreement, section
  3.3.4(A)(v) in the current online text, requires compliance with "all
  applicable FOSS licensing terms" for any FOSS in the app. For Altu's own
  code there are none that bind Altu. For dependencies there are (7.2).
- **Consequences that the plan does not mention.**
  1. **Forks cannot use the App Store or TestFlight.** A self-hoster may
     build the iPad app for their own devices. Distributing a build to
     others through Apple hits the same conflict, and they have no CLA.
     Altu can leave it so (it protects the hosted offering) or add an
     App Store "additional permission" under AGPL section 7. The CLA allows
     either. Decide, and say which in the README.
  2. **Wording.** Do not describe the App Store binary as "licensed under
     AGPL". Say the source code is available under AGPL and link to it.
  3. **One uncovered line breaks it.** A merged pull request from someone
     who has not signed, or pasted AGPL/GPL code from another project, puts
     code in the App Store build that Altu holds only under AGPL. The bot
     must be a required status check on the default branch, with no bypass.

### 7.2 Dependencies

The CLA does nothing for third-party libraries. Altu holds them only under
their own licences, so each one in the iPad build must itself be compatible
with App Store terms.

| Dependency | Licence | In iPad build? | App Store issue |
|---|---|---|---|
| KaTeX | MIT; bundled KaTeX fonts OFL-1.1 | Yes (in `WKWebView`) | None. Include notices. |
| lucide | ISC (some icons derived from Feather, MIT) | Yes (icons) | None. Include notices. |
| GRDB | MIT | Yes | None. |
| Hanken Grotesk | OFL-1.1 | Yes | None. OFL allows bundling in software. Ship the licence text; do not sell the font by itself; a modified font must not use a Reserved Font Name if one is declared. |
| Supabase client libraries (`supabase-js`, `supabase-swift`) | MIT (not verified today; not yet in the lockfile) | Yes (`supabase-swift` and its Swift dependencies) | None expected. Check the transitive Swift packages when added. |
| pdf.js (`pdfjs-dist` 5.4.296) | Apache-2.0; bundles OpenJPEG (BSD-2), qcms (MIT), Liberation fonts (OFL), Foxit fonts (BSD-3), Adobe CMaps (BSD-3) | No (iPad uses PDFKit) | None. Apache-2.0 is compatible with AGPLv3. The plan's notices file must also carry the bundled components' notices. |
| Next.js, React | MIT | No | None. |
| `sharp` / libvips (`@img/sharp-libvips`), pulled in by Next.js | **LGPL-3.0-or-later** | No (server side only) | Not an App Store issue. It is distributed inside the self-host Docker image, so that image must carry the LGPL notice and source offer. Now listed in `THIRD_PARTY_NOTICES.md` with its dependency path (`next` → optional `sharp` → `@img/sharp-libvips-*`). |
| `caniuse-lite` | CC-BY-4.0 | No (build tool data) | None. |
| Supabase self-host stack | Apache-2.0 and others; pulled as upstream images by the user | No | None; Altu does not redistribute it. |

No dependency problem today. I checked the installed tree in
`node_modules`: everything is MIT, ISC, BSD, 0BSD or Apache-2.0 except the
two rows flagged. The iOS dependency set does not exist yet.

**Rule to adopt** (put it in `CONTRIBUTING.md` and enforce in CI): nothing
under GPL, AGPL, LGPL, SSPL, a Creative Commons NC or ND licence, or an
unknown licence may be linked into or bundled with the iPad app. LGPL is
included because static linking on iOS and Apple's terms make its relinking
requirement impractical. MPL-2.0 needs a case-by-case look. Run a licence
scanner on both the JavaScript and the Swift package graphs.

## 8. What the other three files must say

These were written as requirements, before the root drafts had been seen.
They have now been applied to `CONTRIBUTING.md` and `TRADEMARKS.md`, except
the items listed as "not done" in the merge note and the decisions in
section 10, part B.

**`CLA.md`**: done. The root draft was a lightly edited Apache ICLA with
the gaps expected: no express proprietary or app-store relicensing beyond
one sentence; no moral-rights clause; no 28 § and 30 § coverage; a weaker
outbound promise; no minors, AI, law or privacy sections; and US-only terms
such as "works of authorship" without the Swedish equivalents. It carries a
"draft, not in force" note until sign-off.

**`CONTRIBUTING.md`**:

1. Say plainly, before the contributor writes any code: "Altu Draw is AGPL, and
   Altu also distributes it under other terms (the App Store build, and
   commercial terms). The CLA gives Altu that right. In return Altu promises
   your contribution stays open source." Hiding this invites the
   surprising-term argument and community backlash.
2. Signing: once, through the bot, tied to the GitHub account; re-signing if
   the CLA changes; every pull request needs it, however small.
3. Employer-owned work: point to the entity CLA and the contact address.
4. Under 18: contact first.
5. Third-party code: the dependency rule from 7.2, and how to label copied
   material.
6. AI assistance: allowed, disclose substantial use, you are responsible.
7. Commit identity: the name and email in commits are public and permanent;
   GitHub's no-reply address is acceptable. Do **not** add a DCO sign-off
   requirement on top; two overlapping certifications confuse more than they
   add.
8. Source headers: `SPDX-License-Identifier: AGPL-3.0-or-later` only. Do not
   ask contributors to add "Copyright Altu" to files they wrote; they keep
   their copyright. A neutral "Copyright the Altu Draw contributors" line is
   accurate.

**`TRADEMARKS.md`**:

1. Do not use ® or say "registered" unless a registration exists. Use
   "trademarks of [entity]".
2. Allow truthful reference ("a fork of Altu Draw", "compatible with Altu Draw"),
   and unmodified redistribution under the original name if Altu wants that.
   Require a different name and icon for modified versions and for any
   hosted service. AGPL section 7(e) permits declining trademark rights, so
   this is consistent with the licence.
3. State where the brand assets live in the repository and that they are
   **not** under AGPL. The `LICENSE`/README must say the same, or the icon
   files will appear to be AGPL-licensed. Provide a neutral placeholder icon
   and a build setting for the app name and bundle identifier so that
   self-hosters can comply without editing source.
4. **Risk outside the CLA: the name still needs clearance.** The name
   chosen is "Altu Draw" (the working name was "Canvas", which was dropped
   as a weak and crowded mark). A clearance search for the EU and US is
   still needed before the App Store listing. Unrelated App Store apps named
   "Altu" (Altu Life Inc.) and "Altu – Plan, Review, Grow" (MIOREN SOLUTII)
   exist.

**"Source code" link and the hosted service**:

- Altu is not bound by AGPL section 13 for its own deployment, because it
  does not hold the code under AGPL. The link is still right: it delivers
  the section 5.1 promise and sets the example.
- Third parties who run a *modified* copy are bound by section 13 and must
  offer *their* source. So the link target should be a configuration value
  (for example `NEXT_PUBLIC_SOURCE_URL`), defaulting to the Altu repository,
  and the self-host guide should say that anyone who modifies the code must
  point it at their own source. Say in `CONTRIBUTING.md` that the link is an
  "Appropriate Legal Notice" that must not be removed.
- If the hosted service ever runs proprietary code not in the public
  repository, the link text should not imply that the repository is the
  complete source of the running service.

## 9. Remaining risks

| Risk | Severity | Control |
|---|---|---|
| Existing code (`altu-canvas-rebuild`) or contractor work not owned by the Altu entity | High | Written assignments before publication |
| Unsigned or tainted code merged | High | Required status check; licence scanning; review |
| 29 § remuneration claim for non-software contributions | Medium | Section 11.1; commission significant design work under contract |
| Moral-rights waiver held too broad | Low for code, medium for artwork | Section 6 is scoped; lawyer to confirm |
| Click-through identity or capacity challenged | Low to medium | Records in section 4; entity CLA; age check |
| Contributor in another country relies on local mandatory law | Low | Accepted; section 14.3 |
| Perpetual, irrevocable, free licence attacked as unreasonable (36 § Contracts Act) | Low | Outbound promise and retained copyright make the bargain balanced |
| "Altu Draw" trademark conflict (unrelated "Altu" apps exist) | Medium, outside the CLA | Clearance search |
| CLA bot operator as unvetted processor | Medium | Self-hosted or Action-based bot |
| Apple changes its terms | Low | The grant covers "any licence terms" |

## 10. Open items before the repository goes public

Consolidated after the merge. Nothing in part B has been decided in the
documents; they are worded so that either answer fits, or carry a bracketed
placeholder.

### A. For sign-off by a Swedish-qualified lawyer

1. The exact legal entity, and that it (not a founder or sister company)
   owns all existing code, including contractor and pre-incorporation work.
2. Section 6 (moral rights): is the waiver "limited in kind and extent"
   under 3 § third paragraph, and is version-history credit consistent with
   *god sed*?
3. 29 § and 27 §: confirm the computer-program exclusion as cited, and the
   position on free contributions of non-software works, against prop.
   2021/22:278.
4. Section 3: sufficient under the specification principle and 28 § for
   proprietary relicensing, app-store distribution and transfer to a
   successor; and that 30 § is displaced.
5. Section 5.5: covenant rather than condition. Confirm the choice and that
   it does not create an imbalance under 36 § of the Contracts Act.
6. Sections 14 and 11.4: forum, consumer carve-out, and the liability term,
   including whether contributors should be treated as consumers at all.
7. Sections 7.1 and 8.3: treatment of under-18s under the Parental Code.
8. Section 8 and the entity CLA (`CLA-corporate.md`): adequacy for 40 a §,
   and the signing authority to require from the entity.
9. The privacy notice: legal bases, retention period, the bot operator's
   role and any transfer mechanism; whether a DPA with the operator is
   needed; and the wording of the bracketed lines once B3 is decided.
10. The signing flow as built: acceptance by a fixed pull-request comment
    that names the CLA version, with the record the Action keeps (username,
    account ID, time, pull request, comment ID; no name, email or age
    checkbox). Is that sufficient evidence and incorporation, or are the
    extra fields in section 4 needed?
11. The wording of `TRADEMARKS.md`, including the statement that the brand
    image files in the repository are not under AGPL.
12. Current Apple terms at submission time (Developer Program License
    Agreement FOSS clause; standard or custom end-user licence).
13. The points marked "not verified" in this memo.

### B. Business decisions for Altu

1. **App Store permission for forks** (section 7.1): leave forks unable to
   distribute through the App Store or TestFlight, or grant an additional
   permission under AGPL section 7. The documents say nothing either way.
   Once decided, say which in `README.md`.
2. **The name** (section 8): commission a clearance search for "Altu Draw"
   in the EU and US before the App Store listing (unrelated App Store apps
   named "Altu" exist); decide whether to register.
3. **CLA bot and where signatures are kept** (section 4): the in-repository
   Action with a public signatures branch (as configured), the same Action
   with a private signatures repository, a self-hosted CLA Assistant, or
   the hosted cla-assistant.io (needs processor terms). This decides
   whether the signer list is public and what the privacy notice says.
4. **Scope of the outbound promise** (section 3.3): "AGPL or another
   OSI-approved licence" as drafted, or the narrower "AGPL or a later
   version of the GPL family".
5. **Unmodified copies under the Altu Draw name** (section 8): `TRADEMARKS.md`
   allows self-hosting an unmodified copy as "Altu Draw". Confirm or remove.
6. **Significant design and brand work** (section 3.8): commission it under
   a paid contract rather than accepting it through the CLA.
7. **Placeholders to fill in:** legal entity name, registration number and
   address; contact, privacy and security email addresses; GitHub
   organisation and repository; date of adoption.

### C. Engineering follow-ups that the legal position depends on

1. Written assignments for `altu-canvas-rebuild` and any contractor or
   pre-employment work (section 3.4), before publication.
2. Branch protection: the `cla` check required on `main`, with no bypass
   (section 7.1; steps in `.github/workflows/cla.yml`).
3. A licence scanner in CI for the JavaScript and Swift package graphs
   (section 7.2). The rule is in `CONTRIBUTING.md`; nothing enforces it yet.
4. The "Source code" link as a configuration value, and the self-host
   guide's instruction to repoint it (section 8).
5. A placeholder icon and build settings for the app name and bundle
   identifier, so forks can comply without editing source (section 8).
6. Check whether the web Docker image contains `sharp`/libvips; if so, ship
   the LGPL notice and source offer with it (`THIRD_PARTY_NOTICES.md`).
7. A regular export of signature records to Altu's own storage, and a copy
   of every past CLA version (section 4).

## Sources

Checked on 2026-12-02 unless marked.

- Apache ICLA v2.2: https://www.apache.org/licenses/icla.pdf
- Signal CLA: https://signal.org/cla/
- Developer Certificate of Origin 1.1: https://developercertificate.org/
- Harmony agreements: https://harmonyagreements.org/guide (document pages
  returned 404; options cited from memory)
- FSF on the App Store and the GPL:
  https://www.fsf.org/blogs/licensing/more-about-the-app-store-gpl-enforcement
- GNU GPL FAQ: https://www.gnu.org/licenses/gpl-faq.html#DeveloperViolate
  (HTTP 429 today; not re-verified)
- Apple standard end-user licence:
  https://www.apple.com/legal/internet-services/itunes/dev/stdeula/
- Apple Developer Program License Agreement:
  https://developer.apple.com/support/terms/apple-developer-program-license-agreement/
- Swedish Copyright Act (1960:729), 3, 27, 28, 29 to 29 d, 30, 40 a §§,
  consolidated to SFS 2026:1120:
  https://www.riksdagen.se/sv/dokument-och-lagar/dokument/svensk-forfattningssamling/lag-1960729-om-upphovsratt-till-litterara-och_sfs-1960-729/
- Prop. 2021/22:278: https://data.riksdagen.se/dokument/H903278.html
  (relevant passage on free licences not located)
- CLA Assistant README:
  https://github.com/cla-assistant/cla-assistant
- From general knowledge, not fetched today: Directive (EU) 2019/790
  (articles 18 to 23, recital 82); Regulation (EU) 910/2014 article 25;
  CJEU C-322/14; Regulations (EU) 1215/2012, (EC) 593/2008 and (EC)
  864/2007; Directive 93/13/EEC; Swedish Contracts Act, Parental Code and
  Consumer Contract Terms Act; AGPL-3.0 sections 5, 7, 10 and 13; licences
  of supabase-js and supabase-swift.
