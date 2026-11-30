import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_mlkit_face_detection/google_mlkit_face_detection.dart';

/// One photo taken by the front camera.
class SelfieShot {
  const SelfieShot(this.bytes, this.path);
  final Uint8List bytes;
  final String path;
}

/// What the face check found in a photo.
class FaceReading {
  const FaceReading({required this.faces, this.yaw, this.eyesOpen = true, this.fitHint});
  final int faces;

  /// Null when the face sits inside the circle; otherwise what to fix ("Keep your whole face inside the circle.").
  final String? fitHint;

  /// Head turn in degrees: about 0 facing the camera, larger either way when turned (the sign depends on the camera).
  final double? yaw;
  final bool eyesOpen;
}

/// The front camera. A fake replaces it in tests.
/// How a camera start ended. [interrupted] is not an error: the start was cancelled (the screen was left, or the phone's
/// own permission pop-up took focus) and can simply be tried again.
enum CameraStart { ok, denied, interrupted, unavailable }

abstract class SelfieCamera {
  /// Starts the camera. The phone's own permission pop-up appears by itself when access has not been given yet.
  Future<CameraStart> init();

  /// Turns the camera off right now (the phone's green dot goes out). [init] can be called again later.
  Future<void> release();
  Widget preview(BuildContext context);
  Future<SelfieShot?> capture();
  void dispose();
}

/// Looks at a photo and says how many faces are in it and how the head is turned.
abstract class FaceReader {
  Future<FaceReading> read(SelfieShot shot);
  void dispose();
}

final selfieCameraProvider = Provider.autoDispose<SelfieCamera>((ref) {
  final c = DeviceSelfieCamera();
  ref.onDispose(c.dispose);
  return c;
});

final faceReaderProvider = Provider.autoDispose<FaceReader>((ref) {
  final r = MlKitFaceReader();
  ref.onDispose(r.dispose);
  return r;
});

class DeviceSelfieCamera implements SelfieCamera {
  CameraController? _c;

  /// Every start and every release moves this on. A start that finishes after a release (or after the screen is gone)
  /// sees a newer number and closes what it just opened, so the camera never stays on by accident.
  int _epoch = 0;
  bool _disposed = false;

  @override
  Future<CameraStart> init() async {
    if (_disposed) return CameraStart.interrupted;
    final mine = ++_epoch;
    CameraController? c;
    try {
      final cams = await availableCameras();
      if (_disposed || mine != _epoch) return CameraStart.interrupted;
      final front = cams.where((d) => d.lensDirection == CameraLensDirection.front).toList();
      if (front.isEmpty) return CameraStart.unavailable;
      c = CameraController(front.first, ResolutionPreset.medium, enableAudio: false);
      await c.initialize();
      if (_disposed || mine != _epoch) {
        await c.dispose();
        return CameraStart.interrupted;
      }
      await _c?.dispose();
      _c = c;
      return CameraStart.ok;
    } on CameraException catch (e) {
      try {
        await c?.dispose(); // a camera that failed half way still holds the lens
      } catch (_) {}
      if (_disposed || mine != _epoch) return CameraStart.interrupted;
      // Only a real refusal of the phone's permission pop-up counts as "denied".
      return e.code.startsWith('CameraAccess') ? CameraStart.denied : CameraStart.unavailable;
    } catch (_) {
      try {
        await c?.dispose();
      } catch (_) {}
      return (_disposed || mine != _epoch) ? CameraStart.interrupted : CameraStart.unavailable;
    }
  }

  @override
  Future<void> release() async {
    _epoch++;
    final c = _c;
    _c = null;
    if (c == null) return;
    try {
      await c.dispose();
    } catch (_) {}
  }

  @override
  Widget preview(BuildContext context) {
    final c = _c;
    if (c == null || !c.value.isInitialized) return const SizedBox.shrink();
    final size = c.value.previewSize;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: size == null ? 1 : size.height, height: size == null ? 1 : size.width, child: CameraPreview(c)),
      ),
    );
  }

  @override
  Future<SelfieShot?> capture() async {
    final c = _c;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return null;
    final f = await c.takePicture();
    return SelfieShot(await f.readAsBytes(), f.path);
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(release());
  }
}

class MlKitFaceReader implements FaceReader {
  final _detector = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.fast),
  );

  @override
  Future<FaceReading> read(SelfieShot shot) async {
    try {
      final faces = await _detector.processImage(InputImage.fromFilePath(shot.path));
      if (faces.isEmpty) return const FaceReading(faces: 0);
      final f = faces.first;
      final open = ((f.leftEyeOpenProbability ?? 1) > 0.3) && ((f.rightEyeOpenProbability ?? 1) > 0.3);
      return FaceReading(
        faces: faces.length,
        yaw: f.headEulerAngleY,
        eyesOpen: open,
        fitHint: faces.length == 1 ? faceFitHint(f.boundingBox, await _size(shot.bytes)) : null,
      );
    } catch (_) {
      // The check itself failed (not the person): let a person look at the photos instead of blocking them.
      return const FaceReading(faces: 1, yaw: null);
    }
  }

  Future<ui.Size?> _size(Uint8List bytes) async {
    try {
      final buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      final d = await ui.ImageDescriptor.encoded(buffer);
      final s = ui.Size(d.width.toDouble(), d.height.toDouble());
      d.dispose();
      buffer.dispose();
      return s;
    } catch (_) {
      return null;
    }
  }

  @override
  void dispose() => _detector.close();
}

/// Is the face inside the circle that shows the middle of the picture? Null when it fits, else the advice.
/// [box] is in the picture's own pixels; the picture is a portrait or landscape photo, so the sides may be swapped.
String? faceFitHint(ui.Rect box, ui.Size? image) {
  if (image == null || image.isEmpty) return null; // cannot tell: not blocked
  var w = image.width, h = image.height;
  if ((box.right > w * 1.02 || box.bottom > h * 1.02) && box.right <= h * 1.02 && box.bottom <= w * 1.02) {
    final t = w;
    w = h;
    h = t; // the file is stored turned; the box is in the turned picture
  }
  final d = w < h ? w : h; // the circle is the middle square of the picture
  final r = d / 2 * 0.96;
  final c = ui.Offset(w / 2, h / 2);
  if (box.shortestSide < d * 0.30) return 'Move closer so your face fills the circle.';
  final corners = [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight];
  final farthest = corners.map((p) => (p - c).distance).reduce((a, b) => a > b ? a : b);
  if ((box.center - c).distance > r * 0.38 || farthest > r * 1.12) return 'Keep your whole face inside the circle.';
  return null;
}

/// Is [r] a good photo for [pose]? Returns null when it is, otherwise the hint to show.
String? poseHint(FaceReading r, SelfiePose pose) {
  if (r.faces == 0) return 'We could not see your face. Keep it inside the circle, in good light.';
  if (r.faces > 1) return 'Only one face in the picture, please.';
  if (r.fitHint != null) return r.fitHint;
  final yaw = r.yaw;
  if (yaw == null) return null; // the check could not measure it: accepted, a person reviews it
  switch (pose) {
    case SelfiePose.front:
      if (!r.eyesOpen) return 'Keep your eyes open and look at the camera.';
      return yaw.abs() <= 14 ? null : 'Look straight at the camera.';
    case SelfiePose.left:
    case SelfiePose.right:
      return yaw.abs() >= 18 ? null : 'Turn your head a little more.';
  }
}

enum SelfiePose { front, left, right }
