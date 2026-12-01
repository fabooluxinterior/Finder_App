import 'package:photo_manager/photo_manager.dart' show PhotoManager;

/// Opens this app's page in the phone's settings (Permissions → Camera / Microphone / Photos). After "Don't allow" the
/// phone stops showing its own pop-up, so this is the only way back. Never throws.
Future<void> openAppSettings() async {
  try {
    await PhotoManager.openSetting();
  } catch (_) {}
}
