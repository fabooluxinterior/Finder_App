/// Photo upload rules the person sees, and the exact wording for each refusal. The server answers with a short
/// code only; nothing about scanners, providers or internals ever reaches the screen.
class UploadRules {
  static const maxBytes = 5 * 1024 * 1024;
  static const title = 'Profile Photo Requirements';
  static const requirements = <String>[
    'JPG, PNG and WebP images are supported. Photos are converted to WebP.',
    'Maximum file size: 5 MB.',
    'No nudity or sexually explicit content.',
    'No offensive or prohibited imagery.',
    'Upload a clear and appropriate profile picture.',
  ];

  /// Shown one after another while the server works (it runs these checks in one request).
  static const stages = <String>[
    'Uploading...',
    'Validating image...',
    'Checking image safety...',
    'Scanning for security threats...',
  ];
  static const approved = 'Image approved.';
}

enum UploadRejection {
  unsupportedFormat('Unsupported image format. Only JPG, PNG and WebP images are supported.'),
  tooLarge('Image exceeds the maximum file size of 5 MB.'),
  invalidImage('Invalid or corrupted image.'),
  securityThreat('Potential security threat detected.'),
  explicitContent(
    'Your profile picture contains content that does not meet our community guidelines. '
    'Please upload an appropriate image.',
  ),
  manualReview('Image requires manual review.');

  const UploadRejection(this.message);
  final String message;

  String get title => this == manualReview ? 'Image In Review' : 'Image Not Allowed';

  /// The server's short code (`unsupported_format`, `too_large`, ...) to the reason; null for anything else.
  static UploadRejection? fromCode(String? code) => switch (code) {
    'unsupported_format' => unsupportedFormat,
    'too_large' => tooLarge,
    'invalid_image' => invalidImage,
    'security_threat' => securityThreat,
    'explicit_content' => explicitContent,
    _ => null,
  };
}
