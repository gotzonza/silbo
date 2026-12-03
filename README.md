<p align="center">
  <img src="Resources/AppIcon.png" width="128" alt="Silbo icon">
</p>

<h1 align="center">Silbo</h1>

<p align="center">
  <b>Private, on-device dictation for macOS that barely touches your RAM.</b><br>
  Hold a shortcut, speak, release: the text is pasted wherever your cursor is.
</p>

<p align="center">
  <img alt="macOS 14+" src="https://img.shields.io/badge/macOS-14%2B-black?logo=apple">
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-6-F05138?logo=swift&logoColor=white">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-555">
  <img alt="On-device" src="https://img.shields.io/badge/audio-never%20leaves%20your%20Mac-2ea44f">
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/license-MIT-blue"></a>
</p>

---

## Why

Most dictation apps either send your voice to a server or keep a big model loaded in memory all day.
Silbo runs [Whistle](https://huggingface.co/Cactus-Compute/whistle) (Cactus Compute) locally and only
keeps it in memory while you actually use it.

- **100% local**: audio is transcribed on your Mac and never sent anywhere.
- **Tiny footprint**: ~15 MB idle. The speech engine is a separate process (~37 MB) that starts when you
  begin speaking and shuts down after a few idle minutes.
- **Fast**: 8 s of Spanish speech transcribed in ~150 ms on Apple Silicon, with accents and punctuation.
- **Works everywhere**: the text is pasted into whatever app is focused.
- **Hold or toggle**: hold the shortcut while you talk, or press once to start and again to stop. `esc` cancels.
- **Live feedback**: a floating pill with sound bars that move as you speak.
- **7 languages**: Spanish, English, German, French, Italian, Dutch and Polish.

## How it works

```
┌──────────────────────────┐   stdin: PCM 16 kHz    ┌─────────────────────────┐
│ Silbo (menu bar, AppKit) │ ─────────────────────▶ │ silbo-engine (Whistle)  │
│ hotkey · mic · overlay   │ ◀───────────────────── │ loaded on demand        │
│ paste · ~15 MB           │   stdout: JSON text    │ ~37 MB · exits on idle  │
└──────────────────────────┘                        └─────────────────────────┘
```

- The menu bar app does not link the model runtime at all; it only talks to the helper process.
- The engine starts loading the model while you are still speaking, so there is no cold-start wait.
- It exits after 1 / 3 / 10 minutes without use (configurable), or as soon as the app quits: it dies
  when its stdin closes, so no orphan processes are left behind.

### Memory (M-series, Cactus runtime 4.2.2, 2 threads, 8 s of audio)

| Stage | Footprint | RSS |
|---|---|---|
| Empty process | 1.7 MB | 5.5 MB |
| Model loaded | 21 MB | 42 MB |
| While transcribing (peak) | 38 MB | 59 MB |

## Install

Requires an Apple Silicon Mac with macOS 14 or later.

### Download

Get **Silbo-x.y.z.dmg** from the [latest release](https://github.com/gotzonza/silbo/releases/latest),
open it and drag Silbo to Applications. The app is signed and notarized by Apple.

### With Claude Code

Ask it: *"Install https://github.com/gotzonza/silbo"*. It will clone the repo and run `./install.sh`.

### From source

Needs Swift 6: Xcode, or just the Command Line Tools (`xcode-select --install`).

```sh
git clone https://github.com/gotzonza/silbo.git && cd silbo && ./install.sh
```

The script downloads the model (17 MB, checksum verified), builds the app, copies it to
`/Applications` and opens it. Run it again to update.

On first use macOS asks for **Microphone** access (to record) and **Accessibility** access (to paste).

### Development

```sh
./scripts/build-app.sh            # build only -> build/Silbo.app
SIGN_ID=<certificate hash> ./scripts/build-app.sh
```

Signing with a stable certificate (the script picks your first "Apple Development" one) keeps the
Accessibility permission across rebuilds; without one it signs ad hoc and you'll need to grant it again.

To publish a release (Developer ID signing, notarization, DMG and GitHub release), bump
`CFBundleShortVersionString` in `Resources/Info.plist` and run `./scripts/release.sh`. The script header
lists the one-time setup.

To try the model without the app:

```sh
swift build -c release
.build/release/silbo-probe models/whistle.cact audio.wav es
```

## Project layout

| Path | What |
|---|---|
| `Sources/Silbo` | Menu bar app: hotkey, recorder, overlay, paster, settings |
| `Sources/silbo-engine` | Helper process that loads Whistle and transcribes over stdin/stdout |
| `Sources/silbo-probe` | CLI to measure memory and transcribe a WAV file |
| `Sources/CCactus` | Minimal C bridge to `libcactus` |
| `vendor/cactus` | `libcactus.a` 4.2.2 (macOS arm64) + header + license |
| `install.sh` | One-step install: model download, build, copy to /Applications |
| `scripts/` | App bundle build and icon generator |

## Credits

Speech recognition by [Whistle](https://huggingface.co/Cactus-Compute/whistle) and the
[Cactus](https://huggingface.co/Cactus-Compute/cactus) runtime by Cactus Compute (Apache 2.0).

## License

Silbo is released under the [MIT License](LICENSE). The bundled Cactus runtime (`vendor/cactus`) and the
Whistle model keep their own Apache 2.0 license.
