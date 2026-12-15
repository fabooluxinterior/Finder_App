import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/brand.dart';
import '../../core/feedback.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/follow_request.dart';
import '../../providers.dart';
import '../notices/vouby_notices.dart';
import 'chat_archive.dart';
import 'peer_avatar.dart';

/// One line of the chat list: a person, or the Vouby notices chat.
class ChatEntry {
  const ChatEntry.person(Connection this.connection) : id = '';
  const ChatEntry.vouby() : id = voubyId, connection = null;

  final String id;
  final Connection? connection;
  bool get isVouby => connection == null;
  String get key => connection?.profile.id ?? voubyId;
}

/// Which chats are selected (after a long press). Tapping another chat adds or removes it.
class ChatSelection extends ChangeNotifier {
  final Set<String> _ids = {};
  Set<String> get ids => {..._ids};
  int get count => _ids.length;
  bool get active => _ids.isNotEmpty;
  bool contains(String id) => _ids.contains(id);

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    chatSelectionActive.value = _ids.isNotEmpty;
    notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    chatSelectionActive.value = false;
    notifyListeners();
  }

  @override
  void dispose() {
    if (_ids.isNotEmpty) chatSelectionActive.value = false;
    super.dispose();
  }
}

/// Runs the "row leaves" motion for several rows together: the row slides out sideways (480 ms) and, only once it is gone,
/// the rows below close the gap (380 ms). Archive and delete slide right, unarchive slides left.
class ChatLeave extends ChangeNotifier {
  static const slide = Duration(milliseconds: 480);
  static const collapse = Duration(milliseconds: 380);
  static Duration get total => slide + collapse;

  Set<String> ids = const {};
  bool toRight = true;
  Completer<void>? _done;
  int _pending = 0;
  Timer? _target;

  bool get running => _done != null;

  /// Completes when every row has slid out and closed its gap. [onTarget] fires when the rows reach the target icon
  /// (about 70% of the slide) so the icon can answer with its ripple.
  Future<void> run(Set<String> rows, {required bool toRight, VoidCallback? onTarget, bool reduceMotion = false}) {
    if (_done != null || rows.isEmpty) return Future.value();
    final done = Completer<void>();
    _done = done;
    ids = rows;
    _pending = rows.length;
    this.toRight = toRight;
    _target?.cancel();
    if (onTarget != null) {
      _target = reduceMotion ? null : Timer(slide * 0.7, onTarget);
      if (reduceMotion) onTarget();
    }
    notifyListeners();
    return done.future;
  }

  void rowFinished(String id) {
    if (_done == null || !ids.contains(id)) return;
    if (--_pending <= 0) {
      _done?.complete();
    }
  }

  /// After the list changed (the rows are gone), forget the finished motion.
  void reset() {
    _target?.cancel();
    _done = null;
    ids = const {};
    _pending = 0;
    notifyListeners();
  }

  @override
  void dispose() {
    _target?.cancel();
    super.dispose();
  }
}

/// A one-shot "answer" for an icon: a ripple ring and a springy pulse (the trash icon also wiggles).
class PulseController extends ChangeNotifier {
  int count = 0;
  bool wiggle = false;
  void fire({bool wiggle = false}) {
    this.wiggle = wiggle;
    count++;
    notifyListeners();
  }
}

/// The icons the rows fly toward, reachable from any screen.
abstract final class ChatPulses {
  static final archive = PulseController();
  static final chatsTab = PulseController();

  /// Registered by the visible Chats screen so the Vouby auto-archive can play its slide. Returns true when it did.
  static Future<bool> Function()? autoArchive;

  /// Registered by the Chats screen: closes the search bar (with its usual animation). The tab bar calls it when you
  /// leave Chats, so the bar is closed when you come back.
  static VoidCallback? closeSearch;
}

class Pulse extends StatefulWidget {
  const Pulse({super.key, required this.controller, required this.child});
  final PulseController controller;
  final Widget child;

  @override
  State<Pulse> createState() => _PulseState();
}

class _PulseState extends State<Pulse> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 520));
  int _seen = 0;

  @override
  void initState() {
    super.initState();
    _seen = widget.controller.count;
    widget.controller.addListener(_fire);
  }

  @override
  void didUpdateWidget(Pulse old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller.removeListener(_fire);
      _seen = widget.controller.count;
      widget.controller.addListener(_fire);
    }
  }

  void _fire() {
    if (widget.controller.count == _seen) return;
    _seen = widget.controller.count;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return;
    _c.forward(from: 0);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_fire);
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final pop = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 1.0, end: 1.35).chain(CurveTween(curve: Curves.easeOut)), weight: 40),
      TweenSequenceItem(tween: Tween(begin: 1.35, end: 1.0).chain(CurveTween(curve: Curves.elasticOut)), weight: 60),
    ]);
    final wiggle = TweenSequence<double>([
      TweenSequenceItem(tween: Tween(begin: 0.0, end: -0.24), weight: 30),
      TweenSequenceItem(tween: Tween(begin: -0.24, end: 0.17), weight: 30),
      TweenSequenceItem(tween: Tween(begin: 0.17, end: 0.0), weight: 40),
    ]);
    return AnimatedBuilder(
      animation: _c,
      child: widget.child,
      builder: (context, child) {
        final t = _c.value;
        final ring = Curves.easeOutCubic.transform(t);
        return Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.center,
          children: [
            if (_c.isAnimating)
              Positioned.fill(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: (0.7 * (1 - ring)).clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: 0.7 + 1.2 * ring,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: c.accent, width: 2),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Transform.rotate(
              angle: widget.controller.wiggle ? wiggle.transform(t) : 0,
              child: Transform.scale(scale: pop.transform(t), child: child),
            ),
          ],
        );
      },
    );
  }
}

/// The round archive button at the top right of Chats: hairline circle, with the number of archived chats that have something unread.
class ArchiveButton extends StatelessWidget {
  const ArchiveButton({super.key, required this.count, required this.onTap});
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      button: true,
      label: count > 0 ? 'Archived chats, $count unread' : 'Archived chats',
      excludeSemantics: true,
      child: Pulse(
        controller: ChatPulses.archive,
        child: Pressable(
          scale: 0.94,
          onTap: onTap,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 48,
                  height: 48,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: c.surface,
                    shape: BoxShape.circle,
                    border: Border.all(color: c.hair),
                  ),
                  child: VIcon(VIcons.archive, size: 22, color: c.ink),
                ),
                if (count > 0)
                  Positioned(
                    top: -3,
                    right: -3,
                    child: Container(
                      constraints: const BoxConstraints(minWidth: 20),
                      height: 20,
                      padding: const EdgeInsets.symmetric(horizontal: 5),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: TextStyle(fontSize: 11.5, height: 1, fontWeight: FontWeight.w700, color: c.paper),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Replaces the screen header while chats are selected: close, "n selected", archive or unarchive, delete.
class SelectionHeader extends StatelessWidget {
  const SelectionHeader({
    super.key,
    required this.count,
    required this.onClose,
    required this.archiveIcon,
    required this.archiveTooltip,
    required this.onArchive,
    required this.onDelete,
    required this.trashPulse,
    this.archivePulse,
  });
  final int count;
  final VoidCallback onClose;
  final String archiveIcon;
  final String archiveTooltip;
  final VoidCallback onArchive;
  final VoidCallback onDelete;
  final PulseController trashPulse;
  final PulseController? archivePulse;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    Widget archive = IconButton(
      onPressed: onArchive,
      tooltip: archiveTooltip,
      icon: VIcon(archiveIcon, size: 24, color: c.ink),
    );
    if (archivePulse != null) archive = Pulse(controller: archivePulse!, child: archive);
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 16, 8, 12),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            IconButton(
              onPressed: onClose,
              tooltip: 'Cancel',
              icon: Icon(PhosphorIconsRegular.x, size: 22, color: c.ink),
            ),
            Expanded(
              child: Text('$count selected', style: t.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700)),
            ),
            archive,
            Pulse(
              controller: trashPulse,
              child: IconButton(
                onPressed: onDelete,
                tooltip: 'Delete',
                icon: Icon(PhosphorIconsRegular.trash, size: 24, color: c.accent),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The question before a chat is deleted. True = delete.
Future<bool> confirmDeleteChats(BuildContext context, int count) async {
  final c = context.fc;
  final t = Theme.of(context).textTheme;
  final ok = await showModalBottomSheet<bool>(
    context: context,
    backgroundColor: c.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 18),
            Text(count > 1 ? 'Delete $count chats?' : 'Delete this chat?', style: t.headlineSmall),
            const SizedBox(height: 8),
            Text(
              count > 1
                  ? 'The whole chats are removed from this phone. This can’t be undone.'
                  : 'The whole chat is removed from this phone. This can’t be undone.',
              style: t.bodyMedium?.copyWith(color: c.ink3, height: 1.45),
            ),
            const SizedBox(height: 18),
            PillButton(
              label: count > 1 ? 'Delete $count chats' : 'Delete chat',
              icon: PhosphorIconsRegular.trash,
              onTap: () => Navigator.pop(ctx, true),
            ),
            const SizedBox(height: 10),
            PillButton(label: 'Cancel', dark: false, onTap: () => Navigator.pop(ctx, false)),
          ],
        ),
      ),
    ),
  );
  return ok == true;
}

/// The rounded white card the chat rows live in.
class ChatCard extends StatelessWidget {
  const ChatCard({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.hair),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(children: children),
    );
  }
}

/// One row of the list. It animates itself (the real row, no copy) when [leave] says it is going.
class ChatTile extends ConsumerStatefulWidget {
  const ChatTile({
    super.key,
    required this.entry,
    required this.showDivider,
    required this.selection,
    required this.leave,
    required this.locked,
    required this.onOpen,
  });
  final ChatEntry entry;
  final bool showDivider;
  final ChatSelection selection;
  final ChatLeave leave;
  final bool locked;
  final VoidCallback onOpen;

  @override
  ConsumerState<ChatTile> createState() => _ChatTileState();
}

class _ChatTileState extends ConsumerState<ChatTile> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: ChatLeave.total);
  static const _slideCurve = Cubic(0.4, 0, 0.2, 1);
  static const _gapCurve = Cubic(0.2, 0.8, 0.2, 1);

  @override
  void initState() {
    super.initState();
    widget.leave.addListener(_onLeave);
  }

  @override
  void dispose() {
    widget.leave.removeListener(_onLeave);
    _c.dispose();
    super.dispose();
  }

  void _onLeave() {
    final id = widget.entry.key;
    if (!widget.leave.ids.contains(id)) {
      // The motion ended without the row going away (for example a delete that failed): show the row again.
      if (!_c.isAnimating && _c.value > 0) _c.value = 0;
      return;
    }
    if (_c.isAnimating || _c.value > 0) return;
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) {
      _c.value = 1;
      widget.leave.rowFinished(id);
      return;
    }
    _c.forward().whenComplete(() => widget.leave.rowFinished(id));
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final split = ChatLeave.slide.inMilliseconds / ChatLeave.total.inMilliseconds;
    final key = widget.entry.key;
    return LayoutBuilder(
      builder: (context, box) => AnimatedBuilder(
        animation: Listenable.merge([_c, widget.selection]),
        builder: (context, _) {
          final t = _c.value;
          final slideT = _slideCurve.transform((t / split).clamp(0.0, 1.0));
          final gapT = _gapCurve.transform(((t - split) / (1 - split)).clamp(0.0, 1.0));
          final dir = widget.leave.toRight ? 1.0 : -1.0;
          // Fully visible for the first half of the slide, then fades out.
          final opacity = slideT < 0.5 ? 1.0 : (1 - (slideT - 0.5) / 0.5).clamp(0.0, 1.0);
          final selected = widget.selection.contains(key);
          final body = Transform.translate(
            offset: Offset(dir * (box.maxWidth + 24) * slideT, 0),
            child: Opacity(
              opacity: opacity,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                color: selected ? c.accentSoft : Colors.transparent,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onLongPress: () {
                    if (widget.leave.running) return;
                    Fx.instance.tap();
                    if (!widget.selection.contains(key)) widget.selection.toggle(key);
                  },
                  child: Pressable(
                    scale: 0.99,
                    haptic: false,
                    onTap: () {
                      if (widget.leave.running) return;
                      if (widget.selection.active) {
                        widget.selection.toggle(key);
                      } else {
                        widget.onOpen();
                      }
                    },
                    child: widget.entry.isVouby
                        ? VoubyRowContent(selected: selected)
                        : ChatRowContent(connection: widget.entry.connection!, locked: widget.locked, selected: selected),
                  ),
                ),
              ),
            ),
          );
          return ClipRect(
            child: Align(
              alignment: Alignment.topCenter,
              heightFactor: (1 - gapT).clamp(0.0, 1.0),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.showDivider)
                    Opacity(
                      opacity: (1 - (slideT / 0.7)).clamp(0.0, 1.0),
                      child: Divider(height: 1, indent: 78, color: c.line),
                    ),
                  body,
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// A round accent tick that replaces the picture while a chat is selected.
class CheckAvatar extends StatelessWidget {
  const CheckAvatar({super.key, this.size = 52});
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.accent, shape: BoxShape.circle),
      child: Icon(PhosphorIconsBold.check, color: c.paper, size: size * 0.46),
    );
  }
}

String chatWhen(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  if (d.inDays < 7) return DateFormat('EEE').format(t);
  return DateFormat('d MMM').format(t);
}

/// The Vouby avatar: black circle with the white bubble mark.
class VoubyAvatar extends StatelessWidget {
  const VoubyAvatar({super.key, this.size = 52});
  final double size;

  @override
  Widget build(BuildContext context) => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(color: Color(0xFF111113), shape: BoxShape.circle),
    child: VoubyMark(size: size * 0.5, color: Colors.white),
  );
}

class VoubyRowContent extends ConsumerWidget {
  const VoubyRowContent({super.key, this.selected = false});
  final bool selected;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final v = ref.watch(voubyProvider);
    final unread = v.unread;
    final latest = v.latest;
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 76),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            selected ? const CheckAvatar() : const VoubyAvatar(),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        'Vouby',
                        style: TextStyle(fontSize: 17, height: 22 / 17, fontWeight: FontWeight.w600, color: c.ink),
                      ),
                      const SizedBox(width: 5),
                      const VerifiedBadge(size: 16),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    latest?.title ?? 'Account and security notices',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 15,
                      height: 21 / 15,
                      color: unread > 0 ? c.ink : c.muted,
                      fontWeight: unread > 0 ? FontWeight.w500 : FontWeight.w400,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 52,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    latest == null ? '' : chatWhen(latest.at),
                    style: TextStyle(fontSize: 13, height: 22 / 13, color: unread > 0 ? c.accent : c.muted),
                  ),
                  const Spacer(),
                  if (unread > 0)
                    Semantics(
                      label: '$unread unread',
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 22),
                        height: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          unread > 99 ? '99+' : '$unread',
                          style: TextStyle(fontSize: 12.5, height: 1, fontWeight: FontWeight.w700, color: c.paper),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The content of a person's row (picture, name, last line, time, unread count).
class ChatRowContent extends StatelessWidget {
  const ChatRowContent({super.key, required this.connection, required this.locked, this.selected = false});
  final Connection connection;
  final bool locked;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final p = connection.profile;
    final unread = connection.unread > 0;
    final preview = connection.lastMessage ?? 'You’re connected. Say hi.';
    return ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 76),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            selected ? const CheckAvatar() : PeerAvatar(peerId: p.id, url: p.primaryPhoto, name: p.fullName, size: 52),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          p.firstName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 17, height: 22 / 17, fontWeight: FontWeight.w600, color: c.ink),
                        ),
                      ),
                      if (p.isVerified) ...[const SizedBox(width: 5), const VerifiedBadge(size: 16)],
                    ],
                  ),
                  const SizedBox(height: 2),
                  AnimatedSwitcher(
                    duration: Motion.of(context, const Duration(milliseconds: 160)),
                    transitionBuilder: (child, anim) => FadeTransition(opacity: anim, child: child),
                    layoutBuilder: (current, previous) =>
                        Stack(alignment: Alignment.centerLeft, children: [...previous, ?current]),
                    child: Align(
                      key: ValueKey(locked ? 'locked' : preview),
                      alignment: Alignment.centerLeft,
                      child: Text(
                        locked ? 'Unlock with Vouby Peek to read and reply' : preview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 15,
                          height: 21 / 15,
                          color: connection.lastIsMissedCall && !locked ? c.accent : (unread && !locked ? c.ink : c.muted),
                          fontWeight: unread && !locked ? FontWeight.w500 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              height: 52,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    chatWhen(connection.lastAt ?? connection.connectedAt),
                    style: TextStyle(fontSize: 13, height: 22 / 13, color: unread && !locked ? c.accent : c.muted),
                  ),
                  const Spacer(),
                  if (locked)
                    Icon(PhosphorIconsFill.lockSimple, size: 15, color: c.muted)
                  else if (unread)
                    Semantics(
                      label: '${connection.unread} unread',
                      child: Container(
                        constraints: const BoxConstraints(minWidth: 22),
                        height: 22,
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: c.accent, borderRadius: BorderRadius.circular(999)),
                        child: Text(
                          connection.unread > 99 ? '99+' : '${connection.unread}',
                          style: TextStyle(fontSize: 12.5, height: 1, fontWeight: FontWeight.w700, color: c.paper),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// "Delete chat" for each id: the conversation is removed from this phone (Vouby: its notices), and the chat is forgotten by the
/// archive. True when everything worked.
Future<bool> deleteChats(WidgetRef ref, Set<String> ids) async {
  try {
    final b = ref.read(backendProvider);
    for (final id in ids) {
      if (id == voubyId) {
        await ref.read(voubyProvider.notifier).clear();
      } else {
        await b.deleteChat(id);
      }
    }
    ref.read(chatArchiveProvider.notifier).unarchive(ids);
    ref.invalidate(connectionsProvider);
    return true;
  } catch (_) {
    return false;
  }
}
