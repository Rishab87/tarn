# Ask about your screen

Hold **⌥⌘** in any app. The screen freezes under a soft glow and a ripple spreads from the
pointer. Circle or drag around something; a floating box opens beside it with a thumbnail. Type
a question, or press Return on an empty box for "What is this?". The answer streams in from
Tarn's own vision model on this Mac.

- **⌥⌘ again**: new capture, fresh conversation.
- **⇧⌥⌘**: add another capture to the open conversation (it goes with the next question).
- **Esc**: cancels the overlay, or closes the floating box.
- **Let go of ⌥⌘** whenever you like: the overlay stays until you circle or click. Esc, any other
  key while nothing is drawn, or ⌥⌘ again closes it. Left untouched for 10 seconds, it closes by
  itself.
- **Continue in chat**: moves the exchange, images included, into a normal Tarn chat.
- If nothing is circled within **30 seconds**, the overlay closes by itself. It waits up to 45
  seconds if a loop is still being drawn.

## Acting on it

The box opens beside what was circled, clear of its outline (docs/OUTSIDE.md, "Where the box opens"), with the field (Return on an empty field still asks "What is
this?") and three one-click options, with the rest behind a small "…" menu. After a circle
they are always the same three in the same places, Reply first (docs/OUTSIDE.md, "The options");
at a click they depend on what the text box holds. What Tarn writes is typed into your app when
Accessibility is allowed: see [OUTSIDE.md](OUTSIDE.md), which also covers hold to talk and the
drop shelf.

| Box | Beside the field | Behind "…" |
|---|---|---|
| After a circle | Reply, Summarize, Copy text | Explain, Translate, Copy CSV |
| Write here (a click) | Fix, Shorter, Continue | More formal, Friendlier, Translate, Draft a reply |
| Quick bar, with copied text | Fix, Reply, Summarize | Shorter, Translate |
| *Tarn: Ask…* on selected text (Services menu) | Fix, Shorter, More formal | Friendlier, Longer, Translate |
| After Tarn wrote something | Shorter, More formal, Copy again (Undo when it was typed) | Longer, Friendlier |

- **Copy text** reads the circled picture with Apple's text recognition and puts the words on the
  clipboard. No AI, so it is instant. The box shows how many words and the first lines.
- **Explain / Summarize** answer in the box, like a question.
- **Reply, Table, Translate** and everything in write here write text for another app. When
  the answer is complete it goes to the clipboard and the keyboard goes back to the app you were
  in (`TextDelivery`): the box says "Copied. Press ⌘V where you want it.", or, with Accessibility,
  it is typed there ("Typed in Mail").
- **Typing instead of picking** ("ask something else"). `ActIntent.read` sorts what was typed by
  plain rules, with no AI, so it costs no time and does the same thing every time:

  | Typed | Route | What happens |
  |---|---|---|
  | "what does this mean?", "is this a scam", "explain the second paragraph" | `question` | Answered in the box |
  | "write a polite no", "reply that I'm late", and on a message a tone or what to say: "friendly", "more excited", "yes, but ask for Friday" | `write` | Written, then typed into the app |
  | "translate to Hindi", "in Hindi", "make it shorter", "turn this into a table"; a tone alone on something that is not a message | `produce` | Shown and copied, never typed over anything |
  | "copy", "copy this" | `copyAll` | The Copy text button (no AI) |
  | "copy as csv", "copy the table", "csv" | `copyTable` | The Copy CSV button |
  | "copy the phone number" | `copyPart` | The model finds that part; it is copied |

  The first word decides when it is a verb (`composeVerbs` write, `changeVerbs` produce), question
  mark or not. With no verb, a question word anywhere, a "?" or a word like "summary" makes it a
  question; then a tone (`tones`), a kind of writing (`writingNouns`), a language or a word that
  begins a direction ("more", "keep", "something") makes it a bare direction, at most seven words.
  "a", "in", "like" and a plain "yes"/"no"/"sorry" count only when a message was circled, because
  they begin remarks as often ("a bug in the code"). Unsure means question: answering in the box
  touches neither the clipboard nor anyone's app.

  `ActIntent.instruction` then words the request for the model. A bare direction on a message
  becomes "Write a reply to this message, as the person who received it. Make the reply: …" (or
  "…, saying: …" for what to say). Given the same words as a quoted note to follow, the 9B typed
  the note itself back ("Yes, but ask if 12 works instead."); with the plain wording it wrote
  "Yes Priya, but could we try 12 instead?". Measured on the mail fixture (9B, M5 MacBook Air):
  a tone reply typed in 3.1 to 3.9 s, "copy the email address" 2.0 s, "in Hindi" 7.9 s,
  "copy" 0.16 s, "copy as csv" on the 5 × 5 sheet instant.
- **The shade and the outline** (`SelectionMark`). While the box is open on something circled,
  the rest of that display is 34% darker and the circled part keeps its outline, in a
  see-through window over the live screen that lets every click through (the paused screen
  itself has gone; it used 46% for the moment after a circle). The window is one level above
  the status bar, so the Dock and the menu bar dim too, and Tarn's box is one level above that
  (`AskPanel.front`), so it never dims. It goes the moment a result is ready, before Tarn types
  or copies it (`unmark`), and when the box closes. After a question it stays for the next one,
  until Esc, a click anywhere but on the box or the circled part, a switch to another app or
  another Space. A darkened screen must never be left behind: once a second the mark asks
  whether the box is still up (`stillWanted`) and takes itself down if not. Captures leave its
  window out. Scripted runs keep it behind the person's windows and draw no shade;
  `-TarnScreenAskShadeShot YES` draws it off screen over the fixture instead (`shots/shade.png`).
- **A table is two filled columns** (`Sense.isGrid`). Apple's document recognition returned an
  email as six rows by two with the second column empty, so the email was offered Copy CSV first
  and Reply sat behind "more" (found 4 December 2026 on the mail fixture). A table now needs two
  columns that each hold text in two or more rows.
- **Write here**: click without dragging (the pointer moves less than 4 points) where you are
  writing. Tarn reads the window under the click (CGWindowList, cropped from the frozen frame; a
  900×640 region around the click if no window is found), draws a teal ring where you clicked, and
  gives the model the picture plus the text near the click and the rest of the window.
- **Tarn: Ask…** (right-click on selected text → Services): the same box as the quick bar, at
  the pointer, on the selected text instead of the clipboard (`openOnSelection`). What Tarn
  writes goes over the selection (`Placement.overSelection`); a question is answered in the box.
  The app is never asked to wait: the service hands nothing back.
- **The quick bar and the clipboard.** What was copied last often has nothing to do with the
  next question, so "Copied text" starts unticked and the box is a plain question box. It
  ticks itself when what is typed can only be about text ("fix this", "shorter", "in Hindi":
  unticked, the 9B answered "fix this" with "Hello! I'm Tarn…" and that was typed into the
  app); with nothing copied at all, such a request gets a line saying so. Once ticked, a
  one-click option works on that text, and what is typed uses it only when it is about it (`ActIntent.refersToText`): it points at it ("fix
  this", "what does it mean", "reply to the email"), or it is a manner or a bare verb with
  nothing of its own to work on ("shorter", "in Hindi", "translate", "rewrite more casually").
  A request that stands by itself ("what is the capital of France", "write an email to my
  landlord about the leak", "a polite email to my landlord") is asked without it. Until 0.4.1
  the copied text went along with every request and the field read "Tell Tarn what to do with
  the copied text…" (Rishab, 4 December 2026: "not only with copied text but we can ask
  something else too there"). Text selected on purpose (*Tarn: Ask…*) always goes along.
- **Quick bar**: a global shortcut (Settings → Screen, default ⌥Space; also ⌃Space, ⌥⌘Space,
  ⇧⌘Space) opens the same box with no picture, in the upper third of the screen the pointer is on.
  With text on the clipboard it offers it ("Copied text · N words", a checkbox, unticked when
  the box opens); ticked, the options appear and work on that text. The shortcut again closes it. Registered with Carbon `RegisterEventHotKey`,
  which needs no permission; only while the quick bar is on.
- **Type for me** (Settings → General → In other apps, on): Tarn puts what it writes into your app
  itself, then puts your clipboard back. macOS requires Accessibility for that, asked in
  onboarding and once from a card after updating; everything works without it. It replaced
  "Paste for me" (0.3.0). See [OUTSIDE.md](OUTSIDE.md).

It's on by default; the switch is Settings → General → Screen → "Ask about your screen", and the
menu bar icon can pause it until the next launch. There is also File → Ask About Your Screen… for
when Tarn is in front.

**Why on by default, and when macOS asks:** watching for ⌥⌘ needs no permission (see
Permissions), so being on costs nothing until it is used. The capture needs Screen Recording, the
minimum macOS allows for reading another app's pixels, and Tarn never shows that prompt by
itself: it appears only after the person does something, namely holding ⌥⌘ on the onboarding
practice screen (the last step before the first chat), turning the Settings switch on, or their
first ⌥⌘ anywhere.

**Existing installs:** 0.2.1 and earlier saved `"screenAsk": false` for everyone who never
touched the switch. On the first launch of the next version, `AppSettings.turnScreenAskOnOnce()`
turns it on once and records `screenAskDefaultApplied`; after that the saved switch is respected,
so someone who turns it off stays off.

**Asking for Screen Recording** (`Tarn/App/ScreenRecordingAsk.swift`): one line and one button,
the same everywhere (`ScreenRecordingRow`, state in `ScreenRecordingAccess`). macOS shows its own
dialog only the first time an app asks, so **Allow** asks macOS on the first press and opens
System Settings → Privacy & Security → Screen Recording after that; whether Tarn has asked is
saved (`screenRecordingAsked`). Holding ⌥⌘ without the permission also asks macOS, so the
practice step records that too. The row checks every two seconds and shows a tick once it is
granted, and says that macOS may ask to quit and reopen Tarn.

- New people: the row sits at the top of the onboarding practice step.
- People updating from 0.2.1 or earlier: on the launch that switches ⌥⌘ on, if Screen Recording is
  missing, one card over the main window ("New: ask about anything on your screen", Allow, Not
  now). `screenAskIntroShown` makes it a one-time card; it never appears during onboarding or with
  the feature off (`ScreenAskIntro.shows`).
- After Not now: holding ⌥⌘ without the permission opens the ask panel's permission card.

## Code

| Part | File |
|---|---|
| Chord state machine, keyboard poller, overlay failsafe, selection→crop geometry, conversation rules (pure, unit-tested) | `Tarn/Model/ScreenAsk.swift` |
| Global ⌥⌘ watcher (polling, no permission) | `Tarn/Services/ScreenAsk/ChordMonitor.swift` |
| Display capture (ScreenCaptureKit) and cropping | `Tarn/Services/ScreenAsk/ScreenCapture.swift` |
| Full-screen overlay (frozen frame, ripple, glow, loop) | `Tarn/Views/ScreenAsk/OverlayView.swift` |
| Floating panel and the permission card | `Tarn/Views/ScreenAsk/AskPanelView.swift` |
| Click versus drag, what closes the overlay, write-here geometry, the options per box, typed-request intent, quick bar shortcuts (pure, unit-tested) | `Tarn/Model/ScreenAct.swift` |
| Write here: the window under a click, the ring, text near the click | `Tarn/Services/ScreenAsk/WriteReader.swift` |
| The quick bar's global shortcut (Carbon) | `Tarn/Services/ScreenAsk/GlobalHotKey.swift` |
| The outline that stays round what was circled | `Tarn/Views/ScreenAsk/SelectionMark.swift` |
| *Tarn: Ask…* and the one-click rewrites in the Services menu | `Tarn/Services/TextServices.swift` |
| Orchestration, streaming, actions and delivery, quick bar, let-go watch, Continue in chat, failsafe timer, Debug hooks | `Tarn/App/ScreenAskController.swift` |
| Tests | `TarnTests/ScreenAskTests.swift` |

## Decisions

### Telling a held ⌥⌘ from an ordinary ⌥⌘ shortcut

`ChordDetector` fires only when **exactly** ⌥⌘ (or ⇧⌥⌘) has been held for **350 ms with no
key press and no mouse press** in between. Then it stays quiet until both ⌥ and ⌘ are released,
so it fires once per hold.

- ⌥⌘Esc, ⌥⌘D, ⌥⌘V and friends: the key arrives within the hold time and cancels the chord.
  It stays cancelled until ⌥ and ⌘ are both up, even if you keep holding them.
- ⌥⌘-click or ⌥⌘-drag (Finder, Dock): the mouse press cancels it.
- ⌃ added at any point cancels it (⌃⌥⌘ is a different shortcut family).
- Letting go of ⌥ or ⌘ before 350 ms does nothing.
- Adding ⇧ late restarts the timer, so the final combination decides between fresh and append.

The risk left: someone who holds ⌥⌘ for more than 350 ms while hunting for a key will open the
overlay; Esc closes it. The hold is one constant (`ChordDetector.hold`).

### Watching the keyboard without a permission

`ChordMonitor` polls instead of listening to keyboard events, and `ChordPoller` turns the
samples into `ChordDetector` input. Each sample reads:

- the modifier keys held right now (`NSEvent.modifierFlags`);
- how long ago the newest key press, mouse press and modifier change happened
  (`CGEventSource.secondsSinceLastEventType`).

macOS gives both to any app without a prompt, and neither says which key was pressed.

- **Timing the hold.** The 350 ms are counted from when the modifiers actually changed, not
  from when a poll noticed, so the hold feels the same as with live events.
- **Cancelling.** Any key or mouse press after ⌥⌘ formed cancels the chord, including one that
  lands between two polls. When the chord arms, a press since the previous poll also cancels
  it, so a fast ⌥⌘Esc can't slip through even if the modifier timer were wrong.
- **Rate.** 10 Hz while no modifier is down (with timer tolerance, so macOS can coalesce
  wake-ups). 60 Hz only while ⌥ or ⌘ is down. Each poll is a handful of cheap reads.
- **App Nap.** While the setting is on, Tarn opts out of App Nap
  (`beginActivity(.userInitiatedAllowingIdleSystemSleep)`), so the timer isn't throttled when
  Tarn sits in the background with no window. Idle system sleep is still allowed.

Measured on this Mac (macOS 27), from a process with no keyboard or accessibility permission:

- Modifier state is readable: ⌘ held was seen through both `NSEvent.modifierFlags` and
  `CGEventSource.flagsState`.
- Key-down and mouse-down times are readable (they reset on the owner's real typing and clicks).
- Not seen in the samples: ⌥ and ⌘ held together, and the modifier-change timer moving. The
  poller doesn't depend on that timer: if it's stale or stuck, the press is assumed to be the
  previous poll, which is about 0.1 s off. Unit tests cover both cases.

### Permissions

| Permission | Why | Asked when |
|---|---|---|
| **Screen Recording** | ScreenCaptureKit, to take the one frozen frame. The minimum macOS allows for another app's pixels. | Turning the setting on, or the first ⌥⌘ if it isn't granted yet |
| **Accessibility** (optional) | Typing what Tarn writes into another app, and reading the text field you are in. | The onboarding screen "Type and talk in any app", or the one-time card after updating |
| **Microphone** (optional) | Hold ⌃⌥ to talk. | The same screen and card, or the first time ⌃⌥ is held |

Nothing else: watching for ⌥⌘ and ⌃⌥ needs no permission (polling, see above); the quick bar's
shortcut is a Carbon hot key, which needs none; finding the window under a click reads only window
bounds from CGWindowList; noticing a file drag (the drop shelf) reads the drag clipboard. Without
Accessibility, Tarn never posts events.

macOS has no callback for privacy changes, so while Screen Recording is missing Tarn checks every
two seconds and updates the card by itself. The card (in Settings, and in the floating box if
you hold ⌥⌘ without the permission) explains it in plain words. Its "Allow…" button opens the
right System Settings pane.

Known macOS behaviour, not verified here:

- After Screen Recording is switched on, macOS may ask to quit and reopen Tarn; the card says so.
- Debug builds are ad-hoc signed, so each rebuild can look like a new app to privacy settings.
  Re-grant after rebuilding, or test with a signed Release build.
- Secure input (password fields) may hide modifier state from other apps. If it does, ⌥⌘ simply
  won't fire while a password field has focus.

### Displays and Retina

- Only the display **under the pointer** is captured and covered. To circle something on
  another display, move the pointer there and hold ⌥⌘ again.
- The capture is taken at the display's native pixels (`SCContentFilter.pointPixelScale`).
- The crop uses the image's real pixels-per-point (image width ÷ display width in points), not
  an assumed 2×, and snaps outward to whole pixels. This works for 1×, 2× and scaled modes.
- The selection is the loop's bounding box plus 10 pt of context, clipped to the display.
  Strokes under 12 pt are treated as stray clicks.
- The floating box goes to the right of the selection, then the left, then below, then above,
  and is always kept inside the display's visible area (tested with a display left of and above
  the main one).
- Tarn's own floating box is left out of the capture, so ⇧⌥⌘ doesn't photograph it.

### Vision add-on loads only when needed

Nothing loads at launch or when the listener starts. The engine is restarted with the vision
add-on when a capture **starts**, so it loads while you draw and type. It's skipped if a normal
chat is answering, because restarting the engine would cut that answer off. The answer path
calls the same `ensureEngine(needVision:)` as image chats, so the rule is shared.

### What the model gets

The crop (downscaled to 1024 px like any pasted image), a short system prompt that says it's
looking at part of the user's screen and must not invent menus or numbers it can't read, and
the conversation so far. Thinking is off and answers are capped at 700 tokens. Follow-ups
without a new capture still see the earlier images, because the prompt keeps pixels for the two
most recent image messages, the same as normal chats.

With the setting on (or the quick bar), Tarn keeps running after its window closes, so ⌥⌘ still
works; the menu bar icon (Settings → General, on by default) shows it is running and offers Open
Tarn and Quit. Continue in chat reopens the window.

**The icon's menu on macOS 27.** macOS 27 does not open an ordinary `NSMenu` from the status
item of an app with a Dock icon while another app is full screen: the icon highlights, AppKit
calls `menuWillOpen`, and nothing shows (also reported by other developers in November 2026;
their workaround, hiding the Dock icon, is not one Tarn can take). So on macOS 27 and later the
menu is Tarn's own panel (`MenuBarPanel` in `Tarn/App/MenuBar.swift`): a non-activating panel
that may join every Space and sit over full-screen windows, opened and closed through the status
item's expanded-interface session (`NSStatusItemExpandedInterfaceDelegate`, new in macOS 27).
It lists the same entries (`MenuBarMenu.entries`), closes on a click anywhere else or Escape,
and hangs centred under the icon. Checked by hand on 2 December 2026 over a full-screen app:
the panel opens, the old menu does not. macOS 26 keeps the ordinary menu.

### What the model is told, and why (4 December 2026)

Rishab's first morning with 0.4.1's test build turned up two failures of the core actions, both
on the 9B:

1. He circled a 476-word paragraph and chose Reply. Tarn typed "Got it — thanks for clarifying.
   I'll keep the reply concise, natural, and in your voice. Ready when you are."
2. He selected his own message about that (which quoted the line above) and chose Friendlier.
   Tarn returned only the quoted line; his own words were gone.

**A big circle reaches the model unreadable.** The crop is downscaled to 1,024 pixels on its
longer side (`Attachments.maxImageSide`). His 2,940 × 1,580 circle went as 1,024 × 551: letters
a few pixels tall. With nothing it could read, the model answered the instruction itself. Now
`ReadText.shrunkPastReading` marks a crop that is sent at under 0.7 of its size, and the words
Apple's recogniser read in it go along as an attachment named as the exact words
(`attachReadText`; the answer waits for that read). A readable picture still goes alone, as
measured on 1 December ("read the text first?"), unless it holds 120 words or more.

**Reply** no longer says "keep it short". There are three wordings (`TextAction.reply(post:message:)`):

- `replyToMessage`, for a message or email written to the person: who writes to whom ("someone
  else wrote this; the user is answering them… never handing their own words or requests back
  to them"), each thing asked gets an answer, the length follows the message, and a number, a
  date, a name or an amount that is not in the message is a [placeholder], never made up.
- `replyToPost`, for a public post: "written to everyone, not to the user", one or two sentences
  about its idea, nothing about the user, no greeting, no sign-off, no placeholders.
- `replyWording`, when Tarn can't tell: both, each under an "if it is…".

The split came from a third failure the same afternoon. With one wording that said "every
request gets an answer" and "put a [placeholder] for what only the user knows", a circled tweet
of advice (Nikita Bier's "think about one subject matter that you know more about than anyone
else… post one unexpected insight every day for 6 months") came back as "I'll pick plumbing—my
dad taught me early—and I'm posting one unexpected insight… [insert your name or handle]": the
post was answered as if it had asked the person to do something. `Sense.isPublicPost` tells a
post by its window's title (X, Reddit, Hacker News and the like, not their message pages) or by
what it carries (a handle with views or reposts; a subreddit with comments; "points by"). With
`replyToPost` the same tweet got, three times out of three, a remark such as "This is the right
move — focus on depth over trends. The only gap? You don't mention how to monetize after
building that authority."

What still goes wrong on the 9B: a reply to an email that asks for decisions picks one (which
dates, yes or no to a cost), and now and then states something that was never said ("our launch
has been rescheduled"). Numbers stopped being invented with the placeholder line (0 of 4 runs,
against 2 of 3 before it). It is a draft to read before sending.

**A rewrite gets the text first** (`TextAction.rewrite`). The request used to be the instruction
followed by the text as an attachment. Measured on his message, three tries each, old layout
against "the text in `<message>` tags, then the task, then: say everything the user says, a
quotation stays a quotation, don't reply to the message":

| | Old (instruction, then text) | New (text, then task) |
|---|---|---|
| His message, Friendlier and Shorter: the writer's own words kept | 0 of 12 | 12 of 12 |
| His message and an ordinary one, four actions each: everything kept | not run | 24 of 24 |
| The same 24: kept and changed as asked | not run | 21 of 24 |

The three misses are Shorter on his message (a run-on with a long quotation in it): nothing is
lost, but it comes back the same length. A longer warning in front of the old layout made it
worse (it then answered, or added a lead-in). Lower temperature and no presence penalty changed
nothing (18 of 24 either way with an earlier wording), so sampling is left as the model's.
Used by the selection box and the quick bar on copied text, Fix/Shorter/… at a click, and the
Services menu.

Through the app afterwards (9B, M5 MacBook Air, typing faked):

| | Result | Time |
|---|---|---|
| Reply to a 280-word email with four asks (a full-width circle) | An answer to each ask, placeholders where only he knows | 10.7 s |
| Reply to a long status update | A sensible answer to it, as him | 7.8 s |
| Reply to a short email, and to a chat message | One to three sentences | 4.1 s, 3.9 s |
| Summarize the long status update | Five bullet points | 9.5 s |
| Summarize the long email | One sentence with all four asks | 7.3 s |
| Explain a certificate warning | Three sentences | 6.4 s |
| Fix in a text box ("thx… teh ladder") | Corrected, typed over it | 1.4 s |

Not measured: other model sizes (2B, 4B, the larger ones) with the new wording.

### Replies on real screens (4 December 2026)

Rishab: "test urself not on basic msgs but to real whatsapp replies n everything mails n all".
The clean fixtures had hidden most of what goes wrong. `build/reply-eval/gen.py` (local, not in
the repo; it needs `uv` and Playwright) draws 24 screens the way the apps look, with both sides
of a conversation: WhatsApp one-to-one in Hinglish, a mother, a landlord, a group chat, a
client, an angry customer, Hindi in Devanagari; iMessage; an OTP text; Slack (a review request,
an announcement, an incident thread); Gmail (a recruiter, a bug report, a rescheduled thread
with quoted mail, a sales pitch, an investor, a newsletter); a LinkedIn message; X (a question
under his own post, a hot take); a Reddit comment; Discord. Each is circled two ways (just the
last messages, and the whole conversation) and run through the app's own Reply with
`-TarnScreenAskBatch` (which now follows the real circle: words read, big pictures marked, the
app and window title given per item), 54 runs a pass, typing faked. Every reply was read by hand.

What the first pass got wrong (19 of 54 unusable), and what was changed for each:

| Seen | Change |
|---|---|
| Hinglish answered in stiff English ("I don't know how many people are coming… those details aren't in my notes") | One wording per channel (`Sense.channel`, `TextAction.reply(channel:name:told:)`); the chat one says "same language and script (Hinglish stays Hinglish)" |
| The whole chat repeated back, or the other person's angry message sent to them as the reply | The chat goes along as words with sides marked (`ReadText.sided`: a line nearer the right edge is "You:"), and the user's first name is given |
| A bank's OTP text answered "I did not authorize this transaction and have blocked my card"; a newsletter "replied" to | `Sense.isAutomated`: no reply, a line in the box instead |
| "Yes, it works on Intel Macs and needs 8 GB" to a question about his own app; "4 log", "11 AM", "live tomorrow morning" from nowhere | After writing, `ReadText.correction`: a figure that is nowhere in the conversation, a remark to the user, or the typed note sent back as it was, gets one rewrite |
| "[insert your name or handle]", "[Can't see the migration status in the screenshot]" | Brackets only in email, as a blank to fill in ("[amount]"); nowhere else |
| A typed "haan bol de, 4 log, kabir ko nahi bola" answered as a question, or with the facts reversed | A note longer than seven words on a circled message is what to say (it was routed as a question); it is given as "an instruction to you, not the message", facts kept |

Wordings that were tried and were worse: explaining the "You:/Them:" marks at length (with only
one side circled the model asked the user where their message was: marks are now left out
unless both sides are there); "if you can't know, say you'll check" as the way out of every
unknown (every reply became "I'll check and tell you"); making the model list what it cannot
know before writing (it listed it, then guessed anyway); notes in brackets in chats and posts
(they came back as remarks about the screenshot).

Last pass, by hand, one run each: 4 of 54 unusable (19 before), about a dozen usable with one
detail to check, the rest good. Median 6.0 s, slowest 12.7 s (9B, M5 MacBook Air). Typed notes
after the routing fix: 16 of 18 kept every fact; 2 were too literal ("no busy this weekend next
week maybe").

What the 9B still does, and no wording stopped: asked something only the person knows that is
not a figure (was Kabir told, when does the fix go live, are you free Thursday), it picks an
answer about half the time; to a public question about the person's own app it has nothing to
say ("The details will follow"). Both are fixed by typing the fact, which now works.

### What closes the overlay

`OverlayExit` (pure). Until 0.4.1, letting go of ⌥ or ⌘ before the pointer had moved 6 points
closed the overlay at once. That passed every scripted check, because the script held the keys;
with real hands it meant holding two keys while circling with the other hand, and Rishab's first
real use of it (3 December 2026, 0.4.0) was "i have to hold while circling which is difficult".
Now the keys only open it:

- It opens even if ⌥⌘ came up while the screen was being captured, and stays when they come up.
- Esc always closes it. Any other key closes it while nothing is drawn; a key during a stroke is
  ignored.
- ⌥⌘ held again closes it, unless a circle is being drawn. (The chord can only fire again after
  both keys were up, so adding ⇧ late never counts as "again".)
- Nobody moved the pointer more than 6 points or pressed for 10 seconds after it opened: it closes
  by itself, because it was opened by accident. Once the pointer has moved, only the 30-second
  failsafe applies.

The overlay watches the pointer and the keys 60 times a second (the same polling as the chord, so
no permission).

Measured with `-TarnScreenAskLetGo` (17 checks): the watch ran 59–60
times a second with the overlay in front, and 29–32 with it ordered behind other windows (how
Debug hooks run now, so they never cover the screen). While the overlay is
up, Tarn holds an activity assertion so App Nap can't slow the watch (napped, it ran about twice a
second in a background Debug run).

### The overlay was drawing on the CPU

`sample` during the let-go tests showed the main thread spending nearly all its time in
CoreGraphics conic shading: the spinning edge glow and the ripple rings were angular gradients,
redrawn by the CPU every frame at Retina size. The let-go check ran 1–2 times a second for the
first 1.5 seconds, exactly when people let go, and circles would have started with lag. The edge
glow now renders on the GPU (`drawingGroup`), the ripple rings are solid colours without shadows
and are removed once faded. After: 60 checks a second from the first frame.

## Testing

You can't grant privacy permissions from a script, so everything after the capture has Debug
hooks that run the real code with a fixture image instead of ScreenCaptureKit:

```sh
xcodegen generate
xcodebuild -scheme Tarn -configuration Debug -derivedDataPath build/DerivedData build
xcodebuild -scheme Tarn -derivedDataPath build/DerivedData test

# Fixture questions through the real model; writes <profile>/screen-ask-results.jsonl.
scripts/dev/screen_ask.sh <profile> <models-dir> -TarnOffline YES -TarnScreenAskBatch batch.json
# The real overlay with an image as the frozen screen, a selection, an answer, Continue in chat.
scripts/dev/screen_ask.sh <profile> <models-dir> -TarnOffline YES \
  -TarnScreenAskOverlayFixture shot.png -TarnScreenAskSelect "x,y,w,h" -TarnScreenAskContinue YES
# Overlay states rendered offscreen to PNGs (no model, no permissions).
scripts/dev/screen_ask.sh <profile> <models-dir> -TarnScreenAskRender <dir> -TarnScreenAskFixture shot.png
# The chord timer and the no-Screen-Recording path.
scripts/dev/screen_ask.sh <profile> <models-dir> -TarnScreenAskTrigger fresh -TarnScreenAskFeedChord YES
```

Acting on the screen (see the comment above `debugAutomation` in ScreenAskController for all of
them). Each saves the clipboard and puts it back afterwards, unless you copied something meanwhile:

```sh
# Circle, then an option, then a follow-up chip.
scripts/dev/screen_ask.sh <profile> <models> -TarnScreenAskOverlayFixture desk.png \
  -TarnScreenAskSelect "112,184,816,180" -TarnScreenAskAction reply -TarnScreenAskFollowUp shorter
# Write here: a click without a drag through the real overlay, then an option.
scripts/dev/screen_ask.sh <profile> <models> -TarnScreenAskOverlayFixture desk.png \
  -TarnScreenAskClick "600,478" -TarnScreenAskWindow "90,70,860,780" -TarnScreenAskWrite fix
# Quick bar with text on the clipboard, then an option (or any words as a typed request).
scripts/dev/screen_ask.sh <profile> <models> -TarnQuickBar fix -TarnQuickBarClipboard "teh text"
# What closes the overlay, click versus drag: PASS/FAIL lines, no model needed.
scripts/dev/screen_ask.sh <profile> <models> -TarnScreenAskLetGo desk.png
# The three boxes over busy, plain and Pixel sky backgrounds, light and dark.
scripts/dev/screen_ask.sh <profile> <models> -TarnScreenAskLook YES -TarnScreenAskFixture desk.png
```

Hook windows sit behind your own windows, and Tarn's chat window stays hidden;
`screencapture -x -l <id>` still captures them (the log prints `WINDOW <name> <id>`, and
`-TarnScreenAskHold N` keeps the result up N seconds). `-TarnScreenAskFront YES` brings them
forward, for a recording.

**Unit tests and the real profile:** `xcodebuild test` launches Tarn.app as the test host, which
boots against `~/Library/Application Support/Tarn` unless told otherwise. Pass a scratch profile:
`TEST_RUNNER_TARN_DATA_DIR=<dir> TEST_RUNNER_TARN_MODELS_DIR=<dir> xcodebuild test …`.

**Unit tests and the Documents folder:** when the repo is under `~/Documents`, build the tests
somewhere else (`-derivedDataPath /tmp/…`). The test host is Tarn.app; from a build folder inside
Documents, macOS asks "Tarn would like to access files in your Documents folder" on every run
(each rebuild is a new ad-hoc signature) and the host waits inside dyld until someone answers:
unanswered, xcodebuild reports "The test runner hung before establishing connection" after five
minutes. `PortableRuleTests.swiftAndReferenceAgree` and `LocalOnlyTests.onlyKnownServers` read
files from the repo and raise the same dialog wherever the build is; skip them with
`-skip-testing:` unless their inputs changed.

A batch item is `{"id", "image", "question", "select": [x, y, w, h], "scale", "followUp", "action"}`.
`select` is in points (pixels ÷ `scale`, default 2). The script holds the heavy-model lock if
`LOCK=<dir>` is set, and only ever signals the processes it started.

### Onboarding practice, menu bar icon and Services (Debug hooks)

- `-TarnScreenRecording granted|missing` shows the permission row and card in that state whatever
  macOS says. `-TarnScreenIntro YES` shows the one-time card as someone updating would see it
  (use an onboarded profile; an old settings file with `"screenAsk": false` and no
  `screenAskDefaultApplied` shows it for real).
- `-TarnOnboardingStep 5` opens the practice screen (4 is "Type and talk in any app"); add `-TarnPracticeKeys option|held|fired`
  to show it as if ⌥, then ⌥⌘, were held, or after the hold counted (no real keyboard, and no
  capture is started).
- `-TarnMenuBarList YES` prints the menu bar menu to stdout; `-TarnMenuBarOpen 5` opens the real
  menu for 5 seconds (`-TarnMenuBarOpenAfter 8` waits first); `-TarnMenuBarLegacyToo YES` adds a
  second icon, "old", with the ordinary `NSMenu`, to compare the two over a full-screen app
  (Debug builds print `MENUBAR session-begin / panel shown / will-open / did-close` to stdout);
  `-TarnMenuBarCloseWindows YES -TarnMenuBarAction openTarn` closes every
  window, then chooses an item (`ask`, `tidy`, `pauseScreen`, `resumeScreen`, `turnOnScreen`,
  `openTarn`, `settings`, `quit`); `-TarnMenuBarIconPNG path` writes the icon;
  `-TarnMenuBarQuitAfter 8` quits. `-TarnForgetWindowActions YES` starts as if no window had
  ever existed, to test reopening through the Dock's reopen event.
- Services: refresh with `/System/Library/CoreServices/pbs -update`, start the Debug build on a
  throwaway profile first (otherwise macOS launches it with the real one), then call
  `NSPerformService("Tarn: Fix", pasteboard)` from a small script. Debug builds print
  `SERVICE <action> -> <result>` for each request. Afterwards unregister the build with
  `lsregister -u` and run `pbs -update` again.
  macOS lists the services of one copy per bundle id, and it prefers `/Applications/Tarn.app`:
  a service that only the Debug build declares (`Tarn: Ask…` before 0.4.1 is installed) is
  unknown until that copy is unregistered (`lsregister -u /Applications/Tarn.app`, then
  `lsregister -f <build>`, `pbs -flush`, `pbs -update`; `pbs -dump_cache` shows what it knows).
  Register the installed copy again afterwards.
- `Tarn: Ask…` (`TextServices.ask`) hands nothing back, so macOS does not wait for it: the
  provider reads the pasteboard at once. A test script must keep its pasteboard for a moment
  after `NSPerformService` returns (one that released it at once made Tarn read nothing).
  `-TarnServiceWait 25` keeps a quiet Debug build up for such a request and logs
  `SERVICE box opened: <n> words, options …`; `-TarnQuickBar "more formal" -TarnQuickBarSelection
  "text" -TarnSmartType fake -TarnSmartField "text" -TarnSmartSelected "text"` runs the box
  itself (measured: a rewrite over the selection in 1.2 s, a question answered in 1.1 s).

### Manual checklist (needs a person and real permissions)

Acting on the screen (not verifiable from a script: real keys, the real mouse, a real paste):

A. Hold ⌥⌘ for half a second and let go without moving: the overlay stays. Circle something: the
   box opens. Hold ⌥⌘, let go, press a letter: it closes. Hold ⌥⌘, let go, hold ⌥⌘ again: it
   closes. Hold ⌥⌘, let go and touch nothing: it closes after 10 seconds.
B. Circle an email in Mail, click Reply: "Copied. Press ⌘V where you want it." Click into Mail's
   reply field, press ⌘V: the reply is there. Check that ⌘V did **not** land in Tarn's box.
C. Click Shorter: the box doesn't take the keyboard; ⌘V in Mail pastes the shorter version.
D. Hold ⌥⌘ and click (don't drag) at the end of a half-written reply: the box opens at the click
   with Draft a reply, Fix, Continue. Fix, then ⌘V.
E. Copy a sentence in any app, press ⌥Space: the quick bar opens in the upper third of that
   screen with "Copied text · N words". Fix, then ⌘V. ⌥Space again closes it.
F. Settings → Screen → Quick bar shortcut: pick ⌃Space. If macOS uses it for input sources, Tarn
   says the shortcut is taken.
G. Turn on Paste for me: macOS asks for Accessibility. Allow it (Settings shows "Allowed" within
   two seconds). Reply again: it is pasted by itself, and your previous clipboard comes back.

First run:

0. New profile: launch Tarn and expect no Screen Recording prompt at launch. Finish setup; on
   the practice screen hold ⌥ then ⌘: each key lights, "Keep holding…", then the macOS prompt
   (first time only) or the frozen screen. The switch there turns the feature off.
1. Settings → General → Screen: turn on "Ask about your screen". Expect exactly one macOS
   prompt, for Screen Recording, and no other. Allow it, and quit and reopen Tarn if macOS asks.
2. In another app (Safari, Finder), hold ⌥⌘ about half a second without pressing anything.
   Expect: the frozen screen, a ripple from the pointer, the hint at the top.
3. Press ⌥⌘Esc quickly (Force Quit window opens, no overlay). ⌥⌘-click a Dock icon (no overlay).
   Type ⌥⌘ followed by a letter in a text field (no overlay).
4. Circle a button. Expect: the region lifts, the box appears beside it with a thumbnail and the
   cursor in the text field, and Tarn's main window does **not** come forward.
5. Press Return on the empty box. Expect: "What is this?" and a streamed answer.
6. Hold ⇧⌥⌘, circle a second thing, and ask "what's the difference?". Expect two thumbnails, and
   the answer refers to both.
7. Hold ⌥⌘, circle something new. Expect a fresh box with one thumbnail.
8. Esc during the overlay (box stays as it was); Esc in the box (it closes).
9. Hold ⌥⌘ and then do nothing. Expect the overlay to close by itself after 30 seconds.
10. Continue in chat. Expect a new chat titled "Screen: …" with the images and answers. Repeat
    with Tarn's main window closed.
11. Close Tarn's window, use other apps for ten minutes, then hold ⌥⌘. Expect the overlay as
    quickly as in step 2 (App Nap must not slow the watcher).
12. With a second display: hold ⌥⌘ with the pointer on each display; check the crop matches
    what you circled, and the box stays on that display near the edges.
13. Switch Screen Recording off in System Settings and hold ⌥⌘. Expect the permission card,
    not a blank overlay.
14. Turn the setting off. Expect ⌥⌘ to do nothing, and Activity Monitor to show Tarn idle.

## Measured: is the 9B model good enough? (2026-11-25, Apple M5, 16 GB)

Qwen3.5 9B Q4_K_M with its F16 vision projector, through the real pipeline after the capture
step (crop → session → prompt → engine → stream), via `-TarnScreenAskBatch`. Three
llama-servers from other experiments were resident during the run. Generation ran at 7–11
tokens/s, against 21 tokens/s measured idle (docs/MODELS.md), so these latencies are probably
pessimistic.

**Fixtures:** the Mac's Screen Recording permission wasn't available to the test harness, so
the fixtures are 8 screens of real Apple apps (iPadOS 26.5 in a headless Simulator: Settings,
Calendar, Contacts, Safari, Maps, Photos, Reminders, Shortcuts) and 5 screenshots of Tarn's
own Mac UI. Each question uses a realistic circled region, not the whole screen. No
screenshots of real Mac apps other than Tarn: Mac UI is denser than iPad UI, so expect Mac
accuracy to be somewhat lower.

**Latency** (time from pressing Return; the engine was already loaded with vision, which took
7–16 s cold):

| | median | p90 | worst |
|---|---|---|---|
| First token | 2.5 s | 5.3 s | 10.3 s (first request; the crop was 953×1024) |
| Full answer (17–131 tokens) | 11.3 s | 15.4 s | 16.6 s |
| Follow-up without a new capture (2 runs, prompt cached) | 0.8–1.1 s first token | | 4.2 s full |

Large crops cost the most: first token was about 1–3 s for strips like a toolbar or table
row, and 5–10 s for regions near 1000×1000 px.

**Correctness, judged strictly** (17 questions + 2 follow-ups):

- **12 fully right.** Includes counting and naming 6 contacts, reading an email address, a
  birthday, a deposit amount and temperature ranges, and naming the right button for "how do I
  see the whole month", "change the background", "location just this once" and "finished
  reminders".
- **4 right answers with a false extra claim:**
  - Reminders: an invented "tap Completed again to clear them".
  - Run plan: says the session totals "~16 mins", but 4 × 5 min = 20.
  - Tarn toolbar: the brain icon guessed as "AI suggestions"; it's the think-first toggle.
  - Photos: calls the dimmed background "a preview pane".
- **1 wrong in substance.** Shortcuts: it pointed to Automation, then invented a "When this
  Shortcut Runs" section in the shortcut editor. Following it would fail.
- **Follow-ups: 2 of 2 right.**
- **Caveat:** one counted-right answer (Settings → Language & Region) adds a second step,
  "iPad Language", that I couldn't check in the Simulator. It may be an old label, which would
  make the strict count 11.

**Pattern:** reading what's in the circle (text, numbers, names, which button) is reliable.
Failures come when the answer needs knowledge of screens that aren't visible (multi-step
how-tos, icon meanings without labels), or when it adds commentary. Putting today's date in
the system prompt also led it to remark that dates on screen were "outdated" (seen in 2
overlay runs). Removing the date is worth trying, but wasn't measured.

### Re-measured on an idle machine (2026-11-25, evening)

Same 17 questions, same crops, nothing else running. The model is the same; only the load
differed.

| | under load (first run) | idle | idle, tightened prompt |
|---|---|---|---|
| First token, median / p90 / worst | 2.5 / 5.3 / 10.3 s | 1.0 / 2.5 / 4.7 s | 1.0 / – / 4.7 s |
| Full answer, median / worst | 11.3 / 16.6 s | 3.8 / 8.3 s | 2.6 / 6.5 s |
| Generation speed | ~9 tokens/s | 21.9 tokens/s | – |
| Follow-up, first token | 0.8–1.1 s | 0.4 s | – |
| Strict score (fully right / flaw / wrong) | 12 / 4 / 1 | 14 / 2 / 1 | 14 / 2 / 1 |

Answers vary between runs, because sampling isn't greedy.

The tightened prompt (now in `ScreenAskSession.systemPrompt`) tells the model to answer only
what was asked, with no extra percentages, tips or guesses, and drops the date. It scored the
same, but answers got shorter, and the invented asides stopped, such as "Storage Management
view", "~16 min" and "on your Mac" for an iPad. The one consistent miss is explaining unlabeled
toolbar icons (Tarn's own globe and brain buttons).

## Measured: read the text first? (2026-12-01) — no

The idea: run Apple's text recognition on the circled picture and give the model that text with the
picture, for exact names and numbers. Kept only if it was not worse. It was worse, so circle
answers send pixels only (`readTextFirst = false`). Copy text and write here still read text,
because there the text is the point.

**Fixtures:** 14 screens rendered from HTML for this test (an email, a receipt, an error dialog,
a settings pane with toggles, code, a German notice, a chat thread, a spreadsheet, dense terms, a
calendar week, a tracking page, a router label with a password, an icon-only toolbar, a bar
chart), one question each with a known answer. Same 9B model, same prompt.

**Method:** `-TarnScreenAskReadText both`: every question with and without the text, back to back,
alternating which goes first, two passes (28 pairs). Two earlier rounds that ran one setting after
the other were useless: other builds on the Mac moved the median first-word time from 3.3 s to
6.0 s between rounds with the same setting.

| | pixels only | pixels + text |
|---|---|---|
| Right answers | 27 of 28 | 26 of 28 |
| First word, median / mean | 4.21 / 4.09 s | 4.40 / 4.55 s |
| Full answer, median / mean | 4.96 / 5.02 s | 5.44 / 5.56 s |
| Waiting for the text reader (median) | – | 0.10 s |

Paired, the text made the first word later in 26 of 28 pairs (median +0.32 s, full answer +0.39 s):
the reader itself is quick, but 60–770 characters more prompt cost more than it saved.

The miss is telling. The password "Bl0ssom-7Iris" (a zero): pixels only got it once in two passes
("Blossom" the other time). With the text, the model copied the reader's own misreading,
"Bløssom-7Iris", both times. On everything else both were right: amounts, codes, the tracking
number, the dates, and the settings toggle state, which the text can't show.

## The demo video

`video/make_screen_demo.sh` records one real take and builds two files:

- `video/out/tarn-screen-raw.mp4`: the take as recorded. Real time, uncut, no music.
- `video/out/tarn-screen-demo.mp4`: the same take in the style of `tarn-demo.mp4`. A slow camera
  and the end card, with the music. Nothing is sped up, and a "real time" tag says so.

**Scripted** (the "hand": the recording runs with nobody at the keyboard or mouse):

- The ⌥⌘ and ⇧⌥⌘ holds, fed to ChordMonitor's own poller in place of the real keyboard.
- The two loops: mouse-down, drag and mouse-up events sent to the overlay window, so the real
  DragGesture draws and selects. The hand aims by reading the screen with on-device text
  recognition.
- The typed questions, set into the box letter by letter.
- Bringing Preview forward before the second capture (`open -a Preview`).

**Live:**

- The ScreenCaptureKit capture of the real screen.
- The overlay, the crop and the panel.
- The 9B model's streamed answers.
- Continue in chat.

**Screen Recording:** a Debug build launched with `open` has its own privacy identity and no
grant (`CGPreflightScreenCaptureAccess` false). Launched as a child of a terminal that has
Screen Recording, it inherits that grant. The script uses the child launch. For normal use, Tarn
itself must be allowed under Privacy & Security → Screen & System Audio Recording.

### The delivered take (2026-11-25, 23:00, take 4)

| raw video | edited video | what happens |
|---|---|---|
| 0.9 s | – | Staged desktop: Disk Utility in front, the Kestrel guide in Preview behind |
| 3.1 s | 1.6 s | ⌥⌘ held (simulated); the screen freezes 1.1 s later (ripple, glow, hint) |
| 5.7 s | 4.2 s | Loop around Disk Utility's Macintosh HD usage figures |
| 7.6 s | 6.1 s | The panel opens beside it with the thumbnail |
| 8.2–10.2 s | 6.7–8.7 s | "How much free space do I have?" typed and sent |
| 13.9 / 15.2 s | 12.3 / 13.6 s | First word / full answer 1 |
| 17.7 s | 16.1 s | Preview brought forward |
| 18.9 s | 17.4 s | ⇧⌥⌘ held (simulated); the screen freezes again |
| 21.3 s | 19.8 s | Loop around the guide's "Before you install" box |
| 23.0 s | 21.5 s | The second thumbnail joins the panel |
| 23.6–25.7 s | 22.1–24.2 s | "Is that enough to install this?" typed and sent |
| 28.4 / 30.0 s | 26.8 / 28.5 s | First word / full answer 2 |
| 32.1 s | 30.5 s | Continue in chat: Tarn's chat window, both captures and answers |
| 36.9 s | 35.4 s | Tarn quits (the edit dissolves to the end card) |

The answers, word for word:

1. "You have **229.23 GB** of free space on Macintosh HD."
2. "Yes — you have 229.23 GB free, and the installation needs only 40 GB."

Both are right: Disk Utility showed Free 229.23 GB, and the guide needs 40 GB.

Takes that weren't used:

- **Take 1:** a staging bug. The second loop circled Disk Utility again, so answer 2 couldn't
  see the guide.
- **Take 2:** both answers right, but the chat window opened behind Preview.
- **Take 3:** stopped before recording, because the text reader misread "Free".

All three were fixed in the script, not by retrying until the model behaved.
