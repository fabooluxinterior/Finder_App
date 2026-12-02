import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// How a voice note is played: as a phone-call style voice stream with the loudspeaker on. The sound then moves to the
/// ear speaker and back through `AudioRoute` (a native switch) while the clip keeps playing: this context is set ONCE,
/// before the clip starts, because changing it mid-play makes the audio library stop and reload the clip.
AudioContext speechContext() => AudioContext(
  android: const AudioContextAndroid(
    contentType: AndroidContentType.speech,
    usageType: AndroidUsageType.voiceCommunication,
    audioMode: AndroidAudioMode.inCommunication,
    isSpeakerphoneOn: true,
    audioFocus: AndroidAudioFocus.gain,
    stayAwake: true,
  ),
  iOS: AudioContextIOS(category: AVAudioSessionCategory.playAndRecord),
);

/// A player set up for clear speech: the media stream at full volume, content type "speech",
/// and normal audio focus so other sounds don't cut into the voice.
AudioPlayer speechPlayer() {
  final p = AudioPlayer();
  if (!kIsWeb) {
    p
        .setAudioContext(
          AudioContext(
            android: const AudioContextAndroid(
              contentType: AndroidContentType.speech,
              usageType: AndroidUsageType.media,
              audioFocus: AndroidAudioFocus.gain,
              stayAwake: true,
            ),
            iOS: AudioContextIOS(category: AVAudioSessionCategory.playback),
          ),
        )
        .catchError((_) {});
    p.setVolume(1.0).catchError((_) {});
  }
  return p;
}
