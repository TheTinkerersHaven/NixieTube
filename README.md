

<div align="center">
  <img alt="NixieTube" src="assets/icon/nixietube.png" width="167">
  <br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/icon/NixieTube-white.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/icon/NixieTube-black.svg">
    <img alt="NixieTube" src="assets/icon/NixieTube-black.svg" height="40">
  </picture>

  <br>
  <p>YouTube Music client for Linux and Android, built with Flutter and Material 3 Expressive.</p>

  [![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
  [![Design](https://img.shields.io/badge/UI-Material%203%20Expressive-6750A4)](#ui-canvases--lyrics)
  [![Platforms](https://img.shields.io/badge/Platforms-Linux%20%7C%20Android-2E7D32)](#installation)
  [![Releases](https://img.shields.io/github/v/release/TheTinkerersHaven/NixieTube?label=Release)](https://github.com/TheTinkerersHaven/NixieTube/releases)

  <!-- Replace with actual screenshots once captured -->
  <!-- ![NixieTube Showcase](docs/screenshots/hero.png) -->
</div>

NixieTube is a native YouTube Music client for Linux desktop and Android. It uses InnerTube directly instead of wrapping a browser tab.

## Features

### Playback & Library
- Streams audio over HLS (with progressive fallback) directly from InnerTube.
- Browse home/explore feeds, artist pages, albums, and playlists; search with filters and an audio-only option.
- Gapless playback with quality limits (`Auto`, `High`, `Balanced`, `Data saver`), queue-ahead disk caching, and optional output trim.
- Loudness normalization that lowers loud tracks (up to -12 dB) and boosts quiet ones (up to +6 dB via `AndroidLoudnessEnhancer` on Android and mpv headroom on desktop). Tracks without loudness metadata play as-is.
- Offline downloads (with lyrics) and an offline mode you can toggle in **Settings → Offline**.
- Optional watchtime reporting for YouTube history, like/dislike sync, and deep links for `music.youtube.com`, `youtube.com`, and `youtu.be` on Android.
- Queue reordering, Radio / Artist Mix generation, autoplay, and sleep timer (15/30/45/60 min, end of track, or end of queue).

### UI, Canvases & Lyrics
- Uses `m3e_core` components with different layouts for desktop panes and mobile bottom sheets.
- Optional **Spotify Canvases** in Now Playing (connect Spotify in **Settings → Accounts**): plays looping Canvas videos behind the phone stage or beside the panel on desktop, pauses when hidden/minimized, and can be toggled from the overflow menu.
- Adaptive colors from cover art or Canvas, system accent colors (XDG Portal / GTK on Linux, Material You on Android), or a custom seed with per-role overrides.
- Synced lyrics from `Better Lyrics`, `Unison`, `LyricsPlus`, `KuGou`, `LRCLIB`, and `YouTube Music` (prefers word-synced and duet lines), with free scrolling, a Follow pill, and a fullscreen view.
- Song and album info views pulling metadata from MusicBrainz, Wikipedia, TheAudioDB, and Deezer.

### System & Social Integrations
- **Linux:** MPRIS controls over D-Bus (`playerctl`, widgets, media keys) and system tray icon.
- **Android:** Lock-screen/Bluetooth controls with a like button and Quick Settings playback resumption after the app is closed.
- **Discord Rich Presence:** Customizable status text, pause timeout, and optional custom Application ID.
- **Last.fm & ListenBrainz:** Built-in browser auth for Last.fm (optional custom API keys) and token auth for ListenBrainz.

### Accessibility, Debug & Updates
- Toggles for high contrast, reduce motion, underline links, and Android haptics.
- **Settings → Debug** has diagnostics, verbose logging, an in-app log viewer, and per-cache resets.
- Checks GitHub Releases for updates and installs AppImages on Linux or ABI-matched APKs on Android.

## Authentication

Credentials (YouTube Music cookies, Spotify `sp_dc`, Last.fm session keys, ListenBrainz tokens) stay in the platform secret store (`libsecret` on Linux, keystore on Android) and are managed in **Settings → Accounts**.

- **YouTube Music:** Uses a session cookie with `SAPISIDHASH` (standard OAuth cannot access playback streams or watchtime). Sign in with the built-in browser or paste cookies manually.
- **Spotify (optional, for Canvases):** Sign in via the built-in login view. NixieTube queries Spotify's Web Player Pathfinder v2 API (`operationName: "canvas"`).

## Installation

### Prebuilt Releases
Download the Linux `AppImage` or Android `APK` for your ABI from [**GitHub Releases**](https://github.com/TheTinkerersHaven/NixieTube/releases).

```bash
chmod +x NixieTube-*.AppImage
./NixieTube-*.AppImage
```

### Build from Source

Install the [Flutter SDK](https://docs.flutter.dev/get-started/install) and platform toolchains. On Debian/Ubuntu:

```bash
sudo apt-get install -y clang cmake ninja-build pkg-config libgtk-3-dev liblzma-dev \
  libsecret-1-dev file libwebkit2gtk-4.1-dev libsoup-3.0-dev \
  libayatana-appindicator3-dev libmpv-dev libepoxy-dev
```

```bash
git clone https://github.com/TheTinkerersHaven/NixieTube.git
cd NixieTube

flutter pub get

# Run on Linux desktop
./nixie dev linux

# Build release artifacts
./nixie build linux
./nixie build android
```

Helper commands in `./nixie`:

```bash
./nixie check [lint|format]   # formatting, analyzer, linter, dependency check
./nixie format                # format Dart sources
./nixie test                  # run test suite
./nixie build <db|linux|android>
./nixie dev <linux|android>
```

> [!IMPORTANT]
> **Required before building for Android.**
> The Discord Social SDK cannot be committed to this repo, so you need your own copy of `discord_partner_sdk.aar`. In the [Discord Developer Portal](https://discord.com/developers/applications), open or create an application, go to **Games → Social SDK → Downloads**, download the latest `DiscordSocialSdk-<version>.zip`, and copy `discord_social_sdk/lib/release/discord_partner_sdk.aar` into `android/app/libs/discord_partner_sdk.aar`:
>
> ```bash
> mkdir -p android/app/libs
> unzip -o DiscordSocialSdk-<version>.zip 'discord_social_sdk/lib/release/discord_partner_sdk.aar' -d /tmp/discord_sdk
> cp /tmp/discord_sdk/discord_social_sdk/lib/release/discord_partner_sdk.aar android/app/libs/
> ```
>
> `android/app/libs/` is gitignored. Don't commit or share the AAR. If the file is missing, Gradle will fail (you can also run `tool/setup_sdk.sh` if present).

#### Release Signing

Create a keystore outside the repository:

```bash
mkdir -p ~/.android/keys
keytool -genkeypair -v -keystore ~/.android/keys/nixietube-release.jks \
  -alias nixietube -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "CN=NixieTube"
```

Add `android/key.properties` (gitignored; `storeFile` can be absolute or relative to `android/`):

```properties
storeFile=/home/you/.android/keys/nixietube-release.jks
storePassword=...
keyAlias=nixietube
keyPassword=...
```

If `keyPassword` matches `storePassword`, you can omit it. Without `key.properties`, release builds fall back to the debug key so `flutter run --release` still works. On CI, set `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS`, and `ANDROID_KEY_PASSWORD` as repository secrets; tagged releases fail if they are missing.

## Tech Stack

| Layer | Technology |
| :--- | :--- |
| Framework | Flutter & Dart |
| UI | Material 3 Expressive (`m3e_core`, `material_ui`) |
| State Management | Riverpod 3 (`flutter_riverpod`) |
| Audio & Video | `just_audio`, `media_kit` (`mpv`), `video_player_media_kit` |
| Storage & Security | Drift (SQLite), disk caches, `flutter_secure_storage` |
| System | Linux D-Bus (`MPRIS`), XDG Portal / GTK accent, Discord IPC, Android Media3 & haptics |
| APIs | InnerTube, Spotify Pathfinder v2, Last.fm, ListenBrainz, MusicBrainz, Wikipedia, TheAudioDB, Deezer |

---

<div align="center">

Made with ♥ by **TheTinkerersHaven** :3

</div>