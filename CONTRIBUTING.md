# Contributing to Tarn

Ideas, bug reports and pull requests are welcome. For anything larger than a small fix, open an issue first so the approach can be agreed before you write it.

## Build from source

You need a Mac with Apple silicon, macOS 26 or later, Xcode, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```sh
brew install xcodegen
python3 scripts/fetch_llama.py        # llama.cpp engine, pinned and SHA-256 checked
xcodegen generate
xcodebuild -scheme Tarn -configuration Release -derivedDataPath build/DerivedData build
xcodebuild -scheme Tarn -derivedDataPath build/DerivedData test
```

## Keep your real profile untouched

Point the app at scratch folders while developing:

- `TARN_DATA_DIR`: a scratch data folder instead of `~/Library/Application Support/Tarn`
- `TARN_MODELS_DIR`: a shared models folder
- `TARN_LLAMA_SERVER`: a different engine binary

In Debug builds, `scripts/dev/` has test drivers:

- `tour.sh` walks every screen and takes screenshots.
- `run_script.sh` plays scripted chats end to end.
- `autosend.sh` sends one message.
- `screen_ask.sh` drives Ask about your screen.

## Where things are

| Part | Where |
|---|---|
| SwiftUI app | `Tarn/Views`, `Tarn/App` |
| Agent loop, memory, tools | `Tarn/App/AppModel.swift`, `Tarn/Services` |
| Model catalog and the per-Mac fit rule | `Tarn/Model/Catalog.swift`, `scripts/catalog.source.json` |
| Engine | llama.cpp `llama-server`, bound to 127.0.0.1 with a random key and stopped by a watchdog if the app exits |
| MCP client (stdio and Streamable HTTP) | `Tarn/Services/MCP.swift` |
| Website | `website/` |
| Build, model catalog and release tooling | `scripts/` |

The design notes for each feature are in `docs/`.

## Pull requests

- Keep a change to one thing.
- Run the tests before you send it.
- Say what a person using Tarn will see differently.
