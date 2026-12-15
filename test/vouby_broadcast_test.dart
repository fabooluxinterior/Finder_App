import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/chats/chat_archive.dart';
import 'package:finder_app/features/notices/vouby_broadcast_card.dart';
import 'package:finder_app/features/notices/vouby_notices.dart';
import 'package:finder_app/features/notices/vouby_screen.dart';
import 'package:finder_app/models/vouby_broadcast.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

VoubyBroadcastRow _row(
  String id, {
  BroadcastCategory category = BroadcastCategory.offer,
  String title = 'Vouby Peek week',
  DateTime? at,
  String? link = 'https://vouby.app/offer',
  String? imagePath,
}) => VoubyBroadcastRow(
  id: id,
  category: category,
  title: title,
  body: 'Half price until Sunday.',
  deliveredAt: at ?? DateTime.now(),
  linkLabel: link == null ? null : 'Get offer',
  linkUrl: link,
  imagePath: imagePath,
);

ProviderContainer _container(DemoBackend b) {
  final c = ProviderContainer(
    overrides: [authUserProvider.overrideWith((ref) => Stream.value('u1')), backendProvider.overrideWithValue(b)],
  );
  addTearDown(c.dispose);
  return c;
}

Future<void> _load(ProviderContainer c) async {
  c.listen(authUserProvider, (_, _) {});
  c.listen(chatArchiveProvider, (_, _) {});
  c.listen(voubyProvider, (_, _) {});
  await Future<void>.delayed(const Duration(milliseconds: 80));
}

Widget _app(DemoBackend b, Widget child) => ProviderScope(
  overrides: [backendProvider.overrideWithValue(b)],
  child: MaterialApp(
    theme: buildTheme(Brightness.light),
    home: Scaffold(body: child),
  ),
);

void main() {
  setUp(() => TestWidgetsFlutterBinding.ensureInitialized());

  group('link check', () {
    test('only https links with a real host are opened', () {
      expect(safeBroadcastLink('https://vouby.app/offer?x=1'), isNotNull);
      expect(safeBroadcastLink('  HTTPS://Vouby.app  '), isNotNull);
      expect(safeBroadcastLink('http://vouby.app'), isNull);
      expect(safeBroadcastLink('javascript:alert(1)'), isNull);
      expect(safeBroadcastLink('intent://x#Intent;scheme=https;end'), isNull);
      expect(safeBroadcastLink('file:///etc/passwd'), isNull);
      expect(safeBroadcastLink('https://user:pw@vouby.app'), isNull);
      expect(safeBroadcastLink('https://nodot'), isNull);
      expect(safeBroadcastLink('https://a b.com'), isNull);
      expect(safeBroadcastLink('https://'), isNull);
      expect(safeBroadcastLink(''), isNull);
      expect(safeBroadcastLink(null), isNull);
    });

    test('an unknown category id falls back to announcement', () {
      expect(BroadcastCategory.fromId('offer'), BroadcastCategory.offer);
      expect(BroadcastCategory.fromId('something-new'), BroadcastCategory.announcement);
    });
  });

  group('support updates in the Vouby chat', () {
    testWidgets('the chat shows them as bubbles with one pair of chips under the latest', (t) async {
      SharedPreferences.setMockInitialValues({});
      await t.binding.setSurfaceSize(const Size(400, 900));
      addTearDown(() => t.binding.setSurfaceSize(null));
      final b = DemoBackend();
      final c = _container(b);
      await t.runAsync(() async {
        await _load(c);
        final v = c.read(voubyProvider.notifier);
        await v.syncTickets();
        b.addNotificationForTest('ticket_reply', 'Reply on ticket VB-7', 'Please send a screenshot');
        b.addNotificationForTest('ticket_resolved', 'Ticket VB-7 was resolved', 'You can reopen it or rate our support.');
        await v.syncTickets();
      });
      await t.pumpWidget(
        UncontrolledProviderScope(
          container: c,
          child: MaterialApp(theme: buildTheme(Brightness.light), home: const VoubyScreen()),
        ),
      );
      await t.pump(const Duration(milliseconds: 200));
      expect(find.text('Reply from the team · VB-7'), findsOneWidget);
      expect(find.text('Resolved · VB-7'), findsOneWidget);
      expect(find.text('Open request'), findsOneWidget, reason: 'only under the latest update');
      expect(find.text('All my requests'), findsOneWidget);
      expect(find.descendant(of: find.byType(VoubyScreen), matching: find.byType(TextField)), findsNothing);
    });

    test('new ticket updates are copied once; old ones and other kinds are not', () async {
      SharedPreferences.setMockInitialValues({});
      final b = DemoBackend();
      b.addNotificationForTest('ticket_reply', 'Reply on ticket VB-OLD', 'Old reply from before this phone');
      final c = _container(b);
      await _load(c);
      final v = c.read(voubyProvider.notifier);
      expect(await v.syncTickets(), 0, reason: 'first run only remembers what already exists');
      expect(c.read(voubyProvider).notices.where((n) => n.kind == VoubyKind.ticket), isEmpty);

      b.addNotificationForTest('ticket_created', 'Ticket VB-1 received', 'Thanks, we have your request.');
      b.addNotificationForTest('ticket_reply', 'Reply on ticket VB-1', 'Please send a screenshot');
      b.addNotificationForTest(
        'ticket_waiting_for_user',
        'Ticket VB-1: we need more information',
        'Open My tickets to see the details.',
      );
      b.addNotificationForTest('ticket_in_progress', 'Ticket VB-1 is being looked at', 'not shown here');
      b.addNotificationForTest('trial', 'Trial ends soon', 'not a ticket update');
      b.addNotificationForTest('ticket_resolved', 'Ticket VB-1 was resolved', 'You can reopen it or rate our support.');
      expect(await v.syncTickets(), 4);
      final tickets = c.read(voubyProvider).notices.where((n) => n.kind == VoubyKind.ticket).toList();
      expect(tickets.map((n) => n.title), contains('Reply from the team · VB-1'));
      expect(tickets.map((n) => n.title), contains('We need your reply · VB-1'));
      expect(tickets.map((n) => n.body), contains('Open your request to answer the team.'));
      expect(ticketNoOf('Resolved · VB-9C2LQ'), 'VB-9C2LQ');
      expect(tickets.map((n) => n.title), isNot(contains('Ticket VB-1 is being looked at')));
      expect(c.read(voubyProvider).unread, 4);
      expect(await v.syncTickets(), 0, reason: 'each update is added once');
    });
  });

  group('sync into the Vouby thread', () {
    test('new messages are added once, count as unread, bring Vouby back and survive a restart', () async {
      SharedPreferences.setMockInitialValues({});
      final b = DemoBackend();
      final c = _container(b);
      await _load(c);
      final v = c.read(voubyProvider.notifier);
      expect(await v.syncBroadcasts(), 0);

      c.read(chatArchiveProvider.notifier).archive([voubyId]);
      final t0 = DateTime.now().subtract(const Duration(minutes: 5));
      b.demoBroadcasts
        ..add(_row('b1', at: t0))
        ..add(_row('b2', category: BroadcastCategory.safety, title: 'Stay safe', at: t0.add(const Duration(minutes: 1))));
      expect(await v.syncBroadcasts(), 2);
      expect(await v.syncBroadcasts(), 0, reason: 'nothing new the second time');
      final s = c.read(voubyProvider);
      expect(s.notices.map((n) => n.broadcast?.id), ['b1', 'b2']);
      expect(s.notices.first.kind, VoubyKind.broadcast);
      expect(s.unread, 2);
      expect(s.latest?.title, 'Stay safe', reason: 'the chat row previews the newest message');
      expect(c.read(chatArchiveProvider).has(voubyId), isFalse, reason: 'a new message brings Vouby back from Archive');

      await Future<void>.delayed(const Duration(milliseconds: 50));
      final again = _container(b);
      await _load(again);
      final n = again.read(voubyProvider).notices;
      expect(n.length, 2);
      expect(n.first.broadcast?.category, BroadcastCategory.offer);
      expect(n.first.broadcast?.linkUrl, 'https://vouby.app/offer');
    });

    test('opening the thread marks messages opened; deleting the chat does not bring old ones back', () async {
      SharedPreferences.setMockInitialValues({});
      final b = DemoBackend()..demoBroadcasts.add(_row('b1', at: DateTime.now().subtract(const Duration(minutes: 1))));
      final c = _container(b);
      await _load(c);
      final v = c.read(voubyProvider.notifier);
      await v.syncBroadcasts();
      expect(c.read(voubyProvider).notices.single.broadcast!.opened, isFalse);
      v.openThread();
      expect(c.read(voubyProvider).notices.single.broadcast!.opened, isTrue);
      v.markClicked('b1');
      expect(c.read(voubyProvider).notices.single.broadcast!.clicked, isTrue);

      await v.clear();
      expect(await v.syncBroadcasts(), 0);
      expect(c.read(voubyProvider).notices, isEmpty);
    });

    test('older stored notices (without a message) still load', () {
      final n = VoubyNotice.fromJson({'id': 1, 'k': 'pinOn', 't': 'PIN', 'b': 'x', 'a': 1000});
      expect(n?.kind, VoubyKind.pinOn);
      expect(n?.broadcast, isNull);
      expect(VoubyNotice.fromJson({'id': 1, 'k': 'from-the-future', 't': 'x', 'b': 'y', 'a': 1}), isNull);
    });
  });

  group('card', () {
    testWidgets('shows the tag, title and text, and the button reports a tap', (t) async {
      VoubyBroadcastRow? tapped;
      await t.pumpWidget(_app(DemoBackend(), VoubyBroadcastCard(broadcast: _row('b1'), onLink: (b) => tapped = b)));
      expect(find.text('Offer'), findsOneWidget);
      expect(find.text('Vouby Peek week'), findsOneWidget);
      expect(find.text('Half price until Sunday.'), findsOneWidget);
      expect(find.text('Get offer'), findsOneWidget);
      expect(find.byKey(const ValueKey('broadcast-image-failed')), findsNothing);
      await t.tap(find.byKey(const ValueKey('broadcast-link')));
      expect(tapped?.id, 'b1');
    });

    testWidgets('no button for an unsafe link or without a link', (t) async {
      await t.pumpWidget(_app(DemoBackend(), VoubyBroadcastCard(broadcast: _row('b1', link: 'http://vouby.app'))));
      expect(find.byKey(const ValueKey('broadcast-link')), findsNothing);
      await t.pumpWidget(_app(DemoBackend(), VoubyBroadcastCard(broadcast: _row('b2', link: null))));
      expect(find.byKey(const ValueKey('broadcast-link')), findsNothing);
      expect(find.text('Vouby Peek week'), findsOneWidget);
    });

    testWidgets('a picture that cannot be loaded shows a retry box instead of breaking the card', (t) async {
      await t.pumpWidget(
        _app(DemoBackend(), VoubyBroadcastCard(broadcast: _row('b1', imagePath: '11111111-2222-3333-4444-555555555555.png'))),
      );
      await t.pump(); // the signed address is asked for (the demo has none)
      await t.pump();
      expect(find.byKey(const ValueKey('broadcast-image-failed')), findsOneWidget);
      expect(find.text('Vouby Peek week'), findsOneWidget);
    });

    testWidgets('every category has its own tag', (t) async {
      for (final cat in BroadcastCategory.values) {
        await t.pumpWidget(_app(DemoBackend(), VoubyBroadcastCard(broadcast: _row('x', category: cat))));
        expect(find.text(cat.label), findsOneWidget);
      }
    });
  });
}
