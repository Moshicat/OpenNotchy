# OpenNotchy

An open-source, native macOS 13+ Dynamic Island app built with SwiftUI and AppKit.

## Features

- **Notch Island, Floating Pill & System HUDs** (`IslandShell`): Hardware notch integration with automatic floating-pill fallback on non-notch Macs and external displays, 60 ms hover-peek, Liquid Glass styling, and volume/brightness/battery HUDs.
- **Media, Synced Lyrics, AirPods & SoundMixer** (`MediaAudioModule`): Apple Music, Spotify, and browser media controls, time-synced LRCLIB lyrics, CoreAudio output switching, AirPods battery HUD, and per-app SoundMixer volume & 3-band EQ (macOS 14.4+).
- **Productivity & Deep Work** (`ProductivityModule`): Pomodoro & custom countdown timers, Focus Mode indicator, IOKit Keep Awake (Caffeine), EventKit calendar & Reminders tasks, persistent Quick Notes, and Open-Meteo weather.
- **Developer & AI Tools** (`DevAIToolsModule`): Local CLI usage tracker for Claude Code, Codex, Cursor, and Copilot, local HTTP agent approval hooks, embedded Notch Terminal & port killer, and Mach system stats.
- **On-Device Face Unlock** (`FaceUnlockModule`): AVFoundation + Apple Vision face embedding & liveness verification with Keychain-backed storage.

## Running on Your Mac

Requirements: macOS 13 Ventura or later, Xcode 15+ (or Swift 5.9+ Command Line Tools).

```bash
git clone https://github.com/Moshicat/OpenNotchy.git
cd OpenNotchy
swift run OpenNotchy
```

To build a standalone `OpenNotchy.app` bundle you can drag into `/Applications`:

```bash
bash scripts/build-app.sh
open dist/OpenNotchy.app
```

## License

MIT License — see [LICENSE](LICENSE).
