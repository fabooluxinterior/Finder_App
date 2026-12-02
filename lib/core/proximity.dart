import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Turns the screen off while the phone is held against the ear, and back on when it is taken away (the phone's own
/// proximity sensor does the sensing, like a normal phone call). Whoever needs it calls [hold] with itself, and [release]
/// when done: it stays on while anyone holds it, so a voice note and a call never switch it off under each other.
class ProximityScreen {
  ProximityScreen({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('vouby/proximity') {
    if (!kIsWeb) _channel.setMethodCallHandler(_fromPhone);
  }
  final MethodChannel _channel;
  final _owners = <Object>{};
  final _near = StreamController<bool>.broadcast();
  bool _isNear = false;

  /// True while the phone is against the ear (only reported while somebody holds the screen switch).
  bool get isNear => _isNear;

  /// Fires when the phone is lifted to the ear (true) or taken away (false). Calls and voice notes use it to play through
  /// the ear speaker while it is at the ear and through the loudspeaker otherwise.
  Stream<bool> get nearChanges => _near.stream;

  Future<dynamic> _fromPhone(MethodCall call) async {
    if (call.method == 'near') reportNear(call.arguments == true);
    return null;
  }

  /// The phone says it is at the ear (or not). Also used by tests to play the part of the sensor.
  @visibleForTesting
  void reportNear(bool near) {
    if (near == _isNear) return;
    _isNear = near;
    _near.add(near);
  }

  /// True while at least one owner holds it.
  bool get isOn => _owners.isNotEmpty;

  void hold(Object owner) {
    final was = isOn;
    _owners.add(owner);
    if (!was && isOn) unawaited(apply(true));
  }

  void release(Object owner) {
    final was = isOn;
    _owners.remove(owner);
    if (was && !isOn) {
      unawaited(apply(false));
      if (_isNear) {
        _isNear = false;
        _near.add(false);
      }
    }
  }

  /// Talks to the phone. A phone without the sensor, or no phone at all (tests, web), simply does nothing.
  @protected
  Future<void> apply(bool on) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<bool>(on ? 'on' : 'off');
    } catch (_) {
      /* nothing to switch */
    }
  }
}

final proximityScreenProvider = Provider<ProximityScreen>((ref) => ProximityScreen());
