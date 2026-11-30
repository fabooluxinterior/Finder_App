import 'package:finder_app/core/errors.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/profile_builder/photo_grid.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/models/profile_catalog.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

PhotoSlot _slot(int i) => PhotoSlot(mediaId: 'm$i', url: '');

const _base = PublicProfile(id: 'me', fullName: 'Me', age: 26, city: 'Kochi', bio: '', primaryPhoto: null, isPremium: false);

Future<void> _open(WidgetTester t, {required int photos, required bool onboarded}) async {
  await t.binding.setSurfaceSize(const Size(400, 900));
  addTearDown(() => t.binding.setSurfaceSize(null));
  await t.pumpWidget(
    ProviderScope(
      overrides: [
        photoSlotsProvider.overrideWith((ref) async => [for (var i = 0; i < photos; i++) _slot(i)]),
        myProfileProvider.overrideWith((ref) async => _base.copyWith(isOnboarded: onboarded)),
      ],
      child: MaterialApp(
        theme: buildTheme(Brightness.dark),
        home: const Scaffold(body: SingleChildScrollView(child: PhotoGrid())),
      ),
    ),
  );
  await t.pump();
  await t.pump(const Duration(milliseconds: 100));
  await t.tap(find.bySemanticsLabel('Photo 1. Options'));
  await t.pump();
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('editing: with four photos on an onboarded profile Remove is not offered, Replace is', (t) async {
    await _open(t, photos: 4, onboarded: true);
    expect(find.text('Replace photo'), findsOneWidget);
    expect(find.text('Remove photo'), findsNothing);
    expect(find.textContaining('need 4 photos'), findsOneWidget, reason: 'the existing hint says why');
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('editing: with five photos Remove is offered', (t) async {
    await _open(t, photos: 5, onboarded: true);
    expect(find.text('Remove photo'), findsOneWidget);
    await t.pump(const Duration(seconds: 8));
  });

  testWidgets('onboarding: Remove stays available before the profile is set up', (t) async {
    await _open(t, photos: 4, onboarded: false);
    expect(find.text('Remove photo'), findsOneWidget);
    await t.pump(const Duration(seconds: 8));
  });

  test('demo backend follows the same rule: an onboarded profile cannot drop below four photos', () async {
    final b = DemoBackend();
    final slots = await b.photoSlots();
    // The demo account is onboarded with its sample photos; go down to four, then the next removal is refused.
    var live = slots.where((s) => !s.pending).toList();
    final me = await b.myProfile();
    if (me == null || !me.isOnboarded) return; // not the demo's starting state: nothing to assert
    while (live.length > photosMin) {
      await b.removePhoto(live.removeLast().mediaId);
    }
    expect(
      () => b.removePhoto(live.last.mediaId),
      throwsA(isA<AppException>().having((e) => e.code, 'code', AppErrorCode.photoMinimum)),
    );
  });
}
