<!-- SPDX-License-Identifier: AGPL-3.0-or-later -->

# Real-device checklist (iPad app, after phase 7b)

The simulator has no Apple Pencil, no palm, no hover, no ProMotion display
and no Pencil gestures. Everything below was built and is checked at engine
level or through the Debug test bridge (see [PARITY-TWINS.md](PARITY-TWINS.md)),
but only an iPad can confirm it. Each line says what to do and what must
happen. The section numbers are those of
[spec/rebuild-spec.md](../spec/rebuild-spec.md).

**Set-up.** A Debug build on an iPad with an Apple Pencil (a Pencil Pro and an
M-series iPad for the hover and squeeze checks), a Magic Keyboard or any
Bluetooth keyboard with a trackpad, and a mouse with a wheel if there is one.
Sign in (section 15) and make a new board. Before each group marked *fresh*,
delete the app and install it again (that clears the Pencil-only flags, and
signs out).

Write the result next to each line: ok, or what happened instead.

## 1. Writing with a palm on the glass (§4, §6, §21)

| # | Do | Expect |
|---|---|---|
| 1.1 | Rest the hand and write three lines of fast handwriting. | Every stroke is there. No dropped dashes, no letters cut short, no line running towards the palm. |
| 1.2 | Write "=" and ":" quickly, several times. | Each stays two marks. Nothing is activated, nothing is removed. |
| 1.3 | While the Pencil is drawing, put a finger down and move it. | The stroke goes on. The board does not pan or zoom. |
| 1.4 | Pan with one finger, then start writing with the Pencil without lifting the finger. | The pan stops at once; the stroke is drawn; the finger does nothing more until lifted. |
| 1.5 | Write with the palm resting on the toolbar. | No tool changes, no menu opens, no slider moves (§4.5). |
| 1.6 | Lift the Pencil, and within a second tap a tool with a finger. | Nothing happens. After a second, the same tap works. |
| 1.7 | Open ⋯ with a finger, then write while the palm lies on the open menu. | The menu's tiles and sliders do not react while the Pencil moves. |

## 2. Pencil only (§5) — *fresh*

| # | Do | Expect |
|---|---|---|
| 2.1 | Before touching with the Pencil, draw with a finger. | The finger draws. ⋯ shows "Pencil only" off. |
| 2.2 | Touch the board with the Pencil once. | The notice "Pencil detected — fingers now pan and zoom. Change this under ⋯ → Pencil only." shows bottom-left, for 8 seconds, clear of the home indicator. ⋯ shows "Pencil only" on. |
| 2.3 | Drag one finger; pinch with two; lift one finger of the pinch and go on with the other. | Pan; zoom around the fingers; the hand-off to one finger has no jump. |
| 2.4 | Put a third finger down during a pinch. | No jump: the pinch goes on from the first two fingers' new positions. |
| 2.5 | Turn "Pencil only" off in ⋯, close the app from the app switcher, open it. | Still off, and a new Pencil touch does not turn it on again. |
| 2.6 | Turn it on, relaunch. | Still on. |

## 3. Ink quality and speed (§6, §13)

| # | Do | Expect |
|---|---|---|
| 3.1 | Write slowly and quickly with the Pen. | The line follows the tip with no visible gap (predicted touches are drawn). On lift the stroke does not jump, flicker or change shape: what was predicted is replaced by what was measured. |
| 3.2 | Write a few lines with the Pen, then draw a long Highlighter stroke across them. | While drawing, the highlighter shows on top; on lift it settles beneath the handwriting, which stays crisp. Where the stroke crosses itself it does not get darker. |
| 3.3 | Open the sample board "handwriting-page" (first screen) and write a line. | As fluent as on an empty board. |
| 3.4 | With that board open, connect Xcode and run Instruments → "Animation Hitches" while writing for 30 s. | 120 Hz on a ProMotion iPad; hitch time ratio below 5 ms/s. Note the number here. |
| 3.5 | Same board: read the app's own numbers (Accessibility Inspector → `board-canvas` → value: `perfInputAvgUs`, `perfDrawAvgUs`, `perfSlowFrames` of `perfFrames`). | Input batch under 1 000 µs on average, live repaint under 2 000 µs, slow frames (longer than 1.5 frame times) under 1%. Note the numbers. |
| 3.6 | Pinch and pan the handwriting page quickly. | The board follows the fingers every frame (slightly soft while moving is fine) and turns sharp within about a fifth of a second after the fingers stop. |
| 3.7 | Erase across dense writing with the Stroke eraser. | Strokes disappear as the eraser crosses them; one Undo brings the whole sweep back. |

## 4. Hold-to-snap (§7)

| # | Do | Expect |
|---|---|---|
| 4.1 | Scribble a line and hold the tip still for half a second. | It becomes a straight line and its end follows the Pencil until the lift. |
| 4.2 | Same with a circle. | It becomes a circle that follows the Pencil. |
| 4.3 | Same with a triangle and a rectangle. | They snap; they do not follow the Pencil afterwards. |
| 4.4 | Hold a scribble that is none of those. | Nothing changes. |
| 4.5 | Hold with a slightly trembling hand. | It still snaps (the tip counts as still within the spec's distance). |
| 4.6 | Touch down and hold the tip still for half a second, then draw away. | A straight line from the touch-down point follows the Pencil and is stored as drawn on lift. Same with a finger (Pencil only off) and with the Highlighter. |
| 4.7 | Touch down, hold half a second, lift without moving. | A dot, not a line. |

## 5. Pencil hover (§6.6) — M-series iPad

| # | Do | Expect |
|---|---|---|
| 5.1 | Hold the tip just above the glass with the Pen. | A ring of the brush's size and colour follows the tip. |
| 5.2 | Same with the Highlighter and the Stroke eraser. | The preview has the look of §6.6 for each (the Highlighter's like the Pen's, in its own colour, size and opacity). |
| 5.3 | Touch down and draw; lift away. | The preview hides while drawing and when the tip leaves. |
| 5.4 | Drag the Size slider in ⋯. | The preview shows in the middle of the board at the new size while sliding. |

## 6. Pencil double-tap and squeeze (§8.2, platforms.md)

Settings → Apple Pencil decides what a double-tap on the barrel does; the app
follows it.

| # | Do | Expect |
|---|---|---|
| 6.1 | Setting "Switch between current tool and eraser": double-tap the barrel with the Pen chosen. | Stroke eraser; again → back to the Pen. |
| 6.2 | Setting "Switch between current tool and last used". | The previous brush; again → back. |
| 6.3 | Setting "Show colour palette". | The palette menu opens (closes on the next double-tap). |
| 6.4 | Setting "Off". | Nothing happens. |
| 6.5 | Pencil Pro: squeeze, with each of the settings above for squeeze. | The same as the double-tap. |
| 6.6 | Two quick taps of the *tip* on empty board (not the barrel). | Two dots stay two dots. |
| 6.7 | Two quick taps of the tip on a text box. | Two dots; the box is not opened. |
| 6.8 | Write ":" and "i" quickly on an imported PDF page. | The marks stay; the page is never selected. |
| 6.9 | Setting "Switch between current tool and eraser": hover the tip over a PDF page and double-tap the barrel. | The eraser, as on empty board; the page is not selected. |

The barrel double-tap (and the squeeze) **follows the system preference**
(6.1–6.5), wherever the tip hovers. The tip itself has no double-tap (§8.2).

## 7. Fingers without a Pencil (§4.4, §21) — *fresh*

| # | Do | Expect |
|---|---|---|
| 7.1 | Draw with one finger. | It draws. |
| 7.2 | While drawing with one finger, add a second. | The scribble disappears (nothing committed, no Undo step) and the two fingers pinch. |
| 7.3 | Same with the Stroke eraser over some strokes. | What was erased before the second finger stays erased, as one Undo step. |

## 8. Trackpad and mouse (§2.4)

| # | Do | Expect |
|---|---|---|
| 8.1 | Two-finger scroll on the trackpad. | The board pans, both axes. |
| 8.2 | Pinch on the trackpad. | The board zooms around the pointer. |
| 8.3 | ⌘ + scroll. | Zooms around the pointer. |
| 8.4 | ⌥ + scroll. | The brush size changes in steps; the preview shows. |
| 8.5 | Shift + scroll with a mouse wheel. | Pans sideways. |
| 8.6 | Click and drag with the trackpad or mouse. | Draws (also with Pencil only on: a mouse is not a finger). |
| 8.7 | Shift + drag. | Pans. |
| 8.8 | Move the pointer over the board with the Pen. | The brush preview follows; it hides when the pointer leaves the board. |
| 8.9 | Hover over toolbar buttons. | The hover look of §14.3, and a 1 px lift. |

## 9. Hardware keyboard (§15)

| # | Do | Expect |
|---|---|---|
| 9.1 | D, V, K, O, P, N, X, F, L, S, C, G, R. | The tool, brush or shape of §15 each time. |
| 9.1b | T with the pointer over the board. | A text box at the pointer, being edited. |
| 9.2 | ⌘Z, ⇧⌘Z, ⌘Y. | Undo, redo, redo. |
| 9.3 | Hold ⌘. | The system overlay lists Undo, Redo, Copy, Cut, Paste. |
| 9.4 | ? | Key caps appear on the toolbar and in the menus; again hides them. |
| 9.5 | Open a menu; Escape. | Only the menu closes. |
| 9.6 | Select strokes with V and a marquee; Backspace. | They are deleted, one Undo step. |
| 9.7 | ⌘C then ⌘V with a selection. | A copy appears at the pointer, without a paste alert (the content is the app's own). |
| 9.7b | Copy a picture in Photos or Safari; ⌘V on the board. | iPadOS may ask for permission to paste, once; the picture is added. |
| 9.10 | While editing a text box: Escape; and Backspace with an active picture. | Editing ends (an empty box is removed); the picture is deleted, one Undo step. (Neither key can be typed by the simulator's test keyboard.) |
| 9.11 | 1–9 with the sticker drawer open; two digits within 600 ms. | That sticker is placed at the pointer; "12" places sticker 12. |
| 9.8 | ⋯ menu with and without the keyboard attached. | The "Shortcuts" tile is there only with a keyboard. |
| 9.9 | Letters with ⌘, Ctrl or ⌥ held. | Ignored by the board. |
| 9.12 | In the library: Select, tap two cards, then Backspace; Undo; Select again, ⌘A, then Escape. | Backspace asks to move the 2 items to Recently deleted; ⌘A selects every card on the page; Escape ends selecting (§17.2). (The simulator's test keyboard types neither Escape nor Backspace.) |

## 10. Screen and system (§1, §14.1, §17.9, §19)

| # | Do | Expect |
|---|---|---|
| 10.1 | Rotate the iPad; use Split View and Stage Manager sizes. | The middle of the board stays in the middle. The toolbar stays centred, scrolls sideways when too narrow, never wraps. |
| 10.2 | Narrow Split View, open ⋯ and the shape menu. | Menus stay inside the window and clear of the rounded corners. |
| 10.3 | Draw near every screen edge and corner. | No system gesture steals the stroke start (the board defers the edge gestures); the home indicator still works with a second swipe. |
| 10.4 | Long-press on the board with a finger. | No selection, no callout, no magnifier. |
| 10.5 | Draw, press the Home gesture at once, kill the app from the switcher, open it. | The stroke is there (the board is saved when the app leaves the foreground). |
| 10.6 | Draw, undo some, relaunch. | The board as it was left; Undo is empty (history is per session, §12). |
| 10.7 | Turn on Reduce Motion in Settings. | Toolbar and menu changes have no animation. |
| 10.8 | VoiceOver over the toolbar. | Every control has the name of §14.2 and says whether it is chosen. |
| 10.9 | Set Auto-Lock to 1 minute (Settings → Display & Brightness). Open a board, draw once, then leave the iPad alone for 3 minutes. Go back to the library and wait 2 minutes. Then open a board, draw once and leave it for 17 minutes. | On the board the screen stays on (§17.9). In the library it dims and locks as usual. After 15 minutes with no input on the board it dims and locks; a touch after waking takes the lock back. |

## 11. Text boxes (§9.6) — phase 6

| # | Do | Expect |
|---|---|---|
| 11.1 | Text tool; tap the board with a finger, then with the Pencil. | A box at that point, the keyboard up, the box above the keyboard (the board moves if it has to). |
| 11.2 | Type three lines with the on-screen keyboard. | The box grows downwards; the text does not jump when editing ends. |
| 11.3 | Write into the box with the Pencil (Scribble on in Settings). | The handwriting becomes text in the box. Scribble's scratch-out and join gestures work. Nothing is drawn on the board. |
| 11.4 | With Scribble off, Pencil on the box being edited. | The caret moves; drag selects text. |
| 11.5 | Type `$x^2$` and `$$\int_0^1 x\,dx$$`, end editing. | The formulas are set as on the web, sharp at every zoom; the box is as tall as what it shows. |
| 11.6 | Turn "Render LaTeX" off in ⋯. | The source text shows; on again brings the formulas back. |
| 11.7 | Drag a corner of the box; drag its top edge. | Resizes (never smaller than 130 × 44); moves. One Undo step each. |
| 11.8 | With Pencil only on, tap the board with a finger in the Text tool. | No box (a finger pans). |
| 11.9 | Dictation, an emoji, Swedish and Greek letters. | They appear; letters the font lacks come from the system's fonts. |
| 11.10 | Zoom to 25% and 400% with a page of text and formulas; pan fast. | Text stays sharp once the fingers stop; panning stays at the display's frame rate. |

## 12. Selection and clipboard (§9, §9.8) — phase 6

| # | Do | Expect |
|---|---|---|
| 12.1 | Select tool; drag a marquee over ink, text and a picture in front. | The frame with four corner handles around all of it. |
| 12.2 | Drag inside the frame; drag a corner; with Pencil and with a finger. | Moves; scales evenly from the opposite corner. Smooth, one Undo step each. |
| 12.3 | Tap the frame. | The edit menu: Copy, Cut, Delete. |
| 12.3b | Copy something. Rest a finger on an empty part of the board for half a second (Select tool, or Pencil only on). Then the same with the Pencil lying on the glass. | A menu with **Paste** at the finger; choosing it pastes there, selected. No system "allow paste" alert. With the Pencil down or just lifted: no menu. |
| 12.4 | Copy; open another app that takes pictures (Notes); paste. | A PNG of the selection. |
| 12.5 | Copy on one iPad; paste on another signed in to the same Apple ID (Universal Clipboard). | The same content, as board items. |
| 12.6 | Pencil only on: finger in the Select tool. | Pans; selects nothing. |

## 13. Pictures and PDF (§10) — phase 6

| # | Do | Expect |
|---|---|---|
| 13.1 | Split View with Photos: drag a photo onto the board. | It lands where it was dropped, at most 80% of the view wide. The board shows that it accepts the drop. |
| 13.2 | Drag three photos at once; drag from Files and from Safari. | All arrive, stacked downwards with the spec's gap; one Undo step per file. |
| 13.3 | ⋯ → Add photo. | The system photo picker; **no permission question** (the picker runs outside the app). The chosen photos are added. |
| 13.4 | ⋯ → Add file; choose a PDF and a PNG from iCloud Drive. | Both are added; a file that is still in the cloud is downloaded first. |
| 13.5 | A photo taken in portrait, one in landscape, a Live Photo, a HEIC, a screenshot with transparency. | All upright (EXIF), HEIC becomes JPEG, transparency is kept. |
| 13.6 | A scanned PDF of 50+ pages (100 MB or more if you have one). | "Rendering pages k/n…" counts up, the board stays usable for panning, the app is not killed for memory. Note the peak in Xcode's memory gauge. |
| 13.7 | A PDF of more than 80 pages. | The first 80, and the warning card "Only the first 80 of n pages were added." |
| 13.8 | A password-protected PDF; a .docx; an SVG. | The error card for each (SVG cannot be read on iPad). |
| 13.9 | Select a picture (Select tool, or a finger double-tap with Pencil-only off); drag its handle; the move grip; Send to back / Bring to front. | Resizes keeping its shape, moves, and changes layer; ink over a picture at the back stays visible. |
| 13.9b | Landscape, Pencil-only on: import a portrait photo and a PDF from the toolbar (Photos, Files). With the Pencil drag the move grip, then zoom out and drag the resize handle; undo twice. | The grip sits below the toolbar and the status bar and moves the page; the handle resizes it; each undo takes back one of them (issue #9). |
| 13.10 | Import ten photos, kill the app, open it. | All ten are there (files are kept on the device). |

## 14. Stickers (§11) — phase 6

| # | Do | Expect |
|---|---|---|
| 14.1 | Select something; Stickers → Save selection. | Sticker 1 with a small picture of it. |
| 14.2 | Tap a sticker in the drawer. | It is placed in the middle of the view (or at the pointer with a trackpad), selected. |
| 14.3 | Delete a sticker; relaunch. | Gone; the rest keep their numbers and survive the relaunch. |

## 15. Sign-in and the library (§17.1, §18) — phase 7a

Use a build that points at a server you may write to (`ios/Config.xcconfig`).

| # | Do | Expect |
|---|---|---|
| 15.1 | Fresh install; open the app. | The sign-in page: "Altu Draw", the email field with the keyboard up. No permission questions. |
| 15.2 | Type your email; Continue; type the code from the email (also: use the code the keyboard suggests from Mail). | The library. A wrong code says so and keeps the field. |
| 15.3 | New folder, New board; rename both; drag a board onto a folder; open the folder; use the breadcrumb. | As the web app: names are selected for typing, Return commits, the board moves. |
| 15.4 | ⋯ on a card → Move…, Delete; open Recently deleted; Restore; Delete now; Empty. | The dialogs and wording of the web app; "N days left" counts from 30. |
| 15.5 | Sign in to the same account in the web app; make a folder and a board there. Bring the iPad app to the front. | They appear within a few seconds, without pulling anything. |
| 15.6 | Run from Xcode with the launch argument `-altu-draw.lang sv` (there is no visible language switch yet, as on the web). | "tavla", "tavlor" and the Swedish wording of Recently deleted and of the plan notice; the rest is in English, as on the web. |
| 15.7 | With a pointer: rest it over a toolbar button and a "Clear board" tile. | The button lifts 1 px with the lighter background; the tile turns red-tinted. |

## 16. Saving, offline and two devices (§16, §17.2–§17.5) — phase 7a

| # | Do | Expect |
|---|---|---|
| 16.1 | Draw on a board; open it in the web app on a computer. | The strokes are there within about two seconds of lifting the Pencil. The account button's dot is yellow while sending, green after. |
| 16.2 | Draw in the web app while the iPad shows the same board. | The iPad shows it when it next checks (at most 30 s, or at once after switching away and back). Nothing you were drawing is lost. |
| 16.3 | Aeroplane mode. Draw, add a photo, save a sticker, make a new board. | Everything works. The dot is red; the account panel says how many changes are kept on this device. |
| 16.4 | Kill the app while offline; open it; still offline. | The library and the boards open from the device, with everything from 16.3. |
| 16.5 | Network back. | The dot goes yellow then green without touching anything; the web app has it all, the photo included. |
| 16.6 | Draw a stroke and press Home at once (and again: swipe the app away at once). | The stroke is in the web app. For the swipe: it is there after the app is next opened. |
| 16.7 | Draw on the same board on the iPad and in the web app while both are offline; reconnect both. | Both end with both sets of strokes. |
| 16.8 | Delete a board in the web app while it is open on the iPad. | The iPad says the board was deleted and offers the library. |
| 16.9 | A long session: an hour of notes on one board, with photos. | No pauses while writing; the dot returns to green; memory in Xcode stays flat. |
| 16.10 | Leave the app in the background overnight; open it. | Still signed in; changes made elsewhere appear. |

## 17. Sign-out and what the device keeps (§17.7) — phase 7a

| # | Do | Expect |
|---|---|---|
| 17.1 | Account → Sign out… → Sign out, online with everything sent. | The sign-in page. |
| 17.2 | In Xcode's Devices window, download the app's container (or check in the Files app that the app shows no folder). | No database, no picture files, nothing in Caches or tmp. Settings keep only Pencil only and the language. |
| 17.3 | Copy a selection, then sign out. Paste in Notes. | Nothing of the board is pasted. |
| 17.4 | Offline with unsent changes: Account → Sign out…. | The warning that N changes were not sent, with "Sign out anyway" and "Cancel". |
| 17.5 | Sign in as another account on the same iPad. | An empty library (or that account's own); nothing of the first account. |
| 17.6 | Delete the app with unsent changes; reinstall. | The sign-in page: the Keychain item does not sign the new install in to an account whose data is gone. If it does, note it for the lead. |
| 17.7 | An iCloud or computer backup of the iPad, restored to another device. | The app starts signed out with nothing in it. |

## 18. The paywall and a sandbox purchase (§17.8) — phase 7b

**Set-up.** A build signed for `se.altu.draw` (TestFlight, or Xcode with the
team's provisioning) against a server with billing on and Apple's keys set
(docs/BILLING.md), and a **sandbox Apple Account** (App Store Connect → Users
and Access → Sandbox) signed in under Settings → Developer → Sandbox Apple
Account. In the sandbox a month renews every 5 minutes and a year every
hour, up to 12 times. Use a new Altu Draw account and a new sandbox account
for each of 18, 20 and 21.

| # | Do | Expect |
|---|---|---|
| 18.1 | On the free plan with 3 boards, press "New board". | The paywall opens: "Altu Draw Plus", the limit text, what happens after cancelling, Yearly and Monthly with the App Store's prices for the sandbox account's storefront (349 kr / 49 kr in Sweden), the yearly price also per month, "Renews automatically …", Terms and Privacy links that open, "Restore purchases", "Not now". |
| 18.1b | The same with a sandbox account of a storefront outside the EU and EEA (e.g. United States). | The line under the button ends after "… Settings → Subscription." — no "Price incl. VAT.". With a Swedish storefront it is there. |
| 18.2 | Switch the app to Svenska in Settings and open the paywall again. | Everything is in Swedish; the prices are still the App Store's. |
| 18.3 | Choose Monthly and press the button. | The button names the price ("Subscribe – 49 kr/month"). Apple's sheet shows the same product and price. After confirming, the paywall closes, Settings → Subscription shows Plus, Monthly, the renewal date and "Manage subscription", and "New board" works. |
| 18.4 | Start a purchase and cancel Apple's sheet. | Back on the paywall, no error text, nothing bought. |
| 18.5 | Turn on flight mode and press the button. | "No connection. This needs the internet." on the paywall; nothing bought. |
| 18.6 | Sandbox account with "Ask to Buy" (or interrupted purchase enabled in the sandbox settings): buy. | "The purchase is waiting for approval. Plus is unlocked when it goes through." After approving, Plus arrives without doing anything in the app (at the latest when it comes to the front). |
| 18.7 | In the web app, sign in to the same account. | Settings → Subscription shows Plus bought in the iPad app, with the text that it is managed in the App Store; no Stripe button. |
| 18.8 | Wait for a renewal (5 minutes) with the app open, then closed. | Plus stays; the renewal date moves. The server's `subscriptions` row follows (App Store Server Notifications). |

## 19. Restore (§17.8) — phase 7b

| # | Do | Expect |
|---|---|---|
| 19.1 | Delete the app, install it, sign in to the account that bought. | Plus is there at once (it is the server's answer; nothing to restore). |
| 19.2 | Same Apple Account, sign in to a **different** Altu Draw account, open the paywall, "Restore purchases". | "This Apple Account's subscription belongs to another Altu Draw account. Sign in to that account to use it."; the second account stays on the free plan. |
| 19.3 | An Apple Account that never bought: "Restore purchases". | "No Altu Draw Plus purchase was found for this Apple Account." Apple may ask for the password first; cancelling that leaves the paywall as it was. |
| 19.4 | Buy while the server is unreachable (block it, or stop it on a test server), then let it back and bring the app to the front. | First "The purchase went through, but we couldn't reach the server to unlock Plus …"; after coming to the front Plus is there without a second purchase. |

## 20. The free trial (§17.8) — phase 7b

| # | Do | Expect |
|---|---|---|
| 20.1 | New sandbox account: open the paywall. | Yearly says "7 days free, then 349 kr per year"; the button says "Start 7-day free trial – then 349 kr/year". Apple's sheet shows the free week and the price after it. |
| 20.2 | Start the trial. | Plus at once; Settings → Subscription shows Plus, Yearly and the date the trial ends and the first payment is taken. Note what it says. |
| 20.3 | A sandbox account that already had the trial: open the paywall. | No trial text; the button says "Subscribe – 349 kr/year". |
| 20.4 | Cancel during the trial ("Manage subscription" → cancel). | Settings shows that Plus ends on the date and will not renew. After the trial ends (sandbox: minutes) the plan is Free. |

## 21. Manage, cancel and what happens when Plus ends (§17.8) — phase 7b

| # | Do | Expect |
|---|---|---|
| 21.1 | Settings → Subscription → "Manage subscription". | Apple's subscription sheet opens over the app, showing "Altu Draw Plus" with both plans. |
| 21.2 | Settings → Subscription → "Withdraw from contract". | Apple's "Report a Problem" page opens in Safari. |
| 21.3 | With Plus, make 5 boards and edit them in a known order. Cancel, and wait for the period to end. | Plan: Free, "Your subscription has ended …", "5 of 3 boards used". The 2 boards edited longest ago carry "Read-only" in the library; the other 3 open and edit as before. Nothing is deleted. |
| 21.4 | Open a read-only board. Try the Pencil, a finger, paste, ⌘Z, the tools. | The toolbar says "Read-only"; the notice explains, with "Subscribe" and "Export". Nothing draws, pastes or undoes; pan and zoom work. |
| 21.5 | "Export" on the notice, then "Export everything". | The share sheet opens with one zip; saved to Files it contains every board as .acb and JSON, read-only ones included. |
| 21.6 | Delete two boards (move to Recently deleted). | The read-only boards become editable; "New board" still shows the paywall until a board is deleted for good or Plus is bought. |
| 21.7 | Subscribe again from a read-only board's "Subscribe". | The board becomes editable without leaving it. |
| 21.8 | An account whose Plus was bought on the web (Stripe test mode): Settings → Subscription and the paywall. | "You already have Plus", the text that it is managed on the web at the site's address, and no button or link that leads to a checkout or to Stripe. |

## 22. Settings, export, change email, delete account (§17.8) — phase 7b

| # | Do | Expect |
|---|---|---|
| 22.1 | Open Settings from the account panel, in portrait and landscape, and with the app in a narrow window. | One dialog in the upper part of the window that scrolls when it is taller than the window; "×" and a tap outside close it. |
| 22.2 | Change email: enter a new address. Read the two emails. | The code step; with the code from the new address the email in Settings changes and the old address is told. A sign-in with the new address works. |
| 22.3 | With a code field in focus (on iPadOS 26 the number pad is a floating panel over the field), press the button under it — in change email, in delete account and on the sign-in page. | The first tap puts the number pad away or presses the button; in no case is the button out of reach or the dialog moved. Note which, and whether the panel hides text that is needed. |
| 22.4 | Export everything with pictures and stickers in the account; choose "Save to Files". | One zip; opened on a Mac it holds `boards/*.acb`, the JSON, folders, stickers and pictures. Cancelling the share sheet leaves no file behind in the app (check after sign-out: section 17). |
| 22.5 | A board's card menu → "Export". | A zip with that board alone. |
| 22.6 | Delete account, on the free plan: read the warning, "Send code", enter the code from the email, "Delete my account". | The sign-in page. Signing in again with the address makes a new, empty account. The web app on another device is signed out at its next request. |
| 22.7 | Delete account with an App Store subscription running. | The warning also says that deleting does not cancel the subscription and that it is cancelled under Apple's subscriptions, with a button that opens Apple's list. |
| 22.8 | About: "Source code", "Licences", Terms, Privacy, Support, the contact address. | Each opens (the web pages in Safari, Licences in the app, the address in Mail); the version is the build's. |
| 22.9 | VoiceOver through the paywall and Settings. | Every price is read with its plan, the chosen plan is announced as selected, every button has a name, and the dialog keeps the focus. |

## 23. Sign in with Apple and Google (§17.1) — needs real credentials

Build with `AUTH_PROVIDERS = apple,google` against a Supabase project where
both providers are set up (docs/SUPABASE-CLOUD-SETUP.md §1.8) and an App ID
with the Sign in with Apple capability. The simulator and the UI tests stand
in for Apple's and Google's parts; only a device and real credentials prove
them.

| # | Do | Expect |
|---|---|---|
| 23.1 | Sign-in page with the providers on, in English and Swedish, portrait and landscape. | "Sign in with Apple" (the system's black button) above "Sign in with Google" (white, the four-colour G), the same size; the Hide My Email line; "or"; the email field. |
| 23.2 | Sign in with Apple, sharing the real address, on a new address. | Face ID / passcode sheet asks for the email only (no name). The library opens, empty. Settings: "Sign-in methods: Email code · Apple (address)". |
| 23.3 | Sign out, Sign in with Apple again with the same Apple Account. | The same account; the device starts from an empty copy (new replica id) and catches up. |
| 23.4 | With an account made by emailed code for the same address as a Google account: Sign in with Google. | The same account and library (identities are linked by verified address). Settings lists Email code and Google. |
| 23.5 | Sign in with Apple choosing Hide My Email. | A new, separate account; Settings shows the …@privaterelay.appleid.com address and the relay note. A code sent to that address arrives in the real inbox (needs the sending domain registered with Apple). |
| 23.6 | Cancel each sheet. | Back on the sign-in page with no message. |
| 23.7 | Google sheet: is it ephemeral? Sign out, Sign in with Google again. | Google asks for the account again (no cookie kept). |
| 23.8 | Delete an account that uses Apple: "Continue with Apple", confirm, "Delete my account". | The account is gone; under Settings → Apple Account → Sign in with Apple, Altu Draw is no longer listed (the server revoked it; needs `APPLE_SIWA_*` on the web server). |
| 23.9 | A Release build with `AUTH_PROVIDERS` empty. | The sign-in page exactly as before: no buttons, no line. |

