import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/brand.dart';
import '../../core/phosphor.dart';

import '../../core/skeleton.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'peer_avatar.dart';
import '../../models/follow_request.dart';
import '../../providers.dart';
import '../paywall/paywall_sheet.dart';
import '../notices/vouby_notices.dart';
import '../notices/vouby_screen.dart';
import 'archived_chats_screen.dart';
import 'chat_archive.dart';
import 'chat_list_kit.dart';
import 'person_sheet.dart';

/// Chats lists only the people you have messaged. A small search icon (top right) stretches into a
/// search bar that finds anyone you follow, including people with no chat yet.
class ChatsScreen extends ConsumerStatefulWidget {
  const ChatsScreen({super.key});

  @override
  ConsumerState<ChatsScreen> createState() => _ChatsScreenState();
}

class _ChatsScreenState extends ConsumerState<ChatsScreen> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  bool _open = false;
  final _sel = ChatSelection();
  final _leave = ChatLeave();
  final _trash = PulseController();

  /// Chats just deleted: hidden until the list reloads from the phone, so they do not flash back.
  final Set<String> _gone = {};

  @override
  void initState() {
    super.initState();
    _sel.addListener(_onSel);
    ChatPulses.autoArchive = _autoArchive;
    ChatPulses.closeSearch = _closeSearchIfOpen;
  }

  void _onSel() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (ChatPulses.autoArchive == _autoArchive) ChatPulses.autoArchive = null;
    if (ChatPulses.closeSearch == _closeSearchIfOpen) ChatPulses.closeSearch = null;
    _sel
      ..removeListener(_onSel)
      ..dispose();
    _leave.dispose();
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  bool get _reduceMotion => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

  String _what(Set<String> ids) => ids.length > 1 ? '${ids.length} chats' : (ids.first == voubyId ? 'Vouby' : 'Chat');

  void _snackArchived(Set<String> ids, {bool auto = false}) {
    if (!mounted) return;
    showSnack(
      context,
      '${_what(ids)} archived${auto ? ' after 3 minutes' : ''}',
      icon: Icons.archive_outlined,
      actionLabel: 'Undo',
      onAction: () => ref.read(chatArchiveProvider.notifier).unarchive(ids),
    );
  }

  Future<void> _archiveSelected() async {
    final ids = _sel.ids;
    if (ids.isEmpty || _leave.running) return;
    await _leave.run(ids, toRight: true, onTarget: ChatPulses.archive.fire, reduceMotion: _reduceMotion);
    if (!mounted) return;
    ref.read(chatArchiveProvider.notifier).archive(ids);
    _sel.clear();
    _leave.reset();
    _snackArchived(ids);
  }

  Future<void> _deleteSelected() async {
    final ids = _sel.ids;
    if (ids.isEmpty || _leave.running) return;
    if (!await confirmDeleteChats(context, ids.length) || !mounted) return;
    await _leave.run(ids, toRight: true, onTarget: () => _trash.fire(wiggle: true), reduceMotion: _reduceMotion);
    if (!mounted) return;
    final ok = await deleteChats(ref, ids);
    if (!mounted) return;
    if (ok) _gone.addAll(ids);
    _sel.clear();
    _leave.reset();
    showSnack(context, ok ? '${_what(ids)} deleted' : 'Could not delete. Try again.', icon: PhosphorIconsRegular.trash);
  }

  /// Vouby's 3 minutes are over: slide it into the archive (only when this screen is the one being looked at).
  Future<bool> _autoArchive() async {
    if (!mounted || _sel.active || _leave.running || _open) return false;
    if (!TickerMode.valuesOf(context).enabled || ModalRoute.of(context)?.isCurrent != true) return false;
    if (!ref.read(voubyProvider).hasNotices || ref.read(chatArchiveProvider).has(voubyId)) return false;
    await _leave.run({voubyId}, toRight: true, onTarget: ChatPulses.archive.fire, reduceMotion: _reduceMotion);
    if (!mounted) return true;
    ref.read(chatArchiveProvider.notifier).archive([voubyId]);
    _leave.reset();
    _snackArchived({voubyId}, auto: true);
    return true;
  }

  void _openVouby() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoubyScreen()));

  void _openArchive() => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ArchivedChatsScreen()));

  void _openSearch() {
    setState(() => _open = true);
    // Focus once the bar has started to stretch, so the keyboard doesn't fight the animation.
    Future.delayed(const Duration(milliseconds: 120), () {
      if (mounted) _focus.requestFocus();
    });
  }

  void _closeSearchIfOpen() {
    if (_open) _closeSearch();
  }

  void _closeSearch() {
    _focus.unfocus();
    _controller.clear();
    setState(() => _open = false);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final premium = isPremium(ref);
    final connections = ref.watch(connectionsProvider);
    // extendBody: the shell already adds the tab bar to the bottom padding.
    final bottomBar = MediaQuery.paddingOf(context).bottom;
    final query = _controller.text.trim().toLowerCase();
    final archived = ref.watch(chatArchiveProvider);
    final vouby = ref.watch(voubyProvider);
    ref.listen<AsyncValue<List<Connection>>>(connectionsProvider, (prev, next) {
      final list = next.value;
      if (list == null) return;
      _gone.clear();
      ref.read(chatArchiveProvider.notifier).reconcile(list);
    });
    // The badge counts archived chats with something unread, not every archived chat: an archived chat you have read
    // (Vouby after its 3-minute auto-archive, say) must not show a number with nothing new inside.
    final archivedCount =
        (connections.value ?? const <Connection>[]).where((x) => x.hasChat && archived.has(x.profile.id) && x.unread > 0).length +
        (vouby.hasNotices && archived.has(voubyId) && vouby.unread > 0 ? 1 : 0);

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: Column(
          children: [
            AnimatedSwitcher(
              duration: Motion.of(context, Motion.fast),
              child: _sel.active
                  ? SelectionHeader(
                      key: const ValueKey('selection'),
                      count: _sel.count,
                      onClose: _sel.clear,
                      archiveIcon: VIcons.archive,
                      archiveTooltip: 'Archive',
                      onArchive: _archiveSelected,
                      onDelete: _deleteSelected,
                      trashPulse: _trash,
                    )
                  : _Header(
                      key: const ValueKey('header'),
                      open: _open,
                      controller: _controller,
                      focus: _focus,
                      archiveCount: archivedCount,
                      onArchive: _openArchive,
                      onOpen: _openSearch,
                      onClose: _closeSearch,
                      onChanged: () => setState(() {}),
                    ),
            ),
            if (!premium && (connections.value?.isNotEmpty ?? false) && !_open)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
                child: Pressable(
                  scale: 0.98,
                  onTap: () => showPaywall(context, reason: PaywallReason.messaging),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(14, 12, 12, 12),
                    decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(18)),
                    child: Row(
                      children: [
                        Icon(PhosphorIconsFill.lockSimple, color: c.gold, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text('Messaging is part of Vouby Peek', style: t.labelMedium?.copyWith(color: c.ink)),
                        ),
                        Icon(PhosphorIconsBold.caretRight, color: c.gold, size: 16),
                      ],
                    ),
                  ),
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                color: c.accent,
                onRefresh: () => ref.refresh(connectionsProvider.future),
                child: connections.when(
                  skipLoadingOnReload: true,
                  loading: () => ChatListSkeleton(bottom: bottomBar),
                  error: (e, _) => ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    children: [SizedBox(height: 420, child: NoInternetView(onRetry: () => ref.invalidate(connectionsProvider)))],
                  ),
                  data: (all) {
                    if (query.isNotEmpty) return _Results(all: all, query: query, bottom: bottomBar);
                    final chats =
                        all.where((x) => x.hasChat && !archived.has(x.profile.id) && !_gone.contains(x.profile.id)).toList()
                          ..sort((a, b) => (b.lastAt ?? b.connectedAt).compareTo(a.lastAt ?? a.connectedAt));
                    final entries = <ChatEntry>[
                      if (vouby.hasNotices && !archived.has(voubyId) && !_gone.contains(voubyId)) const ChatEntry.vouby(),
                      for (final cn in chats) ChatEntry.person(cn),
                    ];
                    if (entries.isEmpty) return _Empty(bottom: bottomBar, anyone: all.isNotEmpty);
                    return ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: EdgeInsets.fromLTRB(16, 4, 16, bottomBar + 12),
                      children: [
                        ChatCard(
                          children: [
                            for (var i = 0; i < entries.length; i++)
                              ChatTile(
                                key: ValueKey(entries[i].key),
                                entry: entries[i],
                                showDivider: i > 0,
                                selection: _sel,
                                leave: _leave,
                                locked: !premium,
                                onOpen: () =>
                                    entries[i].isVouby ? _openVouby() : openChatWith(context, ref, entries[i].connection!),
                              ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                          child: Text(
                            'Only people you have messaged show here. Tap the search icon to find anyone else you follow.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, height: 1.45, color: c.muted),
                          ),
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// The title and a 48 px search icon at the right. Opening stretches the bar to the left over the title
/// (0.42 s); the field fades in and an × appears beside the icon.
class _Header extends StatelessWidget {
  const _Header({
    super.key,
    required this.archiveCount,
    required this.onArchive,
    required this.open,
    required this.controller,
    required this.focus,
    required this.onOpen,
    required this.onClose,
    required this.onChanged,
  });
  final int archiveCount;
  final VoidCallback onArchive;
  final bool open;
  final TextEditingController controller;
  final FocusNode focus;
  final VoidCallback onOpen;
  final VoidCallback onClose;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final dur = Motion.of(context, const Duration(milliseconds: 420));
    const curve = Curves.easeOutCubic;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
      child: SizedBox(
        height: 48,
        child: LayoutBuilder(
          builder: (context, box) => Stack(
            alignment: Alignment.centerRight,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: AnimatedSlide(
                  duration: dur,
                  curve: curve,
                  offset: open ? const Offset(-0.05, 0) : Offset.zero,
                  child: AnimatedOpacity(
                    duration: Motion.of(context, const Duration(milliseconds: 220)),
                    opacity: open ? 0 : 1,
                    child: Text('Chats', style: t.headlineMedium),
                  ),
                ),
              ),
              Positioned(
                right: 56,
                top: 0,
                bottom: 0,
                child: AnimatedOpacity(
                  duration: Motion.of(context, const Duration(milliseconds: 160)),
                  opacity: open ? 0 : 1,
                  child: IgnorePointer(
                    ignoring: open,
                    child: ArchiveButton(count: archiveCount, onTap: onArchive),
                  ),
                ),
              ),
              TapRegion(
                // A tap anywhere else closes the bar. Waits a moment so a tap on a result still lands first.
                onTapOutside: (_) {
                  if (open) Future<void>.delayed(const Duration(milliseconds: 180), onClose);
                },
                child: AnimatedContainer(
                  duration: dur,
                  curve: curve,
                  width: open ? box.maxWidth : 48,
                  height: 48,
                  clipBehavior: Clip.antiAlias,
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: open ? c.ink3 : c.hair),
                  ),
                  child: LayoutBuilder(
                    builder: (context, inner) {
                      final fieldWidth = (inner.maxWidth - 92).clamp(0.0, double.infinity);
                      return Stack(
                        children: [
                          Positioned(
                            left: 0,
                            top: 0,
                            bottom: 0,
                            width: fieldWidth,
                            child: AnimatedOpacity(
                              duration: Motion.of(context, const Duration(milliseconds: 220)),
                              opacity: open ? 1 : 0,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Padding(
                                  padding: const EdgeInsets.only(left: 18),
                                  child: TextField(
                                    textAlignVertical: TextAlignVertical.center,
                                    controller: controller,
                                    focusNode: focus,
                                    enabled: open,
                                    textInputAction: TextInputAction.search,
                                    style: TextStyle(fontSize: 16, color: c.ink),
                                    cursorColor: c.accent,
                                    decoration: InputDecoration(
                                      hintText: 'Search people you follow',
                                      hintStyle: TextStyle(color: c.muted),
                                      border: InputBorder.none,
                                      enabledBorder: InputBorder.none,
                                      focusedBorder: InputBorder.none,
                                      disabledBorder: InputBorder.none,
                                      filled: false,
                                      isDense: true,
                                      contentPadding: EdgeInsets.zero,
                                    ),
                                    onChanged: (_) => onChanged(),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 46,
                            top: 0,
                            bottom: 0,
                            width: 44,
                            child: AnimatedOpacity(
                              duration: Motion.of(context, const Duration(milliseconds: 220)),
                              opacity: open ? 1 : 0,
                              child: IgnorePointer(
                                ignoring: !open,
                                child: IconButton(
                                  onPressed: onClose,
                                  tooltip: 'Close search',
                                  icon: Icon(PhosphorIconsRegular.x, size: 18, color: c.muted),
                                ),
                              ),
                            ),
                          ),
                          Positioned(
                            right: 0,
                            top: 0,
                            bottom: 0,
                            width: 46,
                            child: IconButton(
                              onPressed: open ? () => focus.requestFocus() : onOpen,
                              tooltip: 'Search people you follow',
                              icon: Icon(Icons.search_rounded, size: 22, color: c.ink),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Results extends ConsumerWidget {
  const _Results({required this.all, required this.query, required this.bottom});
  final List<Connection> all;
  final String query;
  final double bottom;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final r = all
        .where((x) => x.profile.fullName.toLowerCase().contains(query) || x.profile.city.toLowerCase().contains(query))
        .toList();
    if (r.isEmpty) {
      return ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(32, 56, 32, 0),
            child: Column(
              children: [
                Icon(Icons.search_rounded, size: 34, color: c.muted),
                const SizedBox(height: 10),
                Text(
                  'No one named “$query” in your followers.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: c.muted, fontSize: 15),
                ),
              ],
            ),
          ),
        ],
      );
    }
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
      padding: EdgeInsets.fromLTRB(16, 0, 16, bottom + 12),
      children: [
        const SectionLabel('People you follow', padding: EdgeInsets.fromLTRB(2, 4, 2, 8)),
        Container(
          decoration: BoxDecoration(
            color: c.surface,
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: c.hair),
          ),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (var i = 0; i < r.length; i++) ...[
                if (i > 0) Divider(height: 1, indent: 78, color: c.line),
                PersonRow(connection: r[i], onTap: () => showPersonSheet(context, ref, r[i])),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

/// A person with their city and how you are connected ("Mutual", "Follows you", "You follow").
class PersonRow extends StatelessWidget {
  const PersonRow({super.key, required this.connection, required this.onTap, this.tag});
  final Connection connection;
  final VoidCallback onTap;

  /// Small label at the right; the relation ("Mutual", "Follows you", "You follow") when null.
  final String? tag;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final p = connection.profile;
    return Pressable(
      scale: 0.99,
      haptic: false,
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(14, 11, 14, 11),
        child: Row(
          children: [
            PeerAvatar(peerId: p.id, url: p.primaryPhoto, name: p.fullName, size: 52),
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
                  Text(
                    p.city,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 14.5, height: 20 / 14.5, color: c.muted),
                  ),
                ],
              ),
            ),
            if (tag != '')
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: c.hair),
                ),
                child: Text(tag ?? relationLabel(connection), style: TextStyle(fontSize: 12, color: c.muted)),
              ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty({required this.bottom, required this.anyone});
  final double bottom;
  final bool anyone;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(32, 80, 32, bottom),
          child: Column(
            children: [
              Icon(PhosphorIconsRegular.chatCircle, size: 44, color: c.muted),
              const SizedBox(height: 12),
              Text(anyone ? 'No chats yet' : 'No connections yet', style: t.titleLarge),
              const SizedBox(height: 6),
              Text(
                anyone
                    ? 'Tap the search icon to find someone you follow and say hi.'
                    : 'When you and someone follow each other, your chat appears here.',
                textAlign: TextAlign.center,
                style: t.bodyMedium?.copyWith(color: c.muted),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
