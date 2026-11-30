import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:async';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/verification/selfie_camera.dart';
import 'package:finder_app/features/verification/selfie_flow.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeCam implements SelfieCamera {
  FakeCam(this.png);
  final Uint8List png;
  int shots = 0;
  @override
  Future<bool> init() async => true;
  @override
  Widget preview(BuildContext context) => const ColoredBox(color: Color(0xFF223344));
  @override
  Future<SelfieShot?> capture() async {
    shots++;
    return SelfieShot(png, 'fake$shots.png');
  }

  @override
  void dispose() {}
}

class FakeReader implements FaceReader {
  FakeReader(this.queue);
  final List<FaceReading> queue;
  @override
  Future<FaceReading> read(SelfieShot shot) async => queue.removeAt(0);
  @override
  void dispose() {}
}

Future<Uint8List> _png() async {
  final rec = ui.PictureRecorder();
  Canvas(rec).drawRect(const Rect.fromLTWH(0, 0, 30, 40), Paint()..color = Colors.teal);
  final img = await rec.endRecording().toImage(30, 40);
  return (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

Future<void> _tapCapture(WidgetTester t) async {
  await t.tap(find.text('Capture selfie').last);
  await t.pump(const Duration(milliseconds: 50));
  await t.pump(const Duration(milliseconds: 200)); // the photo is saved in the background
}

void main() {
  Future<(DemoBackend, FakeCam)> open(WidgetTester t, List<FaceReading> readings) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final png = (await t.runAsync(_png))!;
    final b = DemoBackend();
    final cam = FakeCam(png);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(b),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(FakeReader(readings)),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 900));
    return (b, cam);
  }

  testWidgets('selfie flow: guidelines, then each tap goes straight to the next angle, and Submit after three', (t) async {
    final (_, cam) = await (() async {
      await t.binding.setSurfaceSize(const Size(390, 844));
      return open(t, [
        const FaceReading(faces: 1, yaw: 2), // front
        const FaceReading(faces: 1, yaw: 26), // left
        const FaceReading(faces: 1, yaw: -25), // right
      ]);
    })();
    expect(selfieFlowOpen.value, isTrue);
    expect(find.text('Camera on'), findsOneWidget);

    // Each tap moves on at once, without waiting for the photo or the face check.
    await t.tap(find.text('Capture selfie').last);
    await t.pump(const Duration(milliseconds: 50));
    expect(find.text('Turn your head to the left'), findsOneWidget);
    await t.pump(const Duration(milliseconds: 300));
    await _tapCapture(t);
    expect(find.text('Turn your head to the right'), findsOneWidget);
    await _tapCapture(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Check your photos'), findsOneWidget);
    expect(find.text('Submit'), findsOneWidget, reason: 'after the third photo the button becomes Submit');
    expect(find.text('Capture selfie'), findsNothing);
    expect(cam.shots, 3);

    await t.tap(find.text('Submit'));
    await t.pump(const Duration(milliseconds: 200));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('A person will check this'), findsOneWidget, reason: 'the existing backend sends it to review first');
    await t.pump(const Duration(seconds: 7)); // the demo backend's own timers
  });

  testWidgets('selfie flow: a photo that was not turned enough is caught at Submit and retaken', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    await open(t, [
      const FaceReading(faces: 1, yaw: 2), // front ok
      const FaceReading(faces: 1, yaw: 5), // left: not turned enough
      const FaceReading(faces: 1, yaw: -25), // right ok
      const FaceReading(faces: 1, yaw: 26), // left again
      const FaceReading(faces: 1, yaw: -24), // right again
    ]);
    await _tapCapture(t);
    await _tapCapture(t);
    await _tapCapture(t);
    await t.tap(find.text('Submit'));
    await t.pump(const Duration(milliseconds: 100));
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Left photo: Turn your head a little more.'), findsOneWidget);
    expect(find.text('Turn your head to the left'), findsOneWidget, reason: 'it goes back to the angle to retake');
    await _tapCapture(t);
    await _tapCapture(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Submit'), findsOneWidget);
  });

  testWidgets('selfie flow: a slow face check never holds up the next photo, and the pictures turn green', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final png = (await t.runAsync(_png))!;
    final gates = [Completer<FaceReading>(), Completer<FaceReading>(), Completer<FaceReading>()];
    var n = 0;
    final cam = FakeCam(png);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(_GatedReader(() => gates[n++].future)),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 900));
    await _tapCapture(t);
    await _tapCapture(t);
    await _tapCapture(t);
    expect(cam.shots, 3, reason: 'all three photos were taken while no face check had finished');
    expect(find.byIcon(Icons.check_rounded), findsNothing);
    gates[0].complete(const FaceReading(faces: 1, yaw: 1));
    gates[1].complete(const FaceReading(faces: 1, yaw: 27));
    gates[2].complete(const FaceReading(faces: 1, yaw: -27, fitHint: 'Keep your whole face inside the circle.'));
    await t.pump(const Duration(milliseconds: 100));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byIcon(Icons.check_rounded), findsNWidgets(2), reason: 'front and left fit the circle: green');
    expect(find.byIcon(Icons.close_rounded), findsOneWidget, reason: 'right does not fit: red');
    expect(find.textContaining('Right photo: Keep your whole face inside the circle.'), findsOneWidget);
    await t.tap(find.text('Right'));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Turn your head to the right'), findsOneWidget, reason: 'tapping the red picture retakes it');
    await t.pump(const Duration(seconds: 7));
  });

  test('faceFitHint: a centred, big enough face fits; off to the side, too small or cut off does not', () {
    const img = ui.Size(720, 960); // a portrait photo: the circle is the middle 720 square
    expect(faceFitHint(const ui.Rect.fromLTWH(210, 330, 300, 340), img), isNull);
    expect(faceFitHint(const ui.Rect.fromLTWH(20, 330, 300, 340), img), 'Keep your whole face inside the circle.');
    expect(faceFitHint(const ui.Rect.fromLTWH(300, 450, 100, 120), img), 'Move closer so your face fills the circle.');
    expect(faceFitHint(const ui.Rect.fromLTWH(60, 100, 600, 700), img), 'Keep your whole face inside the circle.');
    expect(faceFitHint(const ui.Rect.fromLTWH(0, 0, 10, 10), null), isNull, reason: 'cannot tell: not blocked');
    // A landscape file with the face in the middle fits too.
    expect(faceFitHint(const ui.Rect.fromLTWH(330, 190, 300, 340), const ui.Size(960, 720)), isNull);
  });
}

class _GatedReader implements FaceReader {
  _GatedReader(this.next);
  final Future<FaceReading> Function() next;
  @override
  Future<FaceReading> read(SelfieShot shot) => next();
  @override
  void dispose() {}
}
