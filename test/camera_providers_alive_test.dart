import 'package:finder_app/core/theme.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/features/chat/attach_source.dart';
import 'package:finder_app/features/verification/selfie_camera.dart';
import 'package:finder_app/features/verification/selfie_flow.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

// The real camera objects are created by autoDispose providers. A provider that is only READ is thrown away a moment
// later; a thrown-away camera refuses to start ("The camera is off", or a capture button that loads for ever). These
// tests use the REAL providers (no fakes) so that cannot come back.
void main() {
  test('why the screens must listen: a provider that is only read is thrown away', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final cam = c.read(selfieCameraProvider) as DeviceSelfieCamera;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(cam.isDisposed, isTrue, reason: 'this is the failure the screens had');
  });

  test('listening keeps all three camera objects alive, and closing the listener frees them', () async {
    final c = ProviderContainer();
    addTearDown(c.dispose);
    final subs = [c.listen(selfieCameraProvider, (_, _) {}), c.listen(attachSourceProvider, (_, _) {})];
    final selfie = c.read(selfieCameraProvider) as DeviceSelfieCamera;
    final attach = c.read(attachSourceProvider) as DeviceAttachSource;
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(selfie.isDisposed, isFalse);
    expect(attach.isDisposed, isFalse);
    for (final s in subs) {
      s.close();
    }
    await Future<void>.delayed(const Duration(milliseconds: 80));
    expect(selfie.isDisposed, isTrue, reason: 'the lens is freed when the screen is gone');
    expect(attach.isDisposed, isTrue);
  });

  testWidgets('selfie screen with the REAL camera provider: the camera object stays alive while the screen is open', (t) async {
    await t.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => t.binding.setSurfaceSize(null));
    await t.pumpWidget(
      ProviderScope(
        overrides: [backendProvider.overrideWithValue(DemoBackend())],
        child: MaterialApp(theme: buildTheme(Brightness.light), home: const SelfieFlow()),
      ),
    );
    await t.pump(const Duration(milliseconds: 600));
    await t.tap(find.text('Next'));
    await t.pump(const Duration(milliseconds: 300));
    await t.pump(const Duration(seconds: 2));
    final container = ProviderScope.containerOf(t.element(find.byType(SelfieFlow)));
    final cam = container.read(selfieCameraProvider) as DeviceSelfieCamera;
    expect(cam.isDisposed, isFalse, reason: 'it was thrown away before, so the camera never started');
    // The start itself needs a real phone; what matters here is that its camera object was not thrown away.
    await t.pumpWidget(const SizedBox());
    await t.pump(const Duration(seconds: 40)); // lets the start's own time limits run out
  });
}
