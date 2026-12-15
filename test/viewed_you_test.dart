import 'package:finder_app/core/theme.dart';
import 'package:finder_app/features/plans/feature_gate.dart';
import 'package:finder_app/features/requests/requests_screen.dart';
import 'package:finder_app/models/follow_request.dart';
import 'package:finder_app/models/plans.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

ProfileViewer _v(String name, {bool preview = false, int count = 1}) => ProfileViewer(
  id: preview ? '' : 'id-$name',
  name: name,
  age: 26,
  city: 'Kochi',
  occupation: 'Designer',
  photoUrl: null,
  verified: false,
  viewCount: count,
  lastViewedAt: DateTime.now().subtract(const Duration(hours: 2)),
  preview: preview,
);

Future<void> _open(WidgetTester t, List<ProfileViewer> viewers, {int count = 0, bool fail = false}) async {
  await t.binding.setSurfaceSize(const Size(390, 844));
  addTearDown(() => t.binding.setSurfaceSize(null));
  final onError = FlutterError.onError;
  FlutterError.onError = (d) {
    if (!d.exceptionAsString().contains('overflowed')) onError?.call(d);
  };
  addTearDown(() => FlutterError.onError = onError);
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        profileViewersProvider.overrideWith((ref) async => fail ? throw StateError('server') : viewers),
        featureGateProvider.overrideWith((ref) async => FeatureGate(viewerCount: count)),
        incomingRequestsProvider.overrideWith((ref) async => const IncomingRequests(count: 0, requests: [])),
      ],
      child: MaterialApp(theme: buildTheme(Brightness.light), home: const RequestsScreen()),
    ),
  );
  await t.pumpAndSettle();
  await t.tap(find.text('Viewed you'));
  await t.pumpAndSettle();
}

void main() {
  testWidgets('Free with viewers: names show, and both plan buttons sit under the rows', (t) async {
    await _open(t, [_v('Ananya', preview: true), _v('Aditya', preview: true)], count: 2);
    expect(find.text('Ananya 26', findRichText: true), findsOneWidget);
    expect(find.text('Kochi · Designer'), findsNWidgets(2));
    expect(find.text('See who viewed you'), findsOneWidget);
    expect(find.text('See plans'), findsOneWidget);
    expect(find.text('Send request'), findsNothing);
  });

  testWidgets('no viewers: a quiet empty state and no buttons, on any plan', (t) async {
    await _open(t, const []);
    expect(find.text('No views yet'), findsOneWidget);
    expect(find.text('See who viewed you'), findsNothing);
    expect(find.text('See plans'), findsNothing);
  });

  testWidgets('Peek and Spotlight rows keep Send request and no plan buttons', (t) async {
    await _open(t, [_v('Ananya'), _v('Aditya', count: 3)], count: 2);
    expect(find.text('Send request'), findsNWidgets(2));
    expect(find.text('See who viewed you'), findsNothing);
  });

  testWidgets('nobody viewed you and the list cannot load: still the empty state, never a blank screen', (t) async {
    await _open(t, const [], fail: true);
    expect(find.text('No views yet'), findsOneWidget);
    expect(find.text('No internet connection'), findsNothing);
  });
}
