/// A voice call as the server reports it (who rings whom is decided by the database).
class VoiceCall {
  const VoiceCall({required this.id, required this.callerId, required this.callerName, required this.state});
  final String id;
  final String callerId;
  final String callerName;

  /// ringing, accepted, declined, cancelled, missed or ended.
  final String state;

  bool get live => state == 'ringing' || state == 'accepted';
}

/// What the audio service needs to join one call's room (token issued by the server for this call only).
class CallCredentials {
  const CallCredentials({required this.appId, required this.userId, required this.roomId, required this.token});
  final int appId;
  final String userId;
  final String roomId;
  final String token;
}
