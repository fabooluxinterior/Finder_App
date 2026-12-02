import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:finder_app/core/audio_route.dart';
import 'package:finder_app/core/proximity.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/calls/call_engine.dart';
import 'package:finder_app/features/calls/live_call_screen.dart';
import 'package:finder_app/features/chat/voice_bubble.dart';
import 'package:finder_app/models/message.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/models/voice_call.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records what the phone was told instead of talking to it.
class FakeProximity extends ProximityScreen {
  final told = <bool>[];
  @override
  Future<void> apply(bool on) async => told.add(on);
}

class _Engine implements CallEngine {
  final remote = StreamController<bool>.broadcast();
  @override
  Future<bool> ensureMicrophone() async => true;
  @override
  Future<void> join(CallCredentials c) async {}
  @override
  Stream<bool> get remoteConnected => remote.stream;
  @override
  Stream<String> get dropped => const Stream.empty();
  @override
  Future<void> setMuted(bool m) async {}
  final speaker = <bool>[];
  @override
  Stream<String> get route => const Stream.empty();

  @override
  Future<void> setSpeaker(bool on) async => speaker.add(on);
  @override
  Future<void> leave() async {}
}

class _Calls extends DemoBackend {
  @override
  bool get liveCalls => true;
  String state = 'ringing';
  @override
  Future<String> callStart(String peerId) async => 'call-1';
  @override
  Future<VoiceCall?> callGet(String callId) async => VoiceCall(id: callId, callerId: 'x', callerName: 'Asha', state: state);
  @override
  Future<String> callEnd(String callId) async => 'ended';
  @override
  Future<CallCredentials> callCredentials(String callId) async =>
      const CallCredentials(appId: 1, userId: 'me', roomId: 'call_call-1', token: '04tok');
}

const _peer = PublicProfile(id: 'p', fullName: 'Asha K', age: 25, city: 'Kochi', bio: '', primaryPhoto: null, isPremium: false);

void main() {
  group('ProximityScreen: several owners, one switch', () {
    test('on at the first owner, off only when the last one lets go', () async {
      final p = FakeProximity();
      final a = Object(), b = Object();
      p.hold(a);
      p.hold(b);
      p.hold(a); // holding twice changes nothing
      expect(p.told, [true]);
      p.release(a);
      expect(p.isOn, isTrue);
      expect(p.told, [true], reason: 'the other owner still needs it');
      p.release(b);
      expect(p.told, [true, false]);
      p.release(b); // releasing again changes nothing
      expect(p.told, [true, false]);
    });

    test('a phone without the sensor, or no phone, does nothing and never throws', () async {
      final p = ProximityScreen(channel: const MethodChannel('vouby/proximity-missing'));
      p.hold(Object());
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(p.isOn, isTrue);
    });

    test('the phone reporting "near" and "away" reaches whoever listens, once per change', () async {
      const ch = MethodChannel('vouby/proximity-near-test');
      final p = ProximityScreen(channel: ch);
      final seen = <bool>[];
      final sub = p.nearChanges.listen(seen.add);
      addTearDown(sub.cancel);
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      Future<void> fromPhone(bool near) => messenger.handlePlatformMessage(
        'vouby/proximity-near-test',
        const StandardMethodCodec().encodeMethodCall(MethodCall('near', near)),
        (_) {},
      );
      await fromPhone(true);
      await fromPhone(true); // the same again changes nothing
      expect(p.isNear, isTrue);
      await fromPhone(false);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [true, false]);
      expect(p.isNear, isFalse);
    });

    test('letting go of the switch while at the ear counts as taking the phone away', () async {
      final p = FakeProximity();
      final seen = <bool>[];
      final sub = p.nearChanges.listen(seen.add);
      addTearDown(sub.cancel);
      final o = Object();
      p.hold(o);
      p.reportNear(true);
      p.release(o);
      await Future<void>.delayed(Duration.zero);
      expect(seen, [true, false]);
    });

    test('it asks the phone with the right words', () async {
      final calls = <String>[];
      const ch = MethodChannel('vouby/proximity-test');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, (c) async {
        calls.add(c.method);
        return true;
      });
      addTearDown(() => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger.setMockMethodCallHandler(ch, null));
      final p = ProximityScreen(channel: ch);
      final o = Object();
      p.hold(o);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      p.release(o);
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(calls, ['on', 'off']);
    });
  });

  group('a call', () {
    Future<void> pump(WidgetTester t, _Calls b, _Engine e, FakeProximity prox, Widget screen) => t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(b),
          callEngineProvider.overrideWithValue(e),
          proximityScreenProvider.overrideWithValue(prox),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.dark), home: screen),
      ),
    );

    testWidgets('at the ear the sound is forced to the ear speaker, away it goes back to the Speaker button', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = _Calls(), e = _Engine(), prox = FakeProximity();
      await pump(t, b, e, prox, const LiveCallScreen.outgoing(peer: _peer));
      await t.pump();
      b.state = 'accepted';
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      e.remote.add(true);
      await t.pump();
      e.speaker.clear();

      prox.reportNear(true);
      await t.pump();
      expect(e.speaker, [false], reason: 'phone at the ear: ear speaker, loudspeaker off');
      prox.reportNear(false);
      await t.pump();
      expect(e.speaker, [false, false], reason: 'taken away with Speaker off: stays on the ear speaker');

      await t.tap(find.bySemanticsLabel('Speaker').hitTestable().first);
      await t.pump();
      expect(e.speaker.last, isTrue, reason: 'Speaker button on: loudspeaker');
      await t.pumpWidget(const SizedBox.shrink());
    });

    testWidgets('the screen follows the ear once connected, stays on with the speaker, and comes back when it ends', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = _Calls(), e = _Engine(), prox = FakeProximity();
      await pump(t, b, e, prox, const LiveCallScreen.outgoing(peer: _peer));
      await t.pump();
      expect(prox.told, isEmpty, reason: 'ringing: the screen stays on');

      b.state = 'accepted';
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(prox.isOn, isTrue, reason: 'connecting at the ear: screen can go off');

      e.remote.add(true); // their voice arrives: the call is live
      await t.pump();
      expect(prox.isOn, isTrue);

      await t.tap(find.bySemanticsLabel('Speaker').hitTestable().first);
      await t.pump();
      expect(prox.isOn, isFalse, reason: 'speaker on: keep the screen on');
      await t.tap(find.bySemanticsLabel('Speaker').hitTestable().first);
      await t.pump();
      expect(prox.isOn, isTrue, reason: 'speaker off again: back to the ear');

      await t.tap(find.byIcon(Icons.call_end_rounded));
      await t.pump(const Duration(seconds: 3));
      expect(prox.isOn, isFalse, reason: 'call over: screen back to normal');
    });

    testWidgets('leaving the call screen any other way also lets go', (t) async {
      await t.binding.setSurfaceSize(const Size(420, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = _Calls(), e = _Engine(), prox = FakeProximity();
      await pump(t, b, e, prox, const LiveCallScreen.outgoing(peer: _peer));
      await t.pump();
      b.state = 'accepted';
      await t.pump(const Duration(seconds: 3));
      await t.pump();
      expect(prox.isOn, isTrue);
      await t.pumpWidget(const SizedBox());
      await t.pump(const Duration(seconds: 3));
      expect(prox.isOn, isFalse);
    });
  });

  testWidgets('a voice note: the screen follows the ear while it plays, and lets go when it pauses, ends or is closed', (
    t,
  ) async {
    final prox = FakeProximity();
    final msg = ChatMessage(
      id: 'v1',
      senderId: 'p',
      receiverId: 'me',
      createdAt: DateTime(2026, 12, 1, 10),
      content: null,
      isRead: false,
      voice: VoiceRef(path: 'x', key: Uint8List(32), nonce: Uint8List(12), sha256: Uint8List(32), millis: 5000),
    );
    await t.pumpWidget(
      ProviderScope(
        overrides: [proximityScreenProvider.overrideWithValue(prox)],
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Scaffold(
            body: VoiceBubble(message: msg, color: Colors.white),
          ),
        ),
      ),
    );
    final bubble = t.state(find.byType(VoiceBubble)) as dynamic;
    expect(prox.isOn, isFalse, reason: 'idle');
    bubble.onPlayerState(PlayerState.playing);
    expect(prox.isOn, isTrue);
    bubble.onPlayerState(PlayerState.paused);
    await t.pump(const Duration(milliseconds: 50));
    expect(prox.isOn, isFalse);
    bubble.onPlayerState(PlayerState.playing);
    bubble.onPlayerState(PlayerState.completed);
    await t.pump(const Duration(seconds: 3)); // an ended note lets go after a moment (the next one may take over)
    expect(prox.isOn, isFalse);
    bubble.onPlayerState(PlayerState.playing);
    expect(prox.isOn, isTrue);
    await t.pumpWidget(const SizedBox());
    expect(prox.isOn, isFalse, reason: 'closing the chat while it plays');
  });

  group('voice note speaker and stuck-playback safety', () {
    Future<dynamic> pumpBubble(WidgetTester t, FakeProximity prox, AudioRoute route) async {
      final msg = ChatMessage(
        id: 'v2',
        senderId: 'p',
        receiverId: 'me',
        createdAt: DateTime(2026, 12, 1, 10),
        content: null,
        isRead: false,
        voice: VoiceRef(path: 'x', key: Uint8List(32), nonce: Uint8List(12), sha256: Uint8List(32), millis: 5000),
      );
      await t.pumpWidget(
        ProviderScope(
          overrides: [proximityScreenProvider.overrideWithValue(prox), audioRouteProvider.overrideWithValue(route)],
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            home: Scaffold(
              body: VoiceBubble(message: msg, color: Colors.white),
            ),
          ),
        ),
      );
      return t.state(find.byType(VoiceBubble));
    }

    testWidgets('the ear switch only moves the sound: the clip is never stopped, and the settings are given back', (t) async {
      final prox = FakeProximity(), route = _Route();
      final bubble = await pumpBubble(t, prox, route);
      bubble.onPlayerState(PlayerState.playing);
      await t.pump();
      expect(route.calls, [false], reason: 'starts on the loudspeaker');
      prox.reportNear(true);
      await t.pump();
      prox.reportNear(false);
      await t.pump();
      expect(route.calls, [false, true, false]);
      expect(find.text('Couldn’t play. Tap to retry'), findsNothing);
      expect(route.resets, 0, reason: 'nothing is reset while it plays');
      bubble.onPlayerState(PlayerState.paused);
      await t.pump(const Duration(milliseconds: 100));
      expect(route.resets, 1, reason: 'paused: the phone’s audio settings are given back');
      await t.pumpWidget(const SizedBox());
    });

    testWidgets('a note that says playing but is not moving is nudged once, then honestly stopped', (t) async {
      final prox = FakeProximity(), route = _Route();
      final bubble = await pumpBubble(t, prox, route);
      bubble.onPlayerState(PlayerState.playing);
      await t.pump(const Duration(seconds: 1));
      bubble.onPosition(const Duration(milliseconds: 400)); // it is moving: nothing happens
      await t.pump(const Duration(seconds: 1));
      expect(find.byIcon(Icons.pause_rounded), findsOneWidget);
      await t.pump(const Duration(seconds: 6)); // then it freezes
      expect(find.byIcon(Icons.play_arrow_rounded), findsOneWidget, reason: 'the play icon is true again');
      expect(find.text('Couldn’t play. Tap to retry'), findsOneWidget);
      expect(prox.isOn, isFalse);
      await t.pumpWidget(const SizedBox());
    });
  });

  group('voice notes play one after another', () {
    ChatMessage voice(String id, String from) => ChatMessage(
      id: id,
      senderId: from,
      receiverId: from == 'p' ? 'me' : 'p',
      createdAt: DateTime(2026, 12, 1, 10),
      content: null,
      isRead: false,
      voice: VoiceRef(path: id, key: Uint8List(32), nonce: Uint8List(12), sha256: Uint8List(32), millis: 5000),
    );

    Future<_Chain> pumpTwo(WidgetTester t, List<ChatMessage> msgs, List<Object> flow) async {
      final chain = _Chain(flow);
      VoiceBubble.chain = chain;
      VoiceBubble.onChainStart = chain.started.add;
      addTearDown(() {
        VoiceBubble.chain = null;
        VoiceBubble.onChainStart = null;
      });
      await t.pumpWidget(
        ProviderScope(
          overrides: [
            proximityScreenProvider.overrideWithValue(FakeProximity()),
            audioRouteProvider.overrideWithValue(_Route()),
            backendProvider.overrideWithValue(_MeBackend()),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.dark),
            home: Scaffold(
              body: Column(
                children: [
                  for (final m in msgs)
                    if (m.isVoice) VoiceBubble(key: ValueKey(m.id), message: m, color: Colors.white),
                ],
              ),
            ),
          ),
        ),
      );
      return chain;
    }

    testWidgets('a received note hands over to the voice note right below it, and nothing else', (t) async {
      final a = voice('a', 'p'), b = voice('b', 'p');
      final chain = await pumpTwo(t, [a, b], [a, b]);
      final first = t.state(find.byType(VoiceBubble).first) as dynamic;
      await first.continueChain();
      expect(chain.started, ['b']);
    });

    testWidgets('a text message (or a call) below ends autoplay', (t) async {
      final a = voice('a', 'p'), b = voice('b', 'p');
      final text = ChatMessage(
        id: 't',
        senderId: 'p',
        receiverId: 'me',
        createdAt: DateTime(2026, 12, 1, 10),
        content: 'hi',
        isRead: false,
      );
      final chain = await pumpTwo(t, [a, b], [a, text, b]);
      final first = t.state(find.byType(VoiceBubble).first) as dynamic;
      await first.continueChain();
      expect(chain.started, isEmpty);
    });

    testWidgets('my own voice notes never autoplay, and never chain into mine', (t) async {
      final mine = voice('m', 'me'), other = voice('o', 'p');
      final chain = await pumpTwo(t, [mine, other], [mine, other]);
      await (t.state(find.byType(VoiceBubble).first) as dynamic).continueChain();
      expect(chain.started, isEmpty);
    });
  });
}

class _Route extends AudioRoute {
  final calls = <bool>[];
  int resets = 0;
  @override
  Future<bool> earpiece(bool on) async {
    calls.add(on);
    return true;
  }

  @override
  Future<void> reset() async => resets++;
}

class _Chain implements VoiceChain {
  _Chain(this.flow);
  final List<Object> flow;
  final revealed = <String>[];
  final started = <String>[];
  @override
  ChatMessage? after(ChatMessage m) {
    final i = flow.indexWhere((e) => e is ChatMessage && e.id == m.id);
    if (i < 0 || i + 1 >= flow.length) return null;
    final n = flow[i + 1];
    return n is ChatMessage ? n : null;
  }

  @override
  Future<void> reveal(String id) async => revealed.add(id);
}

class _MeBackend extends DemoBackend {
  @override
  String? get currentUserId => 'me';
}
