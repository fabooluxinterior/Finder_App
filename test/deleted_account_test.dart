import 'dart:typed_data';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/calls/call_gate.dart' show CallButton;
import 'package:finder_app/features/chat/chat_screen.dart';
import 'package:finder_app/features/security/delete_reason.dart';
import 'package:finder_app/features/security/security_center_screen.dart';
import 'package:finder_app/models/follow_request.dart';
import 'package:finder_app/models/profile.dart';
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

  group('the reason question before deleting', () {
    Future<DeletionAnswer?> open(WidgetTester t) async {
      DeletionAnswer? answer;
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () async => answer = await showDeletionReason(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      return answer;
    }

    testWidgets('one reason must be chosen before Continue works, and "I found a match" is offered', (t) async {
      await t.binding.setSurfaceSize(const Size(500, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      await open(t);
      expect(find.text('Before you go'), findsOneWidget);
      expect(find.text('I found a match'), findsOneWidget);
      expect(find.text('I’d rather not say'), findsOneWidget);
      final cont = find.widgetWithText(TextButton, 'Continue');
      expect(t.widget<TextButton>(cont).onPressed, isNull, reason: 'nothing chosen yet');
      await t.tap(find.byKey(const ValueKey('reason_found_match')));
      await t.pump();
      expect(find.byKey(const ValueKey('congrats')), findsOneWidget);
      expect(t.widget<TextButton>(cont).onPressed, isNotNull);
    });

    testWidgets('the answer comes back; "something else" carries the optional words', (t) async {
      await t.binding.setSurfaceSize(const Size(500, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      DeletionAnswer? answer;
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () async => answer = await showDeletionReason(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.byKey(const ValueKey('reason_other')));
      await t.pump();
      await t.enterText(find.byKey(const ValueKey('reason_details')), '  too many chats  ');
      await t.tap(find.text('Continue'));
      await t.pumpAndSettle();
      expect((answer?.reason, answer?.details), ('other', 'too many chats'));
    });

    testWidgets('cancel returns nothing', (t) async {
      await t.binding.setSurfaceSize(const Size(500, 1200));
      addTearDown(() => t.binding.setSurfaceSize(null));
      DeletionAnswer? answer = const DeletionAnswer('x');
      await t.pumpWidget(
        MaterialApp(
          theme: buildTheme(Brightness.dark),
          home: Builder(
            builder: (c) => Scaffold(
              body: TextButton(onPressed: () async => answer = await showDeletionReason(c), child: const Text('open')),
            ),
          ),
        ),
      );
      await t.tap(find.text('open'));
      await t.pumpAndSettle();
      await t.tap(find.text('Cancel'));
      await t.pumpAndSettle();
      expect(answer, isNull);
    });
  });

  testWidgets('Security centre: Delete account asks why first, then the confirmation, and sends the reason', (t) async {
    await t.binding.setSurfaceSize(const Size(500, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final (b, _) = (await t.runAsync(_world))!;
    await t.pumpWidget(_app(b, const SecurityCenterScreen()));
    await _settle(t);
    await t.scrollUntilVisible(find.text('Delete account'), 300, scrollable: find.byType(Scrollable).first);
    await t.tap(find.text('Delete account'));
    await t.pumpAndSettle();
    expect(find.text('Before you go'), findsOneWidget, reason: 'the reason comes first');
    expect(find.text('Delete your account?'), findsNothing);
    await t.tap(find.byKey(const ValueKey('reason_found_match')));
    await t.pump();
    await t.tap(find.text('Continue'));
    await t.pumpAndSettle();
    expect(find.text('Delete your account?'), findsOneWidget);
    expect(find.textContaining('keep that chat'), findsOneWidget, reason: 'the person is told what the others will see');
    await t.enterText(find.byType(TextField), 'DELETE');
    await t.pump();
    await t.tap(find.text('Delete forever'));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
    await t.pump(const Duration(seconds: 1));
    expect(b.deletionReasons, [('found_match', null)]);
  });

  testWidgets('a deleted account: the chat stays, the text bar is off, a note says why, calls and profile are gone', (t) async {
    await t.binding.setSurfaceSize(const Size(520, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final (b, all) = (await t.runAsync(_world))!;
    final peer = all.firstWhere((c) => c.hasChat).profile;
    await t.runAsync(() async => b.simulatePeerDeleted(peer.id));
    final kept = (await t.runAsync(b.connections))!.firstWhere((c) => c.profile.id == peer.id);
    expect(kept.profile.isDeleted, isTrue);
    expect(kept.hasChat, isTrue, reason: 'the chat is still in the list');
    expect(kept.lastMessage, contains('Kashi'));
    expect(kept.iFollow || kept.followsMe, isFalse, reason: 'no longer a follower or following');

    await t.pumpWidget(_app(b, ChatScreen(peer: kept.profile)));
    await _settle(t);
    expect(find.textContaining('Kashi Art'), findsOneWidget, reason: 'the history is still readable');
    expect(find.textContaining('This user deleted their account'), findsOneWidget);
    expect(find.text('Account deleted'), findsOneWidget);
    // The text bar is switched off and there is no way to write, record, attach or call.
    final field = t.widget<TextField>(find.byType(TextField));
    expect(field.enabled, isFalse);
    expect(find.byType(CallButton), findsNothing, reason: 'no call button in the header');
    expect(find.byIcon(Icons.mic_none_rounded), findsNothing);
    expect(find.text('Message'), findsNothing);
  });

  testWidgets('a chat that is open when the other person deletes their account switches over', (t) async {
    await t.binding.setSurfaceSize(const Size(520, 1600));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final (b, all) = (await t.runAsync(_world))!;
    final peer = all.firstWhere((c) => c.hasChat).profile;
    await t.pumpWidget(_app(b, ChatScreen(peer: peer)));
    await _settle(t);
    expect(t.widget<TextField>(find.byType(TextField)).enabled, isNot(false));
    expect(find.byType(CallButton), findsOneWidget);

    await t.runAsync(() async => b.simulatePeerDeleted(peer.id));
    ProviderScope.containerOf(t.element(find.byType(ChatScreen))).invalidate(connectionsProvider);
    await _settle(t);
    expect(find.textContaining('This user deleted their account'), findsOneWidget);
    expect(t.widget<TextField>(find.byType(TextField)).enabled, isFalse);
    expect(find.byType(CallButton), findsNothing);
  });

  test('removing a chat with a deleted account clears it from the list and the phone', () async {
    final (b, all) = await _world();
    final id = all.firstWhere((c) => c.hasChat).profile.id;
    b.simulatePeerDeleted(id);
    expect((await b.connections()).any((c) => c.profile.id == id), isTrue);
    await b.removeDeletedChat(id);
    expect((await b.connections()).any((c) => c.profile.id == id), isFalse);
  });

  test('a person deleted before any chat leaves nothing to show', () async {
    final (b, _) = await _world();
    final reqs = (await b.incomingRequests()).requests;
    await b.respondToRequest(reqs.first.id, accept: true);
    final all = await b.connections();
    final quiet = all.firstWhere((c) => !c.hasChat).profile.id;
    b.simulatePeerDeleted(quiet);
    final after = await b.connections();
    expect(after.any((c) => c.profile.id == quiet), isFalse, reason: 'no history: the connection just ends');
    expect(after.length, all.length - 1);
  });

  test('the deleted placeholder never carries a photo or details', () {
    final p = PublicProfile.deleted('x', name: 'Ananya');
    expect((p.fullName, p.primaryPhoto, p.bio, p.city, p.photoCount, p.isDeleted), ('Ananya', null, '', '', 0, true));
    expect(PublicProfile.deleted('x').fullName, 'Deleted account');
    expect(PublicProfile.deleted('x', name: '  ').fullName, 'Deleted account');
  });
}
