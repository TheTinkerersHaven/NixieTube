# Changelog

All notable changes to NixieTube are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [0.5.0] — Unreleased

### Added

- **The line being sung lights up word by word.** Better Lyrics, Unison, LyricsPlus, KuGou and LRCLIB can stamp every word — or every syllable, on Japanese and Korean tracks — and the lyric row now follows those stamps: the words already sung take the highlight one at a time — and a touch more weight, so the sung half of a line reads apart from the half still to come — instead of the whole line lighting up at once, and the row runs its own clock between the player's half-second position reports, so a fast verse keeps up.
- **Duets say who sings what, in their own colour.** When the record attributes its lines to voices, the lyrics view names each singer once above their part and draws that part in its own hue from the theme — the accent, then the scheme's second and third — with the track's own credits — and a guest named only in the title — filling in the names when the provider only gives ids, and two voices always told apart by colour even when nobody named them, so an Eminem and Juice WRLD hook is no longer one undifferentiated wall of text. Single-voice songs keep the one accent and no labels.
- **The lyrics tab draws from six services.** Better Lyrics, Unison, LyricsPlus and KuGou join LRCLIB and YouTube Music — KuGou's submissions open with a `Lyrics by : …` credit block that is now dropped instead of shown as a lyric — and the tab takes the best answer rather than the first one: a service that can stamp every word wins over a timed line further up the list, a timed line wins over untimed text, and the order you set decides between answers of the same quality — so a track LRCLIB has never heard of still gets lyrics, and one it only knows unsynced still gets sung word by word. A service that names who sings each line outranks one that only stamps the words — as long as it stamps them too, since that is the only place the attribution shows — a record of the right version outranks a better-timed one of the wrong one, so a remix no longer borrows the original's words, and every answer is put in song order: a chorus listed first in the file no longer appears before the first verse — while an answer that stamps every line at zero is read as flat text rather than as every line starting at once, which used to pin the highlight on the last lyric for the whole song.
- **The arrow keys walk the search suggestions.** Up and Down move through the autocomplete list, Enter takes the highlighted row and Escape puts it away, on desktop where the keyboard is in hand — the list also scrolls to keep the highlighted row in view.
- **Android signs in without pasting a cookie.** The app now opens the YouTube Music sign-in page inside itself and reads the session back with one tap — including the HttpOnly cookies that actually authenticate — instead of sending the user to a computer to copy a header by hand, and the session is still there on the next launch.
- **Playback survives the screen locking on a phone.** Android and iOS now register a media session with the system: a notification showing the song, the artist and its cover with play/pause and skip, lock-screen controls, and the transport buttons on Bluetooth and wired headsets. Its seek bar follows a seek made from the app, the lock screen or a headset instead of keeping the position it was last told, and a paused player stops holding the phone awake while the notification stays up. Until now a backgrounded app was suspended and the music stopped.
- **The playback notification can like the song.** On a phone the media notification gains a like button — tap it again to unlike — using the same rating as the player, so a song can be saved without opening the app.
- **Albums and playlists open with a glass hero card on a phone.** The top of an opened album or playlist is a 20dp-radius translucent glass card at 16dp margins with a hairline white border: a 120dp cover rounded to 12dp on the left, and to its right the 20sp title set in the Now Playing track title's own weight and width, a 22dp artist avatar row and the "Album • 20 songs • 54 min" meta line, followed by two equal-width 44dp stadium buttons (filled Play, tonal Shuffle) and a compact tracklist header with the song count on the left and a 32dp "Sort" pill on the right.
- **Search filters and autocomplete, the way YouTube Music does them.** The Songs / Albums / Artists chips now send YouTube Music's own server-side filter `params`, so each category is ranked and complete from the server instead of being carved out of the "All" response, and typing in the search box shows live InnerTube suggestions above the recent searches.
- **Search shows a best match card.** The unfiltered search now surfaces the top-result card shelf as a prominent "Best match" card above the categories — the entity parsed from the card itself (song with artist, album and duration, or an artist/album/playlist), tap to play or open, press-and-hold for its menu — instead of only folding its rows into the category lists. When the card links to a music video, the audio-only recording of the same title is preferred, so playback and ratings land on the song.
- **Overflow menus are reachable by touch on phones.** List items opened their menus only from a hover-revealed ⋮ button or a right-click — neither exists on a touch screen, so the menus were unreachable. Press and hold a track row, quick-pick tile or card now opens the same menu at the press point.
- **Played and upcoming songs are kept on disk.** The track that is playing is captured as it streams, and the rows after it are downloaded while it plays, so skipping and autoplay keep working where the connection has dropped. A seek back inside the song that is playing is answered from the bytes it already pulled down, so going back starts at once instead of waiting on the network. Settings → Playback turns this off, clears what is stored, and sets both the disk cap — 128 MB to 4 GB, oldest files first — and how many songs are downloaded ahead.
- **Albums play through their track boundaries without a gap.** The current song and the next one now share a single player as a two-entry playlist, so a track end runs straight into the next without reopening the audio device or leaving a dip of silence between them — the second engine that held a paused copy of the next track is gone. A skip still opens the song the screen names, from the stream already resolved for it, so the title and the audio can no longer disagree.
- **A sideways swipe on the phone mini player changes song.** Dragging the bar left plays the next song and dragging it right the previous one, the card leaning under the finger to show the gesture has been taken; a tap still opens Now Playing, and a drag only counts past a real distance or a quick flick, so a resting thumb or a scroll that starts on the bar changes nothing.

- **Now Playing says what the stream actually is.** A small pill beside the track's actions names the codec and the bitrate the resolver got — Opus, AAC, or an HLS manifest — instead of only the ceiling the quality setting asked for, so a song that plays from a smaller stream than requested no longer leaves that to guesswork.
- **Advanced audio: an output trim and loudness normalization.** Settings → Playback gains an attenuation, off down to 24 dB, taken off under the volume slider, and a normalization toggle that brings each track down to YouTube's own reference level using the loudness the player response reports — so a loudly mastered song stops sitting above the quiet ones around it — and the correction only ever takes off, so nothing it does can clip.
- **Instrumental passages show they are passing.** Where the timings leave six seconds or more between one lyric line and the next, the lyrics list draws a rolling squiggle in the break — a wave over a flat line, filling as the passage plays and settling back flat exactly as the next line comes in, and taking a lyric line's place on screen when it arrives instead of being parked at the top — so a long intro or a breakdown reads as the song rather than as lyrics that stopped.
- **Audio quality is a setting.** Playback now resolves the stream under a chosen ceiling — Auto for the best the track offers, High up to 256 kbps, Balanced up to 160 kbps or Data saver up to 128 kbps — read per track, so a change applies to the next song instead of after a restart; a track whose only stream is above the ceiling still plays, at the smallest one it has.

### Fixed

- **The keyboard stops getting in the way of going back.** Submitting a search used to leave the field focused, so on a phone the back gesture closed the keyboard instead of reaching the app, and a field still focused under the Now Playing view drew the keyboard over the player and brought it back when the overlay closed; a back press now puts the keyboard away first — the step it was aimed at is the next press — and opening the player takes the focus with it.
- **Search results can be dropped after the field is emptied.** The clear button hung off the text alone, so erasing the query left the results on screen with no way to dismiss them; the button now stays while either the text or the results are there.
- **Leaving Search starts a fresh one.** The last query and its results came back when the tab was reopened; they are dropped when you move on to another section (opening a song, album or artist from the results keeps them, since that is the same search one page deeper).
- **The album and playlist background wash no longer collapses to black once loading finishes.** The cover-tinted gradient is now sampled from the artwork URL the page actually shows, re-requesting when that URL changes as tracks load, instead of only sampling the URL known when the panel first mounted — so on phones the gradient keeps showing after the skeletons are done rather than turning solid.
- **The Last.fm scrobbling row is named by what it does.** It now reads a single "Scrobble to Last.fm" toggle, matching ListenBrainz's "Scrobble to ListenBrainz", instead of a separate "Last.fm" heading above a "Scrobble plays" switch.
- **Rail cards no longer overflow their fixed height by a pixel.** Track and browse rail cards on phones shrank their cover slightly and let the text block flex, so a two-line title can't push the card past the rail's fixed height (the yellow-black overflow stripe) at any text scale.
- **The dislike button sits evenly in a track row.** It carried its own asymmetric padding, leaving its icon 8dp from the row's edge where every other trailing control sits 12dp; it now matches them.
- **Opening the app through a deep link no longer crashes the navigator.** A cold start via an external link used to throw "Could not find a generator for route"; unknown routes now render home for a frame and are dropped instead.
- **The "System" color source subtitle matches the platform.** It now says the accent comes from wallpaper colors on Android and notes that iOS reports no system accent, instead of only mentioning the desktop's XDG portal / GTK theme.
- **Prefetch work can no longer interrupt playback teardown.** Cancelling or disposing a prefetch now invalidates timer and resolver work, preventing stale background updates from reaching the debug UI.
- **Manual cookie import in Settings keeps its input and signs in.** Pasting a cookie into the Settings account card and pressing "Sign in" previously wiped the text field and failed to log in because the segmented list wrapper re-instantiated the card on focus changes.
- **A brief network hiccup no longer signs the account out.** Checking the saved session could fail for a reason that says nothing about the session — a throttled or unanswered reply — and the app took that for a rejection and dropped the cookie; only a real refusal from YouTube signs out now.
- **Artist credits written in a non-Latin script are shown.** Japanese, Korean, Cyrillic, Greek and Arabic credits were being erased by a filter that only recognised ASCII letters, so those songs played with no artist at all; the credit now survives and the generic "byline noise" filter only drops what it was written to drop.
- **Covers on screen are no longer deleted as stale.** The artwork cache pruned by the date a file was written, so an album left unopened for a month had its cover deleted while it was being displayed and downloaded again on the next build; a cover read from the cache now counts as used.
- **An album whose track list YouTube returns in a playlist-shaped shelf lists its songs.** Those pages parsed as an album with an empty track list; the rows are read from either shelf now.
- **A self-update can no longer replace the app with a binary that will not start.** Installing now checks that the downloaded file could be marked executable, and discards it instead of swapping it in when it could not.
- **A play is scrobbled once, and a playlist is created once.** Retrying a request that failed in flight could re-send work that had already happened, so a slow Last.fm reply could scrobble the same listen twice and a timed-out playlist creation could leave two copies in the library; only reads are retried now.
- **Age-restricted songs play when signed in.** The stream resolver now solves YouTube's signatureCipher — and the throttling `n` parameter — for the tracks only WEB_REMIX answers, so they no longer fail. It solves them from a copy of the player script the project has already solved and published, compiling that copy once per player version and keeping it in the solver, so a later age-restricted song sends only its challenge instead of the whole script and starts at once instead of after the script is parsed on the device.

- **Home and Explore shelves can load more.** The more-items token was read from the shelf element instead of the shelf's own contents, and only in its bare form, so a shelf never offered the rest of its list; the trailing continuation item and the command-shaped token are both read now.
- **A repeat is scrobbled, and a refused scrobble is retried.** Playing the same song again under repeat-one was never sent as a second listen, and a scrobble Last.fm or ListenBrainz turned down was dropped after one immediate retry; each repeat now counts on its own and a refusal is retried later with a growing delay.
- **Signing out stays signed out.** A library load still in flight when the session was dropped could land afterwards and paint the previous account's playlists and liked songs over the signed-out screens; answers that arrive after a sign-out are discarded.
- **Lyrics are found for songs with non-Latin titles.** The match key was reduced to ASCII letters, so a Japanese, Korean or Cyrillic title became an empty string and the search answered with nothing, or with the wrong song.
- **Pressing install twice runs one update.** Two presses could download and rename the same AppImage at once, racing each other; both now wait on the same install.

- **"End of track" and "End of queue" stop the music.** The sleep timer was only checked when the player's own playlist ran out of entries, which almost never happened because the next song was already queued inside it: the timer stayed lit and the music played on all night. It is checked at every handoff now, and under shuffle — where there is no last row — "End of queue" pauses at the next song end, as its own description promises.
- **A restored session plays from where it was left.** Pressing play after a launch restarted the song at 0:00 while the bar showed the saved position; the first open seeks there now.
- **A finished queue no longer starts something over what you picked.** With autoplay on, the recommendation fetched at the end of the queue could land after you had tapped a row or pressed next and replace it; that answer is dropped now.
- **Album, artist and history rows show their running time again.** Those pages keep the time in a fixed column the parsers never read, so album rows had no length at all and the album header had no total runtime.
- **"Load more" on a home row loads the rest of the row.** The continuation request answered in a shape the reader did not know — the appended rows with the next token — so it came back empty and the button only spun; the rows are read and appended now, and a failure says so instead of doing nothing.
- **Lyrics that repeat a line show the repeats.** An LRC line can carry several timestamps (`[00:12.00][00:45.00]chorus`); only the first was read, so the rest of the line appeared with its brackets on screen and its repeats never highlighted.
- **An artist you already follow shows "Subscribed".** The subscribed set was never filled from the account's follows, so an already-followed artist offered "Subscribe", and the first tap could only subscribe again.
- **Signing out clears the home feed along with the library.** Listen again, mixes and the other account rows stayed on screen until the next launch; they go with the rest of the library, and the signed-out feed loads in their place.
- **Rich Presence no longer re-runs its handshake on every player update.** With Discord not running, each half-second update retried the connection — dozens of socket probes a second on desktop, package queries on a phone — and the settings row flickered between "connecting" and "not running"; the retry timer owns reconnecting now.
- **Close-to-tray works without a tray icon.** A desktop whose tray host was not ready never attached the window listener either, so closing the window quit the app instead of hiding it.
- **A resumed session is announced as "now playing".** Last.fm and ListenBrainz were only told on a track change and a restored session starts paused, so the song you resumed was scrobbled without ever being shown as playing.
- **A keyring that refuses one write no longer loses the others.** The plain-text fallback file was deleted after any successful credential write, taking with it the value whose own write had failed — so one keyring error could sign the user out on the next start.

- **Closing the app on Android keeps the queue and the position.** Every close went through the media session's "stop", which deletes the saved session, so a phone could never resume where it left off — only a desktop quit could. Closing now stops playback and keeps the session.
- **Signing out clears Google's session from the in-app browser.** The sign-in page reads the WebView cookie jar, which sign-out left alone, so the next "Sign in with Google" handed back the account that had just left — and on a shared phone, one tap was enough to adopt it.
- **The Up next queue can be reordered on a phone.** The drag handle only appeared on hover, which a touch screen never sends, so the queue's order was fixed on mobile; it is shown on phones now, and press-and-hold there opens the queue's own menu (play next, add to playlist, remove) instead of the row's.
- **Now Playing's controls stay on screen at large text sizes.** The layout budget under the artwork was a fixed 316dp, so at a bigger system font the transport and the "Up next / Lyrics / Info" pill overflowed — at 2.0 the pill sat below the screen edge, with no other way into the sheet.
- **Tapping the progress bar seeks where you tapped, even right after a track starts.** The bar kept the range it was built with while the track's length was still 0, so the tap mapped onto a 0..1 second scale and seeked to the start.
- **The artwork's colours are computed off the frame.** Decoding a cover, shrinking it for the palette and encoding the artist banner all ran on the thread that draws the frame — a dropped frame per new cover, and a longer stall on an artist page. Both run on worker isolates now.
- **The player card updates when fuller credits arrive.** A track that started from a sparse row (search result, radio row) kept its placeholder artist and album for the whole song: the late enrichment was filed as a position tick and never repainted. Anything that changes what the card shows now rebuilds it.
- **Play history records one start per play.** While one history beacon was in flight, every half-second tick saw the same play transition again and sent another, so a slow connection turned one press of play into dozens of duplicate reports.
- **A playlist page that could not load offers a retry.** The failure was indistinguishable from an empty playlist, so a 500-song list painted as its own title with "0 songs" and no way to reload; the row keeps its count and the shell offers Retry.
- **"Load more" also works on the pinned Explore rows.** Their page arrived as appended rows and was dropped on the floor, so the button only ever spun; it also works when the row grew out of the Explore feed rather than the home feed.
- **An album page shows its blurb on a phone.** The description was passed to the phone layout and never rendered, so only desktop saw it.
- **The setup wizard's Last.fm switch moves, and the ListenBrainz row notices a saved token.** Both wrote the setting without repainting, so the switch looked dead and the row kept saying "token needed" until something unrelated rebuilt it.
- **The sleep-timer sheet scrolls in a short window.** In landscape the last choices were painted outside the dialog, where a tap closed it instead of picking a time.
- **A bad published player artifact no longer blocks playback.** A pre-solved script the project published can be wrong for live challenges; it was then served to every resolve until YouTube rotated the player. A failed solve now discards it and solves the raw script instead.
- **An interrupted update leaves no copy of the AppImage behind.** The download's temporary name is per process, so a killed update used to leave a full-size leftover that nothing ever deleted.
- **The audio cache can be cleared with the feature switched off.** The Clear button disappeared with the toggle, so up to the configured cap (4 GB) could sit on disk with no way to reclaim it from the app.
- **The player no longer asks for Microphone.** The bundled Discord SDK's manifest merges a recording permission and a microphone foreground service into the app; the SDK's audio side is unused here (presence goes through its RPC service), so both are removed, along with its exported OAuth activity.

- **A home feed that fails to load shows its error in the middle of the page.** The error box was a full-height column with its text pinned to the top, so a failed load left "Could not reach the network" in a strip above a blank page; it is centred now, and its message wraps and centres with it.
- **The playback notification's artwork is the sharpest the track has.** The card used the square cover even when that crop was the small one next to a full-size frame, which is why some songs arrived blurry; it now takes the larger image when the square is much smaller.
- **The playback notification carries the app's own mark.** The status-bar icon is the cookie with the play glyph punched out instead of a generic music note, and a track without a cover shows the app logo as the card's artwork instead of a blank square.
- **Lyrics use more of the width.** The narrow gutters and a smaller swell on phones give each line about 6 % more measure, and the cap on wide windows moves out too, so a long line breaks later than before.
- **A seek right after a song starts now lands.** Tapping the bar as a track came up handed the position to a player that was still opening the stream, which dropped it: the bar showed where the finger had been while the audio ran on from the top of the song. The seek is asked for again until the stream takes it, so the song ends up at the position shown.
- **Skipping a track plays the next one.** On desktop a skip could move the title and the queue along while nothing was audible: the old stream was paused at the same moment the new one loaded, and the start request landed in the gap between the two and was dropped, with no error to show for it. The player now stops the outgoing stream before it opens the next and plays once the load is up, so the order is fixed instead of raced.

### Changed

- **The playback bar travels back to the start instead of snapping there.** A skip or a track ending used to teleport the thumb, and the position it landed on could still be the previous song's; the bar now glides home on its own clock, waits at zero until the new stream reports a position of its own, and only then follows playback again — and it stays on screen while the next stream opens instead of being replaced by the loading squiggle, which is what made a skip look like it never animated. Skipping a couple of seconds into a song no longer leaves it stuck at zero either: the guard that hides the outgoing song's position gives up after a poll or two instead of covering everything the new song can reach.
- **A playlist can breathe between tracks.** Seamless playback — the next song handed over inside the player, with no gap at all — is now a switch, in the Now Playing overflow menu and in Settings → Playback; turning it off leaves a settable pause between tracks, from a quarter of a second to eight, so an album plays the way it was pressed instead of running every song into the next.
- **Choosing a lyrics source asks the services what they have for the song.** The switch in the lyrics header opens a sheet that reports on the track in front of you — one row per service saying whether it has the words word by word, how many voices it tells apart, only timed lines, or nothing at all — and lets you pick one to use instead of the automatic choice; the pick lasts for that song, and the next one goes back to automatic. A switch still takes a service out of the chain, and the header names the service that answered.
- **Search suggestions hang off the field as a dropdown.** Autocomplete used to be an inline list that only existed before a search had run; it now opens under the field whenever you type — results on screen or not — and closes on submit, on Escape, when you pick a row or when you tap away.
- **Opening a playlist no longer spends a round trip on a request YouTube rejects.** The page was asked for with the raw `PL…` id first — which answers HTTP 400 — before the `VL…` form that holds the songs, so every playlist, saved playlist, liked songs and artist-page playlist waited on a failed request before loading.
- **Album, playlist and Now Playing pages take their accent from the cover.** The Play and Shuffle pills, the Sort chip, the like state and the sliders on those pages now use the artwork's most vivid hue, rebuilt at a fixed saturation so a washed-out photo still gives a usable accent and kept a few degrees off the backdrop's own hue so the controls stay distinct from the wash, while the navigation, the player bar and every other page keep the accent from the theme settings; monochrome covers, high contrast and pages with no artwork keep it too.
- **Every screen is a page, and back steps through them one at a time.** A tab, an album, an artist, a playlist, a search result — each is now its own page, so back returns to the page you came from with its list and its scroll where you left them instead of rebuilding it from scratch, and drilling deeper no longer replaces the page underneath. On a phone the back gesture previews the page it is about to reveal and can be cancelled mid-swipe, and a page change now slides and fades instead of cutting — the page's own background moves with it, so one page no longer slides its elements over another's.
- **Quick picks page through a mobile 3x3 grid, with cleaner navigation cues.** On phones, nine picks form a tight segmented grid with rounded external corners and a dot row beneath it, so a longer set of picks is swept through a page at a time instead of one endless block — play and shuffle still take the whole set. Song tiles no longer display a navigation arrow, while artist and album tiles keep the cue that they open another page.
- **The player now follows the album-cover-led layout.** Mobile and desktop Now Playing now show the playlist, album, mix, radio or shelf queue that started playback, including Quick Picks and Liked Songs, instead of inferring a source from the current track — and its progress bar starts every track at the beginning and stays there, so a song change no longer leaves the previous track's position on it for a moment.
- **Phone track rails use single-line cards, evenly spaced.** Mobile covers are a little larger and sit closer together, the rails take less vertical space around the header and their neighbours, and every card is the same height: one line of title right under the cover, one line of subtitle right under it — no card drags its rail taller, and no reserved line opens a hole between the texts.
- **Playback uses native InnerTube client fallbacks.** Stream resolution now uses the signed-in WEB_REMIX and cookie-oriented TVHTML5 profiles before VISIONOS and Android VR fallbacks, replacing the yt-dlp subprocess and cookie-file handoff with direct Dio player requests.
- **Song info closes when you follow a link.** Opening an artist or album from the Now Playing info sheet (or from the song-info dialog) no longer leaves the sheet or dialog covering the page it opens.
- **The app icon follows the phone's accent colour.** Android cannot repaint a launcher icon at runtime, so the app ships its mark in eight hue buckets as separate launcher entries and turns on the one closest to the system accent; the neutral graphite icon stays for the first launch and for phones without Material You, and Android 13 themed icons still tint the monochrome layer. The launcher, task switcher, notification shade, iOS and desktop builds all showed the stock Flutter mark; the icon is now generated from the app's own 4-sided cookie and play glyph — the cookie in the app's own graphite, the glyph in white, on a white plate — with an Android adaptive icon that survives any launcher mask, a monochrome layer for Android 13 themed icons, and the same artwork on iOS, macOS, Windows and the web manifest, all produced by `flutter_launcher_icons` from `assets/icon/app_icon.png`.
- **The Android download is ~19 MB smaller and has its own notification icon.** The bundled Discord SDK's JNI library was shipped but never loaded (presence uses its RPC interfaces only), so it is left out of the APK; the playback notification now uses a monochrome status glyph instead of the launcher PNG, which Android drew as a white blob.
- **Playback starts sooner.** The YouTube visitor id the stream URLs need is fetched while the app starts instead of on the first play, and the next song's stream is resolved as soon as the current one begins, so pressing next no longer waits on a resolve.
- **Phone and tablet player bars drop the volume slider.** Android and iOS builds no longer draw it in the player bar or the Now Playing transport, where the hardware volume keys already do the job; desktop keeps it.
- **Leaving fullscreen lyrics returns to the Lyrics sheet.** On a phone, exiting fullscreen lyrics (with the button or the back gesture) brings the Now Playing sheet back on the Lyrics tab instead of dropping the reader on the plain player view.
- **The artist banner fades into the background on phones.** The mobile scrim now fades the banner out earlier and holds the last stretch at the page colour, so the image's bottom edge no longer shows as a cut above the title.
- **The album page's top bar no longer duplicates the hero title on a phone.** The 56dp app bar hides the album title while the hero card is visible and fades it in over the first ~100dp of scroll, keeping the 40dp circular tonal overflow button on the right.
- **Album track rows on a phone no longer repeat the album.** Rows inside an opened album drop the cover thumbnail and the "• album name" subtitle, keep a fixed 28dp track index with the duration folded into the subtitle, and — like every other list — keep the like and dislike toggles; the row's left padding now matches the trailing buttons' own icon inset so the row reads evenly left to right.

- **Album and playlist pages animate like Settings.** Opening a detail page from another detail page (artist → album) or opening a playlist from the library now uses the same push animation instead of appearing instantly.
- **Quick picks use the whole grid.** Pinned picks count toward the grid's slots, and the first row sits closer to the "Quick picks" title.
- **Phone rails use the artist page's smaller cards.** Every home section now fits the same compact cards and gap as the artist page rails, and song-only shelves show those cover rails instead of the sideways row lists.
- **Every section heading is the same height, so the feed keeps its rhythm.** A rail's title row used to be as tall as whatever sat beside it — Discover's Play all made its heading taller than Listen Again's and opened a gap above the rail — and the headings now share one line-of-title height with the same 8dp under each, the trailing button built to fit that row.
- **Artist top songs read better on phones.** The duration moves into the artist line and the play-count column drops out, so long titles keep their width and the rows pack tighter.
- **The library title lines up with its content.** On a phone the title now shares the playlist cards' left gutter instead of hugging the screen edge.
- **The mini player sits above the phone's navigation bar.** The bar is shorter and its surface now ends under the player card instead of running behind it, and the library's new-playlist button floats above the player rather than hiding beneath it.
- **Discord Rich Presence works on Android via the official Social SDK.** The app now ships Discord's `discord_partner_sdk.aar` and publishes presence through the installed Discord app's own RPC service (the `com.discord.socialsdk.rpc.IDiscordRpcService` AIDL interface) — no OAuth, no token, no deep link: the application id alone is enough. Desktop keeps using the local IPC socket; MPRIS stays desktop-only. (iOS needs the SDK's xcframework, which is not vendored, so the toggle stays off there.)
- **The artist bio sits between the top songs and the rails on a phone.** The About panel follows the top-song list directly, so it isn't buried under the album, single, related-playlist and similar-artist carousels, while a wide window keeps it beside the songs as before.
- **The artist page on a phone packs its content tighter under a shorter hero.** The collapsing banner stays but shrinks from ~45% to ~34% of the screen height, and everything below it is compacted: Play, Shuffle, Mix and Subscribe (when signed in) now sit in a single connected M3E button group instead of a horizontally scrolled button row, top-song rows keep their cover thumbnails with a fixed index, the Top songs header keeps its label on the left keyline with See all and Play all lined up on the right edge instead of stretching the label to reach them, and the bio sits right after the songs instead of under all four rails.
- **The phone mini player gains a previous button.** The bar now carries previous beside play/pause and next, so stepping back a track no longer means opening Now Playing first.
- **The player bar under phone lyrics drops the volume button.** Fullscreen lyrics drew the desktop bar on every screen, so a phone showed a volume control it has no use for — hardware volume keys do that job. The bar now follows the window width: the phone layout has three transport buttons and no volume, while a desktop window keeps the volume button and slider.
- **The scrobbling cards are named by what they do.** The Last.fm and ListenBrainz cards no longer repeat their service as a heading above a "Scrobble plays" toggle; each toggle now reads "Scrobble to Last.fm" or "Scrobble to ListenBrainz", so the two cards are told apart without the extra titles.
- **App updates point at the download page when a build cannot install them.** Only the Linux AppImage can replace its own binary, so any other build now offers "Download" on the update banner and a download-page button in Settings instead of an install button that could not do anything.
- **Closing the app on Android closes it for good.** Closing the app with the back gesture or swiping it away now stops playback and removes the media notification, so the notification panel ends in the same state a fully closed app leaves behind, instead of keeping the song playing with the notification still up.
- **Phone Settings uses the same structure as desktop.** The page now opens with the large "Settings" title aligned to the content gutter (with a back button when pushed), and every section group renders as an M3 Expressive segmented list — 24dp expressive outer radius, even 16dp inner padding — so rows align identically inside segments and standalone cards on phones and desktop alike; the App updates "Open the download page" and Setup "Run the setup again" buttons sit on their cards' trailing edge like the other row actions.
- **The loading shimmer rolls across the skeletons instead of slicing through them.** The highlight is now a wide, symmetric wave that crests gently over each tile, where it used to be a narrow band swept across the bones like a bright line; the reduced-motion setting still replaces it with the same static bones.
- **The home screen and the library fill in as their data arrives.** The home feeds (personalized shelves, Explore, Charts) and the library's slots (playlists, recent activity, artists, liked songs) now each land and render on their own instead of the whole page waiting for the slowest request, and each section keeps its own skeleton until its data is there instead of the page holding one global one.
- **The home fills in once, in place.** The feed is fetched once against the account's session instead of twice, with an anonymous fetch the signed-in one then replaced; the Discover rail and the quick picks grid hold their slots from the start instead of inserting under rows already on screen; and the liked songs card paints with the playlist's own cover instead of swapping to it seconds later.
- **Settings opens on a list of categories.** The page is now a segmented list of account, playback, appearance, accessibility, connections, updates, debug and setup — connections is one page for Discord presence, media keys and both scrobblers — and each row is one tappable segment: press anywhere on it, no arrow to aim at, and it opens its own page of controls, instead of every setting sitting on one long scroll. The back gesture returns to the list and leaves Settings on the second press.
- **Phone pages use tighter margins and a smaller greeting.** Page gutters narrow from 20dp to 12dp and home sections sit 16dp apart, and the home greeting is one compact line with a smaller avatar, so the feed starts higher up the screen.
- **Lyrics keep a readable width on a phone.** The lyric column is capped and the active line grows within it instead of past the screen edge, and the reader takes less horizontal padding, so lines no longer run off a narrow screen.
- **The fullscreen desktop player is a stage with a dock.** The cover and the song's artist and album now sit on the left with the lyrics beside them — the Up next / Lyrics / Info strip moved into the header, the "playing from" line and its queue source now read on one line, and the lyrics provider switch sits beside the fullscreen button, appearing only while the lyrics are up and stepping aside on a window too narrow to hold both — and the transport, rating and volume live in a dock across the bottom, over a progress line whose ends are the song's own 0:00 and its length; the two thumbs share one capsule with no circle behind the one that is set, as they do on a phone, and that dock is the window's own player bar rather than a second copy, so it stays put while the page above it comes and goes. The lyrics' top and bottom edges only fade once there is something scrolled past them, so the first line at the start of a song is no longer dimmed by a fade with nothing behind it.
- **The mini player bar carries the whole transport.** It now shows the song's length as well as the elapsed time, gains shuffle, repeat and the like/dislike pair beside the volume slider, and closes with a chevron that opens the fullscreen player, so nothing has to be reached through the Now Playing page first. It is one component that never leaves the window: attached to the bottom edge and to both sides instead of floating as a card, it keeps its place and its height and re-flows in place when the fullscreen player opens — the cover and title give way to the session buttons — while the volume slider shortens and then steps aside as the window narrows rather than squeezing the title out. Its whole surface opens the player, not just the title, and while the player is up the dock wears the cover's accent, cross-fading to it as the page slides up and back to the theme's own accent when it closes.
- **The artist page wears its banner's own colour.** Play all, the action group, See all and the playing row now take the accent from the artist's hero artwork, the way an album page takes it from its cover — sampled from the same image the hero already downloads, and left on the theme's accent when the banner carries no colour worth taking.
- **The artist page's actions sit in one connected group on both layouts.** On a wide window Subscribe, Shuffle and Radio now close the hero's name row in a group exactly as wide as the About column below it, where the lone Subscribe pill used to be, and Play all heads the Top songs list as it does on a phone; the separate row of pills under the hero, which repeated the same two actions, is gone.
- **A phone's artist page ranks its songs by plays, not by thumbs.** The top-song rows show the play count in the slot the like and dislike buttons took, which now pair up in the row's long-press menu, so the count is visible where the buttons had been crowding the title.
- **A phone's Up next rows drop the three dots.** The menu they opened is on a long press, the way it already worked elsewhere on a phone, which gives the title back the width the button took; the reorder handle stays, since a queue cannot be reordered by touch without it.

## [0.4.6] — 2026-11-18

### Fixed

- **Android builds now start from the app's own storage.** Config, cache and log directories use the platform app-support directory on Android/iOS instead of XDG paths under the read-only working directory.
- **Installed mobile builds can reach the network.** The internet permission now lives in the Android main manifest instead of only the debug one, and the macOS release entitlement allows outgoing connections, so login, the library and playback work outside a development run.
- **Songs leave the loading state when they start.** The playback engine reports playing as soon as the stream opens instead of waiting for the backend's play call to return at the end of the track, which kept the spinner up over already-playing audio and re-opened the stream mid-song.

### Changed

- **Phone layouts use dedicated mobile views.** Narrow windows and phone screens use dedicated views separated from desktop: a bottom navigation bar with a compact mini player, a full-screen Now Playing view with large artwork and drawer access to lyrics and queue, and vertically stacked album headers with full-width tracks; desktop preserves its rail and split views.
- **The phone views are tuned for the narrow screen.** Liked songs now live in the library's "Liked songs" playlist instead of taking a column on the home screen, the album sort options sit in two centered pairs so all four fit, Now Playing packs its cover, title and controls closer together, the Up next and Lyrics sheet keeps its rows off the screen edge, and fullscreen lyrics dismisses that sheet on the way in.
- **Phone screens opened on top of another screen can go back.** Settings now has a back button in its title bar, and Android's back gesture closes the phone overlays and pops the in-app stack (a detail page, an open playlist or Settings) instead of leaving the app; the bottom navigation keeps the section the screen was opened from highlighted, and tapping the library tab returns from an open playlist to the library list.
- **Phone spacing follows the smaller screen.** Headers sit closer to the status bar with a single-line title, the artist page's back button clears the status bar, the album header no longer adds a second inset inside the already-padded track list, and the Now Playing sheet keeps its last rows clear of the gesture pill.
- **The phone layout draws behind the system bars.** The status and navigation bars are transparent and the app fills the screen behind them, so the home gradient and the library and album washes run edge-to-edge; the bottom bar continues behind the gesture pill while its icons stay above it, and the Now Playing controls clear both bars.
- **Settings use M3 segmented lists.** Sections now render their controls as connected segments instead of separate cards with divider-separated rows; the Scrobbling section holds both services in one group.
- **Vivid cover colors no longer fight the accent.** The tinted backdrop now mutes and darkens saturated covers before blending them into the surface, so a bright red or yellow sleeve reads as a muted maroon or olive wash behind a blue accent; neutral and already-dark covers keep their color.

### Added

- **ListenBrainz scrobbling.** Settings now has a ListenBrainz card: enter the user token from listenbrainz.org/settings and plays are sent there alongside Last.fm, with the same half-track/4-minute threshold. The token lives in the platform secret store, not in the settings file.
- **Album info now includes MusicBrainz release data.** When MusicBrainz knows the release, the album panel adds its release date, label and country, and falls back to MusicBrainz's release type when YouTube Music doesn't classify the album.
- **Album and playlist cards have a right-click menu with shuffle.** Right-clicking an album or playlist card now opens Play, Shuffle, Open and Copy link, so a full album can be started in order or shuffled without opening the album page first; the same menu also lists the album's info.
- **The album info panel shows more than a description.** It now lists the album's year, release type, song count, total runtime and artist, and falls back to the Last.fm summary and genre tags when YouTube Music has no description; open it from the album page's ⋮ menu or a card's right-click menu. Opening it from a card shows a loading note while the album page is fetched, and the album is remembered so a second look is instant.

## [0.4.5] — 2026-11-17

### Fixed

- **Song info now fills in the year and like count.** Opening a song's info from a list, such as the home screen's liked songs, showed both as "Unknown" because list rows carry neither; the panel now resolves them from YouTube Music when it opens.
- **The now-playing artist line is centered and wraps.** Short artist lists line up with the centered title and album instead of starting at the left edge, and long lists wrap onto more lines rather than needing a sideways scroll to read.

### Changed

- **Titles use the font's default roundness.** The now-playing title, section headings and track titles no longer push the Google Sans Flex ROND axis to its maximum; at 50 the letterforms keep the font's intended shape instead of the exaggerated rounding.
- **The app honors the system "Reduce Motion" setting.** Animations and the loading shimmer now stop when the desktop's accessibility setting asks for reduced motion, in addition to the existing in-app toggle.
- **The lyrics tab keeps its two providers apart.** The LRCLIB and YT Music tabs now each fetch and show only their own lyrics, and one with nothing to show says "No lyrics available" instead of filling in with the other provider's lines; when LRCLIB has no lyrics for a track, the tab moves to YT Music by itself, leaving the saved preference alone.
- **The active lyric line stands out more, without reshaping the lyrics.** It swells larger, takes the accent colour and settles without the old spring-back wobble, while the rest stay dim. Every line is set once at the size it will be sung in and only scaled, so becoming active no longer re-wraps it into an extra line or pushes the lyrics below it down.
- **Settings and listening history survive an interrupted write.** Everything the app saves to disk (preferences, recent plays, play counts, remembered credits and artwork) is now written to a temporary file and swapped in, so a crash or force-quit can no longer leave a half-written file that silently resets it; repeated plays of the same song also no longer show up twice in quick picks.

## [0.4.4] — 2026-11-10

### Fixed

- **Installing an update actually replaces the AppImage.** The updater looked for the file to replace at the running executable's path, which inside an AppImage points into the temporary mount, so an install finished without touching the real file; it now uses the file the AppImage runtime reports, and a download that is not a real AppImage binary is discarded instead of written over the working build.

## [0.4.3] — 2026-11-08

### Added

- **Configurable Discord pause-hide timeout.** The 15-minute default can now be set to 5, 10 or 15 minutes from the Discord settings dialog.
- **Diagnostic logs in a rotating file.** App diagnostics now go through a single logger that writes to the console and to a rotating file under the cache directory, replacing the scattered print and ad-hoc log files.

### Fixed

- **The update banner takes you straight to the update.** Its button used to land on the top of Settings, and the available version only appeared after pressing "Check for updates" again; it now opens Settings scrolled to App updates, where the release found at startup is already waiting, and the banner stays out of the way on that page and while an install runs.
- **A failed install now says so.** When the running build cannot be replaced (for example a plain `flutter run` build), the App updates card reports the failure instead of silently returning to the idle state.
- **Discord Rich Presence clears on quit.** Quitting the app now tells Discord to remove the presence (and disconnects the IPC link) instead of leaving it up for Discord's own stale-presence timeout; a flaky link during a pause no longer resets the 15-minute hide clock either.

## [0.4.2] — 2026-11-07

### Added

- **Resolved stream URLs are cached for five minutes.** Replaying a track within the window skips the network resolve entirely; the stream resolver re-resolves only when the cached URL expires or the cache is cleared.
- **Age-restricted tracks play through yt-dlp.** When InnerTube cannot return a playable stream, the app falls back to the `yt-dlp` binary, handing it your session cookie (when signed in) through a throwaway file, so age-restricted tracks resolve instead of failing.
- **Search finds the recording you named.** Queries that name an exact song now fill in the matching single/EP tracks, pull the named recording from the artist's catalog when YouTube's results omit it, and rank the merged songs by text match.
- **App updates.** Check GitHub releases from Settings → App updates and install a new AppImage in place; the running binary is replaced atomically and takes effect on the next launch. A "Check for updates" item also lives in the tray menu.
- **Update banner at startup.** On launch the app checks GitHub for a newer release and shows a banner at the top of the window when one is available; tap "Settings" to install it. The banner is hidden while the check is in flight and when nothing is available.
- **Dismissable banners.** Both the update-available banner and the expired-session banner now have a close button; dismissed banners stay hidden for the rest of the session.

### Fixed

- **The liked songs list no longer has extra padding.** Its inner scrollable had the same insets as the home page itself, double-spacing the list; it now fills its box edge to edge.
- **Settings no longer crashes on versions without a build number.** Running with a bare version like `0.3.1` (no `+N`) tried to read a missing `split('+')[1]` and threw; it now falls back to "unknown".

### Changed

- **Upcoming tracks are resolved further ahead.** Playback used to pre-resolve only the next track, right when the current one started; it now resolves up to three tracks ahead in the background, and the immediate next track close to handoff (half its length ahead, capped at 30 seconds) so its signed URL is still fresh. Shuffle and repeat-one skip prefetching since the next track isn't predictable.
- **The one-click import from your system browser is gone.** It read cookies through a headless Chromium + DevTools session that proved unreliable, so sign-in now happens through the in-app login window or by pasting a cookie header from DevTools.
- **Playback errors are now reported through a single detailed SnackBar.** The mini player bar no longer shows its own inline error line, which was hidden while the Now Playing view was open; the SnackBar now carries the full error reason (for example the HTTP status from the CDN) instead of a generic "check your network" message.
- **Settings are easier to scan.** Every section now carries a short description of what it contains.
- **Track menus open under the three-dots button.** The ⋮ menu on a track row now anchors to the button itself instead of the row's left edge, and the button stays visible while the menu is open.
- **The Up next drag handle stays visible with its menu.** Opening a track's ⋮ menu in the queue keeps the reorder handle revealed alongside it.

## [0.4.1] — 2026-11-04

### Changed

- **The login window no longer uses the vendored webview fork.** It now runs on the published `desktop_webview_window` package.

## [0.4.0] — 2026-11-03

### Added

- **Search results prefer the popular recording.** When several songs share a title (e.g. "Godzilla"), the one with the most views ranks first instead of an arbitrary order.
- **The Now Playing view remembers its tab.** Reopening it lands on the last tab used (Up next, Lyrics or Info) instead of always Up next.
- **Discord shows video cover art.** Tracks whose only artwork is a 16:9 video still now send that still to Discord instead of no cover at all.
- **A "Song info" action on every track.** The ⋮/right-click menu now opens a modal with the track's title, artists, album, year, duration, play count and likes — the same details as the Now Playing Info tab.
- **Song info fills in from Last.fm.** The Info tab and the song-info modal show genre tags for the song and the artist on separate lines (a long dash marks a missing line), play counts for both YouTube Music and Last.fm, Last.fm listeners, the Last.fm album when YouTube has none, and a short song summary. Lookups are cached per track so tab switches no longer refetch, and YTM counts are fetched once per session for the queue rows that carry no view count; matches are scored against artist, title and duration so renamed or featured uploads resolve to the right release.
- **Search leads with an Exact Match.** The closest result to the query is surfaced in its own section at the top of the All view, followed by the natural category order.
- **Artist pages gained a "Play all" button.** The top songs now play from the first track via a main Play all button; Shuffle moved to the second button.
- **Track rows keep their actions tidy.** The dislike button stays on every row, and the overflow menu appears on hover instead of sitting on every row; the play count sits in a fixed, right-aligned column.
- **Artist pages use a full-bleed hero.** The banner spans the content area with a gradient into the background, with the name, subscriber count and actions inside it; top songs fill as many columns as fit (preloaded from the artist's songs playlist instead of the five-song preview), the About panel stretches beside them to the songs' height and opens its full bio in a modal, and rails scale to fill the row edge to edge.

### Fixed

- **Discord Rich Presence no longer spams updates.** Presence was re-sent on every 500 ms playback tick (roughly twice a second); it now re-sends only on track, play/pause or seek changes, with a periodic drift correction.
- **A paused track disappears from Discord after 15 minutes.** Presence used to keep showing a paused track forever; it is withdrawn once the pause lasts 15 minutes.
- **Sleep inhibition could leak a lock.** A pause/play race could spawn two `systemd-inhibit` children and leave the first one holding sleep blocked after the app quit; the lock is now serialized and released on exit.
- **The window title is properly spelled.** The GTK window was titled "nixietube"; it is now "NixieTube".
- **Playlist tiles no longer show black borders.** Quick-pick tiles now resolve YouTube's own square cover instead of cover-fitting a 16:9 frame.
- **Artwork no longer shimmers forever.** The artwork workers only offered themselves back to the pool once per load, so later tiles waited forever; they re-offer after every job now.
- **Artwork stays sharp on large tiles.** Tiles were decoding at a fixed 200 px and upscaling into blur; they now decode at the tile's actual size.
- **The library backdrop no longer repaints on every progress tick.** The palette wash now arrives through its own notifier instead of an app-wide notification.
- **The "Load more" spinner now appears.** The in-flight flag change was not notifying the UI.
- **Typing in the search field no longer repaints the whole page.** The results list now only rebuilds what actually changed.
- **Last.fm no longer stalls forever.** A stalled connection blocked every later scrobble; requests now time out and retry, and a failed scrobble is retried on the next tick.
- **Discord IPC no longer hangs on a dead socket.** Send failures now reach the caller, and concurrent connect attempts share one attempt instead of orphaning a handshake.
- **MPRIS no longer hammers the disk.** Artwork file checks are memoized and the debug log is bounded and debug-only.
- **The credential fallback file is now 0600.** When no keyring is available, the secret fallback is written with owner-only permissions.
- **Search history writes no longer block the UI.** They are now asynchronous.
- **The search field's × now clears the results too.** It used to only empty the text, leaving the stale list on screen until the next search.
- **Browser cookie import only asks for YouTube cookies.** The one-click import used to pull every cookie from the browser's profile; it now scopes the request to youtube.com and music.youtube.com.
- **The detail screen "Shuffle" button now shuffles.** It used a play icon and the non-shuffled path.
- **Failed playlist-membership checks are surfaced.** They no longer silently show "not a member", which could otherwise add a duplicate.
- **Raw exception text is no longer shown in error boxes.** Failures map to short, plain sentences.
- **Menus and the pin gesture are labelled for accessibility.** The "More actions" menus and the pin/unpin long-press on Quick picks gained tooltips and screen-reader hints.
- **Switching tabs no longer leaves the search bar empty while results remain.** The search field now re-syncs with the stored query when returning to the Search screen, so the clear button is available again.
- **Tapping a top song on an artist page starts playback immediately.** The full playlist loads in the background instead of blocking the first note.
- **The song-info modal and Info tab are readable.** They now use the app theme instead of the default one.
- **Unsynced lyrics are readable.** They render in full white instead of dimmed gray.
- **Artist top songs now load on localized pages.** The "Top songs" shelf was matched by its English title only, so artists on non-English YouTube pages showed no top songs; the shelf is now chosen by its contents when the title doesn't match.

### Changed

- **Scrolling no longer evicts every cover.** The in-memory image cache was capped at 64 MB desktop, far too little once covers decoded at full resolution, so every home scroll dropped the older covers and scrolling back re-decoded the whole batch from disk; at 256 MB with tile-sized decodes, several hundred covers stay resident.
- **Tiles decode only what they show.** Every tile decoded its cover at full resolution (a 1080px cover is ~4.6 MB of bitmap for a box a few hundred pixels wide), paying the cost again at every first paint; decodes are now sized to the space the tile actually paints (its own size, or the grid cell an expanding tile fills) in device pixels — proportionally, never upscaling past the file's own pixels — so scrolling paints a fraction of the bitmap data and holds far more covers in the same memory.
- **One artwork file per image, named for its format.** The cache kept a raw download (`.img4`) plus a rendered PNG per image; it now stores a single compressed (JPEG, quality 85) copy named after the format it actually holds (`.jpg`, `.png`), so integrations like MPRIS hand other desktop clients a normal image file. "Clear artwork cache" also drops the square-cover map.
- **The artwork cache prunes itself.** At startup, files older than 30 days are deleted (and re-download on demand if needed) and the cache is trimmed back under 512 MB, oldest first, so it can no longer grow without bound.
- **Search results build lazily.** Off-screen rows and their artwork now only load when scrolled into view instead of all at once.
- **Decoded artwork yields memory under pressure.** On OS memory pressure the in-memory image cache is emptied; the disk cache remains the real store.
- **The fullscreen lyrics player bar spans the full width.** It used to sit inside the screen padding like the lyrics above it.
- **Lyrics are fetched from both providers at once.** LRCLIB and YouTube Music are queried in parallel and both are cached, so switching the provider toggle is instant.
- **Lyrics load before the tab opens.** Every track start prefetches both providers into the session cache, whether or not the Lyrics tab is open, so the list is already there on the first open or after skipping back to a track played earlier.
- **Lyrics fail honestly.** When a provider comes back with nothing, the other provider's lyrics are shown instead of an empty screen; a network failure now reads "Couldn't load lyrics" with a Retry button rather than the same "No lyrics found" shown for tracks that simply have none.
- **Song titles use the rounded Google Sans Flex.** Track, shelf and now-playing titles now use the local variable font with its ROND axis at maximum; body and labels keep the standard cut for readability.
- **Info tab text is selectable.** Text in the Now Playing Info tab and the song-info modal can be selected and copied.
- **Artist matches show in the main search results.** An artist whose name matches the query now appears in the All view instead of only behind the Artists chip.
- **Artist pages use a collapsing banner.** The name sits over the banner with a gradient scrim and shrinks into the pinned app bar as you scroll; the back button comes from the bar with proper safe-area handling.
- **Artist actions have a clear hierarchy.** A prominent Play all button, with Shuffle and Mix as tonal icon buttons and Subscribe beside the subscriber count.
- **Artist pages cap their width on large screens.** Content is constrained instead of stretching edge to edge.
- **Artist bios expand in place.** The silent 600-character cut-off is replaced by a four-line preview with a Show more toggle.
- **Section headers are consistent.** "Top songs" and "About" share one header style with the See all action.
- **One playlist page for every way in.** The same playlist opened from a home shelf, a quick pick, a search result or an artist page used to show a different header, and sometimes a missing creator or count, than when opened from the library; every entry now opens the same page with the same title, creator, cover, subtitle and track actions, only playlists the account can edit offer rename, delete and track removal, and Back returns to the screen it was opened from.
- **Menus use Material 3 Expressive popups.** The three-dot menus in the Now Playing and Library headers and on track rows now open as Material 3 Expressive popup menus instead of the custom spring pill stacks.
- **Scrolling is smoother.** Lists, rails and the settings page now use the silky scroll behavior, so wheel and touch scrolling glide instead of stepping.
- **The Up next reorder handle appears on hover.** It used to sit on every row; it now springs in together with the row's ⋮ menu and hides when the pointer leaves.

## [0.3.0] — 2026-10-22

### Added

- **A first-run setup.** A fresh install opens with a short guided flow: what the app is, the sign-in (browser window, one-click import from the system browser, or a pasted cookie), and the choices that shape it (accent color, reduced motion, high contrast, Last.fm — with its sign-in right there). It is skipped for good once it is done, and an account that is already signed in never sees it.
- **The setup can be run again.** A "First-run setup" section at the bottom of Settings puts the guided flow back, so the welcome, the sign-in and the appearance choices can be walked through whenever you like.
- **A Last.fm token can be renewed in place.** The setup and the settings card now offer "Get a new token" while signing in, so an expired token no longer means leaving the settings and coming back to start the handshake over.
- **The credentials live in the platform secret store.** The YouTube cookie, the session token and the Last.fm credentials used to sit in a plain-text `auth.properties` next to the app settings; they now go to the platform's secret store (the keyring on Linux). The old file is migrated into the store on the first start and deleted — and if no keyring is available (no session daemon), the file stays as the fallback instead of losing the session.
- **The liked list says when it is short.** YouTube's playlist header counts every song of the playlist while its shelf only serves the ones it can render, so the library, the opened liked-songs playlist and the home list now say how many of the playlist's songs could be loaded ("500 of 524 songs loaded") whenever the two differ.

### Fixed

- **Switching tabs in the Now Playing view keeps the lyrics where you left them.** The tab page (and the lyrics list with it) is disposed when another tab is selected, so the list came back at the top; the scroll position now lives above the tab strip and is restored.
- **Reduce motion no longer breaks the scrolling.** A zero-length scroll animation is rejected by the framework, so the lyrics' follow-scroll and the rail arrows threw instead of moving; they jump now.

### Changed

- **One account card in the settings.** The account name and the sign-in live in the same card now, instead of two cards in two sections.
- **The settings file stays readable.** The app's caches (track credits, play counts, remembered recents, artist avatars) used to be stored as escaped JSON in `config.properties`; they now live in their own JSON files next to it, and the old properties are moved over on the first start.
- **One sign-in, no Data API.** The Google OAuth client (and the client id/secret it needed) and the YouTube Data API are gone; the browser-cookie session alone covers playback, listening history and the whole library. Playlists, liked songs, recent activity and followed artists, and every write on them (create, rename or delete a playlist, add or remove a track, subscribe), now run over InnerTube.
- **The liked songs' card and page show YouTube's own cover.** The app fetches the liked-music playlist's artwork and uses it both for the library's "Liked songs" card and for the opened playlist, which used to paint a mosaic of the first songs instead of the playlist's own cover.
- **The liked songs show up once.** The library's third tab and the feed's "Liked Music" card only repeated the liked list the home already shows in its own column, so both are gone.
- **Long lists load in full.** The liked-songs list, the playlist tracks and a playlist opened from home are served one shelf page at a time, so the app follows each list's own continuation: the whole liked-songs list loads instead of the first 25, and a long playlist shows every song instead of the first 100, each row keeping the running time the shelf shows next to the title.
- **The liked-songs list is YouTube's "Liked Music" playlist, in like order.** The list is the playlist the YouTube Music sidebar links to as *Liked songs* — and nothing else, so every row is a song that playlist holds — read in the playlist's own "Newest first" order, so it runs newest-like first like the old Data API list did (the first paint included, not just the full reload). The library reports the playlist's own count from its header ("524 songs"), the way YouTube Music does, and every row keeps the running time the shelf shows next to the title. The walk follows the shelf's continuation to its end, and a page that comes back with fewer rows than the others is fetched once more, so a short response cannot silently drop songs.

## [0.2.2] — 2026-10-18

### Changed

- Discord Rich Presence artwork now center-crops video thumbnails: `discordArtwork` rewrites any googleusercontent `=w-h` URL to `=w540-h540-l90-rj`, forcing YouTube's image server to center-crop non-square (4:3 / 16:9) video thumbnails instead of sending no cover art at all. Previously only already-square artwork was sent, so videos with no square thumbnail showed no Discord cover.
- Home shelves no longer repeat mixes: mixes lifted into "Albums made for you" are filtered out of leftover shelves, so a mood/playlist shelf no longer shows the same cards twice.
- Home section spacing is now even: all home sections are separated by a consistent vertical gap (`homeSectionSpacing`) instead of mixed 12/16/20px gaps.
- Hide the "Liked songs" shelf from home leftovers: the app already shows its own liked songs list in the personal block, so the feed's "Liked songs" Auto Playlist shelf is filtered out instead of appearing twice.

## [0.2.1] — 2026-10-18

### Added

- Lazy load-more for home rows: shelves that carry a continuation token get a "Load more" action under the row; tapping it fetches the next page and appends it to the shelf in place.

### Changed

- Home shelves no longer repeat mixes: mixes lifted into "Albums made for you" are filtered out of leftover shelves, so a mood/playlist shelf no longer shows the same cards twice.
- The app version/build (`NixieTube 0.2.1+N`) is embedded at compile time via `--dart-define=APP_VERSION` and shown at the bottom of Settings, instead of hardcoded text. CI derives it from `pubspec.yaml`.

### Fixed

- The Last.fm session survives a restart: `LastFmService` never refreshed its in-memory status after construction, so on every app launch it reported "disabled" even though the session key was persisted — the settings card showed the login UI and asked to log in again. The constructor now calls `refreshStatus()`, so a stored session key is picked up immediately.

## [0.2.0] — 2026-10-18

### Added

- Durations now show in the Up-next list for unplayed tracks: the signed-in queue pass stamps lengths from the per-row watch-next read it already makes (zero extra requests).
- `explore()`, `charts()` (country plus the worldwide Top 100), `historySnapshot()`, and `watchInfo`/`watchInfos` — one watch-next read that returns the like state and every queue-row length it carries.
- Home is organized into fixed sections — personal picks and Jump back in, Discover, Listen Again, Forgotten favorites, New releases, Albums made for you, `Trending in <country>` and `Trending globally` — with a multi-column `TrackColumns` rail and a ranked quick-picks pool seeded from watch history and deduped by artwork.
- `explicit` flags parsed from `MUSIC_EXPLICIT_BADGE`, shown in the player bar, track rows and rail cards.

### Changed

- Covers now render whole: no client-side center-crop and no letterbox-bar trimming. Square tiles use YouTube's own square art (or the fetched album cover) and cover-fit the frame; a video still is only cropped when no square art exists for it.
- `maxResGuess` prefers the 1280×720 `maxresdefault` still, error pages are rejected, and square-cover resolution checks the watch-next row's own last thumbnail first, falls back to album art, and never condemns a track for the session on a transport blip or a throttling error body.
- Soft thumbnails fixed: tiles decode at the render's own pixel size (short side × device pixel ratio) so the cover fit no longer upscales a 16:9 frame into a blurry square. The size is read from the PNG header, never a full decode.
- The player refuses to open a stream when the startup probe finds mpv missing instead of spinning until the play timeout; session restore runs on a worker isolate so a large saved queue never stalls startup.
- Bulk `updateTrackDurations`/`updateTrackMetadata` restamp queue rows in one emission.
- Discord is now pure Dart: a small IPC client (`lib/sys/discord_ipc.dart`) replaces the Rust-bridge-backed package: no `flutter_rust_bridge`, no cargokit native library, and nothing to download at build time.
- Because we own the socket there is no one-shot client singleton any more: changing the application id takes effect immediately, a failed connect can't leave a half-built client behind, and the presence recovers from a restart instead of requiring one.
- Selectable status line: App Name, Song Title, Song Artist or Song Album, persisted across launches.
- MPRIS uniform periodic retry loop (fixed 10 s, injectable for tests) instead of a backoff ladder that could give up. A name held by another instance is retried rather than abandoned, a dropped connection is re-claimed via a liveness ping, and repeated failed connects no longer leak artwork stores.
- Shared HTTP client gained a retry interceptor for transient statuses and transport failures (honouring `Retry-After`) plus per-host connection caps; `post()` degrades gracefully on a sustained outage instead of throwing a raw exception into the UI.
- Track metadata, play counts and artist avatars are cached across launches.
- Theme remembers the system accent color; settings gain an "Underline links" toggle and order Google OAuth before the cookie sign-in.
- `systemd-inhibit` sleep lock held while playing, released on pause/stop/quit and by the child process if the app ever dies.
- The release job checks out the repository, so it can read the changelog.
- Release notes are taken from the matching section of `CHANGELOG.md` instead of being generated from commit messages; a missing section fails the release rather than shipping an empty one.

### Fixed

- A stream that dies mid-playback now recovers: the backend's own error event was never wired up, so the whole retry/backoff path was unreachable — a refused stream just stopped with nothing to say why. Engine errors now reach the controller, which re-resolves under a fresh visitor and resumes where it left off, restarts the backend stack once as last resort, and otherwise reports the backend's real reason instead of a blanket failure. Hung opens time out at 20 s instead of spinning forever.
- State delivery is re-entrancy safe: `_update` broadcasts synchronously to listeners, and a listener (`AppState._onPlayerState` → `_stampQueueMetadata` → `updateTrackRatings`) could call back into `_update` mid-delivery, crashing with `Cannot fire new event`. Nested updates are now deferred to a microtask instead of re-entering the broadcast controller.
- A lost IPC link recovers on its own: Discord refuses a new handshake for roughly half a minute after a session ends, so the old fixed 10s retry only ever landed inside that window and the presence stayed dead for the rest of the run — the status line then looked frozen no matter what you picked. Retries now back off, waiting out the window before probing again.
- Teardown follows the protocol: the session is closed with the CLOSE opcode rather than a `{"cmd":"CLOSE"}` frame, which Discord rejects with `4000 Payload requires a nonce`. Frame reassembly and the handshake completer now belong to a single session, so a reply still in flight from a closing socket can no longer be mistaken for the next connection's answer.
- The status line is sent as the activity's `name`: Discord fills that field in with the *application* name when it is missing — confirmed on the live client, which answers an activity sent without one with `"name":"NixieTube"` — so the picker had no visible effect until the choice went on the wire. The song and its artist stay on the two lines below it.
- Connection failures report the real cause (`error: Invalid Client ID`, `no Discord IPC socket reachable`, `no READY from Discord`) instead of a bare "idle".
- Disabling and re-enabling the presence works again: the presence re-initializes and reconnects; the retry timer re-pushes the current activity after a drop.

## [0.1.1] — 2026-10-12

### Added

- Desktop release of the Flutter client: playback with queue, shuffle, prefetch and radio, library and likes, search, lyrics, artwork tiles, MPRIS media keys, Discord Rich Presence, system tray, Last.fm scrobbling, and sign-in via Google OAuth or browser cookies.

## [0.1.0]

### Added

- First release of the Flutter port of NixieTube.

[0.2.2]: https://github.com/gregorio/nixietube/compare/v0.2.1...v0.2.2 [0.2.1]: https://github.com/gregorio/nixietube/compare/v0.2.0...v0.2.1 [0.2.0]: https://github.com/gregorio/nixietube/compare/v0.1.2...v0.2.0 [0.1.1]: https://github.com/gregorio/nixietube/compare/v0.1.0...v0.1.1 [0.1.0]: https://github.com/gregorio/nixietube/compare/8eb0b5a...v0.1.0
