package dev.t2h.nixietube

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.widget.Toast
import android.content.ComponentName
import android.os.Build
import android.os.PowerManager
import java.lang.reflect.Modifier
import android.util.Log
import android.webkit.CookieManager
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.engine.FlutterEngine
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
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "nixietube/app_icon",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "setIcon" -> {
                    val alias = call.argument<String>("alias")
                    if (alias == null || alias !in launcherIcons) {
                        result.error("unknown_alias", "no icon alias $alias", null)
                    } else {
                        applyLauncherIcon(alias)
                        result.success(alias)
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

    /**
     * Shows [alias] on the launcher and hides the others.
     *
     * The new entry is enabled before the old ones are disabled, so the app
     * never has zero launcher icons; the app itself is not restarted
     * ([DONT_KILL_APP]), and the launcher repaints the icon when it next
     * reloads its shortcuts.
     */
    private fun applyLauncherIcon(alias: String) {
        val wanted = ComponentName(this, "$packageName.$alias")
        packageManager.setComponentEnabledSetting(
            wanted,
            PackageManager.COMPONENT_ENABLED_STATE_ENABLED,
            PackageManager.DONT_KILL_APP,
        )
        for (other in launcherIcons) {
            if (other == alias) continue
            packageManager.setComponentEnabledSetting(
                ComponentName(this, "$packageName.$other"),
                PackageManager.COMPONENT_ENABLED_STATE_DISABLED,
                PackageManager.DONT_KILL_APP,
            )
        }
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

    override fun onDestroy() {
        // Closing the app closes it for good: when the user finishes the
        // activity (back gesture), tell Dart to stop playback and take the
        // media notification down, so the notification panel ends in the
        // same state a fully closed app leaves behind. The audio_service
        // engine outlives the activity, so the call still lands in Dart.
        if (isFinishing) {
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
