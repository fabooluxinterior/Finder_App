import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/config.dart';
import '../security/secure_kv.dart';
import '../security/secure_session_storage.dart';

final _uuid = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// The message id inside a silent delivery push, or null when this push is something else.
String? deliveryMessageId(Map<String, dynamic> data) {
  if (data['kind'] != 'delivery') return null;
  final id = data['message_id'];
  return id is String && _uuid.hasMatch(id) ? id : null;
}

/// Tells the sender "it reached this phone" for a silent delivery push. [mark] sends the receipt; it is injected so tests
/// can watch it. Never throws: a failed receipt is simply sent when the app next opens and fetches the message.
Future<bool> sendDeliveryReceipt(Map<String, dynamic> data, Future<void> Function(List<String> ids) mark) async {
  final id = deliveryMessageId(data);
  if (id == null) return false;
  try {
    await mark([id]);
    return true;
  } catch (_) {
    return false;
  }
}

/// Runs in the background (app closed or not in front) when the silent push arrives: marks the message delivered so the
/// sender sees the double tick without this person opening the app. Only the message id is used; nothing is read or shown.
@pragma('vm:entry-point')
Future<void> deliveryBackgroundHandler(RemoteMessage message) async {
  if (deliveryMessageId(message.data) == null) return;
  try {
    final kv = PlatformSecureKv();
    final client = (await _background(kv)).client;
    if (client.auth.currentSession == null) return;
    await sendDeliveryReceipt(message.data, (ids) => client.rpc('mark_delivered', params: {'p_message_ids': ids}));
  } catch (_) {}
}

Future<Supabase> _background(SecureKv kv) async {
  try {
    return Supabase.instance;
  } catch (_) {
    // A fresh background process: start the client with the saved session (kept in the phone's secure storage).
    return Supabase.initialize(
      url: AppConfig.supabaseUrl,
      publishableKey: AppConfig.supabaseAnonKey,
      authOptions: FlutterAuthClientOptions(authFlowType: AuthFlowType.pkce, localStorage: SecureSessionStorage(kv)),
      debug: false,
    );
  }
}
