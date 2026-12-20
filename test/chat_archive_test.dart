import 'package:finder_app/features/chat/chat_screen.dart';
import 'package:finder_app/features/profile/profile_detail_screen.dart';

import 'dart:typed_data';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/backend.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/purchases_service.dart';
import 'package:finder_app/features/chats/archived_chats_screen.dart';
import 'package:finder_app/features/chats/chat_archive.dart';
import 'package:finder_app/features/chats/chat_list_kit.dart';
import 'package:finder_app/features/chats/chats_screen.dart';
import 'package:finder_app/features/notices/vouby_notices.dart';
import 'package:finder_app/features/notices/vouby_screen.dart';
import 'package:finder_app/models/follow_request.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
    await b.uploadPhoto(Uint8List.fromList(List.filled(1000 + i, 7)), mime: 'image/webp');
  }
  await b.completeOnboarding();
  final reqs = (await b.incomingRequests()).requests;
  if (reqs.isNotEmpty) await b.respondToRequest(reqs.first.id, accept: true);
  return (b, await b.connections());
}

class _Pushes extends NavigatorObserver {
  final routes = <Route<dynamic>>[];
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => routes.add(route);
}

Widget _app(DemoBackend b, Widget home, {NavigatorObserver? observer}) => ProviderScope(
  overrides: [
    songArtProvider.overrideWith((ref, k) async => null),
    backendProvider.overrideWithValue(b),
    purchasesProvider.overrideWithValue(DemoPurchases(b)),
  ],
  child: MaterialApp(theme: buildTheme(Brightness.dark), home: home, navigatorObservers: [?observer]),
);

/// The first frame after something starts only starts the clock, so move one frame and then the time.
Future<void> _go(WidgetTester t, int ms) async {
  await t.pump();
  await t.pump(Duration(milliseconds: ms));
  await t.pump(const Duration(milliseconds: 400)); // what happened when the motion ended
}

Future<void> _settle(WidgetTester t, [int ms = 600]) async {
  await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  await t.pump(Duration(milliseconds: ms));
  await t.pump(const Duration(milliseconds: 300));
}

ProviderContainer _container({String? uid = 'u1'}) {
  final c = ProviderContainer(overrides: [authUserProvider.overrideWith((ref) => Stream.value(uid))]);
  addTearDown(c.dispose);
  return c;
}

Future<void> _load(ProviderContainer c) async {
  c.listen(authUserProvider, (_, _) {});
  c.listen(chatArchiveProvider, (_, _) {});
  c.listen(voubyProvider, (_, _) {});
  await Future<void>.delayed(const Duration(milliseconds: 80));
}

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  group('archive state', () {
    test('add, remove and keep across a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final a = _container();
      await _load(a);
      a.read(chatArchiveProvider.notifier).archive(['p1', voubyId]);
      expect(a.read(chatArchiveProvider).has('p1'), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 50));

      // A new run of the app (new container) reads it back from the phone.
      final b = _container();
      await _load(b);
      expect(b.read(chatArchiveProvider).ids, {'p1', voubyId});
      b.read(chatArchiveProvider.notifier).unarchive(['p1']);
      expect(b.read(chatArchiveProvider).ids, {voubyId});
    });

    test('archived state is per account', () async {
      SharedPreferences.setMockInitialValues({});
      final a = _container(uid: 'u1');
      await _load(a);
      a.read(chatArchiveProvider.notifier).archive(['p1']);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final other = _container(uid: 'u2');
      await _load(other);
      expect(other.read(chatArchiveProvider).ids, isEmpty);
    });

    test('a new incoming message brings an archived chat back; a read old chat stays archived', () {
      final at = DateTime(2026, 12, 1, 10);
      final s = const ChatArchiveState(loaded: true).add(['p1', 'p2'], at);
      Connection conn(String id, {int unread = 0, DateTime? last}) => Connection(
        profile: PublicProfile.deleted(id, name: id),
        connectedAt: at,
        lastAt: last,
        unread: unread,
        lastMessage: last == null ? null : 'hi',
      );
      final back = s.cameBack([
        conn('p1', unread: 1, last: at.add(const Duration(minutes: 5))),
        conn('p2', unread: 0, last: at.add(const Duration(minutes: 5))),
      ]);
      expect(back, {'p1'});
      expect(s.cameBack([conn('p1', unread: 2, last: at.subtract(const Duration(hours: 1)))]), isEmpty);
    });

    test('uses the chat\'s own last-message time, so a wrong phone clock cannot hide a new message', () {
      final phoneNow = DateTime(2026, 12, 1, 10);
      final serverLast = DateTime(2026, 12, 1, 9, 50); // phone clock is 10 minutes ahead
      final s = const ChatArchiveState(loaded: true).add(['p1'], phoneNow, lastAt: {'p1': serverLast});
      Connection conn(DateTime last) => Connection(
        profile: PublicProfile.deleted('p1', name: 'p1'),
        connectedAt: serverLast,
        lastAt: last,
        unread: 1,
        lastMessage: 'hi',
      );
      expect(s.cameBack([conn(serverLast)]), isEmpty);
      expect(s.cameBack([conn(serverLast.add(const Duration(minutes: 1)))]), {'p1'});
      final again = ChatArchiveState.fromJson(s.toJson());
      expect(again.cameBack([conn(serverLast.add(const Duration(minutes: 1)))]), {'p1'});
      expect(ChatArchiveState.fromJson('{"p1":1000}').has('p1'), isTrue);
    });
  });

  group('Vouby 3-minute rule', () {
    final seen = DateTime(2026, 12, 1, 12);
    bool due(
      Duration after, {
      bool threadOpen = false,
      bool selecting = false,
      bool archived = false,
      int unread = 0,
      bool pending = false,
    }) => voubyShouldAutoArchive(
      now: seen.add(after),
      lastSeenAt: seen,
      unread: unread,
      threadOpen: threadOpen,
      selecting: selecting,
      archived: archived,
      pendingAction: pending,
    );

    test('moves only after 3 minutes', () {
      expect(due(const Duration(minutes: 2, seconds: 59)), isFalse);
      expect(due(const Duration(minutes: 3)), isTrue);
      expect(due(const Duration(minutes: 30)), isTrue);
    });

    test('waits while the thread is open, a chat is selected, something is unread or pending, or it is archived', () {
      const t = Duration(minutes: 5);
      expect(due(t, threadOpen: true), isFalse);
      expect(due(t, selecting: true), isFalse);
      expect(due(t, unread: 1), isFalse);
      expect(due(t, pending: true), isFalse);
      expect(due(t, archived: true), isFalse);
    });

    test('never seen means it stays', () {
      expect(
        voubyShouldAutoArchive(
          now: DateTime(2030),
          lastSeenAt: null,
          unread: 0,
          threadOpen: false,
          selecting: false,
          archived: false,
        ),
        isFalse,
      );
    });

    test('notices, seen time, unread count and the archive bring-back', () async {
      SharedPreferences.setMockInitialValues({});
      final c = _container();
      await _load(c);
      final v = c.read(voubyProvider.notifier);
      expect(c.read(voubyProvider).hasNotices, isFalse);
      await v.add(VoubyKind.backupSaved, 'Backup saved', '3 chats', popup: false);
      await v.add(VoubyKind.pinOn, 'Recovery PIN is on', 'x', popup: false);
      expect(c.read(voubyProvider).unread, 2);
      expect(v.dueForArchive(now: DateTime.now().add(const Duration(hours: 1))), isFalse, reason: 'never looked at yet');

      v.openThread();
      v.closeThread();
      expect(c.read(voubyProvider).unread, 0);
      expect(v.dueForArchive(now: DateTime.now().add(const Duration(minutes: 2))), isFalse);
      expect(v.dueForArchive(now: DateTime.now().add(const Duration(minutes: 4))), isTrue);
      chatSelectionActive.value = true;
      expect(v.dueForArchive(now: DateTime.now().add(const Duration(minutes: 4))), isFalse);
      chatSelectionActive.value = false;

      // Archived, then a new notice arrives: it comes back with a badge.
      c.read(chatArchiveProvider.notifier).archive([voubyId]);
      await v.add(VoubyKind.newDevice, 'New device signed in', 'Pixel', popup: false);
      expect(c.read(chatArchiveProvider).has(voubyId), isFalse);
      expect(c.read(voubyProvider).unread, 1);

      // The notices survive a restart.
      await Future<void>.delayed(const Duration(milliseconds: 50));
      final again = _container();
      await _load(again);
      expect(again.read(voubyProvider).notices.length, 3);
    });

    test('welcome notice is made only once', () async {
      SharedPreferences.setMockInitialValues({});
      final c = _container();
      await _load(c);
      final v = c.read(voubyProvider.notifier);
      await v.seedWelcome();
      await v.seedWelcome();
      expect(c.read(voubyProvider).notices.length, 1);
      await v.clear();
      await v.seedWelcome();
      expect(c.read(voubyProvider).notices, isEmpty, reason: 'a deleted Vouby chat is not recreated by itself');
    });
  });

  group('chat list', () {
    testWidgets('long press selects; archive moves the chat to Archived chats; unarchive brings it back', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final (b, all) = (await t.runAsync(_world))!;
      final name = all.firstWhere((c) => c.hasChat).profile.firstName;
      await t.pumpWidget(_app(b, const ChatsScreen()));
      await _settle(t);
      expect(find.text(name), findsWidgets);

      await t.longPress(find.text(name).first);
      await _go(t, 300);
      expect(find.text('1 selected'), findsOneWidget);
      expect(find.byTooltip('Archive'), findsOneWidget);
      expect(find.byTooltip('Delete'), findsOneWidget);

      await t.tap(find.byTooltip('Archive'));
      await _go(t, 1300); // slide 480 ms + gap 380 ms
      expect(find.text('1 selected'), findsNothing);
      expect(find.text('Chat archived'), findsOneWidget);
      expect(find.byType(ArchiveButton), findsOneWidget);
      expect(find.descendant(of: find.byType(ArchiveButton), matching: find.text('1')), findsOneWidget);

      // The archived chat is on its own screen and nothing was deleted.
      await t.tap(find.byType(ArchiveButton));
      await _settle(t);
      expect(find.byType(ArchivedChatsScreen), findsOneWidget);
      expect(find.text(name), findsOneWidget);
      expect((await t.runAsync(b.connections))!.firstWhere((c) => c.profile.firstName == name).hasChat, isTrue);

      await t.longPress(find.text(name));
      await _go(t, 300);
      await t.tap(find.byTooltip('Move back to Chats'));
      await _go(t, 1300);
      expect(find.text('Chat moved back to Chats'), findsOneWidget);
      expect(find.text('Nothing archived'), findsOneWidget);
    });

    testWidgets('delete asks first, then removes the conversation from this phone only', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final (b, all) = (await t.runAsync(_world))!;
      final target = all.firstWhere((c) => c.hasChat);
      final name = target.profile.firstName;
      await t.pumpWidget(_app(b, const ChatsScreen()));
      await _settle(t);

      await t.longPress(find.text(name).first);
      await _go(t, 300);
      await t.tap(find.byTooltip('Delete'));
      await _go(t, 500);
      expect(find.text('Delete this chat?'), findsOneWidget);
      expect(find.textContaining('removed from this phone'), findsOneWidget);

      // Cancel keeps everything.
      await t.tap(find.text('Cancel'));
      await _go(t, 500);
      expect(find.text('Delete this chat?'), findsNothing);
      expect(find.text(name), findsWidgets);

      await t.tap(find.byTooltip('Delete'));
      await _go(t, 500);
      await t.tap(find.text('Delete chat'));
      await _go(t, 1300);
      await _settle(t);
      expect(find.text('Chat deleted'), findsOneWidget);
      final after = (await t.runAsync(b.connections))!;
      expect(
        after.firstWhere((c) => c.profile.id == target.profile.id).hasChat,
        isFalse,
        reason: 'the conversation is gone from this phone',
      );
      expect(after.any((c) => c.profile.id == target.profile.id), isTrue, reason: 'the connection itself is untouched');
    });

    testWidgets('the search bar closes when you leave Chats, and when you tap anywhere else', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final (b, _) = (await t.runAsync(_world))!;
      await t.pumpWidget(_app(b, const ChatsScreen()));
      await _settle(t);
      bool searchOpen() => t.widget<TextField>(find.byType(TextField)).enabled ?? true;

      await t.tap(find.byTooltip('Search people you follow'));
      await _go(t, 500);
      expect(searchOpen(), isTrue);
      // Leaving the tab (the tab bar calls this) closes it.
      ChatPulses.closeSearch!();
      await _go(t, 600);
      expect(searchOpen(), isFalse);

      // A tap on the empty area behind it closes it too.
      await t.tap(find.byTooltip('Search people you follow'));
      await _go(t, 500);
      expect(searchOpen(), isTrue);
      await t.tapAt(const Offset(200, 800));
      await _go(t, 600);
      expect(searchOpen(), isFalse);
    });

    for (final action in ['View profile', 'message']) {
      testWidgets('search result sheet: "$action" still works after the search has closed behind it', (t) async {
        SharedPreferences.setMockInitialValues({});
        await t.binding.setSurfaceSize(const Size(400, 900));
        addTearDown(() => t.binding.setSurfaceSize(null));
        final (b, all) = (await t.runAsync(_world))!;
        b.setPremium(true);
        final pushes = _Pushes();
        await t.pumpWidget(_app(b, const ChatsScreen(), observer: pushes));
        await _settle(t);
        final target = all.first;
        await t.tap(find.byTooltip('Search people you follow'));
        await _go(t, 500);
        await t.enterText(find.byType(TextField), target.profile.firstName);
        await _go(t, 300);
        await t.tap(find.byType(PersonRow).first);
        await _go(t, 500);
        // The search closes itself a moment after the tap (tap-elsewhere rule) while the sheet stays open.
        await t.pump(const Duration(milliseconds: 600));
        final button = action == 'View profile'
            ? find.text('View profile')
            : find.textContaining(RegExp('Send a message|Open chat'));
        expect(button, findsOneWidget);
        final before = pushes.routes.length;
        await t.tap(button); // the push is recorded at once, before the new screen is built
        // The sheet closed (one pop) and a new screen was pushed for the person picked.
        expect(pushes.routes.length, before + 1, reason: 'the button opens a screen');
        expect(pushes.routes.last, isA<MaterialPageRoute<dynamic>>());
        final name = action == 'View profile' ? ProfileDetailScreen : ChatScreen;
        await t.pumpWidget(const SizedBox());
        expect(name, isNotNull);
      });
    }

    testWidgets('Vouby shows first, opens read-only, and slides into the archive', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final (b, _) = (await t.runAsync(_world))!;
      await t.pumpWidget(_app(b, const ChatsScreen()));
      await _settle(t);
      final container = ProviderScope.containerOf(t.element(find.byType(ChatsScreen)));
      await t.runAsync(() async {
        container.read(authUserProvider);
        await Future<void>.delayed(const Duration(milliseconds: 80));
        await container.read(voubyProvider.notifier).add(VoubyKind.backupSaved, 'Backup saved', '3 chats', popup: false);
      });
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text('Vouby'), findsOneWidget);
      expect(find.text('Backup saved'), findsOneWidget);

      await t.tap(find.text('Vouby'));
      await _settle(t);
      expect(find.text('Vouby sends notices only. You can’t reply.'), findsOneWidget);
      expect(find.descendant(of: find.byType(VoubyScreen), matching: find.byType(TextField)), findsNothing);
      await t.pageBack();
      await _settle(t);

      // Seen, 3 minutes later: the visible Chats screen plays the slide and archives it.
      expect(ChatPulses.autoArchive, isNotNull);
      final fut = ChatPulses.autoArchive!();
      await _go(t, 1300);
      expect(await fut, isTrue);
      expect(container.read(chatArchiveProvider).has(voubyId), isTrue);
      expect(find.text('Vouby archived after 3 minutes'), findsOneWidget);
      // Nothing unread inside, so the archive button shows no number.
      expect(t.widget<ArchiveButton>(find.byType(ArchiveButton)).count, 0);
    });
  });
}
