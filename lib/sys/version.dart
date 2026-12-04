/// The app version and build number, embedded at compile time via
/// `--dart-define=APP_VERSION=0.2.0+3` (CI does this from pubspec.yaml).
///
/// Falls back to a placeholder when undefined (local `flutter run`).
const String appVersion = String.fromEnvironment(
  'APP_VERSION',
  defaultValue: '0.0.0+unknown',
);

/// Human-readable short form for display in settings.
String get appVersionLabel => 'NixieTube $appVersion';

/// User-Agent the public metadata services are called with: MusicBrainz
/// and Wikipedia both ask for a descriptive one that names the app and a
/// way to reach whoever runs it.
const String appUserAgent =
    'NixieTube/$appVersion (https://github.com/TheTinkerersHaven/NixieTube)';
