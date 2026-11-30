# NixieTube — agent operating rules

## Project overview

NixieTube is a native Linux desktop client for YouTube Music, built with Flutter (Dart). It plays music, manages your library (playlists, liked songs, followed artists, recent activity), shows lyrics, scrobbles to Last.fm, exposes MPRIS / Discord Rich Presence, and lives in the system tray. Distributed as an AppImage.

- **Auth:** one browser-cookie session (InnerTube) covers playback, history, likes and the whole library. Credentials live in the platform secret store (libsecret / keyring), never in a plain-text file.
- **Audio:** `just_audio` + `media_kit` (mpv backend) on Linux.
- **UI:** M3E (`material_ui`, `m3e_core`) with Material 3 (`useMaterial3: true`), dynamic color, Google Sans Flex font.
- **Network:** all calls via a shared Dio client with timeouts; resolved stream URLs cached 5 minutes; artwork cached on disk.
- **Update:** checks GitHub releases at startup, shows a dismissable banner, installs a new AppImage atomically (`<exe>.new` → rename).

## Where things live

```
lib/
├── main.dart                  App entry point, services, tray, themed root
├── theme.dart                 YTM-red seed scheme, dynamic color, radii
├── core/
│   ├── artwork/artwork_store.dart   Disk-cached covers
│   ├── innertube/                   InnerTube client: auth, library, browse, search, radio, ratings, lyrics (providers + format parsers), stream resolve, pre-solved player scripts
│   ├── models/models.dart           Track, shelf, playlist, detail models
│   └── player/                      Queue, shuffle/repeat/radio, sleep timer, session persistence, engines
├── sys/
│   ├── updater.dart           GitHub release check + atomic AppImage replace
│   ├── browser_cookies.dart   One-click cookie import from browsers
│   ├── browser_login.dart     Cookie payload helpers
│   ├── cache_store.dart       On-disk JSON caches
│   ├── discord.dart           Discord Rich Presence
│   ├── http_client.dart       Shared Dio factory
│   ├── lastfm.dart            Last.fm auth + scrobbling
│   ├── mpris.dart             MPRIS D-Bus interface
│   ├── paths.dart             XDG config/cache directories
│   ├── secure_store.dart      Credential store (platform keystore)
│   ├── sys_config.dart        Settings store + credential migration
│   ├── tray_icon.dart         Dynamic tray icon renderer
│   └── tray_service.dart      Tray menu, show/hide, quit
├── ui/
│   ├── app.dart               Single-window shell (rail, overlays, banners)
│   ├── app_state.dart         Central ChangeNotifier: nav, library, ratings, pins, recents, login sessions, update state
│   ├── theme.dart             Seed schemes, dynamic color, radii
│   ├── screens/               Home, library, search, detail, Now Playing, settings, first-run setup
│   └── widgets/               Artwork tiles, rails, cards, player bar, seek slider, dialogs, lyrics list
```

Key symbols:
- `AppState` (`lib/ui/app_state.dart`) — the central `ChangeNotifier`. Most UI reads go through `context.select<AppState, ...>`; writes go through methods on the state.
- `Updater` (`lib/sys/updater.dart`) — `checkForUpdates()` hits the GitHub releases API; `applyUpdate()` downloads to `<exe>.new` and atomically renames.
- `UpdateInfo` — data class returned by `checkForUpdates()`, carries `version` and the download URL.

## Agent skills

Dart and Flutter skills are installed into `.agents/skills/`, which is
git-ignored:

```bash
dart run skills@ get          # refresh the skill catalog
dart run skills@ get --all    # install or update every skill in it
```

## Code style & conventions

- Keep resource usage minimal; verify via execution, not speculation.
- Check whether an existing dependency already implements a feature before hand-rolling it.
- Prefer `dart pub global run dartdoc` with 9.0.0 pinned for `dart doc`.

## Build, analyze, test

Before considering any work done:

```bash
flutter analyze          # must be clean (1 pre-existing info lint is OK)
flutter test             # all tests green
flutter build linux --release  # must succeed
```

- Bump the `+<num>` build in `pubspec.yaml` (`version: 0.4.1+N`) on every build; the build number must change whenever the binary changes so the version stays meaningful.
- When adding a user-facing feature, update `CHANGELOG.md` under `[Unreleased]` and bump the build number.

## Testing gotchas

- M3E buttons need `tapAt(getCenter(...))` in widget tests.
- Skeletonizer widget tests use bounded pumps — never `pumpAndSettle`.
- `testWidgets` fails on stray timers; the pending-timer check runs **before** `addTearDown`.
- Real `dart:io` futures never complete under `FakeAsync`; this suite uses real short delays in plain `test()` (no `fake_async`).
- `mockDio` builds on `newHttpClient()` so injected dios have no retry interceptor.
- A sandbox (a custom `SysConfig` path, as the tests use) must never touch the real keyring.
- `flutter test` rewrites `android/…/GeneratedPluginRegistrant.java` in *debug* form, which registers the `integration_test` dev dependency. A release build of the Android app then fails at `compileReleaseJavaWithJavac` with `package dev.flutter.plugins.integration_test does not exist`, because release variants leave dev-dependency plugins off the classpath. It is a stale generated file, not a code error: run `flutter build apk --release --config-only` (or `flutter clean`) to regenerate it before the build.

## Domain knowledge

- **Auth session:** cookie + SAPISIDHASH. `AuthSession.fromCookie(cookie)` parses it; `loginValid` is true when the saved cookie session still reads the library.
- **Seek bar:** `SeekSlider` owns the fraction it draws rather than reading the player every frame. A track change is signalled by `PlayerState.trackEpoch` (bumped once per song in `_update`), and starts a travel back to zero on the widget's own ticker (`_resetDuration`) along a cubic bezier (`_barCurve`, the same curve as the end-of-song sweep) — keeping `_lastFraction` on it so the end-of-song sweep does not mistake the travel for a jump. The bar keeps that slider mounted while a stream opens (it draws the loading squiggle in its own slot when there is nothing to show yet), because unmounting it on a skip threw the travel away. The player hides the outgoing track's tail itself: `_stalePositionFloorMs` records where the last song stopped and `_staleTail` publishes 0 for a read at or near it (± `staleTailSlackMs`, one poll), for at most `staleTailHideReads` reads. The cap is load-bearing: without it a skip two seconds into a song left a floor that every position the new song could reach sat inside, and the bar stayed at 0:00 for good.
- **Lyrics:** six providers sit behind one priority chain (`lyrics.providers`, a comma-separated order of `LyricsSource` names). `AppState._loadLyrics` walks them top to bottom and keeps the best answer by `_lyricsRank`: word-synced with two voices told apart beats word-synced without, which beats line-synced, which beats plain — the voices only count at the word tier, because a line-synced duet cannot mark who sings when — and the list order breaks ties — so a line-synced answer is shown at once and replaced if a provider below it can be sung, while the walk stops as soon as a word-synced one lands. Word timing arrives as TTML (`parseTtml`), LyricsPlus JSON (`parseLyricsPlusJson`), KuGou KRC (`decodeKrcContent`, base64 → `krc1` → 16-byte XOR → zlib) or LRCLIB's `lyricsfile` YAML (`parseLyricsFile`); every parser derives a line's text from its words, so the karaoke row measures exactly like the plain one. A line can carry `singer`/`singerName` (Apple's `ttm:agent`, LyricsPlus' `element.singer`); `withSingerNames` fills empty names from the track credits when the voice count matches the artist count, or from the title's `feat.` when two voices meet one credit and the smaller part is clearly a guest; `LyricsList` colours voices by id (Apple often ships unnamed agents) from the scheme's primary/secondary/tertiary and prints a name once per part. KuGou bodies carry a title row and a `Lyrics by：…` credit block; `withoutLeadingCredits` drops those leading rows only, so a sung line that opens with the same word survives. `lyricsCarryTiming` decides whether a list can be followed at all — two different stamps, or a single stamped row — because LyricsPlus answers an untimed record with `type: "None"` and a full `lyrics` array stamped 0 throughout, and reading those literally pins the highlight on the last line for the whole song; `parseLyricsPlusJson` honours the declared type, and `withoutEmptyTiming` drops stamps that order nothing. Every parser returns through `_sealEnds`, which first puts the rows in `inSongOrder` — a *stable* sort with untimed rows last, because `List.sort` is not stable and a plain answer (every stamp at -1) came out with its last chorus first, and because sealing reads a line's end from the row below, so an unsorted answer could end a line before it began. LRCLIB's record choice is version-first (`versionRankOf`): a remix request takes the remix's lines even when the original's are better timed, and the original's are still shown — flagged in the sheet — when nothing better exists. `LyricsProvidersDialog` is the per-song report: `collectLyricsOffers` asks every enabled provider, `LyricsOffer.label` says what each has, and `useLyricsSource` pins one for the song (cleared with `_resetLyricsChoices` when the track changes, so the next one is automatic again). `LyricsList` keeps one clock — a ticker re-anchored on every player report — and the active line *and* its words read from it: taking the line boundary from the reported position alone left each line up to half a second late. The list lays itself out as rows, not lines: `_layOutRows` adds an `_InterludeRow` for every stretch of six seconds or more with nothing sung in it — before the first line (the first stamp proves nothing is sung yet), and between two lines only when the earlier one *states* where it stops (`endMs`, else its last word's end). A line-synced file that carries start times alone is never split: guessing its end put a passage under words still being sung, which is also why the interlude row may not start at a line's own start. The passage row paints `LyricsSquigglePainter` — a scrolling wave over a flat track, its amplitude rising over the first 10% and settling back to flat over the last 5% (`amplitudeAt`), 10 dp tall with a 2 dp stroke, its fill *and* travel both from that clock — instead of hosting a Material progress indicator: the indicator eases every value it is handed (about 300 ms) and repeats a ticker of its own, so a passage fed each frame never reached its end before the next line lit up, and it kept the page animating at 60 fps beside the player bar. Only the active passage repaints; the rest are still, so the lyrics page schedules no frames of its own. The passage row carries `_rowKeys[i]` like a lyric row does: the follow scrolls to the active row's *own* box at the same 0.35 alignment, and without the key it had no context to scroll to, fell back to the estimated offset, and parked the squiggle at the top of the viewport.
- **Stream resolution:** `StreamResolver` resolves playable URLs through InnerTube's player endpoint (native clients first, WEB_REMIX for age-restricted tracks); results are cached 5 minutes with TTL. Lookahead prefetches up to 3 tracks ahead. The pick carries what the response said about it: `ResolvedStream.loudnessDb` is YouTube's distance from its -14 LUFS reference — read per format first, then from `playerConfig.audioConfig` (`loudnessDb`, else `perceptualLoudnessDb` less the target) — and null on the native clients that omit it. `PlayerController` copies it into `PlayerState.quality` (`StreamQuality`) when a stream opens; the pill beside the Now Playing actions reads that rather than the setting's ceiling, so a track that only offers a small stream says so.
- **Output gain:** `PlayerController.engineVolume` is the only volume the engine sees — the slider, `audio.attenuationDb` taken off, and, with `audio.normalize` on, `-loudnessDb` for the playing track. It only ever attenuates (a quiet track would need a boost the mix has no headroom for), the state keeps the slider's own value so the UI shows what the user set, and `_update` re-applies it whenever the volume or the track's loudness changes, so a skip picks up the new correction without a second call. Settings calls `refreshGain()` after a change, so it lands at once instead of at the next boundary.
- **Challenge solving:** answering `s` / `n` needs the player script's functions. Parsing it (meriyah → astring) takes minutes on a non-JIT engine, so `tool/ejs_presolve.js` runs that pass on Node in CI (`.github/workflows/player-presolve.yml`, every 30 min) and publishes the result on the `player-cache` branch keyed by player version. `PresolvedPlayers` (`lib/core/innertube/player_presolver.dart`) fetches it, `JsChallengeSolver` evaluates it, and the local AST pass is only the fallback. When YouTube changes the player, the job fails loudly and the vendored bundle in `assets/js` needs patching.
- **The vendored bundle is patched:** `assets/js/yt.solver.lib.js` buffers astring's output and joins it once instead of appending per token, which is what made the local AST pass take minutes rather than seconds (QuickJS has no rope strings, so every `+=` copied the whole output — about 2.5 TB of memcpy for one player). Keep that patch when regenerating the bundle, or `test/ejs_solver_bundle_test.dart` fails; the printed script is byte-identical with and without it.
- **AppImage updates:** `Updater.applyUpdate()` only replaces when running from an `.AppImage` path; local `flutter run` skips gracefully. The new binary takes effect on next launch.
- **Never notify state from a build.** `AppState._safeNotify()` marks the `Provider` scope dirty; called while widgets are being built — a widget's `initState` runs inside the build phase — the framework refuses the mark and every dependent widget below the scope goes stale for good. The app then plays on, MPRIS and all, with a frozen page and dead buttons. Defer to `addPostFrameCallback` (the lyrics sheet does) and keep collectors' synchronous part notification-free.
- **Banner pattern:** banners live in `lib/ui/app.dart` as `_SessionBanner`, `_AudioBackendBanner`, `_UpdateBanner`. Each reads its visibility via `context.select` and is dismissed via `AppState.dismiss*Banner()`, which also must be read via `context.select` so Provider rebuilds the banner when the flag flips.
- **The launcher icon follows the phone's accent.** Android cannot repaint an icon at runtime, so the manifest declares one `activity-alias` per hue bucket (`IconNeutral` enabled by default, `IconHue0…7` disabled) and `lib/sys/app_icon.dart` enables the one closest to the platform accent through the `nixietube/app_icon` channel (`MainActivity.applyLauncherIcon`); the accent arrives with `DynamicColorBuilder` in `main.dart`, falling back to the remembered `theme.systemPrimary`. Regenerate after changing the mark with `dart run flutter_launcher_icons` (neutral set) and `tool/render_icon_variants.sh` (hue buckets, needs `rsvg-convert`). Keep both in sync: the aliases point at `@mipmap/ic_launcher_hue<N>`.
- **Square thumbnails:** must use YouTube's own square art — no client-side auto-crop and no bar trimming; the artwork store never crops (whole-frame decode).

## Writing the changelog

`CHANGELOG.md` is what users read: CI publishes the section for the released version as the GitHub release body. It records the difference between the last release and this one — not the work it took to get there. `0.3.0` is the reference for both format and tone.

### Format

- One heading per release: `## [<version>] — YYYY-MM-DD`, with the version from `pubspec.yaml` before the `+` and an em dash before the date (`## [0.3.0] — 2026-10-22`). The heading must keep that exact `## [<version>]` shape.
- Group the entries under `### Added`, `### Fixed` and `### Changed`, only the groups that have entries, in that order.
- Each entry is one bullet of the form `- **A short sentence saying what changed.** What the app did before, or why it matters now, in one or two sentences.` The summary is bold and ends with its period; the explanation is plain text.
- One bullet is one line. Never hard-wrap a bullet to fit a width: wrapping turns the rest of it into a stray paragraph, and the extracted release notes lose it.
- A blank line separates the heading from its list and one group from the next.

### CI extraction

CI (`.github/workflows/build.yml`) copies the release body with `awk`: it starts capturing at the line matching `## [<tag version>]` and stops at the next line starting with `## [`. So:

- The version in the heading must match the git tag exactly (`v0.3.0` → `## [0.3.0] …`); never include the build number there.
- Inside a release section use only `###` headings — any other `## ` line ends the capture early.
- The section must not be empty, or the release job fails.

### Content

- Write for the app's user, not the developer: what the app now does, and what it did before when that is the change.
- One change, one bullet. Merge a change that lands in several places into a single entry ("the card and the page show the cover") instead of one bullet per screen, and describe a replaced subsystem as one change rather than one bullet per removed part.
- Describe the net change of the release. While a version is unreleased, a bug in a feature added in that same version is not a `Fixed` entry: the release ships the feature working, so the bullet says what it does now. Never write "the toggles work" or "the buttons no longer crash" about something introduced in this section — only changes against the previous release belong here.
- `Added` is a new capability; `Changed` is existing behavior that now works differently, including removals ("…is gone"); `Fixed` is a bug that shipped in a released version.
- No entries for tests, refactors or dependency bumps unless the app behaves differently because of them. File paths and private symbols belong in the commit, not in the changelog.
- Every bullet must be true of the code being released and verifiable in the diff — no plans, no "will".
- Do not repeat a bullet from an earlier release; if this release refines it, say what is new.
