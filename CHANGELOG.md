# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/),
and this project adheres to [Semantic Versioning](https://semver.org/).

## [Unreleased]

## [0.30.0] - 2026-12-31

### Added

- This iPhone has its own way into your mailbox. After a restart that locked the server it unlocks it
  by itself: when the app opens, on a silent push, or from a notification that then says how it went.
- First set-up with your Mail Key: saved in Passwords or as a PDF with a code to scan.
- A new iPhone is let in from another device by two digits, or by the Mail Key, filled in or scanned.
  Letting another device in asks for Face ID.
- Settings > Security: your ways back in, your devices, the Mail Key, agent keys, and who unlocked the
  server after a restart. A lost device is removed with all locks changed.
- While the server catches up, lists and Mailboxes show what is saved on the phone and say so:
  "Mail since 03:02 is still arriving".
- A set-up begun on another device and never finished can be taken over here.
- Your mail goes to an AI provider only once you agreed: a switch at set-up, one question on Mailboxes,
  and switches under Settings > Security. Where search by meaning or the assistant is off for that reason,
  it says so and offers the way back.
- Security lists devices that are signed in but were never let in, changes all locks, and shows what the
  operator can see.
- Search says when the server is still catching up, and fills in by itself.
- Mail you began and did not send is listed on Mailboxes by name, replies and forwards too, until you
  open or remove it. It belongs to you, not to the phone: nobody else who signs in here sees it.
- A mail can be written, and a mail answered, without a connection, and kept on the iPhone.
- A mail changed after a send that got no answer is not called sent: the app says that an earlier
  version went out, keeps your changes and asks before it sends them as a second message. A mail taken
  back on another device is kept too.
- A calendar or contacts server that refuses or does not answer is told in the bell, and a tap leads to
  the day, the contacts or the accounts. The line for many new mails counts as mail and opens Mailboxes.
- Archive Conversation and Delete Conversation in the reader's Options, for a conversation with several
  mails. The buttons go on acting on the open mail, the page names it, and the message afterwards says
  which it was.
- A new Mail Key counts once you fill it in, wherever you keep it. The field shows what is typed if you
  want it to.

- A mail that could not be sent, or may have been, opens again from its notice and from the bell, with
  its text and files. One that may have arrived is sent again only after a question.

### Changed

- A conversation opens with every unread mail unfolded. A mail counts as read once it was on the screen;
  a folded unread one keeps a dot.
- A Mail Key you saved stays your key when the app ends before Continue. The PDF carries when it was made.
- A mail the server could not send is named above your mail with its recipient and the reason, until you
  put it away there, in the notifications or on another device.
- Search that nobody answers says so and is asked again by itself; what was found stays. Search by meaning
  that you turned off no longer makes you wait.
- Every move of a mail says where it went and can be undone: "Moved to Projects", "Moved to Junk".
- A mail moved on another device while you read it stays open, and the app says where it went.
- Messages stand above the buttons at the bottom, not on them.
- In a new mail Next goes from To to Subject and on to the text, and the keyboard's bar with the
  attachment and the hide button is there in every field.
- Signing out, making a new Mail Key, marking a folder read and removing a sending address ask first.
- Mailboxes says when it is offline, loading, or could not be read.
- An iPhone is called by its model until you name it, by one name in every list of devices.
- "Ask before changes" is a menu that says what on and off mean.
- Search results no longer jump back to the first page while you read on; New Results is offered instead.
- Titles in the calendar's grids never break inside a word, and a quarter of an hour carries its name.
- Sent and Drafts show whom a mail goes to instead of your own name.
- Editing an account names every field.
- At the largest text sizes: an invitation can be declined from the mail, the choice to mail guests comes
  before the button that mails them, tickets show their day, counts stand under a mailbox's name, and
  buttons, account names and addresses no longer break inside a word.
- The app needs MailVerdict 11 on the server.
- What you search for, write to or name is sent in the body of a request, never in its address.
- A mail that may have been sent is called that, never "failed" or "could not be sent".
- An event can be moved only to calendars of its own calendar account; the server refuses the others.

### Fixed

- Archiving or deleting a whole conversation opened from search results moves past its other mails.
- A settings field or a unified view's name saves what was typed when you go back.
- Why a mail did not go out is said in words, above the mail and in the bell.
- A mail the server had already given up on is no longer reported as sent when it is sent again.
- Names with ä, ö, ü and ß are also found typed as ae, oe, ue and ss in the lists the iPhone searches
  itself.
- An invitation filed in a calendar that cannot answer it says so.
- Sent and Drafts name the recipient where a name is known, and a grouped row counts the whole
  conversation.
- A tap on "Not put back from the archive" opens that mail.
- A Mail Key that was made and not yet checked says that, instead of sounding as if there were none.
- A mailbox started over on another device no longer leaves this iPhone stuck: it offers to bring the
  earlier mailbox back or to set up the new one.
- Signing out also ends the sign-in on the server, from the set-up screens too.
- The buttons on the assistant's cards show their words, also where you approve a change or a mail.
- A mail taken back with Undo is kept on the phone at once, also when the composer is closed before it has
  loaded.
- The card about a single way in shows after the server was found locked.
- An address book read that was cut short starts over when the server no longer knows where it stopped.
- While the server still holds a key to your mailbox, an iPhone that has its own way in uses it and
  keeps it, instead of setting itself up again.
- Unlocking right after a server restart asks a few times while the key service starts, instead of
  giving up at once.
- Security says that a Mail Key nobody has tried is not checked yet, that a device which was never let
  in may still show notifications until it is removed, and that removing a lost device changes the locks
  only as *Lost or Stolen*.

## [0.29.9] - 2026-12-26

### Changed

- Messages are read with SwiftSoup 2.15.1, which closes tables, lists and drawings the way browsers
  do and no longer slows down on markup built to stall it.

### Fixed

- A message or draft with hundreds of elements nested inside each other, as long reply chains and
  some senders' broken markup produce, keeps its text, links and images; only its deepest layout is
  left out.

## [0.29.8] - 2026-12-24

### Changed

- A birthday is a small cake under its day's number in the week strip and beside it in the day
  headers of 3 Days and Week, never on today's red circle; tap it to open the person (with several birthdays that day, a menu names
  them). Above a time grid it leaves the all-day area, where on a full day it was the last item
  and the first to be hidden. Day on a phone turned on its side has no header and keeps it there;
  the List and Month keep their rows.
- The quick sheet shows every chip whole, on as many rows as the width and the text size need,
  with More and the keyboard button at the end of the last row. A chip's picker no longer moves
  the chips. Where rows would leave too little room for the preview of what you typed (the
  largest accessibility text sizes, a phone turned on its side, a small screen), the chips scroll
  in one row instead, fading out before More.
- An event's title in Day, 3 Days and Week breaks between words; a word wider than the block is cut
  at its last whole letter and the next word starts the next line ("Desig / revie / navig"), and
  the block's last line ends with as much of the next word as fits. A one-word title runs on over
  the block's lines ("Hairc / ut"). There is no hyphen, and "…" only in a block wide enough for
  it. All-day chips in Week end on a whole letter.
- In Month an all-day event of one day is a tinted chip like the grids draw it; a solid bar now
  always means an event over several days.
- A repeating event in search results says "repeats monthly" (or "repeats every 2 weeks") instead
  of the whole rule, which its page still shows.
- Deleting an event without guests that is not part of a series asks nothing: it leaves at once and
  "Event deleted: <its title>" offers Undo; the delete is sent when Undo's time is over, or at once
  when you leave the app, which ends the Undo. A series or guests who would get a cancellation
  still ask first.
- On Contacts the bottom bar stands where it does on Mail and Calendar: the list has no search
  field of its own there, and the bar's search opens it with the field and the keyboard, as on
  Calendar.
- After an add in the quick sheet the next line starts on the day just used.
- A birthday is a cake everywhere: in the List, in Day's all-day row and in search.
- Without push, the event page says "Reminders may come late on this phone" with Details; the quick
  sheet and the reply confirmation no longer carry that notice.
- A person's mail rows say which way a mail went ("from Dana", "to Dana"), and the reader's
  invitation card says an event's time as the calendar does.
- The words of a few notifications and settings match the Android app: a reminder of an event the
  organizer changed by mail ends "the organizer sent a change you have not accepted", and a switch
  the server could not be told about says nothing more (the server is told later).
- Signing out forgets the last event searches.
- Calendar settings: "Calendar servers" says under it that servers are added and removed on the
  web, and the row beside it is "How to connect another server". A server that synced and lists
  nothing says "No calendars or address books found" with an amber mark, not a green tick.
- Contacts without any address book on the server says "No address book found" and why, and
  offers no Add; the bar's new contact button and the New Contact shortcut say the same instead
  of opening a form that cannot be saved.
- An add kept on the phone while offline names the event: "Saved on this phone, waiting for a
  connection: Pottery, Sat 26 Dec, 15:00".

### Fixed

- Calendar search kept only part of a word typed in one go ("plan" of "planning"), and after
  clearing the field nothing typed arrived.
- Contacts search could drop the last letters of a word typed quickly while results came in
  ("whitfi" of "whitfield"). In the quick sheet, a line typed the moment it opened is no longer
  replaced by the draft kept from last time; that draft is offered above the line instead.
- The invitations list said "Forwarded by" for an organizer's own mail, and named senders in their
  raw `"Name" <address>` form; a person's mail rows did too.
- An add made offline kept saying "Saved on this phone, waiting for a connection" in the quick sheet
  after it reached the server.
- An event stored in UTC showed a second "in UTC" time line on its page and a time zone row in the
  form.
- Times on a person's page and on the reader's invitation card ignored the phone's 12-hour clock.
- The offline capsule let the List's text show through, and stood behind the quick sheet.
- The event form's time wheel opened under the keyboard.
- The calendars sheet headed a server "alice · alice", and the own guest row without a name showed
  the address twice.
- The first-open question cut its second paragraph at the buttons.
- Month's Saturday chips ran to the screen's edge; the person page's photo slid under the bar's
  buttons; the delete question's last line touched its buttons.
- VoiceOver: the contact form's and event form's fields had no labels, contact rows were not
  buttons, List rows read a stray comma, and a List row under the strip was still reachable.
- A nameless calendar part in a mail is called "Invitation.ics", not "Attachment".
- An event deleted with Undo came back when the app was closed from the app switcher, or ended by
  iOS, inside the ten seconds: such a delete is now sent when the app next starts, and the event
  is not shown meanwhile, nor does it remind you.
- Contacts stayed empty after a calendar server that had refused the password let MailVerdict in
  again, until signing out: a refresh now reads the whole address book when it holds nobody or
  its address books changed.
- After the calendar had emptied and filled again, the List could stand two years back instead of
  on the chosen day.
- After a cold start the List could show months still loading for a moment before the saved List
  replaced them; it now waits for the saved List, invitations line included.
- A tap at the lower edge of a day's number in the week strip could open the birthday instead of
  the day, as could one at the number's corner in a phone on its side.

## [0.29.7] - 2026-12-24

### Added

- The Mail tab at the bottom carries a small dot while something waits behind the bell on
  Mailboxes, the same number the app icon shows: new mail (unless you turned that off for the
  bell) and the other notices. It shows whichever area is in front, so mail arriving while you
  are in Calendar or Contacts is not missed, and it goes when the bell is empty, here or because
  the mail was read on another device. It is never the unread count of a folder, and reminders
  and invitations stay out of it.

## [0.29.6] - 2026-12-24

### Changed

- The line that says this phone will not remind you (notifications off, reminders off on this
  phone, or the calendar's reminders off) stands wherever a reminder is set: in the full form,
  in the quick sheet and in the reply confirmation, from an event or from the invitations list,
  not only on the event's page.
- Whether a calendar server needs a new password or is only out of reach is the server's own
  answer from MailVerdict 10.8.5 on, so both apps and the web say the same; an older server's
  error text is read as before.

### Fixed

- "N events are not saved yet" sounds once for the same events, not again each time the app
  starts or wakes in the background.
- On a first start the invitations line no longer pushes the List's rows down when it arrives
  after them; the Calendar tab and the menu show the count at once, the line comes with the
  List's next move.
- After dragging an event, the hours scroll only once the move is made, never when the question
  about a series is cancelled, and on a phone on its side the moved event's start stays in sight.
- A quick sheet opened right after Discard in the full form can no longer bring the discarded
  line back.

## [0.29.5] - 2026-12-24

### Changed

- The calendar can be used with the phone on its side: the bar at the bottom becomes a rail at
  the left, the month stands small in the top bar, and the week strip and the invitations line
  step aside (the count stays on the Calendar tab and in the menu), so the List shows several
  rows and Day and Week several hours. Day names its day there, Week keeps its day headers on
  one line, and Month shows three weeks. Upright nothing changes.
- A calendar server that cannot be reached says so and offers Sync now; Change password is
  offered only when the server says the sign-in was refused or did not show the account.
- Undo is offered for ten seconds from the action, and longer with VoiceOver, which reads each
  message as it appears.
- Discard in the full form opened from the quick sheet throws the quick sheet's line away too,
  and the question says so. Opening the form again with the same line brings back everything
  typed in it.
- Deleting a contact says "Contact deleted". The words "All day" in the event form toggle it.
  The card that says why reminders cannot show stands under the switches, so turning one on
  moves nothing under your finger.

### Fixed

- Saving an event deleted elsewhere says it is no longer on the server, keeps what you typed and
  takes it off the List, instead of "Event not found".
- The sign-in screen after the server ended a sign-in says one sentence and never a code; a
  turned-off account is said in words.
- Dragging an event near the top or bottom edge scrolls the hours only while your finger rests
  there, so a drop aimed near the edge lands where it was drawn.
- A reminder notification of an event deleted elsewhere goes away at the next refresh.
- At the end of the List the title names the selected day's month.

## [0.29.4] - 2026-12-24

### Changed

- Adding an event, from the quick sheet or the full form, and "Show in calendar" select the
  event's day: the week strip, the month above it and the List always agree. The List shows the
  event with its day's heading above it, and Day, 3 Days and Week bring it in about an hour below
  the top.
- An event added from the full form is said as one added from the quick sheet ("Added: Gym, Tue
  29 Dec, 19:00"), with Undo while nobody was mailed.
- Undo is offered for its six seconds counted from the action: closing the quick sheet later
  offers it only for the time left, or not at all.
- A refusal stays until you close it; a message arriving meanwhile waits behind it.
- A phone number with no digit at all is refused at its line and Save stays off; letters beside
  digits are still fine. A save refused because the contact is gone says so in words.
- Custom repeat applies the rule it shows as soon as it opens.

### Fixed

- An event added while a month was being read no longer disappears when that read arrives.
- + after a long press on an empty slot no longer brings that slot's time along.

## [0.29.3] - 2026-12-24

### Changed

- Calendar settings, the calendars sheet's "New events go here" and the quick sheet always name
  the same calendar for new events. While the calendar used last on this phone outranks your
  default, the settings row says so, and picking the default takes the phone back to it. The two
  notification switches stand under their own header, and lengths read "30 min" and "1 h".
- In the calendars sheet a tap shows or hides a calendar at once, and the other changes of a
  calendar's page move on the tap too. A change the server refuses goes back, with a sentence in
  the sheet naming what stays. The sentence about what a tap does comes first; a calendar following
  the general reminder reads "General (15 min)"; task lists say why they are not shown.
- Event search shows a thin line and fades the old hits while new words are searched, finds a
  person's next birthday among the upcoming hits (it opens the person), names the weekday of every
  date ("Thu 17 Jun") and the hidden calendar a hit is in. Recent searches can be cleared.
- In the invitations list a set-aside row's button reads "Bring back". The answer pressed shows that
  it is being prepared, and the other rows' answers wait for it.
- A day header far ahead counts weeks up to nine before months, so 57 days is "in 8 weeks", never
  "in 1 month". A weekday typed on that weekday with a time still ahead today is today: "Zahnarzt Mi
  15 Uhr" on a Wednesday before three is this afternoon.
- A tap or long press just beside a short event in Day, 3 Days and Week takes that event. A drop
  asks "Move <event>?". More in the quick sheet keeps the mail the sheet was opened from.

### Fixed

- An invitation a notification pointed at that was answered elsewhere before the list read it no
  longer makes a later visit of the list jump.

## [0.29.2] - 2026-12-23

### Changed

- The all-day area of Day, 3 Days and Week is quiet: each event is a pale tint of its calendar
  with a coloured edge and dark words, like the timed events under it, and a thin line separates
  the area from the hours. Another day opens with its first event about an hour from the top, or
  at 7:00 when it has none, and never with an hour's label cut in half.
- Week breaks titles only at spaces; a word too long for the block is cut at its edge and nothing
  of it continues on the next line.
- The Today button's arrow points where today is: left or right in Day, 3 Days and Week, up or
  down in the List and Month. Month names a month on its first day ("1 Jan").
- A long press on an all-day event shakes it and says that all-day events are moved from their
  page.
- On your own meeting the organizer stands under "Organized by", apart from the guests. The answer
  bar no longer has a This event / Whole series switch; which events an answer covers is chosen in
  the reply confirmation. The offline capsule says "unsent" and keeps "Offline" beside Today.
- Everything amber that waits for you carries a thin amber outline, and the List's "No answer"
  an envelope. Initials in avatars are a dark tone of their colour (a light one in dark mode), so
  they read on every colour.
- The quick sheet's More stays at the end of the chips row. A contact's notes open mail
  addresses in a new mail and call numbers; "New Mail to …" and "47 mails" name mail, and a
  number in a mail offers Send a Message beside Call. A prefix stored in its own field ("Dr.") no
  longer files a contact under D, and a chosen group chip is always in view.

### Fixed

- The notice about an event not sent for four hours sounded again whenever the calendar changed;
  it now sounds once for the same events.

## [0.29.1] - 2026-12-23

### Changed

- The calendar's Day, 3 Days and Week views list a day's all-day events one under the other at the
  top, up to three and a half rows, and scroll when there are more, instead of folding them into
  "+2". An event over several days stays one bar across them, above each day's own events, and
  birthdays come last. The area takes its height when you turn to another day and never changes
  under you while you read.

## [0.29.0] - 2026-12-23

### Added

- Calendar and Contacts. With a MailVerdict server that offers them and a calendar server set up,
  Mail, Calendar and Contacts sit on a bar at the bottom of the screen. Without a calendar server,
  Mailboxes has a row that sets one up; a server that does not offer them leaves the app as it was.
  - The calendar opens on a List of the coming days with a week strip, and switches to Day, 3 Days,
    Week or Month. Tap + and type "Lunch tomorrow 12:30" to add an event, or open the full form for
    repeats, guests and reminders; a half-typed event survives leaving the app. Drag an event in
    the day and week views to move it, with Undo.
  - Invitations are answered from the event's page or from the invitations list, with a reminder
    and what they overlap; Not now puts one aside. A change or cancellation that came by mail and
    is not applied yet is said on the event's page, with the way to the list.
  - Contacts holds the whole address book on the phone, so it opens at once and searches every
    field, also offline. A person's page shows their newest mail and their next events; tapping a
    sender in a mail opens it.
  - Reminders come as notifications, also without reception, after the calendar asks once
    whether this phone should remind you; invitations can notify with Accept and Decline. Both are
    switched per phone in Calendar settings.
  - The calendar can be read offline, and an event without guests added offline is sent once the
    server can be reached.
- New Event and New Contact in the Shortcuts app, Siri and Spotlight.

### Changed

- A sender's initials skip a title before the name ("Dr. Petra Weber" is PW), and a sender whose name
  is only a number shows a person's outline instead of two digits.

### Fixed

- A notification keeps its real sender and subject when the server's list of what to withdraw also
  names a calendar reminder; such a list made the whole notification fall back to the generic text.

## [0.28.0] - 2026-12-22

### Changed

- Mail follows the theme without guessing: the reader asks the server for each mail with its own
  colours paired with dark counterparts, so in the dark theme a mail is drawn dark with its text kept
  readable, dark and brightly coloured parts (a navy header, a red button) stay as the sender
  made them, and nothing moves when it switches. A mail the server cannot draw in dark, or one
  from an older server, is shown in its original colours on white.
- The Options menu's switch reads Show Original Colours or Show in Dark and changes that one mail
  in place; choices made with the earlier Light Background and Dark Background switch are not
  carried over. A mail that can only be shown in its original colours says so there instead.
- In the dark theme the reader's page is the same near-black as the canvas under a mail, so a mail no
  longer shows as a lighter band on a black page.

### Added

- Settings → Appearance → Dark Theme Also Darkens Mail, on by default: off, every mail keeps its
  original colours in the dark theme, and any one of them can still be switched.

## [0.27.0] - 2026-12-15

### Added

- The provider notice before the first assistant chat shows again after the admin switches the
  assistant to another provider, and its OK is remembered per provider.
- A refused key with a line break or space in it, and too many key checks in a minute, say so in
  the key sheet.

### Fixed

- Tapping a waiting-chat row in the bell opens that chat and leaves the row for the server to
  withdraw once the chat stops waiting; it used to dismiss the row and open nothing.

## [0.26.0] - 2026-12-14

### Added

- Settings → Rules lists your rules as sentences, grouped by what they do: switch a rule on or off,
  move it up or down within its group, delete it, pause and resume all of them, restore an earlier
  version from the history, and switch spam detection and orders per account. A new rule is
  described to the assistant from there.
- Adding an account offers Gmail and iCloud: type the address and an app password and the servers
  and sign-in names follow, with the provider's notes and a link to how its app passwords work.
- A notification for a chat that waits for your answer: tapping it opens the chat on the waiting
  card, and no banner shows while that chat is on screen.
- Settings → Assistant takes your own Anthropic key (add, replace, remove; only its last four
  characters show). While it is stored your chats are billed to it and the monthly limit does not
  apply; a key the server can no longer read is explained where the assistant is unavailable.
- Settings → Assistant shows what this month cost in euros, an estimate from the tokens, or says
  the cost is unknown when a model has no price.

### Changed

- Settings → Assistant follows what the server's assistant runs on: where it uses no personal key,
  Add and Replace are gone, a stored key can still be removed, the monthly allowance shows, and
  the server's refusal of a key says why.
- The From menu lists an account's addresses only; every account already sends as its own sign-in
  address, so the entry that added it on the first send is gone.

### Fixed

- The app icon's badge and the bell in Mailboxes show one number, the server's current one for this
  phone. The icon no longer keeps a number from an earlier notification: it is set again when an
  alert or a sync notification is raised, dismissed or acknowledged anywhere, when a notification
  arrives with the app open, and when the server no longer knows this phone's registration (which
  is then renewed). With notifications turned off in the app, the icon shows none.

## [0.25.0] - 2026-12-12

### Changed

- With no mail account, Mailboxes asks for the email address on its own and continues in the setup
  chat, in place of an empty overview.
- A secret the assistant asks for is entered on a sheet of its own, opened from the card in the
  chat: Paste fills it in one tap, the eye shows what was typed or pasted, and a value entered
  there survives a refusal and cannot be swiped away. Keys has the same field.

### Fixed

- The keyboard no longer cuts off or blanks the messages of an assistant chat.

## [0.24.0] - 2026-12-11

### Added

- "New Assistant Chat" as a Shortcut and a Control Center control: it opens a new chat with the
  keyboard up.
- Adding an account asks for the address alone and continues in a setup chat; calendars and
  contacts start from a sentence. Only secrets get a key field.
- The assistant's own notes show apart from yours in Settings; a key a server refused at sign-in
  reads as refused.
- A failed step says why; receipt lines from one call fold into one; a link shows its address.
- A reopened draft keeps its inline images: each one is fetched again and goes out with the draft.
- Select All in a list grouped by conversation can leave a whole conversation out: unticking its
  row excludes every message of it, not only the one the row shows.
- The From menu of a message offers the account's own address when the account has identities,
  marked as adding it to your addresses; the first send from it adds it as an identity, saving a
  draft does not.

### Changed

- Saving the notes in Settings sends only the part you edited, so an edit made on another device
  to the other part is not overwritten.
- The calendar and contacts field says not to type the password there; the settings footer no
  longer says remembering a note always waits.
- The composer empties as soon as a message is sent; a message the server refuses goes back into
  the field.
- Removing an order's last mail reads the server's new answer, a body naming the order or `null`
  when it is gone; the earlier answers, a bare order and an empty one, still work.

## [0.23.0] - 2026-12-11

### Added

- The Assistant, at the top of Mailboxes: a chat list, and a chat with cards for confirmations,
  send previews, rule proposals, secret requests, connection tests and receipts with Undo, activity
  lines, summaries and notices. Event and contact chips open their sheet.
- Setting up an account through the assistant: Add Account opens a chat when the server can answer,
  and an account in error offers Fix with the Assistant. When the assistant cannot set accounts up,
  the form opens with the server's reason.
- Ask About This Mail, Summarise, Draft a Reply and Add to Calendar in the reader's Options, and
  Add Rule, open a chat with the mail.
- Files can be attached to a chat message from the photo library or Files; a message's files open in
  Quick Look.
- Show Technical Details adds a button to answers, activity lines, receipts and cards with the model,
  tokens and every call.
- Settings > Assistant: the allowance, Ask Before Changes, Show Technical Details, the kinds of
  change that always wait, and the notes the assistant keeps, editable.
- A send receipt's Undo disappears when its window closes.

### Changed

- The rule-assistant sheet is gone; a chat replaces it.
- An invitation reply, a send preview and the chat's sender picker cope with an account that has
  no sender identity.

### Fixed

- A conversation fetched ahead of a tap is cached before the reader asks for it, so opening it no
  longer races the copy.

## [0.22.0] - 2026-12-04

### Added

- Answering an invitation opens a sheet with the recipient, sender, subject and exact text first;
  Don't Send records the answer without mail.
- Event details show links, a join button, the repeat sentence and the organizer.
- The recipient field of the composer suggests recent contacts, and a recipient chip's menu gains
  Cut, Edit and Move to To, Cc or Bcc.
- The account form lets you change an existing account's IMAP user; it is sent only when edited,
  and a PostIMAP older than 1.12.0 refuses it.

## [0.21.0] - 2026-11-27

### Changed

- A message with a verdict offers Not Spam or Spam in place of the Junk toggle, drawn as a halo and
  horned faces; spam review's bulk actions read All Good and All Spam.

## [0.20.0] - 2026-11-26

### Added

- Settings lists the access keys of the signed-in user and signs one out.

## [0.19.3] - 2026-11-24

### Fixed

- A mail list that is fully loaded no longer cuts back when a row comes back below its end.

## [0.19.2] - 2026-11-22

### Fixed

- Replying to a mail you sent yourself goes to its recipients, not back to you.

## [0.19.1] - 2026-11-20

### Changed

- Releases build with Xcode 27.

## [0.19.0] - 2026-11-16

### Added

- Mailboxes show the folder and unified-view totals when the server's `show_folder_totals` is on.

## [0.18.0] - 2026-11-14

### Added

- Signing out removes this phone's push registration on the server and ends its sign-in there
  (both best effort, a few seconds at most, so an offline phone still signs out), then deletes the
  push content key and the registration record on the phone, so a late alert stays unreadable.

## [0.17.0] - 2026-11-14

### Added

- Every request carries the phone's name in `X-Device-Name`, for the server's list of signed-in
  devices.
- Signing out revokes the refresh token at the identity provider, not only on the phone.
- A server that revokes the device (`401` with `device_revoked`) signs the app out at once, and the
  sign-in screen says "This device was signed out".
- Releases reach TestFlight external testers: the build is attached to the external group, given
  its "What to Test" text and submitted to Beta App Review.

### Changed

- The device list reads `native` as a phone beside the older `apns`, and a transport value the
  app does not know no longer fails the whole list.
- A `401` with `device_unrecognised` signs the app out like `device_revoked` does.
- Zitadel is the only way to sign in. Pasted tokens, basic auth and the "no credential" mode are
  gone, and a phone that still holds one of them from an earlier version asks for a sign-in
  instead of using it. An existing Zitadel sign-in is kept.
- The README's connecting section says the server accepts only an OpenID Connect bearer token,
  instead of listing basic auth and no credential as modes.

## [0.16.0] - 2026-11-14

### Added

- Signing in with Zitadel, with a session that renews itself, and settings the signed-in role may
  open: admin-only categories are hidden from a user.
- Folders carry `pipeline_enabled` from the server.

### Changed

- Push registration goes to the shared push relay at `push.frederikberg.net` and names the app in
  the request. The server's `push.apns_relay_urls` must list that URL.

### Removed

- The push relay and its Helm chart, which now live in their own repository.

## [0.15.4] - 2026-11-05

### Fixed

- The reader keeps its scroll position when returning from another app. iOS switches the colour
  scheme in the background to snapshot the app, which rebuilt the page from the top.

## [0.15.3] - 2026-11-05

### Fixed

- The reader keeps its scroll position and expanded messages when iOS discards the page while
  another app is in front, such as after opening a link in Safari.

## [0.15.2] - 2026-11-04

### Added

- Settings labels for `read_below_confidence` and `query_instructions`, added in MailVerdict
  7.4.0.

## [0.15.1] - 2026-11-04

### Added

- Settings labels for the orders image-reading model (`read_*`), added in MailVerdict 7.3.0.

## [0.15.0] - 2026-11-04

### Added

- Controls for Control Center, the Lock Screen and the Action button: New Message and Open
  Tickets.

## [0.14.0] - 2026-10-31

### Added

- Shortcuts: New Message, Open Tickets, Tickets, Open Orders, Orders & Tickets, Open Unified View
  and Search Mail, for the Shortcuts app, the home screen, Siri and Spotlight.
- A Today button on the ticket timeline.

### Fixed

- Coming back from a ticket keeps your place on the timeline instead of jumping to today. Orders,
  Search and Spam Review keep theirs too: returning no longer cuts the list back to its first page.

## [0.13.0] - 2026-10-31

### Added

- Orders & Tickets as a wallet: a kind and Open/Favorites view, the ticket timeline around today,
  key facts, fullscreen codes at full brightness, files added by hand, and tickets saved for use
  without reception.
- A share extension: files, images, text and links shared from any app can be added to Orders, or
  saved as a draft with the files attached in a chosen account. The Keychain credential store
  moved into the package so the extension reads the same item, and the app publishes the backend
  address next to it.

### Fixed

- The push relay rejects a ticket whose last base64 character has unused bits set. Before, one
  ticket opened under several strings, each with its own ticket id and rate-limit bucket.

## [0.12.0] - 2026-10-23

### Added

- Recently read mail stays readable without a connection: every conversation the reader opens and
  the newest page of each visited list are kept per server, bounded, and used only when the server
  cannot be reached. The folder roles, inline images and sender photos are kept too.
- Reads that fail on a dropped connection, an unresolvable host or a 502/504 are asked again;
  writes are never repeated. A short Wi-Fi/cellular handover no longer flashes "Offline", and a
  returning network cuts a waiting reconnect of the live stream short.

### Changed

- A list drawn from a saved page is replaced by the first fresh read instead of merged with it, so
  stale rows no longer stay below it; a saved conversation the server no longer has is dropped.
- Saved copies are read again when the network returns.
- The offline cache files are written with complete file protection unless open, and the Mailboxes
  overview is kept per server and removed at sign-out.

### Fixed

- A failed reload of the list on screen keeps its rows instead of the older saved page.

## [0.11.0] - 2026-10-13

### Changed

- A mail action is read back once instead of twice in the list: the event announcing a change the
  app just made is recognised and skipped, since the read after the server's answer already has it.
- The Mailboxes screen no longer reloads everything on every mail event. Events during a sync
  cost one reload running and at most one queued, and a mail event reads only the folder counts
  of its account and the unified rows; alert events read the badge, outbox events the dead-outbox
  banner. A flag, answered or label change reads nothing.
- The folder and unified-view counts behind a list's title (and the confirmation of emptying a
  folder) follow mail events instead of staying as they were when the list opened.
- The server's `ping` heartbeat on the event stream is recognised as proof of life and never
  handed to a screen.

## [0.10.0] - 2026-10-13

### Added

- Add Rule keeps the instruction after an answer, editable, with Run Again: a new, independent
  request with whatever the instruction says now, after a proposal, an answer without one, an
  error, or a rule change that came in meanwhile.

## [0.9.0] - 2026-10-12

### Changed

- Searching by meaning shows the full-text matches straight away, muted, under a "Searching by
  meaning…" label, and swaps in the grouped result when it arrives. When the server cannot answer
  by meaning the full-text list stays with a note saying so. Changing only the time window asks
  just the meaning query again. Typing waits 300 ms before searching.

## [0.8.0] - 2026-10-12

### Changed

- Semantic search has no strictness or sort controls and shows no similarity: results come in two
  groups, the likely ones first and, after a "Less likely" divider, the rest, each newest first.
  Full-text search lost its sort control and ranks by field match, newest first within a rank. The
  in-folder "Search all mail" filter follows the same ranking. Needs MailVerdict 6.14.0 or later.
- Search has a time window in both modes: a clock button with Today, Since yesterday, Last 7 days
  and Last 30 days, a full-screen slider over the last 52 weeks, and a custom range entered as
  YYYY-MM-DD. It replaces the two date pickers.
- Settings no longer lists a default strictness for semantic search.

## [0.7.0] - 2026-10-11

### Changed

- Add Rule shows a proposed rule change as a diff: removed lines red, added lines green, the
  changed characters inside a line marked, and long unchanged stretches folded away. Needs
  MailVerdict 6.13.0 or later; older servers keep the full before and after text.
- An opened message shows its envelope sender only when it differs from the From address.

## [0.6.0] - 2026-10-11

### Added

- Spam Review shows each sender's address under the name, and the envelope sender (Return-Path)
  when it differs from the From address. An opened message shows its envelope sender under the
  spam verdict. Needs MailVerdict 6.12.0 or later.

## [0.5.1] - 2026-10-05

### Fixed

- Swiping a conversation row to Archive, Delete or Junk -- or choosing one of them from its
  long-press menu -- in a list grouped by conversation acts on every message of that conversation
  in the folder, not only the newest one. Undo puts all of them back.

## [0.5.0] - 2026-10-05

### Changed

- Add Rule… shows proposals that touch several rules at once -- rules added, changed, moved or
  removed, each with its text before and after -- and Accept saves them together. Needs MailVerdict
  6.9.0 or later.

## [0.4.0] - 2026-10-03

### Added

- Orders & tickets: a Favorites option beside All and Open, a filter field that narrows the list
  by merchant, subject, status or summary, and sealing an order so it takes no further mail. An
  order can be closed or reopened by hand. A row's long-press menu offers the same actions as the
  order's Options menu; swiping a row from the left closes or reopens it and from the right
  favorites or unfavorites it. Favorite and sealed orders carry a mark in the list and the detail.
- Add Rule… in a mail's Options menu: one sentence about the open mail becomes a proposed rule
  change, shown as the rule text before and after, what the rule does, and how many of the latest
  mails it would have caught, with Accept and Decline. Not offered for mail in the glacier.

## [0.3.0] - 2026-09-30

### Added

- Orders & tickets: a new screen bundles all mail about one purchase, ticket or booking into one
  entry with its title, summary, numbers and documents, and the mails it was built from in time
  order. A mail can be removed from an order, a summary rewritten, and an order deleted. Switched
  on per account from the account editor.
- The Settings screen's AI provider key section now also offers a Custom (OpenAI-compatible)
  server, alongside Anthropic and OpenAI, matching the server's own selectable provider.

### Changed

- Tapping a link in a message now offers a choice — open it inside the app, or hand it to
  whatever browser is set as the system default — instead of always opening it in the app's own
  browser view.

## [0.2.3] - 2026-09-18

### Fixed

- The app holds one connection to the server again, however long it is used. It was starting a
  fresh live stream, and a fresh copy of the queue that delivers mail actions, every time the
  screen behind everything was rebuilt — and the old ones carried on running, so a busy session
  ended up with hundreds of connections open at once. The app's own requests then queued behind
  them and timed out: a mail list stuck on grey placeholders, a subtitle reading "Connecting…",
  and an action that counted thousands of attempts and could never finish. A stream nobody is
  reading any more now closes itself rather than reconnecting forever.

## [0.2.2] - 2026-09-18

### Fixed

- The live-update stream no longer opens a burst of connections when the network is unreliable. A
  connection that is accepted and dropped straight away is treated as the failure it is rather than
  as a healthy one, retries are spaced out and jittered, every attempt goes through one gate that
  keeps them apart, and asking for a stream that is already open leaves it alone.

## [0.2.0] - 2026-09-16

### Added

- Mail actions survive a bad connection. Marking read, starring, moving, archiving, deleting and
  junking show at once and are delivered in the background: retried when the server or the network
  has a hiccup, held while offline and sent when the connection returns, and kept across a relaunch.
  A row still waiting shows a spinner, and the list's subtitle counts what is waiting; a change the
  server refuses, or one still failing after several attempts, puts the message back, marks its row,
  and offers Retry. Actions keep going for a while after the app goes to the background.
- An action still unsent after an hour is no longer sent on its own: the list shows it, with Send
  Now, Retry and Discard, since the mailbox may have changed in the meantime.
- Undo on an action that has not reached the server yet simply cancels it; one whose answer was lost,
  or that is still on its way, is reversed. Bulk actions offer Undo straight away.
- Every action carries an idempotency key, so a retry after a lost response is never applied twice.
  An answer that never came back is also checked against the message before the action goes again,
  which keeps a server without idempotency keys safe too.
- An expired sign-in holds outstanding actions until the app is signed in again, instead of losing
  them.
- An action sent late, or an Undo, only moves a message still where it was seen: one filed somewhere
  else in the meantime, on this device or another, stays there. Undo says so when there is nothing
  left to undo. A late bulk action on conversations no longer sweeps in replies that arrived after.

### Fixed

- Archiving, deleting or moving a message from the reader takes it out of the list at once: closing
  onto the list after acting on its last message no longer shows the message for another second.
  Marking read or unread and starring from the reader update the list row the same way.
- Moving a message from the reader slides on to the next message, the same as Archive.
- A list refreshing while an action was on its way no longer shows the message back for a moment.

## [0.2.1] - 2026-09-16

### Added

- Mail actions survive a bad connection. Marking read, starring, moving, archiving, deleting and
  junking show at once and are delivered in the background: retried when the server or the network
  has a hiccup, held while offline and sent when the connection returns, and kept across a relaunch.
  A row still waiting shows a spinner, and the list's subtitle counts what is waiting; a change the
  server refuses, or one still failing after several attempts, puts the message back, marks its row,
  and offers Retry. Actions keep going for a while after the app goes to the background.
- An action still unsent after an hour is no longer sent on its own: the list shows it, with Send
  Now, Retry and Discard, since the mailbox may have changed in the meantime.
- Undo on an action that has not reached the server yet simply cancels it; one whose answer was lost,
  or that is still on its way, is reversed. Bulk actions offer Undo straight away.
- Every action carries an idempotency key, so a retry after a lost response is never applied twice.
  An answer that never came back is also checked against the message before the action goes again,
  which keeps a server without idempotency keys safe too.
- An expired sign-in holds outstanding actions until the app is signed in again, instead of losing
  them.
- An action sent late, or an Undo, only moves a message still where it was seen: one filed somewhere
  else in the meantime, on this device or another, stays there — Undo and Discard included, even
  when no answer ever said where the action put it. Undo says so when there is nothing left to undo.
- A late bulk action on conversations takes along only replies the list had already read, never
  leaving an older message of the conversation behind. Needs a server that sends `as_of` with list
  pages; without it, conversations are acted on in full.
- Emptying or deleting a folder waits until every action on its account has reached the server, so a
  message on its way into or out of the folder is never destroyed with it.

### Fixed

- Archiving, deleting or moving a message from the reader takes it out of the list at once: closing
  onto the list after acting on its last message no longer shows the message for another second.
  Marking read or unread and starring from the reader update the list row the same way.
- Moving a message from the reader slides on to the next message, the same as Archive.
- A list refreshing while an action was on its way no longer shows the message back for a moment.

## [0.1.4] - 2026-09-15

### Added

- Any message in a thread can be made the open one: an expanded older message gets an "Open this
  message" control that makes it the one Reply, Reply All and Forward answer.

### Fixed

- Collapsing an account or the Unified section in Mailboxes actually collapses it now — tapping
  the chevron previously did nothing, since the collapse state lived outside SwiftUI's own
  Observation tracking.

## [0.1.3] - 2026-09-13

### Changed

- Opening a message is faster: conversations are fetched as soon as a finger lands on a row and for
  the rows on screen, a recently read one opens from memory and is refreshed behind it, and the
  reader's web view is warmed up at launch.
- Lists open with their account badges, contact photos and title already in place when they have
  been opened before, and load that data in parallel rather than one request after another.
- Select mode's bottom bar matches the reader: Archive and Delete, with Mark, Star, Move and Junk
  under Options.

### Fixed

- Unified views: the account badge on each avatar, and contact photos, now appear on every row —
  rows drawn before that data arrived kept showing without it.
- The list's quick filter no longer shows "Could not filter: Cancelled." while typing, and its
  results show the matched words bold instead of wrapped in `**`.
- "Connecting…" no longer lingers after returning to the app: the live connection closes in the
  background and reconnects immediately on return, and a reconnect that finishes within a few
  seconds is not shown at all. A quiet but healthy connection is no longer torn down every minute.

## [0.1.2] - 2026-09-12

### Fixed

- Mailboxes: tapping a folder or Unified View row anywhere opens it — a tap on its name or icon
  did nothing, and only the empty space beside them worked.

## [0.1.1] - 2026-09-12

### Fixed

- The message list: folders with no saved order now follow the web's order — Inbox, Drafts, Sent,
  Archive, Junk, Trash, then everything else alphabetically.
- Mailboxes folder and Unified View rows, and the folder checklists in Search, Notifications and
  the Move picker, look like native rows instead of tinted buttons.
- Select mode: the title reads "N Selected" instead of truncating, and the swipe Options sheet
  opens large enough to show every action without scrolling.
- Reader: a plain message with no colours of its own opens dark in dark mode instead of as a white
  block; a message that sets its own colours stays light, and the Dark/Light toggle is unchanged.
- Reader: folded quotes show a native "•••" disclosure instead of an underlined link; the
  composer's quote card matches.
- Reader: a tapped or detected phone number can be handed off to Phone or Messages.
- Reader: a brief loading placeholder replaces what could otherwise be a black flash while a
  message opens, and the body now follows the system text size like the rest of the reader.
- Settings: fields save when you leave them or the screen, and number fields get a keyboard Done
  key.
- Unified Views: folders are grouped under their accounts, with proper folder names.
- Accounts: account detail stays correct if the account is removed elsewhere, and names the sync
  method in words.
- Composer: the cursor starts in To for a new message, and in the body for a reply or forward.
- Keychain items are scoped to least privilege; an existing install migrates automatically on
  first launch.
- The Connect screen warns before sending a credential over plain http.

## [0.1.0] - 2026-09-12

### Added

- Project scaffold: `MailVerdictKit` local Swift package, `MailVerdict` app target, CI workflows,
  signing lanes, and the debug bridge.
- The message list: swipe right to archive; swipe left to delete, or a short swipe for Options
  and Delete (in Trash, Delete Forever asks first); long-press for the Options menu with a
  preview — built, not yet confirmed by hand on a device.
- Select mode: Select, Select All over the whole folder, a two-finger swipe to tick rows, and
  bulk Mark, Move, Junk, Archive and Trash with Undo.
- An unread filter, an in-folder quick filter with "Search all mail for …", and a Group by
  Conversation toggle.
- Mark All as Read and Empty Folder… in the list's ••• menu.
- New mail arriving while you read further down never moves the list; a "N New Messages" button
  takes you to it.
- Going back from a message returns you to your place in the list, and the app reopens where you
  left each list — built and unit-tested, not yet confirmed by hand on a device.
- Move to… lists your recently used folders first.
- Reader: swipe between messages like Photos, pinch to zoom, and a bottom bar of Archive, Delete
  and Options.
- Reader: every message renders sanitized in its own isolated view with no message script; remote
  images stay blocked unless the sender is allowed.
- Reader: Find in Message, attachments in Quick Look with Share, and calendar invitations with
  Accept, Tentative and Decline.
- Composer: new message, reply, reply all, forward and drafts in one native sheet, with rich text
  (bold, italic, underline, strikethrough, lists, checklists, quotes, code blocks, links) and no
  markdown.
- Composer: recipients with contact autocomplete, Cc/Bcc, and a From picker that follows each
  account's identities.
- Composer: attachments from Photos and Files, pasted images inline with a size menu, forwarded
  attachments carried along.
- Composer: the quoted original as a collapsible, removable card; drafts reopen with their quote.
- Undo send: a countdown capsule whose Undo reopens the message with everything restored.
- Crash recovery: an unsent message, attachments included, is offered back after the app is
  closed or killed.
- New-mail notifications on iPhone through the push relay, encrypted from your server to the phone. The banner's
  sender and subject are decrypted on the phone; the relay and Apple see ciphertext only.
- Mark as Read on the notification. Tapping a notification opens the message.
- New Mail Notifications settings: permission, device name, New Mail/System channels, folder
  scope per account, other devices with Remove, and Send Test Notification.
- Notifications read or dismissed elsewhere disappear from the phone, and the app icon badge
  follows the server's count.
- Mailboxes: unified and per-account folder sections, account health and sync status, folder
  actions (Mark All Read, Empty Folder, New/Delete Folder), and a banner when an account's outbox
  can't send.
- Search: text and semantic search across accounts and folders, with filters for fields,
  strictness, sort, account, folder and received-date range.
- Spam Review: a queue of messages pending a spam/not-spam decision, swipe or thumbs up/down to
  decide, and Accept All/Reject All.
- Notifications screen: a Mail tab and a System tab for alerts and cross-account notifications,
  with Dismiss All and swipe to dismiss or acknowledge.
- Settings: an appearance picker (System/Light/Dark), account order, every backend setting
  category editable on the phone, AI provider keys (Anthropic, OpenAI), and Unified Views
  management.
- Accounts: a list and detail screen with sync status, add/edit accounts, Folder Order &
  Visibility, Image Exceptions, and Sending Identities with a default picker.
