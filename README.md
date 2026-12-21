<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Silbo icon">
</p>

<h1 align="center">Silbo</h1>

<p align="center">
  <b>Private, on-device dictation for macOS that barely touches your RAM.</b><br>
  Hold a shortcut, speak, release: the text is pasted wherever your cursor is.<br>
  ~15 MB idle. The speech model only takes memory while you dictate.
</p>

<p align="center">
  <img alt="Tested on macOS 27" src="https://img.shields.io/badge/tested%20on-macOS%2027-black?logo=apple">
  <a href="https://github.com/gotzonza/silbo/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/gotzonza/silbo/actions/workflows/ci.yml/badge.svg"></a>
  <img alt="Swift 6 toolchain" src="https://img.shields.io/badge/Swift%206-toolchain-F05138?logo=swift&logoColor=white">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-555">
  <img alt="On-device" src="https://img.shields.io/badge/audio-never%20leaves%20your%20Mac-2ea44f">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

<p align="center"><img src="docs/demo.gif" width="720" alt="Dictating with Silbo: the pill listens, then the text is pasted"></p>

---

## Why

Most dictation apps either send your voice to a server or keep a big model loaded in memory all day.
Silbo transcribes locally with Apple's own speech model (SpeechAnalyzer, macOS 26+) or with
[Whistle](https://huggingface.co/Cactus-Compute/whistle) (Cactus Compute), and only keeps the engine in
memory while you actually use it.

- **100% local**: audio is transcribed on your Mac and never sent anywhere.
- **Two models**: Apple's SpeechTranscriber (default on macOS 26+, much more accurate) or Whistle (17 MB). Switch from the menu bar or Settings.
- **Tiny footprint**: ~15 MB idle. The speech engine is a separate process that starts when you begin
  speaking and shuts down after a few idle minutes.
- **Fast**: 7 s of Spanish speech transcribed in ~0.3 s (Apple) or ~0.1 s (Whistle) on Apple Silicon,
  with accents and punctuation.
- **Works everywhere**: the text is pasted into whatever app is focused. The clipboard is restored
  afterwards and marked so clipboard managers don't record it. Optionally, Silbo types the text through
  Accessibility instead and leaves the clipboard alone (falling back to a paste in apps that don't
  support it).
- **Your vocabulary**: list names, brands and jargon the model should recognize, and add replacements
  for words it keeps getting wrong or shortcuts to expand (`silvo -> Silbo`, `my email -> me@example.com`).
  Settings › Vocabulary. Replacements work with every model; the word list biases Whistle and the
  languages Apple transcribes with DictationTranscriber (Catalan, Dutch, Polish, Thai…), while Apple's
  SpeechTranscriber (Spanish, English, French…) currently ignores it.
- **Recent dictations**: the last 20 are a click away in the menu, in case a paste didn't land. They
  live in memory only and are gone when Silbo quits.
- **Cleanup**: *Basic* removes filler words (eh, um…) and accidental repeats instantly. *With AI*
  also drops self-corrections ("on Tuesday, no, Wednesday" → "on Wednesday") and fixes punctuation with
  Apple Intelligence's on-device model (Foundation Models, macOS 26+). If that model isn't available it
  falls back to Basic. With AI is the default; it can be set to Basic or Off.
- **Hold or toggle**: hold the shortcut while you talk, or press once to start and again to stop. `esc` cancels.
  Dictations can last up to 15 minutes.
- **Live feedback**: a floating pill with sound bars that move as you speak.
- **44 languages with Apple's model** (Spanish, English, Catalan, Thai, Arabic, Japanese, Chinese, Hindi…);
  Whistle covers Spanish, English, German, French, Italian, Dutch and Polish.
- **Automatic updates** with [Sparkle](https://sparkle-project.org), signed with EdDSA, or with `brew upgrade`.
  Once a day a `curl` subprocess reads the release feed; Sparkle itself is only loaded when there is a new
  version, so it costs no memory while idle. It's the only network request Silbo makes besides the
  one-time model downloads, and it can be turned off in Settings.
- **Transcribe files**: drop an audio or video file (m4a, mp3, wav, mp4, mov…) on the menu bar icon, or use
  *Transcribe Audio File…* in the menu or Finder › Open With › Silbo. Any length, any supported language:
  you get one paragraph per pause with its timestamp, ready to copy or save as .txt. Conversations work
  too, but speakers are not told apart. With Apple's model 6 minutes of audio take about 8 seconds, and
  the file is read in pieces, never loaded whole into memory.

## How it works

```
┌──────────────────────────┐   stdin: PCM 16 kHz    ┌──────────────────────────┐
│ Silbo (menu bar, AppKit) │ ─────────────────────▶ │ silbo-engine             │
│ hotkey · mic · overlay   │ ◀───────────────────── │ Apple (--apple) or       │
│ paste · ~15 MB           │   stdout: JSON text    │ Whistle · exits on idle  │
└──────────────────────────┘                        └──────────────────────────┘
```

- The menu bar app does not link any speech runtime; it only talks to the helper process.
- Settings and the first-launch onboarding open in their own short-lived process (the same app started
  with `--ui`): SwiftUI keeps about 20 MB around after its window closes, so it gets a process that
  exits with the window and the menu bar app never grows.
- With Apple's model the helper is a thin bridge (~6 MB): the model itself runs in macOS's speech service
  (`localspeechrecognition`, shared with system dictation), which loads it on demand and frees it
  afterwards. The first dictation in each language downloads the model once (it can take a minute).
  Languages SpeechTranscriber doesn't cover (Dutch, Polish, Catalan, Thai, Arabic, Russian…) use Apple's
  DictationTranscriber instead.
- AI cleanup also runs in the helper (a `clean` request carrying text instead of audio), so the menu bar
  app never loads a language model either.
- The engine starts loading the model while you are still speaking, so there is no cold-start wait.
- It exits after 3 minutes without use (or never, with *Keep the model always loaded* in Settings), or as
  soon as the app quits: it dies when its stdin closes, so no orphan processes are left behind.
- Long dictations are cut at pauses and transcribed while you speak, so releasing the shortcut only has
  to finish the last few seconds. A recording can last up to 15 minutes; the pill counts down the last
  two, and at the limit it stops and transcribes. AI cleanup works in chunks of about 1,500 characters
  to fit the on-device model's context.

### Logs

Silbo logs each dictation (segments, timings, retries, engine restarts; never the text itself) to the
unified log:

```sh
/usr/bin/log show --last 30m --predicate 'subsystem == "dev.silbo.Silbo"' --info
```

### Memory

Whistle (M-series, Cactus runtime 4.2.2, 2 threads, 8 s of audio):

| Stage | Footprint | RSS |
|---|---|---|
| Empty process | 1.7 MB | 5.5 MB |
| Model loaded | 21 MB | 42 MB |
| While transcribing (peak) | 38 MB | 59 MB |

Apple (macOS 27, 7 s of audio): helper ~6 MB footprint (18 MB RSS); the system speech service peaks at
~30 MB RSS while transcribing and drops back to ~2 MB right after.

#### Compared with other local dictation apps

Measured on an M3 Pro (18 GB, macOS 27.2) with the local model each app offered during setup, after a fresh launch
and while dictating the same 10-second Spanish sentence. Memory is `phys_footprint` (what Activity
Monitor shows as Memory), summed over each app's own processes and helpers.

| App | Model | Idle | Peak while dictating |
|---|---|---|---|
| **Silbo** 0.1 | Apple SpeechTranscriber | **15 MB** | **30 MB** (+26 MB in macOS's shared speech service) |
| [VoiceInk](https://github.com/Beingpax/VoiceInk) 2.30 | Parakeet Ultra (FluidAudio) | 90 MB | 724 MB |
| [Handy](https://github.com/cjpais/Handy) 0.10.3 | Cohere Transcribe 2.0 nano | 144 MB (94 MB of it WebKit) | 422 MB |
| [Hex](https://github.com/anomalyco/hex) 3.7 | Parakeet unified EN 0.6B | 175 MB | 346 MB |

They are all good apps and some ship bigger, more accurate models; the point is what each one costs
while you are *not* dictating, which is most of the day.

## Install

Requires an Apple Silicon Mac. Tested on macOS 27; older versions (from macOS 14) may work but are untested.

### Download

Get **Silbo-x.y.z.dmg** from the [latest release](https://github.com/gotzonza/silbo/releases/latest),
open it and drag Silbo to Applications. The app is signed and notarized by Apple, and updates itself.

### Homebrew

```sh
brew tap gotzonza/silbo https://github.com/gotzonza/silbo
brew install --cask silbo
```

### With Claude Code

Ask it: *"Install https://github.com/gotzonza/silbo"*. It will clone the repo and run `./install.sh`.

### From source

Needs Swift 6: Xcode, or just the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/gotzonza/silbo.git && cd silbo && ./install.sh
```

The script downloads the Whistle model (17 MB) and the Cactus runtime (2.3 MB), both checksum verified,
builds the app, copies it to `/Applications` and opens it. Run it again to update.

On first use macOS asks for **Microphone** access (to record) and **Accessibility** access (to paste).

### Development

```sh
./scripts/build-app.sh            # build only -> build/Silbo.app
SIGN_ID=<certificate hash> ./scripts/build-app.sh
swift test                        # unit tests
```

Signing with a stable certificate (the script picks your first "Apple Development" one) keeps the
Accessibility permission across rebuilds; without one it signs ad hoc and you'll need to grant it again.

To publish a release (Developer ID signing, notarization, DMG, Sparkle appcast and GitHub release), bump
`CFBundleShortVersionString` and `CFBundleVersion` in `Resources/Info.plist` and run `./scripts/release.sh`,
then commit the updated `Casks/silbo.rb`. The script header lists the one-time setup.

To try the model without the app:

```sh
./scripts/fetch-cactus.sh && swift build -c release
.build/release/silbo-probe models/whistle.cact audio.wav es
```

## Project layout

| Path | What |
|---|---|
| `Sources/Silbo` | Menu bar app: hotkey, recorder, overlay, paster, updates |
| `Sources/Silbo/UI` | Settings and onboarding (SwiftUI), run in a separate short-lived process |
| `Sources/SilboCore` | Pure logic shared with the tests: text cleanup, segmentation, vocabulary, replacements, history |
| `Sources/silbo-engine` | Helper process that transcribes over stdin/stdout with Whistle or, with `--apple`, Apple's SpeechAnalyzer (`Apple.swift`) |
| `Sources/silbo-probe` | CLI to measure memory and transcribe a WAV file |
| `Sources/CCactus` | Minimal C bridge to `libcactus` |
| `vendor/cactus` | Cactus 4.2.2 header and license; `libcactus.a` is downloaded by `scripts/fetch-cactus.sh` |
| `Tests/SilboCoreTests` | Unit tests (Swift Testing) |
| `Casks/silbo.rb` | Homebrew cask (this repo is also a tap) |
| `install.sh` | One-step install: model download, build, copy to /Applications |
| `scripts/` | App bundle build, release (notarized DMG) and icon generator |

## Contributing

Issues and pull requests are welcome: see [CONTRIBUTING.md](CONTRIBUTING.md).

## Credits

Speech recognition by Apple's SpeechAnalyzer framework, and by [Whistle](https://huggingface.co/Cactus-Compute/whistle) and the
[Cactus](https://huggingface.co/Cactus-Compute/cactus) runtime by Cactus Compute (Apache 2.0). Updates by
[Sparkle](https://sparkle-project.org) (MIT).

## License

Silbo is released under the [MIT License](LICENSE). The bundled Cactus runtime (`vendor/cactus`) and the
Whistle model keep their own Apache 2.0 license, and Sparkle its MIT license.
