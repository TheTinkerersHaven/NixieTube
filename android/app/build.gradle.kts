import java.io.FileInputStream
import java.util.Properties

plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

/// Release signing material, when the developer has it: the four keys
/// Flutter documents in `android/key.properties` (gitignored), with
/// `storeFile` either absolute or relative to this `android/` directory.
/// Without the file a release build keeps the debug key, so a fresh clone
/// still runs `flutter run --release`.
val keystoreProperties = Properties()
val keystorePropertiesFile = rootProject.file("key.properties")
val hasReleaseSigning = keystorePropertiesFile.exists()
if (hasReleaseSigning) {
    FileInputStream(keystorePropertiesFile).use { keystoreProperties.load(it) }
}

/// One required value from `key.properties`, named in the failure.
fun signingValue(name: String): String =
    keystoreProperties.getProperty(name)?.takeIf { it.isNotBlank() }
        ?: throw GradleException(
            "android/key.properties is missing '$name' (needed for release signing)"
        )

/// Android orders installs by versionCode alone, so a build number that
/// restarts when the version moves on reads as an older app: 0.5.1+10
/// (code 10) would refuse to update 0.5.0+50 (code 50). Fold the version
/// name into the code and leave the build number its own four digits:
/// major * 1e8 + minor * 1e6 + patch * 1e4 + build.
fun monotonicVersionCode(versionName: String, buildNumber: Int): Int {
    val parts = versionName.split(".").map { it.toIntOrNull() ?: 0 }
    return parts.getOrElse(0) { 0 } * 100_000_000 +
        parts.getOrElse(1) { 0 } * 1_000_000 +
        parts.getOrElse(2) { 0 } * 10_000 +
        buildNumber
}

android {
    namespace = "dev.t2h.nixietube"
    compileSdk = flutter.compileSdkVersion
    ndkVersion = flutter.ndkVersion

    compileOptions {
        sourceCompatibility = JavaVersion.VERSION_17
        targetCompatibility = JavaVersion.VERSION_17
    }

    defaultConfig {
        // TODO: Specify your own unique Application ID (https://developer.android.com/studio/build/application-id.html).
        applicationId = "dev.t2h.nixietube"
        // You can update the following values to match your application needs.
        // For more information, see: https://flutter.dev/to/review-gradle-config.
        minSdk = flutter.minSdkVersion
        targetSdk = flutter.targetSdkVersion
        // The version name is folded into the code so it stays monotonic
        // across releases (see monotonicVersionCode). When using split
        // APKs, 1000 * ABI_VERSION is added automatically by Flutter.
        // (https://developer.android.com/studio/build/configure-apk-splits#configure-APK-versions)
        // You can force using the value of versionCode by specifying the `-P force-version-code-ignoring-abi=true`
        // flag during build.
        versionCode = monotonicVersionCode(flutter.versionName, flutter.versionCode)
        versionName = flutter.versionName
        manifestPlaceholders["appLabel"] = "NixieTube"
    }

    packaging {
        jniLibs {
            // The Discord Social SDK's JNI library is along for the ride:
            // Rich Presence goes through the SDK's AIDL service only and
            // nothing here loads it. Excluding it takes ~23 MB off the
            // download without changing anything the app does.
            excludes += "**/libdiscord_partner_sdk.so"
        }
    }

    signingConfigs {
        if (hasReleaseSigning) {
            create("release") {
                storeFile = rootProject.file(signingValue("storeFile"))
                storePassword = signingValue("storePassword")
                keyAlias = signingValue("keyAlias")
                // apksigner's default: a key shares the store's password.
                keyPassword = keystoreProperties.getProperty("keyPassword")
                    ?.takeIf { it.isNotBlank() }
                    ?: storePassword
            }
        }
    }

    buildTypes {
        debug {
            // Separate package id and label so debug installs side-by-side
            // with the release app and stands out in the launcher/app drawer.
            applicationIdSuffix = ".debug"
            versionNameSuffix = "-debug"
            manifestPlaceholders["appLabel"] = "NixieTube Debug"
        }
        release {
            // The real key when one is configured; the debug key otherwise,
            // so `flutter run --release` works on a fresh clone.
            signingConfig = if (hasReleaseSigning) {
                signingConfigs.getByName("release")
            } else {
                signingConfigs.getByName("debug")
            }
        }
    }
}

kotlin {
    compilerOptions {
        jvmTarget = org.jetbrains.kotlin.gradle.dsl.JvmTarget.JVM_17
    }
}

flutter {
    source = "../.."
}

dependencies {
    // Discord Social SDK (official .aar from the developer portal). We use
    // its AIDL interfaces (com.discord.socialsdk.rpc.*) to talk to the
    // installed Discord app's RPC service for Rich Presence — no OAuth,
    // no native lib load.
    implementation(files("libs/discord_partner_sdk.aar"))
    // Custom Tabs used by the SDK's AuthenticationActivity (OAuth fallback).
    implementation("androidx.browser:browser:1.8.0")
    // Media3 session for playback resumption (ResumptionService): the
    // System UI resumption player is discovered through a
    // MediaLibraryService, which audio_service's legacy session does not
    // provide. Pinned to just_audio's ExoPlayer version so the app keeps
    // one Media3 version throughout.
    implementation("androidx.media3:media3-session:1.4.1")
    implementation("androidx.media3:media3-exoplayer:1.4.1")
}
