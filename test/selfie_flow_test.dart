import 'dart:typed_data';
import 'dart:ui' as ui;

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
}
