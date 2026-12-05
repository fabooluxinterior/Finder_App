import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:finder_app/core/pinch_zoom.dart';

void main() {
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
