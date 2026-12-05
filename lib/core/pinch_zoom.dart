import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Two-finger zoom in place: the photo grows from where it sits (over the rest of the screen, with a soft dim) and, when the
/// fingers lift, glides back to exactly the same spot. One finger never does anything here (taps and scrolling are untouched),
/// and nothing opens.
class PinchZoom extends StatefulWidget {
  const PinchZoom({super.key, required this.child, this.zoomChild, this.maxScale = 4, this.radius = 0});

  /// What is shown in the layout.
  final Widget child;

  /// What is shown while zoomed (defaults to [child]); pass a plain copy when [child] contains a Hero or global key.
  final Widget? zoomChild;
  final double maxScale;

  /// Corner radius of the surrounding clip, so the zoomed copy has exactly the same corners as the original.
  final double radius;

  @override
  State<PinchZoom> createState() => _PinchZoomState();
}

class _PinchZoomState extends State<PinchZoom> with SingleTickerProviderStateMixin {
  final _pointers = <int, Offset>{};
  late final AnimationController _back = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))
    ..addListener(_tickBack);
  final _view = ValueNotifier<_Zoom>(const _Zoom(1, Offset.zero));
  OverlayEntry? _entry;
  ScrollHoldController? _hold;
  bool _hideOriginal = false;
  Rect _rect = Rect.zero;
  double _startDist = 1;
  Offset _startFocal = Offset.zero;
  _Zoom _from = const _Zoom(1, Offset.zero);

  @override
  void dispose() {
    _hold?.cancel();
    _back.dispose();
    _entry?.remove();
    _entry = null;
    _view.dispose();
    super.dispose();
  }

  double get _dist {
    final p = _pointers.values.toList();
    return (p[0] - p[1]).distance;
  }

  Offset get _focal {
    final p = _pointers.values.toList();
    return (p[0] + p[1]) / 2;
  }

  void _down(PointerDownEvent e) {
    _pointers[e.pointer] = e.position;
    if (_pointers.length == 2) _begin();
  }

  void _begin() {
    // A new pinch while the photo is still gliding back is ignored, so it never jumps.
    if (_back.isAnimating) return;
    if (!_measure()) return;
    _startDist = _dist.clamp(1, double.infinity);
    _startFocal = _focal;
    _view.value = const _Zoom(1, Offset.zero);
    if (_entry == null) {
      // Freeze the page behind the photo while it is zoomed, so it cannot slide (and bounce back) under the fingers.
      _hold = Scrollable.maybeOf(context)?.position.hold(() => _hold = null);
      _entry = OverlayEntry(builder: _overlay);
      Overlay.of(context, rootOverlay: true).insert(_entry!);
      setState(() => _hideOriginal = true);
      HapticFeedback.selectionClick();
    }
  }

  /// Where the photo sits on screen right now (measured again every time, so a page that moved never leaves it behind).
  bool _measure() {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    _rect = box.localToGlobal(Offset.zero) & box.size;
    return true;
  }

  void _move(PointerMoveEvent e) {
    if (!_pointers.containsKey(e.pointer)) return;
    _pointers[e.pointer] = e.position;
    if (_pointers.length != 2 || _entry == null || _back.isAnimating) return;
    final scale = (_dist / _startDist).clamp(1.0, widget.maxScale);
    // Zoom around the fingers: the point under the starting focal stays under the current focal.
    final centre = _rect.center;
    final shift = (_focal - _startFocal) - (_startFocal - centre) * (scale - 1);
    _view.value = _Zoom(scale, shift);
  }

  void _up(PointerEvent e) {
    final had = _pointers.length;
    _pointers.remove(e.pointer);
    if (had == 2 && _entry != null && !_back.isAnimating) {
      _from = _view.value;
      _back.forward(from: 0);
    }
  }

  void _tickBack() {
    final start = _rect;
    final live = _measure() ? _rect : start;
    _rect = start;
    final t = Curves.easeOutQuart.transform(_back.value);
    // The photo glides back to where it sits on the page right now (not where it sat when the pinch began), so it lands exactly.
    _view.value = _Zoom(_from.scale + (1 - _from.scale) * t, _from.shift * (1 - t), Rect.lerp(start, live, t));
    if (_back.isCompleted) {
      // Show the original again in the same frame the copy goes away: both sit on the same spot, so nothing blinks.
      _hold?.cancel();
      _hold = null;
      if (mounted) setState(() => _hideOriginal = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _entry?.remove();
        _entry = null;
      });
    }
  }

  Widget _overlay(BuildContext context) => ValueListenableBuilder<_Zoom>(
    valueListenable: _view,
    builder: (_, z, _) {
      final dim = ((z.scale - 1) / 1.5).clamp(0.0, 1.0) * 0.55;
      return IgnorePointer(
        child: Stack(
          children: [
            Positioned.fill(
              child: ColoredBox(color: Colors.black.withValues(alpha: dim)),
            ),
            Positioned.fromRect(
              rect: z.rect ?? _rect,
              child: Transform.translate(
                offset: z.shift,
                child: Transform.scale(
                  scale: z.scale,
                  child: ClipRRect(borderRadius: BorderRadius.circular(widget.radius), child: widget.zoomChild ?? widget.child),
                ),
              ),
            ),
          ],
        ),
      );
    },
  );

  @override
  Widget build(BuildContext context) => Listener(
    // Opaque: a photo itself is not hit-testable, so without this the touches never reach us.
    behavior: HitTestBehavior.opaque,
    onPointerDown: _down,
    onPointerMove: _move,
    onPointerUp: _up,
    onPointerCancel: _up,
    // A scale recogniser makes the two-finger gesture win over the page scroll (so the page stays still while zooming);
    // with one finger it does nothing and the page scrolls as usual.
    child: GestureDetector(
      behavior: HitTestBehavior.opaque,
      onScaleUpdate: (_) {},
      child: Opacity(opacity: _hideOriginal ? 0 : 1, child: widget.child),
    ),
  );
}

class _Zoom {
  const _Zoom(this.scale, this.shift, [this.rect]);
  final double scale;
  final Offset shift;

  /// Where the photo is drawn; null = where it was when the pinch began.
  final Rect? rect;
}
