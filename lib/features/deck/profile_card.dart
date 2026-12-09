import 'package:flutter/material.dart';

import '../../core/brand.dart';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/profile.dart';
import '../../providers.dart';

/// One page of the browsing stack: a photo, or a prompt card placed between
/// photos.
sealed class CardPage {
  const CardPage();
}

class PhotoPage extends CardPage {
  const PhotoPage(this.url);
  final String? url;
}

class PromptPage extends CardPage {
  const PromptPage(this.prompt);
  final ProfilePrompt prompt;
}

/// photo, prompt, photo, prompt, photo, prompt, then the remaining photos.
List<CardPage> cardPages(PublicProfile p) {
  final photos = p.allPhotos;
  final out = <CardPage>[];
  for (var i = 0; i < photos.length || i < p.prompts.length; i++) {
    if (i < photos.length) out.add(PhotoPage(photos[i]));
    if (i < p.prompts.length) out.add(PromptPage(p.prompts[i]));
  }
  if (out.isEmpty) out.add(const PhotoPage(null));
  return out;
}

/// Discover card: framed photo stack with prompt cards between photos (tap
/// the left/right side to move through it), the details and both actions in
/// the card. Tapping a prompt answer starts a reply to that answer.
class ProfileCard extends StatefulWidget {
  const ProfileCard({
    super.key,
    required this.profile,
    required this.dragX,
    required this.onTap,
    required this.onPass,
    required this.onRequest,
    this.onReply,
    this.interactive = true,
  });

  final PublicProfile profile;

  /// Horizontal drag in percent (-100..100), from the swiper.
  final int dragX;
  final VoidCallback onTap;
  final VoidCallback onPass;
  final VoidCallback onRequest;
  final ValueChanged<ProfilePrompt>? onReply;

  /// False for the card underneath (cheaper: no buttons).
  final bool interactive;

  static String heroTag(String id) => 'photo-$id';

  @override
  State<ProfileCard> createState() => _ProfileCardState();
}

class _ProfileCardState extends State<ProfileCard> {
  // The card shows only the main photo: tapping it opens the full profile
  // (all photos and prompts are there), it doesn't flip through photos.
  final int _page = 0;
  late List<CardPage> _pages = cardPages(widget.profile).take(1).toList();

  @override
  void didUpdateWidget(ProfileCard old) {
    super.didUpdateWidget(old);
    if (old.profile.id != widget.profile.id) {
      _pages = cardPages(widget.profile).take(1).toList();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final profile = widget.profile;
    // Intent reveals itself as you drag: 0 at rest, 1 at ~45% of the threshold travel.
    final progress = (widget.dragX.abs() / 45).clamp(0.0, 1.0);
    final requesting = widget.dragX > 0;
    final page = _pages[_page];
    final interactive = widget.interactive;

    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(40),
        border: Border.all(color: c.hair),
      ),
      // The photo card is dark in both looks (white text on a dark fade over the photo).
      child: Theme(
        data: immersiveTheme,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(34),
          child: Stack(
            fit: StackFit.expand,
            children: [
              RepaintBoundary(
                child: AnimatedSwitcher(
                  duration: Motion.of(context, const Duration(milliseconds: 160)),
                  layoutBuilder: (current, previous) => Stack(fit: StackFit.expand, children: [...previous, ?current]),
                  child: switch (page) {
                    PhotoPage(:final url) when _page == 0 => Hero(
                      key: const ValueKey('p0'),
                      tag: ProfileCard.heroTag(profile.id),
                      child: ProfilePhoto(url: url, name: profile.fullName),
                    ),
                    PhotoPage(:final url) => ProfilePhoto(key: ValueKey('p$_page'), url: url, name: profile.fullName),
                    PromptPage(:final prompt) => _PromptFace(
                      key: ValueKey('q$_page'),
                      prompt: prompt,
                      onReply: interactive && widget.onReply != null ? () => widget.onReply!(prompt) : null,
                    ),
                  },
                ),
              ),
              // Night fade carrying the text (static: cached as one layer).
              if (page is PhotoPage)
                const IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        stops: [0.4, 0.62, 1],
                        colors: [Color(0x000B0B0C), Color(0xB80B0B0C), Color(0xFF0B0B0C)],
                      ),
                    ),
                  ),
                ),
              if (interactive)
                Positioned.fill(
                  bottom: 260,
                  child: Semantics(
                    button: true,
                    label: 'Open ${profile.firstName}’s profile',
                    child: GestureDetector(behavior: HitTestBehavior.opaque, onTap: widget.onTap),
                  ),
                ),
              if (_pages.length > 1)
                Positioned(
                  top: 12,
                  left: 16,
                  right: 16,
                  child: ExcludeSemantics(
                    child: Row(
                      children: [
                        for (var i = 0; i < _pages.length; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Expanded(
                            child: Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: i == _page ? 1 : 0.35),
                                borderRadius: BorderRadius.circular(99),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              if (interactive) ...[
                // Swipe intent: a transparent ring with an icon, no text.
                Align(
                  alignment: const Alignment(0, -0.3),
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: progress,
                      child: Transform.scale(
                        scale: 0.85 + 0.15 * progress,
                        child: SwipeIntentIcon(
                          icon: requesting ? VIcons.plus : VIcons.close,
                          color: requesting ? c.accent : Colors.white,
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 20,
                  child: RepaintBoundary(
                    child: GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onTap: widget.onTap,
                      child: _Details(
                        profile: profile,
                        compact: page is PromptPage,
                        onPass: widget.onPass,
                        onRequest: widget.onRequest,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A prompt between photos: the question, the answer, and a reply action.
class _PromptFace extends StatelessWidget {
  const _PromptFace({super.key, required this.prompt, this.onReply});
  final ProfilePrompt prompt;
  final VoidCallback? onReply;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      color: c.surface,
      padding: const EdgeInsets.fromLTRB(28, 56, 28, 220),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            prompt.question,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: c.ink3),
          ),
          const SizedBox(height: 12),
          Semantics(
            button: onReply != null,
            label: 'Answer: ${prompt.answer}. ${onReply != null ? 'Double tap to reply' : ''}',
            excludeSemantics: true,
            child: GestureDetector(
              onTap: onReply,
              child: Text(
                prompt.answer,
                style: TextStyle(fontSize: 28, height: 1.25, fontWeight: FontWeight.w700, letterSpacing: -0.6, color: c.ink),
              ),
            ),
          ),
          if (onReply != null) ...[
            const SizedBox(height: 18),
            Pressable(
              onTap: onReply,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.accent),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    VIcon(VIcons.chat, size: 18, color: c.accent),
                    const SizedBox(width: 8),
                    Text(
                      'Reply to this',
                      style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.accent),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Details extends StatelessWidget {
  const _Details({required this.profile, required this.onPass, required this.onRequest, this.compact = false});
  final PublicProfile profile;
  final bool compact;
  final VoidCallback onPass;
  final VoidCallback onRequest;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 10,
          runSpacing: 6,
          children: [
            Text.rich(
              TextSpan(
                children: [
                  TextSpan(text: profile.firstName),
                  TextSpan(
                    text: ' ${profile.age}',
                    style: const TextStyle(fontWeight: FontWeight.w400, color: Color(0xFFC9C9CF)),
                  ),
                ],
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: 'Geist',
                fontSize: 42,
                height: 46 / 42,
                fontWeight: FontWeight.w700,
                letterSpacing: -42 * 0.03,
                color: c.ink,
              ),
            ),
            if (profile.isVerified) const VerifiedBadge(size: 28),
            if (profile.isPremium) const FastTrackBadge(large: true),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            _Stat(icon: const _Pin(), label: profile.city),
            const SizedBox(width: 18),
            _Stat(
              icon: VIcon(VIcons.photos, size: 17, color: c.muted),
              label: '${profile.photoCount} ${profile.photoCount == 1 ? 'photo' : 'photos'}',
            ),
          ],
        ),
        MusicAffinityTag(profile: profile),
        if (profile.bio.isNotEmpty && !compact) ...[
          const SizedBox(height: 10),
          Text(
            profile.bio,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 17, height: 24 / 17, color: c.ink2),
          ),
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            RoundButton(
              icon: Icons.close,
              iconWidget: VIcon(VIcons.close, size: 24, color: c.ink, stroke: 2.4),
              size: 60,
              onTap: onPass,
              semanticLabel: 'Pass on ${profile.firstName}',
            ),
            const Spacer(),
            PillButton(
              label: 'Request',
              trailing: VIcon(VIcons.plus, size: 22, color: c.paper, stroke: 2.4),
              expand: false,
              height: 60,
              onTap: onRequest,
            ),
          ],
        ),
      ],
    );
  }
}

class _Pin extends StatelessWidget {
  const _Pin();

  @override
  Widget build(BuildContext context) => VIcon(
    'M12 22s-7-6.4-7-12a7 7 0 0 1 14 0c0 5.6-7 12-7 12zm0-9.5a2.5 2.5 0 1 0 0-5 2.5 2.5 0 0 0 0 5z',
    size: 17,
    color: context.fc.muted,
    fill: true,
  );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.icon, required this.label});
  final Widget icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        icon,
        const SizedBox(width: 6),
        Text(
          label,
          style: TextStyle(fontSize: 16, height: 22 / 16, fontWeight: FontWeight.w500, color: c.ink),
        ),
      ],
    );
  }
}

/// Transparent ring with an icon, shown while a card is dragged.
class SwipeIntentIcon extends StatelessWidget {
  const SwipeIntentIcon({super.key, required this.icon, required this.color});
  final String icon;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    width: 88,
    height: 88,
    decoration: BoxDecoration(
      shape: BoxShape.circle,
      color: Colors.white.withValues(alpha: 0.08),
      border: Border.all(color: color.withValues(alpha: 0.85), width: 2),
    ),
    alignment: Alignment.center,
    child: VIcon(icon, size: 38, color: color, stroke: 2.6),
  );
}

/// Their Music Taste on a card: a small stack of their song covers, a "N shared" tag when you picked the same songs (those covers
/// glow and come to the front), then their song names gliding past, shared ones first in orange. Artists when they only picked
/// artists. Renders nothing when they picked no music. Stored data only; no Spotify, no audio.
class MusicAffinityTag extends ConsumerWidget {
  const MusicAffinityTag({super.key, required this.profile, this.top = 10, this.bottom = 0});
  final PublicProfile profile;
  final double top;
  final double bottom;

  static String _key(String a, String b) => '${a.trim().toLowerCase()}|${b.trim().toLowerCase()}';

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taste = ref.watch(musicTasteProvider(profile.id)).value;
    if (taste == null || taste.isEmpty) return const SizedBox.shrink();
    final me = ref.watch(authUserProvider).value;
    final mine = me == null || me == profile.id ? null : ref.watch(musicTasteProvider(me)).value;
    final bySongs = taste.songs.isNotEmpty;
    final mineKeys = <String>{
      if (mine != null)
        if (bySongs) ...[
          for (final x in mine.songs) _key(x.name, x.artist),
        ] else ...[
          for (final a in mine.artists) _key(a.name, ''),
        ],
    };
    final all = bySongs
        ? [
            for (final x in taste.songs)
              (title: x.name, sub: x.artist, art: x.art, hot: mineKeys.contains(_key(x.name, x.artist))),
          ]
        : [for (final a in taste.artists) (title: a.name, sub: '', art: a.photo, hot: mineKeys.contains(_key(a.name, '')))];
    final shared = all.where((e) => e.hot).length;
    // Shared names first so they are the first thing that glides past.
    final entries = [...all.where((e) => e.hot), ...all.where((e) => !e.hot)];
    final covers = [
      for (final e in all.take(4)) // their own order for the stack; shared ones are lifted by the glow + z-order
        (
          title: e.title,
          sub: e.sub,
          hot: e.hot,
          art: e.art ?? (bySongs ? ref.watch(songArtProvider((name: e.title, artist: e.sub))).value : null),
        ),
    ];
    return Padding(
      padding: EdgeInsets.only(top: top, bottom: bottom),
      child: SizedBox(
        height: 26,
        child: Row(
          children: [
            _CoverStack(entries: [for (final e in covers) (name: e.title, art: e.art, hot: e.hot)], anyShared: shared > 0),
            const SizedBox(width: 8),
            if (shared > 0) ...[_SharedTag(count: shared), const SizedBox(width: 8)],
            Expanded(child: MusicTicker(entries: [for (final e in entries) (title: e.title, sub: e.sub, hot: e.hot)])),
          ],
        ),
      ),
    );
  }
}

class _SharedTag extends StatelessWidget {
  const _SharedTag({required this.count});
  final int count;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
    decoration: BoxDecoration(
      color: const Color(0xFFFF5A3D).withValues(alpha: .16),
      borderRadius: BorderRadius.circular(99),
      border: Border.all(color: const Color(0xFFFF5A3D).withValues(alpha: .5)),
    ),
    child: Text(
      '$count shared',
      style: const TextStyle(color: Color(0xFFFF8A6E), fontSize: 10, fontWeight: FontWeight.w800, height: 1.2),
    ),
  );
}

/// Up to four small covers stacked like a deck in one small box. Songs you both picked glow orange (a slow pulse, still when the
/// phone is set to reduce motion) and sit in front; the rest fade back. A missing or failed cover shows a coloured tile.
class _CoverStack extends StatefulWidget {
  const _CoverStack({required this.entries, required this.anyShared});
  final List<({String name, String? art, bool hot})> entries;
  final bool anyShared;

  @override
  State<_CoverStack> createState() => _CoverStackState();
}

class _CoverStackState extends State<_CoverStack> with SingleTickerProviderStateMixin {
  static const _size = 18.0;
  static const _step = 5.0;
  static const _tilt = [-0.14, -0.03, 0.07, 0.17];
  static const _palette = [Color(0xFFE5533D), Color(0xFF2E7CF6), Color(0xFF2FAE6A), Color(0xFFB58F4E)];
  static const _glow = Color(0xFFFF5A3D);
  late final AnimationController _a = AnimationController(vsync: this, duration: const Duration(milliseconds: 1900));

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final still = MediaQuery.of(context).disableAnimations;
    if (widget.anyShared && !still) {
      if (!_a.isAnimating) _a.repeat(reverse: true);
    } else if (_a.isAnimating) {
      _a.stop();
    }
    final n = widget.entries.length;
    // Shared covers are painted last (in front); order inside each group is kept.
    final order = [
      for (var i = 0; i < n; i++)
        if (!widget.entries[i].hot) i,
      for (var i = 0; i < n; i++)
        if (widget.entries[i].hot) i,
    ];
    return SizedBox(
      width: _size + _step * (n - 1) + 6,
      height: 24,
      child: AnimatedBuilder(
        animation: _a,
        builder: (context, _) {
          final t = still ? .5 : Curves.easeInOut.transform(_a.value);
          return Stack(
            clipBehavior: Clip.none,
            children: [
              for (final i in order)
                Positioned(
                  left: i * _step + 2,
                  top: 3,
                  child: Transform.rotate(
                    angle: _tilt[i % 4],
                    child: Opacity(
                      opacity: widget.anyShared && !widget.entries[i].hot ? .6 : 1,
                      child: Container(
                        width: _size,
                        height: _size,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: widget.entries[i].hot ? _glow : c.hair, width: 1.2),
                          boxShadow: widget.entries[i].hot
                              ? [
                                  BoxShadow(
                                    color: _glow.withValues(alpha: .35 + .45 * t),
                                    blurRadius: 3 + 6 * t,
                                    spreadRadius: t,
                                  ),
                                ]
                              : [const BoxShadow(color: Color(0x8C000000), blurRadius: 5, offset: Offset(0, 2))],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3.8),
                          child: widget.entries[i].art == null
                              ? _tile(i)
                              : Image.network(
                                  widget.entries[i].art!,
                                  fit: BoxFit.cover,
                                  errorBuilder: (_, _, _) => _tile(i),
                                  loadingBuilder: (_, child, p) => p == null ? child : _tile(i),
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _tile(int i) => ColoredBox(
    color: _palette[i % _palette.length],
    child: Center(
      child: Text(
        widget.entries[i].name.isEmpty ? '♪' : widget.entries[i].name.characters.first.toUpperCase(),
        style: const TextStyle(color: Colors.white, fontSize: 9, fontWeight: FontWeight.w700),
      ),
    ),
  );
}

/// Song names that glide left in a loop (title bold, artist dimmer). Short lists that fit stay still, and so does everything
/// when the phone is set to reduce motion.
class MusicTicker extends StatefulWidget {
  const MusicTicker({super.key, required this.entries});
  final List<({String title, String sub, bool hot})> entries;

  @override
  State<MusicTicker> createState() => _MusicTickerState();
}

class _MusicTickerState extends State<MusicTicker> with SingleTickerProviderStateMixin {
  static const _pxPerSecond = 28.0;
  late final AnimationController _a = AnimationController(vsync: this);

  @override
  void dispose() {
    _a.dispose();
    super.dispose();
  }

  List<InlineSpan> _spans(BuildContext context, {required bool trailingGap}) {
    final c = context.fc;
    final spans = <InlineSpan>[];
    for (var i = 0; i < widget.entries.length; i++) {
      final e = widget.entries[i];
      spans.add(
        TextSpan(
          text: e.title,
          style: TextStyle(fontWeight: FontWeight.w700, color: e.hot ? const Color(0xFFFF8A6E) : c.ink),
        ),
      );
      if (e.sub.isNotEmpty) {
        spans.add(
          TextSpan(
            text: ' · ${e.sub}',
            style: TextStyle(color: c.muted),
          ),
        );
      }
      if (i < widget.entries.length - 1 || trailingGap) {
        spans.add(
          TextSpan(
            text: '   •   ',
            style: TextStyle(color: c.muted),
          ),
        );
      }
    }
    return spans;
  }

  @override
  Widget build(BuildContext context) {
    const style = TextStyle(fontSize: 13, height: 1.2);
    final still = MediaQuery.of(context).disableAnimations;
    return LayoutBuilder(
      builder: (context, box) {
        final cycle = TextPainter(
          text: TextSpan(style: style, children: _spans(context, trailingGap: true)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
        )..layout();
        final fits = cycle.width - 28 <= box.maxWidth; // the trailing separator is not part of what must fit
        if (fits || still) {
          if (_a.isAnimating) _a.stop();
          return Text.rich(
            TextSpan(style: style, children: _spans(context, trailingGap: false)),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          );
        }
        final ms = (cycle.width / _pxPerSecond * 1000).round();
        if (_a.duration?.inMilliseconds != ms) {
          _a.duration = Duration(milliseconds: ms);
          _a.repeat();
        } else if (!_a.isAnimating) {
          _a.repeat();
        }
        final line = Text.rich(
          TextSpan(style: style, children: _spans(context, trailingGap: true)),
          maxLines: 1,
          softWrap: false,
        );
        return ExcludeSemantics(
          child: ClipRect(
            child: ShaderMask(
              shaderCallback: (r) => const LinearGradient(
                colors: [Colors.transparent, Colors.black, Colors.black, Colors.transparent],
                stops: [0, .05, .93, 1],
              ).createShader(r),
              blendMode: BlendMode.dstIn,
              child: AnimatedBuilder(
                animation: _a,
                builder: (_, child) => OverflowBox(
                  alignment: Alignment.centerLeft,
                  minWidth: 0,
                  maxWidth: double.infinity,
                  child: Transform.translate(offset: Offset(-_a.value * cycle.width, 0), child: child),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [line, line]),
              ),
            ),
          ),
        );
      },
    );
  }
}
