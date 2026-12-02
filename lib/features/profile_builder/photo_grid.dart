import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/app_settings.dart';
import '../../core/brand.dart';
import '../../core/errors.dart';
import '../../core/image_optimizer.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/profile.dart';
import '../../models/profile_catalog.dart';
import '../../providers.dart';

/// Converts a picked photo for upload (WebP, ≤1080 px, <100 KB). A provider so tests can stand in for the phone's encoder.
final photoPreparerProvider = Provider<Future<OptimizedImage> Function(Uint8List bytes)>(
  (ref) =>
      (bytes) => ImageOptimizer.optimize(bytes),
);

/// Six photo slots. Photos are optimised on this device (WebP, ≤1080 px,
/// <100 KB) before any upload. Long-press and drag to reorder; tap a photo to
/// replace or remove it (the old file is deleted from storage right away).
class PhotoGrid extends ConsumerStatefulWidget {
  const PhotoGrid({super.key});

  @override
  ConsumerState<PhotoGrid> createState() => _PhotoGridState();
}

class _PhotoGridState extends ConsumerState<PhotoGrid> {
  /// Slot index -> status line while it's being processed.
  final _busy = <int, String>{};
  String? _lastResult;

  /// While any photo is still being finished, ask again every few seconds so it flips to
  /// live by itself (no restart needed) and say so when it does.
  Timer? _poll;
  Set<String> _inReview = {};

  void _syncPolling(List<PhotoSlot> slots) {
    final pending = {
      for (final s in slots)
        if (s.pending) s.mediaId,
    };
    final approved = _inReview.where((id) => !pending.contains(id) && slots.any((s) => s.mediaId == id));
    if (approved.isNotEmpty) {
      ref.invalidate(myProfileProvider);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) showSnack(context, 'Photo approved', icon: PhosphorIconsFill.checkCircle);
      });
    }
    _inReview = pending;
    if (pending.isEmpty) {
      _poll?.cancel();
      _poll = null;
    } else {
      _poll ??= Timer.periodic(const Duration(seconds: 6), (_) {
        if (mounted) ref.invalidate(photoSlotsProvider);
      });
    }
  }

  @override
  void dispose() {
    _poll?.cancel();
    super.dispose();
  }

  Future<void> _refresh() async {
    ref.invalidate(myProfileProvider);
    await ref.read(photoSlotsProvider.future);
  }

  /// Photos being added right now (up to six at once), in the order they were picked. Shown in the free slots.
  final _uploading = <int, String>{};
  int _jobSeq = 0;

  /// Several photos in one go: the phone's multi-select (up to the free slots), three prepared and uploaded at a time, each
  /// with its own progress in its own slot. Problems are listed together at the end.
  Future<void> _addMany() async {
    final slots = ref.read(photoSlotsProvider).value ?? const <PhotoSlot>[];
    final free = maxPhotoSlots - slots.length;
    if (free <= 0 || _uploading.isNotEmpty) return;
    final media = ref.read(mediaProvider);
    final backend = ref.read(backendProvider);
    final prepare = ref.read(photoPreparerProvider);
    List<Uint8List> picked;
    try {
      picked = await media.pickOriginalPhotos(free);
    } catch (_) {
      if (mounted) showSnack(context, 'Your photos could not be opened. Try again.', icon: PhosphorIconsFill.warningCircle);
      return;
    }
    if (picked.isEmpty || !mounted) return;
    final problems = <String>[];
    var added = 0;
    final ids = [for (var i = 0; i < picked.length; i++) _jobSeq++];
    setState(() {
      for (final id in ids) {
        _uploading[id] = 'Waiting…';
      }
    });
    Future<void> job(int n) async {
      final id = ids[n];
      if (!mounted) return;
      setState(() => _uploading[id] = 'Optimising…');
      try {
        final o = await prepare(picked[n]);
        if (!mounted) return;
        setState(() => _uploading[id] = 'Uploading…');
        await backend.uploadPhoto(o.bytes, mime: o.mime);
        added++;
      } on ImageOptimizeException catch (e) {
        problems.add('Photo ${n + 1}: ${e.message}');
      } on AppException catch (e) {
        problems.add('Photo ${n + 1}: ${e.message}');
      } catch (_) {
        problems.add('Photo ${n + 1}: could not be added.');
      } finally {
        if (mounted) setState(() => _uploading.remove(id));
      }
      if (mounted) unawaited(_refresh()); // this photo shows up at once
    }

    var next = 0;
    Future<void> worker() async {
      while (next < picked.length) {
        final n = next++;
        await job(n);
      }
    }

    await Future.wait([for (var w = 0; w < 3 && w < picked.length; w++) worker()]);
    if (!mounted) return;
    await _refresh();
    if (!mounted) return;
    if (problems.isNotEmpty) {
      await showPhotoRefused(
        context,
        title: added == 0 ? 'Image not allowed' : '${problems.length} photo${problems.length == 1 ? '' : 's'} not added',
        reasons: problems,
      );
    }
  }

  Future<void> _add(int index, {PhotoSlot? replacing}) async {
    final media = ref.read(mediaProvider);
    final backend = ref.read(backendProvider);
    Uint8List? original;
    try {
      original = await media.pickOriginalPhoto();
    } on PlatformException catch (e) {
      if (mounted) {
        final denied = e.code.contains('denied');
        showSnack(
          context,
          denied ? 'Allow access to your photos to add pictures.' : 'Couldn’t open your photos. Try again.',
          icon: PhosphorIconsFill.warningCircle,
          actionLabel: denied ? 'Settings' : null,
          onAction: denied ? openAppSettings : null,
        );
      }
      return;
    }
    if (original == null || !mounted) return;
    setState(() => _busy[index] = 'Optimising…');
    try {
      final optimized = await ImageOptimizer.optimize(original);
      if (!mounted) return;
      setState(() => _busy[index] = 'Uploading…');
      await backend.uploadPhoto(optimized.bytes, mime: optimized.mime, replaces: replacing?.mediaId);
      _lastResult =
          '${(original.lengthInBytes / 1024).round()} KB → ${(optimized.bytes.lengthInBytes / 1024).round()} KB '
          '${optimized.mime == 'image/webp' ? 'WebP' : 'JPEG'}, ${optimized.width}×${optimized.height}';
      await _refresh();
      // A photo the server has not finished with yet simply shows "Finishing up…" and flips to live by itself.
    } on ImageOptimizeException catch (e) {
      if (mounted) showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
    } on AppException catch (e) {
      if (!mounted) {
        // nothing to show
      } else if (e.code == AppErrorCode.imageRejected) {
        await showPhotoRefused(context, title: 'Image not allowed', reasons: [e.message]);
      } else {
        showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
      }
    } finally {
      if (mounted) setState(() => _busy.remove(index));
    }
  }

  Future<void> _remove(int index, PhotoSlot slot) async {
    setState(() => _busy[index] = 'Removing…');
    try {
      await ref.read(backendProvider).removePhoto(slot.mediaId);
      await _refresh();
    } on AppException catch (e) {
      if (mounted) showSnack(context, e.message, icon: PhosphorIconsFill.warningCircle);
    } finally {
      if (mounted) setState(() => _busy.remove(index));
    }
  }

  Future<void> _move(List<PhotoSlot> slots, int from, int to) async {
    if (from == to) return;
    final order = [
      for (final s in slots)
        if (!s.pending) s.mediaId,
    ];
    if (from >= order.length || to >= order.length) return;
    final id = order.removeAt(from);
    order.insert(to, id);
    HapticFeedback.selectionClick();
    try {
      await ref.read(backendProvider).reorderPhotos(order);
      await _refresh();
    } on AppException catch (e) {
      if (mounted) showSnack(context, e.message);
    }
  }

  Future<void> _menu(int index, PhotoSlot slot, int count) async {
    final c = context.fc;
    // Four photos are mandatory once the profile is set up: Remove is not offered at four (Replace and Make main are).
    PublicProfile? me;
    try {
      me = await ref.read(myProfileProvider.future);
    } catch (_) {}
    if (!mounted) return;
    final canRemove = !((me?.isOnboarded ?? false) && !slot.pending && count <= photosMin);
    final action = await showModalBottomSheet<String>(
      context: context,
      useSafeArea: true,
      builder: (context) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (index != 0 && !slot.pending)
                _SheetAction(icon: VIcons.done, label: 'Make main photo', onTap: () => Navigator.pop(context, 'main')),
              _SheetAction(icon: VIcons.photo, label: 'Replace photo', onTap: () => Navigator.pop(context, 'replace')),
              if (canRemove)
                _SheetAction(
                  icon: VIcons.close,
                  label: 'Remove photo',
                  color: context.fc.isDark ? const Color(0xFFFF6B5A) : const Color(0xFFD7263D),
                  onTap: () => Navigator.pop(context, 'remove'),
                ),
              if (count <= photosMin)
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 6, 6, 8),
                  child: Text(
                    'Profiles need $photosMin photos to show in Discover.',
                    style: TextStyle(fontSize: 13, color: c.ink3),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
    if (!mounted || action == null) return;
    final slots = ref.read(photoSlotsProvider).value ?? const [];
    switch (action) {
      case 'main':
        await _move(slots, index, 0);
      case 'replace':
        await _add(index, replacing: slot);
      case 'remove':
        await _remove(index, slot);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    ref.listen<AsyncValue<List<PhotoSlot>>>(photoSlotsProvider, (_, next) {
      final v = next.value;
      if (v != null) _syncPolling(v);
    });
    final slots = ref.watch(photoSlotsProvider).value ?? const <PhotoSlot>[];
    final live = slots.where((s) => !s.pending).length;
    final inReview = slots.length - live;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, box) {
            const gap = 10.0;
            final w = (box.maxWidth - gap * 2) / 3;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: [
                for (var i = 0; i < maxPhotoSlots; i++)
                  SizedBox(width: w, height: w * 1.28, child: _slot(context, i, i < slots.length ? slots[i] : null, slots, live)),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(
              live >= photosMin ? PhosphorIconsFill.checkCircle : PhosphorIconsRegular.info,
              size: 16,
              color: live >= photosMin ? c.ok : c.muted,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                live >= photosMin
                    ? '$live of $maxPhotoSlots photos. Hold and drag to reorder.'
                    : 'Add ${photosMin - live} more (at least $photosMin). Hold and drag to reorder.',
                style: TextStyle(fontSize: 13.5, color: c.ink3),
              ),
            ),
          ],
        ),
        if (inReview > 0) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(PhosphorIconsFill.clock, size: 16, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Finishing up ${inReview == 1 ? 'a photo' : '$inReview photos'}. This updates by itself. '
                  'You can continue once at least $photosMin photos are ready.',
                  style: TextStyle(fontSize: 13.5, color: c.ink3),
                ),
              ),
            ],
          ),
        ],
        if (_lastResult != null) ...[
          const SizedBox(height: 4),
          Text('Last photo optimised on your phone: $_lastResult', style: TextStyle(fontSize: 12, color: c.muted)),
        ],
      ],
    );
  }

  Widget _slot(BuildContext context, int i, PhotoSlot? slot, List<PhotoSlot> slots, int live) {
    final c = context.fc;
    final uploadingHere = slot == null && i >= slots.length && i - slots.length < _uploading.length
        ? _uploading.values.elementAt(i - slots.length)
        : null;
    final busy = _busy[i] ?? uploadingHere;
    final radius = BorderRadius.circular(20);

    if (slot == null) {
      final next = i == slots.length;
      return Semantics(
        button: true,
        label: 'Add photo ${i + 1}',
        child: Pressable(
          onTap: busy == null && next && _uploading.isEmpty ? _addMany : null,
          child: DottedSlot(
            highlighted: next,
            radius: 20,
            child: busy != null
                ? _BusyLabel(busy)
                : Center(
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(color: next ? c.accent : c.hair, shape: BoxShape.circle),
                      child: Center(child: VIcon(VIcons.plus, size: 18, color: next ? c.paper : c.muted, stroke: 2.4)),
                    ),
                  ),
          ),
        ),
      );
    }

    final tile = ClipRRect(
      borderRadius: radius,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ProfilePhoto(url: slot.url, name: '', decodeWidth: 360),
          if (slot.pending || busy != null)
            Container(
              color: Colors.black.withValues(alpha: 0.55),
              child: busy != null ? _BusyLabel(busy) : const _BusyLabel('Finishing up…'),
            ),
          Positioned(
            left: 8,
            top: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.5), borderRadius: BorderRadius.circular(99)),
              child: Text(
                i == 0 ? 'Main' : '${i + 1}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );

    final tappable = Semantics(
      button: true,
      label: 'Photo ${i + 1}${slot.pending ? ', finishing up' : ''}. Options',
      child: Pressable(scale: 0.97, onTap: busy == null ? () => _menu(i, slot, live) : null, child: tile),
    );
    if (slot.pending) return tappable;

    return DragTarget<int>(
      onWillAcceptWithDetails: (d) => d.data != i,
      onAcceptWithDetails: (d) => _move(slots, d.data, i),
      builder: (context, candidate, _) => AnimatedScale(
        scale: candidate.isNotEmpty ? 0.94 : 1,
        duration: Motion.of(context, Motion.fast),
        child: LongPressDraggable<int>(
          data: i,
          hapticFeedbackOnStart: true,
          feedback: LayoutBuilder(
            builder: (_, _) => SizedBox(width: 100, height: 128, child: Opacity(opacity: 0.9, child: tile)),
          ),
          childWhenDragging: Opacity(opacity: 0.3, child: tile),
          child: tappable,
        ),
      ),
    );
  }
}

class _BusyLabel extends StatelessWidget {
  const _BusyLabel(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
        const SizedBox(height: 8),
        Text(
          text,
          style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
        ),
      ],
    ),
  );
}

/// Empty slot outline.
class DottedSlot extends StatelessWidget {
  const DottedSlot({super.key, required this.child, this.highlighted = false, this.radius = 20});
  final Widget child;
  final bool highlighted;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return CustomPaint(
      painter: _DashPainter(highlighted ? c.accent : c.hair, radius),
      child: Container(
        decoration: BoxDecoration(color: c.surface, borderRadius: BorderRadius.circular(radius)),
        child: child,
      ),
    );
  }
}

class _DashPainter extends CustomPainter {
  _DashPainter(this.color, this.radius);
  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()..addRRect(RRect.fromRectAndRadius(Offset.zero & size, Radius.circular(radius)));
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    for (final m in path.computeMetrics()) {
      for (double d = 0; d < m.length; d += 10) {
        canvas.drawPath(m.extractPath(d, d + 5), p);
      }
    }
  }

  @override
  bool shouldRepaint(_DashPainter old) => old.color != color;
}

class _SheetAction extends StatelessWidget {
  const _SheetAction({required this.icon, required this.label, required this.onTap, this.color});
  final String icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Pressable(
      scale: 0.98,
      onTap: onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
        decoration: BoxDecoration(
          color: c.paper,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.hair),
        ),
        child: Row(
          children: [
            VIcon(icon, size: 20, color: color ?? c.ink),
            const SizedBox(width: 14),
            Text(
              label,
              style: TextStyle(fontSize: 16, fontWeight: FontWeight.w500, color: color ?? c.ink),
            ),
          ],
        ),
      ),
    );
  }
}

/// The "Image not allowed" pop-up: the app's own look (rounded card, warning badge, one clear reason, one button).
Future<void> showPhotoRefused(BuildContext context, {required String title, required List<String> reasons}) {
  return showDialog<void>(
    context: context,
    builder: (context) {
      final c = context.fc;
      final t = Theme.of(context).textTheme;
      return Dialog(
        backgroundColor: c.surface,
        insetPadding: const EdgeInsets.symmetric(horizontal: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(28)),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: c.accentSoft, shape: BoxShape.circle),
                child: Icon(PhosphorIconsFill.warningCircle, size: 34, color: c.accent),
              ),
              const SizedBox(height: 16),
              Text(title, textAlign: TextAlign.center, style: t.titleLarge),
              const SizedBox(height: 10),
              Flexible(
                child: SingleChildScrollView(
                  child: Text(
                    reasons.join('\n\n'),
                    textAlign: TextAlign.center,
                    style: t.bodyMedium?.copyWith(color: c.ink2, height: 1.4),
                  ),
                ),
              ),
              const SizedBox(height: 22),
              PillButton(label: 'Choose another photo', onTap: () => Navigator.pop(context)),
            ],
          ),
        ),
      );
    },
  );
}
