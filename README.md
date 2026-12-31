

<div align="center">
  <img alt="NixieTube" src="assets/icon/nixietube.png" width="200">
  <br>
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="assets/icon/NixieTube-white.svg">
    <source media="(prefers-color-scheme: light)" srcset="assets/icon/NixieTube-black.svg">
    <img alt="NixieTube" src="assets/icon/NixieTube-black.svg" height="40">
  </picture>

  <br>
  <p>A Material 3 Expressive YouTube Music client for desktop and mobile.</p>

  [![Flutter](https://img.shields.io/badge/Flutter-Dart-02569B?logo=flutter&logoColor=white)](https://flutter.dev)
  [![Design](https://img.shields.io/badge/UI-Material%203%20Expressive-6750A4)](#expressive-design--theming)
  [![Platforms](https://img.shields.io/badge/Platforms-Linux%20%7C%20Android-2E7D32)](#installation)
  [![Releases](https://img.shields.io/github/v/release/TheTinkerersHaven/NixieTube?label=Release)](https://github.com/TheTinkerersHaven/NixieTube/releases)

  <!-- Replace with actual screenshots once captured -->
  <!-- ![NixieTube Showcase](docs/screenshots/hero.png) -->
</div>

NixieTube is a native YouTube Music client built with Flutter and **Material 3 Expressive**. Designed to feel equally at home on a Linux desktop and in one hand on mobile, it pairs direct InnerTube streaming with deep desktop integrations, live cover-art theming, synced lyrics, and scrobbling—without wrapping a browser tab.

## Highlights

### Playback, Offline & Library
- **Direct InnerTube Integration:** Stream music over HLS (with progressive fallback), browse home/explore rails, view artist pages with press-kit wordmarks, search with server-side filters and audio-only preference, and manage your YouTube Music library, playlists, and subscriptions.
- **Gapless Playback & Caching:** Plays upcoming tracks seamlessly with configurable audio quality ceilings (`Auto`, `High`, `Balanced`, `Data saver`), on-disk queue-ahead caching, and an optional output trim.
- **Loudness Normalization:** Asymmetric gain pipeline that brings loud masters down (up to -12 dB) and lifts quiet ones (up to +6 dB via `AndroidLoudnessEnhancer` on Android and mpv headroom on desktop) without lowering tracks that lack loudness data.
- **Offline Downloads & Mode:** Save songs (along with their lyrics) for offline listening, manage stored downloads in **Settings → Offline**, and switch into offline mode automatically or manually to browse and play your downloaded library without a connection.
- **History, Ratings & Deep Links:** Reports watchtime beacons (toggleable) so plays appear in your YouTube history, syncs like/dislike ratings in real time, and opens `music.youtube.com`, `youtube.com`, and `youtu.be` watch/playlist links directly on Android.
- **Queue, Radio & Sleep Timer:** Drag-and-drop queue reordering, one-tap **Radio** / **Artist Mix** generation, autoplay, and a sleep timer (15, 30, 45, or 60 minutes, end of track, or end of queue).

### Expressive Design, Canvases & Lyrics
- **Material 3 Expressive UI:** Built with M3E components, morphing loading indicators, skeleton placeholders, non-invasive background syncing indicators, and adaptive layouts spanning wide desktop panes and smoky blurred mobile bottom sheets.
- **Spotify Canvases (Linux & Android):** Connect Spotify in **Settings → Accounts** to play looping vertical Canvas videos in Now Playing—behind the stage on mobile, or in the left column on desktop with track identity and accent synced to the bottom player bar—complete with adaptive scrims, smoked glass controls, visibility-aware auto-pause, and an instant toggle in the overflow menu.
- **Live Palette Backdrops & Theming:** Extracts ambient washes from the active cover art or Canvas, follows your system accent color (XDG Desktop Portal / GTK on Linux, Material You on Android), or builds a scheme from a custom seed with per-role overrides (`Primary`, `Secondary`, `Tertiary`, `Surface`).
- **Word-by-Word & Duet Lyrics:** Pulls from six providers (`Better Lyrics`, `Unison`, `LyricsPlus`, `KuGou`, `LRCLIB`, and `YouTube Music`), ranks word-synced and duet-attributed lyrics first, draws animated instrumental passage squiggles, shows per-provider fetch progress, supports free scrolling with a floating **Follow** pill, and offers a fullscreen lyrics view.
- **Rich Song & Album Info:** Expressive Song card (mobile bottom sheet / desktop dialog) and Info views combining MusicBrainz, Wikipedia, TheAudioDB, and Deezer metadata, genre chips, and cached YouTube stats.

### Desktop, Mobile & Social Integrations
- **MPRIS Media Controls & System Tray (Linux):** Exposes playback state, metadata, and media keys over D-Bus (`playerctl`, desktop widgets, hardware keys) and stays alive in the system tray.
- **Media Session & Resumption (Android):** Lock-screen/Bluetooth transport controls with a like button and Quick Settings playback resumption after the app is closed.
- **Discord Rich Presence:** Displays what you are listening to with customizable status text, pause-hide timeout, and optional custom Application ID.
- **Last.fm & ListenBrainz Scrobbling:** Built-in browser-approval auth for Last.fm (with optional custom API keys) and secure token storage for ListenBrainz.

### Accessibility, Debug & Updates
- **Accessibility & Haptics:** Includes **High Contrast**, **Reduce Motion**, **Underline Links**, and native Android **Haptics** toggles.
- **Debug Tools:** In-app diagnostics summary, verbose console/logcat logging toggle, log viewer, and targeted cache/session resets under **Settings → Debug**.
- **In-App Updater:** Checks GitHub Releases automatically, installs AppImage updates atomically on Linux, and downloads/launches ABI-matched APK updates on Android.

## Authentication

All credentials and tokens (YouTube Music cookies, Spotify `sp_dc`, Last.fm session keys, and ListenBrainz tokens) are stored locally in your platform secret store (`libsecret` / keyring on Linux, keystore on Android) and managed from **Settings → Accounts**.

- **YouTube Music:** Requires an authenticated session cookie paired with `SAPISIDHASH` (standard OAuth tokens cannot access playback streams or watchtime history). Sign in via the **built-in browser** (Linux & Android) or **manual cookie import** (all platforms).
- **Spotify (optional, for Canvases):** Sign in via the built-in Spotify login view; NixieTube queries Spotify's Web Player Pathfinder v2 JSON API (`operationName: "canvas"`) directly.

## Installation

### Prebuilt Releases
Download the latest Linux `AppImage` or ABI-split Android `APK` from the [**GitHub Releases**](https://github.com/TheTinkerersHaven/NixieTube/releases) page.

```bash
chmod +x NixieTube-*.AppImage
./NixieTube-*.AppImage
```

### Building from Source

Ensure you have the [Flutter SDK](https://docs.flutter.dev/get-started/install) and platform toolchains installed. On Linux (Debian/Ubuntu), install the native build dependencies:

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

# Or build a release bundle / split APKs
./nixie build linux
./nixie build android
```

Helper commands live in `./nixie`:

```bash
./nixie check [lint|format]   # formatting, analyzer, linter, dependency check
./nixie format                # format Dart sources
./nixie test                  # run test suite
./nixie build <db|linux|android>
./nixie dev <linux|android>
```

> [!IMPORTANT]
> **Required before building for Android.**
> The Discord Social SDK is proprietary and can't be committed to this repo, so each developer needs their own copy of `discord_partner_sdk.aar`. Sign in to the [Discord Developer Portal](https://discord.com/developers/applications), open your application (make one if you don't have any), go to **Games → Social SDK → Downloads**, select the latest version, and download `DiscordSocialSdk-<version>.zip`. Unzip it and copy `discord_social_sdk/lib/release/discord_partner_sdk.aar` from the archive into this project at `android/app/libs/discord_partner_sdk.aar` (create the `libs` folder if it doesn't exist):
>
> ```bash
> mkdir -p android/app/libs
> unzip -o DiscordSocialSdk-<version>.zip 'discord_social_sdk/lib/release/discord_partner_sdk.aar' -d /tmp/discord_sdk
> cp /tmp/discord_sdk/discord_social_sdk/lib/release/discord_partner_sdk.aar android/app/libs/
> ```
>
> The path `android/app/libs/` is already gitignored — please don't force-add the AAR, and don't share it publicly. If the file is missing, the Gradle build fails with a clear error; you can also run `tool/setup_sdk.sh` (if present) to fetch/place it automatically.

#### Signing release APKs

Release APKs are signed with a single keystore. Create it once and keep it outside the repository:

```bash
mkdir -p ~/.android/keys
keytool -genkeypair -v -keystore ~/.android/keys/nixietube-release.jks \
  -alias nixietube -keyalg RSA -keysize 4096 -validity 10000 \
  -dname "CN=NixieTube"
```

Then put the four keys Flutter reads in `android/key.properties` (gitignored; `storeFile` is absolute or relative to `android/`):

```properties
storeFile=/home/you/.android/keys/nixietube-release.jks
storePassword=...
keyAlias=nixietube
keyPassword=...
```

`flutter build apk --release` signs with it; `keyPassword` may be left out when it matches `storePassword`. Without the file the release build keeps the debug key, so `flutter run --release` still works on a fresh clone. CI takes the same material from the `ANDROID_KEYSTORE_BASE64`, `ANDROID_KEYSTORE_PASSWORD`, `ANDROID_KEY_ALIAS` and `ANDROID_KEY_PASSWORD` repository secrets, and a tagged release refuses to build without them rather than publish debug-signed APKs.

## Tech Stack

| Layer | Technology |
| :--- | :--- |
| **Framework** | Flutter & Dart |
| **Design System** | Material 3 Expressive (`m3e_core`, `material_ui`) |
| **State Management** | Riverpod 3 (`flutter_riverpod`) with domain-scoped snapshots & `RepaintBoundary` isolation |
| **Audio & Video** | `just_audio`, `media_kit` (`mpv`), `video_player_media_kit` (HLS + Spotify Canvases) |
| **Storage & Security** | Drift (SQLite) local metadata cache, disk artwork/audio caches, `flutter_secure_storage` |
| **Desktop / System** | Linux D-Bus (`MPRIS`), XDG Portal / GTK accent detection, Discord IPC, Android Media3 session & haptics |
| **APIs & Metadata** | InnerTube API, Spotify Web Player Pathfinder v2 JSON API, Last.fm, ListenBrainz, MusicBrainz, Wikipedia, TheAudioDB, Deezer |

---

<div align="center">

Made with ♥ by **TheTinkerersHaven** :3

</div>