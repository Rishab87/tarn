<p align="center">
  <a href="https://www.tarndesk.com"><img src="website/assets/og.png" width="720" alt="tarn: an ai that lives on your mac"></a>
</p>

<p align="center">Circle anything on screen, write in any app, or talk instead of typing.<br>Private, offline, and it runs on your own Mac. $19.99 once.</p>

<p align="center">
  <a href="#getting-started">Getting Started</a> ·
  <a href="#documentation">Documentation</a> ·
  <a href="#about">About</a> ·
  <a href="#contributing">Contributing</a>
</p>

<p align="center">
  <a href="https://github.com/Rishab87/tarn/releases/latest"><img src="https://img.shields.io/github/v/release/Rishab87/tarn?label=release" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-blue" alt="MIT license"></a>
  <img src="https://img.shields.io/badge/macOS-26%2B-lightgrey" alt="macOS 26 or later">
</p>

## Status: early

Tarn is early software. It is usable for everyday tasks, though you may run into bugs. What changed in each version is in the [changelog](CHANGELOG.md).

## Why Tarn

Tarn works in whatever app you're in. Circle anything on screen to ask about it or reply to it, write in any text box, hold a key and talk instead of typing, or drop files on it to rename, summarize or tidy them. There is a chat too, with memory, web search, images, files, connectors and skills.

All of it runs on open models on your own Mac, so your chats, files and screen stay on it. Tarn picks the model that fits your machine, works offline, and needs no account or subscription.

## Getting Started

Download Tarn for macOS: https://www.tarndesk.com

Or with Homebrew:

```sh
brew install --cask rishab87/tap/tarn
```

Tarn is $19.99, once, with 14-day refunds, no questions asked. There is no subscription. If you already have Tarn, it stays free for you.

It needs a Mac with Apple silicon (M1 or later), macOS 26 or later, and 8 GB of memory. Releases are signed and notarized, and Tarn updates itself.

## Documentation

- [How Tarn picks a model for your Mac](docs/MODELS.md)
- [Ask about your screen](docs/SCREEN_ASK.md)
- [Writing in other apps, talking, and the drop shelf](docs/OUTSIDE.md)
- [Tidying files](docs/FILES.md)
- [Calendar, Reminders and Notes](docs/CONNECTORS.md)
- [The water counter](docs/WATER.md)
- [Privacy](https://www.tarndesk.com/privacy)

## About

The goal is private AI for everyone. Open models are already good enough for everyday work, and they keep getting better. What has been missing is an app that makes them as easy to use as the cloud ones. Tarn is an attempt at that: nothing to configure, your data stays on your Mac, and none of it trains anyone's model.

Tarn is a native SwiftUI app. It runs models with [llama.cpp](https://github.com/ggml-org/llama.cpp).

## Contributing

Ideas, issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) covers building Tarn from source and running the tests.

## License

MIT, see [LICENSE](LICENSE). Bundled and downloaded components keep their own licenses; see [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md).
