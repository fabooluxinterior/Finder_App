import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;

/// Flips a photo left to right. The front camera's live preview is a mirror, but the saved photo is not, so the picture
/// seemed to turn around after the shutter. Flipping it makes the result look exactly like the preview did.
/// Orientation (EXIF) is applied first so the pixels are the right way up, then the result is a plain JPEG.
Uint8List mirrorPhoto(Uint8List bytes) {
  final decoded = img.decodeImage(bytes);
  if (decoded == null) return bytes;
  final upright = img.bakeOrientation(decoded);
  final flipped = img.flipHorizontal(upright);
  return Uint8List.fromList(img.encodeJpg(flipped, quality: 92));
}

/// [mirrorPhoto] off the main thread (a camera photo is large).
Future<Uint8List> mirrorPhotoAsync(Uint8List bytes) => compute(mirrorPhoto, bytes);
