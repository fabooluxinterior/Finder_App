/// How a finished voice call ended, from the point of view of the person looking at the chat.
enum CallLogStatus { answered, noAnswer, declined, cancelled, missed }

/// One finished voice call between the signed-in person and the person in the open chat. Voice only.
class CallLog {
  const CallLog({
    required this.id,
    required this.outgoing,
    required this.state,
    required this.createdAt,
    this.answeredAt,
    this.endedAt,
  });

  /// A row of `chat_calls` (id, caller_id, state, created_at, answered_at, ended_at).
  factory CallLog.fromRow(Map<String, dynamic> r, String me) => CallLog(
    id: r['id'] as String,
    outgoing: r['caller_id'] == me,
    state: (r['state'] as String?) ?? 'ended',
    createdAt: DateTime.parse(r['created_at'] as String).toLocal(),
    answeredAt: r['answered_at'] == null ? null : DateTime.parse(r['answered_at'] as String).toLocal(),
    endedAt: r['ended_at'] == null ? null : DateTime.parse(r['ended_at'] as String).toLocal(),
  );

  final String id;

  /// True when the signed-in person made the call (caller_id == me).
  final bool outgoing;

  /// ringing, accepted, declined, cancelled, missed or ended (the server's word).
  final String state;
  final DateTime createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;

  /// Talk time: only for a call that was answered and then ended.
  Duration? get duration {
    final a = answeredAt, e = endedAt;
    if (state != 'ended' || a == null || e == null) return null;
    final d = e.difference(a);
    return d.isNegative ? Duration.zero : d;
  }

  CallLogStatus get status {
    switch (state) {
      case 'ended' when answeredAt != null:
        return CallLogStatus.answered;
      case 'declined':
        return CallLogStatus.declined;
      case 'cancelled':
        // The caller hung up first: for the person who was called, that is a call they missed.
        return outgoing ? CallLogStatus.cancelled : CallLogStatus.missed;
      case 'missed':
      default:
        // Rang out (or ended without ever being answered).
        return outgoing ? CallLogStatus.noAnswer : CallLogStatus.missed;
    }
  }

  /// A call the signed-in person did not pick up: shown in the accent colour and counted as unread until the chat opens.
  bool get missedIncoming => !outgoing && status == CallLogStatus.missed;

  /// "Voice call · 4:32", "Missed voice call", … for the chats list.
  String get preview {
    switch (status) {
      case CallLogStatus.answered:
        return 'Voice call · ${formatCallDuration(duration ?? Duration.zero)}';
      case CallLogStatus.missed:
        return 'Missed voice call';
      case CallLogStatus.noAnswer:
        return 'Voice call · No answer';
      case CallLogStatus.declined:
        return 'Voice call · Declined';
      case CallLogStatus.cancelled:
        return 'Voice call · Cancelled';
    }
  }
}

/// m:ss under an hour, h:mm:ss from an hour: 0:05, 4:32, 59:59, 1:02:15.
String formatCallDuration(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String two(int n) => n.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(sec)}' : '$m:${two(sec)}';
}

/// The same duration in words for screen readers: "4 minutes 32 seconds".
String spokenCallDuration(Duration d) {
  final s = d.inSeconds < 0 ? 0 : d.inSeconds;
  final h = s ~/ 3600, m = (s % 3600) ~/ 60, sec = s % 60;
  String unit(int n, String w) => '$n $w${n == 1 ? '' : 's'}';
  final parts = [
    if (h > 0) unit(h, 'hour'),
    if (m > 0) unit(m, 'minute'),
    if (sec > 0 || (h == 0 && m == 0)) unit(sec, 'second'),
  ];
  return parts.join(' ');
}

/// What the chats list needs to know about the calls with one person.
class CallSummary {
  const CallSummary(this.last, this.missedUnread);

  /// The newest finished call.
  final CallLog last;

  /// Incoming calls that rang out on this phone since the chat was last opened.
  final int missedUnread;

  /// [calls] in any order; [seenAt] is when the chat was last opened on this phone (null: never).
  static CallSummary? of(Iterable<CallLog> calls, DateTime? seenAt) {
    CallLog? last;
    var missed = 0;
    for (final c in calls) {
      if (last == null || c.createdAt.isAfter(last.createdAt)) last = c;
      if (c.missedIncoming && (seenAt == null || c.createdAt.isAfter(seenAt))) missed++;
    }
    return last == null ? null : CallSummary(last, missed);
  }
}
