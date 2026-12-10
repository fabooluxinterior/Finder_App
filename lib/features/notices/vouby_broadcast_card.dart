import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/theme.dart';
import '../../models/vouby_broadcast.dart';
import '../../providers.dart';

/// Opens a message's link in the phone's browser. Only https links are ever opened. Returns whether it was opened.
Future<bool> openBroadcastLink(String? url) async {
  final uri = safeBroadcastLink(url);
  if (uri == null) return false;
  try {
    return await launchUrl(uri, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

/// A message sent from the admin dashboard, shown in the Vouby thread: category tag, title, text, optional image and an
/// optional link button.
class VoubyBroadcastCard extends ConsumerWidget {
  const VoubyBroadcastCard({super.key, required this.broadcast, this.onLink, this.imageUrl});
  final VoubyBroadcastRow broadcast;

  /// Called when the button is tapped (after the link was checked). Defaults to opening it in the browser.
  final void Function(VoubyBroadcastRow b)? onLink;

  /// Test hook: a ready image address instead of asking the server for a signed one.
  final String? imageUrl;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final b = broadcast;
    final cat = b.category;
    final hasLink = safeBroadcastLink(b.linkUrl) != null && (b.linkLabel ?? '').trim().isNotEmpty;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 4),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.86),
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(22),
            topRight: Radius.circular(22),
            bottomRight: Radius.circular(22),
            bottomLeft: Radius.circular(6),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              key: const ValueKey('broadcast-tag'),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(color: c.isDark ? cat.darkTint : cat.tint, borderRadius: BorderRadius.circular(99)),
              child: Text(
                cat.label,
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: cat.color),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              b.title,
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, letterSpacing: -0.15, color: c.ink),
            ),
            const SizedBox(height: 4),
            Text(b.body, style: TextStyle(fontSize: 15, height: 1.4, color: c.ink2)),
            if (b.imagePath != null) ...[const SizedBox(height: 10), BroadcastImage(path: b.imagePath!, urlOverride: imageUrl)],
            if (hasLink) ...[
              const SizedBox(height: 12),
              _LinkButton(
                label: b.linkLabel!.trim(),
                solid: b.linkStyle != 'outline',
                onTap: () {
                  if (onLink != null) {
                    onLink!(b);
                  } else {
                    openBroadcastLink(b.linkUrl);
                  }
                },
              ),
            ],
            const SizedBox(height: 8),
            Text(DateFormat('h:mm a').format(b.deliveredAt), style: TextStyle(fontSize: 12, color: c.muted)),
          ],
        ),
      ),
    );
  }
}

class _LinkButton extends StatelessWidget {
  const _LinkButton({required this.label, required this.solid, required this.onTap});
  final String label;
  final bool solid;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    const brand = Color(0xFFFF4A2B);
    return Semantics(
      button: true,
      label: label,
      child: Material(
        color: solid ? brand : Colors.transparent,
        shape: StadiumBorder(side: BorderSide(color: solid ? brand : c.line, width: 1.2)),
        child: InkWell(
          key: const ValueKey('broadcast-link'),
          customBorder: const StadiumBorder(),
          onTap: onTap,
          child: Container(
            height: 40,
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: solid ? Colors.white : c.ink),
            ),
          ),
        ),
      ),
    );
  }
}

/// The picture on a message. The address is asked for only when the card is built; the picture loads lazily with a
/// placeholder, and a failure shows a quiet "couldn't load" box that can be tapped to try again.
class BroadcastImage extends ConsumerStatefulWidget {
  const BroadcastImage({super.key, required this.path, this.urlOverride});
  final String path;
  final String? urlOverride;

  @override
  ConsumerState<BroadcastImage> createState() => _BroadcastImageState();
}

class _BroadcastImageState extends ConsumerState<BroadcastImage> {
  late Future<String?> _url = _fetch();
  int _attempt = 0;

  Future<String?> _fetch() async => widget.urlOverride ?? await ref.read(backendProvider).voubyBroadcastImageUrl(widget.path);

  void _retry() => setState(() {
    _attempt++;
    _url = _fetch();
  });

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    Widget box(Widget child) => ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(height: 150, width: double.infinity, child: child),
    );
    Widget placeholder() => box(ColoredBox(color: c.hair));
    Widget failed() => box(
      InkWell(
        key: const ValueKey('broadcast-image-failed'),
        onTap: _retry,
        child: ColoredBox(
          color: c.hair,
          child: Center(
            child: Text('Couldn’t load the picture. Tap to retry.', style: TextStyle(fontSize: 13, color: c.muted)),
          ),
        ),
      ),
    );
    return FutureBuilder<String?>(
      future: _url,
      builder: (context, s) {
        if (s.connectionState != ConnectionState.done) return placeholder();
        final url = s.data;
        if (url == null) return failed();
        return box(
          Image.network(
            url,
            key: ValueKey('broadcast-image-$_attempt'),
            fit: BoxFit.cover,
            semanticLabel: 'Picture in the message',
            loadingBuilder: (_, child, p) => p == null ? child : ColoredBox(color: c.hair),
            errorBuilder: (_, _, _) => failed(),
          ),
        );
      },
    );
  }
}
