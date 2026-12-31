# MailVerdict for iOS

[![Free checks](https://github.com/frederikberg/mail-verdict-ios/actions/workflows/free-checks.yml/badge.svg)](https://github.com/frederikberg/mail-verdict-ios/actions/workflows/free-checks.yml)
[![Release](https://img.shields.io/github/v/release/frederikberg/mail-verdict-ios)](https://github.com/frederikberg/mail-verdict-ios/releases)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](https://opensource.org/licenses/MIT)

Native SwiftUI client for [MailVerdict](https://github.com/frederikberg/mail-verdict), a
self-hosted mail client with an AI spam layer: mail, and against a server that carries them, its
calendars and contacts. This app talks to a MailVerdict backend over its REST and SSE API — it
never speaks IMAP, SMTP, CalDAV or CardDAV itself, and the web UI there is the source of truth for
what this app ports.

## Connecting

On first launch, enter the backend's URL and tap **Sign in with Zitadel**: the app asks the server
which provider to use (`GET /api/auth/config`), opens it in the system browser sheet (PKCE, the
redirect `mailverdict://auth/callback`) and keeps the session alive by refreshing the token, so
you stay signed in until you sign out. The share extension and Shortcuts use the same session.
Administrators see the server-wide settings under Advanced; ordinary users do not.

Signing in is the only way in: the server accepts only the tokens its identity provider issues,
so the app has no field for a pasted key, no basic auth and no "no credential" mode. A phone that
still holds one of those from an earlier version is asked to sign in. The token set is held in the
Keychain, everything else in `UserDefaults`.

Every request carries the phone's name in `X-Device-Name`, so the server's list of signed-in
devices can show it (iOS reports the generic model name, such as "iPhone", unless the device name
entitlement is granted). Signing out first removes the phone's push registration on the server and ends its
sign-in in the server's device list (best effort, a few seconds at most), then revokes the refresh
token at the identity provider and clears the phone, push keys included, and a server that revokes the device from its list signs the app out the next
time it asks, with the message "This device was signed out".

Settings > Access Keys lists the agents, scripts and other clients that sign in as you (the
server's access keys), what each may do, and signs one out; attaching a key and changing what it
may do happen on the web.

Settings > Rules shows what happens to incoming mail as sentences, grouped by what each rule does,
with a switch per rule, reordering within a group, delete, pause all, the version history and the
per-account spam and orders switches; new rules are described to the assistant and the rule editor
stays on the web. Adding an account offers Gmail and iCloud presets that need only the address and an
app password.

## Your devices and your Mail Key

Your mail on the server is encrypted. This iPhone is one of the things that open it, and most of the
time you notice nothing of that.

- **The first time** the app shows your Mail Key. Save it in Passwords or as a PDF: you need it only to
  set up a new device when no other device is at hand. It counts as a way back in once you have filled
  it in, which the app asks for on another day.
- **A new iPhone** is let in from a device you already use: it shows two digits, you type them there
  and confirm with Face ID. Or use the Mail Key. A set-up begun elsewhere and never finished can be
  taken over with *Set Up Here*.
- **After a restart of the server** the first of your devices unlocks it: this one does so when the app
  opens, or in the background on a push, without asking you anything. Until then lists show what is
  saved on the phone, under "Catching up since 03:02".
- **Settings > Security** lists everything that is set up or signed in, and the ways back in. For a lost
  phone choose *Lost or Stolen: Remove and Change All Locks* when you remove it. *What the Operator Can
  See* is the server's own account of what whoever runs it can still read.
- **AI providers** get your mail only once you agreed to them: with one switch at set-up, in one question
  on Mailboxes when the server moves to another provider, and with a switch each under Security. Until
  then, and after a no, mail works without them.

The key this phone holds stays in its Keychain, on this device only, and is in no backup. What you wrote
and have not sent is in the phone's own backup.

## Reading offline

Mail you have opened and the lists you have visited stay readable without the server: on a plane,
on a train, or while the server or the VPN in front of it is down.

- **What is kept:** the conversations opened most recently in the reader with their inline images
  and sender photos, the newest rows of the lists visited most recently, each folder's role
  (Inbox, Trash, …) so actions on saved mail are offered as online, and the Mailboxes overview.
  It is kept per server, in the app's Caches directory, bounded in count and size by
  `MVOfflineCache.Budget`, and readable only while the phone is unlocked. iOS may reclaim it under
  storage pressure; signing out deletes it.
- **When it is used:** only when a read fails because the server cannot be reached (no network, a
  host that does not answer, a timeout, or a 502/503/504 from the proxy). Any other answer from the
  server is shown as it is. Mailboxes falls back to its last overview the same way, however old.
- **What you see:** a capsule at the top of the list and the reader — "Offline", or "Server
  unreachable", with when the copy on screen was saved — and the list subtitle reads "Offline"
  without a network, or "Connecting…" while the server does not answer. A message that was never
  opened says it is not saved on this device.
- **Actions:** read, star, archive, delete, move and junk are queued on the device and sent when
  the connection is back, as they always are; the list says how many are waiting. Everything else
  that needs the server (sending, search, verdict feedback, loading images, attachments, Show in
  Folder, Select All, Mark All as Read, Empty Folder, pull to refresh) fails with a message saying
  why, such as "No internet connection."
- **Short hiccups:** a read that fails because the connection dropped or the proxy answered 502/504
  is asked again shortly before anything shows an error, and a read that hears nothing gives up
  well before the system's one-minute timeout (both in `MVReadRetryPolicy`). A network loss
  shorter than `MVNetworkStatus.defaultOfflineGrace` does not show as offline, and the live
  connection reconnects as soon as the network returns. Writes are never repeated by the
  transport; mail actions are retried by the app's action queue, which knows whether an attempt
  may already have landed.
- **Coming back online:** as soon as the network or the live connection returns, saved lists and
  messages are read again, and those that had nothing saved load. A copy shown while the live
  connection stayed up (a timeout or a 503) is read again on a short, bounded schedule
  (`MVSavedCopyRetry`). A saved list is replaced by the server's answer, never merged with it; a
  saved message the server no longer has leaves the screen; a message is marked read only once
  the server has answered for it.

## Calendar and contacts

A server whose `GET /api/me` lists `calendar_contacts` in `features` (one whose PostIMAP mirrors
calendars and contacts) offers two more areas. A person with a calendar server finds Mail,
Calendar and Contacts on a bar at the bottom of the root screens; a person without one finds a
row on Mailboxes that sets one up through the assistant or the web, which Not Interested puts
away, and Settings → Calendar and contacts leads to the same place. Against a server that does not
list the feature, or an older one, the app is the mail app alone. The phone keeps the server's last
answer, so a launch without a connection keeps the areas a person had.

- **Calendar:** the List with a week strip, Day, 3 Days, Week and Month; an event's page with its
  guests, links and the person's answer; a quick sheet that reads a typed line ("Lunch tomorrow
  12:30") and the full form, both kept as drafts; answering invitations with a reminder and the
  overlap named; the invitations list with Not now; search; calendars, their colours and
  reminders; Birthdays from the contacts; moving an event by dragging it. Calendars are readable
  offline, and an event made offline is saved on the phone and sent once the server answers.
- **A change by mail:** when an organizer's change or cancellation arrives by mail and waits in the
  invitations list, the event's page says so and leads there; the event shows as it was until it
  is applied.
- **Contacts:** the whole address book kept on the phone, searched in every field, with groups, a
  row of the people recently in your mail and selecting several to mail, group or delete; a
  person's page with Mail, Call, Message and Directions, their newest mail and their next events;
  the form with photo, structured name and address, labels and birthday. An edit changes only the
  lines it touches, so other contact apps reading the same address book see the rest unchanged.
- **From mail:** a sender or recipient opens their page, a phone number in a mail can be added to
  a contact, an invitation's Open event opens the event, and a recipient chip in the composer
  shows the person over the message.
- **Notifications:** on first opening the calendar the phone asks whether it should remind. With
  Event reminders on it schedules its own copy of the next two days' reminders, so they come also
  without reception, and the server's push for the same reminder is one notification with it.
  Invitations notify with Accept and Decline. Both switches are in Calendar settings, per phone.
  A reminder for an event the organizer changed by mail ends "the organizer changed this, not
  applied yet"; one whose cancellation waits does not come.

## Orders and tickets

Orders & Tickets (from Mailboxes) is the wallet for what the server's order register collects from
mail and files.

- **Choosing a view:** a segmented control picks All, Orders or Tickets; the Open and Favorites
  chips narrow any of them and combine with it (Open + Tickets is what is still ahead). The choice
  survives a relaunch.
- **Tickets are a timeline:** by the day they are for, what is ahead above a "Today" marker and
  what has passed below. It opens with the marker in the middle of the screen and keeps it there
  until you first touch the list. Coming back from a ticket keeps your place; Today jumps back to
  the marker.
- **Key facts:** an order shows its numbers, dates, places, seats and amounts. A tracking number
  opens the carrier's page, a link opens in the browser, anything else copies on tap.
- **Codes:** the QR, Aztec and barcodes of a ticket show as thumbnails. Tapping one shows it
  fullscreen on white at full brightness with the display kept awake; leaving it, or the app
  leaving the foreground, puts the brightness back.
- **Files:** Add File and Add Photo on an order (and the plus on the list, which lets the server
  pick the order) send a document to be read into the order. HEIC photos are converted to JPEG
  first, since the server stores HEIC but cannot decode it. Documents of an order, mail attachments and added
  files alike, open in the system preview; an added file can be deleted.
- **Without reception:** the detail of every ticket you open, its codes, and the ticket timeline
  are saved on the device; the tickets for today and later are saved ahead of time whenever the
  list loads. They are used under the same rule as saved mail (only when the server cannot be
  reached) and the capsule says so.

## Assistant

The Assistant (at the top of Mailboxes) is the server's assistant for mail, calendar, contacts,
orders and rules. Chats live on the server, so a chat started on the web continues here and the
assistant keeps working while the app is closed.

- **Chats:** grouped Today, This week, Earlier; "Waiting for you" marks a chat with a question
  open. New Chat sits at the bottom edge. A chat left without a word is removed again. The message
  field empties the moment you send; a message the server refuses goes back into it.
- **What the chat shows is the server's:** every card, receipt, warning, button and chip is drawn
  from what the server sent; the app writes none of those sentences. Only the assistant's own
  words come from the model, and they render as plain Markdown without images, with links that
  show where they lead beside their words (site, path and query, shortened in the middle) and
  their full address before opening. An item of a kind this app does not know yet shows its
  fallback text.
- **Ask before changes:** the line under the title switches it for you on every device.
- **Receipts:** the changes one step made to many things of a kind fold into one line ("Moved 25
  mails to Newsletters") with one Undo, unfolding to the things it names. A step that failed says
  why.
- **Chips:** an event or a contact opens its page where calendar and contacts show, a read-only
  sheet otherwise; a mail, an order, an account or a folder opens its screen, and Back returns to
  the chat.
- **From a mail:** Options → Assistant asks about the mail, summarises it, drafts a reply or adds
  what it describes to the calendar; Add Rule… opens a chat about a rule for mail like it. The
  last three start the assistant at once with that request as your first message.
- **Files:** the paperclip beside the message field attaches photos or files (images and PDFs) for
  the assistant to read; a file in a message of the chat opens in Quick Look.
- **Technical details:** with Show Technical Details on (the chat's "…" menu, or Settings →
  Assistant), each answer, step and card offers the calls behind it, the model and the tokens.
- **Waiting for you:** when a chat stops for an answer (a card, a send or rule to confirm), a
  notification says so and tapping it opens that chat; no banner appears while that chat is on
  screen. It counts in the badge and goes away once the card is answered anywhere.
- **Settings → Assistant:** how much of this month's allowance is used, with what it cost in euros
  (an estimate from the tokens), your own Anthropic key (added, replaced or removed here; the
  server checks it with Anthropic first, and only its last four characters are ever shown, with
  no monthly limit while it pays), Ask Before Changes and Show Technical Details, and the notes in two parts: yours for the assistant, and what it noted
  on its own; both can be corrected. Text typed there stays on the phone until it is saved or
  discarded.
- **Adding an account:** Accounts → Add Account asks only for the address (for calendars and
  contacts, a line about what to add), then opens a chat in which the assistant says what the
  provider needs, asks for the password in a key card, finds the servers and tests the sign-in;
  the card opens a field of its own with Paste and a button showing what was entered. Set Up by
  Hand Instead is the form. A password is typed only into a key field, sent only to the
  server's secret routes and kept nowhere on the phone; one a server refuses at sign-in shows as
  refused in Keys and is entered again there. Where the server's assistant cannot set accounts up,
  Add Account opens the form with the server's reason above it.
- **First open:** with no mail account, Mailboxes is one field, Your Email Address, and Continue
  opens the same setup chat; Settings stays below it. Where the assistant cannot set accounts up,
  an Add Your Mail Account button opens the form with the server's reason.

## Sharing into MailVerdict

MailVerdict appears in the iOS share sheet for files, images, text and links (it may need switching
on once: scroll the sheet's app row to More and enable it). The sheet offers two things:

- **Add to Orders:** each file is sent to the orders pipeline, which reads it and places it on an
  order or ticket. Images are fitted to 2,000 px on the long side and HEIC becomes JPEG, since
  Orders reads only PNG and JPEG among images.
- **New mail in an account:** saves a draft in that account with every shared file attached and
  no recipient. The composer does not open; the draft is in Drafts afterwards. The account used
  last is listed first. A draft from the sheet takes up to 20 files and 32 MB together, because
  the extension builds the upload in memory; bigger selections are attached in the app.

The extension reads the backend address and credential from the Keychain group the app already
holds, so it needs no setup of its own; the app publishes the address on launch and withdraws it on
sign-out. If the app is signed out or the server refuses the credential, the sheet says to open
MailVerdict. A share is sent from inside the sheet, which has to stay open until it finishes.

## Shortcuts

The Shortcuts app lists MailVerdict's actions: New Message, New Assistant Chat (a new chat with
the keyboard up), Open Tickets, Tickets, Open Orders,
Orders & Tickets, Open Unified View (asks which one), Search Mail, New Event (the calendar with
its quick sheet up) and New Contact. Each brings the app to the front on that screen, so Add to
Home Screen on a shortcut built from one makes a one-tap icon. The same actions answer Siri and
Spotlight. Where the calendar and contacts do not show, New Event and New Contact open the page
that sets a calendar server up, or say that the server does not offer them.

New Message, New Assistant Chat and Open Tickets are also controls, for Control Center, the Lock Screen and the
Action button: add them from Control Center's edit mode, under MailVerdict.

## How it is arranged

Almost everything lives in `MailVerdictKit`, a local Swift package. **The package builds and
tests on Linux; the app target compiles only on macOS.** That split is the whole architecture:
package code is proven in seconds for free, app-target code is proven only when a macOS runner
runs — so views stay thin, and anything a unit test could catch lives in the package.

| Path | What |
|---|---|
| `MailVerdictKit/` | the logic and its tests |
| `MailVerdict/` | app target: views, and the few things needing an Apple framework. A buildable folder, so new files need no project edit |
| `MailVerdictNotify/`, `MailVerdictShare/`, `MailVerdictControls/` | the notification service extension, the share extension and the controls (a WidgetKit extension), each its own target and bundle id |
| `SharedIntents/` | the App Intents a control runs, compiled into both the app and `MailVerdictControls` |
| `MailVerdict.xcodeproj` | written by hand, small, not regenerated by any tool |
| `Config/` | xcconfig; `MARKETING_VERSION` comes from the git tag via CI |
| `Tooling/` | checks that catch macOS-only compile errors without a Mac; `sim/` is the simulator lane the `Mac` workflow runs, usable on any Mac |
| `fastlane/` | build, sign, upload — the same lanes locally and in CI |

## Building and checks

The package needs only a Swift toolchain, 6.2.4 or later, on any platform (6.2.1 fails to link the
tests on Linux):

```
swift build --package-path MailVerdictKit --build-tests && \
  swift test --package-path MailVerdictKit --skip-build
swift format lint --recursive --strict MailVerdictKit MailVerdict MailVerdictNotify MailVerdictShare MailVerdictControls SharedIntents
```

Scans for what only a Mac would otherwise find: `./Tooling/parse-swift.sh` checks the app and
extension sources for syntax errors without an iOS SDK, `./Tooling/swift6-lint.py` flags Swift 6
constructs that compile on Linux and fail on a Mac, and `plutil -lint
MailVerdict.xcodeproj/project.pbxproj` validates the hand-written project file after an edit.

The app target needs Xcode. CI builds it on a macOS runner.

## CI

Checks run on pull requests only; `main` runs nothing, and the `Validation` job of `Free checks` is
the required gate.

| Workflow | Answers | Runner | Runs on |
|---|---|---|---|
| `Free checks` | compiles, tests pass, formatted; nightly, the vendored API contract still matches the backend | Linux | pull requests, manual dispatch, nightly |
| `Mac` | the app target compiles and the built bundle declares what it needs; with the simulator lane (manual dispatch only) it also boots the app, screenshots every registered screen (fixture mode, no backend needed) and queries the debug bridge | macOS | pull requests that change the app, package, extension or project (through `Free checks`), manual dispatch, and before every `Release` upload |
| `Release` | signs the app, checks the archive carries none of the debug-only code (`Tooling/debug-hooks.sh`), and ships it to TestFlight | macOS | a `v*.*.*` tag, manual dispatch |
| `Walk` | the simulator build against a real, seeded MailVerdict server (mail-verdict's development stack on a Linux runner, reached over an SSH forward through a Cloudflare quick tunnel), signed in through the app's own sign-in; a picture, the accessibility tree and the debug bridge's answers per step of `Tooling/walk/walk.sh` | Linux and macOS | manual dispatch |

A dispatch can ask one question: `gh workflow run mac.yml -f only=list,reader-default` runs just those
screens, and `-f script=<path>` sources a probe from the branch after them.

`Mac` publishes a screenshot per registered screen plus the device log as artifacts, because every
automated assertion in that job can pass while the screen renders nothing.

## Releasing

Push a `v*.*.*` tag, or dispatch the workflow. The tag is the single source of truth for the
version; the build number is the CI run number. TestFlight builds expire after 90 days;
dispatching with `refresh_tag` rebuilds an existing release under a new build number to keep an
installed copy launching.

After each upload the `distribute` job attaches the build to the internal group and to the external
group named `Friends`, gives it its "What to Test" text and, for a build that has not been
reviewed yet, submits it to Beta App Review once the review contact is set (Apple reviews the first build of each version). The
external group and its public link, the beta description and the review contact and demo sign-in
are set up once per app with the App Store Connect API. A build that cannot reach external testers
fails the job rather than passing silently.
