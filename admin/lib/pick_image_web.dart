import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

import 'models_vouby.dart';

/// Opens the browser's file chooser for a JPG, PNG or WebP image. Returns null when nothing was chosen.
Future<VoubyImageFile?> pickVoubyImage() {
  final done = Completer<VoubyImageFile?>();
  final input = web.HTMLInputElement()
    ..type = 'file'
    ..accept = 'image/jpeg,image/png,image/webp';
  input.onChange.listen((_) async {
    final files = input.files;
    final f = (files == null || files.length == 0) ? null : files.item(0);
    if (f == null) {
      if (!done.isCompleted) done.complete(null);
      return;
    }
    try {
      final buf = await f.arrayBuffer().toDart;
      done.complete(VoubyImageFile(name: f.name, mime: f.type, bytes: buf.toDart.asUint8List()));
    } catch (_) {
      if (!done.isCompleted) done.complete(null);
    }
  });
  input.addEventListener(
    'cancel',
    ((web.Event _) {
      if (!done.isCompleted) done.complete(null);
    }).toJS,
  );
  input.click();
  return done.future;
}
