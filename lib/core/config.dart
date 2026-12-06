/// Build-time configuration, supplied with --dart-define.
///
/// Demo mode (seeded profiles, simulated replies, mock billing) is compiled
/// in only with --dart-define=DEMO=true. Being a const, the demo backend and
/// sample data are tree-shaken out of every other build.
class AppConfig {
  static const supabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const supabaseAnonKey = String.fromEnvironment('SUPABASE_ANON_KEY');
  static const revenueCatAndroidKey = String.fromEnvironment('REVENUECAT_ANDROID_KEY');

  // Firebase (phone popups). Public identifiers only; the sending key is a server secret.
  static const firebaseApiKey = String.fromEnvironment('FIREBASE_API_KEY');
  static const firebaseAppId = String.fromEnvironment('FIREBASE_APP_ID');
  static const firebaseSenderId = String.fromEnvironment('FIREBASE_SENDER_ID');
  static const firebaseProjectId = String.fromEnvironment('FIREBASE_PROJECT_ID');
  static bool get pushConfigured =>
      firebaseApiKey.isNotEmpty && firebaseAppId.isNotEmpty && firebaseSenderId.isNotEmpty && firebaseProjectId.isNotEmpty;

  static const isDemo = bool.fromEnvironment('DEMO');

  /// Public Instagram handle without the @ (--dart-define=INSTAGRAM_HANDLE). The Follow row in You is hidden if set empty.
  static const instagramHandle = String.fromEnvironment('INSTAGRAM_HANDLE', defaultValue: 'vouby.app');
  static Uri? get instagramUri => instagramHandle.isEmpty ? null : Uri.https('www.instagram.com', '/$instagramHandle/');

  /// The CI run number the app was built from (--dart-define=BUILD_NUMBER). It
  /// is also the Android version code, so newer builds install over older ones.
  /// 0 for local builds: the "update available" check is off then.
  static const buildNumber = int.fromEnvironment('BUILD_NUMBER');

  /// Where new builds are published (GitHub Releases, public download).
  static const updateRepo = 'fabooluxinterior/Finder_App';
  static bool get isConfigured => supabaseUrl.isNotEmpty && supabaseAnonKey.isNotEmpty;

  /// Bump when the Terms, Privacy Policy or Community Guidelines change
  /// materially; users who accepted an older version must re-consent.
  static const policyVersion = '2026-12-05';
  static const minimumAge = 18;

  static const productId = 'fast_track_79_monthly';
  static const entitlementId = 'fast_track';

  static const passHideDays = 7;
  static const voiceMaxSeconds = 45;
  // Clear speech: 64 kbps / 44.1 kHz mono AAC is about 360 KB for the full 45 s (bucket cap 512 KB).
  static const voiceBitRate = 64000;
  static const voiceSampleRate = 44100;

  /// Messages a sender writes into a thread before contact-info filtering relaxes.
  static const sanitizedOpeningMessages = 5;

  static const keralaCities = [
    'Kochi',
    'Thiruvananthapuram',
    'Kozhikode',
    'Thrissur',
    'Kannur',
    'Kollam',
    'Alappuzha',
    'Kottayam',
    'Palakkad',
    'Malappuram',
  ];
}
