<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Silbo icon">
</p>

<h1 align="center">Silbo</h1>

<p align="center">
  <b>Private, on-device dictation for macOS that barely touches your RAM.</b><br>
  Hold a shortcut, speak, release: the text is pasted wherever your cursor is.<br>
  Three speech models, up to 78 languages, under 30 MB while it waits.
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

Most dictation apps send your voice to a server or keep a big model in memory all day. Silbo does neither:
it transcribes on your Mac and only loads the speech model while you dictate.

- 🔒 **Private**: your audio never leaves your Mac. No account, no analytics.
- 🪶 **Light**: 16 MB at launch, under 30 MB after use.
- ⚡ **Fast**: 12 seconds of speech become text in 0.1–0.2 s.
- 🧠 **Three models**: Apple's, TinyASR or Whistle. [Compare them](#models).
- 🌍 **Up to 78 languages**, with accents and punctuation.
- ✨ **Clean text**: drops the "um"s and fixes "on Tuesday, no, Wednesday".

## Features

| | |
|---|---|
| **Hold or toggle** | Hold `⌃⌥space` while you talk, or press once to start and again to stop. `esc` cancels. Up to 15 minutes. |
| **Works in any app** | Pastes at the cursor and restores your clipboard, or types through Accessibility instead. |
| **Cleanup** | *Basic* removes fillers and repeats. *With AI* also fixes self-corrections and punctuation with Apple Intelligence, on device (macOS 26+). |
| **Vocabulary** | Replacements (`silvo -> Silbo`, `my email -> me@example.com`) work with every model. The list of names and jargon works with Whistle and [some languages](#models) of Apple's. |
| **Transcribe files** | Drop audio or video on the menu bar icon. You get timestamped paragraphs to copy or save. Speakers are not told apart. |
| **Read aloud** | Select text and press `fn⌃space` to hear it with the system voices. |
| **Recent dictations** | The last 20 are in the menu, kept in memory only. |
| **Updates** | Signed, with [Sparkle](https://sparkle-project.org) or `brew upgrade`. The daily check can be turned off; besides it, Silbo only connects to download models. |

## Models

| | Apple | TinyASR | Whistle |
|---|---|---|---|
| **Best for** | macOS 26 or later | older macOS, more languages | the least memory |
| Word error rate, Spanish | **4.5%** | 5.2% | 9.0% |
| Speed (× real time) | 51× | **97×** | 64× |
| Peak memory, 12 s of audio | 59 MB + 161 MB Neural Engine | 91 MB | **42 MB** |
| Languages | 44 | **78** | 7 |
| Download | by macOS, once per language | 30–40 MB per group of languages | none, 17 MB built in |
| Needs | macOS 26 | macOS 14 | macOS 14 |
| Uses your word list | only in some languages | no | yes |

Apple's is the default on macOS 26. Switch from the menu bar or Settings.

- **Apple and TinyASR are practically tied in Spanish**, so try both. In
  [its authors' benchmarks](https://dkaraush.github.io/tinyasr/benchmark.html) TinyASR beats Apple in Russian,
  Ukrainian, Arabic, Hindi and Turkish, among others.
- **Only in TinyASR**: Persian, Bulgarian, Serbian, Georgian, Armenian, Kazakh and more.
- **Whistle** covers Spanish, English, German, French, Italian, Dutch and Polish.
- **Word list with Apple**: used in Catalan, Dutch, Polish, Thai and the other languages that go through its
  DictationTranscriber; ignored in Spanish, English, French and the rest of SpeechTranscriber's.

<details>
<summary>How it was measured</summary>

Through Silbo's own engine on an M3 Pro (macOS 27.2), with the same 67 recordings (13 minutes) of the Spanish test
set of [FLEURS](https://huggingface.co/datasets/google/fleurs), ignoring case and punctuation. It's a small sample of
read speech, on a Mac that was also doing other work: take the speeds as relative.

</details>

## Memory

**Waiting**, which is most of the day, Silbo takes 16 MB just opened and 27 MB after 80 minutes with some dictations.
**Dictating**, compared with other local apps:

| App | Model | Just opened | Peak, 10 s of speech |
|---|---|---|---|
| **Silbo** | Whistle | **16 MB** | **73 MB** |
| **Silbo** | Apple | **16 MB** | 88 MB |
| **Silbo** | TinyASR | **16 MB** | 119 MB |
| [Hex](https://github.com/anomalyco/hex) 3.7 | Parakeet unified EN 0.6B | 175 MB | 346 MB |
| [Handy](https://github.com/cjpais/Handy) 0.10.3 | Cohere Transcribe 2.0 nano | 144 MB | 422 MB |
| [VoiceInk](https://github.com/Beingpax/VoiceInk) 2.30 | Parakeet Ultra (FluidAudio) | 90 MB | 724 MB |

They are all good apps, and some ship bigger models.

<details>
<summary>How it was measured, and memory by length of audio</summary>

On an M3 Pro (18 GB, macOS 27.2). Memory is `phys_footprint`, what Activity Monitor shows, summed over each app's
processes. The other apps were measured while dictating a 10-second Spanish sentence, with the local model each
offered during setup. Silbo's peak is an upper bound: the highest the menu bar app reached in use (34 MB) plus the
engine's peak with a 10-second recording and, with Apple's model, macOS's speech service, where that model runs.

Neural Engine memory is not included for any app, because macOS accounts for it separately. With Apple's model it is
161 MB while transcribing.

What the engine alone adds, median of 3 runs with the same Spanish recordings (Silbo cuts long dictations at pauses,
at 25 s at most):

| Peak while transcribing | Apple | TinyASR | Whistle |
|---|---|---|---|
| Engine started, before any audio | 2 MB | 59 MB | 21 MB |
| 6 s of audio | 53 MB | 75 MB | 36 MB |
| 12 s of audio | 59 MB | 91 MB | 42 MB |
| 25 s of audio | 67 MB | 102 MB | 53 MB |

</details>

## Install

Requires an Apple Silicon Mac. Tested on macOS 27; older versions (from macOS 14) may work but are untested.

**Download**: get the DMG from the [latest release](https://github.com/gotzonza/silbo/releases/latest) and drag Silbo
to Applications. It's signed and notarized by Apple, and updates itself.

**Homebrew**:

```sh
brew tap gotzonza/silbo https://github.com/gotzonza/silbo
brew trust --cask gotzonza/silbo/silbo
brew install --cask silbo
```

**From source** (needs Xcode 26 or its Command Line Tools), or ask Claude Code to *"Install https://github.com/gotzonza/silbo"*:

```sh
git clone https://github.com/gotzonza/silbo.git && cd silbo && ./install.sh
```

On first use macOS asks for **Microphone** access (to record) and **Accessibility** access (to paste).

## How it works

```
┌──────────────────────────┐   stdin: PCM 16 kHz    ┌──────────────────────────┐
│ Silbo (menu bar, AppKit) │ ─────────────────────▶ │ silbo-engine             │
│ hotkey · mic · overlay   │ ◀───────────────────── │ Apple, TinyASR or        │
│ paste                    │   stdout: JSON text    │ Whistle · exits on idle  │
└──────────────────────────┘                        └──────────────────────────┘
```

- **A separate engine**: the menu bar app never loads a speech or language model. The engine starts when you begin
  speaking, so there is no cold start, and exits after 3 idle minutes (you can keep it loaded in Settings).
- **Long dictations** are cut at pauses and transcribed while you speak. Releasing the shortcut only finishes the last
  few seconds.
- **TinyASR downloads** come from Hugging Face, are checked with SHA-256 and live in
  `~/Library/Application Support/Silbo`. Spanish, English, Italian and Portuguese share one.
- **Logs** have timings and errors, never your text. [How to read them](CONTRIBUTING.md#reporting-bugs).

## Contributing

Issues and pull requests are welcome. [CONTRIBUTING.md](CONTRIBUTING.md) has the build steps, the project layout and
how releases are made.

## Credits

Speech recognition by Apple's SpeechAnalyzer framework, by [TinyASR](https://github.com/dkaraush/tinyasr)
(Telegram, Apache 2.0; it uses [Silero VAD](https://github.com/snakers4/silero-vad), MIT), and by [Whistle](https://huggingface.co/Cactus-Compute/whistle) and the
[Cactus](https://huggingface.co/Cactus-Compute/cactus) runtime by Cactus Compute (Apache 2.0). Updates by
[Sparkle](https://sparkle-project.org) (MIT).

## License

Silbo is released under the [MIT License](LICENSE). The bundled Cactus and TinyASR runtimes
(`vendor/cactus`, `vendor/tinyasr`) and the Whistle model keep their own Apache 2.0 license, and Sparkle its MIT license.
