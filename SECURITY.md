# Security

Tarn handles private things on your Mac: your chats, your files and what is on your screen. A way to expose any of them is a security problem, and reports are welcome.

## Reporting a vulnerability

Please report it privately instead of opening a public issue:

1. Open the [Security tab](https://github.com/Rishab87/tarn/security) of this repository.
2. Choose **Report a vulnerability**.
3. Say what the problem is, how to reproduce it, the version of Tarn and macOS you saw it on, and what it could expose.

You will be credited in the release notes once a fix is out, unless you would rather not be.

## Supported versions

Security fixes go into the latest release. Tarn updates itself, so that is the version most people run.

## What counts

- Chats, files, screen contents or memories leaving the Mac without the person agreeing to it.
- The local engine (`llama-server`, bound to 127.0.0.1 with a random key) being reachable from another machine, or usable without its key.
- A web page, file or connector making Tarn change something without asking first.
- The updater installing anything other than a signed Tarn release.
