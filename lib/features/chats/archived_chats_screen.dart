import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/brand.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/follow_request.dart';
import '../../providers.dart';
import '../notices/vouby_notices.dart';
import '../notices/vouby_screen.dart';
import 'chat_archive.dart';
import 'chat_list_kit.dart';
import 'person_sheet.dart';

/// Archived chats: the same rows as Chats. Long press to select; then move back to Chats or delete.
class ArchivedChatsScreen extends ConsumerStatefulWidget {
  const ArchivedChatsScreen({super.key});

  @override
  ConsumerState<ArchivedChatsScreen> createState() => _ArchivedChatsScreenState();
}

class _ArchivedChatsScreenState extends ConsumerState<ArchivedChatsScreen> {
  final _sel = ChatSelection();
  final _leave = ChatLeave();
  final _trash = PulseController();
  final Set<String> _gone = {};

  @override
  void initState() {
    super.initState();
    _sel.addListener(_onSel);
  }

  void _onSel() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _sel
      ..removeListener(_onSel)
      ..dispose();
    _leave.dispose();
    super.dispose();
  }

  bool get _reduce => MediaQuery.maybeDisableAnimationsOf(context) ?? false;
  String _what(Set<String> ids) => ids.length > 1 ? '${ids.length} chats' : (ids.first == voubyId ? 'Vouby' : 'Chat');

  Future<void> _unarchive() async {
    final ids = _sel.ids;
    if (ids.isEmpty || _leave.running) return;
    // Unarchive slides the other way, toward the Chats tab.
    await _leave.run(ids, toRight: false, onTarget: ChatPulses.chatsTab.fire, reduceMotion: _reduce);
    if (!mounted) return;
    ref.read(chatArchiveProvider.notifier).unarchive(ids);
    _sel.clear();
    _leave.reset();
    showSnack(context, '${_what(ids)} moved back to Chats', icon: Icons.unarchive_outlined);
  }

  Future<void> _delete() async {
    final ids = _sel.ids;
    if (ids.isEmpty || _leave.running) return;
    if (!await confirmDeleteChats(context, ids.length) || !mounted) return;
    await _leave.run(ids, toRight: true, onTarget: () => _trash.fire(wiggle: true), reduceMotion: _reduce);
    if (!mounted) return;
    final ok = await deleteChats(ref, ids);
    if (!mounted) return;
    if (ok) _gone.addAll(ids);
    _sel.clear();
    _leave.reset();
    showSnack(context, ok ? '${_what(ids)} deleted' : 'Could not delete. Try again.', icon: PhosphorIconsRegular.trash);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final archived = ref.watch(chatArchiveProvider);
    final vouby = ref.watch(voubyProvider);
    final connections = ref.watch(connectionsProvider);
    ref.listen<AsyncValue<List<Connection>>>(connectionsProvider, (prev, next) {
      if (next.value != null) _gone.clear();
    });
    final entries = <ChatEntry>[
      if (vouby.hasNotices && archived.has(voubyId) && !_gone.contains(voubyId)) const ChatEntry.vouby(),
      for (final cn in connections.value ?? const <Connection>[])
        if (cn.hasChat && archived.has(cn.profile.id) && !_gone.contains(cn.profile.id)) ChatEntry.person(cn),
    ];
    final premium = isPremium(ref);
    final bottom = MediaQuery.paddingOf(context).bottom;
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
                      archiveIcon: VIcons.unarchive,
                      archiveTooltip: 'Move back to Chats',
                      onArchive: _unarchive,
                      onDelete: _delete,
                      trashPulse: _trash,
                    )
                  : Padding(
                      key: const ValueKey('header'),
                      padding: const EdgeInsets.fromLTRB(4, 16, 16, 12),
                      child: SizedBox(
                        height: 48,
                        child: Row(
                          children: [
                            IconButton(
                              onPressed: () => Navigator.of(context).maybePop(),
                              tooltip: 'Back',
                              icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.ink),
                            ),
                            Text('Archived chats', style: t.titleLarge?.copyWith(fontSize: 22, fontWeight: FontWeight.w700)),
                          ],
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: entries.isEmpty
                  ? ListView(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(32, 90, 32, 0),
                          child: Column(
                            children: [
                              VIcon(VIcons.archive, size: 40, color: c.muted),
                              const SizedBox(height: 14),
                              Text('Nothing archived', style: t.titleLarge),
                              const SizedBox(height: 6),
                              Text(
                                'Long press a chat in Chats to archive it. Archived chats show up here.',
                                textAlign: TextAlign.center,
                                style: t.bodyMedium?.copyWith(color: c.muted),
                              ),
                            ],
                          ),
                        ),
                      ],
                    )
                  : ListView(
                      padding: EdgeInsets.fromLTRB(16, 4, 16, bottom + 12),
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
                                onOpen: () {
                                  final e = entries[i];
                                  if (e.isVouby) {
                                    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const VoubyScreen()));
                                  } else {
                                    openChatWith(context, ref, e.connection!);
                                  }
                                },
                              ),
                          ],
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                          child: Text(
                            _sel.active ? '' : 'Long press a chat to move it back to Chats or delete it. A chat comes back by itself when it gets a new message.',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 13, height: 1.45, color: c.muted),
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
