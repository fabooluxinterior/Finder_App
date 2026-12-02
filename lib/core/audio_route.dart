import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Moves the phone's sound between the loudspeaker and the ear speaker WITHOUT touching the audio that is playing
/// (no stop, no reload, no seek), so a voice note carries on without a gap. The phone does the switching natively.
class AudioRoute {
  AudioRoute({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('vouby/audio');
  final MethodChannel _channel;

  /// True: sound through the ear speaker. False: loudspeaker. Returns false when nothing was changed (no ear speaker,
  /// headphones connected, no phone: tests and web), in which case the sound simply stays where it is.
  Future<bool> earpiece(bool on) async {
    if (kIsWeb) return false;
    try {
      return await _channel.invokeMethod<bool>('earpiece', on) ?? false;
    } catch (_) {
      return false;
    }
  }

  /// While on, the phone's volume buttons change the voice (ear speaker) volume: used for the length of a call.
  Future<void> voiceKeys(bool on) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('voiceKeys', on);
    } catch (_) {}
  }

  /// Gives the phone's audio settings (call mode, speaker, call volume) back as they were.
  Future<void> reset() async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>('reset');
    } catch (_) {}
  }

  /// A short plain description of where the phone is sending sound now (for the hidden call readout).
  Future<String> describe() async {
    if (kIsWeb) return 'n/a';
    try {
      return await _channel.invokeMethod<String>('describe') ?? 'n/a';
    } catch (_) {
      return 'n/a';
    }
  }
}

final audioRouteProvider = Provider<AudioRoute>((ref) => AudioRoute());
