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

/// A player set up for clear speech. It is created with the SAME audio setup that playback uses ([speechContext]), so the
/// audio library never has to switch setups after the clip is loaded: switching reloads the clip in the background while
/// the first play is already starting, and that race is what made the first play of some voice notes cut out or stay
/// silent until the note was played again.
AudioPlayer speechPlayer() {
  final p = AudioPlayer();
  if (!kIsWeb) {
    p.setAudioContext(speechContext()).catchError((_) {});
    p.setVolume(1.0).catchError((_) {});
  }
  return p;
}
