import 'dart:async';

import 'package:finder_app/core/call_ringer.dart';
import 'package:finder_app/core/errors.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/core/widgets.dart';
import 'package:finder_app/features/calls/call_engine.dart';
import 'package:finder_app/features/calls/call_gate.dart';
import 'package:finder_app/features/calls/live_call_screen.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/models/voice_call.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class FakeEngine implements CallEngine {
  bool mic = true;
  final joined = <CallCredentials>[];
  var left = 0;
  var muted = false;
  final remote = StreamController<bool>.broadcast();

  @override
  Future<bool> ensureMicrophone() async => mic;
  @override
  Future<void> join(CallCredentials c) async => joined.add(c);
  @override
  Stream<bool> get remoteConnected => remote.stream;
  @override
  Stream<String> get dropped => const Stream.empty();
  @override
  Future<void> setMuted(bool m) async => muted = m;
  @override
  Stream<String> get route => const Stream.empty();

  @override
  Future<void> setSpeaker(bool on) async {}
  @override
  Future<void> leave() async => left++;
}

class FakeCalls extends DemoBackend {
  @override
  bool get liveCalls => true;
  String state = 'ringing';
  Object? startError;
  final ended = <String>[];
  final responded = <bool>[];
  VoiceCall? incoming;

  @override
  Future<String> callStart(String peerId) async {
    if (startError != null) throw startError!;
    return 'call-1';
  }

  @override
  Future<VoiceCall?> callGet(String callId) async => VoiceCall(id: callId, callerId: 'x', callerName: 'Asha', state: state);

  @override
  Future<String> callRespond(String callId, bool accept) async {
    responded.add(accept);
    state = accept ? 'accepted' : 'declined';
    return state;
  }

  @override
  Future<String> callEnd(String callId) async {
    ended.add(callId);
    return 'ended';
  }

  @override
  Future<VoiceCall?> callIncoming() async => incoming;

  @override
  Future<CallCredentials> callCredentials(String callId) async =>
      const CallCredentials(appId: 1, userId: 'me', roomId: 'call_call-1', token: '04tok');
}

const _peer = PublicProfile(id: 'p', fullName: 'Asha K', age: 25, city: 'Kochi', bio: '', primaryPhoto: null, isPremium: false);

class RingLog implements RingtoneSink {
  final log = <String>[];
  @override
  Future<void> start(String source) async => log.add('start:$source');
  @override
  Future<void> stop() async => log.add('stop');
  @override
  Future<void> dispose() async {}
}

Widget _host(FakeCalls b, FakeEngine e, Widget screen, {RingLog? ring}) => ProviderScope(
  overrides: [
    backendProvider.overrideWithValue(b),
    callEngineProvider.overrideWithValue(e),
    callRingerProvider.overrideWithValue(CallRinger(sink: ring ?? RingLog(), haptics: false)),
  ],
  child: MaterialApp(theme: buildTheme(Brightness.dark), home: screen),
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('outgoing: rings, joins the audio when answered, shows the timer when the voice arrives, hang up ends it', (
    t,
  ) async {
    final b = FakeCalls();
    final e = FakeEngine();
    await t.pumpWidget(_host(b, e, const LiveCallScreen.outgoing(peer: _peer)));
    await t.pump();
    expect(find.text('Ringing…'), findsOneWidget);
    expect(find.textContaining('end-to-end'), findsNothing, reason: 'no privacy pill on the call card');
    // Centred on the screen while ringing (no button row to widen the column).
    expect(t.getCenter(find.byType(Avatar)).dx, t.getCenter(find.byType(Scaffold)).dx);
    expect(t.getCenter(find.byIcon(Icons.call_end_rounded)).dx, t.getCenter(find.byType(Scaffold)).dx);
    expect(e.joined, isEmpty, reason: 'no audio before the other person answers');

    b.state = 'accepted';
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(e.joined.single.roomId, 'call_call-1');
    expect(find.text('Connecting…'), findsOneWidget);

    e.remote.add(true);
    await t.pump();
    await t.pump(const Duration(seconds: 1));
    expect(find.text('00:01'), findsOneWidget);
    await t.tap(find.byIcon(Icons.mic_none_rounded));
    expect(e.muted, isTrue);

    await t.tap(find.bySemanticsLabel('End call'));
    await t.pump();
    expect(b.ended, ['call-1']);
    expect(e.left, greaterThan(0));
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('outgoing: the other person declines -> message, no audio, screen closes', (t) async {
    final b = FakeCalls();
    final e = FakeEngine();
    await t.pumpWidget(_host(b, e, const LiveCallScreen.outgoing(peer: _peer)));
    await t.pump();
    b.state = 'declined';
    await t.pump(const Duration(seconds: 2));
    await t.pump();
    expect(find.textContaining('couldn’t take the call'), findsOneWidget);
    expect(e.joined, isEmpty);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('outgoing: server refusal and denied microphone are shown plainly and nothing is started', (t) async {
    final b = FakeCalls()..startError = const AppException(AppErrorCode.notConnected, 'Calling is not open yet');
    final e = FakeEngine();
    await t.pumpWidget(_host(b, e, const LiveCallScreen.outgoing(peer: _peer)));
    await t.pump();
    await t.pump();
    expect(find.text('Calling is not open yet'), findsOneWidget);
    await t.pump(const Duration(seconds: 3));

    final b2 = FakeCalls();
    final e2 = FakeEngine()..mic = false;
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(b2, e2, const LiveCallScreen.outgoing(peer: _peer)));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Allow the microphone'), findsOneWidget);
    expect(b2.ended, isEmpty, reason: 'no call was ever created');
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('incoming: rings Vouby\'s ringtone until answered, stops on Accept and on Decline; outgoing never rings', (
    t,
  ) async {
    const call = VoiceCall(id: 'call-1', callerId: 'x', callerName: 'Asha', state: 'ringing');
    final r1 = RingLog();
    await t.pumpWidget(_host(FakeCalls(), FakeEngine(), const LiveCallScreen.incoming(incoming: call), ring: r1));
    await t.pump(const Duration(milliseconds: 50));
    await t.pump(const Duration(milliseconds: 50));
    expect(r1.log, ['start:ringtones/hopscotch.mp3']);
    await t.tap(find.bySemanticsLabel('Accept'));
    await t.pump();
    await t.pump();
    expect(r1.log, ['start:ringtones/hopscotch.mp3', 'stop']);
    await t.tap(find.bySemanticsLabel('End call'));
    await t.pump(const Duration(seconds: 2));

    final r2 = RingLog();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(FakeCalls(), FakeEngine(), const LiveCallScreen.incoming(incoming: call), ring: r2));
    await t.pump();
    await t.pump();
    await t.tap(find.bySemanticsLabel('Decline'));
    await t.pump();
    await t.pump();
    expect(r2.log, ['start:ringtones/hopscotch.mp3', 'stop']);
    await t.pump(const Duration(seconds: 3));

    // The caller took it back before it was answered: the ring stops with the screen.
    final r3 = RingLog();
    final gone = FakeCalls();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(gone, FakeEngine(), const LiveCallScreen.incoming(incoming: call), ring: r3));
    await t.pump();
    await t.pump();
    gone.state = 'cancelled';
    await t.pump(const Duration(seconds: 2));
    expect(r3.log, ['start:ringtones/hopscotch.mp3', 'stop']);
    await t.pump(const Duration(seconds: 3));

    final r4 = RingLog();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(FakeCalls(), FakeEngine(), const LiveCallScreen.outgoing(peer: _peer), ring: r4));
    await t.pump();
    await t.pump();
    expect(r4.log, isEmpty, reason: 'the caller hears the normal call, no ringtone');
    await t.tap(find.bySemanticsLabel('End call'));
    await t.pump(const Duration(seconds: 2));
  });

  testWidgets('incoming: Accept answers and joins; Decline refuses', (t) async {
    final b = FakeCalls();
    final e = FakeEngine();
    const call = VoiceCall(id: 'call-1', callerId: 'x', callerName: 'Asha', state: 'ringing');
    await t.pumpWidget(_host(b, e, const LiveCallScreen.incoming(incoming: call)));
    await t.pump();
    expect(find.text('Incoming voice call'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Accept'));
    await t.pump();
    await t.pump();
    expect(b.responded, [true]);
    expect(e.joined, hasLength(1));
    await t.tap(find.bySemanticsLabel('End call'));
    await t.pump(const Duration(seconds: 2));

    final b2 = FakeCalls();
    final e2 = FakeEngine();
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(_host(b2, e2, const LiveCallScreen.incoming(incoming: call)));
    await t.pump();
    await t.tap(find.bySemanticsLabel('Decline'));
    await t.pump();
    await t.pump();
    expect(b2.responded, [false]);
    expect(e2.joined, isEmpty);
    await t.pump(const Duration(seconds: 3));
  });

  testWidgets('watcher: a ringing call opens the incoming screen once; the demo never does', (t) async {
    final b = FakeCalls()..incoming = const VoiceCall(id: 'call-9', callerId: 'x', callerName: 'Asha', state: 'ringing');
    final e = FakeEngine();
    await t.pumpWidget(_host(b, e, const Scaffold(body: IncomingCallWatcher())));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Incoming voice call'), findsOneWidget);
    await t.tap(find.bySemanticsLabel('Decline'));
    await t.pump();
    await t.pump(const Duration(seconds: 3));
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Incoming voice call'), findsNothing, reason: 'the same call is not shown twice');

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          callEngineProvider.overrideWithValue(e),
          callRingerProvider.overrideWithValue(CallRinger(sink: RingLog(), haptics: false)),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: const Scaffold(body: IncomingCallWatcher()),
        ),
      ),
    );
    await t.pump(const Duration(seconds: 5));
    expect(find.text('Incoming voice call'), findsNothing);
  });

  testWidgets('call refused for the microphone: the chat offers Settings after the call screen closes', (t) async {
    final b = FakeCalls();
    final e = FakeEngine()..mic = false;
    await t.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(b), callEngineProvider.overrideWithValue(e)],
        child: MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Scaffold(
            appBar: AppBar(
              actions: [CallButton(peer: _peer, connectedAt: DateTime.now().subtract(const Duration(days: 30)))],
            ),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 100));
    await t.tap(find.byType(CallButton));
    await t.pump();
    await t.pump();
    expect(find.textContaining('Allow the microphone to make calls. You can change'), findsOneWidget);
    await t.pump(const Duration(seconds: 2));
    await t.pump(const Duration(milliseconds: 500));
    expect(find.text('Allow the microphone to make calls.'), findsOneWidget, reason: 'the chat shows the message');
    expect(find.text('Settings'), findsOneWidget, reason: 'with a way to the phone settings');
    expect(b.ended, isEmpty, reason: 'no call was created');
  });

  testWidgets('showSnack can carry one action button', (t) async {
    var tapped = 0;
    await t.pumpWidget(
      MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showSnack(context, 'Allow it.', actionLabel: 'Settings', onAction: () => tapped++),
              child: const Text('go'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('go'));
    await t.pump();
    await t.pump(const Duration(milliseconds: 400));
    await t.tap(find.text('Settings'));
    expect(tapped, 1);
    // Without an action nothing extra is drawn.
    await t.pump(const Duration(seconds: 7));
  });
}
