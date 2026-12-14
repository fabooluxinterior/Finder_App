class AppException implements Exception {
  const AppException(this.code, this.message);

  final AppErrorCode code;
  final String message;

  @override
  String toString() => message;
}

enum AppErrorCode {
  subscriptionRequired,
  planRequired,
  limitReached,
  notConnected,
  contactInfo,
  rateLimited,
  mfaRequired,
  deviceLimit,
  underage,
  dobLocked,
  dobRequired,
  verificationPending,
  imageRejected,
  onboardingIncomplete,
  invalidInput,
  photoSlotsFull,
  photoMinimum,
  accountRestricted,
  encryption,
  network,
  unknown,
}

/// Text safe to show to a person: the app's own messages as they are, and a plain sentence for anything else (so code,
/// class names or web addresses from an unexpected error never reach the screen).
String friendlyError(Object e) {
  if (e is AppException) return e.message;
  return 'Something went wrong. Check your connection and try again.';
}
