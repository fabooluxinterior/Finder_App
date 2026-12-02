import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

/// What the phone's own check says about a photo that arrived in a chat.
enum SensitiveVerdict {
  /// Looks fine: shown normally.
  clear,

  /// Likely nudity: shown blurred with a warning.
  flagged,

  /// The check could not run (model not downloaded yet, photo unreadable): shown blurred until the person taps.
  unknown,
}

/// Checks a received chat photo ON THIS PHONE. The photo never leaves the device (chats stay end-to-end encrypted).
abstract class SensitiveScanner {
  Future<SensitiveVerdict> scan(Uint8List photo);

  /// True only while the detector is being downloaded for the first time (shown as a small note under a loading photo).
  ValueListenable<bool> get preparing => _never;
}

final ValueNotifier<bool> _never = ValueNotifier<bool>(false);

final sensitiveScannerProvider = Provider<SensitiveScanner>((ref) => ModelScanner());

/// Where the detector model comes from. It is downloaded once (about 24 MB) the first time a photo arrives, checked against
/// this fingerprint (a different file is refused and deleted), and kept in the app's private storage.
class ModelSource {
  const ModelSource({required this.url, required this.sha256, required this.fileName});
  final String url;
  final String sha256;
  final String fileName;

  /// Yahoo open_nsfw (BSD-2) converted to TensorFlow Lite; published as a release asset of the app's repository.
  static const openNsfw = ModelSource(
    url: 'https://github.com/fabooluxinterior/Finder_App/releases/download/models-v1/nsfw.tflite',
    sha256: 'a476ef325f4f776602d944fd28133e945f77a74e37dafba37936110b35b7810d',
    fileName: 'nsfw_open_v1.tflite',
  );
}

/// The model's score above which a photo is treated as nudity (open_nsfw's own "likely NSFW" line).
const double kNudityThreshold = 0.7;

/// Downloads the model once, then runs it in a background isolate. Any failure means [SensitiveVerdict.unknown], never a crash.
class ModelScanner implements SensitiveScanner {
  final ValueNotifier<bool> _preparing = ValueNotifier<bool>(false);

  @override
  ValueListenable<bool> get preparing => _preparing;

  ModelScanner({this.source = ModelSource.openNsfw, http.Client? client}) : _client = client ?? http.Client();
  final ModelSource source;
  final http.Client _client;
  Future<String?>? _model;

  Future<String?> _ensureModel() async {
    final path = await (_model ??= _fetch());
    if (path == null) _model = null; // a failed download is tried again the next time a photo arrives
    return path;
  }

  Future<String?> _fetch() async {
    try {
      final dir = await getApplicationSupportDirectory();
      final file = File('${dir.path}/${source.fileName}');
      if (await file.exists() && await _matches(file)) return file.path;
      _preparing.value = true;
      final res = await _client.get(Uri.parse(source.url)).timeout(const Duration(minutes: 3));
      if (res.statusCode != 200 || sha256.convert(res.bodyBytes).toString() != source.sha256) return null;
      final tmp = File('${file.path}.part');
      await tmp.writeAsBytes(res.bodyBytes, flush: true);
      await tmp.rename(file.path);
      return file.path;
    } catch (_) {
      return null;
    } finally {
      _preparing.value = false;
    }
  }

  Future<bool> _matches(File f) async => (await sha256.bind(f.openRead()).first).toString() == source.sha256;

  @override
  Future<SensitiveVerdict> scan(Uint8List photo) async {
    final path = await _ensureModel();
    if (path == null) return SensitiveVerdict.unknown;
    try {
      final score = await compute(_score, _Job(path, photo));
      if (score == null) return SensitiveVerdict.unknown;
      return score >= kNudityThreshold ? SensitiveVerdict.flagged : SensitiveVerdict.clear;
    } catch (_) {
      return SensitiveVerdict.unknown;
    }
  }
}

class _Job {
  const _Job(this.modelPath, this.photo);
  final String modelPath;
  final Uint8List photo;
}

// Runs in a background isolate. open_nsfw input: 224x224 BGR floats minus the VGG mean; output [safe, nsfw].
double? _score(_Job job) {
  final image = img.decodeImage(job.photo);
  if (image == null) return null;
  final small = img.copyResize(image, width: 224, height: 224, interpolation: img.Interpolation.linear);
  final input = Float32List(224 * 224 * 3);
  var i = 0;
  for (var y = 0; y < 224; y++) {
    for (var x = 0; x < 224; x++) {
      final p = small.getPixel(x, y);
      input[i++] = p.b - 103.939;
      input[i++] = p.g - 116.779;
      input[i++] = p.r - 123.68;
    }
  }
  final interpreter = Interpreter.fromFile(File(job.modelPath));
  try {
    final out = [List<double>.filled(2, 0)];
    interpreter.run(input.buffer.asUint8List(), out);
    return out.first[1];
  } finally {
    interpreter.close();
  }
}
