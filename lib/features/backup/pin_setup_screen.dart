import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import 'chat_backup_controller.dart';
import 'pin_pad.dart';

/// Chat backup → Set a recovery PIN: choose six digits, type them again, done. The PIN never leaves the phone.
class PinSetupScreen extends ConsumerStatefulWidget {
  const PinSetupScreen({super.key});

  @override
  ConsumerState<PinSetupScreen> createState() => _PinSetupScreenState();
}

enum _Stage { choose, again, saving, done, failed }

class _PinSetupScreenState extends ConsumerState<PinSetupScreen> {
  _Stage _stage = _Stage.choose;
  String _first = '';
  String? _note;
  int _round = 0;

  Future<bool> _entered(String pin) async {
    if (_stage == _Stage.choose) {
      setState(() {
        _first = pin;
        _stage = _Stage.again;
        _note = null;
        _round++;
      });
      return true;
    }
    if (pin != _first) {
      setState(() => _note = 'Those two did not match. Try again.');
      return false;
    }
    setState(() => _stage = _Stage.saving);
    final ok = await ref.read(chatBackupProvider.notifier).setPin(pin);
    if (mounted) setState(() => _stage = ok ? _Stage.done : _Stage.failed);
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('Recovery PIN')),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: switch (_stage) {
            _Stage.saving => const Center(child: CircularProgressIndicator()),
            _Stage.done => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 84,
                  height: 84,
                  decoration: BoxDecoration(color: c.ok.withValues(alpha: 0.14), shape: BoxShape.circle),
                  child: Icon(PhosphorIconsFill.checkCircle, size: 46, color: c.ok),
                ),
                const SizedBox(height: 24),
                Text('Your backup is locked with your PIN', style: t.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 10),
                Text(
                  'Keep the PIN safe. If you forget it and lose this phone, Vouby cannot open the backup for you.',
                  style: t.bodyMedium?.copyWith(color: c.muted),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),
                PillButton(label: 'Done', expand: false, onTap: () => Navigator.pop(context)),
              ],
            ),
            _Stage.failed => Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text('PIN saved, but the backup did not upload', style: t.headlineSmall, textAlign: TextAlign.center),
                const SizedBox(height: 8),
                Text(
                  'Check your connection, then tap Back up now in Chat backup.',
                  style: t.bodyMedium?.copyWith(color: c.muted, height: 1.45),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 28),
                PillButton(label: 'OK', expand: false, onTap: () => Navigator.pop(context)),
              ],
            ),
            _ => Column(
              children: [
                const SizedBox(height: 24),
                Text(_stage == _Stage.choose ? 'Choose a 6-digit PIN' : 'Type it again', style: t.titleLarge),
                const SizedBox(height: 8),
                Text(
                  _note ??
                      (_stage == _Stage.choose
                          ? 'You will type it after a reinstall to get your chats back. It is never sent to our server.'
                          : 'The same 6 digits to confirm.'),
                  style: t.bodyMedium?.copyWith(color: _note == null ? c.muted : c.accent),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 32),
                PinPad(key: ValueKey('$_stage$_round$_note'), onComplete: _entered),
              ],
            ),
          },
        ),
      ),
    );
  }
}

/// One-time question after the first backup.
Future<void> showPinPrompt(BuildContext context, WidgetRef ref) async {
  final c = context.fc;
  final t = Theme.of(context).textTheme;
  final go = await showModalBottomSheet<bool>(
    context: context,
    useSafeArea: true,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Protect your backup with a PIN', style: t.headlineSmall),
          const SizedBox(height: 10),
          Text(
            'Your chats are backed up. Without a PIN they cannot be opened after you reinstall the app. Set a 6-digit PIN now: '
            'it never leaves your phone.',
            style: t.bodyMedium?.copyWith(color: c.muted),
          ),
          const SizedBox(height: 24),
          PillButton(label: 'Set a PIN', onTap: () => Navigator.pop(ctx, true)),
          const SizedBox(height: 4),
          Center(
            child: TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Later')),
          ),
        ],
      ),
    ),
  );
  await ref.read(chatBackupProvider.notifier).pinAsked();
  if (go == true && context.mounted) {
    await Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PinSetupScreen()));
  }
}
