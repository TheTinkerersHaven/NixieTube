package dev.t2h.nixietube

import android.Manifest
import android.content.ClipData
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.os.Bundle
import android.widget.Toast
import android.content.ComponentName
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.os.SystemClock
import java.io.File
import java.lang.reflect.Modifier
import android.util.Log
import android.view.HapticFeedbackConstants
import android.webkit.CookieManager
import androidx.core.content.FileProvider
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodChannel

/**
 * Hosts the Flutter UI, gives audio_service its shared engine, and lets
 * Dart read the WebView cookie jar.
 *
 * The media session (notification, lock screen, Android Auto, headset
 * buttons) runs in an Android service that may outlive the activity, so
 * the activity has to hand it the same FlutterEngine instead of owning a
 * private one. AudioServiceActivity provides that plumbing; inheriting
 * from it is the whole integration.
 */
class MainActivity : AudioServiceActivity() {
    private var flutterEngine: FlutterEngine? = null

    /** Links received before Dart subscribed to the event channel. */
    private val pendingLinks = mutableListOf<String>()

    /** The Dart side's link sink, or null before it listens. */
    private var linksSink: EventChannel.EventSink? = null

    /** Request code for the Android 13+ notification permission. */
    private val notificationsRequest = 1001

    /**
     * Cookie reader for the in-app sign-in page.
     *
     * `CookieManager.getCookie(url)` returns every cookie set for that
     * URL, HttpOnly ones included: unlike `document.cookie` it reads the
     * cookie store itself, which is where the YouTube session cookies
     * (`SAPISID`, `__Secure-1PSID`, …) that InnerTube authenticates with
     * live. Without this channel a phone would have to sign in on a
     * computer and paste the header by hand.
     */
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        this.flutterEngine = flutterEngine
        // Discord Social SDK bridge (AIDL RPC to the installed Discord app).
        flutterEngine.plugins.add(DiscordSdkPlugin())
        // Haptics: the app's semantic verbs map onto Android's action-oriented
        // HapticFeedbackConstants through View.performHapticFeedback, which
        // lets the platform tune each effect to the device, falls back when
        // an effect is unsupported, honours the system touch-feedback
        // setting and needs no VIBRATE permission.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/haptics",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "perform" -> {
                    val effect = (call.arguments as? String)
                        ?: (call.arguments as? Map<*, *>)?.get("effect") as? String
                    if (effect == null) {
                        result.error("no_effect", "no haptic effect", null)
                    } else {
                        performHaptic(effect)
                        result.success(null)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // m3e_core's own haptics plugin drives its sliders and trackers
        // through this channel with raw Vibrator compositions, which ignore
        // the system touch-feedback setting. Replace its handler with one
        // that routes the same drag texture and detent ticks through
        // performHapticFeedback instead.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "m3e_haptics/haptics",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "vibrate" -> {
                    val type = call.argument<String>("type") ?: ""
                    val effect = when (type) {
                        "dragTexture" -> "frequentTick"
                        "tickCrossing" -> "select"
                        "bookendLower" -> "thresholdDeactivate"
                        "bookendUpper" -> "thresholdActivate"
                        else -> "tap"
                    }
                    performHaptic(effect)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/cookies",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookies" -> {
                    val url = call.argument<String>("url")
                        ?: "https://music.youtube.com"
                    result.success(CookieManager.getInstance().getCookie(url))
                }
                "clearCookies" -> {
                    // Signing out has to take Google's session with it:
                    // the in-app sign-in page reads this same jar, so
                    // without this the next "Sign in with Google" hands
                    // back the account that just signed out — and a second
                    // person can adopt it one tap after opening the app.
                    CookieManager.getInstance().removeAllCookies(null)
                    CookieManager.getInstance().flush()
                    result.success(true)
                }
                else -> result.notImplemented()
            }
        }
        // Notification permission: Android 13+ suppresses the playback
        // notification, foreground-service one included, until the user
        // grants it. Dart asks once at startup and reposts the media
        // state when the answer is yes.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/permissions",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "notificationsGranted" -> result.success(hasNotificationPermission())
                "requestNotifications" -> {
                    if (hasNotificationPermission() || Build.VERSION.SDK_INT < 33) {
                        result.success(true)
                    } else {
                        requestPermissions(
                            arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                            notificationsRequest,
                        )
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Launcher icon: android cannot repaint an icon at runtime, so the
        // manifest carries one activity-alias per hue and this channel turns
        // the one closest to the phone's accent on (see lib/sys/app_icon.dart).
        // The switch is only recorded here, never applied: disabling the
        // alias this activity was launched through makes the system finish
        // the activity even with DONT_KILL_APP, which drops a first-run
        // user back at the launcher seconds after the accent arrives.
        // [applyPendingLauncherIcon] runs it when the user leaves the app
        // (onUserLeaveHint) or the activity is finishing anyway.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/app_icon",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setIcon" -> {
                    val alias = call.argument<String>("alias")
                    if (alias == null || alias !in launcherIcons) {
                        result.error("unknown_alias", "no icon alias $alias", null)
                    } else if (isDebuggable) {
                        // Debug builds keep their dedicated debug launcher icon
                        // so they never blend in with the release app.
                        result.success(defaultLauncherIcon)
                    } else {
                        pendingLauncherIcon = alias
                        result.success(alias)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Android updates: Dart downloads the ABI-matching APK, then this
        // channel validates it and opens the system package installer.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/updater",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "supportedAbis" -> result.success(Build.SUPPORTED_ABIS.toList())
                "installApk" -> {
                    val path = call.argument<String>("path")
                    if (path == null) {
                        result.error("no_apk", "no APK path", null)
                    } else {
                        try {
                            result.success(installApk(path))
                        } catch (error: Exception) {
                            result.error("install_failed", error.message, null)
                        }
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Share panel: the menus hand a track's or a record's link to the
        // system chooser, which is the only way a link reaches another app
        // without the clipboard (see lib/sys/share.dart).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/share",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "share" -> {
                    val text = call.argument<String>("text")
                    if (text == null) {
                        result.error("no_text", "nothing to share", null)
                    } else {
                        val subject = call.argument<String>("subject")
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TEXT, text)
                            if (subject != null) putExtra(Intent.EXTRA_SUBJECT, subject)
                        }
                        startActivity(
                            Intent.createChooser(send, subject ?: "Share"),
                        )
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // System toast: app news on Android is drawn by the system over
        // whatever is on screen, clear of the navigation bar and the
        // transport (see lib/sys/toast.dart).
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/toast",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "show" -> {
                    val text = call.argument<String>("text")
                    if (text == null) {
                        result.error("no_text", "nothing to toast", null)
                    } else {
                        Toast.makeText(this, text, Toast.LENGTH_LONG).show()
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
        // Wake lock: audio_service holds a PARTIAL_WAKE_LOCK for as long
        // as its foreground service plays, and only lets go of it on
        // pause when `androidStopForegroundOnPause` is set — which Dart
        // cannot set, because the plugin's own foreground restart then
        // throws on Android 12+ when playback resumes from the
        // notification. The playback notification must survive a pause,
        // so the lock is released here instead, and the plugin takes it
        // again by itself on the next play.
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/lifecycle",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "releaseWakeLock" -> {
                    releaseMediaWakeLock()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }

        // Links the app was launched or re-focused with: YouTube and
        // YouTube Music videos/playlists. The sink is null until Dart
        // subscribes, so a cold start is buffered and delivered on
        // onListen instead of being dropped.
        EventChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/links",
        ).setStreamHandler(
            object : EventChannel.StreamHandler {
                override fun onListen(
                    arguments: Any?,
                    events: EventChannel.EventSink?,
                ) {
                    if (events == null) {
                        linksSink = null
                        return
                    }
                    linksSink = events
                    val pending = pendingLinks.toList()
                    pendingLinks.clear()
                    for (link in pending) events.success(link)
                }

                override fun onCancel(arguments: Any?) {
                    linksSink = null
                }
            },
        )
    }

    /**
     * Plays one of the app's semantic haptic effects through the window's
     * decor view. The constants are action-oriented so the platform can pick
     * the right actuator response, and older releases fall back to the
     * closest effect they know.
     */
    private fun performHaptic(effect: String) {
        val constant = hapticConstant(effect)
        window?.decorView?.performHapticFeedback(constant)
    }

    /** The [HapticFeedbackConstants] value for one semantic effect. */
    private fun hapticConstant(effect: String): Int = when (effect) {
        "tap" -> HapticFeedbackConstants.VIRTUAL_KEY
        "toggleOn" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.TOGGLE_ON
            else HapticFeedbackConstants.VIRTUAL_KEY
        "toggleOff" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.TOGGLE_OFF
            else HapticFeedbackConstants.VIRTUAL_KEY
        "select" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.SEGMENT_TICK
            else HapticFeedbackConstants.CLOCK_TICK
        "frequentTick" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.SEGMENT_FREQUENT_TICK
            else HapticFeedbackConstants.CLOCK_TICK
        "longPress" -> HapticFeedbackConstants.LONG_PRESS
        "contextClick" -> HapticFeedbackConstants.CONTEXT_CLICK
        "gestureStart" ->
            if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.GESTURE_START
            else HapticFeedbackConstants.VIRTUAL_KEY
        "gestureEnd" -> when {
            Build.VERSION.SDK_INT >= 30 -> HapticFeedbackConstants.GESTURE_END
            Build.VERSION.SDK_INT >= 27 -> HapticFeedbackConstants.VIRTUAL_KEY_RELEASE
            else -> HapticFeedbackConstants.VIRTUAL_KEY
        }
        "thresholdActivate" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.GESTURE_THRESHOLD_ACTIVATE
            else HapticFeedbackConstants.CLOCK_TICK
        "thresholdDeactivate" ->
            if (Build.VERSION.SDK_INT >= 34) HapticFeedbackConstants.GESTURE_THRESHOLD_DEACTIVATE
            else HapticFeedbackConstants.CLOCK_TICK
        "dragStart" -> when {
            Build.VERSION.SDK_INT >= 34 -> HapticFeedbackConstants.DRAG_START
            Build.VERSION.SDK_INT >= 30 -> HapticFeedbackConstants.GESTURE_START
            else -> HapticFeedbackConstants.LONG_PRESS
        }
        "confirm" ->
            if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM
            else HapticFeedbackConstants.VIRTUAL_KEY
        "reject" ->
            if (Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.REJECT
            else HapticFeedbackConstants.LONG_PRESS
        "subtle" -> HapticFeedbackConstants.CLOCK_TICK
        else -> HapticFeedbackConstants.VIRTUAL_KEY
    }

    /**
     * Releases the playback wake lock held by audio_service.
     *
     * The lock is a private field of the plugin's service, which this
     * package cannot change, so it is reached reflectively. Release builds
     * are R8-shrunk, and R8 renames members it is not told to keep, so the
     * fields are found by type instead of by name: the service's own static
     * self-reference, then its `PowerManager.WakeLock`. Every step is
     * best-effort: a plugin update that changes either shape must leave
     * playback working, just without the extra battery saving.
     */
    private fun releaseMediaWakeLock() {
        try {
            val serviceClass = Class.forName("com.ryanheise.audioservice.AudioService")
            val instance = serviceClass.declaredFields
                .firstOrNull { Modifier.isStatic(it.modifiers) && it.type == serviceClass }
                ?.apply { isAccessible = true }
                ?.get(null) ?: return
            val lock = serviceClass.declaredFields
                .firstOrNull { PowerManager.WakeLock::class.java.isAssignableFrom(it.type) }
                ?.apply { isAccessible = true }
                ?.get(instance) as? PowerManager.WakeLock ?: return
            if (lock.isHeld) lock.release()
        } catch (error: Exception) {
            Log.w("NixieTube", "wake lock not released: $error")
        }
    }

    /** The launcher entries declared in the manifest, one per icon colour. */
    private val launcherIcons =
        listOf("IconNeutral") + (0 until 8).map { "IconHue$it" }

    /** The alias the manifest enables before any accent has been read. */
    private val defaultLauncherIcon = "IconHue0"

    companion object {
        /**
         * The alias Dart asked for, waiting until the user leaves the app.
         *
         * Static so it survives an activity recreation inside the same
         * process: Dart only sends each alias once per run, so a pending
         * switch lost with one instance would never be re-sent.
         */
        private var pendingLauncherIcon: String? = null

        /** How long after a switch a destroy is still blamed on it. */
        private const val iconSwitchGuardMs = 10_000L
    }

    /** Uptime of the last actual alias switch, for [onDestroy]'s guard. */
    private var launcherIconChangedAtMs = 0L

    /**
     * Applies the alias recorded by the `setIcon` channel, if any.
     *
     * Called from [onUserLeaveHint] — Home or Recents, which is also the
     * only moment the launcher icon is anybody's business — and from
     * [onDestroy] when the activity is finishing anyway. Never from the
     * channel call itself: disabling the alias the running activity was
     * launched through finishes that activity (measured on a stock
     * emulator: the task vanished seconds after the first accent-driven
     * switch), and [PackageManager.DONT_KILL_APP] only protects the
     * process, not the activity record.
     */
    private fun applyPendingLauncherIcon() {
        val alias = pendingLauncherIcon ?: return
        pendingLauncherIcon = null
        if (launcherIcons.all { isLauncherIconEnabled(it) == (it == alias) }) {
            return
        }
        // The new entry is enabled before the old ones are disabled, so
        // the app never has zero launcher icons. Unchanged entries are
        // left alone: on a fresh install the red alias is already the
        // only enabled one, and rewriting every alias just to reapply
        // that state would be a switch with no visible effect.
        setLauncherIconEnabled(alias, true)
        for (other in launcherIcons) {
            if (other != alias) setLauncherIconEnabled(other, false)
        }
        launcherIconChangedAtMs = SystemClock.uptimeMillis()
    }

    /** Whether a destroy right now could still be the icon switch's doing. */
    private fun iconSwitchIsRecent(): Boolean {
        val changedAt = launcherIconChangedAtMs
        if (changedAt == 0L) return false
        val elapsed = SystemClock.uptimeMillis() - changedAt

        return elapsed in 0..iconSwitchGuardMs
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        applyPendingLauncherIcon()
    }

    /** True when this APK is a debuggable build. */
    private val isDebuggable: Boolean
        get() = (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE) != 0

    /** The component name for one of the manifest's launcher aliases. */
    private fun launcherComponent(alias: String) =
        ComponentName(this, "${MainActivity::class.java.`package`?.name}.$alias")

    /** Whether [alias] is enabled after manifest defaults are considered. */
    private fun isLauncherIconEnabled(alias: String): Boolean {
        val state = packageManager.getComponentEnabledSetting(launcherComponent(alias))
        return when (state) {
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED -> true
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED_USER,
            PackageManager.COMPONENT_ENABLED_STATE_DISABLED_UNTIL_USED -> false
            else -> alias == defaultLauncherIcon
        }
    }

    /** Changes one alias only when its effective enabled state differs. */
    private fun setLauncherIconEnabled(alias: String, enabled: Boolean) {
        if (isLauncherIconEnabled(alias) == enabled) return
        val state = when {
            enabled && alias == defaultLauncherIcon ->
                PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
            enabled -> PackageManager.COMPONENT_ENABLED_STATE_ENABLED
            alias == defaultLauncherIcon ->
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED
            else -> PackageManager.COMPONENT_ENABLED_STATE_DEFAULT
        }
        packageManager.setComponentEnabledSetting(
            launcherComponent(alias),
            state,
            PackageManager.DONT_KILL_APP,
        )
    }

    /**
     * Validates a downloaded APK and opens Android's package installer.
     * The system still asks the user to confirm the installation and handles
     * the unknown-apps permission prompt where that is required.
     */
    private fun installApk(path: String): Boolean {
        val file = File(path)
        if (!file.isFile) throw IllegalArgumentException("APK not found: $path")
        val archive = packageManager.getPackageArchiveInfo(file.absolutePath, 0)
        if (archive == null || archive.packageName != packageName) {
            throw IllegalArgumentException("The download is not a NixieTube APK")
        }
        val uri: Uri = FileProvider.getUriForFile(
            this,
            "$packageName.fileprovider",
            file,
        )
        val install = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            clipData = ClipData.newRawUri("NixieTube update", uri)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        startActivity(install)

        return true
    }

    /** Whether notifications may be posted (always true below Android 13). */
    private fun hasNotificationPermission(): Boolean =
        Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == notificationsRequest) {
            // Tell Dart whether it can draw the playback notification now.
            try {
                MethodChannel(
                    flutterEngine!!.dartExecutor.binaryMessenger,
                    "nixietube/permissions",
                ).invokeMethod("notificationsResult", hasNotificationPermission())
            } catch (_: Exception) {
            }
        }
    }

    /** Hands a link to Dart now, or buffers it until it listens. */
    private fun offerLink(link: String) {
        val sink = linksSink
        if (sink != null) {
            sink.success(link)
        } else {
            pendingLinks.add(link)
        }
    }

    /** The YouTube/YouTube Music URL an activity intent carries, if any. */
    private fun linkFromIntent(intent: Intent?): String? {
        if (intent?.action != Intent.ACTION_VIEW) return null
        var uri = intent.data
        if (uri == null) {
            val clip = intent.clipData
            if (clip != null && clip.itemCount > 0) uri = clip.getItemAt(0).uri
        }
        if (uri == null) return null
        val scheme = uri.scheme?.lowercase()
        if (scheme != "https" && scheme != "http") return null
        return when (uri.host?.lowercase()) {
            "music.youtube.com",
            "youtube.com",
            "www.youtube.com",
            "m.youtube.com",
            "youtu.be",
            "www.youtu.be",
            -> uri.toString()
            else -> null
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // A fresh creation (a link launch, or a process death) re-delivers
        // the launch intent; a configuration change restores the same
        // activity and must not replay the link.
        if (savedInstanceState == null) {
            linkFromIntent(intent)?.let { offerLink(it) }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        linkFromIntent(intent)?.let { offerLink(it) }
    }

    override fun onDestroy() {
        // Closing the app parks the media session for resumption: Dart
        // stops playback but leaves the paused player published, so
        // Quick Settings keeps a resumption player to offer. The
        // audio_service engine outlives the activity, so the call still
        // lands in Dart. An alias switch applied as the user left can
        // still finish this activity a moment later; that is not a quit,
        // so it must not park a session the user is coming back to.
        // Decide that first: applying a pending switch for a genuine
        // close below would otherwise make it look icon-driven.
        val genuineClose =
            isFinishing && !isChangingConfigurations && !iconSwitchIsRecent()
        if (isFinishing) applyPendingLauncherIcon()
        if (genuineClose) {
            try {
                MethodChannel(
                    flutterEngine!!.dartExecutor.binaryMessenger,
                    "nixietube/lifecycle",
                ).invokeMethod("closeForGood", null)
            } catch (_: Exception) {
            }
        }
        super.onDestroy()
    }
}
