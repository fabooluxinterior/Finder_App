import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../../core/theme.dart';
import '../../models/call_log.dart';

/// One finished voice call in the chat, WhatsApp style: outgoing on the right, incoming on the left. The whole bubble is
/// a button that calls the person again. Voice only.
class CallLogBubble extends StatelessWidget {
  const CallLogBubble({super.key, required this.call, required this.onTap});
  final CallLog call;

  /// Starts a new voice call to the same person.
  final VoidCallback onTap;

  static const double width = 250;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final dark = c.paper.computeLuminance() < 0.5;
    final out = call.outgoing;
    final status = call.status;
    final hot = call.missedIncoming || (!out && status == CallLogStatus.declined);
    final bubble = out ? c.sentBubble : c.surface;
    // A slightly deeper disc than the bubble for neutral calls; the accent tint for calls the person did not take.
    final neutralDisc = Color.lerp(c.sentBubble, Colors.black, dark ? 0.3 : 0.08)!;
    final discColor = hot ? c.accentSoft : neutralDisc;
    final discInk = hot ? c.accent : c.ink;

    final (IconData arrow, Color arrowInk, String text) = switch (status) {
      CallLogStatus.answered => (
        out ? Icons.north_east_rounded : Icons.south_west_rounded,
        c.ok,
        formatCallDuration(call.duration ?? Duration.zero),
      ),
      CallLogStatus.noAnswer => (Icons.north_east_rounded, c.ink3, 'No answer'),
      CallLogStatus.cancelled => (Icons.north_east_rounded, c.ink3, 'Cancelled'),
      CallLogStatus.declined => (Icons.close_rounded, c.accent, 'Declined'),
      CallLogStatus.missed => (Icons.call_missed_rounded, c.accent, 'Tap to call back'),
    };
    final title = call.missedIncoming ? 'Missed voice call' : 'Voice call';
    final again = out ? 'Call again' : 'Call back';
    final spoken = switch (status) {
      CallLogStatus.answered => 'Voice call, ${spokenCallDuration(call.duration ?? Duration.zero)}. $again',
      CallLogStatus.noAnswer => 'Voice call, no answer. $again',
      CallLogStatus.cancelled => 'Voice call, cancelled. $again',
      CallLogStatus.declined => 'Voice call, declined. $again',
      CallLogStatus.missed => 'Missed voice call. $again',
    };
    final radius = BorderRadius.only(
      topLeft: const Radius.circular(16),
      topRight: const Radius.circular(16),
      bottomLeft: Radius.circular(out ? 16 : 4),
      bottomRight: Radius.circular(out ? 4 : 16),
    );

    return Align(
      alignment: out ? Alignment.centerRight : Alignment.centerLeft,
      child: Semantics(
        button: true,
        label: spoken,
        excludeSemantics: true,
        child: Material(
          color: bubble,
          borderRadius: radius,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onTap,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 44),
              child: SizedBox(
                width: width,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 10, 12, 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(color: discColor, shape: BoxShape.circle),
                        child: Icon(Icons.call_outlined, size: 20, color: discInk),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, height: 20 / 15, fontWeight: FontWeight.w600, color: c.ink),
                            ),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(arrow, size: 14, color: arrowInk),
                                const SizedBox(width: 4),
                                Flexible(
                                  child: Text(
                                    text,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(fontSize: 13, height: 18 / 13, color: c.ink3),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Align(
                        alignment: Alignment.bottomRight,
                        heightFactor: 1.55,
                        child: Text(
                          DateFormat('h:mm a').format(call.createdAt),
                          style: TextStyle(fontSize: 11, height: 1, color: c.ink3),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
