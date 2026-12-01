import 'dart:typed_data';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/chat/call_log_bubble.dart';
import 'package:finder_app/features/chat/chat_screen.dart';
import 'package:finder_app/models/call_log.dart';
import 'package:finder_app/models/follow_request.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

Uint8List _bytes(int n) => Uint8List.fromList(List.filled(n, 7));

Future<(DemoBackend, List<Connection>)> _world() async {
  final b = DemoBackend();
  await b.verifyOtp(OtpChannel.email, 'asha@example.com', '123456');
  await b.setDob(DateTime(1998, 3, 3));
  await b.acknowledgeStandards('2026-11-11');
  await b.createProfile(
    fullName: 'Asha Menon',
    city: 'Kochi',
    details: const ProfilePatch({
      ProfilePatch.gender: 'woman',
      ProfilePatch.bio: 'Filter coffee and long walks by the sea.',
      ProfilePatch.prefGenders: ['man'],
      ProfilePatch.interestTags: ['Hiking', 'Chess', 'Poetry', 'Baking', 'Cycling'],
      ProfilePatch.prompts: [
        {'prompt_id': 'p1', 'answer': 'Evening chai at Fort Kochi'},
        {'prompt_id': 'p4', 'answer': 'Sunrise, appam, nap'},
      ],
    }),
  );
  for (var i = 0; i < 4; i++) {
    await b.uploadPhoto(_bytes(1000 + i), mime: 'image/webp');
  }
  await b.completeOnboarding();
  return (b, await b.connections());
}

Widget _app(DemoBackend b, Widget home) => ProviderScope(
  overrides: [backendProvider.overrideWithValue(b), purchasesProvider.overrideWithValue(DemoPurchases(b))],
  child: MaterialApp(theme: buildTheme(Brightness.dark), home: home),
);

Future<void> _settle(WidgetTester t) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pump(const Duration(milliseconds: 600));
  await t.pump(const Duration(milliseconds: 300));
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  testWidgets('chat: finished calls sit in the timeline with the messages, and a new call appears live', (t) async {
    await t.binding.setSurfaceSize(const Size(520, 1800));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final (b, all) = (await t.runAsync(_world))!;
    final conn = all.firstWhere((c) => c.hasChat);
    await t.pumpWidget(_app(b, ChatScreen(peer: conn.profile)));
    await _settle(t);

    // The eight sample calls (every way a call can end) are all there.
    expect(find.byType(CallLogBubble), findsNWidgets(8));
    expect(find.text('4:32'), findsOneWidget);
    expect(find.text('8:47'), findsOneWidget);
    expect(find.text('1:02:15'), findsOneWidget);
    expect(find.text('No answer'), findsOneWidget);
    expect(find.text('Cancelled'), findsOneWidget);
    expect(find.text('Declined'), findsNWidgets(2));
    expect(find.text('Missed voice call'), findsOneWidget);

    // Calls and messages are one list in time order: the outgoing 4:32 call (18.5 h ago) comes before the first message
    // of the thread's last stretch (30 min ago), and the newest call (5 h ago) before it.
    final callY = t.getTopLeft(find.text('1:02:15')).dy;
    final lastMsgY = t.getTopLeft(find.textContaining('Kashi Art')).dy;
    expect(callY, lessThan(lastMsgY), reason: 'the 5 h old call is above the message from 30 minutes ago');
    expect(t.getTopLeft(find.text('4:32')).dy, lessThan(callY));

    // A call that ends while the chat is open appears at once, at the bottom.
    b.addCall(
      conn.profile.id,
      CallLog(id: 'live-1', outgoing: false, state: 'missed', createdAt: DateTime.now(), endedAt: DateTime.now()),
    );
    await _settle(t);
    expect(find.byType(CallLogBubble), findsNWidgets(9));
    expect(find.text('Missed voice call'), findsNWidgets(2));
    // The list is anchored at the bottom, so measure again: the new call is the lowest item, below the last message.
    final msgNow = t.getTopLeft(find.textContaining('Kashi Art')).dy;
    final missedYs = [for (final e in find.text('Missed voice call').evaluate()) t.getTopLeft(find.byWidget(e.widget)).dy];
    expect(missedYs.reduce((a, b) => a > b ? a : b), greaterThan(msgNow), reason: 'the new call is below the last message');

    // Tapping a bubble starts a call through the same call flow as the header button (before the waiting time is over
    // that flow shows its "calling opens soon" sheet).
    await t.tap(find.text('4:32'));
    await _settle(t);
    expect(find.text('Calling opens soon'), findsOneWidget);
    // No video-call entry anywhere in the chat header.
    expect(find.byIcon(Icons.videocam_rounded), findsNothing);
    expect(find.byIcon(Icons.videocam_outlined), findsNothing);
  });

  test(
    'chats list: calls become the preview when they are the newest thing, and a missed call is unread until the chat opens',
    () async {
      final (b, all) = (await _world());
      final conn = all.firstWhere((c) => c.hasChat);
      expect(conn.lastMessage, contains('Kashi'), reason: 'the sample calls are older than the last message');
      final baseUnread = conn.unread;

      b.addCall(
        conn.profile.id,
        CallLog(id: 'm1', outgoing: false, state: 'missed', createdAt: DateTime.now(), endedAt: DateTime.now()),
      );
      var now = (await b.connections()).firstWhere((c) => c.profile.id == conn.profile.id);
      expect(now.lastMessage, '📞 Missed voice call');
      expect(now.lastIsMissedCall, isTrue);
      expect(now.unread, baseUnread + 1);

      await b.markCallsSeen(conn.profile.id);
      now = (await b.connections()).firstWhere((c) => c.profile.id == conn.profile.id);
      expect(now.unread, baseUnread, reason: 'opening the chat clears the missed call');
      expect(now.lastMessage, '📞 Missed voice call', reason: 'it is still the newest thing');

      b.addCall(
        conn.profile.id,
        CallLog(
          id: 'a1',
          outgoing: true,
          state: 'ended',
          createdAt: DateTime.now().add(const Duration(seconds: 1)),
          answeredAt: DateTime.now().add(const Duration(seconds: 2)),
          endedAt: DateTime.now().add(const Duration(seconds: 276)),
        ),
      );
      now = (await b.connections()).firstWhere((c) => c.profile.id == conn.profile.id);
      expect(now.lastMessage, 'Voice call · 4:34');
      expect(now.lastIsMissedCall, isFalse);
      expect(now.unread, baseUnread);
    },
  );

  test('demo chatCalls pages newest first', () async {
    final (b, all) = await _world();
    final id = all.firstWhere((c) => c.hasChat).profile.id;
    final page = await b.chatCalls(id);
    expect(page.length, 8);
    expect([for (var i = 1; i < page.length; i++) page[i - 1].createdAt.isAfter(page[i].createdAt)], everyElement(isTrue));
    final older = await b.chatCalls(id, before: page[3].createdAt);
    expect(older.length, 4);
  });
}
