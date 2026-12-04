# The options, typing in place, hold to talk, the drop shelf

Four things Tarn does inside other apps. All of it runs on this Mac.

| | How | Needs |
|---|---|---|
| **The options** | Hold ⌥⌘, circle something or click in a text box: three options open beside the circle (at the pointer for a click). After a circle they are always Reply, Summarize, Copy text | Screen Recording (as before) |
| **Typing in place** | What Tarn writes goes into your app itself: at the cursor, or over your own text | Accessibility |
| **Hold to talk** | Hold ⌃⌥, say it, let go: clean text is typed where the cursor is | Microphone (and Accessibility to type) |
| **Drop shelf** | Start dragging files: a shelf slides out under the top of the screen. Drop them to rename and organize, summarize, or extract a table | Nothing |

**Tarn never asks anyone to press ⌘V.** What it writes to be sent, it types itself (see
"Where the text goes" below). Without Accessibility it asks for that, in the box, and types once
it is given.

## The options

After a circle the box always offers the same three, in the same places: **Reply, Summarize,
Copy text**, with Explain, Translate and Copy CSV behind "…" (`Sense.circleOptions`). It opens
at once and waits for nothing.

0.4.0 ranked them by what was circled (`Sense.options`: a message put Reply first, a table Copy
CSV, another language Translate). That was withdrawn in 0.4.1 after Rishab's first morning with
it (4 December 2026): the box had to wait for the picture to be read before it could open, and
when the read was late it opened with a fallback list that had no Reply in it ("reply should
always be the first one, positions shouldn't change… keep it same for now"). The ranking and
its tests are still in `Tarn/Model/Smart.swift`, unused.

What was circled is still read behind the box (`Sensing`, with Apple's text and document
recognition and a few plain rules; no AI): Copy text and Copy CSV need it, and whether it is a
message decides what a typed tone means ("friendly" on a message is a reply in that tone, see
docs/SCREEN_ASK.md). A message is: the app is Mail, Messages, Slack, WhatsApp and the like; or
the window title says Gmail, Inbox…; or two "Name 10:02 AM" lines; or a greeting or sign-off
plus something asked. A table (which is never a message) is rows with two columns that both
hold text, or lines that mostly end in an amount.

At a click in a text box: **Fix, Shorter, Continue** when it holds writing; **Fix, Shorter, More
formal** when part of it is selected; **Draft a reply** when it is empty.

**Copy CSV** uses the table Apple's document recognition found: instant, and exact where the
picture is clear. When there is no grid (a list of prices), the model reads the picture; it is
asked for tab-separated rows and Tarn writes the CSV itself, because the model does not reliably
quote a comma inside a cell (measured: 8 rows, 4 of them broken, before the change).

**Where the box opens** (`PanelPlacement`). At a click: at the pointer, where the hand already
is, growing away from it. Round a circled region (`forCircle`): never on its outline, which now
stays on screen.

- Beside the circle when there is room: on the side nearest the pointer, 24 points clear, level
  with the pointer along that side. To the left or right it needs the box's width (400); under
  or over, at least 260 points, and a conversation is squeezed to the room there (`tallLimit`;
  a wide message near the top of a 956-point screen leaves 435).
- Inside the circle when a big part of the screen was circled and no side has that room: 24
  points in from the line, near the pointer, growing towards the middle, and no taller than
  the circle allows.
- At the pointer, as before, only on a display too small for either.

Until 0.4.1 it always opened at the pointer, which after a circle is on the line (Rishab, 4
December 2026: "the chatbox should be outside the circled area not on the line exactly", and
"if the whole screen is circled or big chunk of screen then obv inside").

The box shows three states in one piece of glass: the
options; one line while Tarn writes ("Fixing…" and the words as they come); one line after
("Replaced in Mail", Undo, Shorter, More formal), which leaves by itself after 7 seconds. It
grows into the old conversation box only when there is an answer to read. The window is a fixed
see-through canvas bigger than the box ever gets, so the box springs between sizes without the
window resizing; clicks on the empty part reach whatever is underneath (checked on macOS 27 with
`NSWindow.windowNumber(at:)`).

Measured on an M5 MacBook Air (9B), seven fixture screens:

| | |
|---|---|
| The box after a circle | Opens at once; it waits for nothing (0.4.0 waited for the read below) |
| Reading what was circled (for Copy text, the model, and telling a message) | 0.30 to 0.44 s on an idle Mac, over 0.45 s on a busy one, behind the open box |
| Copy CSV from a 5 × 5 table, and from an 8-row receipt | 32 to 34 ms |
| What was circled told right (message, table, language, code) | 7 of 7 after two rule fixes (a dialog was taken for a message; a chat thread was missed) |

## Typing in place

`TextDelivery` (`Tarn/Services/Outside.swift`), `FocusedField` and `Keys`
(`Tarn/Services/Typing.swift`).

When ⌥⌘, ⌃⌥ or the quick bar is used, Tarn notes the app in front and, through Accessibility,
the text field that has the keyboard: its text, the selection, and whether Tarn can move the
selection. Then:

| Action | Text it works on | Where the result goes |
|---|---|---|
| Fix, Shorter, More formal, Friendlier, Longer, Translate (at a click) | The selection; else everything in the field; else, in a document over 6,000 characters, the paragraph at the cursor | Over exactly that |
| Continue | What is before the cursor | At the cursor, with a space when one is needed |
| Draft a reply, a typed request | The window's picture and text, plus the field's exact words | At the cursor (over the selection, if any) |
| Reply after a circle; anything written from the quick bar | As before | Typed, always: see "Where the text goes" |
| Translate, Copy CSV, Copy text after a circle | As before | Shown or copied ("Copied 84 words"): they are for reading, or are a copy by name |

Rewrites of the person's own words send the model the exact text and no picture, so they are
quick: **Fix took 1.4 s; the same request through the window's picture took 6.4 s** (9B, M5 Air).

**Where the text goes** (`ScreenAskController.place`). Tarn types it itself, in this order:

1. At the cursor, when a text box had the keyboard (always so after a click in a text box).
2. Into the window's message box, when nothing had the keyboard (a message was circled in a
   window the person was only reading): Tarn looks through the window with Accessibility for the
   text box a reply goes in (wide, low in the window, never a search, address or password field:
   `FocusedField.messageBox`), clicks it once and types. In Mail and Outlook, where there is none
   until Reply is pressed, Tarn presses Reply.
3. Where the person clicks next. If no such box is found, the box says "Click where it should go.
   Tarn types it there." and the next click on anything that can take text gets the text.
4. Without the permission: "Allow Accessibility and Tarn types this for you." with Allow, right in
   the box. Once macOS says yes, step 3.

Checked read-only on this Mac (3 December 2026): WhatsApp's message box is found; Discord, in the
background, did not describe one (step 3 covers it). Slack, Mail and a browser were not running.
Nothing was typed into real conversations.

**The box opens with the options only**: the two or three that fit, and "…". Typing a letter, or
"Ask something else…" behind "…", opens the field under them; Return on its own still asks
"What is this?".

**How it types.** By pasting: the clipboard is borrowed (everything on it is kept, pictures and
files too, and marked so clipboard managers skip Tarn's text), ⌘V is pressed, and the clipboard
is put back unless something else was copied meanwhile. Pasting, not typing key by key, because
typed line breaks would send a half-written message in Slack or WhatsApp, and autocorrect and
text expanders would change the text. One paste is also one ⌘Z.

- **Undo** presses ⌘Z in that app. **Shorter / More formal** afterwards undo and type the new
  version the same way.
- **It didn't land.** When the app reports its text and it has not changed after the paste (two
  looks, 0.8 s), the box asks the person to click where it should go and types it there.
- **One paragraph of a document** is replaced only when Tarn can select exactly that stretch
  itself. It never guesses in someone's document.
- **Apps that don't describe their text field** (some Electron apps until they are asked): Tarn
  sets Electron's own `AXManualAccessibility` switch, and for a rewrite reads the text through
  the clipboard instead (⌘C; with nothing selected ⌘A then ⌘C), which leaves it selected for
  the result. More than 6,000 characters: it stops and asks for a selection.
- **A click in a text box that didn't have the keyboard** is passed on to the app (one plain
  click), only when Accessibility says the thing under it takes text. Never on a button or a link.
- **Only into the app you were in.** Keys go to whichever app is in front, so before pressing any
  Tarn checks that it is the one the text is for. If it is not (it did not come forward), nothing
  is pressed and the text is copied instead.
- **Password fields** are never read or typed into.

**Asking for Accessibility** (`Tarn/App/AccessAsk.swift`), the same row everywhere:

- New people: an onboarding screen before the practice, "Type and talk in any app", with
  Accessibility and Microphone. Skipping is fine.
- People updating: one card over the main window, "New: Tarn types and listens", with the same
  two rows (the way Calendar, Reminders and Notes were offered). It returns until it is answered.
- Settings → General → In other apps: the row shows only while the permission is missing.
  Typing in place has no switch of its own: it is how Tarn works once macOS allows it.
- A switch that is on but doesn't count (macOS kept an entry for an older copy of Tarn with
  another signature; seen here with 12 stale entries from test builds): after the person comes
  back from System Settings and it is still off, the row says to remove Tarn from the list with
  "–" and allow again, and Allow asks macOS again so Tarn is put back in the list.
- In the box, when something was copied that could have been typed: "Type it for me…".

macOS shows its Accessibility dialog once; after that "Allow" opens Privacy & Security →
Accessibility. It takes effect at once, with no restart.

"Paste for me" (0.3.0, off by default) is gone; its saved switch is ignored.

**Settings stay small.** Everything here is on by default. Settings → General → In other apps
has one folded "Shortcuts" row (the four switches: ⌥⌘, the quick bar and its key, ⌃⌥, the
shelf) and a permission line only while one is missing.

## Hold to talk

`TalkController`, `SpeechListener` (`Tarn/Services/Listening.swift`), `TalkDetector`.

- **Hold ⌃⌥** for a quarter of a second with nothing else pressed. A key pressed meanwhile is an
  ordinary shortcut (⌃⌥→ in a window manager): nothing starts, or what was being said is dropped.
  Watched by the same permission-free poll as ⌥⌘.
- **Listening.** Apple's on-device recogniser (`SpeechAnalyzer`, new in macOS 26: the engine
  behind macOS Dictation). The sound goes to it and nowhere else; nothing is recorded. It needs
  the Microphone permission and no other (measured: Speech Recognition is not asked).
- **Which microphone.** The Mac's chosen input, unless that is a Bluetooth headset and the Mac
  has its own: a headset's microphone drops its sound to call quality and is slow to open.
  Measured here: the first sound arrived 78 ms after opening the MacBook's microphone.
- **Cleaning.** Tarn's model removes filler words and false starts and fixes grammar, keeping the
  words and the language. Up to 8 plain words are typed as said, with no wait. An answer much
  longer than what was said means the model answered instead of cleaning: then what was said is
  typed as it is. "Clean up what I say" can be turned off.
- **Typing.** At the cursor in the app in front (TextDelivery), with a space when one is needed;
  in Tarn's own chat box, straight into it. Without Accessibility: copied.

Measured (9B, M5 Air): 14 seconds of rambling (36 words) was written down in 0.4 s and typed,
clean, 2.6 s after the keys came up. Said: "Um, so basically, I was thinking, like, we should
probably move the meeting to Friday, uh, because you know, Sam is out on Thursday, and, um, also
can you send me the deck before that?" Typed: "So, I was thinking we should probably move the
meeting to Friday because Sam is out on Thursday. Also, can you send me the deck before that?"

## The drop shelf

`ShelfController`, `ShelfView`.

- **Noticing the drag** needs no permission: macOS tells any app when the mouse is dragged, and
  the drag clipboard says whether files are on it. Tarn asks that only in the first second and
  a half of a drag, so text selections and window drags cost nothing.
- **On a Mac with a notch the notch is the drop zone.** A black shape exactly the notch's size
  and outline (`NotchShape`) grows wider and down as the drag starts, lights up when the files
  are over it, holds the options, the names and the result, and shrinks back into the notch. It
  goes away if the files are dropped somewhere else.
- **Other notch apps** (NotchNook, Alcove, boring.notch and the like) keep a window of their own
  over the notch. When a drag starts Tarn looks for another app's window covering at least half
  of the notch above the ordinary window level (`Shelf.notchTaken`); if there is one, Tarn leaves
  the notch alone and uses the glass shelf under the menu bar instead. No setting.
- On a display without a notch: the glass shelf under the menu bar.
- **The app the files came from stays in front.** macOS brings an app forward when a drag pauses
  over one of its windows, which threw Tarn's chat window over the Finder window (seen in the
  first recording). Tarn hands the front back to that app during the drag and just after the drop.
- **Rename & organize** is one click: Tidy's own reading and naming, applied as soon as the names
  are ready, with the list of what changed and one **Undo** that puts every file back (Tidy's
  journal, which survives a restart). The Tidy window still shows the plan first, for people who
  want to check names before anything moves.
- **Summarize** and **Extract table** read up to 40 files (text, and the words in pictures and
  scanned PDFs), then ask the model once. The table is copied as CSV and can be saved beside
  the files.

Measured (9B, M5 Air, 8 mixed files): names in 7.4 s; summary in 12.1 s; table in 14.5 s.

## Testing

Debug hooks (see the top of `Tarn/App/OutsideDebug.swift`):

```sh
# Smart options on a fixture, then an action. Keys are logged, not pressed.
… -TarnScreenAskOverlayFixture sheet.png -TarnScreenAskSelect "30,90,1160,245" \
  -TarnSmartType fake -TarnScreenAskAction csv
# A click in a text box holding this text, then Fix: logs KEY ⌘A, KEY ⌘V and what was typed.
… -TarnScreenAskOverlayFixture desk.png -TarnScreenAskClick "600,478" -TarnScreenAskWrite fix \
  -TarnSmartType fake -TarnSmartField "teh text"
# Hold to talk with a sound file in place of the microphone ("mic" uses the real one).
… -TarnTalk speech.aiff -TarnSmartType fake
# The shelf: tidy (plans, applies, undoes), summarize or table.
… -TarnShelf tidy -TarnShelfFiles /folder
# What macOS allows this build, and the real-typing check (types into the Demo Note window).
… -TarnAccessCheck YES
… -TarnTypeCheck 3600
```

Checked for real on 3 December 2026 with a Developer ID signed copy and Accessibility allowed
(`-TarnTypeCheck`, 13 of 13): the field read through Accessibility, typing at the cursor, the
clipboard put back, ⌘Z, replacing everything, a rewrite replacing what was typed, replacing a
selection, replacing one paragraph, reading through the clipboard, and recognising a text box,
all against a separate app's text window. Not yet tried by hand in Mail, Slack, WhatsApp or a
browser, and hold to talk has only heard a spoken file, not a person.

`-TarnAccessibility granted|missing` and `-TarnMicrophone granted|missing|refused` show the
permission rows in that state. `-TarnOnboardingStep 4` opens the new onboarding screen;
`-TarnTypeIntro YES` shows the one-time card.

**What a script cannot check:** real keys in other apps need Accessibility, which only a person
can allow. Debug builds are ad-hoc signed and look like a new app to macOS each time; a copy
signed with the Developer ID identity is Tarn itself to macOS, so a grant given once holds.

### By hand

1. Allow Accessibility from the card. In TextEdit type a rough sentence, hold ⌥⌘, click at its
   end, Fix: the sentence is replaced. ⌘Z brings the original back.
2. Select two words, ⌥⌘-click, Shorter: only they change.
3. In Slack or WhatsApp, with the cursor in the message box, circle a message, Reply: it is
   typed, not sent.
4. Circle a table in a web page, Copy CSV, paste into Numbers.
5. Hold ⌃⌥, say a rambling sentence, let go: clean text at the cursor. Press ⌃⌥→: nothing.
6. Drag three files from Finder: the shelf slides out; drop elsewhere: it leaves; drop on it,
   Rename & organize, Apply, Undo.
7. Turn Accessibility off again: the box asks for it ("Allow Accessibility and Tarn types this for
   you") instead of typing; allow it, click where the text goes, and it is typed.
