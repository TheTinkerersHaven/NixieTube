package dev.t2h.nixietube

import android.content.Intent
import android.net.Uri
import android.util.Log
import android.view.KeyEvent
import androidx.media3.common.MediaItem
import androidx.media3.common.MediaMetadata
import androidx.media3.exoplayer.ExoPlayer
import androidx.media3.session.MediaLibraryService
import androidx.media3.session.MediaLibraryService.MediaLibrarySession
import androidx.media3.session.MediaSession
import com.google.common.util.concurrent.ListenableFuture
import java.io.File
import java.util.concurrent.CompletableFuture
import java.util.concurrent.Executor
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.json.JSONArray
import org.json.JSONObject

/**
 * Media3 playback resumption for the System UI player.
 *
 * audio_service presents a legacy MediaSessionCompat session, which the
 * System UI resumption tile does not discover: after the service is
 * terminated (or the device rebooted) it looks for a MediaLibraryService
 * and asks it for the last playlist through onPlaybackResumption. This
 * service answers that query from the same two files Dart persists the
 * session to (playback-queue.json / playback-session.json under the app
 * config dir), so the tile can show the song that was left.
 *
 * Actual audio never goes through this service's player: a resumption
 * play is bridged to audio_service's media-button receiver, which starts
 * the legacy service, warms the Flutter engine and lands in Dart's
 * prepare/play handlers — the restore-and-play implemented there. The
 * session player here exists only because a MediaLibrarySession needs
 * one; the items it carries are metadata for the tile, not sources.
 */
class ResumptionService : MediaLibraryService() {
    private var session: MediaLibrarySession? = null
    private var exoPlayer: ExoPlayer? = null
    private val executor = Executors.newSingleThreadExecutor()

    override fun onCreate() {
        super.onCreate()
        val created = ExoPlayer.Builder(this).build()
        exoPlayer = created
        val callback = object : MediaLibrarySession.Callback {
            // Media3 1.4.1 has no isForPlayback flag: this also answers
            // metadata-only queries (the tile after a reboot), so it must
            // not start anything. The bridge lives in BridgingPlayer.play,
            // which the framework calls only on an actual play request.
            override fun onPlaybackResumption(
                mediaSession: MediaSession,
                controller: MediaSession.ControllerInfo,
            ): ListenableFuture<MediaSession.MediaItemsWithStartPosition> {
                val future = SimpleFuture<MediaSession.MediaItemsWithStartPosition>()
                executor.execute {
                    future.complete(restorePlaylist())
                }

                return future
            }

            override fun onMediaButtonEvent(
                mediaSession: MediaSession,
                controllerInfo: MediaSession.ControllerInfo,
                intent: Intent,
            ): Boolean {
                // Media buttons belong to the legacy session that is
                // actually playing; this service only borrowed the
                // receiver to be discoverable for resumption.
                @Suppress("DEPRECATION")
                val event = intent.getParcelableExtra<KeyEvent>(Intent.EXTRA_KEY_EVENT)
                if (event != null) {
                    forwardToLegacy(event)
                }

                return true
            }
        }
        session = MediaLibrarySession.Builder(this, BridgingPlayer(created), callback).build()
    }

    override fun onGetSession(
        controllerInfo: MediaSession.ControllerInfo,
    ): MediaLibrarySession? = session

    override fun onDestroy() {
        session?.player?.release()
        session?.release()
        session = null
        exoPlayer = null
        executor.shutdownNow()
        super.onDestroy()
    }

    /**
     * The saved queue as Media3 items, at the saved index and position —
     * the same trust rules Dart's restore_session applies: the saved row
     * when it still holds the saved track, else the first row carrying
     * its id, else the top with no position.
     */
    private fun restorePlaylist(): MediaSession.MediaItemsWithStartPosition {
        val empty = MediaSession.MediaItemsWithStartPosition(mutableListOf(), 0, 0)
        try {
            val configDir = File(filesDir, "config")
            val cursorFile = File(configDir, "playback-session.json")
            val queueFile = File(configDir, "playback-queue.json")
            if (!queueFile.exists() && !cursorFile.exists()) return empty

            val cursor = if (cursorFile.exists()) {
                JSONObject(cursorFile.readText())
            } else {
                JSONObject()
            }
            val queueJson = when {
                cursor.has("queue") -> cursor.optJSONArray("queue") ?: JSONArray()
                queueFile.exists() -> JSONObject(queueFile.readText()).optJSONArray("queue")
                    ?: JSONArray()
                else -> JSONArray()
            }
            if (queueJson.length() == 0) return empty

            val items = mutableListOf<MediaItem>()
            for (i in 0 until queueJson.length()) {
                val track = queueJson.optJSONObject(i) ?: continue
                val videoId = track.optString("videoId")
                if (videoId.isEmpty()) continue
                var artwork: Uri? = null
                var bestWidth = -1
                val thumbs = track.optJSONArray("thumbnails")
                if (thumbs != null) {
                    for (j in 0 until thumbs.length()) {
                        val thumb = thumbs.optJSONObject(j) ?: continue
                        val width = thumb.optInt("width", 0)
                        val url = thumb.optString("url")
                        if (url.startsWith("http") && width >= bestWidth) {
                            artwork = Uri.parse(url)
                            bestWidth = width
                        }
                    }
                }
                val artists = track.optJSONArray("artists")
                val artistNames = mutableListOf<String>()
                if (artists != null) {
                    for (j in 0 until artists.length()) {
                        val name = artists.optJSONObject(j)?.optString("name").orEmpty()
                        if (name.isNotEmpty()) artistNames.add(name)
                    }
                }
                val durationSec = track.optLong("durationSec", 0)
                val metadata = MediaMetadata.Builder()
                    .setTitle(track.optString("title"))
                    .setArtist(artistNames.joinToString(", "))
                    .setAlbumTitle(track.optJSONObject("album")?.optString("name").orEmpty())
                    .apply {
                        if (artwork != null) setArtworkUri(artwork)
                        if (durationSec > 0) setDurationMs(durationSec * 1000)
                    }
                    .build()
                items.add(
                    MediaItem.Builder()
                        .setMediaId(videoId)
                        .setMediaMetadata(metadata)
                        .build(),
                )
            }
            if (items.isEmpty()) return empty

            val cursorIndex = cursor.optInt("index", -1)
            val cursorId = cursor.optString("videoId")
            val named = cursorIndex in items.indices &&
                (cursorId.isEmpty() || items[cursorIndex].mediaId == cursorId)
            val byId = if (cursorId.isEmpty()) {
                -1
            } else {
                items.indexOfFirst { it.mediaId == cursorId }
            }
            val index = if (named) cursorIndex else if (byId >= 0) byId else 0
            var positionMs = if (named || byId >= 0) cursor.optLong("positionMs", 0) else 0
            val durationMs = items[index].mediaMetadata.durationMs
            if (durationMs != null && durationMs > 0 && positionMs > durationMs) {
                positionMs = durationMs
            }
            if (positionMs < 0) positionMs = 0

            return MediaSession.MediaItemsWithStartPosition(items, index, positionMs)
        } catch (error: Exception) {
            Log.w("NixieTube", "resumption playlist restore failed: $error")

            return empty
        }
    }

    /**
     * Asks the legacy session to play, as a headset play press would.
     */
    private fun resumeLegacyPlayback() {
        forwardToLegacy(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PLAY))
    }

    /**
     * The session player: a forwarding wrapper over the dummy ExoPlayer
     * whose transport calls are bridged to the legacy session that is
     * actually playing. The dummy's own timeline never carries audio
     * (resumption items name no source), so play/pause/next/previous are
     * the controls that mean anything here; seeks stay on the dummy.
     */
    private inner class BridgingPlayer(player: androidx.media3.common.Player) :
        androidx.media3.common.ForwardingPlayer(player) {
        override fun play() {
            resumeLegacyPlayback()
            super.play()
        }

        override fun pause() {
            forwardToLegacy(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PAUSE))
            super.pause()
        }

        override fun seekToNextMediaItem() {
            forwardToLegacy(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_NEXT))
            super.seekToNextMediaItem()
        }

        override fun seekToPreviousMediaItem() {
            forwardToLegacy(KeyEvent(KeyEvent.ACTION_DOWN, KeyEvent.KEYCODE_MEDIA_PREVIOUS))
            super.seekToPreviousMediaItem()
        }
    }

    /**
     * Hands a media-button event to audio_service's service by starting
     * it directly: its onStartCommand routes the event into the legacy
     * session, whose Dart handler then restores and plays. Direct, so
     * the two manifest receivers for MEDIA_BUTTON never race: the legacy
     * receiver (which lost its intent-filter to Media3's uniqueness
     * check, verified on device) no longer sees these events at all.
     */
    private fun forwardToLegacy(event: KeyEvent) {
        try {
            val intent = Intent(Intent.ACTION_MEDIA_BUTTON).apply {
                setClassName(
                    packageName,
                    "com.ryanheise.audioservice.AudioService",
                )
                putExtra(Intent.EXTRA_KEY_EVENT, event)
            }
            androidx.core.content.ContextCompat.startForegroundService(this, intent)
        } catch (error: Exception) {
            Log.w("NixieTube", "resumption handoff to the player failed: $error")
        }
    }

    /** A [ListenableFuture] over [CompletableFuture] (no Guava needed). */
    private class SimpleFuture<T> : ListenableFuture<T> {
        private val delegate = CompletableFuture<T>()

        fun complete(value: T) {
            delegate.complete(value)
        }

        override fun addListener(listener: Runnable, executor: Executor) {
            delegate.whenCompleteAsync({ _, _ -> listener.run() }, executor)
        }

        override fun cancel(mayInterruptIfRunning: Boolean): Boolean =
            delegate.cancel(mayInterruptIfRunning)

        override fun isCancelled(): Boolean = delegate.isCancelled

        override fun isDone(): Boolean = delegate.isDone

        override fun get(): T = delegate.get()

        override fun get(timeout: Long, unit: TimeUnit): T = delegate.get(timeout, unit)
    }
}
