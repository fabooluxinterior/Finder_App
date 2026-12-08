import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:shared_preferences/shared_preferences.dart';

import 'sensitive_scan.dart';

/// Remembers, per chat message, what the phone's own photo check decided, so a photo that was already checked is never
/// checked (and never shown as "loading") again after the app is closed and reopened. Only the result is stored
/// ("clear" or "flagged" against the message id), never the photo. "Could not check" is not stored, so it is retried.
class VerdictStore {
  VerdictStore._();

  static const _key = 'photo_verdicts_v1';
  static const _max = 800;
  static final Map<String, SensitiveVerdict> _memory = {};
  static Future<void>? _loading;

  /// Loads the saved results once. Safe to call many times.
  static Future<void> ensureLoaded() => _loading ??= _load();

  static Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      for (final e in prefs.getStringList(_key) ?? const <String>[]) {
        final i = e.lastIndexOf(':');
        if (i <= 0) continue;
        final v = switch (e.substring(i + 1)) {
          'c' => SensitiveVerdict.clear,
          'f' => SensitiveVerdict.flagged,
          _ => null,
        };
        if (v != null) _memory[e.substring(0, i)] = v;
      }
    } catch (_) {
      /* storage unavailable: results are kept for this run only */
    }
  }

  static SensitiveVerdict? get(String messageId) => _memory[messageId];

  static Future<void> put(String messageId, SensitiveVerdict v) async {
    if (v == SensitiveVerdict.unknown) return;
    _memory.remove(messageId);
    _memory[messageId] = v;
    while (_memory.length > _max) {
      _memory.remove(_memory.keys.first);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_key, [
        for (final e in _memory.entries) '${e.key}:${e.value == SensitiveVerdict.flagged ? 'f' : 'c'}',
      ]);
    } catch (_) {}
  }

  /// Forgets everything (sign out).
  static Future<void> clear() async {
    _memory.clear();
    _loading = null;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }

  @visibleForTesting
  static void resetMemory() {
    _memory.clear();
    _loading = null;
  }
}
