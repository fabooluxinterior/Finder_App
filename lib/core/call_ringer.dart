import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ringtones.dart';

/// Plays one looping sound. A seam so the ring logic can be tested without audio.
abstract class RingtoneSink {
  Future<void> start(String source);
  Future<void> stop();
  Future<void> dispose();
}

/// audioplayers behind [RingtoneSink]. It is set up as a ringtone, so it follows the phone's ring volume, silent mode and
/// Do Not Disturb, and it asks for audio focus only for as long as it rings.
///
/// [preview] is for the settings screen: it plays like music (so it is heard even on a quiet ring volume) and never takes
/// audio focus away from anything else.
class AudioplayersRingtoneSink implements RingtoneSink {
  AudioplayersRingtoneSink({this.preview = false});
  final bool preview;
  AudioPlayer? _player;

  @override
  Future<void> start(String source) async {
    final p = _player ??= AudioPlayer(playerId: 'call_ringtone');
    await p.setAudioContext(
      AudioContext(
        android: AudioContextAndroid(
          contentType: preview ? AndroidContentType.music : AndroidContentType.sonification,
          usageType: preview ? AndroidUsageType.media : AndroidUsageType.notificationRingtone,
          audioFocus: preview ? AndroidAudioFocus.none : AndroidAudioFocus.gainTransient,
        ),
        iOS: AudioContextIOS(category: preview ? AVAudioSessionCategory.playback : AVAudioSessionCategory.soloAmbient),
      ),
    );
    await p.setReleaseMode(ReleaseMode.loop);
    await p.setVolume(preview ? 0.8 : 1);
    await p.play(AssetSource(source));
  }

  @override
  Future<void> stop() async => _player?.stop();

  @override
  Future<void> dispose() async {
    final p = _player;
    _player = null;
    await p?.dispose();
  }
}

/// Rings for an INCOMING call: the chosen tone on a loop, with a soft buzz every couple of seconds, until [stop]. Safe to
/// call in any order and any number of times, and a sound problem never reaches the call.
class CallRinger {
  CallRinger({RingtoneSink? sink, this.haptics = true}) : _sink = sink ?? AudioplayersRingtoneSink();
  final RingtoneSink _sink;
  final bool haptics;
  var _ringing = false;
  var _gen = 0;
  Timer? _buzz;

  bool get ringing => _ringing;

  Future<void> start(Ringtone tone) async {
    if (_ringing) return;
    _ringing = true;
    final gen = ++_gen;
    if (haptics) {
      _buzz = Timer.periodic(const Duration(milliseconds: 1800), (_) => HapticFeedback.mediumImpact().catchError((_) {}));
    }
    try {
      await _sink.start(tone.source);
      // Stopped while the sound was still starting: don't leave it playing.
      if (gen != _gen || !_ringing) await _sink.stop();
    } catch (_) {
      // No sound: the call screen still shows the call.
    }
  }

  Future<void> stop() async {
    if (!_ringing) return;
    _ringing = false;
    _gen++;
    _buzz?.cancel();
    _buzz = null;
    try {
      await _sink.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stop();
    try {
      await _sink.dispose();
    } catch (_) {}
  }
}

/// The player behind the preview buttons on the ringtone screen (tests replace it).
final ringtonePreviewSinkProvider = Provider<RingtoneSink>((ref) {
  final s = AudioplayersRingtoneSink(preview: true);
  ref.onDispose(() => unawaited(s.dispose()));
  return s;
});

final callRingerProvider = Provider<CallRinger>((ref) {
  final r = CallRinger();
  ref.onDispose(() => unawaited(r.dispose()));
  return r;
});
