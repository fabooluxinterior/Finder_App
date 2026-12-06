import 'package:finder_app/models/message.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('a message written offline keeps its clock through the phone vault', () {
    final m = ChatMessage(
      id: 'pending:abc',
      senderId: 'me',
      receiverId: 'you',
      content: 'hi',
      isRead: false,
      createdAt: DateTime(2026, 12, 6, 10),
      pending: true,
    );
    final back = ChatMessage.fromJson(m.toJson());
    expect(back.pending, isTrue);
    expect(back.receipt, ReceiptStatus.pending);
  });

  test('a normal message is not pending', () {
    final m = ChatMessage(id: '1', senderId: 'me', receiverId: 'you', content: 'hi', isRead: false, createdAt: DateTime(2026));
    expect(ChatMessage.fromJson(m.toJson()).pending, isFalse);
    expect(m.receipt, ReceiptStatus.sent);
  });
}
