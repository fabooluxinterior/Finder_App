import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:record/record.dart';
import 'package:zego_express_engine/zego_express_engine.dart';

import '../../models/voice_call.dart';

/// The audio side of a call. The server decides who may call whom; this only moves sound once a call is accepted.
abstract class CallEngine {
  /// Asks for the microphone with the phone's own pop-up. False when the person said no.
  Future<bool> ensureMicrophone();

  /// Joins the call's room and starts sending the microphone.
  Future<void> join(CallCredentials c);

  /// True once the other person's voice arrived (they joined).
  Stream<bool> get remoteConnected;

  /// Fires with a short code when the audio connection is lost after joining (for example `room_1002xxx`).
  Stream<String> get dropped => const Stream.empty();

  /// Where the call engine says the sound goes now (for the hidden readout): `Speaker`, `Receiver`, `Bluetooth`...
  Stream<String> get route => const Stream.empty();

  Future<void> setMuted(bool muted);
  Future<void> setSpeaker(bool on);

  /// Leaves the room and releases the microphone and the engine.
  Future<void> leave();
}

final callEngineProvider = Provider<CallEngine>((ref) => ZegoCallEngine());

/// ZEGOCLOUD Express (audio only). Token authentication: no AppSign ever ships in the app.
class ZegoCallEngine implements CallEngine {
  final _remote = StreamController<bool>.broadcast();
  final _dropped = StreamController<String>.broadcast();
  final _route = StreamController<String>.broadcast();
  String? _room;
  String? _publishId;
  final _playing = <String>{};
  var _engine = false;

  @override
  Stream<bool> get remoteConnected => _remote.stream;

  @override
  Stream<String> get dropped => _dropped.stream;

  @override
  Stream<String> get route => _route.stream;

  @override
  Future<bool> ensureMicrophone() async {
    final r = AudioRecorder();
    try {
      return await r.hasPermission();
    } finally {
      await r.dispose();
    }
  }

  @override
  Future<void> join(CallCredentials c) async {
    var step = 'engine';
    try {
      await ZegoExpressEngine.createEngineWithProfile(ZegoEngineProfile(c.appId, ZegoScenario.StandardVoiceCall));
      _engine = true;
      final engine = ZegoExpressEngine.instance;
      await _tuneVoice(engine);
      ZegoExpressEngine.onRoomStreamUpdate = (roomID, type, streams, extra) {
        if (roomID != _room) return;
        for (final s in streams) {
          if (s.streamID == _publishId) continue;
          if (type == ZegoUpdateType.Add) {
            if (_playing.add(s.streamID)) engine.startPlayingStream(s.streamID);
            _remote.add(true);
          } else {
            if (_playing.remove(s.streamID)) engine.stopPlayingStream(s.streamID);
            _remote.add(false);
          }
        }
      };
      // A connection that breaks after joining reports its code instead of silently ending the call.
      ZegoExpressEngine.onRoomStateChanged = (roomID, reason, errorCode, extra) {
        if (roomID == _room && errorCode != 0 && !_dropped.isClosed) _dropped.add('room_$errorCode');
      };
      ZegoExpressEngine.onAudioRouteChange = (r) {
        if (!_route.isClosed) _route.add(r.name);
      };
      _room = c.roomId;
      _publishId = '${c.roomId}_${c.userId}';
      step = 'login';
      final cfg = ZegoRoomConfig.defaultConfig()..token = c.token;
      final res = await engine.loginRoom(c.roomId, ZegoUser(c.userId, c.userId), config: cfg);
      if (res.errorCode != 0) throw StateError('login_${res.errorCode}');
      step = 'publish';
      await engine.startPublishingStream(_publishId!);
      // The screen starts with Speaker off, so start on the earpiece: the sound then matches the button.
      try {
        await engine.setAudioRouteToSpeaker(false);
      } catch (_) {}
    } catch (e) {
      final code = e is StateError ? e.message : '${step}_${e.runtimeType}';
      await leave();
      throw StateError(code);
    }
  }

  /// Voice-call audio: the phone's own echo cancellation and call volume, plus echo, volume and noise processing.
  /// Each step is optional: a phone that refuses one still makes the call.
  Future<void> _tuneVoice(ZegoExpressEngine e) async {
    Future<void> step(Future<void> Function() f) async {
      try {
        await f();
      } catch (_) {}
    }

    await step(() => e.setAudioDeviceMode(ZegoAudioDeviceMode.Communication));
    await step(() => e.enableAEC(true));
    await step(() => e.setAECMode(ZegoAECMode.Aggressive));
    await step(() => e.enableAGC(true));
    await step(() => e.enableANS(true));
    await step(() => e.setANSMode(ZegoANSMode.Medium));
  }

  @override
  Future<void> setMuted(bool muted) async {
    if (_engine) await ZegoExpressEngine.instance.muteMicrophone(muted);
  }

  @override
  Future<void> setSpeaker(bool on) async {
    if (_engine) await ZegoExpressEngine.instance.setAudioRouteToSpeaker(on);
  }

  @override
  Future<void> leave() async {
    if (!_engine) return;
    _engine = false;
    final room = _room;
    _room = null;
    try {
      final e = ZegoExpressEngine.instance;
      await e.stopPublishingStream();
      for (final s in _playing) {
        await e.stopPlayingStream(s);
      }
      _playing.clear();
      if (room != null) await e.logoutRoom(room);
    } catch (_) {}
    ZegoExpressEngine.onRoomStreamUpdate = null;
    ZegoExpressEngine.onRoomStateChanged = null;
    ZegoExpressEngine.onAudioRouteChange = null;
    try {
      await ZegoExpressEngine.destroyEngine();
    } catch (_) {}
  }
}
