import 'package:flutter/material.dart';

import '../../core/theme.dart';

/// Why someone is deleting their account (asked before the final confirmation). The answer is kept anonymously.
class DeletionAnswer {
  const DeletionAnswer(this.reason, [this.details]);

  /// found_match, taking_break, not_enjoying, privacy, too_many_notifications, other or no_answer.
  final String reason;
  final String? details;
}

const deletionReasons = <(String, String)>[
  ('found_match', 'I found a match'),
  ('taking_break', 'I’m taking a break from dating'),
  ('not_enjoying', 'I’m not enjoying the app'),
  ('privacy', 'I have privacy concerns'),
  ('too_many_notifications', 'Too many notifications'),
  ('other', 'Something else'),
  ('no_answer', 'I’d rather not say'),
];

/// "Before you go": one question, one tap. Returns null when the person backs out.
Future<DeletionAnswer?> showDeletionReason(BuildContext context) =>
    showDialog<DeletionAnswer>(context: context, builder: (_) => const _ReasonDialog());

class _ReasonDialog extends StatefulWidget {
  const _ReasonDialog();

  @override
  State<_ReasonDialog> createState() => _ReasonDialogState();
}

class _ReasonDialogState extends State<_ReasonDialog> {
  String? _reason;
  final _details = TextEditingController();

  @override
  void dispose() {
    _details.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return AlertDialog(
      title: const Text('Before you go'),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Why are you leaving? Your answer helps us improve and is kept anonymously, not linked to your account.',
                style: TextStyle(fontSize: 14, height: 1.35, color: c.ink2),
              ),
              const SizedBox(height: 8),
              RadioGroup<String>(
                groupValue: _reason,
                onChanged: (v) => setState(() => _reason = v),
                child: Column(
                  children: [
                    for (final r in deletionReasons)
                      RadioListTile<String>(
                        key: ValueKey('reason_${r.$1}'),
                        value: r.$1,
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text(r.$2),
                      ),
                  ],
                ),
              ),
              if (_reason == 'found_match')
                Padding(
                  padding: const EdgeInsets.only(top: 4, bottom: 4),
                  child: Text(
                    'Congratulations! We’re happy for you. 🎉',
                    key: const ValueKey('congrats'),
                    style: TextStyle(fontSize: 14, color: c.accent, fontWeight: FontWeight.w600),
                  ),
                ),
              if (_reason == 'other')
                TextField(
                  key: const ValueKey('reason_details'),
                  controller: _details,
                  maxLength: 300,
                  maxLines: 3,
                  minLines: 2,
                  decoration: const InputDecoration(labelText: 'Tell us more (optional)'),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        TextButton(
          onPressed: _reason == null
              ? null
              : () => Navigator.pop(
                  context,
                  DeletionAnswer(_reason!, _reason == 'other' && _details.text.trim().isNotEmpty ? _details.text.trim() : null),
                ),
          child: const Text('Continue'),
        ),
      ],
    );
  }
}
