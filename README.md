<p align="center"><img src="website/assets/icon-512.png" width="128" alt="Tarn app icon"></p>

<h1 align="center">Tarn</h1>

<p align="center">A private AI that lives on your Mac.<br>No account, no subscription, nothing sent to the cloud.</p>

<p align="center"><img src="website/assets/app-light.jpg" width="820" alt="Tarn's chat window"></p>

Tarn is a native macOS app that makes local AI simple for anyone. When you first open it, it looks at your Mac and downloads the open model that fits. Then it works like the chat apps you know: memory, web search, images, files, connectors and skills, all running on your computer.

## What it does

- **Picks the right AI for your Mac.** It reads your chip and memory and installs the most capable model that still leaves half your RAM free. You choose between *Recommended* and *Lighter*, never a model name. See [docs/MODELS.md](docs/MODELS.md).
- **Remembers you across chats.** It saves facts you share, like your name or preferences, and can search earlier conversations. Everything stays in a local file you can view and edit in Settings.
- **Sees images.** Paste, drop or attach screenshots and photos. The vision add-on loads only when a chat has images, so text-only chats use less memory.
- **Answers questions about your screen, and acts on it.** Hold ⌥⌘ in any app, circle something, and ask, or pick Copy text, Summarize or Reply. The result is copied for you to paste. See [Ask about your screen](#ask-about-your-screen).
- **Writes where you're typing.** Hold ⌥⌘ and click in a text box: Draft a reply, Fix, Continue, or say what to write.
- **A quick bar on ⌥Space.** A small box from anywhere, for a question or for text you just copied.
- **Types where you write.** Hold ⌥⌘ and click in any text box: Fix, Shorter or Continue go straight over your words, in Mail, Slack or a browser. ⌘Z takes it back. Needs macOS's Accessibility permission, which Tarn asks for; you never press ⌘V. See [docs/OUTSIDE.md](docs/OUTSIDE.md).
- **Circle and act.** Hold ⌥⌘ and circle anything: Reply, Summarize and Copy text are one click, always in the same place. Or type what you want: "friendly" writes that reply and types it, "copy the email address" copies just that, a question is answered in the box.
- **Hold ⌃⌥ and talk.** Say it, let go: your Mac writes it down, Tarn takes out the ums, and the clean text is typed at your cursor.
- **A drop shelf.** Start dragging files and a shelf slides out under the top of the screen: rename and organize them, summarize them, or pull a table out of them.
- **Tidies a messy folder.** Drop a folder or files on Tarn's Tidy window: it reads each file on your Mac and suggests a clear name and a folder. Nothing changes until you apply, and you can undo. See [docs/FILES.md](docs/FILES.md).
- **Your calendar, reminders and notes.** Ask what's on tomorrow, or add an event or a reminder from the chat. On this Mac, with no account, and it never adds anything without asking first.
- **Rewrites selected text in any app.** Select text, right-click, Services: *Tarn: Fix*, *Shorter*, *More formal*, *Friendlier* or *Translate* replaces it in place, with no permission. *Tarn: Ask…* opens a box on the selection: say how to change it, or ask about it.
- **Looks things up.** Searches the web through DuckDuckGo when it needs current information, and links its sources.
- **Works in your folders.** Share a folder and it can read, search, write and run commands there. It asks before every change.
- **Connectors (MCP) and skills.** It talks to local and remote MCP servers, and can import them from Claude Desktop. Skills use the same `SKILL.md` format as Claude.
- **Respects your Mac.** It warns you when memory runs low, unloads the model when idle (on a Mac with plenty of memory it keeps it ready instead), and keeps its prompt cache capped.
- **Moves with you.** It backs up chats, memories, skills and connectors to one zip file and restores them on a new Mac.
- **Updates itself.** Sparkle updates (optional), plus an update check on each launch for the model files.
- **Counts the water you save.** About 1.1 mL per answer not served from a data center. The method is in [docs/WATER.md](docs/WATER.md).

## Ask about your screen

Hold **⌥⌘** anywhere on your Mac for a moment. The screen pauses and glows, and stays that way when you let go. Circle or drag around anything (a button, a chart, an error message, a paragraph) and type a question, or press Return to ask "What is this?". The answer appears in a small box beside what you circled.

- **⇧⌥⌘** adds another part of the screen to the same question, for things like "which of these is cheaper?".
- **Continue in chat** moves the conversation into a normal Tarn chat.
- **Esc** cancels, and so does ⌥⌘ again. If you don't touch the pointer, the screen comes back by itself after 10 seconds; if you never finish a circle, after 30.

It's on from the start, and the last onboarding screen lets you try it once. The first time you hold ⌥⌘, macOS asks once to let Tarn record the screen; that's how any app sees what's on it. Tarn never asks by itself: only after you try it, or turn the switch on in Settings. Tarn only takes the picture while you hold ⌥⌘, keeps only the part you circle, and sends it to its own AI on your Mac, nowhere else. Turn it off in Settings → General → Screen, or pause it from Tarn's menu bar icon. Details: [docs/SCREEN_ASK.md](docs/SCREEN_ASK.md).

While ⌥⌘ is on, Tarn keeps running after you close its window. The small Tarn mark in the menu bar shows that it's still there, and has Ask Tarn, Tidy files, Pause ⌥⌘, Open Tarn, Settings and Quit. You can hide it in Settings → General.

## Requirements

- A Mac with Apple silicon (M1 or later)
- macOS 26 or later
- 8 GB of memory or more

## Install

Download Tarn from [tarndesk.com](https://www.tarndesk.com) or the [latest release](https://github.com/Rishab87/tarn/releases/latest), or build it yourself (below). Releases are signed with a Developer ID and notarized by Apple, so Tarn opens like any other app, and it updates itself: it checks for a new version each time it opens and installs it when you quit.

## Build from source

```sh
brew install xcodegen
python3 scripts/fetch_llama.py        # llama.cpp engine, pinned and SHA-256 checked
xcodegen generate
xcodebuild -scheme Tarn -configuration Release -derivedDataPath build/DerivedData build
xcodebuild -scheme Tarn -derivedDataPath build/DerivedData test
```

To keep your real profile untouched while developing, point the app at scratch folders:

- `TARN_DATA_DIR`: a scratch data folder instead of `~/Library/Application Support/Tarn`
- `TARN_MODELS_DIR`: a shared models folder
- `TARN_LLAMA_SERVER`: a different engine binary

In Debug builds, `scripts/dev/` has test drivers:

- `tour.sh` walks every screen and takes screenshots.
- `run_script.sh` plays scripted chats end to end.
- `autosend.sh` sends one message.

## How it's built

| Part | Where |
|---|---|
| SwiftUI app, Liquid Glass UI | `Tarn/Views`, `Tarn/App` |
| Agent loop, memory, tools | `Tarn/App/AppModel.swift`, `Tarn/Services` |
| Model catalog and per-Mac fit rule | `Tarn/Model/Catalog.swift`, `scripts/catalog.source.json` |
| Engine | llama.cpp `llama-server`, bound to 127.0.0.1 with a random key and stopped by a watchdog if the app exits |
| MCP client (stdio and Streamable HTTP) | `Tarn/Services/MCP.swift` |

## Privacy

Tarn sends no analytics and has no account. Only these leave your Mac:

- the one-time model download from Hugging Face
- web searches and the pages Tarn opens, if you turn web search on: only the search words and page addresses, sent from your internet address like any browser, with no cookies kept. Names, email addresses and phone numbers are taken out of searches, and Tarn opens a link it wasn't given only after you agree
- update checks (models on Hugging Face, the app on GitHub)
- whatever you approve for connectors you add

Your chats, and anything you circle with Ask about your screen, never leave your Mac. Details are in `website/privacy.html`.

## License

MIT, see [LICENSE](LICENSE). Bundled and downloaded components keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
