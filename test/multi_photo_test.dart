import 'dart:async';
import 'dart:typed_data';

import 'package:finder_app/core/image_optimizer.dart';
import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/data/media_service.dart';
import 'package:finder_app/features/profile_builder/photo_grid.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class _Media extends MediaService {
  _Media(this.photos);
  final List<Uint8List> photos;
  int? askedFor;
  @override
  Future<List<Uint8List>> pickOriginalPhotos(int limit) async {
    askedFor = limit;
    return photos.take(limit).toList();
  }
}

Uint8List _bytes(int n) => Uint8List.fromList(List.filled(n, n % 250));

void main() {
  testWidgets('six photos at once: three at a time, each in its own slot, a refused one is listed', (t) async {
    final media = _Media([for (var i = 1; i <= 6; i++) _bytes(i)]);
    final gates = <int, Completer<void>>{};
    var running = 0, peak = 0;
    Future<OptimizedImage> prepare(Uint8List b) async {
      final n = b.length;
      running++;
      if (running > peak) peak = running;
      final g = gates[n] = Completer<void>();
      await g.future;
      running--;
      if (n == 2) throw const ImageOptimizeException('That photo isn’t one we can use.');
      return OptimizedImage(_bytes(1000 + n), 'image/jpeg', 200, 200);
    }

    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          mediaProvider.overrideWithValue(media),
          photoPreparerProvider.overrideWithValue(prepare),
          myProfileProvider.overrideWith((ref) async => null),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const Scaffold(body: SingleChildScrollView(child: PhotoGrid())),
        ),
      ),
    );
    await t.pump();
    await t.pump(const Duration(milliseconds: 100));
    expect(find.text('Waiting…'), findsNothing);

    // One tap on the first free slot opens the multi-select for all six free slots.
    await t.tap(find.bySemanticsLabel('Add photo 1'));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 100));
    expect(media.askedFor, 6);
    expect(gates.length, 3, reason: 'three are prepared at once');
    expect(find.text('Waiting…'), findsNWidgets(3), reason: 'the other three wait in their own slots');
    expect(find.text('Optimising…'), findsNWidgets(3));

    // Photos finish in any order; the next one starts as soon as a place frees up.
    gates[1]!.complete();
    for (var i = 0; i < 40 && gates.length < 4; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(gates.length, 4, reason: 'a freed place starts the next photo');
    for (final n in [2, 3, 4, 5, 6]) {
      for (var i = 0; i < 30 && gates[n] == null; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      gates[n]!.complete();
      await t.pump(const Duration(milliseconds: 100));
    }
    for (var i = 0; i < 30; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    expect(peak, lessThanOrEqualTo(3), reason: 'never more than three at a time');
    expect(find.textContaining('1 photo not added'), findsOneWidget);
    expect(find.textContaining('Photo 2: That photo isn’t one we can use.'), findsOneWidget);
    await t.tap(find.text('Choose another photo'));
    await t.pump(const Duration(milliseconds: 300));
    expect(find.textContaining('5 of 6'), findsOneWidget, reason: 'five were added, one refused');
  });
}
