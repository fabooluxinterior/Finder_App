import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../chats/chat_list_kit.dart';
import '../help/my_tickets_screen.dart';
import '../security/security_center_screen.dart';
import 'vouby_broadcast_card.dart';
import 'vouby_notices.dart';

/// The Vouby thread: one-way notices about this account (backups, the recovery PIN, new devices). Nothing to type.
class VoubyScreen extends ConsumerStatefulWidget {
  const VoubyScreen({super.key});

  @override
  ConsumerState<VoubyScreen> createState() => _VoubyScreenState();
}

class _VoubyScreenState extends ConsumerState<VoubyScreen> {
  late final VoubyController _ctl;

  @override
  void initState() {
    super.initState();
    _ctl = ref.read(voubyProvider.notifier);
    Future.microtask(_ctl.openThread);
  }

  @override
  void dispose() {
    // Leaving the thread starts the 3 minutes after which Vouby moves to the archive.
    Future.microtask(_ctl.closeThread);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final notices = ref.watch(voubyProvider).notices;
    final items = <Widget>[];
    String? lastDay;
    for (final n in notices) {
      final day = _day(n.at);
      if (day != lastDay) {
        lastDay = day;
        items.add(
          Padding(
            padding: const EdgeInsets.only(top: 6, bottom: 4),
            child: Center(
              child: Text(day, style: TextStyle(fontSize: 12, color: c.muted)),
            ),
          ),
        );
      }
      final bc = n.broadcast;
      items.add(
        bc != null
            ? VoubyBroadcastCard(
                broadcast: bc,
                onLink: (b) async {
                  final opened = await openBroadcastLink(b.linkUrl);
                  if (opened) _ctl.markClicked(b.id);
                },
              )
            : _NoticeCard(notice: n),
      );
    }
    return Scaffold(
      body: SafeArea(
        child: Column(
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(4, 4, 16, 8),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: c.line)),
              ),
              child: Row(
                children: [
                  IconButton(
                    onPressed: () => Navigator.of(context).maybePop(),
                    tooltip: 'Back',
                    icon: Icon(PhosphorIconsRegular.arrowLeft, color: c.ink),
                  ),
                  const VoubyAvatar(size: 44),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text('Vouby', style: t.titleMedium?.copyWith(fontWeight: FontWeight.w600)),
                            const SizedBox(width: 4),
                            const VerifiedBadge(size: 16),
                          ],
                        ),
                        Text(
                          'Account and security notices',
                          style: TextStyle(fontSize: 13, height: 18 / 13, color: c.muted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: notices.isEmpty
                  ? Center(
                      child: Text('No notices.', style: TextStyle(color: c.muted)),
                    )
                  : ListView(reverse: false, padding: const EdgeInsets.fromLTRB(16, 8, 16, 8), children: items),
            ),
            Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 14),
              height: 52,
              decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(26)),
              alignment: Alignment.center,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(PhosphorIconsFill.lockSimple, size: 16, color: c.muted),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'Vouby sends notices only. You can’t reply.',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 15, color: c.muted),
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

  static String _day(DateTime d) {
    final now = DateTime.now();
    final a = DateTime(now.year, now.month, now.day);
    final b = DateTime(d.year, d.month, d.day);
    final diff = a.difference(b).inDays;
    if (diff == 0) return 'Today';
    if (diff == 1) return 'Yesterday';
    return DateFormat('d MMM').format(d);
  }
}

class _NoticeCard extends StatelessWidget {
  const _NoticeCard({required this.notice});
  final VoubyNotice notice;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final (IconData icon, Color fg) = switch (notice.kind) {
      VoubyKind.backupSaved => (Icons.cloud_upload_outlined, const Color(0xFF2E7CF6)),
      VoubyKind.pinOn || VoubyKind.pinChanged => (PhosphorIconsRegular.shieldCheck, c.ok),
      VoubyKind.newDevice => (PhosphorIconsRegular.warningCircle, c.accentText),
      VoubyKind.welcome || VoubyKind.broadcast => (PhosphorIconsRegular.bell, c.ink2),
      VoubyKind.ticket => (PhosphorIconsRegular.lifebuoy, c.accentText),
    };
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
            Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(color: fg.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                  child: Icon(icon, size: 18, color: fg),
                ),
                const SizedBox(width: 10),
                Flexible(
                  child: Text(
                    notice.title,
                    style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, letterSpacing: -0.15, color: c.ink),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(notice.body, style: TextStyle(fontSize: 15, height: 1.4, color: c.ink2)),
            if (notice.kind == VoubyKind.newDevice) ...[
              const SizedBox(height: 12),
              PillButton(
                label: 'Review devices',
                dark: false,
                height: 44,
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SecurityCenterScreen())),
              ),
            ],
            if (notice.kind == VoubyKind.ticket) ...[
              const SizedBox(height: 12),
              PillButton(
                label: 'Open my support requests',
                dark: false,
                height: 44,
                onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyTicketsScreen())),
              ),
            ],
            const SizedBox(height: 8),
            Text(DateFormat('h:mm a').format(notice.at), style: TextStyle(fontSize: 12, color: c.muted)),
          ],
        ),
      ),
    );
  }
}
