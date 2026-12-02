import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/brand.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../providers.dart';

/// The words used for each choice (also shown as the subtitle of the Appearance row in Settings).
String themeModeLabel(ThemeMode m) => switch (m) {
  ThemeMode.light => 'Light',
  ThemeMode.dark => 'Dark',
  ThemeMode.system => 'System default',
};

/// Appearance: Light, Dark, or follow the phone. The choice applies at once and is remembered on this phone.
Future<void> showAppearanceSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  builder: (_) => const AppearanceSheet(),
);

class AppearanceSheet extends ConsumerWidget {
  const AppearanceSheet({super.key});

  static const _options = [
    (ThemeMode.light, 'Light', 'Always use the light look.'),
    (ThemeMode.dark, 'Dark', 'Always use the dark look.'),
    (ThemeMode.system, 'System default', 'Match your phone’s light or dark setting automatically.'),
  ];

  IconData _icon(ThemeMode m) => switch (m) {
    ThemeMode.light => Icons.wb_sunny_outlined,
    ThemeMode.dark => PhosphorIconsRegular.moonStars,
    ThemeMode.system => Icons.brightness_6_outlined,
  };

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final current = ref.watch(themeModeProvider);
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                margin: const EdgeInsets.only(top: 10, bottom: 14),
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(99)),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Appearance',
                    style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, letterSpacing: -0.4, color: c.ink),
                  ),
                  const SizedBox(height: 4),
                  Text('Choose how Vouby looks on this phone.', style: TextStyle(fontSize: 15, height: 1.4, color: c.ink3)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              child: Column(
                children: [
                  for (final (mode, title, text) in _options)
                    Pressable(
                      scale: 0.98,
                      semanticLabel: '$title. $text${current == mode ? ' Selected.' : ''}',
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ref.read(themeModeProvider.notifier).set(mode);
                      },
                      child: Container(
                        key: ValueKey('theme-${mode.name}'),
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                        decoration: BoxDecoration(
                          color: current == mode ? c.accentSoft : c.paper,
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(color: current == mode ? c.accent : c.hair),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 40,
                              height: 40,
                              decoration: BoxDecoration(
                                color: c.surface,
                                shape: BoxShape.circle,
                                border: Border.all(color: c.hair),
                              ),
                              child: Icon(_icon(mode), size: 20, color: current == mode ? c.accent : c.ink2),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    title,
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, color: c.ink),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(text, style: TextStyle(fontSize: 13.5, height: 1.35, color: c.muted)),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            if (current == mode) VIcon(VIcons.done, size: 20, color: c.accent, stroke: 2.4),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
