import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Turns the screen off while the phone is held against the ear, and back on when it is taken away (the phone's own
/// proximity sensor does the sensing, like a normal phone call). Whoever needs it calls [hold] with itself, and [release]
/// when done: it stays on while anyone holds it, so a voice note and a call never switch it off under each other.
class ProximityScreen {
  ProximityScreen({MethodChannel? channel}) : _channel = channel ?? const MethodChannel('vouby/proximity');
  final MethodChannel _channel;
  final _owners = <Object>{};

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
    if (was && !isOn) unawaited(apply(false));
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
