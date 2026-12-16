import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Whether this build blocks screenshots (Android FLAG_SECURE). It is set in android/gradle.properties
/// (`vouby.allowScreenshots`); the app asks the phone once at start so the on-screen wording never claims a block that
/// is not there. Blocked until the phone says otherwise, and always on web/tests (where the existing wording stays).
abstract final class ScreenshotPolicy {
  static bool blocked = true;

  static Future<void> load() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      blocked = await const MethodChannel('vouby/app').invokeMethod<bool>('screenshotsBlocked') ?? true;
    } catch (_) {
      blocked = true;
    }
  }
}
