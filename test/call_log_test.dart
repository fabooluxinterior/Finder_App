import 'package:finder_app/models/call_log.dart';
import 'package:finder_app/models/follow_request.dart';
import 'package:finder_app/models/profile.dart';
import 'package:flutter_test/flutter_test.dart';

final _t = DateTime(2026, 12, 1, 12);

CallLog _call(String state, {required bool out, bool answered = false, int talk = 0, DateTime? at}) {
  final start = at ?? _t;
  return CallLog(
    id: 'c',
    outgoing: out,
    state: state,
    createdAt: start,
    answeredAt: answered ? start.add(const Duration(seconds: 5)) : null,
    endedAt: start.add(Duration(seconds: 5 + talk)),
  );
}

void main() {
  group('status mapping: every state x outgoing / incoming', () {
    test('ended + answered is answered on both sides', () {
      expect(_call('ended', out: true, answered: true, talk: 60).status, CallLogStatus.answered);
      expect(_call('ended', out: false, answered: true, talk: 60).status, CallLogStatus.answered);
    });

    test('ended without ever being answered follows the missed rule', () {
      expect(_call('ended', out: true).status, CallLogStatus.noAnswer);
      expect(_call('ended', out: false).status, CallLogStatus.missed);
    });

    test('missed: no answer for the caller, missed for the callee', () {
      expect(_call('missed', out: true).status, CallLogStatus.noAnswer);
      expect(_call('missed', out: false).status, CallLogStatus.missed);
    });

    test('declined is declined on both sides', () {
      expect(_call('declined', out: true).status, CallLogStatus.declined);
      expect(_call('declined', out: false).status, CallLogStatus.declined);
    });

    test('cancelled: cancelled for the caller, missed for the callee', () {
      expect(_call('cancelled', out: true).status, CallLogStatus.cancelled);
      expect(_call('cancelled', out: false).status, CallLogStatus.missed);
    });

    test('only an incoming missed call counts as missed-incoming', () {
      expect(_call('missed', out: false).missedIncoming, isTrue);
      expect(_call('cancelled', out: false).missedIncoming, isTrue);
      expect(_call('missed', out: true).missedIncoming, isFalse);
      expect(_call('declined', out: false).missedIncoming, isFalse);
      expect(_call('ended', out: false, answered: true, talk: 5).missedIncoming, isFalse);
    });
  });

  group('duration', () {
    test('talk time only for an answered call that ended', () {
      expect(_call('ended', out: true, answered: true, talk: 272).duration, const Duration(seconds: 272));
      expect(_call('ended', out: true).duration, isNull, reason: 'never answered');
      expect(_call('missed', out: true).duration, isNull);
      expect(_call('declined', out: false).duration, isNull);
    });

    test('an answered call still open has no duration yet', () {
      final c = CallLog(id: 'x', outgoing: true, state: 'accepted', createdAt: _t, answeredAt: _t);
      expect(c.duration, isNull);
    });
  });

  group('formatDuration', () {
    test('m:ss under an hour', () {
      expect(formatCallDuration(const Duration(seconds: 5)), '0:05');
      expect(formatCallDuration(const Duration(minutes: 4, seconds: 32)), '4:32');
      expect(formatCallDuration(const Duration(minutes: 59, seconds: 59)), '59:59');
    });

    test('h:mm:ss from an hour', () {
      expect(formatCallDuration(const Duration(hours: 1, minutes: 2, seconds: 15)), '1:02:15');
      expect(formatCallDuration(const Duration(hours: 1)), '1:00:00');
    });

    test('spoken for screen readers', () {
      expect(spokenCallDuration(const Duration(minutes: 4, seconds: 32)), '4 minutes 32 seconds');
      expect(spokenCallDuration(const Duration(minutes: 1, seconds: 1)), '1 minute 1 second');
      expect(spokenCallDuration(const Duration(hours: 1, minutes: 2, seconds: 15)), '1 hour 2 minutes 15 seconds');
    });
  });

  group('chats list', () {
    PublicProfile peer() =>
        const PublicProfile(id: 'p', fullName: 'Meera K', age: 25, city: 'Kochi', bio: '', primaryPhoto: null, isPremium: false);

    Connection conn({String? msg, DateTime? at, int unread = 0}) => Connection(
      profile: peer(),
      connectedAt: _t.subtract(const Duration(days: 9)),
      lastMessage: msg,
      lastAt: at,
      unread: unread,
    );

    test('a newer missed call becomes the preview, in the accent, and counts as unread', () {
      final missed = _call('missed', out: false, at: _t);
      final c = conn(msg: 'hello', at: _t.subtract(const Duration(hours: 1))).withCalls(CallSummary.of([missed], null));
      expect(c.lastMessage, '📞 Missed voice call');
      expect(c.lastIsMissedCall, isTrue);
      expect(c.unread, 1);
      expect(c.lastAt, _t);
    });

    test('an answered call shows its duration and adds no unread', () {
      final answered = _call('ended', out: false, answered: true, talk: 272, at: _t);
      final c = conn(msg: 'hello', at: _t.subtract(const Duration(hours: 1))).withCalls(CallSummary.of([answered], null));
      expect(c.lastMessage, 'Voice call · 4:32');
      expect(c.lastIsMissedCall, isFalse);
      expect(c.unread, 0);
    });

    test('a message newer than the call keeps the message preview, but a missed call is still unread', () {
      final missed = _call('missed', out: false, at: _t.subtract(const Duration(hours: 2)));
      final c = conn(msg: 'hello', at: _t, unread: 1).withCalls(CallSummary.of([missed], null));
      expect(c.lastMessage, 'hello');
      expect(c.lastIsMissedCall, isFalse);
      expect(c.unread, 2);
    });

    test('a missed call stops being unread once the chat was opened after it', () {
      final missed = _call('missed', out: false, at: _t);
      final seen = CallSummary.of([missed], _t.add(const Duration(minutes: 1)));
      expect(seen!.missedUnread, 0);
      expect(conn().withCalls(seen).unread, 0);
      expect(conn().withCalls(seen).lastMessage, '📞 Missed voice call', reason: 'still the latest thing in the chat');
    });

    test('a chat with only calls appears in the list', () {
      final c = conn().withCalls(CallSummary.of([_call('declined', out: true)], null));
      expect(c.hasChat, isTrue);
      expect(c.lastMessage, 'Voice call · Declined');
    });

    test('no calls changes nothing', () {
      final c = conn(msg: 'hi', at: _t, unread: 3);
      expect(identical(c.withCalls(null), c), isTrue);
    });
  });
}
