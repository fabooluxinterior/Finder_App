import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/chat_backup.dart';
import 'chat_backup_controller.dart';
import 'pin_pad.dart';
import 'pin_setup_screen.dart';

String backupWhen(DateTime t) {
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inHours < 1) return '${d.inMinutes} min ago';
  if (d.inDays < 1) return '${d.inHours} h ago';
  return '${t.day}/${t.month}/${t.year}';
}

String backupSummary(ChatBackupInfo? i) => i == null ? 'Off' : 'Last backup ${backupWhen(i.updatedAt)}';

/// You → Chat backup.
class ChatBackupScreen extends ConsumerWidget {
  const ChatBackupScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final st = ref.watch(chatBackupProvider);
    final ctl = ref.read(chatBackupProvider.notifier);
    final info = st.info;
    return Scaffold(
      appBar: AppBar(title: const Text('Chat backup')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          Text(
            'Keeps your chats safe if you reinstall the app or change phone. Your chats are locked on your phone before they are '
            'saved, so Vouby cannot read them.',
            style: t.bodyMedium?.copyWith(color: c.muted, height: 1.45),
          ),
          const SizedBox(height: 20),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: c.hair),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Back up automatically', style: t.titleMedium),
                      const SizedBox(height: 2),
                      Text('When you have new messages', style: t.bodySmall?.copyWith(color: c.muted)),
                    ],
                  ),
                ),
                Switch(value: st.enabled, onChanged: st.busy ? null : ctl.setEnabled),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: c.hair),
            ),
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      info == null ? PhosphorIconsFill.warningCircle : PhosphorIconsFill.checkCircle,
                      color: info == null ? c.muted : c.ok,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        info == null ? 'No backup yet' : 'Backed up ${backupWhen(info.updatedAt)}',
                        style: t.titleMedium,
                      ),
                    ),
                  ],
                ),
                if (info != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 6, left: 30),
                    child: Text(
                      '${info.chats} chat${info.chats == 1 ? '' : 's'} · ${(info.bytes / 1024).ceil()} KB',
                      style: t.bodySmall?.copyWith(color: c.muted),
                    ),
                  ),
                if (st.busy) ...[const SizedBox(height: 14), const LinearProgressIndicator()],
                if (st.message != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: Text(st.message!, style: t.bodySmall?.copyWith(color: c.muted)),
                  ),
                const SizedBox(height: 16),
                PillButton(
                  label: 'Back up now',
                  dark: false,
                  height: 48,
                  busy: st.busy,
                  onTap: st.busy ? null : () => ctl.backupNow(manual: true),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          if (!st.hasPin)
            Container(
              decoration: BoxDecoration(color: c.accentSoft, borderRadius: BorderRadius.circular(22)),
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Set a recovery PIN', style: t.titleMedium?.copyWith(color: c.accentText)),
                  const SizedBox(height: 6),
                  Text(
                    'Without a PIN your backup cannot be opened after you reinstall the app. The PIN is 6 digits you choose and it '
                    'never goes to our server.',
                    style: t.bodySmall?.copyWith(color: c.accentText, height: 1.4),
                  ),
                  const SizedBox(height: 16),
                  PillButton(
                    label: 'Set a recovery PIN',
                    height: 48,
                    onTap: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PinSetupScreen())),
                  ),
                ],
              ),
            )
          else
            Container(
              decoration: BoxDecoration(
                color: c.surface,
                borderRadius: BorderRadius.circular(22),
                border: Border.all(color: c.hair),
              ),
              padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
              child: Row(
                children: [
                  Icon(PhosphorIconsRegular.shieldCheck, color: c.ok, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Recovery PIN is on', style: t.titleMedium),
                        const SizedBox(height: 2),
                        Text('You will need it after a reinstall', style: t.bodySmall?.copyWith(color: c.muted)),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () => Navigator.push(context, MaterialPageRoute<void>(builder: (_) => const PinSetupScreen())),
                    child: const Text('Change'),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 20),
          Text(
            'The key that unlocks the backup is kept in your Google account on this phone, not on our server. After a reinstall, '
            'sign in with the same Google account on the phone and tap Restore.',
            style: t.bodySmall?.copyWith(color: c.muted, height: 1.45),
          ),
          const SizedBox(height: 12),
          Text(
            'Photos and voice notes are not copied again: they are already stored on the server and download again when you open '
            'them.',
            style: t.bodySmall?.copyWith(color: c.muted, height: 1.45),
          ),
          if (st.keyMissing)
            Padding(
              padding: const EdgeInsets.only(top: 16),
              child: Text(
                'The saved backup was locked with a key this phone does not have, so it cannot be opened. Your chats on this phone '
                'are safe. Make a new backup from this phone to replace it.',
                style: t.bodySmall?.copyWith(color: c.accent, height: 1.45),
              ),
            ),
          if (st.keyMissing)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: PillButton(
                label: 'Make a new backup from this phone',
                height: 48,
                busy: st.busy,
                onTap: st.busy ? null : () => ctl.backupNow(manual: true, replace: true),
              ),
            ),
          if (info != null && st.offer == null)
            Padding(
              padding: const EdgeInsets.only(top: 20),
              child: PillButton(
                label: 'Restore chats from backup',
                dark: false,
                height: 48,
                busy: st.restoring,
                onTap: st.restoring ? null : () => showRestoreSheet(context),
              ),
            ),
        ],
      ),
    );
  }
}

Future<void> showRestoreSheet(BuildContext context) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  isDismissible: true,
  useSafeArea: true,
  builder: (_) => const _RestoreSheet(),
);

class _RestoreSheet extends ConsumerStatefulWidget {
  const _RestoreSheet();

  @override
  ConsumerState<_RestoreSheet> createState() => _RestoreSheetState();
}

class _RestoreSheetState extends ConsumerState<_RestoreSheet> {
  int? _restored;

  /// Forgot the PIN: the old backup cannot be opened by anyone, so the choice is to throw it away and start a new one.
  Future<void> _forgot(BuildContext context) async {
    final nav = Navigator.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset your PIN?'),
        content: const Text(
          'Without the PIN, nobody can open the old backup, so it will be replaced by a new one made from the chats on this '
          'phone. You will choose a new PIN. The old backed-up chats cannot be brought back.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep trying')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Reset PIN')),
        ],
      ),
    );
    if (ok != true) return;
    await ref.read(chatBackupProvider.notifier).startFresh();
    nav.pop();
    await nav.push(MaterialPageRoute<void>(builder: (_) => const PinSetupScreen()));
  }

  Future<void> _go() async {
    final n = await ref.read(chatBackupProvider.notifier).restore();
    if (mounted && n != null) setState(() => _restored = n);
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final t = Theme.of(context).textTheme;
    final st = ref.watch(chatBackupProvider);
    final info = st.offer ?? st.info;
    if (st.needPin && _restored == null) {
      return Padding(
        padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('Type your recovery PIN', style: t.headlineSmall),
            const SizedBox(height: 8),
            Text(
              st.message ?? 'The PIN you set when you turned on chat backup.',
              style: t.bodyMedium?.copyWith(color: st.message == null ? c.muted : c.accent),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 24),
            PinPad(
              compact: true,
              onComplete: (pin) async {
                final n = await ref.read(chatBackupProvider.notifier).restore(pin: pin);
                if (n != null && mounted) setState(() => _restored = n);
                return n != null;
              },
            ),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () {
                      ref.read(chatBackupProvider.notifier).dismissOffer();
                      Navigator.pop(context);
                    },
                    child: const Text('Not now'),
                  ),
                ),
                Expanded(
                  child: TextButton(onPressed: () => _forgot(context), child: const Text('Forgot PIN?')),
                ),
              ],
            ),
          ],
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 12, 20, 24 + MediaQuery.viewInsetsOf(context).bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(_restored == null ? 'Restore your chats' : 'Your chats are back', style: t.headlineSmall),
          const SizedBox(height: 8),
          if (_restored != null)
            Text(
              '$_restored chat${_restored == 1 ? '' : 's'} restored. Photos and voice notes download again when you open them.',
              style: t.bodyMedium?.copyWith(color: c.muted),
            )
          else ...[
            Text(
              info == null
                  ? 'We found a backup of your chats.'
                  : 'We found a backup from ${backupWhen(info.updatedAt)} with ${info.chats} chat${info.chats == 1 ? '' : 's'}.',
              style: t.bodyMedium?.copyWith(color: c.muted),
            ),
            const SizedBox(height: 8),
            Text(
              'Nothing on this phone is removed. New chats keep working as usual.',
              style: t.bodySmall?.copyWith(color: c.muted),
            ),
            if (st.keyMissing)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(
                  'The saved backup can’t be opened with this phone’s key. Tap Start fresh, then make a new backup from You → Chat backup.',
                  style: t.bodySmall?.copyWith(color: c.accent, height: 1.4),
                ),
              ),
            if (st.message != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(st.message!, style: t.bodySmall?.copyWith(color: c.accent)),
              ),
          ],
          const SizedBox(height: 24),
          if (_restored != null)
            PillButton(label: 'Done', onTap: () => Navigator.pop(context))
          else ...[
            PillButton(label: 'Restore chats', busy: st.restoring, onTap: st.restoring ? null : _go),
            const SizedBox(height: 4),
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: st.restoring
                        ? null
                        : () {
                            ref.read(chatBackupProvider.notifier).dismissOffer();
                            Navigator.pop(context);
                          },
                    child: const Text('Not now'),
                  ),
                ),
                Expanded(
                  child: TextButton(
                    onPressed: st.restoring
                        ? null
                        : () async {
                            await ref.read(chatBackupProvider.notifier).startFresh();
                            if (context.mounted) Navigator.pop(context);
                          },
                    child: const Text('Start fresh'),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Lives inside the signed-in app: starts the backup, backs up when the app goes to the background, and shows the restore
/// question when a backup is waiting after a reinstall.
class ChatBackupWatcher extends ConsumerStatefulWidget {
  const ChatBackupWatcher({super.key});

  @override
  ConsumerState<ChatBackupWatcher> createState() => _ChatBackupWatcherState();
}

class _ChatBackupWatcherState extends ConsumerState<ChatBackupWatcher> with WidgetsBindingObserver {
  bool _sheetOpen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) ref.read(chatBackupProvider.notifier).start();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused) ref.read(chatBackupProvider.notifier).backupIfChanged();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<ChatBackupState>(chatBackupProvider, (prev, next) async {
      if (next.offer != null && prev?.offer == null && !_sheetOpen && mounted) {
        _sheetOpen = true;
        await showRestoreSheet(context);
        _sheetOpen = false;
      } else if (next.suggestPin && !(prev?.suggestPin ?? false) && !_sheetOpen && mounted) {
        _sheetOpen = true;
        await showPinPrompt(context, ref);
        _sheetOpen = false;
      }
    });
    return const SizedBox.shrink();
  }
}
