import 'dart:typed_data';
import 'dart:ui' as ui;
import 'dart:async';

import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/verification/selfie_camera.dart';
import 'package:finder_app/features/verification/selfie_flow.dart';
import 'package:finder_app/models/security.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

class FakeCam implements SelfieCamera {
  FakeCam(this.png, {this.startGate, this.results});

  /// What each start answers, in order (then ok). For the permission pop-up cases.
  final List<CameraStart>? results;
  final Uint8List png;
  int shots = 0;

  @override
  String? lastError;

  /// True while the (fake) lens is held: the phone's green dot.
  bool on = false;
  int releases = 0;

  /// When set, starting the camera waits for it (a slow start).
  final Completer<void>? startGate;

  @override
  Future<CameraStart> init() async {
    await startGate?.future;
    final r = (results != null && results!.isNotEmpty) ? results!.removeAt(0) : CameraStart.ok;
    on = r == CameraStart.ok;
    return r;
  }

  @override
  Future<void> release() async {
    on = false;
    releases++;
  }

  @override
  Widget preview(BuildContext context) => const ColoredBox(color: Color(0xFF223344));
  @override
  Future<SelfieShot?> capture() async {
    shots++;
    return SelfieShot(png, 'fake$shots.png');
  }

  @override
  void dispose() {
    on = false;
  }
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

  testWidgets('selfie flow: the reviewer\'s reason is shown above the guidelines', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          selfieCameraProvider.overrideWithValue(FakeCam(Uint8List(0))),
          faceReaderProvider.overrideWithValue(FakeReader([])),
        ],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: const SelfieFlow(
            wasRejected: true,
            notice: VerificationNotice(decision: 'reverify', reason: 'Your face was cut off. Please sit in good light.'),
          ),
        ),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    expect(find.text('Re-verification needed'), findsOneWidget);
    expect(find.text('Your face was cut off. Please sit in good light.'), findsOneWidget);
    expect(find.text('Please take your selfie again.'), findsOneWidget);
    expect(find.text('Ready to take a selfie?'), findsOneWidget);
  });

  testWidgets('selfie flow: the camera is released after the third photo, in the background, and on the guidelines', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final png = (await t.runAsync(_png))!;
    final cam = FakeCam(png);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(
            FakeReader([
              const FaceReading(faces: 1, yaw: 1),
              const FaceReading(faces: 1, yaw: 27),
              const FaceReading(faces: 1, yaw: -27),
              const FaceReading(faces: 1, yaw: 1),
            ]),
          ),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    expect(cam.on, isFalse, reason: 'the guidelines screen does not use the camera');
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(milliseconds: 900));
    expect(cam.on, isTrue);

    // The app goes to the background and comes back.
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(milliseconds: 100));
    expect(cam.on, isFalse, reason: 'sent to the background: the green dot goes out');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 300));
    expect(cam.on, isTrue, reason: 'back in front: the camera is on again');

    await _tapCapture(t);
    await _tapCapture(t);
    expect(cam.on, isTrue, reason: 'still taking photos');
    await _tapCapture(t);
    await t.pump(const Duration(milliseconds: 400));
    expect(cam.on, isFalse, reason: 'all three taken: the camera is released before Submit');
    expect(find.text('Submit'), findsOneWidget, reason: 'Submit still works without the camera');

    // Back to the last step: the camera is needed again; back to the guidelines: it is released.
    await t.tap(find.bySemanticsLabel('Back'));
    await t.pump(const Duration(milliseconds: 400));
    expect(cam.on, isTrue);
    for (var i = 0; i < 3; i++) {
      await t.tap(find.bySemanticsLabel('Back'));
      await t.pump(const Duration(milliseconds: 150));
    }
    await t.pump(const Duration(milliseconds: 400));
    expect(find.text('Ready to take a selfie?'), findsOneWidget);
    expect(cam.on, isFalse, reason: 'back on the guidelines: no camera');
  });

  testWidgets('selfie flow: leaving while the camera is still starting never leaves it on', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    final png = (await t.runAsync(_png))!;
    final gate = Completer<void>();
    final cam = FakeCam(png, startGate: gate);
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(FakeReader([])),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300)); // the camera is still starting
    await t.pumpWidget(const SizedBox()); // the person leaves the screen
    gate.complete(); // the camera finishes starting after they left
    await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await t.pump(const Duration(milliseconds: 100));
    expect(cam.on, isFalse, reason: 'it was closed as soon as it finished starting');
  });

  Future<FakeCam> openWith(WidgetTester t, FakeCam cam) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [
          backendProvider.overrideWithValue(DemoBackend()),
          selfieCameraProvider.overrideWithValue(cam),
          faceReaderProvider.overrideWithValue(FakeReader([])),
        ],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    return cam;
  }

  testWidgets('camera permission: a real refusal says so with Try again; the phone asks again and it starts', (t) async {
    final png = (await t.runAsync(_png))!;
    final cam = await openWith(t, FakeCam(png, results: [CameraStart.denied, CameraStart.ok]));
    await t.pump(const Duration(milliseconds: 900));
    expect(find.textContaining('needs the camera'), findsOneWidget);
    expect(
      find.text('Open settings'),
      findsOneWidget,
      reason: 'after a refusal the phone stops asking: settings is the way back',
    );
    expect(cam.on, isFalse);
    await t.tap(find.text('Try again'));
    await t.pump(const Duration(milliseconds: 500));
    expect(cam.on, isTrue, reason: 'allowed on the second ask');
    expect(find.textContaining('needs the camera'), findsNothing);
    expect(find.text('Try again'), findsNothing);
    expect(find.text('Open settings'), findsNothing);
  });

  testWidgets('camera could not start for another reason: the screen names the cause and Try again retries', (t) async {
    final png = (await t.runAsync(_png))!;
    final cam = await openWith(
      t,
      FakeCam(png, results: [CameraStart.unavailable, CameraStart.ok])..lastError = 'cameraNotReadable',
    );
    await t.pump(const Duration(milliseconds: 900));
    expect(find.textContaining('could not be started (cameraNotReadable)'), findsOneWidget);
    expect(find.text('Open settings'), findsNothing, reason: 'settings only after a real refusal');
    await t.tap(find.text('Try again'));
    await t.pump(const Duration(milliseconds: 500));
    expect(cam.on, isTrue);
    expect(find.textContaining('could not be started'), findsNothing);
  });

  testWidgets('camera permission: an interrupted start (the phone\'s pop-up took focus) retries quietly, no error', (t) async {
    final png = (await t.runAsync(_png))!;
    final cam = await openWith(t, FakeCam(png, results: [CameraStart.interrupted, CameraStart.ok]));
    await t.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('needs the camera'), findsNothing, reason: 'no false "allow camera" message');
    expect(find.text('Try again'), findsNothing);
    await t.pump(const Duration(milliseconds: 900)); // the quiet retry
    expect(cam.on, isTrue);
    expect(find.text('Camera on'), findsOneWidget);
  });

  testWidgets('camera permission: the pop-up making the app inactive does not cancel the start', (t) async {
    final png = (await t.runAsync(_png))!;
    final gate = Completer<void>();
    final cam = await openWith(t, FakeCam(png, startGate: gate));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive); // the phone\'s permission pop-up is showing
    await t.pump(const Duration(milliseconds: 100));
    gate.complete(); // the person tapped Allow
    await t.pump(const Duration(milliseconds: 500));
    expect(cam.on, isTrue, reason: 'inactive is ignored');
    expect(find.textContaining('needs the camera'), findsNothing);
  });

  testWidgets('camera: sent to the background while it is still starting, it is released once started, and restarts on return', (
    t,
  ) async {
    final png = (await t.runAsync(_png))!;
    final gate = Completer<void>();
    final cam = await openWith(t, FakeCam(png, startGate: gate));
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await t.pump(const Duration(milliseconds: 100));
    gate.complete();
    await t.pump(const Duration(milliseconds: 500));
    expect(cam.on, isFalse, reason: 'not left on in the background');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump(const Duration(milliseconds: 500));
    expect(cam.on, isTrue);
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
