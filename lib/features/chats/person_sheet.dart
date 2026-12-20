import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'peer_avatar.dart';
import '../../models/follow_request.dart';
import '../../providers.dart';
import '../chat/chat_screen.dart';
import '../paywall/paywall_sheet.dart';
import '../profile/profile_detail_screen.dart';

/// Opens the chat with [c]; chatting needs Vouby Peek (or the free trial), so the paywall comes first when it doesn't.
Future<void> openChatWith(BuildContext context, WidgetRef ref, Connection c) =>
    _openChat(Navigator.of(context), ref.read(premiumProvider).value ?? false, c);

/// Takes the Navigator (not a widget context), so it still works when the screen that started it has gone away.
Future<void> _openChat(NavigatorState nav, bool premium, Connection c) async {
  if (!premium) {
    final ok = await showPaywall(nav.context, reason: PaywallReason.messaging);
    if (!ok || !nav.mounted) return;
  }
  nav.push(MaterialPageRoute(builder: (_) => ChatScreen(peer: c.profile)));
}

/// "View profile" or "Send a message" for someone you follow (or who follows you).
Future<void> showPersonSheet(BuildContext context, WidgetRef ref, Connection c) {
  final fc = context.fc;
  final p = c.profile;
  // Taken now: the list this was opened from can be closed (search ends when you tap elsewhere) while the sheet is open.
  final nav = Navigator.of(context);
  final container = ProviderScope.containerOf(context);
  return showModalBottomSheet<void>(
    context: context,
    backgroundColor: fc.surface,
    showDragHandle: true,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
    builder: (sheet) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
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
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: fc.ink),
                            ),
                          ),
                          if (p.isVerified) ...[const SizedBox(width: 6), const VerifiedBadge(size: 17)],
                        ],
                      ),
                      Text(p.city, style: TextStyle(fontSize: 14, color: fc.muted)),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            PillButton(
              label: 'View profile',
              dark: false,
              onTap: () {
                Navigator.pop(sheet);
                nav.push(MaterialPageRoute(builder: (_) => ProfileDetailScreen(profile: p)));
              },
            ),
            const SizedBox(height: 10),
            PillButton(
              label: c.hasChat ? 'Open chat' : 'Send a message',
              onTap: () {
                Navigator.pop(sheet);
                _openChat(nav, container.read(premiumProvider).value ?? false, c);
              },
            ),
          ],
        ),
      ),
    ),
  );
}

/// "Mutual", "Follows you" or "You follow": only ever shown to the person looking at their own lists.
String relationLabel(Connection c) => c.isMutual
    ? 'Mutual'
    : c.followsMe
    ? 'Follows you'
    : 'You follow';
