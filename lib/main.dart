import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'app.dart';
import 'core/feedback.dart';
import 'core/config.dart';
import 'core/screenshots.dart';
import 'core/verdict_store.dart';
import 'data/demo_backend.dart';
import 'data/local_notifier.dart';
import 'data/purchases_service.dart';
import 'data/push_service.dart';
import 'data/supabase_backend.dart';
import 'providers.dart';
import 'security/secure_kv.dart';
import 'security/secure_session_storage.dart';
import 'src/rust/frb_generated.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // A widget that fails to draw leaves empty space, never technical text.
  if (kReleaseMode) ErrorWidget.builder = (_) => const SizedBox.shrink();
  // One system-bar mode for every page, so nothing re-lays out when a page opens or closes.
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(statusBarColor: Colors.transparent, systemNavigationBarColor: Colors.transparent),
  );
  await ScreenshotPolicy.load();
  await Fx.instance.init();
  final savedTheme = await loadThemeMode();

  if (AppConfig.isDemo) {
    final demo = DemoBackend(persist: true);
    await demo.restore(); // stay signed in across restarts
    runApp(
      ProviderScope(
        overrides: [
          initialThemeModeProvider.overrideWithValue(savedTheme),
          backendProvider.overrideWithValue(demo),
          purchasesProvider.overrideWithValue(DemoPurchases(demo)),
          secureKvProvider.overrideWithValue(PlatformSecureKv()),
        ],
        child: const FinderApp(),
      ),
    );
    return;
  }

  if (!AppConfig.isConfigured) {
    runApp(const _NotConfiguredApp());
    return;
  }

  // Rust E2EE core (native library on mobile, WebAssembly on web).
  await RustLib.init();

  final kv = PlatformSecureKv();
  await Supabase.initialize(
    url: AppConfig.supabaseUrl,
    publishableKey: AppConfig.supabaseAnonKey,
    authOptions: FlutterAuthClientOptions(
      authFlowType: AuthFlowType.pkce,
      // Mobile: session tokens live in the Android Keystore / iOS Keychain.
      localStorage: kIsWeb ? null : SecureSessionStorage(kv),
    ),
    debug: false,
  );
  final backend = SupabaseBackend(Supabase.instance.client, kv: kv);
  final push = await FirebasePush.create();
  final local = await AndroidLocalNotifier.create();
  await VerdictStore.ensureLoaded(); // saved photo-check results are ready before the first chat opens
  runApp(
    ProviderScope(
      overrides: [
        initialThemeModeProvider.overrideWithValue(savedTheme),
        backendProvider.overrideWithValue(backend),
        secureKvProvider.overrideWithValue(kv),
        pushServiceProvider.overrideWithValue(push),
        localNotifierProvider.overrideWithValue(local),
        // Real Google Play billing once the build has a RevenueCat key; until then the
        // server's closed-testing demo payment (nothing is charged).
        purchasesProvider.overrideWithValue(
          AppConfig.revenueCatAndroidKey.isEmpty ? ServerDemoPurchases(backend) : RevenueCatPurchases(),
        ),
      ],
      child: const FinderApp(),
    ),
  );
}

/// Shown by a non-demo build that was compiled without Supabase keys.
class _NotConfiguredApp extends StatelessWidget {
  const _NotConfiguredApp();

  @override
  Widget build(BuildContext context) => const MaterialApp(
    debugShowCheckedModeBanner: false,
    home: Scaffold(
      body: Center(
        child: Padding(
          padding: EdgeInsets.all(32),
          child: Text(
            'This build has no server configuration.\n\n'
            'Build with --dart-define=SUPABASE_URL=… --dart-define=SUPABASE_ANON_KEY=…, '
            'or use the demo: --flavor demo --dart-define=DEMO=true',
            textAlign: TextAlign.center,
          ),
        ),
      ),
    ),
  );
}
