import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../chats/chat_list_kit.dart';
import '../../models/support.dart';
import '../../providers.dart';
import '../help/my_tickets_screen.dart';
import '../help/ticket_detail_screen.dart';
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
    final lastTicket = notices.where((n) => n.kind == VoubyKind.ticket).lastOrNull;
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
        n.kind == VoubyKind.ticket
            ? _TicketBubble(notice: n)
            : bc != null
            ? VoubyBroadcastCard(
                broadcast: bc,
                onLink: (b) async {
                  final opened = await openBroadcastLink(b.linkUrl);
                  if (opened) _ctl.markClicked(b.id);
                },
              )
            : _NoticeCard(notice: n),
      );
      if (n.kind == VoubyKind.ticket && n == lastTicket) items.add(_TicketChips(ticketNo: ticketNoOf(n.title)));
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

/// A support update as a normal chat bubble: what happened, the text, the time.
class _TicketBubble extends StatelessWidget {
  const _TicketBubble({required this.notice});
  final VoubyNotice notice;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * 0.82),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 8),
        decoration: BoxDecoration(
          color: c.surface,
          border: Border.all(color: c.hair),
          borderRadius: const BorderRadius.only(
            topLeft: Radius.circular(20),
            topRight: Radius.circular(20),
            bottomRight: Radius.circular(20),
            bottomLeft: Radius.circular(6),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              notice.title,
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.accentText),
            ),
            const SizedBox(height: 3),
            Text(notice.body, style: TextStyle(fontSize: 15.5, height: 1.4, color: c.ink)),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerRight,
              child: Text(DateFormat('h:mm a').format(notice.at), style: TextStyle(fontSize: 11.5, color: c.muted)),
            ),
          ],
        ),
      ),
    );
  }
}

/// Under the latest support update: jump to that request, or to the list of requests.
class _TicketChips extends ConsumerWidget {
  const _TicketChips({required this.ticketNo});
  final String? ticketNo;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    Widget chip(String label, bool primary, VoidCallback onTap) => InkWell(
      borderRadius: BorderRadius.circular(99),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
        decoration: BoxDecoration(
          color: primary ? c.accent : c.surface,
          borderRadius: BorderRadius.circular(99),
          border: Border.all(color: primary ? c.accent : c.hair),
        ),
        child: Text(
          label,
          style: TextStyle(fontSize: 15, fontWeight: FontWeight.w500, color: primary ? c.paper : c.ink),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(0, 10, 0, 8),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          if (ticketNo != null)
            chip('Open request', true, () async {
              final nav = Navigator.of(context);
              final list = await ref.read(backendProvider).myTickets().catchError((_) => <SupportTicket>[]);
              final t = list.where((t) => t.ticketNo == ticketNo).firstOrNull;
              nav.push(
                MaterialPageRoute<void>(builder: (_) => t == null ? const MyTicketsScreen() : TicketDetailScreen(ticket: t)),
              );
            }),
          chip(
            'All my requests',
            ticketNo == null,
            () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const MyTicketsScreen())),
          ),
        ],
      ),
    );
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
      VoubyKind.ticket => (PhosphorIconsRegular.lifebuoy, c.accentText), // shown as a bubble, see _TicketBubble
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
            const SizedBox(height: 8),
            Text(DateFormat('h:mm a').format(notice.at), style: TextStyle(fontSize: 12, color: c.muted)),
          ],
        ),
      ),
    );
  }
}
