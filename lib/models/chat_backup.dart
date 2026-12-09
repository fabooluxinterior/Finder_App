/// What the server knows about a person's chat backup: when, how big, how many chats. Never the content.
class ChatBackupInfo {
  const ChatBackupInfo({required this.updatedAt, required this.bytes, required this.chats});
  final DateTime updatedAt;
  final int bytes;
  final int chats;

  factory ChatBackupInfo.fromRow(Map<String, dynamic> m) => ChatBackupInfo(
    updatedAt: DateTime.parse('${m['updated_at']}').toLocal(),
    bytes: (m['bytes'] as num?)?.toInt() ?? 0,
    chats: (m['chats'] as num?)?.toInt() ?? 0,
  );
}
