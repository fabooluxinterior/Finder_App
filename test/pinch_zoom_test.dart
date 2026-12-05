import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finder_app/core/pinch_zoom.dart';

void main() {
  pinchInList();
  gliding();
  testWidgets('two fingers zoom in place and glide back; one finger or a tap does nothing', (tester) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: GestureDetector(
              onTap: () => taps++,
              child: const PinchZoom(
                child: SizedBox(
                  width: 200,
                  height: 200,
                  child: ColoredBox(color: Colors.red, key: Key('photo')),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    final c = tester.getCenter(find.byKey(const Key('photo')));
    // single tap: nothing opens, the tap still reaches the parent
    await tester.tapAt(c);
    expect(taps, 1);
    expect(find.byKey(const Key('photo')), findsOneWidget);

    final a = await tester.startGesture(c - const Offset(20, 0), pointer: 1);
    final b = await tester.startGesture(c + const Offset(20, 0), pointer: 2);
    await a.moveTo(c - const Offset(80, 0));
    await b.moveTo(c + const Offset(80, 0));
    await tester.pump();
    expect(find.byKey(const Key('photo')), findsNWidgets(2)); // the zoomed copy floats above
    final f = find.byKey(const Key('photo')).last;
    expect(tester.getBottomRight(f).dx - tester.getTopLeft(f).dx, greaterThan(300)); // scaled by the overlay Transform

    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('photo')), findsOneWidget);
    expect(tester.getCenter(find.byKey(const Key('photo'))), c);
  });
}

void pinchInList() {
  testWidgets('works inside a scrolling page with a child that is not itself hit-testable (like an image)', (tester) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: const [
              SizedBox(height: 100),
              PinchZoom(child: SizedBox(key: Key('img'), width: 300, height: 300)),
              SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    final c = tester.getCenter(find.byKey(const Key('img')));
    final a = await tester.startGesture(c - const Offset(20, 0), pointer: 1);
    final b = await tester.startGesture(c + const Offset(20, 0), pointer: 2);
    await a.moveTo(c - const Offset(80, 30));
    await b.moveTo(c + const Offset(80, 30));
    await tester.pump();
    expect(find.byKey(const Key('img')), findsNWidgets(2));
    expect(controller.offset, 0); // the page did not scroll
    await a.up();
    await b.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('img')), findsOneWidget);
  });
}

void gliding() {
  testWidgets('gliding back never dips down or up: a centred pinch stays centred every frame, even if the page is nudged', (
    tester,
  ) async {
    final controller = ScrollController();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListView(
            controller: controller,
            children: const [
              SizedBox(height: 100),
              PinchZoom(child: SizedBox(key: Key('img'), width: 300, height: 300)),
              SizedBox(height: 1500),
            ],
          ),
        ),
      ),
    );
    final c = tester.getCenter(find.byKey(const Key('img')));
    final a = await tester.startGesture(c - const Offset(20, 0), pointer: 1);
    final b = await tester.startGesture(c + const Offset(20, 0), pointer: 2);
    await a.moveTo(c - const Offset(90, 0));
    await b.moveTo(c + const Offset(90, 0));
    await tester.pump();
    await a.up();
    await b.up();
    for (var i = 0; i < 40; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      final copy = find.byKey(const Key('img'));
      final centre = tester.getCenter(copy.last);
      expect((centre.dy - c.dy).abs(), lessThan(1.0), reason: 'frame $i: the photo must not drift up or down');
    }
    await tester.pumpAndSettle();
    expect(tester.getCenter(find.byKey(const Key('img'))), c);
    expect(controller.offset, 0);
  });
}
