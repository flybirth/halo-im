/// Flutter injects these defines from --build-name/--build-number (or pubspec).
/// Defaults support local unit/widget tests without a platform build.
abstract final class AppVersion {
  static const name = String.fromEnvironment(
    'FLUTTER_BUILD_NAME',
    defaultValue: '1.0.6',
  );
  static const build = String.fromEnvironment(
    'FLUTTER_BUILD_NUMBER',
    defaultValue: '108',
  );
  static const reporting = '$name-flutter';
  static const label = '版本 $name';
}
