import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/brand.dart';
import '../../core/errors.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/music_taste.dart';
import '../../providers.dart';

/// Circle for an artist: a free-licensed Wikimedia portrait, or coloured initials (also if the picture fails to load).
class TasteAvatar extends StatelessWidget {
  const TasteAvatar({super.key, required this.name, this.photo, this.size = 56, this.ring = false});
  final String name;
  final String? photo;
  final double size;
  final bool ring;

  static const _palette = [
    Color(0xFFE8541E),
    Color(0xFF7C5CFF),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
  ];

  static String initials(String name) {
    final w = name.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), ' ').split(' ').where((e) => e.isNotEmpty).toList();
    if (w.isEmpty) return '?';
    return (w.length == 1 ? w.first[0] : '${w.first[0]}${w.last[0]}').toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final color = _palette[name.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0xFFFF) % _palette.length];
    final fallback = Container(
      color: color,
      alignment: Alignment.center,
      child: Text(
        initials(name),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.34),
      ),
    );
    final inner = ClipOval(
      child: SizedBox.square(
        dimension: ring ? size - 6 : size,
        child: photo == null
            ? fallback
            : Image.network(
                photo!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
                loadingBuilder: (_, child, p) => p == null ? child : fallback,
              ),
      ),
    );
    if (!ring) return Semantics(label: name, image: true, child: inner);
    return Semantics(
      label: name,
      image: true,
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.accent, width: 2),
        ),
        child: inner,
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.url, this.size = 48});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(10)),
      child: Icon(PhosphorIconsFill.musicNotes, size: size * 0.42, color: c.muted),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(url!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    );
  }
}

Future<void> _open(BuildContext context, String? url) async {
  final u = Uri.tryParse(url ?? '');
  if (u == null || u.scheme != 'https') return;
  if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) showSnack(context, 'Couldn’t open the link.');
}

// =====================================================================================================================
// Profile preview: "Music taste" (artists in small rings, songs as rows that open Apple Music, credits behind the "i").
// =====================================================================================================================

/// Shows someone's Music Taste on their profile. Renders nothing when they haven't picked any.
class MusicTasteSection extends ConsumerWidget {
  const MusicTasteSection({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taste = ref.watch(musicTasteProvider(userId)).value;
    if (taste == null || taste.isEmpty) return const SizedBox.shrink();
    return MusicTasteCard(taste: taste);
  }
}

class MusicTasteCard extends StatelessWidget {
  const MusicTasteCard({super.key, required this.taste});
  final MusicTaste taste;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const VinylIcon(),
              const SizedBox(width: 8),
              Text(
                'Music taste',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.ink),
              ),
            ],
          ),
          if (taste.songs.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('FAV SONGS', style: _label(c)),
            const SizedBox(height: 6),
            for (final s in taste.songs)
              _GlassTap(
                radius: 14,
                onTap: s.url == null ? null : () => _open(context, s.url),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7, horizontal: 6),
                  child: Row(
                    children: [
                      _Cover(url: s.art),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink),
                            ),
                            if (s.artist.isNotEmpty)
                              Text(
                                s.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: c.muted),
                              ),
                          ],
                        ),
                      ),
                      if (s.url != null) Text('↗', style: TextStyle(fontSize: 16, color: c.muted)),
                    ],
                  ),
                ),
              ),
          ],
          Row(
            children: [
              IconButton(
                tooltip: 'Credits and sources',
                visualDensity: VisualDensity.compact,
                icon: Icon(PhosphorIconsRegular.info, size: 20, color: c.muted),
                onPressed: () => _credits(context, taste),
              ),
              const Spacer(),
              Text('Zero audio stored', style: TextStyle(fontSize: 11, color: c.muted)),
            ],
          ),
        ],
      ),
    );
  }

  static TextStyle _label(FinderColors c) =>
      TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1, color: c.muted);

  static void _credits(BuildContext context, MusicTaste taste) {
    final c = context.fc;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        shrinkWrap: true,
        children: [
          Text(
            'Credits & sources',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.ink),
          ),
          const SizedBox(height: 12),
          for (final s in taste.songs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.name}${s.artist.isEmpty ? '' : ' · ${s.artist}'}',
                      style: TextStyle(fontSize: 13, color: c.ink),
                    ),
                  ),
                  if (s.url != null) TextButton(onPressed: () => _open(context, s.url), child: const Text('Apple Music ↗')),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'No audio is stored by Vouby. Song covers and links come from Apple’s iTunes Search API.',
            style: TextStyle(fontSize: 12, height: 1.4, color: c.muted),
          ),
        ],
      ),
    );
  }
}

// =====================================================================================================================
// Editing: a compact panel (profile creation + profile editor) that opens the picker.
// =====================================================================================================================

class MusicTastePanel extends ConsumerWidget {
  const MusicTastePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final me = ref.watch(myProfileProvider).value;
    final taste = me == null ? null : ref.watch(musicTasteProvider(me.id)).value;
    final has = taste != null && taste.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const VinylIcon(),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Music taste',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
              Text(has ? '${taste.songs.length}/6 songs' : 'Optional', style: TextStyle(fontSize: 12.5, color: c.muted)),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            has
                ? 'This is what people see on your profile.'
                : 'Add up to 6 favourite songs. They show on your profile, and help people start a conversation.',
            style: TextStyle(fontSize: 14, height: 1.4, color: c.muted),
          ),
          const SizedBox(height: 14),
          PillButton(
            label: has ? 'Edit music taste' : 'Add music taste',
            icon: PhosphorIconsFill.musicNotes,
            height: 48,
            dark: !has,
            onTap: me == null ? null : () => showMusicTastePicker(context, me.id),
          ),
          if (has) ...[const SizedBox(height: 14), MusicTasteCard(taste: taste)],
        ],
      ),
    );
  }
}

Future<void> showMusicTastePicker(BuildContext context, String myId) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => MusicTastePickerSheet(myId: myId),
);

class MusicTastePickerSheet extends ConsumerStatefulWidget {
  const MusicTastePickerSheet({super.key, required this.myId});
  final String myId;

  @override
  ConsumerState<MusicTastePickerSheet> createState() => _MusicTastePickerSheetState();
}

class _MusicTastePickerSheetState extends ConsumerState<MusicTastePickerSheet> {
  static const _max = MusicTaste.maxPerList;
  static const _quick = ['Kesariya', 'Naatu Naatu', 'Why This Kolaveri Di', 'Jimikki Kammal', 'Chaleya'];

  final _q = TextEditingController();
  Timer? _debounce;
  bool _loading = false;
  bool _saving = false;
  String? _error;
  int _req = 0;
  var _results = <TasteSong>[];
  final _songs = <TasteSong>[];

  @override
  void initState() {
    super.initState();
    final t = ref.read(musicTasteProvider(widget.myId)).value;
    if (t != null) _songs.addAll(t.songs);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(v));
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    final id = ++_req;
    if (q.length < 2) {
      setState(() {
        _results = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await ref.read(musicTasteClientProvider).searchSongs(q);
      if (!mounted || id != _req) return;
      setState(() {
        _results = r;
        _loading = false;
      });
    } catch (_) {
      if (!mounted || id != _req) return;
      setState(() {
        _loading = false;
        _error = 'Couldn’t reach the music search. Check your connection and try again.';
      });
    }
  }

  void _toggleSong(TasteSong s) {
    final i = _songs.indexWhere((x) => x.id == s.id);
    if (i >= 0) {
      setState(() => _songs.removeAt(i));
    } else if (_songs.length >= _max) {
      showSnack(context, 'You can add up to $_max songs. Remove one to add another.');
    } else {
      setState(() => _songs.add(s));
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(backendProvider).saveMusicTaste(MusicTaste(songs: List.of(_songs)));
      ref.invalidate(musicTasteProvider(widget.myId));
      ref.invalidate(myProfileProvider);
      if (mounted) Navigator.of(context).pop();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Couldn’t save. Check your connection and try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final q = _q.text.trim();
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.88,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      'Favourite songs',
                      style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c.ink),
                    ),
                  ),
                  Text(
                    '${_songs.length}/$_max',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: c.muted),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text('Search and tap to add. Up to $_max songs.', style: TextStyle(fontSize: 14, color: c.muted)),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: TextField(
                controller: _q,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: _search,
                decoration: InputDecoration(
                  hintText: 'Search songs',
                  suffixIcon: q.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(PhosphorIconsRegular.x, size: 18),
                          onPressed: () {
                            _q.clear();
                            _onChanged('');
                          },
                        ),
                ),
              ),
            ),
            if (_songs.isNotEmpty)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(onPressed: () => setState(_songs.clear), child: const Text('Clear picks')),
              ),
            Expanded(child: _body(c, q)),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: PillButton(label: 'Save', busy: _saving, onTap: _saving ? null : _save),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _body(FinderColors c, String q) {
    if (_loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted),
            ),
            TextButton(onPressed: () => _search(_q.text), child: const Text('Try again')),
          ],
        ),
      );
    }
    if (q.length < 2 || _results.isEmpty) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        children: [
          if (q.length >= 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('No results for “$q”. Try another spelling.', style: TextStyle(color: c.muted)),
            ),
          if (_songs.isNotEmpty) ...[
            Text('YOUR PICKS', style: MusicTasteCard._label(c)),
            const SizedBox(height: 8),
            for (final s in _songs)
              _Row(
                lead: _Cover(url: s.art, size: 44),
                title: s.name,
                subtitle: s.artist,
                on: true,
                onTap: () => _toggleSong(s),
              ),
            const SizedBox(height: 12),
          ],
          Text('QUICK PICKS', style: MusicTasteCard._label(c)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _quick)
                ActionChip(
                  label: Text(s),
                  onPressed: () {
                    _q.text = s;
                    _onChanged(s);
                  },
                ),
            ],
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      itemCount: _results.length,
      itemBuilder: (_, i) {
        final s = _results[i];
        final on = _songs.any((x) => x.id == s.id);
        return _Row(
          lead: _Cover(url: s.art, size: 44),
          title: s.name,
          subtitle: s.artist,
          on: on,
          onTap: () => _toggleSong(s),
        );
      },
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.lead, required this.title, required this.subtitle, required this.on, required this.onTap});
  final Widget lead;
  final String title;
  final String subtitle;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: _GlassTap(
        radius: 18,
        onTap: onTap,
        fill: on ? (c.isDark ? const Color(0x1FFFFFFF) : const Color(0x0F000000)) : c.surface,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: on ? c.ink.withValues(alpha: 0.35) : c.hair),
          ),
          child: Row(
            children: [
              lead,
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink),
                    ),
                    if (subtitle.isNotEmpty)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: c.muted),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(99),
                  border: Border.all(color: on ? c.ink.withValues(alpha: 0.35) : c.hair),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // The same verified tick the rest of the app uses.
                    if (on) ...[const VerifiedTick(size: 16), const SizedBox(width: 6)],
                    Text(
                      on ? 'Added' : '+ Add',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.ink),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Neutral "glass" press feedback: the row dips slightly and a frosted, translucent sheet (blurred backdrop, white in dark
/// mode, black in light mode, never the brand orange) fades in while a finger is down.
class _GlassTap extends StatefulWidget {
  const _GlassTap({required this.child, required this.onTap, this.radius = 14, this.fill});
  final Widget child;
  final VoidCallback? onTap;
  final double radius;
  final Color? fill;

  @override
  State<_GlassTap> createState() => _GlassTapState();
}

class _GlassTapState extends State<_GlassTap> {
  bool _down = false;
  Timer? _release;

  void _set(bool v) {
    _release?.cancel();
    if (v) {
      if (!_down) setState(() => _down = true);
      return;
    }
    // A quick tap still shows the whole glass fade (never a flicker): hold the press ~110 ms before letting it melt away.
    _release = Timer(const Duration(milliseconds: 110), () {
      if (mounted && _down) setState(() => _down = false);
    });
  }

  @override
  void dispose() {
    _release?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final enabled = widget.onTap != null;
    final r = BorderRadius.circular(widget.radius);
    final tint = c.isDark ? const Color(0x24FFFFFF) : const Color(0x14000000);
    final edge = c.isDark ? const Color(0x40FFFFFF) : const Color(0x26000000);
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: enabled ? (_) => _set(true) : null,
      onTapUp: enabled ? (_) => _set(false) : null,
      onTapCancel: enabled ? () => _set(false) : null,
      onTap: enabled
          ? () {
              HapticFeedback.selectionClick();
              widget.onTap!();
            }
          : null,
      child: AnimatedScale(
        scale: _down ? 0.985 : 1,
        duration: Duration(milliseconds: _down ? 180 : 420),
        curve: Curves.easeOutCubic,
        child: Stack(
          children: [
            DecoratedBox(
              decoration: BoxDecoration(color: widget.fill, borderRadius: r),
              child: widget.child,
            ),
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _down ? 1 : 0,
                  curve: Curves.easeOutCubic,
                  duration: Duration(milliseconds: _down ? 160 : 480),
                  child: ClipRRect(
                    borderRadius: r,
                    child: BackdropFilter(
                      filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: tint,
                          borderRadius: r,
                          border: Border.all(color: edge, width: 1),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The Music taste mark: a small vinyl record that turns slowly, always (stops only if the phone asks for less motion).
class VinylIcon extends StatefulWidget {
  const VinylIcon({super.key, this.size = 26});
  final double size;

  @override
  State<VinylIcon> createState() => _VinylIconState();
}

class _VinylIconState extends State<VinylIcon> with SingleTickerProviderStateMixin {
  late final AnimationController _spin = AnimationController(vsync: this, duration: const Duration(milliseconds: 2400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _spin.stop();
    } else if (!_spin.isAnimating) {
      _spin.repeat();
    }
  }

  @override
  void dispose() {
    _spin.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      label: 'Music',
      excludeSemantics: true,
      child: RepaintBoundary(
        child: RotationTransition(
          turns: _spin,
          child: CustomPaint(size: Size.square(widget.size), painter: _VinylPainter(c.accent, c.isDark)),
        ),
      ),
    );
  }
}

class _VinylPainter extends CustomPainter {
  const _VinylPainter(this.label, this.dark);
  final Color label;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final r = size.width / 2;
    final o = Offset(r, r);
    canvas.drawCircle(o, r, Paint()..color = const Color(0xFF111113));
    if (dark) {
      canvas.drawCircle(
        o,
        r - 0.5,
        Paint()
          ..color = const Color(0x22FFFFFF)
          ..style = PaintingStyle.stroke,
      );
    }
    final groove = Paint()
      ..color = const Color(0x22FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawCircle(o, r * 0.72, groove);
    canvas.drawCircle(o, r * 0.5, groove..color = const Color(0x18FFFFFF));
    canvas.drawCircle(o, r * 0.26, Paint()..color = label);
    // a small shine so the turning is visible
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(r - 1.5, 1.5, 3, r * 0.38), const Radius.circular(2)),
      Paint()..color = const Color(0x77FFFFFF),
    );
  }

  @override
  bool shouldRepaint(_VinylPainter old) => old.label != label || old.dark != dark;
}
