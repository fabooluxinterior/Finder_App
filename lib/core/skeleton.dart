import 'package:flutter/material.dart';

import 'theme.dart';

/// Pulsing grey shapes shown while something loads (or while the app checks the connection), in light and dark mode,
/// instead of an empty screen.
class SkeletonPulse extends StatefulWidget {
  const SkeletonPulse({super.key, required this.builder});
  final Widget Function(BuildContext context, Color bar) builder;

  @override
  State<SkeletonPulse> createState() => _SkeletonPulseState();
}

class _SkeletonPulseState extends State<SkeletonPulse> with SingleTickerProviderStateMixin {
  late final AnimationController _pulse = AnimationController(vsync: this, duration: const Duration(milliseconds: 1100))
    ..repeat(reverse: true);

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return AnimatedBuilder(
      animation: _pulse,
      builder: (ctx, _) => widget.builder(ctx, Color.lerp(c.hair, c.surface, _pulse.value * 0.7)!),
    );
  }
}

Widget _bar(Color color, double w, double h, [double r = 8]) => Container(
  width: w,
  height: h,
  decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(r)),
);

/// Chat-list shaped placeholder rows (round photo, name line, message line).
class ChatListSkeleton extends StatelessWidget {
  const ChatListSkeleton({super.key, this.rows = 6, this.bottom = 0});
  final int rows;
  final double bottom;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Semantics(
      label: 'Loading',
      child: SkeletonPulse(
        builder: (_, bar) => ListView(
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.fromLTRB(16, 4, 16, bottom + 12),
          children: [
            Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: c.hair),
              ),
              child: Column(
                children: [
                  for (var i = 0; i < rows; i++)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                      child: Row(
                        children: [
                          Container(
                            width: 52,
                            height: 52,
                            decoration: BoxDecoration(color: bar, shape: BoxShape.circle),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [_bar(bar, 120 + (i % 3) * 30, 14), const SizedBox(height: 10), _bar(bar, 200, 12, 6)],
                            ),
                          ),
                        ],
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

/// The whole app frame while it checks the connection: a title, cards and the tab bar.
class AppLoadingSkeleton extends StatelessWidget {
  const AppLoadingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Scaffold(
      body: SafeArea(
        child: Semantics(
          label: 'Loading',
          child: SkeletonPulse(
            builder: (_, bar) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(padding: const EdgeInsets.fromLTRB(20, 16, 20, 14), child: _bar(bar, 110, 28, 10)),
                Expanded(child: ChatListSkeleton(rows: 5)),
                Container(
                  height: 64,
                  margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  decoration: BoxDecoration(
                    color: c.surface,
                    borderRadius: BorderRadius.circular(32),
                    border: Border.all(color: c.hair),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [for (var i = 0; i < 4; i++) _bar(bar, 28, 28, 14)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// "No internet" message with a retry button, for pages that have nothing saved to show yet.
class NoInternetView extends StatelessWidget {
  const NoInternetView({super.key, this.onRetry});
  final VoidCallback? onRetry;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.wifi_off_rounded, size: 40, color: c.muted),
            const SizedBox(height: 12),
            Text('No internet connection', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              'Your saved chats open as soon as you have been online once.',
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 16),
              FilledButton(onPressed: onRetry, child: const Text('Try again')),
            ],
          ],
        ),
      ),
    );
  }
}
