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
  await t.pump(const Duration(milliseconds: 200));
  await t.pump(const Duration(milliseconds: 1000));
  await t.pump(const Duration(milliseconds: 900));
  await t.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('selfie flow: guidelines, camera in the circle, front / left / right with pose hints, then verified', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final png = (await t.runAsync(_png))!;
    final b = DemoBackend();
    final reader = FakeReader([
      const FaceReading(faces: 0), // nobody in view
      const FaceReading(faces: 1, yaw: 2), // front ok
      const FaceReading(faces: 1, yaw: 5), // left: not turned enough
      const FaceReading(faces: 1, yaw: 26), // left ok
      const FaceReading(faces: 1, yaw: 24), // right: same way as left
      const FaceReading(faces: 1, yaw: -25), // right ok
    ]);
    final cam = FakeCam(png);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(b),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(reader),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    // Guidelines first.
    expect(find.text('Ready to take a selfie?'), findsOneWidget);
    expect(find.text('Remove your mask for a clear selfie.'), findsOneWidget);
    expect(find.text('Take off your glasses to prevent glare or reflections.'), findsOneWidget);
    expect(find.text('Remove anything that covers your face.'), findsOneWidget);
    expect(find.text('Take your selfie in a well-lit space.'), findsOneWidget);
    expect(selfieFlowOpen.value, isTrue);

    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.text('Capture selfie'), findsWidgets, reason: 'the front step: camera on inside the circle');
    expect(find.text('Camera on'), findsOneWidget);

    await _tapCapture(t);
    expect(find.textContaining('could not see your face'), findsOneWidget, reason: 'no face: a hint, still on the front step');
    await _tapCapture(t);
    expect(find.text('Turn your head to the left'), findsOneWidget);
    await _tapCapture(t);
    expect(find.text('Turn your head a little more.'), findsOneWidget);
    await _tapCapture(t);
    expect(find.text('Turn your head to the right'), findsOneWidget);
    await _tapCapture(t);
    expect(find.text('Turn the other way for this one.'), findsOneWidget, reason: 'both sides cannot be the same way');
    await _tapCapture(t);
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await t.pump(const Duration(milliseconds: 600));
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('A person will check this'), findsOneWidget, reason: 'the existing backend sends it to review first');
    expect(cam.shots, 6);
    await t.pump(const Duration(seconds: 7)); // the demo backend's own timers
  });
}
