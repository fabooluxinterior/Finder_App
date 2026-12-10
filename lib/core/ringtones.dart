import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// The call ringtones people can pick in You → Call ringtone.
///
/// To add a new tone later:
///  1. drop the audio file (mp3) into `assets/ringtones/` (the folder is already listed in pubspec.yaml),
///  2. add ONE line to [kRingtones] below (a short lowercase id that never changes, the name people see, a one-line feel,
///     the file name).
/// Nothing else changes: the picker, the saved choice and the incoming-call ring all read this list. Never reuse or rename
/// an id (people's saved choice points at it); a removed id simply falls back to [kDefaultRingtone].
/// Only tones we made ourselves or that are public domain / CC0 may be added.
class Ringtone {
  const Ringtone({required this.id, required this.name, required this.description, required this.file});
  final String id;
  final String name;
  final String description;

  /// File inside `assets/ringtones/`.
  final String file;

  /// Path for audioplayers' AssetSource (which already starts at `assets/`).
  String get source => 'ringtones/$file';
}

const kRingtones = <Ringtone>[
  Ringtone(id: 'hopscotch', name: 'Hopscotch', description: 'Fast, bouncy marimba', file: 'hopscotch.mp3'),
];

/// Used when nothing is saved yet or the saved tone no longer exists.
const kDefaultRingtone = 'hopscotch';

const callRingtonePrefKey = 'call_ringtone';

/// The tone for [id]; an unknown or empty id gives the default.
Ringtone ringtoneById(String? id, {List<Ringtone> catalog = kRingtones}) {
  for (final r in catalog) {
    if (r.id == id) return r;
  }
  return catalog.firstWhere((r) => r.id == kDefaultRingtone, orElse: () => catalog.first);
}

/// The ringtone this person chose (saved on this phone).
class CallRingtoneNotifier extends Notifier<Ringtone> {
  @override
  Ringtone build() {
    unawaited(load());
    return ringtoneById(null);
  }

  /// Reads the saved choice (the screen that is about to ring awaits this so the right tone plays the first time).
  Future<Ringtone> load() async {
    try {
      final saved = (await SharedPreferences.getInstance()).getString(callRingtonePrefKey);
      final tone = ringtoneById(saved);
      if (ref.mounted) state = tone;
      return tone;
    } catch (_) {
      // Storage unavailable: the default applies.
      return ringtoneById(null);
    }
  }

  Future<void> set(Ringtone tone) async {
    state = tone;
    try {
      await (await SharedPreferences.getInstance()).setString(callRingtonePrefKey, tone.id);
    } catch (_) {
      // The choice still applies until the app closes.
    }
  }
}

final callRingtoneProvider = NotifierProvider<CallRingtoneNotifier, Ringtone>(CallRingtoneNotifier.new);
