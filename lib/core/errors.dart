import 'upload_messages.dart';

class AppException implements Exception {
  const AppException(this.code, this.message, {this.reason});

  final AppErrorCode code;
  final String message;

  /// Why a photo was refused, when [code] is [AppErrorCode.imageRejected].
  final UploadRejection? reason;

  @override
  String toString() => message;
}

enum AppErrorCode {
  subscriptionRequired,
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
  accountRestricted,
  encryption,
  network,
  unknown,
}
