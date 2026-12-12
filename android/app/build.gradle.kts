plugins {
    id("com.android.application")
    // The Flutter Gradle Plugin must be applied after the Android and Kotlin Gradle plugins.
    id("dev.flutter.flutter-gradle-plugin")
}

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

    buildTypes {
        release {
            // TODO: Add your own signing config for the release build.
            // Signing with the debug keys for now, so `flutter run --release` works.
            signingConfig = signingConfigs.getByName("debug")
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
}
