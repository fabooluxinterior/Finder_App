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

  Future<void> setMuted(bool muted);
  Future<void> setSpeaker(bool on);

  /// Leaves the room and releases the microphone and the engine.
  Future<void> leave();
}

final callEngineProvider = Provider<CallEngine>((ref) => ZegoCallEngine());

/// ZEGOCLOUD Express (audio only). Token authentication: no AppSign ever ships in the app.
class ZegoCallEngine implements CallEngine {
  final _remote = StreamController<bool>.broadcast();
  String? _room;
  String? _publishId;
  final _playing = <String>{};
  var _engine = false;

  @override
  Stream<bool> get remoteConnected => _remote.stream;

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
    await ZegoExpressEngine.createEngineWithProfile(ZegoEngineProfile(c.appId, ZegoScenario.StandardVoiceCall));
    _engine = true;
    final engine = ZegoExpressEngine.instance;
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
    _room = c.roomId;
    _publishId = '${c.roomId}_${c.userId}';
    final cfg = ZegoRoomConfig.defaultConfig()..token = c.token;
    final res = await engine.loginRoom(c.roomId, ZegoUser(c.userId, c.userId), config: cfg);
    if (res.errorCode != 0) {
      await leave();
      throw StateError('room_login_${res.errorCode}');
    }
    await engine.enableCamera(false);
    await engine.startPublishingStream(_publishId!);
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
    try {
      await ZegoExpressEngine.destroyEngine();
    } catch (_) {}
  }
}
