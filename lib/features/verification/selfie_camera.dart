import 'dart:async';
import 'dart:typed_data';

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
  const FaceReading({required this.faces, this.yaw, this.eyesOpen = true});
  final int faces;

  /// Head turn in degrees: about 0 facing the camera, larger either way when turned (the sign depends on the camera).
  final double? yaw;
  final bool eyesOpen;
}

/// The front camera. A fake replaces it in tests.
abstract class SelfieCamera {
  /// Starts the camera. False when permission is refused or there is no front camera.
  Future<bool> init();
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

  @override
  Future<bool> init() async {
    try {
      final cams = await availableCameras();
      final front = cams.where((d) => d.lensDirection == CameraLensDirection.front).toList();
      if (front.isEmpty) return false;
      final c = CameraController(front.first, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      _c = c;
      return true;
    } catch (_) {
      return false;
    }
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
    _c?.dispose();
    _c = null;
  }
}

class MlKitFaceReader implements FaceReader {
  final _detector = FaceDetector(
    options: FaceDetectorOptions(enableClassification: true, performanceMode: FaceDetectorMode.accurate),
  );

  @override
  Future<FaceReading> read(SelfieShot shot) async {
    try {
      final faces = await _detector.processImage(InputImage.fromFilePath(shot.path));
      if (faces.isEmpty) return const FaceReading(faces: 0);
      final f = faces.first;
      final open = ((f.leftEyeOpenProbability ?? 1) > 0.3) && ((f.rightEyeOpenProbability ?? 1) > 0.3);
      return FaceReading(faces: faces.length, yaw: f.headEulerAngleY, eyesOpen: open);
    } catch (_) {
      // The check itself failed (not the person): let a person look at the photos instead of blocking them.
      return const FaceReading(faces: 1, yaw: null);
    }
  }

  @override
  void dispose() => _detector.close();
}

/// Is [r] a good photo for [pose]? Returns null when it is, otherwise the hint to show.
String? poseHint(FaceReading r, SelfiePose pose) {
  if (r.faces == 0) return 'We could not see your face. Keep it inside the circle, in good light.';
  if (r.faces > 1) return 'Only one face in the picture, please.';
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
