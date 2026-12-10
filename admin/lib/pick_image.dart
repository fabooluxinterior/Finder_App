// Lets the admin choose an image from their computer (browser only). Outside the web (tests) nothing is picked.
export 'pick_image_stub.dart' if (dart.library.js_interop) 'pick_image_web.dart';
