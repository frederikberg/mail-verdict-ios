# Porting backlog

Deferred parity work against [mail-verdict](https://github.com/frederikberg/mail-verdict)'s web
UI — entries that need an Xcode/simulator or a real device to verify, never a field, an enum case
or a `CodingKey`. Those are cheap and get ported immediately, not listed here. Append-only: add an
entry, never edit or reorder another agent's.

## Entry format

```
### <what> — web anchor: <path or symbol>
Needs a device because: <one line>
```

Remove an entry once it is ported. A backlog that keeps finished work reads as a list of things
still owed, and the next agent either redoes them or stops trusting the file.

## Backlog

### A mid-row swipe right archives without popping the screen — web anchor: n/a (native gesture)
Needs a device because: the edge-swipe-to-go-back gesture and a mid-row swipe-to-archive gesture
share the same screen edge; only a real touch can tell whether the reader's and the list's own
content-pop disable/restore agree when pushing and popping.

### Swipe actions: full right archives, full left deletes (no snap-back), short left shows Options + Delete — web anchor: n/a (native gesture)
Needs a device because: `UISwipeActionsConfiguration`'s full-swipe threshold and the row's removal
animation are driven by real touch velocity, not reproducible from a script. In Trash, a full-swipe
Delete Forever must ask and leave the row in place until confirmed.

### A two-finger pan enters select mode and ticks rows — web anchor: n/a (native gesture)
Needs a device because: `shouldBeginMultipleSelectionInteractionAt` only fires for a genuine
two-finger touch. Under Select All, every visible row must show ticked, and unticking one must
exclude it.

### The measured row height holds at the smallest and largest Dynamic Type sizes — web anchor: n/a (native accessibility setting)
Needs a device because: Dynamic Type categories are a device/simulator accessibility setting: no
row may clip, and changing the category while the reader is open must keep its row in place.

### Open, Back returns to the same row and offset — web anchor: n/a (native scroll restoration)
Needs a device because: `/list/state`'s first-visible-row id and `offsetInRow` must match before
and after Open/Back, and again after an archive performed from the reader while it's open —
UIKit's own scroll-position bookkeeping isn't exercised by the fixture sweep's scripted navigation.

### Rows scroll correctly under the glass nav bar and bottom bar — web anchor: n/a (native chrome)
Needs a device because: `contentInset`/`adjustedContentInset` under the translucent bars, and
whether the first row is hidden under the nav bar at the top, only render on real glass materials.

### The search field's placement in select mode, and a five-action bottom bar — web anchor: n/a (native toolbar)
Needs a device because: `DefaultToolbarItem(kind: .search, placement: .bottomBar)` removing itself
when select mode starts is a layout question a screenshot sweep with no scripted select-mode entry
doesn't exercise end to end.

### navigationSubtitle reads "Updated …" / "Filtered by: Unread" — web anchor: n/a (native subtitle)
Needs a device because: `navigationSubtitle` rendering under the inline title is an iOS 26 API
with no Linux or prior-art compile check; only a real render confirms the two lines read right
together.

### Relaunch lands on the saved row at the same point — web anchor: n/a (native persistence)
Needs a device because: `MVListPositionStore`'s anchor restoration runs through a real app
relaunch (process death, not just a screen navigation), which the fixture sweep's scripted
per-screen launches don't reproduce.

### The literal swipe-revealed-buttons screenshot — web anchor: n/a (native gesture)
Needs a device because: nothing in `mac.yml` drives a real swipe gesture (`idb ui swipe` would be
the mechanism); `list-swipe-options` currently captures the Options sheet a swipe opens, not the
mid-swipe reveal itself.

### reader.js works with page JavaScript off — web anchor: ui/src/components/email-renderer (fit-to-width, find, canvas toggle)
Needs a device because: the injected `WKUserScript`'s fit-to-width `zoom`, the Custom Highlight
API find, and the canvas (dark/light) toggle all run inside a real `WKWebView` content process.

### The pager stands still while a message is zoomed — web anchor: n/a (native gesture)
Needs a device because: pinch-to-zoom and the scroll-view delegate's zoom forwarding need a real
pinch gesture; the pinch-end backstop that re-enables paging is itself gated on a genuine gesture
ending.

### A horizontal swipe pages at zoom 1 and pans after a pinch — web anchor: n/a (native gesture, Photos-style paging)
Needs a device because: distinguishing "paging swipe" from "panning swipe" depends on
`gestureRecognizerShouldBegin`'s real-time zoom-scale check during an actual touch sequence.

### Find in Message highlights paint inside the declarative shadow root — web anchor: n/a (native WKFindInteraction)
Needs a device because: the Custom Highlight API's paint-only find has no `<mark>` fallback built,
and a `UIFindInteraction` panel only opens with a real find gesture/keyboard shortcut.

### The screen-edge swipe goes Back; a mid-screen right swipe pages to the newer message — web anchor: n/a (native gesture)
Needs a device because: both gestures share similar start geometry; only real touch disambiguates
edge-pop from mid-screen paging.

### The fixture newsletter's contentWidth equals boundsWidth at zoom 1 — web anchor: n/a (native WKWebView layout)
Needs a device because: `/reader/state`'s `contentWidth`/`boundsWidth` comparison needs the page
actually laid out and fit-to-width applied inside a real web view.

### Zoomed-edge handoff: overshoot pages, a small sideways move never pages, a mid-content drag only pans — web anchor: n/a (native gesture, `MVZoomEdgeHandoff` tunables)
Needs a device because: the 24 pt slop, the 30%-of-width/600 pt-per-second commit thresholds, and
the spring-back are all tuned against real finger movement, not a scripted drag.

### setHTMLUnsafe swapping a message body from the canvas toggle or a verdict update — web anchor: n/a (native WKWebView API)
Needs a device because: `setHTMLUnsafe` is a real `WKWebView` content-process API with no Linux or
simulator-only substitute for confirming the swap is seamless (scroll, zoom and find state kept).

### Attachment long-press menus, `.eml` share, and the Event Details sheet — web anchor: n/a (native long-press, share sheet)
Needs a device because: long-press context menus and the system share sheet both need a real touch
and a real extension host process.

### Content inset under the glass bars in the reader — web anchor: n/a (native chrome)
Needs a device because: same as the list's inset check — translucent-material insets only render
on real glass.

### TextKit 2 draws NSTextList markers correctly (disc/circle/square, decimal, box/check) with consistent nested indent — web anchor: ui/src/components/compose (list rendering)
Needs a device because: `includesTextListMarkers` and marker glyph rendering are TextKit 2 drawing
behavior with no Linux equivalent.

### A tap in a checklist item's marker column toggles it — web anchor: tiptap task-list markup (ComposeHTMLSerializer's target shape)
Needs a device because: the tap target for the marker column versus the text itself needs a real
touch to confirm it doesn't also move the caret.

### Return/Backspace list semantics, and dictation/CJK input stays undisturbed — web anchor: n/a (native IME/dictation)
Needs a device because: marked text from dictation or CJK input only exists during a real IME
session; a simulator has no dictation and no CJK input method by default.

### Aa swaps keyboard and format panel, with active states and the 📎/🔗 menus — web anchor: ui/src/components/compose toolbar
Needs a device because: `inputAccessoryView` swapping and active-state highlighting are keyboard
and rendering behavior that needs the real keyboard to appear.

### HTML paste from Safari/Notes/Mail keeps structure; image paste goes inline; no stray paste banner — web anchor: n/a (native pasteboard)
Needs a device because: the system pasteboard's real HTML/webarchive representations, and the edit
menu's paste-banner heuristic, only exist with a real copy source.

### An inline image tap opens the size sheet; Remove is undoable — web anchor: ComposeImageAttachment (size menu: Small/Medium/Large/Full Width/Remove)
Needs a device because: `NSTextAttachment` tap handling inside a live `UITextView` needs real
touch dispatch through TextKit 2.

### The growing text view keeps the caret visible above the keyboard — web anchor: n/a (native caret/keyboard)
Needs a device because: `revealCaret` scrolling the sheet's enclosing `UIScrollView` as the
keyboard rises is real keyboard-avoidance behavior.

### Swipe-down on a dirty composer shows Save/Discard/Cancel; a clean one swipes away — web anchor: n/a (native sheet dismissal)
Needs a device because: `DismissAttemptObserver`'s presentation-controller delegate proxy only
intercepts a real interactive swipe-to-dismiss gesture.

### The recipient token field: separators commit, Backspace rhythm, blur commit, invalid-text styling, suggestions — web anchor: ui/src/components/compose recipient input
Needs a device because: a `UITextField`'s real keyboard input (Return, comma, semicolon,
Backspace-Backspace) and blur timing need actual typing to confirm.

### From grouped by account with 2+ accounts, hidden with one address — web anchor: ui/src/components/compose From picker
Needs a device because: the menu's actual grouped layout only renders in a live `Menu`.

### The Photos picker returns named JPEGs; `.fileImporter` reads files — web anchor: n/a (native pickers)
Needs a device because: `PHPickerViewController` and the system document picker are real iOS UI
with no simulator-free substitute, and the security-scoped resource access they grant only works
live.

### The quote card expands, its web-view height is measured, and its links stay inert — web anchor: ui/src/components/quote-card
Needs a device because: the collapsible `WKWebView`'s `contentSize` measurement
(`didFinish` + 400 ms) depends on real web-view layout timing.

### The undo-send capsule countdown, Undo restoring inline images/chips, and the "Too late" failure — web anchor: ui/src/components/undo-send-capsule (UNDO_TOAST_LABELS)
Needs a device because: the `TimelineView`-driven countdown and the race against a message
actually sending server-side both need real wall-clock time passing.

### The sent toast, a staged send producing the capsule, and the failure banner — web anchor: ui/src/components/compose (submit flow)
Needs a device because: confirming the right toast/capsule/banner appears depends on a real
network round trip to the backend's outbox endpoint, including its timing (staged vs. immediate).

### composer-empty and composer-reply capture the loaded composer correctly — web anchor: n/a (fixture-mode screenshot)
Needs a device because: this is the rendered result of every item above; a single screenshot is
the cheapest confirmation that the composer as a whole reads right once a device is in hand.

### Notification banner decrypts while the phone is locked — web anchor: ui/src/hooks/use-push.ts
Needs a device because: the extension reads its content key from the shared Keychain group with
the phone locked, and only a real APNs push reaches it.

### Banners for alerts dismissed elsewhere are withdrawn by the next push — web anchor: src/mail_verdict/push/envelope.py (resolved ids)
Needs a device because: removing other delivered notifications from inside a notification service
extension only runs on a device.

### A silent read-sync push clears banners and sets the badge in the background — web anchor: src/mail_verdict/alerts/resolve.py (announce_alerts_dismissed)
Needs a device because: iOS delivers background pushes to a real device only, and throttles them.

### Mark as Read from a banner, with the app not running — web anchor: n/a (native notification action)
Needs a device because: a notification action launching the app in the background needs a real
push.

### `.scrollPosition(id:anchor:)` genuinely restores scroll position and collapse state on Mailboxes and Search — web anchor: n/a (native SwiftUI List scroll restoration)
Needs a device because: SwiftUI's own scroll-restoration behavior on `List` cannot be exercised
from the Linux toolchain, and the fixture sweep's single-screenshot-per-screen shape never
navigates away and back to test restoration.

### Spam Review's and Mailboxes' folder-row swipe actions and context menus — web anchor: ui/src/pages/spam-review-page.tsx, ui/src/components/mailboxes
Needs a device because: gesture shapes on a live `List`/`UITableView` row need real touch, the
same reasoning as the list's own swipe checks above.

### Int field's stepper range renders sanely — web anchor: ui/src/components/settings (generic category renderer)
Needs a device because: the generic settings renderer's `Stepper` over a wide integer range has
never been seen rendered; confirm the control itself handles it, not only that `Int.min...Int.max`
doesn't crash (bounded already: a `Stepper` over `Int.min...Int.max` traps when it renders).

### JSON editor's `TextEditor` keyboard behavior and live validity check — web anchor: ui/src/components/settings (object/array field editor)
Needs a device because: a monospaced `TextEditor`'s real keyboard interaction and
`.fragmentsAllowed` validation leniency for a bare array/object edit need a live keyboard.

### Folder Order & Visibility's and Account Order's drag reorder — web anchor: ui/src/pages/account-settings (folder/account ordering)
Needs a device because: `EditButton`-driven drag reorder is a real-touch gesture, not exercised on
a simulator or device so far.

### Unified Views' per-folder multi-select Menu stays open per tap — web anchor: ui/src/components/unified-views-setup
Needs a device because: confirming a `Menu` + `Button` combination keeps the menu open across
repeated taps (rather than dismissing after the first) needs a live menu interaction.

### Confirmation dialog wording fits at a real device width — web anchor: ui/src/components/settings, ui/src/components/accounts (delete/confirm dialogs)
Needs a device because: text wrapping in a system alert is a rendering question only a real (or
simulator) screen width settles, and none of these were given more than a glance so far.

### Settings fields commit on focus loss and when the screen is left — web anchor: ui/src/components/settings (generic category renderer)
Needs a device because: a shared `FocusState` driving the blur-commit on every field kind, and
setting it to `nil` in `.onDisappear` to flush whatever was still focused when the screen was
popped, both depend on SwiftUI's real focus/teardown timing — not reproducible on the Linux
toolchain or the fixture screenshot sweep. Confirm: type into an int/decimal/text field, leave it
focused, and navigate back without pressing Return or the keyboard's Done — the edit must have
reached the server, not just the local text state.

### The legacy-group Keychain migration actually runs on a real install — web anchor: n/a (Keychain access group split)
Needs a device because: `PushKeychain.migrateFromLegacyGroupIfNeeded()`'s decision logic
(`MVKeychainMigrationPlan`) is package-tested, but the real `SecItemCopyMatching`/`SecItemAdd`
calls against two distinct access groups, and the credential's own explicit-group query finding
an item written before this change, both need a device already holding a pre-split install —
there is no such install to upgrade on a simulator or in fixture mode. Confirm on the existing
TestFlight install: after updating, push still delivers a real banner (not the generic fallback)
with no re-registration, and the stored backend credential is still read with no re-sign-in.

### The composer actually takes focus on open, and the keyboard raises — web anchor: ui/src/components/compose (autofocus on mount)
Needs a device because: `becomeFirstResponder()` deferred a turn past `makeUIView`, on a
`UIViewRepresentable` that is not yet attached to a window at the point it is called, is a timing
assumption the Linux toolchain and the fixture screenshot sweep (one static screenshot, no
keyboard) cannot exercise. Confirm: opening a new message raises the keyboard in To; opening a
reply or forward raises it in the body with the caret above the quote card, not inside it.

### Reader screenshots actually paint before being captured, and a plain message opens dark — web anchor: n/a (fixture-mode screenshot)
Needs a device because: the paint gate and the dark-canvas rule are covered by package tests and
by the sweep's own pass/fail, but nobody has looked at a resulting screenshot yet to confirm
reader-default no longer shows black and that a plain message's body is genuinely dark.

### The zoomed reader screenshot is genuinely pinched, not merely requested — web anchor: n/a (fixture-mode screenshot)
Needs a device because: a WKWebView's `setZoomScale` reportedly does not take; the entry now fails
the sweep instead of publishing a false positive, but whether it passes, or needs reading real
pinch-gesture zoom as its own device-only check instead, is unknown until that run happens.

### The quoted-text pill renders correctly in the reader and the composer — web anchor: n/a (fixture-mode screenshot)
Needs a device because: the CSS and SwiftUI changes compile but have not been seen; reader-default
and composer-reply are both fixture screenshots that would show it.

### tel:/sms: links and detected phone numbers actually hand off — web anchor: n/a (no equivalent web behavior)
Needs a device because: the confirmation alert and the `UIApplication.open` call are untestable
from the package, and a simulator's own telephony support may limit what the handoff looks like
there versus a real device.

### The native loading placeholder is visible and looks right on a cold launch — web anchor: n/a (no equivalent web behavior)
Needs a device because: the fixture sweep's own paint gate means no screenshot it takes will ever
show the placeholder; only watching a real cold launch confirms it replaces the black flash rather
than adding a visible flicker of its own.

### Account badges and contact photos appear on every row of a unified view — web anchor: ui/src/components/mail-list (account badge)
Needs a device because: the list controller now reconfigures a cell whenever what it draws changes,
including context that lands after the rows; the controller is UIKit and compiles only on macOS.
Confirm: open the Unified Inbox and Sent with grouping on and off, and leave and re-enter each —
every row shows its account badge, with no row missing it.

### A message opens without a visible wait — web anchor: n/a (native prefetch)
Needs a device because: the touch-down and on-screen prefetch, the synchronous first document from
the thread cache and the web view prewarm are timing on a real network and a real WebContent
process. Confirm: a row near the top opens with its content already drawn, with no spinner; paging
to a neighbour is instant; a message changed elsewhere still shows its current state after a beat.

### Select mode's bottom bar is Archive, Delete and Options — web anchor: n/a (reader bar parity)
Needs a device because: toolbar layout. Confirm: with rows ticked, the bar shows Archive and Delete
on the left and an Options menu on the right holding Mark, Star, Move to… and Junk (Not Junk in the
Junk folder); all three disable with nothing ticked.

### "Connecting…" only appears when the connection is genuinely down — web anchor: n/a
Needs a device because: scene-phase transitions and a real network. Confirm: switching away and
back never flashes "Connecting…"; airplane mode shows it after a few seconds and clears within a few
seconds of turning it off.

### Any message in a thread can be made the open one, and Reply answers it — web anchor: ui/src/components/mail/thread-message.tsx (Open this message), reading-pane.tsx (ReplyBox source)
Needs a device because: reader header layout and the web view control tap. Confirm: expanding an
older message offers "Open this message" (a small target icon beside its date); tapping it swaps
the primary message in place — the same row, no folder navigation, since the whole thread is
already loaded in one page — and the other messages collapse above it; Reply/Reply All/Forward
then target that message, not the newest, and it gets marked read. The web moves folder scope
because it re-fetches per message; ported as an in-page switch instead, since the iOS reader
already renders the full conversation as one document (`ConversationDocumentBuilder`) regardless
of which message is open. The web's own move of its per-message light/dark switch has no
equivalent here: iOS never had a labelled button for it — the switch is already scoped to
whichever message is primary, via the reader's Options menu.

### The reader's actions reach the list at once — web anchor: ui/src/hooks/use-mails.ts (useMailAction)
Needs a device because: the reader closing onto the list and the list controller applying the
change are UIKit transitions. Confirm: open the only message in a folder and Archive — the reader
closes onto a list that is already empty, with no row flashing and disappearing; star or mark a
message unread in the reader and go Back — the row already shows it; Move to… from the reader slides
on to the next message and the moved row is gone from the list.

### Actions wait out a bad connection — web anchor: ui/src/hooks/use-mails.ts (useMailAction)
Needs a device because: `NWPathMonitor`, a real network dropping, app relaunch and the row and
reader chrome. Confirm: in airplane mode, archive a message and star another — the archived row
leaves at once, the starred row shows a small spinner after a moment and the list subtitle reads
"1 action waiting for the network"; turn the network back on — both reach the server within a few
seconds with nothing left waiting. Archive offline, quit the app from the switcher, relaunch online
— the message stays out of the list and is archived on the server. Archive offline and tap Undo —
the row comes back and nothing reaches the server. Move a message to a folder that was deleted on
another client — the row comes back with a red mark and an error toast offering Retry. The reader's
subtitle reads "Waiting for the network" while its message's change is waiting. Row height does not
change for either mark.

### Actions that need a decision, and actions finishing in the background — web anchor: ui/src/components/layout/actions-indicator.tsx
Needs a device because: the bottom capsule and confirmation dialog, `beginBackgroundTask`, and the
subtitle chrome. Confirm: archive a message, lock the phone within a second — the archive reaches
the server (check on the web) without unlocking. Move a message to a folder another client just
deleted — "1 failed" appears in a capsule at the bottom of the list; Retry resends, Discard puts the
row back. In airplane mode, archive a message and leave the phone for over an hour, then turn the
network on — nothing is sent, the capsule reads "1 action not sent", Send Now archives it and Discard
brings the row back. An idle reader shows no empty subtitle line under its title.

### Folders are not emptied or deleted under unsent actions — web anchor: ui/src/components/sidebar/folder-manage-dialog.tsx
Needs a device because: the Mailboxes context menu and toast. Confirm: in airplane mode, move a
message out of a folder, then long-press that folder — Empty Folder… and Delete Folder… each show an
error toast instead of their confirmation; back online, once the move has gone, both confirmations
appear as usual.

### Live stream reconnects sanely on a weak connection — server anchor: GET /api/events
Needs a device because: only a real mobile link accepts a connection and drops it again. Confirm:
with the app open on mobile data, move between coverage and none (or leave and rejoin a network)
several times, then count `GET /api/events` in the server's own log for that period — attempts are
seconds apart and back off, never hundreds in a few seconds, and the list reconnects and shows new
mail afterwards without a relaunch.


### Glacier storage: every screen built, needs a real device pass — web anchor: ui/src/components/layout/app-sidebar.tsx, ui/src/components/mail/move-to-folder-popover.tsx, ui/src/components/accounts/accounts-page.tsx
Needs a device because: package tests prove the logic, but nothing on Linux renders a SwiftUI
view or a WKWebView. Every piece is built and unit-tested at the package level: Mailboxes' sidebar
shows the glacier row with its own snowflake icon and offers neither "New Folder Inside…" nor
"Delete Folder…" on it; the Move picker (swipe sheet, context menu, select-mode bulk move, and the
reader's own "Move to…") offers the glacier as a target and confirms with the count and "leaves
the mail server for good" before sending the move — and a message just moved in is never shown
under its old id afterward, since the server hands that id to a genuinely new row rather than
relocating the old one and neither the single-message nor the bulk response carries the new id
back, so the list simply drops the row from view instead of guessing at an id it does not have,
the same as moving to any folder the current view is not showing; permanently deleting a glaciered
message (swipe, context menu, and the reader's own bottom bar and Options, all already reading
Delete Forever instead of Delete the same way a Trash message does) confirms with "this is the
only copy" and sends the `confirm` flag the server requires for it — proved end to end against a
recorded request body, not only against the action-set logic; the same is now true of Select mode
within the glacier's own list — mark read/unread, star/unstar, move, archive and delete all
resolve a glacier selection server-side, by id and by the glacier as scope, so Select is offered
there again, with only the junk toggle held back (spam rulings on glaciered mail are still
refused) — Mark All as Read is offered too, since it only ever needs a timestamp from the
selection-count endpoint, never the count itself; Empty Folder… stays withheld specifically for
the glacier, because that endpoint's own count still resolves against the live mail table alone
and would always read 0, which the bulk request's own count check would then refuse against
whatever actually exists — revisit once that endpoint gets a glacier branch too; account settings
has the switch, the automatic-sweep-days field (now captioned with what a number means and that
blank means moving only by hand), editable only once the account exists, with the same
leave/clear/set shape trash and junk retention already use; Account Detail's own summary line
reads "On, sweeps after N days" / "On, manual only" / "Off"; the sync toggle's optimistic update
no longer drops the glacier fields (a real bug, covered by a package test that was watched failing
first); opening the glacier's own folder shows its mail list and lets a glaciered message open in
the reader, where it carries a provenance banner (with a corrected snowflake icon — an earlier
version merged lucide's twelve subpaths into one path string, which silently broke every subpath's
positioning past the first) naming where it used to live, its body and attachment still render.
Every fix in this and the previous three rounds was watched failing first; a whole-corpus
fixture-coverage test proves every fixture route the glacier reader page calls is actually served,
and the vendored API contract is synced to the server's current commit. Registered for the
screenshot sweep: `list-move-picker` (the picker with the glacier row visible), `list-glacier` (the
glacier's own list, Select and Mark All as Read offered, Empty Folder… withheld),
`list-glacier-select-mode` (a selection ticked within it, the bulk toolbar and Options menu
visible), `account-edit-glacier` (the edit sheet, scrolled to the switch, the days field and its
new caption), `reader-glacier` (a glaciered message with an attachment, provenance banner, and
Delete Forever in the bottom bar); the existing `mailboxes` and `account-detail` entries also show
a glacier-enabled account/folder now. Confirm: enable a glacier on an account (through the web UI
or the app's own edit sheet), open Mailboxes for that account and see the Glacier row with its
snowflake icon and no rename/delete in its menu; open the move picker on a message, choose
Glacier, and confirm the alert names the count and says the mail leaves the server for good, both
for a single message and for a multi-select bulk move, and both from the list and from the
reader's own Options "Move to…", and confirm the moved message is no longer shown anywhere under
its old id; move a message into the glacier, then open it and permanently delete it, confirming
the "only copy" alert appears and the message is actually gone afterward; open the glacier's own
folder, confirm Select and Mark All as Read work (tick a few rows, use the bulk toolbar and
Options menu — archive, delete, move, mark read/unread, star/unstar), confirm the junk toggle is
absent from the Options menu there, and confirm there is still no Empty Folder… in its "…" menu;
open a glaciered message and confirm the provenance banner (snowflake icon rendering correctly,
not as a scattered fragment), its attachment, and that the bottom bar reads Delete Forever; open
Search, tap the Folders chip for that account and confirm "Glacier" is offered as a scope (needs
no app code — the server already returns it, so this is a smoke check of the wiring, not new
logic); open account settings, scroll to (or confirm the screenshot sweep already scrolled to) the
Glacier section, and see the switch, the days field and its caption, matching what the web form
shows, and confirm saving it round-trips.

### One live stream for the whole app, not one per rebuild — server anchor: GET /api/events
Needs a device because: only a real session — moving between screens, leaving and returning to the
app, a push arriving — rebuilds the shell often enough for a second connection to accumulate, and
the extra ones are invisible on screen. Confirm: use the app normally for a few minutes, then count
`GET /api/events` and `GET /api/accounts/<id>/folders` in the server's own log over that period —
single figures, never hundreds inside one second — and check that the mail list keeps loading while
an action is waiting for the network.

### Tapping a link offers opening in the app or in the system browser, in one tap — web anchor: n/a (native confirmation dialog)
Needs a device because: `confirmationDialog` layout and the resulting handoff can only be judged on
device. Confirm: tap a link in a message and see one dialog with "Open in App" and "Open in
Browser" (no browser named), no second tap needed for either; "Open in App" opens the in-app
browser view as before, "Open in Browser" leaves the app for whatever browser is set as the
system default (not necessarily Safari).

### Restoring a glaciered message needs its own confirmation everywhere it can start — web anchor: `ui/src/components/mail/reading-pane.tsx`'s `pendingGlacierRestore`
Needs a device because: `GlacierRestoreWarning`'s wiring (the row's swipe sheet and context menu
Archive, the reader's Archive and its own "Move to…", the list's select-mode Archive/Trash/"Move
to…", and a new bulk "Delete Forever" for a glacier-scoped selection) is package logic already
covered by `MailVerdictKitTests`, each watched failing first, but every alert's actual title,
wording and button placement is unverified until seen on a real screen. Confirm: with a message
already in the glacier, swipe it and choose Archive from the sheet — the alert must appear before
anything happens, naming the restore, not perform it straight away; open it in the reader and press
Archive, then its own "Move to…" to an ordinary folder — same gate, same wording; in select mode,
tick a glacier-folder selection and use the bottom bar's Archive and Trash, and the Options menu's
"Move to…" to an ordinary folder — each confirms before acting; still in select mode, confirm the
Options menu now also offers a destructive "Delete Forever" for a glacier-scoped selection, naming
the count and the "only copy" wording, and that confirming it actually removes the selection for
good. Undo/Discard on a glacier move (`MVIntentLedger.reversal(of:)`) is also package-tested
(watched failing first) but worth a device pass too: move a message into the glacier, let the
action fail once (turn the network off at the right moment) so it backs off, then Discard it from
the attention banner — the message must not silently reappear outside the glacier; a reversed
glacier move would be an unconfirmed restore, exactly what this whole entry exists to prevent.

### Moving an order's mail to another order — web anchor: ui/src/components/orders/order-picker-dialog.tsx
Needs a device because: the target picker and its network write aren't ported to the phone this
release, only remove-from-this-order is. Confirm: from an order's mail row, move it to another
order and check both orders' mail counts and identifiers updated correctly, and the source order's
summary is queued for a rewrite.

### Merging two orders — web anchor: ui/src/components/orders/order-picker-dialog.tsx
Needs a device because: the merge target picker isn't ported to the phone this release. Confirm:
merge one order into another and check the target's mail count and identifiers combine correctly
and the source order disappears with none of its mail touched.

### The "Look through recent mail…" catch-up dialog — web anchor: ui/src/components/accounts/accounts-page.tsx
Needs a device because: it triggers real, billed model calls against a live account, which a
screenshot sweep must never do. Confirm: for an account with orders bundling on, run a dry run and
check the reported count against the real mailbox, then run it for real and watch the orders queue
drain to zero.

### A Wallet pass document opens in Quick Look, not Wallet — web anchor: ui/src/components/orders/order-detail.tsx
Needs a device because: `PKAddPassesViewController` needs a physical pass and a real Wallet app;
Quick Look substitutes for it this release and never offers "Add to Wallet". Confirm: open a
`.pkpass` document from an order and check whether Quick Look's own pass preview is enough, or
whether the missing "Add to Wallet" affordance is worth a dedicated pass sheet later.

### Scroll position holds after Back from an opened mail — web anchor: ui/src/components/orders/order-detail.tsx
Needs a device because: whether `NavigationStack` keeps the detail view's scroll position across a
push/pop is a claim about UIKit's own view lifecycle, not verifiable from a screenshot. Confirm:
open a mail from the middle of a long order, back out, and check the list is still scrolled to
where it was rather than reset to the top.

### Orders list: swipes, long-press menu and filter field — web anchor: ui/src/components/orders/orders-page.tsx, ui/src/lib/order-actions.ts
Needs a device because: swipe, long-press and the search field's behaviour inside a `List` are
gesture and UIKit-lifecycle claims. Confirm: on the orders list, swipe a row from the left edge
to close or reopen it and from the right edge to favorite or unfavorite it (each shows a toast and
the row updates in place); long-press a row and check the menu offers Favorite, Close, Seal,
Rewrite Summary and Delete Order… with "Add no more mail" under Seal (a two-line menu item is the
part to look at); pull the filter field down, type, and check the list narrows after a pause and
shows "No matching orders" when nothing fits; pick Favorites from the filter menu and check an
empty list reads "No favorites yet".

### Merging an order from the list and detail menus — web anchor: ui/src/components/orders/order-actions.tsx
Needs a device because: merge still has no target picker on the phone, so the shared order menu
omits the web's "Merge into another order…" entry. Confirm: once the picker exists, add the entry
to `OrderActionSet` and check both menus and the merge confirmation.

### Copy link to this message in the reader's Options menu — web anchor: ui/src/components/mail/reading-pane.tsx (`messageLink`)
Needs a device because: it writes `<server origin>/?message=<id>` to the pasteboard, and whether
the copied link opens that message in the web UI is a check across the phone and a browser.

### Search time window: the clock menu, the slider overlay and the custom range sheet — web anchor: ui/src/components/search/time-picker.tsx, ui/src/lib/search-window.ts
Needs a device because: the two-thumb slider is a custom drag gesture over the whole track, and
the overlay is a transparent full-screen cover; neither compiles on Linux nor can be judged
without a finger. Confirm: tap the clock beside Text/Semantic and check the menu (four presets,
Slider…, Custom…, and Clear only while a window is active); pick Slider… with nothing chosen and
check it opens with the full range and the chip reads "<date> – now"; drag a thumb by finger
anywhere near it (it should follow the finger, snap weekly, never cross the other thumb) and check
the search re-runs once on release, not per tick; close it by tapping the dimmed backdrop and by
the X and check the selection stays; reopen and check the thumbs sit where they were left. In
Custom… check the keyboard offers digits and the hyphen, Apply stays disabled for `12-10-2026` or
a start after the end, and a valid range shows as `YYYY-MM-DD – YYYY-MM-DD` in the chip. Check the
clock turns accent-coloured while a window is active and the chip clears it.

### Tiered semantic results and the "Less likely" divider — web anchor: ui/src/components/search/search-page.tsx
Needs a device because: it is a list row inserted into the results `List`, whose scroll
restoration (`scrollPosition(id:)`) the divider's id now takes part in. Confirm: with Semantic on,
search a topic with many mails and check the likely group has no header, "Less likely" appears once
before the second group, both groups run newest first, and leaving to the reader and coming back
restores the scroll position.

### Semantic search shows full-text matches first, then swaps in the tiered list — web anchor: ui/src/components/search/search-page.tsx
Needs a device because: the muted list, the header label and the list swap are rendering and timing
claims, and the unavailable path needs a server that answers 503. Confirm: with Semantic on, type a
query and check the full-text rows appear muted under "Searching by meaning…" before the grouped
list replaces them (no spinner on the label); with nothing matching in full text, the empty area
reads "Searching by meaning…" instead of "No results found"; against a server whose embedding
provider is unreachable, the full-text rows stay at normal strength under "Semantic search is
unavailable right now"; moving the time window with the same text updates the list without the
muted interlude; scroll position and the open reader still behave after the swap.

### Mailboxes and list counts follow a sync burst quietly — web anchor: ui/src/hooks/use-sse.ts
Needs a device because: the logic is unit-tested at the package level, but how often the overview
re-renders under a real sync, and that no stale count shows, only shows on a screen. Confirm: with
the app on Mailboxes while a large folder syncs (or a folder is emptied from the web UI), unread
counts and the unified rows update every second or so without the list jumping or a tap being lost,
and the badge and the notice about unsent mail still change when alerts or the outbox do; open a folder,
read a message, go back: the count in the reader's title ("Inbox · N") matches the folder.

### Reading offline: saved lists and conversations, the offline capsule — web anchor: n/a (native offline cache)
Needs a device because: the cache, the fallback and the reconnect logic are unit-tested in the
package, but the capsule, the subtitle and real airplane mode (`NWPathMonitor`, iOS's own error
codes) only show on a device. Confirm: open a folder and a few messages, switch on airplane mode,
relaunch: the list shows its rows under "Offline · Saved …" and the subtitle reads "Offline"; a
message opened before draws with the capsule over its header and is not marked read; a message
never opened says it is not saved on this device; Archive queues ("1 action waiting for the
network"), Show in Folder and an attachment say the connection is missing; switch airplane mode
off: the capsule leaves, the list refreshes in place without jumping, the opened message is marked
read, the queued archive goes out. Also with Wi-Fi on but the server unreachable (VPN off): the
capsule reads "Server unreachable".

### Saved copies give way to the server's answer — web anchor: n/a (native offline cache)
Needs a device because: the replacement, the retry schedule and the path-restored trigger are
unit-tested in the package, but a real network loss, `NWPathMonitor` timing and the list keeping
its place while its rows are replaced only show on a device. Confirm: open a busy folder, go
offline for long enough that many messages arrive, relaunch offline, then turn the network back
on: the saved rows are replaced by the current ones, the capsule leaves, and no old row stays
below the new ones. With the VPN off long enough for a message to time out, then on again while
the app stays open, the saved copy is replaced within about a minute without touching anything.
Delete a message on the web while it shows offline from a saved copy on the phone, then reconnect:
the reader says it no longer exists. After signing out and into another server offline, Mailboxes
shows none of the first server's accounts.

### The ticket timeline opens with today in the middle and lets go at the first touch — web anchor: `components/orders/`
Needs a device because: the centring is held by repeated `scrollTo` calls while the list settles, and released when `onScrollPhaseChange` reports the reader's own touch; only a real finger tells whether a flick right after opening is obeyed or pulled back. Confirm: Tickets opens with the Today marker mid-screen on a phone with many tickets either side; a quick swipe in the first second stays where it was dragged; Open or Favorites, then switching kind, each start at Today again; after a pull to refresh the list does not jump.

### A ticket's code is fullscreen at full brightness and the brightness comes back — web anchor: `components/orders/`
Needs a device because: `UIScreen.brightness`, the idle timer and the scene-phase release have no effect on a simulator. Confirm: set the brightness low, open a code: the screen goes to full and does not dim or lock; close it: the earlier brightness returns; open it, press the side button or swipe to the app switcher, come back: brightness returns on leaving and rises again on coming back; the code scans at a real gate or from another phone's camera.

### Tickets work without reception — web anchor: n/a (native offline cache)
Needs a device because: the fallback is unit-tested and the simulator sweep photographs a saved copy answering a 503, but real airplane mode, `NWPathMonitor` timing and file protection on a locked phone only show on a device. Confirm: with the app on the ticket timeline while online, wait a few seconds, switch on airplane mode, force-quit and relaunch: the timeline shows under the capsule, a ticket for today opens with its code thumbnails and the code opens fullscreen, a ticket you never opened but that is for today or later does too; the tracking link and Add File say the connection is missing.

### Adding a file and a photo to an order — web anchor: `components/orders/`
Needs a device because: the Files and Photos pickers, a HEIC photo converted to JPEG and a document from another app only exist on a device. Confirm: a PDF from Files, a photo taken as HEIC and a screenshot each appear in the order's Documents as "Analysing…" and then as documents (the order reloads itself); a file the server refuses (an unsupported type) stays listed with the server's reason and can be dismissed; Add File on the list creates or finds an order and the list updates by itself; deleting an added file asks first.

### Sharing a file into Orders or a new draft — web anchor: n/a (native share sheet)
Needs a device because: the share sheet, its extension host process, the Keychain group shared between the app and the extension and the extension's memory ceiling exist nowhere else. Confirm: after updating, open MailVerdict once so it publishes the backend address; share a PDF from Files: MailVerdict is in the sheet's app row (More → switch it on if not); Add to Orders shows "Added", and the entry appears in Orders & Tickets by itself; a PDF, a photo taken as HEIC and a screenshot each arrive as documents; a Word file is stored and listed as a document. New mail in an account shows "Saved to Drafts in …", and the draft opens from Drafts with the files attached and no recipient; sharing the same selection again makes a second draft. Share a web link and selected text: each arrives as a small text file. With the app signed out the sheet says to open MailVerdict; with a wrong server address it names the connection error. Share three 12 MB PDFs at once and then a single 30 MB file: the draft refuses the three with the size line, Orders refuses the 30 MB file. Watch for the sheet closing the system way mid-upload on a slow connection: the next share reports that the last one stopped.

### Coming back from a ticket keeps the place, Today jumps — web anchor: `components/orders/`
Needs a device because: the list's scroll position across a push and pop only shows with real gestures. Confirm: scroll the ticket timeline far from the marker, open a ticket, go back: the same rows are on screen; Today brings the marker to the middle; scroll far down Orders past a page, open one and go back, the same for a search and Spam Review.

### Shortcuts land where they say — web anchor: n/a (native App Intents)
Needs a device because: the Shortcuts app, Add to Home Screen and a launch from a cold start exist nowhere else. Confirm: every action is listed under MailVerdict in the Shortcuts app; Open Tickets from a home-screen icon lands on the timeline at today with Tickets and Open on, from a cold start and from any other screen; Open Unified View offers the views; New Message with a composer already open leaves it alone.

### Controls open the app where they say — web anchor: n/a (native WidgetKit controls)
Needs a device because: Control Center, its edit mode and a control launching the app exist nowhere else. Confirm: after updating, open MailVerdict once; in Control Center's edit mode, Add a Control lists MailVerdict with New Message and Open Tickets, each at 1x1 with its symbol; New Message opens the composer and Open Tickets the ticket timeline at today with Open on, both from a cold start and with the app in the background; neither control shows an error instead of opening the app.

### Signing in with the server's single sign-on (Zitadel), and staying signed in — web anchor: n/a (native `ASWebAuthenticationSession`)
Needs a device because: the system browser sheet, its shared cookies with Safari and a refresh while the app sits in the background exist nowhere else; the app target compiles in a `Mac` run, which has no provider to sign in to. The code is in: `SignInView` offers "Sign in with Zitadel" (modes with a pasted token, basic auth or no credential sit under Advanced), `OidcSignInCoordinator` reads `GET /api/auth/config`, runs `ASWebAuthenticationSession` with the server's redirect scheme (no Info.plist entry: the session intercepts its callback) and exchanges the code, and `AppEnvironment.connect()` gives the API client and the live stream one `MVTokenRefresher` over `MVKeychainCredentialStore.tokenRefresher`. The share extension and the Shortcuts intents get a client from `signedInClient()` that renews through the same store, reading it before every renewal so the processes spend each refresh token once. Confirm: sign in with the Zitadel account (an existing browser session skips the password; the sheet closes by itself on the callback and the mail list loads); cancelling the sheet leaves the sign-in screen as it was; kill and relaunch: still signed in; leave the app for longer than the access token lives, come back: mail loads and the live stream is connected without a prompt; with the app untouched for that long, share a file into Orders from another app and run a Shortcut: both go through; disable the user on the server: the next request lands on the sign-in screen; with airplane mode on at the moment the token expires, nothing signs out; sign out clears the credential and the share extension then says to open the app.

### Admin settings are hidden from a user — web anchor: `components/settings/settings-page.tsx`
Needs a device because: the settings screen is in the app target. `MeStore` is built in `AppEnvironment.connect()`, loaded on connect and whenever the app returns to the foreground, and `SettingsScreen` lists Advanced only for the categories `MeStore.canOpen` allows; the category screen shows a lock message for a user who reaches one anyway, and Connection shows who is signed in and their role. Confirm: as an administrator Advanced lists Orders, Spam Verdicts, Assistant Model, Semantic Search, Retry and Pipeline; as an ordinary user the section is absent, and so are the rows after a role change once the app is reopened; neither shows an Advanced flash while the first answer loads.

### Per-folder AI switch and the Gmail and iCloud account presets — web anchor: `components/accounts/` (folder order and visibility, add-account form)
Needs a device because: both screens are in the app target and nothing in them compiles outside a `Mac` run. The models carry the field (`pipelineEnabled` on `FolderResponse`, `FolderOrderItem` and `FolderPrefsUpdate`); no screen reads it yet. Still to port: a sparkle toggle beside each folder in Folder Order that sends `pipeline_enabled`, and the Gmail and iCloud presets in the add-account form (servers filled in, a link to the provider's app-password page, only address and app password asked for; Google Workspace is unsupported). Confirm: a Gmail account's label folders start switched off while Inbox, Sent and Archive are on; toggling one persists across a relaunch; an iCloud or Gmail account is added with just an address and an app password and syncs.

### Device name, sign-out at the provider and a revoked device — web anchor: n/a (native sign-in)
Needs a device because: the sign-in sheet, the Keychain item and the share extension's process exist nowhere else; the package side (header, revocation request, status rules, item decoding) is covered by `MVRequestFactoryTests`, `MVOidcClientTests` and `MVApiClientOidcTests`. Confirm: a phone that still holds a pasted key or basic-auth pair from an earlier version lands on the sign-in screen after updating, and one holding a Zitadel sign-in stays signed in; the server's device list shows the phone under its name; signing out removes the session at Zitadel (the old refresh token is refused) and the share extension says to open the app; revoking the device in the server's list returns the app to the sign-in screen with "This device was signed out", from a REST call and when only the live stream was open; the Advanced section and its Test Connection are gone from the sign-in screen.

### Sign-out removes the push registration and the sign-in on the server — web anchor: n/a (native)
Needs a device because: APNs registration, the push content key in the shared Keychain group and the notification extension exist nowhere else; the ordering and the time limit are covered by `ServerSignOutTests`. Confirm: with notifications on, sign out; the server's device list no longer shows the phone and its sign-in row is revoked; a test alert sent to the old registration does not arrive (and the extension has no key to open one); signing in again and turning notifications on registers afresh. With airplane mode on, sign out still returns to the sign-in screen within moments.


### Folder totals beside the unread count — web anchor: `components/layout/app-sidebar.tsx`, `components/sidebar/folder-total.tsx`
Needs a device because: the row views are in the app target. `MailboxesStore.showFolderTotals` reads `mail.show_folder_totals` with the overview and again on a `settings.changed` for `mail`; `MailboxesSupport.shownTotal` decides per row (never Drafts) and `shortCount` shortens past a thousand. Confirm: with the setting on, every folder and unified row shows its total dimmed at the right edge, after the unread chip, and the totals line up in one column; Drafts shows only its chip; switching the setting on the web updates the open Mailboxes screen without a pull to refresh; with it off nothing changes from before.

### Access keys: listing them and signing one out — web anchor: `components/settings/categories/sign-ins.tsx`, `components/settings/access-key-list.tsx`
Needs a device because: the screen is in the app target. `MVAccessKeysStore` reads `GET /api/me/access-keys`, names the calendars a write limit points at, signs a key out through its sign-in and reads the list again on `access_key.changed`; the wording is `MVAccessKeyWording` (covered by `MVAccessKeysStoreTests`). Confirm: Settings > Connection > Access Keys lists every key that acts as you, a full-access key with the red Full access label and a limited one with one line per resource it holds; a key never used reads "not used yet" and offers no Sign Out; swiping a used key (or long-pressing it) offers Sign Out, the dialog names the key, and after confirming the row reads signed out; the key's next request is refused within the server's principal cache window; attaching or signing out a key on the web updates the open screen by itself.

### Not Spam / Spam symbols in the reader, list menus and spam review — web anchor: `components/common/verdict-icons.tsx`, `components/mail/reading-pane.tsx`, `components/mail/spam-review-page.tsx`
Needs a device because: the halo and horned faces are custom symbols in the asset catalog (`mv.notspam`, `mv.spam`, a Regular-M template only), drawn through `Image(mvSymbol:)` / `UIImage.mvSymbol`; only a Mac or a device renders them. Confirm: on a message with a verdict, the reader's Options menu, the list's context menu and the swipe Options sheet show Not Spam (halo) and Spam (horns) at the size and weight of the neighbouring symbols, and none of them offers Move to Junk or Not Junk; a message without a verdict still offers the Junk toggle; spam review rows show the two faces, and the toolbar menu reads All Good / All Spam with the faces beside them.

### Editing an account's IMAP user — web anchor: `components/accounts/accounts-page.tsx`
Needs a device because: the field and its footer are in the app target (`AccountFormView`); the request side (`AccountUpdateRequest.imapUser`, sent only when the text differs from the login the edit opened with, never empty) is covered by `MVAccountFormModelTests`. Confirm: editing an account, the IMAP user field is enabled while host and port stay greyed out; saving with the user unchanged sends no `imap_user`; saving a new user updates the account's detail screen and the list row; against a PostIMAP older than 1.12.0 the refusal (`501`) shows as an error in the form and the account is left as it was.

### Recent-contact suggestions and the recipient chip menu — web anchor: `components/contacts/recipient-field.tsx`
Needs a device because: the suggestion list and the chip menu are in the app target (`ComposerScreen`, `RecipientTokenField`). The package side (`ContactSearchHitOut` without a contact id, `recentCaption`, `ComposerStore.moveRecipient`/`editRecipient`, `searchContacts(includeRecent:)`) is covered by `RecipientChipAndSuggestionTests`. Confirm: typing the start of an address someone was mailed with but who is not a contact lists them with "Not in contacts · last mail <date>" under the address, and picking one adds a chip; long-pressing a chip offers Copy, Cut, Edit, Move to the other two fields and Remove; Move to Cc or Bcc shows the hidden Cc/Bcc rows with the chip in place and keeps text typed there; Cut leaves the address on the pasteboard; Edit puts the address back into the field's text (tap the field to continue typing; the keyboard does not open by itself). Drag between fields is not ported.

### Confirming an invitation reply and the read-only event details — web anchor: `components/calendar/rsvp-control.tsx`, `components/calendar/event-popover.tsx`, `lib/links.ts`, `lib/recurrence.ts`
Needs a device because: `ReplyConfirmationSheet` and `EventDetailsSheet` are in the app target. The package side (`ReplyConfirmation` text, `InvitationStore.respond(_:sendReply:)`, the "Not sent to the organizer" line, `EventLinks`, `RecurrenceSentence`) is covered by `ReplyConfirmationTests` and `EventLinksTests`. Confirm: Accept, Tentative and Decline on an invitation card open a sheet naming the organizer, the sending address, the subject and the text with the note (editing the note field updates the text); Send reply mails it, Don't send records the answer with no mail and the card then reads "Not sent to the organizer" when a reply had been mailed before; an event without an organizer is answered at once; Event Details shows a Join button for a Meet/Zoom/Teams/Webex/Jitsi/Whereby link, location and notes with tappable links, the repeat as a sentence and the organizer with address.

### The Assistant entry, the chat list and New Chat — web anchor: `components/assistant/`, `components/layout/app-sidebar.tsx`
Needs a device because: `AssistantChatListScreen` and the Mailboxes row are in the app target; the list's merge, grouping and delete-with-Undo are covered by `AssistantChatListStoreTests`. Confirm: Mailboxes shows "Assistant" at the top with "N waiting" while a chat waits; the list groups Today, This week, Earlier with the starter icon, "Waiting for you" and the working spinner; New Chat at the bottom edge opens an empty chat with the five starter lines; a chat left without a word disappears from the list; swipe and the context menu delete with an Undo toast that brings the row back; Rename changes the title on another device without a reload; the provider notice appears once before the first chat and never again after OK.

### The chat transcript scrolls and follows like a chat — web anchor: `components/assistant/` (transcript)
Needs a device because: `AssistantTranscriptController` measures every row from the real SwiftUI view and anchors by delta; only a finger shows it. The follow rule (`AssistantEdgeFollow`) and the anchor arithmetic (`AssistantScrollAnchor`) are covered by `AssistantPresentationTests`, the version merge by `AssistantTranscriptTests`. Confirm: a growing answer keeps the end in view while you sit at the end; a short flick up stops following and the next update does not pull you back; the arrow button returns to the end; scrolling to the top of a long chat loads older items without the row you read moving; rotating, changing Dynamic Type and showing the keyboard keep your row; no row clips or overlaps its neighbour (cells clip, so a mismeasured row shows as a cut edge on that row).

### Every card and chip in a chat — web anchor: `components/assistant/items/`
Needs a device because: the item views are in the app target; decoding, the unknown-kind fallback and the Markdown restrictions are covered by `AssistantContractTests` and `AssistantMarkdownTests`, and the `assistant-chat` fixture screen holds one item of every kind plus an unknown one. Confirm against a running server: a confirmation with tick boxes ("Do the ticked ones" disabled with nothing ticked, unticked rows reported back), a send preview (From picker when there are several identities, "Not in contacts" on an unknown recipient, Edit opening the draft in the composer, Send turning the card into "Sent"), a rule proposal whose danger warning (permanent delete) is a red filled box above Accept and whose Show Details reveals the diff, a receipt's Undo, an activity line unfolding into steps, the summary divider's Show Summary, a step-limit notice's Continue; the same item answered on the web turns into "Approved on <device>, <time>" here without a reload; links in the assistant's text ask before opening and show the address; an image in its text shows only its words.

### Chips open their sheets: event, contact, rule, mail, order — web anchor: `components/assistant/` (preview column)
Needs a device because: the sheets and pushes are app-target presentation. Confirm: an event chip opens the read-only event sheet for that occurrence of a repeating event; a contact chip opens the read-only contact sheet, whose address starts a new mail; a rule chip shows its sentence; a mail chip pushes the reader with Back returning to the chat; an order chip pushes the order; a chip marked "no longer exists" is grey and does nothing.

### Ask before changes, Ask About This Mail and Add Rule — web anchor: `components/assistant/`, `components/mail/reading-pane.tsx`
Needs a device because: the line under the navigation bar and the reader's Options entries are app-target UI. Confirm: the line reads "Ask before changes: Off", one tap turns it on, and a chat open on another device shows the new value without a reload; Options on a live mail offers an Assistant submenu (Ask About This Mail, Summarise, Draft a Reply, Add to Calendar) and Add Rule…, each opening a new chat with the mail as a chip (absent for a glaciered mail); Ask About This Mail and Add Rule wait for your words, the other three start at once with their request as your first message; Add Rule's composer shows "These should go to Newsletter too".

### Adding an account through the assistant, and Fix with the Assistant — web anchor: `components/accounts/` (add account), `components/assistant/` (setup chat)
Needs a device because: the address screen, the setup chat's key cards and the Keys sheet are app-target UI, and the real test is a real provider. The request (the address alone in a `setup_mail` starter with no text and no secret; for calendars and contacts a `setup_dav` starter with the person's words as text) and the refused state's words are covered by `AssistantPresentationTests`. Confirm: Accounts → Add Account shows one address field with the keyboard up, Continue opens the chat and the assistant speaks first, naming the app password for Gmail or iCloud and asking for the password in a key card; Calendar & Contacts takes a free-text line; a wrong password turns the secret "Refused at sign-in" in red in Keys with Enter Again, and the new value lets the assistant carry on; a setup chat left before the assistant's first words is not deleted; "Set Up by Hand Instead" opens the manual form; an account in error offers Fix with the Assistant, which starts without your words. Do it once with a real Gmail and a real GMX or WEB.DE account.

### Attachments in the assistant's composer — web anchor: `components/assistant/composer.tsx`
Needs a device because: the paperclip menu, the Photos and Files pickers and Quick Look are app-target UI; the upload, the refusals before upload (type, size, ten files) and the ids going with the message are covered by `AssistantChatStoreTests`. Confirm: Photo Library and Files each add a capsule above the field with a spinner until uploaded; a HEIC photo arrives as JPEG; Send waits while a file uploads; a ZIP or an oversized file is refused with the reason and nothing uploads; a refused message keeps its files; the sent message shows its files, and tapping one opens it in Quick Look; a chat left with only a picked file is not deleted on Back.

### Technical details of an item — web anchor: `components/assistant/card-parts.tsx` (`TechnicalDetails`)
Needs a device because: the button and its sheet are app-target UI, and switching the setting re-measures rows of the transcript table. The words and which items offer it are covered by `AssistantPresentationTests`. Confirm: with Show Technical Details on (chat "…" menu or Settings → Assistant), answers, activity lines, receipts and cards gain "Technical Details" and your own messages do not; the sheet shows the model and tokens and each call unfolding into its arguments and answer, a failed call in red; switching it off removes the buttons without a row clipping or overlapping; the "…" menu shows how full the chat is.

### Settings → Assistant: allowance, behaviour and notes — web anchor: `components/settings/categories/assistant.tsx`
Needs a device because: the screen is app-target UI; the allowance words and tones and the two-part notes draft, save and "changed meanwhile" logic are covered by `AssistantPresentationTests` and `AssistantNotesStoreTests`, and the `assistant-settings` fixture screen shows it filled. Confirm: the bar is in the accent colour below 80 %, orange from 80 %, red when used up, with "About a third of this month used. It starts again on 1 January."; an unlimited user reads "There is no monthly limit for you."; both switches change the same values as the chat's line and menu, on every device; the notes show as Your Notes for the Assistant and What the Assistant Noted, one Save Notes for both; typing into either survives leaving the screen and relaunching until Save or Discard; when the assistant notes something while you edit its part, the orange line appears under that part only and Show the New Version replaces your typing; the keyboard's Done hides it.

### New Assistant Chat from a Shortcut or Control Center — web anchor: n/a (iOS App Intents)
Needs a device because: the intent, the control and the keyboard focus run only in the app and the controls extension. The target, its landing on the chat list and the provider-notice gate are covered by `AssistantStatusStoreTests`. Confirm: from Control Center (cold launch and with the app in the background) the app opens on a new chat over the chat list with the keyboard up and the cursor in the message field; Back returns to the chat list, and the empty chat is removed; before the provider notice was acknowledged the chat list opens with the notice instead; Siri "New assistant chat in MailVerdict" does the same.

### The assistant's composer, receipts and links — web anchor: `components/assistant/composer.tsx`, `components/assistant/items.tsx` (`Receipt`, `TextLink`)
Needs a device because: the transcript rows are app-target UI measured by the table. The composer emptying at once and a refusal putting the text back, the receipt folding and the link address are covered by `AssistantChatStoreTests` and `AssistantPresentationTests`. Confirm: the message field is empty the moment Send is tapped in the first message of a new chat; filing many mails in one step shows one line ("Moved 25 mails to Newsletters") with Show All 25 unfolding the mails and one Undo taking all back, without the row clipping; a failed step of an activity line shows its reason in red when unfolded; two links to one site in an answer show different addresses beside their words.
Needs a device because: the screen is app-target UI; the allowance words and tones and the notes draft, save and "changed meanwhile" logic are covered by `AssistantPresentationTests` and `AssistantNotesStoreTests`, and the `assistant-settings` fixture screen shows it filled. Confirm: the bar is in the accent colour below 80 %, orange from 80 %, red when used up, with "About a third of this month used. It starts again on 1 January."; an unlimited user reads "There is no monthly limit for you."; both switches change the same values as the chat's line and menu, on every device; typing into the notes survives leaving the screen and relaunching until Save or Discard; when the assistant remembers something while you type, the orange line appears and Show the New Version replaces your typing; the keyboard's Done hides it.

### First open: Mailboxes with no mail account — web anchor: `app/page.tsx`, `components/assistant/add-account.tsx` (`first`)
Needs a device because: the screen is app-target UI. Whether it shows only when the server lists no account is covered by `MailboxesStoreTests`, and the `mailboxes-first-open` fixture screen shows it. Confirm: a fresh sign-in with no account shows Your Email Address with the keyboard up and Continue, nothing else but a Settings row; Return and Continue open the setup chat with the address, and Back from it returns to the field; after the account exists the overview replaces the field without a relaunch; with the assistant unavailable the field is replaced by Add Your Mail Account, which opens the form with the server's reason; an existing user never sees the field flash on launch.

### Entering a secret, and the chat with the keyboard up — web anchor: `components/assistant/key-field.tsx`, `components/assistant/items.tsx` (`SecretRequest`)
Needs a device because: the entry sheet, the key field and the chat's keyboard room are app-target UI, and the keyboard, Paste and interactive dismissal exist only on a phone. `assistant-chat-keyboard` screenshots the fixture chat with the composer focused; the debug route `/assistant/state` reports where the line under the title, the composer and the keyboard sit, and how far each visible row draws from its cell. Confirm: a secret request card shows "Enter <label>" and Cancel and no field; Enter opens a sheet with the prompt, a hidden field, the eye and Paste; copying a Google app password (with its spaces) in Safari and tapping Paste fills the field in one tap without the system's paste prompt, and the eye shows it; Save closes the sheet and the card turns Saved; with the network off Save shows "Not saved" in the sheet and the value stays; a swipe down does not close the sheet while it holds a value, Cancel does; Keys' Add Secret and Replace fields have the same eye and Paste. In a long chat, tap the message field: every row above the keyboard draws whole (no row cut at both ends, no blank band), the newest stays in view; hide the keyboard with its button, by dragging the transcript down and by sending: the message field returns to the bottom each time with no black band under it. Repeat once with Settings → Accessibility → Motion → Reduce Motion and Prefer Cross-Fade Transitions on, and once after opening and closing the secret sheet with the keyboard up in it: the chat keeps SwiftUI's own keyboard avoidance, so a black band left under the message field after the keyboard has gone would be that avoidance keeping its inset.

### The icon badge and the bell show one number — web anchor: `hooks/use-alerts.ts` (`useBellBadge`)
Needs a device because: the home-screen badge is set through `UNUserNotificationCenter` and a push's own badge, neither of which runs off a phone. Which number is shown (the phone's own subscription, every folder once the server no longer has it, nothing with notifications off), and which live events set it again, are covered by `PushReconcilerTests` and `MVDeviceBadgeTests`. Confirm: the icon and the bell in Mailboxes show the same number after opening the app; dismissing a System row (an alert or a sync notification) on the web or on the phone brings the icon to the new number while the app is open, and when it is not open, the next time it is; a notification arriving with the app open leaves the icon at the bell's number; Settings > Notifications off clears the icon.

### A waiting chat's notification — web anchor: `lib/live-notifications.ts` (`alertIsOnScreen`), `public/sw.js` (`isOnScreen`)
Needs a device because: the banner, its tap and the badge exist only through APNs and the notification extension. The tap target from the alert's address and the no-banner rule for the chat on screen are covered by `PushRoutingTests`. Confirm: make a chat wait (ask the assistant to send a mail with Ask Before Changes on) and leave the app; the banner reads "Waiting for your answer: <chat title>"; tapping it opens the chat at its waiting card with Back returning to the chat list; with that same chat open in front, a second wait raises no banner; answering the card on the web withdraws the banner and lowers the badge; a cold launch from the tap lands in the chat too.

### Settings > Assistant: your own key and euros — web anchor: `components/settings/categories/assistant.tsx` (`OwnKey`, `CostLine`)
Needs a device because: the section and its sheet are app-target UI. The request, the state read after it, the refusal words and the euro words are covered by `AssistantStatusStoreTests` and `AssistantPresentationTests`. Confirm: Add Key opens a sheet with the key field, eye and Paste; a wrong key stays in the sheet with "Anthropic refused this key. Nothing was stored."; a working key closes it, and the row reads "Your key ending …" with its last four, the bar is replaced by "no monthly limit" and the euro line says "on your key"; Replace Key and Remove Key (after its confirmation) change the same on every device after its next open of the screen; a user with a limit sees the bar and "€… used this month on this server"; with an unreadable key the screen's top notice says to enter it again.

### Rules screen and the Gmail and iCloud account form, first look on a device — web anchor: ui/src/components/rules, ui/src/lib/account-presets.ts
Needs a device because: the views compile only on macOS and have not run: row layout with the switch and menu side by side, the History sheet's restore confirmation, the provider picker's segmented control and the app-password footer, and Settings → Assistant with the own-key row hidden.

### The provider notice after a provider change, and a waiting chat's bell row — web anchor: `components/assistant/` provider notice, `notification-bell.tsx` (`openAlert`)
Needs a device because: the alert and the bell screen are app-target UI. The pending flag, the written acknowledgement and the bell row's routing are covered by `AssistantStatusStoreTests` and `PushLogicTests`. Confirm: with the notice acknowledged, switch the server's assistant provider (Settings → Assistant as admin) and open the Assistant list: "Before your first chat" appears naming the new provider and stays gone after OK, also after a relaunch; a second device shows it after the same switch without OK having been pressed there. With a chat waiting, tap its row in the bell's System tab: the chat opens on its waiting card, Back returns to the bell, and the row stays until the card is answered.

### Contacts list and a person's page, first look on a device — web anchor: `ui/src/components/contacts/`
Needs a device because: the screens are app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. The book's paging, resuming, live updates, search, sections and the person page's buttons are covered by `ContactsStoreTests` and `PersonPageTests`. Confirm with a book of a few thousand contacts: the list opens instantly from the copy on the phone after a relaunch, also in flight mode with the capsule showing; a fling down the alphabet edge lands on each letter with no row jumping; contact photos appear once a fling settles; a contact changed on the web changes in the open list without the row above the reader moving it; search answers on every keystroke; on the person page Call, Message and Directions open the dialer, Messages and Maps, a long press on Call lists every number, a long press on a line offers Copy.

### The calendar's List, first look on a device — web anchor: `ui/src/components/calendar/agenda-list.tsx`
Needs a device because: the screen is app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. The range reading, the three day states, the live updates, the offline copy, the queue of events made offline, the rows and the strips are covered by `CalendarStoreTests` and `CalendarListRowsTests`; `/calendar/state` reports each row kind's height, the row at the top of the viewport and the largest difference between a visible row's own height and its kind's. Confirm with a calendar of a few hundred events a month: the List opens on today, from the copy after a relaunch and in flight mode with the capsule; scrolling up into months not read yet never moves the row being read when they arrive; a fling a year back and forth shows "Loading …" rows turning into days without a jump; the week strip follows the finger and swiping it moves a week; pulling it down opens the month and tapping a day lands that day at the top in one move; Today comes back in one move from two years away; the now line and the pills move on the minute; a large text size keeps every row whole.

### Adaptive mail colours in the real reader: every fixture body readable in both schemes, the switch, the setting — web anchor: ui/src/components/mail/email-renderer.tsx (getEmailStyles adaptive, useMessageScheme)
Needs a device because: the measurement (`Tooling/probes/mail-appearance.sh`, `/reader/appearance`)
runs in the simulator with remote images blocked, so a dark logo on a darkened region, a real
display's brightness and the switch's feel in a real Options menu are unseen. Confirm on the phone
with images loaded: a newsletter in the dark theme, Show Original Colours and back, and the setting
switched off while a mail is open.

### The contact form, groups and selecting several contacts, first look on a device — web anchor: `ui/src/components/contacts/`
Needs a device because: the form, the pickers and select mode are app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. What a save sends, the save rule, the drafts (the whole form for a new contact, the changed fields and a fingerprint for an edit), the delete question and the partial-failure sentence are covered by `ContactFormTests` and `ContactsSelectionTests`; the changes feed, the total and the recent contacts by `ContactsSyncTests`. Confirm: Return walks through the fields and the phone and mail fields open the phone pad and the mail keyboard; a label menu ticks the current label and Custom… takes a typed one; a photo chosen in the picker shows at once, cropped square; type into a new contact, swipe the app away, open the form again: the text is back with "Restored what you had typed at …"; a swipe down on a changed form asks Discard changes?; with the network off Save keeps the form and says the server cannot be reached; a long press on a contact in the list starts selecting it, Select all takes what the chip shows, Mail opens one new mail to everyone selected, Delete asks with the names; after an edit saved on the phone, Apple Contacts and Nextcloud show the same contact with only the changed line different.

### An event's page, first look on a device — web anchor: `ui/src/components/calendar/event-popover.tsx`
Needs a device because: the page is app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. Which status lines, buttons, menu entries and answer bar each event gets, the order of the lines, the words of the time and the pill, and how the page follows the server while open (a newer copy, a deletion, offline with and without a copy, an event made on the phone being accepted) are covered by `CalendarEventPageTests`; `/calendar/event/state` reports the open page's lines, buttons, menu and answer bar. Confirm: tapping a List row opens the page at once, with no spinner, for an event the List shows; Join, Directions and Open in … open the meeting, Maps and the browser, and Back returns to the page; Mail guests opens the composer addressed to every guest but you, with the title as subject; Invitation mail opens that mail in the reader; a long press on the place offers Copy; a phone number and an address in the notes open the dialer and the composer; a guest row opens the person's page; Share as text and Show in calendar from "…" share the event and land the List on its day; deleting the event on the web while its page is open turns the page into "This event was deleted"; the answer bar sits above the home indicator and the page scrolls clear of it; a large text size keeps the buttons readable.

### The contacts list's frame, its bottom slot and the person page's taps, on a device — web anchor: `ui/src/components/contacts/`
Needs a device because: the list's table runs under the bars and the home indicator inside a SwiftUI screen, and how the system insets it, collapses the large title and places the alphabet edge shows only on a running phone. The alphabet's jumps, the mail with a person over several addresses, the search by a number as dialled and the chip counts during the first read are covered by `ContactsStoreTests` and `PersonPageTests`. Confirm: scroll the list up and the large title collapses while the chips and the row of faces scroll away; the last row scrolls clear of the home indicator; the alphabet edge runs the list's height with every letter and a drag down it ticks and lands on the next letter that has people; in flight mode the capsule sits at the bottom and the chips can be read and tapped; on a person's page a tap just left of a number's message bubble calls and a tap on the bubble opens Messages; a group on the page opens its contacts and Back returns to the page with the list's search still there; scrolled down, the bar shows the person's name.

### The calendar's List at large text, on a new day and at its bottom edge — web anchor: `ui/src/components/calendar/agenda-list.tsx`
Needs a device because: the List's layout at the accessibility text sizes, its insets and the status-bar tap are app-target UI. The rows' words, the new-day jump, the copy age in the failure line and the capsule, and an old answer never bringing back a deleted event are covered by `CalendarStoreTests` and `CalendarListRowsTests`; `/calendar/state` reports `worstHeightDifference` per text size. Confirm: at the largest accessibility text size every day number in the strip and every time in the List reads whole, rows put the time above a two-line title, and `worstHeightDifference` stays under a point; scroll to the end of a long day: the last row clears the Today pill and the home indicator; tap the status bar: the List goes to today, not two years back; leave the List open on a day next week, lock the phone over midnight, unlock: today is on top; with the finger on the List at midnight nothing moves; tap a strip day at the edge of its column, the month name and Retry with a thumb.

### The bottom bar of Mail, Calendar and Contacts, and the mail screens beside it, on a device — web anchor: none (the web has no bar; the phones switch areas by it)
Needs a device because: the bar row, its glass, the slot above it and the area switch are app-target UI behind the calendar and contacts switch, reached only in a fixture run until it is on. Which area shows, when the bar shows (switch, calendar server, selection, a pushed screen), where a push tap, a shortcut and a restored path land, the set-up row and "Not interested", and the slot's order are covered by `ShellTests`; `/shell/state` reports the area, whether the bar and the set-up row show and whether Mailboxes keeps its own bar. Confirm, with the switch on and a calendar server: Mailboxes, the calendar and the contacts list each show the bar row with search and create, and a tap on another tab opens that area where it was left (the contacts list at the same row, the calendar on the same day); the tab of the area on show sends it back to its top, Calendar to today; the Calendar tab shows today's day number and the amber count of waiting invitations. Then open an inbox: its unread filter, search and compose are where they were, and selecting three mails shows Archive, Delete and Options with no bar under them. Select two contacts: the bar leaves and the selection's Mail, Add to group and Delete take its place; Done brings it back.

### Opening a mail and swiping back slowly over the bar — web anchor: none
Needs a device because: the bar is part of the root screen and a pushed screen covers it, so nothing hides or shows it on push; whether any of it flashes during an interactive pop is seen only on a running phone. Confirm: from Mailboxes with the bar open an inbox, then a mail, and swipe back slowly from the edge, stopping half way and letting go twice, then completing it: the bar slides in with Mailboxes, never above the mail list or the reader, and a toast shown meanwhile sits above the bar, never on it.

### The calendar's List under the finger: the bottom edge, the lines above it, the week strip — web anchor: `ui/src/components/calendar/agenda-list.tsx`
Needs a device because: where a row is drawn inside its cell, how the List answers a line appearing above it mid-scroll, and how the strip follows a finger are app-target UI. The six-week open month, the line of a month the server could not finish riding in the List under that month's name, the capsule's and the failure line's words and the large-text row kinds are covered by `CalendarListRowsTests` and `CalendarStoreTests`. Confirm: scroll slowly and watch the rows passing under the home indicator: each stays whole and moves with the finger, none slides up inside itself; open the month and scroll from a five-week month into a six-week one: the List does not move; keep a finger on the List while the invitations count or the "Fetching your calendars" line appears or leaves: the row under the finger stays under it; swipe the week strip slowly: the next week slides in with the finger and settles on release, a short swipe springs back; at the largest accessibility text size a row reads time, title, place and its pill, with about three events on a screen, "W52" on one line and "in 3 weeks" right after its date; airplane mode: the capsule reads "Offline · saved <time> · <n> waiting", beside Today the time alone.

### People and events one tap from the mail, the composer and an assistant chat, on a device — web anchor: `ui/src/components/mail/thread-message.tsx`, `ui/src/components/contacts/recipient-field.tsx`, `ui/src/components/assistant/`
Needs a device because: the lines and targets are app-target UI behind the calendar and contacts switch, and a context menu, a confirmation dialog and an alert are opened only by a touch. Where each tap leads, that nothing of it shows with the switch off, the new-event title from a subject, a number from a mail joining a contact, and the person page's mail and events are covered by `ConnectionsTests`, `AreaShortcutTests`, `PersonEventsTests` and `ContactsStoreTests`. Confirm, with the switch on and a calendar server: tap a mail's sender and a recipient in the expanded header: the menu starts with "Show" and the name, and its page opens over the mail with Back returning to it; tap a phone number in a mail, choose Add to a Contact…, pick someone: the number is on their page; on an invitation tap Open event: the event's page opens over the mail; Options > Assistant has Add to Contacts and opens a chat that proposes the sender as a contact; in the composer long-press a recipient chip, Show Contact: the page opens over the message, its Mail button greyed, and swiping it down leaves the message as it was; in an assistant chat tap an event chip and a contact chip: each opens its page, Back returns to the chat. On a person's page tap a mail (the reader opens it), All mail with … (the mail search for their address), an event (its page). Run New Event, Open Calendar and New Contact from the Shortcuts app's search once they are listed. With the switch off, the same taps show exactly the menus and sheets of the released app.

### Creating, changing and deleting an event, first look on a device — web anchor: `ui/src/components/calendar/event-editor.tsx`
Needs a device because: the quick sheet's line is a UIKit text view whose chip pickers replace the keyboard as its input view, the sheet sizes itself to its content above the keyboard, and the form and the questions are app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. What a line is read as, the defaults, what each save sends (cleared fields as `""` and `[]`, `notify` as chosen, a repeating event's scope), the drafts of the sheet and of the form, the offline queue and which question is asked when are covered by `CalendarEditingTests`; `/calendar/edit/state` reports the sheet's line, readings, chips, preview and question and the open form's save state. Confirm: the bar's + on the calendar opens the sheet with the keyboard up and the field focused; type "Lunch tomorrow 12:30": the words tint as they are understood, Return adds, the line empties and the confirmation names the day with Undo; tap the time chip: the wheel takes the keyboard's place and the sheet does not jump; Hide drops the keyboard and the chips stay; Undo within ten seconds removes the event, and closing the sheet first leaves Undo on a toast; type a line, swipe the app away, open the sheet again: the line is back; More opens the form with everything typed; in the form the time pickers step by five minutes and an event at 08:12 shows 08:12 and steps by one; a swipe down on a changed form asks Discard changes?; move a repeating meeting with guests: one sheet asks which events and whether to tell the guests, the toast says how many were told, and the guests' own calendars show the change (or nothing, with the switch off); Delete from the page asks with a red button and the event leaves the List; in flight mode an event without guests is saved on the phone and sent when the network returns, and one with guests says it is kept as a draft.

### The contacts root under the bar, and the contact form's Undo and pinned reason, on a device — web anchor: `ui/src/components/contacts/`
Needs a device because: whether the navigation bar follows the list's table on the shell's root (the large title collapsing, the search field tucking away), how the faded backdrop behind the bar row reads over a scrolling list, and how the form's pinned band and struck-through lines feel under a thumb are app-target UI. The save rule, the drafts kept per person, Discard and the red minus with Undo, the All chip's count, the group's mail recipients and the servers' remedies are covered by `ContactFormTests`, `ContactsSelectionTests`, `ContactsStoreTests` and `CalendarServersStoreTests`. Confirm, with the switch on and a calendar server: Contacts from its tab shows "Contacts" whole; scrolling the list collapses the title and tucks the search field away; at the list's end the last row stops clear of the bar and rows fade out behind it rather than reading through the glass; tap Mail, Calendar, Contacts and back with one thumb without looking: every tap lands on the tab meant; at the largest ordinary text size the tab names stay apart and a long press on one shows it large. In the form: tap a red minus, the line stays struck through with Undo and Undo brings it back with its label; scroll to the notes, switch flight mode on and Save: the reason shows under the bar without scrolling; type only a note: Save stays off and says why; type only a number: Save turns on and the contact is listed by that number; begin a new contact, leave it, tap + Add on someone in the search: that person's form opens with "An unfinished contact is waiting", and Open it brings the first one back.

### Answering an invitation, the calendars sheet and Birthdays, first look on a device — web anchor: `ui/src/components/calendar/rsvp-control.tsx`, `calendar-manage-dialog.tsx`
Needs a device because: the reply confirmation, the reminders' Change list, the move picker, the calendars sheet and a calendar's page are app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. The reminder an answer carries, the request it sends (series or occurrence, note, whether the organizer is told), the line under the answer bar, a declined event kept struck through until the calendar is left, the own-side writes sending only their own field, the calendar preferences and the birthdays are covered by `CalendarAnsweringTests` and `CalendarBirthdaysTests`. Confirm against a real invitation: Accept opens the confirmation with whom it tells and the reminder; Send reply turns the line under the bar to "Sending…" and then "Reply sent" with the time, and the organizer's mail client shows the answer; "Accept without telling the organizer" mails nothing and the line says so; "Mark the invitation mail as read" marks it read in the inbox; This event answers only that occurrence and Whole series every one; Decline leaves the row struck through until the calendar is left, then it is gone; Change on the reminders adds and removes reminders and the web shows the same list, with no mail to anyone; Move to another calendar and Show as Free change only the person's copy; in the calendars sheet a circle hides a calendar on the web too, (i) opens its page, a colour from the palette shows in the List at once, "Reminders from this calendar" off stops its reminders on every device, Show in Calendars off moves it under "calendars not shown" and back; New calendar appears on the calendar server; a contact with a birthday shows on that day under Birthdays and opens the person's page, and its circle hides it on this phone only.

### Show in calendar and the Calendar tab's count, under the bar — web anchor: `ui/src/components/calendar/event-popover.tsx`
Needs a device because: the area switch from a pushed page and the tab's badge are app-target UI behind the calendar and contacts switch. Where "Show in calendar" lands (from the calendar: its List, nothing pushed above it; from a mail: the List pushed above the event's page, so Back returns to the event and then to the mail) and the count followed before the List was opened (its read, `calendar.invitations`, `calendar.object`, no copy written before the saved one was read) are covered by `ShellTests` and `CalendarAnsweringTests`. Confirm: open an invitation's event from its mail, "…" → Show in calendar: the List stands on the event's day, Back returns to the event and again to the mail; from the calendar's own List, Show in calendar on an event's page shows the Calendar tab's List with no Back. Start the app on Mailboxes with an invitation waiting and never open the calendar: the Calendar tab carries the count; answer the invitation on the web: the count drops within seconds; then open the calendar: last session's months are still there offline.

### The calendar's Day, 3 Days, Week and Month views, and moving an event by dragging it, on a device — web anchor: `ui/src/components/calendar/` (week and month views, drag to move)
Needs a device because: the grids, the month view, the long press, the drag, its haptics and the paging at the edges are app-target UI reached only in a fixture run until the calendar and contacts areas are switched on. What each day column draws (overlap columns, the now line, an event cut at midnight, the all-day row and its fold, days not known), where a drag lands (quarter hours, the finger holding the event where it took it, across days), what lifts and the sentence for what does not, the time change sent, Undo by revert or by the previous times, the remembered view and the kept day are covered by `CalendarGridTests`; `/calendar/grid/state` reports each column's blocks, the offsets, the insets and the month view's rows. Confirm: Day opens with now a third down, another day with 08:00; swipe sideways a day, three days, a week, and the header and all-day row move with the pages without a flicker as the swipe settles; in Week the strip's days stand over the columns; long press the Dentist against a vertical scroll and against a sideways swipe: it lifts with a tap of the phone, moves in quarter hours with a tick per step and its new times on it, scrolls the grid when held near the top or bottom and pages when held at the left or right edge; drop it: "Dentist moved to 16:45" with Undo, and Undo puts it back; drag an event of a series and drop it: the question asks which events and moving all of them moves the series by as much; long press empty time: a new block follows the finger and letting go opens the quick sheet at that day and time; long press a meeting someone else organizes: it shakes and says "Only the organizer can move this"; tap a day header in Week: Day on that day; Month scrolls years either way without a jump, a tap on a day opens it in the List (or Day, if Day was used last), Today brings today back in one move; the last hour and the last week clear the bar and the slot; at the largest text size no time in the hour column is cut.

### The event form's Starts and Ends, the quick sheet's Add and Hide, and the questions before a change, on a device — web anchor: `ui/src/components/calendar/event-editor.tsx`
Needs a device because: the day and time chips with their wheels, the Add button beside the line, the Hide button leaving while a wheel stands in for the keyboard, and the sheets sized to their content are app-target UI. Which question a change asks (a change from one occurrence that reaches the whole series always asks and says so), `notify` false whenever no mail switch was shown, the messages read from what the server mailed (a delete included), the guest picker handing every pick over at once, typing during a slow add, Undo of a discarded draft and of an add, and More with an older draft waiting are covered by `CalendarEditingTests`. Confirm: in the form tap Starts' day and time, Ends' day and time: each opens a wheel under its row and the chip follows the wheel; with All day on, the rows show the days alone, readable in dark mode and at the largest text size; Return in the title and the place closes the keyboard and adds no line break; Edit, Guests, add someone and swipe back: the guest is on the event; type an address and press Done: it is added and the screen goes back; on one occurrence of a series set Repeat to Never: the question says only the first event stays and the button reads Save for all events; in the quick sheet hide the keyboard and add with the round button beside the line; open the time chip: the Hide button is gone and the wheel's Done is free; type "Dentist wed", open the time chip and press Done: the event is at 09:00, not all-day; add an event and leave the sheet open: Undo stays beside "Added: …"; close it: Undo lives on a toast for what is left of its ten seconds; in airplane mode press Return and type the next line while the add waits: the new words stay; at the largest accessibility size the offline-with-guests notice is read whole and the question sheet's buttons stay in sight.

### Answering an invitation when something goes wrong, the calendars sheet's taps, and a refused event's Edit, on a device — web anchor: `ui/src/components/calendar/rsvp-control.tsx`, `calendar-manage-dialog.tsx`
Needs a device because: the reply confirmation staying open over a refusal, the keyboard over its note, the sheet's swipe, the calendars sheet's rows and the event page's place row are app-target UI. That the confirmation closes only once the server took the answer, keeps the note through a refusal, Cancel and Send again, sends nothing offline, carries no note in an answer that tells nobody, and that the line under the bar and the person's own row say whether the reply went out (a silent answer included, read again later) are covered by `CalendarAnsweringTests`; the place rule, Join video call, the reminder buttons before answering and the refused event's Edit by `CalendarEventPageDecisionTests` and `CalendarEventPageTests`; Show in calendar by `ShellTests`. Confirm: open an unanswered invitation, tap Accept: the sheet names the event and its time, "Reply to" the organizer and "From" the address, and "Applies to" switches between This event and Whole series; type two sentences into the note, switch flight mode on and tap Send reply: the sheet stays, the buttons wait with "Answering needs a connection", the note is still there; Cancel, tap Accept again: the note is back; with the connection, have the server refuse (a calendar turned read-only on the web): the reason shows under Send reply and the note stays; with the keyboard up, Send reply is reachable by scrolling and the keyboard's Hide button puts it away; Accept without telling the organizer, leave the page and open it again: the line under the bar still says no reply was mailed; at the largest text size the one answer button wears the answer's colour; in the calendars sheet tap a calendar's name: it hides here and on the web, no row carries a chevron, and the (i) opens its page; on a calendar's page pick a colour, then "The calendar server's colour": the List shows the server's colour again; an event at "Room Oslo": its row opens nothing and offers no Directions, one at "Haus Overbach, Jülich" has Directions; an event refused by its calendar: Edit opens the form with what was entered, saving it in another calendar removes the refused one and its page.

### The grids' second look: birthdays, the moving time in the hour column, a way back from a day, and the quick sheet at the largest text — web anchor: `ui/src/components/calendar/` (week and month views)
Needs a device because: the opaque blocks, the hour column's moving labels, the lit edge before a page turns, the view button's word, the way back from a day, the month view resting on whole rows, the quick sheet's chips pinned above the keyboard and a picker sized to its text are app-target UI. What every view draws (birthdays included, nothing taking a lane it cannot draw), where a drag may land (an event that fitted in a day keeps fitting; one over midnight lifts from either part), the refusal without a connection, each toast's Undo taking back only its own move, the drop's words when mail was chosen and none went, the labels the hour column shows while moving, the way back and the remembered view, the List showing an added event without moving the selected day, and the quick sheet opened from a person or a mail are covered by `CalendarGridTests` and `CalendarEditingTests`; `/calendar/grid/state` reports the hour column's moving labels and the runs of days not known, `/calendar/fixture-clock` whether the events stand at the fixture clock. Confirm: today's birthday stands as a pink bar over Day, 3 Days and Week and in Month; a block's title sits at its top and no hour line runs through it; a finished event keeps its colour with faded words, a Free one is pale without an edge; long press an event in Week and drag: its new start and end stand in the hour column beside the block, and aiming at Saturday never turns the page while holding over the hour column or at the far right edge does, after the edge lights; drag a one-hour event as late as it goes: it stops at 23:00, and it can be dragged again; drop one event, at once a second, then Undo on the first toast if it still shows: the first goes back, the second stays; tap a day header in Week: Day shows "‹ Week", which returns to the week, and the next start of the app opens in Week; the view button names the view; Month opens and comes to rest with its top row whole; at the largest accessibility size the quick sheet's chips stay above the keyboard, a chip's picker opens under them with All day, its title and Done readable and the lengths scrolling sideways; on a person's page New event with … and in a mail's Options New Event from This Mail open the quick sheet over that screen; the New Event shortcut on a cold start opens the calendar with the sheet up.

### Reminder and invitation notifications on a device — web anchor: none (the phone's own reminders), `ui/src/hooks/use-push.ts` for the switches
Needs a device because: local notifications, the notification extension's reads of the shared Keychain item and of pending requests, Time Sensitive and the lock screen's buttons exist only on a device. The words, the one-name rule, the window and the arrival decision are covered by `CalendarNotificationTests` in `PushTests`. Confirm, with Event reminders on: an event 20 minutes ahead with "15 minutes before" reminds once with the push on time and the phone's own copy never following it; the same in airplane mode reminds once, about 45 seconds late; airplane mode over the reminder's time, swipe the banner away, reconnect within the hour: no second banner and no second sound, one quiet line in Notification Center; move the event after its reminder fired: the old banner leaves, the new time reminds; decline or cancel it before the time: nothing shows; Remind in 10 min replaces the banner and shows again ten minutes later, "Started …" when past the start; Join and Directions open the meeting and the maps app; an invitation's Accept on the lock screen opens the event with the reply confirmation and sends nothing by itself; a change and a cancellation show no buttons and open the event; within the hour before an event with a Focus on, the reminder breaks through once the Time Sensitive entitlement is in the profile, and is an ordinary banner before; Event reminders off takes every pending copy back; the same account on an older build: no reminder and no invitation banner, the mail notification as before.

### The calendar's third look: Send reply in sight, the month named right, an added event in view, Week's words — web anchor: `ui/src/components/calendar/rsvp-control.tsx`, `ui/src/components/calendar/` (week and month views)
Needs a device because: the reply confirmation's actions pinned above the form and the keyboard, the quick sheet's Hide button among its chips, a picker's header held at the top, Week's titles set by the measured width of a letter, Month's chips cut without "…" and the List behind the quick sheet after an add are app-target UI. Which month Month names (the day opened until the reader scrolls, then the month holding most of the row a third down), the List's title over a month not on the phone, the way back named "‹ Month", the narrow title's breaks, birthdays drawn as Free, an added row brought to the List's top whatever the keyboard's inset, the answer on record mailed again or late without asking anything again, "Change your answer to …" once answered, and where invitations to an address land are covered by `CalendarGridTests`, `CalendarStoreTests`, `CalendarEditingTests`, `CalendarAnsweringTests` and `CalendarEventPageDecisionTests`. Confirm: open an unanswered repeating invitation that overlaps something, tap Accept: Send reply and "Accept without telling the organizer" stand at the bottom without scrolling; tap the note: both stay above the keyboard; have the server refuse: the reason stands over Send reply; on an answer whose reply was not sent tap Send again: the sheet asks "Send “Accepted” to … again?" with no scope switch, no reminder and no mail switch; after a silent answer tap Send one; open Month on the last day of a month and from 27 December: the title names that month and today is never grey; scroll a week: the title follows the rows; tap a day: "‹ Month"; in the List tap +, add "Lunch tomorrow 12:30": the new row stands right under the strip behind the sheet and is on screen when the sheet closes; in the quick sheet the Hide button stands at the chips' end and nothing of the preview shows between the chips and the keyboard, at the largest text size too; open the time chip: All day, Starts and Done are whole; Week shows "Team / lunch" and "1:1 with / Mira", a column too narrow for three letters shows colour alone; Month's chips end in a cut letter, not "…"; in the calendars sheet at the largest text size a server's address wraps after its "@" or a dot without a hyphen.

### The invitations list, event search and Calendar settings on a device — web anchor: none for the list and search (named web follow-ups), `ui/src/components/calendar/calendar-settings` for the defaults
Needs a device because: the list's cards, the reply confirmation opened from a row, the Undo toast over a pushed screen, the search field's keyboard, the settings' menu pickers and the embedded notification rows are app-target UI. That the count is the list's counted rows and reaches the line and the tab, Not now leaving at once with the server's count in its message and Undo, a refusal putting the row back, a read older than a write never drawing a row back, live re-reads, the offline copy and its refusals, the list opening on a notification's row, search's pause, stale answers, order, hidden calendars, the offline search of the saved months, the last five searches, each default written alone and a refused one kept are covered by `CalendarInvitationsListTests` and `CalendarSearchAndSettingsTests`; one card for one answer on the event page by `CalendarEventPageDecisionTests`. Confirm: the amber line above the List opens the list, and its number is the number of cards above the folds; Accept on a card opens the same confirmation as the event's page, Send reply closes it with a toast naming who was told and the card leaves; Not now moves the card under "Set aside" at once with Undo, Undo brings it back; Set all aside, then Undo; Accept change on a change and Add to calendar… on an invitation in no calendar; Open mail opens the reader; in flight mode the list says it is a copy and nothing that needs the server can be pressed; the bar's search on Calendar opens search with the keyboard up; type "dent": hits appear after the pause with the word marked, upcoming before past, a hit in a hidden calendar says so, tapping a hit opens its page and Back returns to the hits; in flight mode the line says only the saved months were searched; Calendar settings from the "…" menu and from Settings → Calendar and contacts: change the length, the reminder and the calendar and see the quick sheet start with them; Week numbers off hides them in the strip, Month and Week without moving the days; with notifications off for the app the line on top and both switches say nothing can show.

### Contacts and the people connections, third look: the scrolled list's top edge, large text, the call question, the person over the composer — web anchor: `ui/src/components/contacts/`
Needs a device because: the hard scroll edge under the navigation bar, the slot's short forms and the group page at the accessibility sizes, the reader's call question and the person sheet over the composer are app-target UI behind the calendar and contacts switch. The "All mail with" lines per address with their own counts, the year kept through "Year unknown", the refusal naming its address book and keeping the input, the name a contact without one is shown by, whose number a mail's number is, the short slot lines and the account a mail from a person's page is sent from are covered by `PersonPageTests`, `ConnectionsTests`, `ContactFormTests`, `ContactsStoreTests` and `ComposerStoreTests`. Confirm, with the switch on and a calendar server: scroll the contacts list two screens: rows end at the bar's lower edge, nothing reads through behind the title or the clock, the letter header pinned under the bar is whole; at the largest text size go offline on Contacts: the capsule is the offline symbol and a time, a failed refresh reads "Not refreshed" with Retry, a birthday shows its cake beside a whole name, the faces' names are first names on up to two lines, a restored draft's Discard stands under its sentence, Settings → Calendar and contacts shows each server's remedies under its state; a person with two addresses who mailed from both: two "All mail with <address>" lines, each opening that address's mail; tap a contact's number in a mail: the question names "Lena Hofmann · mobile" and offers Show Lena Hofmann, another number offers Add to a Contact…, and adding one she has says she already has it; in the composer long press a recipient: "Show Lena Hofmann" opens her page with Done at the top left, no Mail button, her addresses and groups as plain text, and Add to a Contact… there shows its Undo over the sheet; a group of four opens without letter headers and its bar reads "Mail 4"; edit a contact with a birth year, Year unknown on and off: the year is back; clear both names and keep the company: the form says what the contact will be shown as; Mail on a person's page starts from the account of the newest mail with them.

### The invitations list, search, settings and reminders after their fourth look — web anchor: none for the list and search, `ui/src/components/calendar/calendar-settings` for the defaults
Needs a device because: the cards' wrapped lines, the pinned buttons of the reminder question, the Undo toast's room under the list, the search column's width at each text size, the settings' calendar menu and the notification extension are app-target UI or exist only on a device. Which own copy of a reminder may have shown (a copy taken back before it fired leaves the shown list, in every window and also while notifications are off), a pushed reminder already on screen never followed by the own copy, a copy of an occurrence the phone holds taken back once it stops reminding, the default calendar setting outranking the calendar used last until a calendar is picked again, the list's count told after every read, an answered row leaving at once, Bring all back, search counting only a whole list and asking a failed page again, the short resend title and the read-only refusal's words are covered by `CalendarNotificationTests`, `CalendarSearchAndSettingsTests`, `CalendarInvitationsListTests` and `CalendarAnsweringTests`. Confirm: decline an event with a reminder on the phone, accept it again on the web with the phone locked, wait for its time: the reminder sounds; a reminder shown by the push while the phone's clock is a few seconds behind does not come again 45 seconds later; open Calendar for the first time at the largest text size: both answers stand at the bottom; on a repeating invitation the second line reads whole, wrapped, with "from …" never starting a line after a dot, and today's card carries "in … min"; Not now: the toast reads in two lines and the lowest card's buttons scroll clear of it; "…" → Set all aside, wait, "…" → Bring all back; answer a card: it leaves when the sheet closes; a change reads "Update my calendar", a cancellation "Mark as cancelled"; search "dentist" at the largest text size: the calendars' bars stand in one line and "Dentist" is not broken; settings: the calendar's dot is its own colour; change Calendar under New events, open the quick sheet: the event starts there; pick another calendar in the sheet, add, open it again: it starts in the picked one.

### Calendar and Contacts on the phone, in one walk of about ten minutes — web anchor: `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: the gestures, the notifications, the background refresh, airplane mode, sound and Face ID exist only on a device. The `Walk` workflow (`gh workflow run walk.yml`, `Tooling/walk/walk.sh`) runs the simulator build against a real seeded server and takes from this walk, with a picture, the accessibility tree and the app's own state for each: the app's own sign-in (only the browser sheet is replaced) and a cold start that comes back signed in (1, without airplane mode); the first open's question, Allow, and the List filled from the server (2, without measuring that no row moves); a typed add, and an add made with the server unreachable that arrives once when it is back (4); an invitation accepted with the reply in the organizer's mail (6, without Not now and Undo); the pending reminder as iOS holds it (7, without the banner); a person's newest mail and event, and a contact created, edited and deleted on the server (10, without the photo and Year unknown); and beyond this walk Day, 3 Days, Week and Month, an own event renamed and moved, an event deleted, the calendars sheet, search, Calendar settings' servers and a light pass. Steps 3, 5, 8, 9 and 11, and the parts named above, stay for the phone. The entries above hold each screen's full list; this walk is the order to try what only a real server and a real phone show, with a calendar server set up and the web open beside the phone.
1. Sign out in Settings and sign in again: right after the sign-in Mailboxes shows Mail, Calendar and Contacts at the bottom, without restarting the app. Close the app, switch airplane mode on, open it: the bar is still there. Airplane mode off.
2. Tap Calendar: the question whether this phone should remind, both answers in sight; say yes and allow notifications. The List fills from the server with nothing saved on the phone yet: when the amber invitations line comes, no row moves under it.
3. Fling a year ahead and back: no row jumps; Today returns in one move. View → Day, long press an event, drag it an hour, drop: "… moved to …" with Undo, which still works after nine seconds; drag an event of a series and Cancel the question: it goes back and the hours do not move.
4. Tap +, type "Lunch tomorrow 12:30", Return: the row stands behind the sheet; close it: the row is on screen and on the web. Switch airplane mode on, tap +, add "Call the landlord 20:30": it is kept on the phone and the capsule says one is waiting; airplane mode off: within seconds the row is an ordinary one and the web shows it once.
5. Tap +, type "Pottery class", More, type a place and two lines of notes, swipe the app away in the app switcher, open it again, + and More: "Restored what you had typed at …" with everything. Cancel, Discard (the question names the sheet's line), then + at once: the sheet is empty.
6. Open an unanswered invitation, Accept: Send reply in sight, also with the note's keyboard up; send: the line under the bar turns to Reply sent, and the organizer's mail client shows the answer. Tap the amber line above the List: Not now on a card, Undo from the toast; the tab's count and the line follow.
7. On the web add an event starting in eight minutes with a reminder five minutes before, swipe the app away and lock the phone: one banner with sound at its time. An invitation's banner on the lock screen: Accept opens the confirmation after Face ID and sends nothing by itself.
8. In the phone's Settings turn notifications off for MailVerdict: the event's page, the form's reminders, the quick sheet with a time typed and the reply confirmation each say "This phone will not show the reminder"; turn them on again.
9. Change the calendar server's password (or revoke the app password) on the server: in Settings → Calendar and contacts the server says the sign-in was refused, or that it did not show the account, with Change password; enter the new password: it syncs again and the line goes.
10. Contacts: open a person: their newest mail opens the reader, an event its page. Edit a contact: change the photo, turn Year unknown on and off (the year comes back), Save; in Apple Contacts or Nextcloud only the changed lines differ.
11. Over the day, with the app closed for a few hours: a reminder of an event moved on the web meanwhile comes at the new time (the background refresh and the push).

### The all-day area of Day, 3 Days and Week: a stacked list that scrolls — web anchor: `ui/src/components/calendar/time-grid.tsx` (the all-day tray)
Needs a device because: the area's scrolling inside the header, its height animating at a page turn, the pills' looks and the lane height at each text size are app-target UI. Which events a page's area holds (every one, none folded away), their lanes (an event over several days first and across its days, then by calendar, birthdays last), how many rows the area shows (up to three, three and a half past that) and when that may change (at a page turn, or growing for a change while the page is read, never while an event is moved) are covered by `CalendarGridTests`; `/calendar/grid/state` reports the page's lanes, the rows shown and a row's height. Confirm: on a day with four or more all-day events the area shows three and a half rows and scrolls by itself while the hours below stay; swipe to a day with fewer: the area settles to its height after the swipe, never during it, and a day without any has no area; scroll the hours: the area does not move; have an all-day event added on the web while the day is open: the area grows by a row once, and one removed leaves it as it was until the next page; tap a pill: the event opens, a birthday the person; a vacation over three days is one pill across them in 3 Days and Week with the days' own events under it; Week's pills show their first letters, cut without "…"; at the largest accessibility size every pill keeps one line and the area is still three and a half rows.

### The all-day area's look, a day's opening hour, Week's titles and parity with the Android client — web anchor: `ui/src/components/calendar/time-grid.tsx`, `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: the pills' tint and edge, the hairline under the area, the opening offset, Week's lines cut at a block's edge, the Today pill's arrow, a long press on a pill, Month's "1 Jan", the amber outlines, the avatar ink, the quick sheet's fixed More and the contacts chip brought into view are app-target UI. Which lines a Week title is set in, where a page opens (today on now a third down, another day with the hour before its first timed event at the top, 07:00 without one, never cutting an hour label), where today lies from a view, the first of a month's words, the organizer under "Organized by", the answer card without the declined sentence, the capsule's "unsent", a stored prefix left out of the filing, the initials' contrast in light and dark and the queue notice handed over once per wording are covered by `CalendarGridTests`, `CalendarEventPageTests`, `CalendarEventPageDecisionTests`, `CalendarStoreTests`, `ContactsStoreTests`, `SenderFormattingTests` and `CalendarNotificationTests`. Confirm: Day, 3 Days and Week on a day with five all-day events in light and dark: the pills are pale tints with a coloured left edge and dark words, quieter than nothing above them, and a thin line runs under the area from the screen's left edge; Week shows "Haircu", "Parent", "Team / lunch", never a line starting with a word's remainder; tap a day in the strip a week ahead: its first event stands about an hour under the area, and a free day opens at 07:00; Today points left from next week and up from a List scrolled ahead; long press an all-day pill: it shakes and says all-day events are moved from their page, and the area still scrolls by itself; Month across a month's end reads "1 Jan"; an invitation's No answer pill carries an envelope and a thin amber edge; initials avatars of every colour read clearly in light and dark; the quick sheet's More stays at the row's end while the chips scroll; open Contacts with a group chip chosen far to the right: it is in view; a number in a mail offers Send a Message; leave a queued event unsent for four hours, then open the app twice: one notice, sounding once.

### The invitations list, search, settings and the calendars sheet level with the Android client's fourth round — web anchor: `ui/src/components/calendar/`
Needs a device because: the line along the top of search while new words are searched, a birthday among the hits opening the person, the spinner in a pressed answer, the refusal standing over the calendars sheet, a circle moving on the tap and a tap or long press just beside a short event in a grid are app-target UI. Where new events go (the settings row, "New events go here" and the quick sheet one answer, picking the default taking the phone back), a calendar's change drawn at once and put back when refused with its sentence, a notification's invitation dropped once a read lacks it, a person's next birthday among the upcoming hits, the hidden calendar named, the near block within 12 pt, the drop's "Move …?" title, the mail kept through More, day headers in weeks up to nine and a weekday typed on that weekday with a time still ahead being today are covered by `CalendarSearchAndSettingsTests`, `CalendarAnsweringTests`, `CalendarInvitationsListTests`, `CalendarGridTests`, `CalendarEditingTests` and `CalendarCasesTests`. Confirm: search "den", then "dentist" quickly on a slow line: a thin line runs along the top of the list, the old hits fade, nothing moves; search a contact's name whose birthday is ahead: the birthday is among the upcoming hits with its weekday and opens the person; Accept on one card, at once Accept on another: the first shows a spinner in green, the second does nothing; Calendars in airplane mode: tap a circle: it moves at once, moves back and the sentence "… is still shown." stands over the sheet until closed; file an event in Work from the form: Calendar settings' row says Work and "Used last on this phone. Your default is Personal: pick it to go back to it."; pick Personal: the row, "New events go here" and the quick sheet say Personal; in Day tap and long press just above and below a 15-minute event ten times each: it opens or lifts every time and no new event starts; drag an event in a series and drop it: the question reads "Move <its title>?"; "New event from this mail", More, Save: the event's page links the mail; type "Zahnarzt Mi 15 Uhr" on a Wednesday before three: the preview names today.

### One selected day, one way to say an add, Undo counted from the action, the phone on its side — web anchor: `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: where the List and the grids land after an add or Show in calendar, the toasts' timing over sheets, the contact form's line under a phone number and the app turned on its side are app-target UI. That an add or Show in calendar selects the event's day, the heading coming in above the row where both fit, the title naming the selected month while a jump is owed, a grid's landing an hour above the event, the form's add said as the quick sheet's with Undo, a toast shown late standing only for its time left, a refusal never replaced by a lesser toast, a month read never dropping an event made after it left, no draft without words, a phone line without a digit refused and a Not Found save said in words are covered by `CalendarEditingTests`, `CalendarGridTests`, `CalendarStoreTests`, `ToastTimingTests` and `ContactFormTests`. Confirm: scroll the List two years ahead, open a person, an event, Show in calendar: the strip is on the event's week with its day selected, the title names its month, its day's heading stands over its row; tap a day next to it in the strip: that day of the same year; in the List tap +, add "Gym fri 19:00" on a Monday: the strip moves to Friday and the List shows Friday's heading with Gym under it behind the sheet; More, Save a new event in Day at 21:30: "Added: …" with Undo, the event an hour below the top; Undo takes it away; add in the quick sheet, wait eight seconds, close the sheet: no toast; close it after two: Undo for about four; a move the server refuses: its sentence stays until closed, and a "Reply sent" arriving meanwhile shows only after it; long press an empty 18:00 slot, close it, tap +: no 18:00; in a contact type "Lead designer" in a phone line: the line says it needs a digit, Save is off, nothing above moves; turn the phone on its side in the List, Day, Week and Month and say how many rows and hours show.

### The phone on its side, a server that is down, ten seconds of Undo and what a real server's refusals look like — web anchor: `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: the calendar laid out on a short window, the bar standing as a rail at the leading edge, the compact day headers, the month's fewer lanes, the toasts under VoiceOver, a drag held at the grid's edge at real frame rates, a notification withdrawn from the lock screen and the sign-in screen after a real refusal are app-target UI. What stands above the content on a short window (no strip, no invitations line, the title in the bar, Day naming its day, Month's lanes for three weeks), which server error offers Change password, the ten-second Undo and its VoiceOver stretch, an edit of an event deleted elsewhere, the sign-in sentences, Discard from More throwing the line away, the same line bringing a draft back whole, the edge dwell, a shown reminder withdrawn and the List's end title are covered by `CalendarShortWindowTests`, `CalendarServersStoreTests`, `ToastTimingTests`, `CalendarEditingTests`, `SignInRejectionTests`, `CalendarAutoScrollTests`, `CalendarNotificationTests` and `CalendarStoreTests`. Confirm: turn the phone on its side in the List: the bar is a rail at the left, the month small in the bar's row, no strip and no invitations line, four rows or more; Day names its day ("Thu 24 Dec") and swiping a day changes it, five hours or more; Week keeps its day headers on one line and shows five hours; Month shows three weeks; the menu's Invitations entry carries the count and the Calendar tab its badge; turn it back: everything as before; open the quick sheet, the form, a reply confirmation and a contact form on the side: each can be filled and closed; stop the calendar server: Calendar settings says "The server cannot be reached. It is tried again by itself." with Sync now; change the password on the server: Change password is offered; move an event, wait nine seconds: Undo is still there; with VoiceOver on, the toast is read and Undo can be reached by swiping; delete an event on the web, edit it on the phone, Save: the one sentence, the event leaves the List; quick sheet "Pottery class", More, change the place, Cancel, Discard: the question names the line, the sheet closes, + opens empty; drag an event to just above the bottom edge and let go at once: it lands where drawn; hold it there: the hours scroll after about a third of a second; a reminder on screen, delete its event on the web, open the app: the notification goes; delete a contact: "Contact deleted"; tap the words "All day": it toggles; turn Event reminders on with notifications off: the switch stays under the finger.

### The Mail tab's dot while something waits behind the bell — web anchor: `ui/src/lib/bell-badge.ts` (the bell's number)
Needs a device because: the dot is app-target UI drawn over the bar's glass, the count it follows changes through a real server's alerts and another device's reads, and VoiceOver's reading is heard only on a phone. The dot means what the bell on Mailboxes counts for this phone, the same number as on the app icon: new mail (unless "Bell badge counts new mail" is off) and the other notices, such as a failed sync or a chat waiting for you; never the unread mail of a folder, and never reminders or invitations. That the dot shows only above zero, never while the number is unknown, follows the alert events, survives a restart and is the one number the bell reads too is covered by `MVDeviceBadgeStoreTests`; `/shell/state` reports `mailDot`. Confirm, with a calendar server: in Calendar, have a mail arrive for a folder that alerts: a small amber dot appears at the Mail tab's top right, where the Calendar tab's number stands, and nothing in the bar moves; with an invitation waiting both marks look like one family; read that mail on the web: the dot goes from the phone without touching it; open Mailboxes: the bell shows the same count the dot stood for, and dismissing the notices there takes the dot away; turn "Bell badge counts new mail" off on the web with only new mail waiting: the dot goes; quit the app with something waiting and open it in flight mode: the dot is there; with VoiceOver the tab reads "Mail, new notifications"; on the phone's side the rail's Mail tab carries the same dot; at the largest ordinary text size the dot still sits at the symbol's corner.

### Week's titles running on, Month's one-day chips, the birthday cake in the day headers, the quick sheet's chips in rows, a series' search hit — web anchor: `ui/src/components/calendar/`
Needs a device because: Week's lines in a block, Month's chips, the cake beside a day's number and its tap target, the quick sheet's rows over the keyboard and the search row are app-target UI. Which lines a narrow title is set in (a long word running on in even pieces where the block has the lines, else cut with nothing after it; a block under three letters showing the first letter), which Month items are solid (only what spans several days), where a birthday stands (the day header in 3 Days and Week, the strip over Day, the all-day area of Day on a short window, the List's and Month's rows), the strip's cake replacing the Birthdays dot, the chips' rows (every chip whole, More and Hide together at the end of the last row) and "repeats monthly" in a hit are covered by `CalendarGridTests`, `CalendarBirthdaysTests`, `QuickChipRowsTests` and `CalendarSearchAndSettingsTests`. Confirm: Week on a day with a two-hour "Go bouldering": "Go / bould / ering", and a half-hour "Haircut" reads "Haircu"; an invitation side by side with another event in Week carries a letter, not an empty box; Month: a one-day holiday is a pale tint with an edge like a timed event's chip, a three-day trip a solid bar, also on the Monday a week cuts it to; on a contact's birthday a small pink cake sits at the top right of the day's number in the strip over the List and Day and in 3 Days' and Week's headers; tap it: the person opens; tap the number beside it: the day opens; give two contacts the same birthday: the cake opens a menu with both names; Day on a day with four all-day events and a birthday: the area holds only the four, the cake is in the strip; turn the phone on its side in Day: the birthday is back as the area's last pill; quick sheet with "Lunch with Lena tomorrow 12:30 at Pizzeria Roma": every chip is whole, in three rows at the default size, More and the keyboard button at the end of the last row; tap the time chip: the wheel replaces the keyboard and no chip moves; at the largest accessibility size the day and time chips are whole; on the phone's side the chips are one row that fades out before More; search "dentist": Team breakfast reads "repeats monthly" over its guest line.

### What a real server showed: the bar on Contacts, search typing, delete with Undo, true lines on real data, the grids' one title rule — web anchor: `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: the bar's place, the search field's focus under a real keyboard, the toast's Undo, the forms with VoiceOver, the wheel and the keyboard, the sheets' heights and the grids' lines are app-target UI. A delete held until Undo's time is over and sent then, a refused one coming back, the quick sheet's line after the queue sent an add and its Undo, the next line on the day just used, no UTC time line, the sender by name and "Forwarded by" only for a real forward, a person's mail rows by direction and the phone's clock, the invitation card's time in the calendar's form, the title rule's cases (`calendar-cases/block-titles.json`), the no-push line left out of the sheets, the calendars sheet's heading and answering line, the own guest row and the nameless calendar part are covered by `CalendarEditingTests`, `CalendarInvitationsListTests`, `PersonPageTests`, `InvitationCardBuilderTests`, `CalendarEventPageTests`, `CalendarCasesTests`, `CalendarAnsweringTests` and `ConversationDocumentBuilderTests`. Confirm: Calendar, Contacts, Calendar with one thumb at the bar: it stays under the thumb on all three roots; the bar's search on Contacts opens the list with its field and the keyboard up, Back lists the whole book; calendar search: type "planning" at once, then clear with the cross and type it a key at a time: every letter stays, the keyboard stays up while the hits change, a drag on the hits lowers it; delete an event without guests from its page: it leaves at once, "Event deleted · Undo", Undo brings it back, without Undo it is gone on the web after about ten seconds; an event with guests or in a series still asks; offline add a quick event, come back online with the sheet open: the line turns to "Added: …" and its Undo deletes it on the server; add "Lunch tomorrow 12:30", then type "Call 15:00": it starts tomorrow; in the event form tap the title, then the start time: the keyboard goes before the wheel opens; with VoiceOver the contact form's and event form's fields are read by their labels; Week on a busy week: titles break between words, a long word is cut at a whole letter, a one-word title runs on, no hyphen; 3 Days: "Quarterly planning Q1" reads "Quart / plann"; all-day chips in Week end on a whole letter; the strip's cake stands under today's number, clear of the red circle; Month: Saturday's chips keep a margin from the edge; the first-open question shows its whole reason above the two answers; a person's page scrolled: the photo is covered under the bar's buttons; offline: the calendar's and contacts' capsules are opaque, and the calendar's leaves while the quick sheet is up.

### A delete with Undo that the app leaving or ending cannot lose, and the last of Android's real-server round — web anchor: `ui/src/components/calendar/`, `ui/src/components/contacts/`
Needs a device because: the scene going to the background, iOS ending a suspended app, a swipe in the app switcher, the background task finishing a request, the first frames after a cold start, a VoiceOver reading and a finger on a strip's cake are app-target behaviour. That a held delete is kept on the phone before its time is over, sent at once when the app leaves the screen (Undo ends there), sent on the next start when the app ended first and never drawn meanwhile, that coming back to the screen leaves a standing Undo alone, that a refusal names the event, that a held event reminds of nothing, the waiting add named, a book holding nobody or whose address books changed read whole, "No address book found", a synced server listing nothing not healthy and the List going back to the chosen day once it held nothing are covered by `CalendarEditingTests`, `ContactsStoreTests`, `CalendarServersStoreTests` and `CalendarStoreTests`. Confirm: delete an event without guests, "Event deleted: <title> · Undo"; at once press the Home gesture: the toast is gone on return and the event is gone on the web within seconds; delete another, open the app switcher at once and swipe the app away: on the web the event stays until the app is opened again, then goes, and the phone never shows it; delete one, pull down Notification Centre and push it back up within the ten seconds: Undo still stands and brings it back; delete one in airplane mode and leave the app: on return "Not deleted: <title>. The server cannot be reached…" stays until closed and the event is back; a reminder due in a few minutes on an event deleted with Undo does not ring; kill the app in Calendar and open it: the first frame is a blank page or the saved List with its invitations line, never "Loading" months that the List then replaces; with the calendar server refusing the password: Contacts says "No address book found" with no Add, Calendar settings shows the server with an amber mark and "No calendars or address books found"; let it in again: Contacts fills on the next refresh without signing out, and the List stands on the chosen day; in the strip and in Week's headers tap the lower half and the centre of a birthday's number: the day opens; tap the cake: the person; on the phone's side in Week the cake stands to the right of the number; with VoiceOver the Calendar tab reads "Calendar, 2 invitations wait".

### Contacts search keeping every letter typed in one go, and the quick sheet's line typed as it opens — web anchor: `ui/src/components/contacts/`
Needs a device because: the search field under a real keyboard while results and a refresh redraw the list, and typing into the quick sheet in the moment it opens, are app-target behaviour. That a kept draft arriving after the line was typed is offered rather than put in its place is covered by `CalendarEditingTests`; the walk's step 15 types "whitfield" into Contacts search five times and reads the field each time, and `/contacts/state` reports the search's query. Confirm: Contacts, the bar's search, type "whitfield" as fast as you can, five times, clearing with the delete key between: the field holds the whole word each time while Dana Whitfield appears; pull to refresh during a search and keep typing: nothing typed goes; Back lists the whole book with an empty field; type a quick-sheet line, close the sheet, open it again and start typing at once: what you type stays and "Earlier draft" offers the old line.

### This phone's own way in: set-up with the Mail Key, unlocking after a restart, letting devices in, Security — web anchor: the server's `docs/unlock.md`
Needs a device because: the Keychain shared with the notification extension while the phone is locked, a silent push, the extension's thirty seconds, Face ID, the password app's sheet, AutoFill, the camera and the share sheet exist only on a phone. The sealing against the key service's form, the order of the set-up steps, a lost answer repeated, a Mail Key never kept shown anew, one that was saved staying the key, a removed phone asking again, no sign-out for a device refusal on requests or the live stream, one unlocking for many requests, the read that falls back to the saved copy, the digits, the card's quiet days, the wake's words and the beginning and end of the line about mail still arriving are covered by `UnlockTests`, `MVDeviceAccessTests`, `MVDeviceSetupStoreTests` and `MVSecurityStoresTests`; `mac.yml` pictures `setup-*`, `security*`, `let-device-in`, `mailboxes-ways-in-card` and `mailboxes-catching-up`. Confirm: sign in as a new person: the Mail Key stands there after a moment, Copy alone leaves Continue grey; Save in Passwords opens the password app's sheet, choose Not Now, then fill the field from the keyboard's key: nothing is offered and the app says it asks again; save it for real and fill it in: "Saved and checked"; the PDF prints with a code the camera reads; kill the app while the Mail Key shows, open it: a new one shows with "This replaces the key you were shown before", never the mailbox; save the PDF and kill the app before Continue, open it: the mailbox, and on a new phone the key in that PDF opens it; sign out and in: straight to the mailbox; a second phone: two digits, type them on the first, Face ID, the second opens within two seconds; wrong digits three times: the sheet says the request ended; Security: rename, remove, and Remove and Change All Locks for the second phone, which then shows "New iPhone" without signing out; restart everything on the server with the app closed and the phone locked: within two minutes the quiet notification reads "Mail is arriving again", no sound; the same in airplane mode, then off after fifteen minutes: "Open MailVerdict to keep receiving mail" with a sound, and opening the app takes it away; restart everything and open the app: the list is there at once, new mail runs in under "Mail since … is still arriving", and the line goes; restart the phone and do not unlock it once: the push shows the plain sentence, and after the first unlock the app opens as always; share a file into MailVerdict while the server is locked: it arrives.

### Agreeing to an AI provider, taking over a set-up, a mailbox started over elsewhere, and signing out for good — web anchor: `ui/src/components/common/ai-provider-question.tsx`, `ui/src/components/settings/security/`, the server's `docs/unlock.md`
Needs a device because: the question on Mailboxes and in the assistant, the switches, the operator's page, the search's lines and what a second phone does to this one are app-target UI over a real server. The one answer for every open address, an answer to a provider that changed meanwhile, the words, the set-up's switch, the assistant offering nothing it would refuse, the search asking again while it catches up, a session the server issues and does not count leading to set-up, the order at sign-out, a mail that may have been sent never called unsent, a search nobody answers asked again and the calendars an event can go to are covered by `AiProvidersTests`, `MVDeviceSetupStoreTests`, `AssistantStoreTests`, `SearchStoreTests`, `MVDeviceAccessTests`, `ServerSignOutTests`, `MailboxesSupportTests` and `CalendarEditingTests`; `mac.yml` pictures `setup-mail-key-ai`, `setup-unfinished`, `security-rest`, `operator-view`, `mailboxes-ai-question`, `assistant-ai-question`, `assistant-ai-off`, `search-catching-up`, `search-down`, `mailboxes-unsent-notice` and `list-unsent-notice`. Confirm: change the provider on the server: the question stands on Mailboxes, No takes it away here and in an open browser; the assistant then says it is off and Allow It turns it on; a search by meaning after a No says why and Change That opens Security; begin a set-up in a browser, close it while its Mail Key shows, sign in on the phone: "Set Up Here?"; start over in the browser, then open a folder on the phone or come back to the app: it offers the earlier mailbox, and Bring It Back brings the mail back; send a mail to an address the server refuses: it is named above Mailboxes and every list with the reason, and put away here it is gone in the browser too; sign out on the phone: Security in the browser reads "Signed out" for it, and signing in again goes straight to the mailbox.

### Mail that was not sent, moves with Undo, the Mail Key kept by hand, and what the messages cover — web anchor: `ui/src/components/mail/compose-dialog.tsx`, `ui/src/hooks/use-mail-intents.ts`, the server's `docs/unlock.md`
Needs a device because: iOS ending the app, the sheet coming back after another screen took the window, the keyboard's Next and its bar, a message standing over the bottom bar, the password app and the text at its largest are app-target UI. That opening, closing or filling one composer never touches another's text, that a reply opens again without a connection, that an address assumed offline is settled before sending, whose mail it is after a sign-out or a mailbox started over, where each move says a mail went, that a mail moved elsewhere stays open and that a key filled in counts are covered by `UnsentMailTests`, `ComposeRecoveryStoreTests`, `ComposerStoreTests`, `MVMailListStoreTests`, `ReaderListSyncTests`, `ReaderPagingStoreTests`, `SpamReviewStoreTests`, `MVSecurityStoresTests` and `MVDeviceSetupStoreTests`; `mac.yml` pictures `mailboxes-unsent`, `composer-unsent-offer`, `composer-not-sent`, `composer-close-offline`, `list-undo`, `reader-undo`, `reader-moved-elsewhere`, `security-new-key` and `setup-earlier-key`. Confirm: reply to a mail, type two lines, swipe the app away in the switcher, open it: "Not sent: Reply to …" with Open, and the row stands on Mailboxes; close it with the X, then New Mail and close that: the row still stands; press Reply on the same mail: it offers the earlier text, type a word first, take the offer: both are on Mailboxes; airplane mode: New Mail opens, an address and Next twice puts the cursor in Subject, Return in the text; X, Keep on This iPhone; back online, open it from Mailboxes and send: it goes from the usual address; remove this phone in another browser while writing: after it is let in again the mail stands there as it was; open a mail, Delete, at once Delete again: the second goes too and no message lies on the bin; Move to a folder: "Moved to <folder> · Undo"; archive on the web the mail open here: it stays, and the message names Archive; Make a New Mail Key: the question first, then copy, paste into a note, paste back: Done lights up; Earlier Mailboxes, Open, Cancel: back on Security with the mailbox as it was; Security and New Mail Notifications call this phone the same, and a new name given in one stands in the other.

### A conversation's unread mails, and what the reader's buttons take — web anchor: `ui/src/components/mail/reading-pane.tsx`, `ui/src/components/mail/thread-message.tsx`
Needs a device because: what is on the screen is measured in the web view as it scrolls, and the folding, the dot and the Options menu are touched. Which mails unfold, how much of one must show before it counts, that one marked unread by hand stays unread, that a neighbour ahead of the pager is not read and that each of the two ways of archiving takes what it says are covered by `ReaderAnchorAndReadPolicyTests`, `ReaderSessionTests`, `ConversationDocumentBuilderTests` and `MessageActionSetTests`; `mac.yml` pictures `reader-conversation`, `reader-conversation-options`, `reader-undo-conversation` and `reader-invitation-end`. Confirm: with Group by Conversation on, have two long unread mails in one conversation and your reply between them: both stand unfolded, your reply folded; go back without scrolling: the row still counts one unread; open it again, scroll until the older one fills half the screen, go back: none; fold an unread mail before it was seen: the dot stands on its row, and unfolding it in sight takes the dot; the line under the title names whose mail is open, and tapping the target sign on the other changes it; Archive: "This mail moved to Archive" and the row is back with one mail less; Options, Archive Conversation: "Conversation moved to Archive", the row is gone, Undo brings all of it back; scroll an invitation to its end at the largest text: every answer stands clear of the bar.

### Opening a mail that was not sent, and settings left with Back — web anchor: `ui/src/hooks/use-unsent-mail.ts`
Needs a device because: a message has to be given up by a real mail server, and whether a field leaving the screen is told in time is UIKit's. Which entries get a notice, what is kept, the question before sending again and the request under a new key are covered by `UnsentReopenTests`; `mac.yml` pictures `composer-reopened`, `composer-send-again` and `notifications-unsent`. Confirm: make a send fail, press Open on its notice: text, recipients, sender and files are back; for one that may have arrived, Send asks "Send it again?"; afterwards the notice is gone on the web too; a mail written on the web with rich formatting keeps its text. Type a number into a setting, go Back without Done, open it again: it is stored.

### A mail changed after a lost answer, and alerts that lead to a page — web anchor: `ui/src/lib/repeated-send.ts`, `ui/src/components/layout/notification-bell.tsx`
Needs a device because: an answer lost on a real network, and a tap on a real push or a bell row, exist only there. What each answer to a send means, what is kept, the second question, Undo of a second message and where each link leads are covered by `RepeatedSendTests`, `ShareStoreTests` and `PushTapLinkTests`; `mac.yml` pictures `composer-second-message`. Confirm: send a mail and switch to airplane mode the moment you press Send, so the answer is lost; back online, change a sentence and send again: the composer says an earlier version went out and keeps the text; Send asks "Send a second message?" and the recipient gets exactly two; the same without changing anything: one mail. Tap a "Your calendar server does not answer" row and its push: the calendar, or the accounts for a refused password; tap "12 new messages": Mailboxes, and it stands under Mail in the bell.
