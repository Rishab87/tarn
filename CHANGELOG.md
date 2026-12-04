# Tarn 0.4.1 (13)

Released 4 December 2026. Tarn now lives outside the chat box: it types into the app you are in, listens, and takes files you drag.

0.4.0 (12) went out on 3 December 2026 and was withdrawn within the hour: on first real use, ⌥⌘ needed the keys held while circling, the options box opened late and the notch replaced files instead of adding them. This version is 0.4.0 with those fixed (see "Fixed since 0.4.0" at the end), and with replies, rewrites and summaries reworked after a day of real use.

## Circle and act

Hold **⌥⌘** for a moment and circle something. You can let go of the keys as soon as the screen pauses: it stays until you circle, and Esc or ⌥⌘ again cancels. The box opens at once, beside what you circled and clear of its outline (inside it, when you circled most of the screen), always with the same three options in the same places:

| Beside the field | Behind "more" |
|---|---|
| Reply, Summarize, Copy text | Explain, Translate, Copy CSV |

- **Copy CSV** is new: a circled table lands on your clipboard as rows and columns, ready for Numbers or Excel. A 5 × 5 table took 34 milliseconds.
- What you circled stays lit and outlined while the box is open on it, and the rest of that display goes a little darker, as it did on the paused screen. You can still click and scroll through it. It lifts the moment a result is ready, before Tarn types or copies it. After a question it stays, for the next one, until Esc or a click somewhere else.
- The box is smaller: just the options at first, one line while Tarn writes, one line when it is done. Start typing to ask something else. It grows only when there is an answer to read.
- At a click in a text box the options are for your own words: Fix, Shorter, Continue.

## Or just say what you want

Start typing under the options. Tarn sorts what you typed by plain rules, with no AI, so it costs no time:

| You type | Tarn |
|---|---|
| A question: "what does this error mean?" | answers in the box |
| A tone, or what to say, on a message: "friendly", "a polite no", "yes, but ask for Friday" | writes that reply and types it |
| A change: "in Hindi", "make it shorter", "turn this into a table" | shows it and copies it |
| "copy" | copies the words, with no AI |
| "copy as csv" | copies the table |
| "copy the email address" | copies just that part |

- When it can't tell, it answers in the box, which touches neither your clipboard nor your app.
- The quick bar (⌥Space) opens as a plain question box. What you last copied is offered as a "Copied text" tick box, unticked; tick it and Fix, Reply and Summarize appear for that text. It ticks itself when what you type can only be about text ("fix this", "shorter", "in Hindi"), and stays out of everything else. Before, the copied text was ticked from the start and went along with every request.
- On a circled email (9B, M5 MacBook Air): a reply in a tone was typed 3.1 to 3.9 seconds after Return, "copy the email address" took 2.0 seconds, and "copy" 0.16 seconds.

## Replies, summaries and rewrites that hold up

- **A reply answers the message, at the length it calls for.** One line to a short note; a few sentences, with an answer to each thing asked, to a long email. In an email, a number, a date or an amount it cannot know is left as a short blank in [square brackets] for you to fill in, instead of being made up. Before, every reply was told to be short.
- **A reply sounds like where it is going.** Tarn tells a chat (WhatsApp, Messages, Telegram, Discord) from a work chat (Slack, Teams, a LinkedIn message), an email and a public post, and writes each the way people write there. A WhatsApp message in Hinglish is answered in Hinglish, in a line or two, with no "Hi" and no sign-off; an email gets a greeting, an answer to each thing asked, and your name at the end.
- **It knows which side of a chat is yours.** The conversation goes to the AI as words with your own messages (right side) marked, so it answers the other person instead of repeating the chat back.
- **It does not reply to machines.** A one-time code, a bank alert or a newsletter gets "there is no one to reply to" instead of a made-up answer.
- **Made-up figures are taken out.** If a reply states a number or a time that nobody in the conversation gave, Tarn has the AI write it again without it. The same if the AI starts talking to you instead of writing your message.
- **Tell it what to say and it says that.** Type "haan bol de, 4 log, kabir ko nahi bola" or "decline politely, I'm building my own thing" under a circled message and the reply carries exactly those facts, in the conversation's own language.
- **A reply to a public post is a remark on what it says**, with nothing invented about you, no sign-off and no placeholders.
- **A big circle is read properly.** A circled picture reaches the AI at no more than 1,024 pixels across, so a long paragraph arrived unreadable and the reply was made up. The words your Mac reads in it now go along. A 280-word email with four asks got an answer to each of them in 10.7 seconds; a short email, in 4.1.
- **Rewrites keep everything you wrote.** Fix, Shorter, More formal, Friendlier and Translate could come back as only a sentence your text was quoting. On such a message the old wording lost the writer's own words in 12 tries out of 12; the new one kept them in 24 out of 24.
- **Summaries and explanations are sized to what is there**: a sentence or two for something short, up to six bullet points for something long.

## Right-click: Tarn: Ask…

Select text in any app, right-click, Services → **Tarn: Ask…**. The box opens at your pointer on that text. Say how to change it ("more formal", "in Hindi", "fix the grammar") and Tarn types the new version over your selection; ask about it and the answer is in the box.

- A 16-word sentence was rewritten over the selection 1.2 seconds after Return (9B, M5 MacBook Air).
- *Tarn: Fix*, *Shorter*, *More formal*, *Friendlier* and *Translate* are still there for one click, and still need no permission. Typing over a selection from the box needs Accessibility, like everything Tarn types.
- Apps built on Electron (Slack, WhatsApp) don't put Services in their right-click menu. There it is in the app's own menu → Services.

## Tarn types where you write

Hold ⌥⌘ and **click in any text box**. Fix, Shorter and More formal now go straight over your own words, and Continue and Draft a reply are typed at your cursor. You never press ⌘V.

- It works on what you selected, or on the whole box when nothing is selected. In a long document, only the paragraph at your cursor.
- **⌘Z takes it back**, and the box has Undo. Shorter and More formal afterwards replace what Tarn typed.
- Your clipboard is put back exactly as it was.
- Fixing your own words is quick, because Tarn reads the exact text instead of a picture of it: 1.4 seconds, against 6.4 seconds before.
- A reply to something you circled is typed too. If your cursor was not in a text box, Tarn finds the message box in that window (in Mail it presses Reply), and if there is none it asks you to click where the reply goes and types it there.
- Password fields are never read or typed into.

This needs macOS's **Accessibility** permission. New installs are asked in onboarding; if you already use Tarn, you see a card once. If you skip it, Tarn asks again, right in the box, the first time it has something to type. There is no switch to find: it works as soon as macOS allows it.

## Hold to talk

Hold **⌃⌥** in any app, say what you mean, and let go. Your Mac writes it down, Tarn takes out the ums and false starts and fixes the grammar, and the clean text is typed at your cursor.

- The speech is recognised on your Mac by Apple's own recogniser. The sound is never recorded and never leaves it.
- 14 seconds of rambling was typed, clean, 2.6 seconds after letting go (9B, M5 MacBook Air).
- A few plain words are typed as you said them, with no wait.
- With a Bluetooth headset connected, Tarn listens with your Mac's own microphone, so your music keeps its quality.
- ⌃⌥ with another key (a window manager's ⌃⌥→) does nothing.

Needs the **Microphone** permission, asked with Accessibility. It can be switched off under Settings → General → Shortcuts.

## A shelf for files you drag

Start dragging files in Finder and **the notch grows into a drop zone**. Drop them on it, all at once or a few at a time (each drop adds to what is there), and choose:

- **Rename & organize**: one click. Tarn renames and sorts them, shows what changed, and one Undo puts everything back.
- **Summarize**: what the files are, with the names, dates and amounts that matter.
- **Extract table**: one table from all of them, copied as CSV, or saved beside them.

Eight mixed files (PDFs, scans, screenshots, notes) were named in 7.4 seconds, summarized in 12 and turned into a table in 14.5. Noticing the drag needs no permission.

- On a Mac without a notch, a small glass shelf slides out under the menu bar instead.
- If another app already uses your notch (NotchNook, Alcove and the like), Tarn leaves it alone and uses the shelf under the menu bar.
- Finder stays in front while you drop.
- It can be switched off under Settings → General → Shortcuts.

## Big Macs keep the AI ready

These three features are used from other apps, with no Tarn window open. Until now the AI left memory 5 minutes after its last use in that case, on every Mac, so the next ⌥⌘ had to load it again.

- On a Mac with room, the AI now stays in memory while Tarn runs, so ⌥⌘, hold to talk and the notch answer at once.
- "Room" means the model takes two fifths or less of the memory Tarn sets aside for the AI (which already leaves half your RAM, up to 12 GB, to macOS and your apps).

| Mac | Model | Share of the AI's memory | Stays loaded |
|---|---|---|---|
| 16 GB | 9B | 81% | no, as before |
| 24 GB | 9B | 54% | no, as before |
| 32 to 36 GB | 35B | 73 to 88% | no, as before |
| 32 GB and up | 9B (Lighter) | 33% or less | yes |
| 64 GB and up | 27B | 34% or less | yes |
| 128 GB and up | the very large models you can choose | about 90% | no: 30 minutes, as before |

- Tarn still gives the memory back at once if your Mac truly runs out (memory critical for 15 seconds with 5% or less free).
- A time you picked yourself under Settings → General → "Free memory when Tarn isn't in use" is always kept. On these Macs the default reads "Keep it loaded (this Mac has room)".
- Not measured on such a Mac: the development Mac has 16 GB. The rule itself is covered by tests against the same example Macs the model picker uses.

## Settings got smaller

Everything above is on from the start. Settings → General has one folded **Shortcuts** row for the four switches, and a permission line only while one is missing.

## Under the hood

- Tables the model writes come back as tab-separated rows and Tarn writes the CSV itself: the model did not reliably quote a comma inside a cell.
- Typing is done by pasting, so a line break never sends a half-written message and one ⌘Z undoes it. Tarn's text is marked so clipboard managers skip it.
- The box's window is a fixed see-through canvas; the box springs between sizes inside it and clicks pass through the empty part.
- 496 automated tests cover this release.

## Fixed since 0.4.0

- **⌥⌘ no longer needs the keys held.** Letting go before moving the pointer used to close the paused screen (0.3.0 did this too). It now stays until you circle or click. Esc, any other key, or ⌥⌘ again closes it; untouched for 10 seconds, it closes by itself.
- **The options box opens at once, and its options stay put.** 0.4.0 chose the options by what you circled, so the box waited for the picture to be read (over 0.45 seconds on a busy 16 GB Mac even for a small circle) and an option was never where it had been. It now waits for nothing and always offers Reply, Summarize, Copy text, in that order.
- **An email is no longer taken for a table.** Apple's table finder called an email's paragraphs a table with an empty second column. A table now needs two columns that both hold text.
- **The notch adds files.** A second drop used to replace the first. Now each drop joins the files already waiting, each file once.
- **Tarn never waits for another app before showing itself.** Reading the text field of the app in front happened before the overlay appeared; it now happens in the background, with a 0.3-second limit on each question (macOS's own limit is 6 seconds).
- macOS shows its own screen-recording reminder again after an update. That box is the system's, not Tarn's; choose Allow and it stays quiet for a month.

Needs macOS 26 or later on Apple silicon.

# Tarn 0.3.0 (11)

Released 2 December 2026. The biggest update so far: Tarn now works outside its own window, tidies files, knows your calendar, and answers faster.

## Tarn works outside its window

Hold **⌥⌘** anywhere on your Mac and Tarn now does things, not only answers.

- **Circle and act.** Circle anything, then pick **Copy text**, **Summarize** or **Reply**, or type what you want. Explain, Table, Translate and the rest are in the ··· menu. The result is copied; press ⌘V where you want it. **Shorter** and **More formal** refine it.
- **Write where you're typing.** Hold ⌥⌘ and click in a text box: **Draft a reply**, **Fix**, **Continue**, or say what to write. Tarn reads that window on your Mac.
- **A quick bar.** **⌥Space** opens a small box from any app, for a question or for text you just copied.
- **Services.** Select text in any app, right-click, Services: *Tarn: Fix*, *Shorter*, *More formal*, *Friendlier* or *Translate* replaces it in place. No permission needed.
- **Let go to cancel.** Releasing ⌥⌘ before you circle puts the screen back.
- **Paste for me**, off by default: Tarn pastes the result itself. This is the only part that needs Accessibility.

Ask about your screen is now **on by default**. Onboarding ends with a practice step, and the one Screen Recording question is asked there. If you already use Tarn, you see a one-time card instead. Turn it off in Settings → General → Screen.

## A menu bar icon

Tarn keeps running after you close its window, so ⌥⌘ and the quick bar keep working. The Tarn mark in the menu bar shows it is still there, with **Ask Tarn**, **Tidy files**, **Pause ⌥⌘**, **Open Tarn**, **Settings** and **Quit**. It dims while ⌥⌘ is paused. Hide it in Settings → General.

On macOS 27 the menu is Tarn's own: macOS 27 does not open an ordinary menu-bar menu for an app with a Dock icon while another app is full screen, and this one opens there too.

## Tidy a messy folder

Drop a folder or files on Tarn: on the Tidy window, the Dock icon, or a chat. Tarn reads each file on your Mac, including the words in pictures and scanned PDFs, and suggests a clear name and a folder.

`Screenshot 2026-11-17 at 16.49.31.png` becomes `Screenshots/2026-11-17 Rental agreement checklist.png`

- Nothing changes until you press **Apply**, and you can untick any row.
- **Undo** puts everything back, even after a restart.
- About 1.2 seconds a file with the 9B on an M5 MacBook Air: 40 mixed files in 46.6 seconds.

## Calendar, Reminders and Notes, built in

Ask "What's on tomorrow?", or say "Add dentist next Thursday at 3" or "Remind me to call mum tomorrow at 6".

- They work on this Mac through macOS, with no account.
- Each one is off until you turn it on, and macOS asks for its permission only then.
- Adding anything shows a card first, every time.
- Dates like "next Thursday" are worked out by your Mac, not guessed by the model.

## Faster

**Faster answers on the 4B and 9B.** New builds of these models guess a few words ahead, and the engine keeps only what the model would have written, so the text is the model's own. It does not help on every Mac, so Tarn times it on yours while it is idle and turns it on only when it is at least 8% faster.

| Model | Before | After | Change |
|---|---|---|---|
| Qwen3.5 9B | 21.7 to 22.1 tokens a second | 25.5 to 26.0 | +18% |
| Qwen3.5 4B | 33.8 to 35.0 tokens a second | 38.5 to 38.6 | +12% |

Measured on an M5 MacBook Air with 16 GB. If you already have one of these models, Tarn offers the new file as a download (5.87 GB for the 9B, 2.83 GB for the 4B) and removes the old one once the new one is installed. Settings → AI Model shows "Faster answers: on" when it is in use.

**Follow-up messages start sooner.** Tarn keeps the chat in the engine between turns instead of reading it again. In the same four-turn chat on the 9B, turns 2 to 4 now read 39, 240 and 39 tokens. Before, they read about 1,800 to 2,300 each.

**The model loads when you start typing**, and when the quick bar opens, so the first answer starts sooner.

## Long chats are summarized, not forgotten

When a chat outgrows what the model can read at once, Tarn condenses the older turns into a summary and keeps going, instead of dropping them. A divider in the chat shows where.

## Privacy

- **Web searches are cleaned before they leave your Mac.** Names, email addresses, phone numbers and long numbers are taken out unless you typed them yourself, and the chat shows each search exactly as it was sent.
- **Strict search, on by default.** It also keeps out what Tarn remembers about you and what it read in your calendar, reminders and notes. Places stay, so a weather search still works. The switch is in Settings beside web search.
- **Links nobody gave Tarn need your OK.** A web address the model came up with opens only after a card, and one holding personal details is refused. Tracking parameters are dropped, and there are no cookies and no referrer.
- **The AI only talks to your Mac.** Tarn refuses to send a prompt to an engine that is not on this Mac.

## Kinder to your Mac

- **Idle really frees memory now.** When the model has been unused for the time set in Settings, Tarn stops its process. With the 9B on a 16 GB Mac, free memory went from 29% to 64%. The engine's own sleep had left it at 31%.
- **Tarn takes the model away by itself in three cases only:** the idle time you set, 5 minutes after its last use when no window is open, or when memory has been critical for 15 seconds with 5% or less free. A memory warning alone does not interrupt you.
- Background work waits on a low battery (under 15%), in Low Power Mode, and while memory stays low.

## Smaller things

- **Mic buttons** in the chat box and the screen box, using macOS Dictation. No new permission.
- **Pixel sky**, a new look: a pixel lake scene behind the chat, lit for the time of day. Choose it in Settings or on the first onboarding screen.
- **A notification when Tarn is waiting for you.** If it needs your OK while it is in the background, a notification offers Allow or Show. Without notification permission, the Dock icon bounces and the menu bar icon gets a dot.
- The empty chat shows three suggestions at most.
- Translate always has somewhere to go: text already in your Mac's language goes into your next language.
- Clicking Tarn's Dock icon always brings its window back.
- Chat titles come in the chat's own language.

## Under the hood

- The title and the memory check run as one more turn of the chat where the model handles it, memories go into the prompt in a fixed order, and requests are sent with sorted keys, so the engine reuses what it has already read.
- Calendar and Reminders use macOS's calendar access and Notes uses Apple Events. The signed build carries only those entitlements.
- 402 automated tests cover this release.

Needs macOS 26 or later on Apple silicon. Installed copies of Tarn update themselves.

# Tarn 0.2.1 (10)

Released 30 November 2026.

## Bigger models for big Macs

Macs with 128 GB of memory or more get a new **Most capable** choice in the model menu:

| Mac memory | Model | Download |
|---|---|---|
| 128 GB | Qwen3.8 Flash Next (180B) | 93.7 GB |
| 192 GB | Qwen3.8 Flash Next (180B), higher-quality build | 111.3 GB |
| 256 GB and up | GLM-5.3 Flash (320B) | 199.7 GB |

These are opt-in and marked **untested**: Tarn has not been run with them on a Mac that large yet, so one may not start. Nobody's default model changes. If you try one, please open an issue and say how it went.

## Clearer message when the disk is full

If a download doesn't fit, Tarn now says how much space is missing and suggests a lighter model that does fit.

## Under the hood

- Tarn can download models that come as several files (anything over 50 GB).
- The rule that picks a model for your computer no longer assumes a Mac. This is groundwork for other systems; Tarn itself is still Mac-only.

Installed copies of Tarn update themselves.

# Tarn 0.2.0 (9)

Released 27 November 2026.

## Ask about your screen

Hold **⌥⌘** in any app. The screen pauses; circle or drag around anything (a button, a chart, an error message, a paragraph), then type a question or press Return to ask "What is this?". Tarn's own vision model answers in a small box beside what you circled.

- **⇧⌥⌘** adds another part of the screen to the same question.
- **Continue in chat** moves the conversation into a normal Tarn chat.
- **Esc** cancels. If you don't circle anything, the screen comes back by itself after 30 seconds.

It is off by default. Turn it on in **Settings → General → Screen**.

### Privacy

- macOS asks once for Screen Recording. That is the only permission; Tarn does not ask to monitor your keyboard.
- The picture is taken only while you hold ⌥⌘, only the part you circle is kept, and it goes to the model running on your Mac. Nothing leaves your Mac.

### Good to know

- It reads what is on screen. It cannot browse the web from the box.
- It is best at reading and explaining what you circled. It is less reliable for step-by-step how-tos.
- While the setting is on, Tarn keeps running after you close its window, so ⌥⌘ keeps working. Quit with ⌘Q.

Installed copies of Tarn update themselves.

# Tarn 0.1.0 (8)

Released 6 November 2026.

Clearer messages when the AI can't start: Tarn now says what went wrong and what to do, instead of showing an error code.
