import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'core/offline_gate.dart';
import 'core/skeleton.dart';
import 'core/brand.dart';
import 'core/theme.dart';
import 'features/auth/add_email_screen.dart';
import 'features/auth/auth_screen.dart';
import 'features/home/home_shell.dart';
import 'features/legal/consent.dart';
import 'features/onboarding/dob.dart';
import 'features/onboarding/onboarding_flow.dart';
import 'features/security/mfa_screens.dart';
import 'providers.dart';

class FinderApp extends ConsumerWidget {
  const FinderApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final mode = ref.watch(themeModeProvider);
    return MaterialApp(
      title: 'Vouby',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      themeMode: mode,
      scrollBehavior: const _SmoothScroll(),
      // Status-bar and navigation-bar icons follow the look that is on screen (dark icons on light, light icons on dark).
      builder: (context, child) {
        final light = Theme.of(context).brightness == Brightness.light;
        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            systemNavigationBarColor: Colors.transparent,
            statusBarIconBrightness: light ? Brightness.dark : Brightness.light,
            statusBarBrightness: light ? Brightness.light : Brightness.dark,
            systemNavigationBarIconBrightness: light ? Brightness.dark : Brightness.light,
          ),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const _Intro(child: _AuthGate()),
    );
  }
}

/// Every list and page scrolls with the same soft, springy feel on all phones (momentum, gentle
/// overscroll bounce, no stretch glow), and can also be dragged with a mouse or trackpad.
class _SmoothScroll extends MaterialScrollBehavior {
  const _SmoothScroll();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) => const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics());

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.stylus,
    PointerDeviceKind.trackpad,
  };

  @override
  Widget buildOverscrollIndicator(BuildContext context, Widget child, ScrollableDetails details) => child;
}

class _AuthGate extends ConsumerStatefulWidget {
  const _AuthGate();

  @override
  ConsumerState<_AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends ConsumerState<_AuthGate> {
  /// The account whose Home is already on screen. A later refresh of a start-up check (resume, no internet) never takes
  /// the person back to a blank page.
  String? _home;

  @override
  Widget build(BuildContext context) {
    final uid = ref.watch(authUserProvider);
    return uid.when(
      skipError: true,
      loading: () => const _Splash(),
      error: (e, _) => const AppLoadingSkeleton(),
      data: (id) {
        if (id == null) {
          _home = null;
          return const AuthScreen();
        }
        if (_home == id) {
          final m = ref.watch(mfaStateProvider).value;
          final consent = ref.watch(consentOkProvider).value;
          final p = ref.watch(myProfileProvider).value;
          final blocked = (m?.needsChallenge ?? false) || consent == false || (p != null && !p.isOnboarded);
          if (!blocked) return const HomeShell();
        }
        // Accounts with two-step verification must complete it first.
        Widget wait([Object? err, VoidCallback? retry]) => GateWaiting(
          uid: id,
          error: err,
          onRetry: retry,
          open: () {
            _home = id;
            return const HomeShell();
          },
        );
        final mfa = ref.watch(mfaStateProvider);
        if (mfa.hasError && !mfa.hasValue) return wait(mfa.error, () => ref.invalidate(mfaStateProvider));
        if (mfa.isLoading) return wait();
        final m = mfa.value;
        if (m != null && m.needsChallenge) return MfaChallengeScreen(factorId: m.verifiedFactorIds.first);
        // Current policies must be accepted (recorded after sign-up consent).
        final consent = ref.watch(consentOkProvider);
        if (consent.hasError && !consent.hasValue) return wait(consent.error, () => ref.invalidate(consentOkProvider));
        if (consent.isLoading && !consent.hasValue) return wait();
        if (consent.value != true) return const ReConsentScreen();
        final profile = ref.watch(myProfileProvider);
        return profile.when(
          loading: () => wait(),
          error: (e, _) => wait(e, () => ref.invalidate(myProfileProvider)),
          data: (p) {
            // First run (or an unfinished setup): the 7-stage wizard, resumed
            // at the saved stage. The server decides when it's complete.
            if (p == null || !p.isOnboarded) {
              // Sign-up is by mobile number; the email (for notifications only,
              // not verified) is collected right after, before setup. Existing
              // accounts are never blocked for it (they get the optional "small
              // update" prompt instead).
              final email = ref.watch(contactEmailProvider);
              if (email.isLoading && !email.hasValue) return const _Splash();
              if ((email.value ?? '').isEmpty) return const AddEmailScreen(inSetup: true);
              return OnboardingFlow(key: ValueKey(p?.id), profile: p);
            }
            // Accounts created before DOBs were required must add one once.
            final dob = ref.watch(hasDobProvider);
            if (dob.hasError && !dob.hasValue) return wait(dob.error, () => ref.invalidate(hasDobProvider));
            if (dob.isLoading && !dob.hasValue) return wait();
            if (dob.value == false) return const DobRequiredScreen();
            OfflineGate.remember(ref, id);
            _home = id;
            return const HomeShell();
          },
        );
      },
    );
  }
}

class _Splash extends StatelessWidget {
  const _Splash();

  @override
  Widget build(BuildContext context) => const Scaffold(body: SizedBox.shrink());
}

/// Plays the Vouby opening animation once per launch over whatever the gate
/// resolves to underneath, then fades it away.
class _Intro extends StatefulWidget {
  const _Intro({required this.child});
  final Widget child;

  @override
  State<_Intro> createState() => _IntroState();
}

class _IntroState extends State<_Intro> {
  bool _done = false;
  bool _gone = false;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Stack(
      children: [
        widget.child,
        if (!_gone)
          IgnorePointer(
            ignoring: _done,
            child: AnimatedOpacity(
              opacity: _done ? 0 : 1,
              duration: Motion.of(context, const Duration(milliseconds: 260)),
              curve: Motion.easeOut,
              onEnd: () => setState(() => _gone = true),
              child: Scaffold(
                backgroundColor: c.paper,
                body: SafeArea(
                  child: Column(
                    children: [
                      Expanded(
                        child: Center(
                          child: VoubySplash(
                            onDone: () => Future.delayed(const Duration(milliseconds: 250), () {
                              if (mounted) setState(() => _done = true);
                            }),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.only(bottom: 40),
                        child: Text(
                          'Real people, real conversations.',
                          style: TextStyle(fontSize: 15, height: 22 / 15, color: c.ink.withValues(alpha: 0.85)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
