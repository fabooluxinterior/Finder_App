import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';

/// One picture in the phone's gallery.
class GalleryItem {
  const GalleryItem(this.id, [this.handle, this.takenAt]);
  final String id;
  final Object? handle;

  /// When the picture was taken (null when unknown): used to group the gallery by day.
  final DateTime? takenAt;
}

/// A folder in the phone's gallery (Camera, Screenshots, WhatsApp Images…). The first one is "Recent": everything.
class GalleryAlbum {
  const GalleryAlbum(this.id, this.name, this.count, [this.handle]);
  final String id;
  final String name;
  final int count;
  final Object? handle;
}

/// What the attach screen needs from the phone: a live camera and the gallery. A fake replaces it in tests, and
/// when permission is refused [init] reports false so the chat falls back to the system picker.
abstract class AttachSource {
  /// Starts the camera and asks for gallery access. False when neither is usable.
  Future<bool> init();

  /// Turns the camera off at once (the phone's green dot goes out) while the screen stays open, e.g. when the app is
  /// sent to the background, and turns it back on.
  Future<void> pauseCamera();
  Future<bool> resumeCamera();
  bool get hasCamera;
  bool get hasGallery;
  bool get flashOn;
  bool get canFlip;

  Widget cameraPreview(BuildContext context);
  Future<Uint8List?> capture();
  Future<void> toggleFlash();
  Future<void> flip();

  /// Asks for gallery access again (or opens the phone's settings when it was refused for good). True when usable.
  Future<bool> requestGallery();

  /// Starts the camera again: the phone asks for permission if it still can; when it was refused for good the phone's
  /// settings page opens instead. True when the camera is on.
  Future<bool> requestCamera();

  /// The gallery folders, "Recent" first.
  Future<List<GalleryAlbum>> albums();

  /// One page of pictures, newest first, from [album] (or all pictures when null).
  Future<List<GalleryItem>> recent(int page, int size, {GalleryAlbum? album});
  Future<Uint8List?> thumbnail(GalleryItem item, int px);
  Future<Uint8List?> original(GalleryItem item);

  void dispose();
}

final attachSourceProvider = Provider.autoDispose<AttachSource>((ref) {
  final s = DeviceAttachSource();
  ref.onDispose(s.dispose);
  return s;
});

/// The real camera (`camera`) and gallery (`photo_manager`).
class DeviceAttachSource implements AttachSource {
  CameraController? _cam;

  /// Moves on with every start and every pause: a start that finishes late sees a newer number and closes the camera
  /// it opened, so it never stays on after the screen is gone.
  int _epoch = 0;
  bool _disposed = false;
  List<CameraDescription> _cams = const [];
  int _camIndex = 0;
  bool _gallery = false;
  bool _flash = false;
  AssetPathEntity? _all;

  /// True when the last camera start failed because the phone refused camera access (not for any other reason).
  bool _cameraRefused = false;

  /// Newest picture first (the phone's default order starts from the oldest).
  static final _newestFirst = FilterOptionGroup(orders: [const OrderOption()]);

  @override
  bool get hasCamera => _cam?.value.isInitialized ?? false;
  @override
  bool get hasGallery => _gallery;
  @override
  bool get flashOn => _flash;
  @override
  bool get canFlip => _cams.length > 1;

  @override
  Future<bool> init() async {
    // One permission prompt at a time: Android drops a prompt that opens while another is still showing.
    final cam = await _initCamera();
    final gal = await _initGallery();
    return cam || gal;
  }

  Future<bool> _initCamera() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) return false;
      _camIndex = _cams.indexWhere((c) => c.lensDirection == CameraLensDirection.back);
      if (_camIndex < 0) _camIndex = 0;
      return await _open(_cams[_camIndex]);
    } catch (_) {
      return false; // permission refused or no camera
    }
  }

  Future<bool> _open(CameraDescription d) async {
    if (_disposed) return false;
    final mine = ++_epoch;
    final old = _cam;
    final c = CameraController(d, ResolutionPreset.high, enableAudio: false);
    _cameraRefused = false;
    try {
      await c.initialize();
      await c.setFlashMode(_flash ? FlashMode.auto : FlashMode.off);
      if (_disposed || mine != _epoch) {
        await c.dispose();
        return false;
      }
      _cam = c;
      await old?.dispose();
      return true;
    } catch (e) {
      _cameraRefused = e is CameraException && e.code.startsWith('CameraAccess');
      try {
        await c.dispose();
      } catch (_) {}
      return false;
    }
  }

  @override
  Future<void> pauseCamera() async {
    _epoch++;
    final c = _cam;
    _cam = null;
    if (c == null) return;
    try {
      await c.dispose();
    } catch (_) {}
  }

  @override
  Future<bool> resumeCamera() async {
    if (_disposed || _cam != null || _cams.isEmpty) return hasCamera;
    return _open(_cams[_camIndex.clamp(0, _cams.length - 1)]);
  }

  Future<bool> _initGallery() async {
    try {
      final p = await PhotoManager.requestPermissionExtend();
      if (!p.hasAccess) return false;
      final paths = await PhotoManager.getAssetPathList(onlyAll: true, type: RequestType.image, filterOption: _newestFirst);
      if (paths.isEmpty) return false;
      _all = paths.first;
      _gallery = true;
      return true;
    } catch (_) {
      return false;
    }
  }

  @override
  Widget cameraPreview(BuildContext context) {
    final c = _cam;
    if (c == null || !c.value.isInitialized) return const SizedBox.shrink();
    final size = c.value.previewSize;
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(
          // The sensor reports landscape sizes: swap for a portrait phone.
          width: size == null ? 1 : size.height,
          height: size == null ? 1 : size.width,
          child: CameraPreview(c),
        ),
      ),
    );
  }

  @override
  Future<Uint8List?> capture() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized || c.value.isTakingPicture) return null;
    final f = await c.takePicture();
    return f.readAsBytes();
  }

  @override
  Future<void> toggleFlash() async {
    final c = _cam;
    if (c == null) return;
    _flash = !_flash;
    try {
      await c.setFlashMode(_flash ? FlashMode.always : FlashMode.off);
    } catch (_) {
      _flash = false;
    }
  }

  @override
  Future<void> flip() async {
    final c = _cam;
    if (c == null || _cams.length < 2) return;
    final wantFront = _cams[_camIndex].lensDirection == CameraLensDirection.back;
    var next = _cams.indexWhere((d) => d.lensDirection == (wantFront ? CameraLensDirection.front : CameraLensDirection.back));
    if (next < 0) next = (_camIndex + 1) % _cams.length;
    if (next == _camIndex) return;
    try {
      // Switch on the same controller: no preview is torn down while it is still on screen.
      await c.setDescription(_cams[next]);
      _camIndex = next;
      await c.setFlashMode(_flash ? FlashMode.always : FlashMode.off).catchError((_) {});
    } catch (_) {
      // Keep the camera that works.
    }
  }

  @override
  Future<bool> requestCamera() async {
    if (_disposed) return false;
    if (hasCamera) return true;
    try {
      if (_cams.isEmpty) _cams = await availableCameras();
    } catch (_) {}
    if (_cams.isEmpty) return false; // no camera on this phone
    final idx = _camIndex.clamp(0, _cams.length - 1);
    if (await _open(_cams[idx])) return true;
    // The phone no longer asks after "Don't allow": settings is the way back. Any other failure just stays "off".
    if (_cameraRefused) await PhotoManager.openSetting();
    return false;
  }

  @override
  Future<bool> requestGallery() async {
    if (_gallery) return true;
    final ok = await _initGallery();
    if (!ok) await PhotoManager.openSetting();
    return ok;
  }

  @override
  Future<List<GalleryAlbum>> albums() async {
    try {
      final paths = await PhotoManager.getAssetPathList(type: RequestType.image, filterOption: _newestFirst);
      final out = <GalleryAlbum>[];
      for (final p in paths) {
        final n = await p.assetCountAsync;
        if (n == 0) continue;
        out.add(GalleryAlbum(p.id, p.isAll ? 'Recent' : p.name, n, p));
      }
      out.sort(
        (a, b) => a.name == 'Recent' ? -1 : (b.name == 'Recent' ? 1 : a.name.toLowerCase().compareTo(b.name.toLowerCase())),
      );
      return out;
    } catch (_) {
      return const [];
    }
  }

  @override
  Future<List<GalleryItem>> recent(int page, int size, {GalleryAlbum? album}) async {
    final p = (album?.handle as AssetPathEntity?) ?? _all;
    if (p == null) return const [];
    final assets = await p.getAssetListPaged(page: page, size: size);
    return [for (final a in assets) GalleryItem(a.id, a, a.createDateTime)];
  }

  @override
  Future<Uint8List?> thumbnail(GalleryItem item, int px) async =>
      (item.handle as AssetEntity?)?.thumbnailDataWithSize(ThumbnailSize.square(px));

  @override
  Future<Uint8List?> original(GalleryItem item) async => (item.handle as AssetEntity?)?.originBytes;

  @override
  void dispose() {
    _disposed = true;
    unawaited(pauseCamera());
  }
}
