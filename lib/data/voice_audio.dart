import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

/// How a voice note is played: through the loudspeaker (normal), or through the ear speaker while the phone is at the ear.
AudioContext speechContext({required bool earpiece}) => AudioContext(
  android: AudioContextAndroid(
    contentType: AndroidContentType.speech,
    usageType: earpiece ? AndroidUsageType.voiceCommunication : AndroidUsageType.media,
    audioMode: earpiece ? AndroidAudioMode.inCommunication : AndroidAudioMode.normal,
    isSpeakerphoneOn: !earpiece,
    audioFocus: AndroidAudioFocus.gain,
    stayAwake: true,
  ),
  iOS: AudioContextIOS(category: earpiece ? AVAudioSessionCategory.playAndRecord : AVAudioSessionCategory.playback),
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
