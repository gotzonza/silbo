# Contributing to Silbo

Thanks for helping! Bug reports, ideas and pull requests are all welcome.

## Ground rules

Silbo's whole point is to stay small and private. Changes are easiest to accept when they keep it that way:

- **Nothing leaves the Mac.** No network calls besides the update check (Sparkle) and the one-time model
  downloads. No analytics, no accounts.
- **~15 MB idle.** The menu bar app must not link a speech or language model runtime. Anything heavy
  belongs in `silbo-engine`, which only runs while you dictate. Check *Memory* in the menu before and
  after your change.
- **AppKit, not SwiftUI**, in the menu bar app (SwiftUI adds memory at launch).
- **Never log what the user says.** Log timings, sizes and errors with `Log.dictation` / `Log.engine`.

## Getting started

Requirements: an Apple Silicon Mac and Xcode 26 or later (the macOS 26 SDK is needed for Apple's speech
model and Foundation Models).

```sh
git clone https://github.com/gotzonza/silbo.git && cd silbo
./scripts/fetch-cactus.sh     # Cactus runtime (libcactus.a), checksum verified
swift build                   # all targets
swift test                    # unit tests (SilboCore)
./scripts/build-app.sh        # build/Silbo.app (needs models/whistle.cact: run ./install.sh once)
```

Sign with a stable certificate (`SIGN_ID=<hash> ./scripts/build-app.sh`, or just have an "Apple
Development" certificate in the keychain) so macOS keeps the Accessibility permission across rebuilds.

## Where things live

| Path | What |
|---|---|
| `Sources/Silbo` | Menu bar app (AppKit): hotkey, recorder, overlay, paster, settings, updates |
| `Sources/SilboCore` | Pure logic with no AppKit: text cleanup, segmentation at pauses, vocabulary and replacements, history. Covered by tests. |
| `Sources/silbo-engine` | Helper process: Whistle or Apple's SpeechAnalyzer, plus AI cleanup. Wire protocol at the top of `main.swift`. |
| `Tests/SilboCoreTests` | Swift Testing suites |

If you add logic that can be tested without a microphone or a window, put it in `SilboCore` and add tests.

## Pull requests

- Keep them focused: one change per PR.
- Code, comments, logs and commit messages in English.
- User-facing strings go through `L("English text")`; add the key to every `Resources/*.lproj/Localizable.strings`
  (an English copy is fine if you don't speak the language, a maintainer will translate it).
- Make sure `swift build` and `swift test` pass. CI runs both on every PR.
- Describe how you tested it: model, language, and the apps you pasted into.

## Reporting bugs

Use the bug report template. The most useful thing you can attach is the log, which never includes your
dictated text:

```sh
/usr/bin/log show --last 10m --predicate 'subsystem == "dev.silbo.Silbo"' --info
```
