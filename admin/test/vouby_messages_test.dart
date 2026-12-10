import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vouby_admin/api.dart';
import 'package:vouby_admin/demo_api.dart';
import 'package:vouby_admin/models_vouby.dart';
import 'package:vouby_admin/pages/vouby_messages.dart';

void _size(WidgetTester t, double w, [double h = 1400]) {
  t.view.physicalSize = Size(w, h);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
}

void main() {
  test('links: only https addresses are accepted', () {
    expect(voubyLinkProblem('https://vouby.app/offer'), isNull);
    expect(voubyLinkProblem('HTTPS://vouby.app'), isNull);
    expect(voubyLinkProblem('http://vouby.app'), isNotNull);
    expect(voubyLinkProblem('javascript:alert(1)'), isNotNull);
    expect(voubyLinkProblem('https://has space.com'), isNotNull);
    expect(voubyLinkProblem('https://'), isNotNull);
    expect(voubyLinkProblem('https://localhost'), isNotNull);
    expect(voubyLinkProblem(''), isNotNull);
  });

  test('images: JPG, PNG, WebP up to 5 MB', () {
    expect(voubyImageProblem(mime: 'image/png', bytes: 1000), isNull);
    expect(voubyImageProblem(mime: 'image/webp', bytes: voubyImageMaxBytes), isNull);
    expect(voubyImageProblem(mime: 'image/gif', bytes: 1000), isNotNull);
    expect(voubyImageProblem(mime: 'image/jpeg', bytes: voubyImageMaxBytes + 1), isNotNull);
    expect(voubyImageProblem(mime: 'image/jpeg', bytes: 0), isNotNull);
  });

  test('demo api applies the same rules, schedules, tests and cancels', () async {
    final api = DemoAdminApi();
    await expectLater(api.sendVouby(category: 'offer', title: '', body: 'x', audience: 'all'), throwsA(isA<AdminException>()));
    await expectLater(
      api.sendVouby(category: 'offer', title: 'T', body: 'x', audience: 'all', linkLabel: 'Go', linkUrl: 'http://a.com'),
      throwsA(isA<AdminException>()),
    );
    await expectLater(
      api.sendVouby(
        category: 'offer',
        title: 'T',
        body: 'x',
        audience: 'all',
        image: VoubyImageFile(name: 'a.gif', mime: 'image/gif', bytes: Uint8List(3)),
      ),
      throwsA(isA<AdminException>()),
    );
    final r = await api.sendVouby(
      category: 'offer',
      title: 'T',
      body: 'x',
      audience: 'free',
      linkLabel: 'Go',
      linkUrl: 'https://a.com/x',
    );
    expect(r.recipients, 80);
    final t = await api.sendVouby(category: 'event', title: 'Test', body: 'x', audience: 'all', test: true);
    expect(t.recipients, 1);
    final s = await api.sendVouby(
      category: 'event',
      title: 'Later',
      body: 'x',
      audience: 'all',
      when: DateTime.now().add(const Duration(hours: 2)),
    );
    expect(s.scheduled, isTrue);
    expect((await api.voubyBroadcasts()).length, 3);
    expect(await api.cancelVouby(s.id), isTrue);
    expect(await api.cancelVouby(r.id), isFalse);
    expect((await api.voubyBroadcasts()).length, 2);
  });

  testWidgets('page fits a phone, with every option open', (t) async {
    _size(t, 390, 2400);
    final api = DemoAdminApi();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VoubyMessagesPage(api: api)),
      ),
    );
    await t.tap(find.byKey(const ValueKey('vm-link')));
    await t.pump();
    await t.tap(find.text('Schedule'));
    await t.pump();
    expect(t.takeException(), isNull);
  });

  testWidgets('page: preview follows the form, the link needs https, send asks first and lands in Recent sends', (t) async {
    _size(t, 1200);
    final api = DemoAdminApi();
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: VoubyMessagesPage(api: api)),
      ),
    );
    await t.pump();

    expect(t.widget<FilledButton>(find.byKey(const ValueKey('vm-send'))).onPressed, isNull);
    await t.tap(find.byKey(const ValueKey('cat-offer')));
    await t.enterText(find.byKey(const ValueKey('vm-title')), 'Fast-Track week');
    await t.enterText(find.byKey(const ValueKey('vm-body')), 'Half price until Sunday.');
    await t.pump();
    expect(
      find.descendant(of: find.byKey(const ValueKey('vm-preview-card')), matching: find.text('Fast-Track week')),
      findsOneWidget,
    );
    expect(find.descendant(of: find.byKey(const ValueKey('vm-preview-card')), matching: find.text('Offer')), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('vm-send'))).onPressed, isNotNull);

    await t.tap(find.byKey(const ValueKey('vm-link')));
    await t.pump();
    await t.enterText(find.byKey(const ValueKey('vm-label')), 'Get offer');
    await t.enterText(find.byKey(const ValueKey('vm-url')), 'http://vouby.app');
    await t.pump();
    expect(find.text('The link must start with https://'), findsOneWidget);
    expect(t.widget<FilledButton>(find.byKey(const ValueKey('vm-send'))).onPressed, isNull);
    await t.enterText(find.byKey(const ValueKey('vm-url')), 'https://vouby.app/offer');
    await t.pump();
    expect(find.byKey(const ValueKey('vm-preview-button')), findsOneWidget);

    await t.ensureVisible(find.byKey(const ValueKey('vm-send')));
    await t.tap(find.byKey(const ValueKey('vm-send')));
    await t.pumpAndSettle();
    expect(find.textContaining('You can\'t unsend it.'), findsOneWidget);
    await t.tap(find.text('Send').last);
    await t.pumpAndSettle();
    expect(find.textContaining('Sent to 120 people'), findsOneWidget);
    expect((await api.voubyBroadcasts()).single.title, 'Fast-Track week');
    expect(find.text('Fast-Track week'), findsOneWidget); // in Recent sends; the form was cleared
  });
}
