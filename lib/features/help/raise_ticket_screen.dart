import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/errors.dart';
import '../../core/feedback.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/support.dart';
import '../../providers.dart';
import 'my_tickets_screen.dart';
import 'ticket_detail_screen.dart';

/// The request form: category, subject and description. Priority is set by the server. Text only (no screenshots or images).
/// The ticket id, app version, device and the chatbot conversation are added automatically.
class RaiseTicketScreen extends ConsumerStatefulWidget {
  const RaiseTicketScreen({super.key, this.category, this.title, this.details, this.botConversationId});
  final SupportCategory? category;
  final String? title;
  final String? details;
  final String? botConversationId;

  @override
  ConsumerState<RaiseTicketScreen> createState() => _RaiseTicketScreenState();
}

class _RaiseTicketScreenState extends ConsumerState<RaiseTicketScreen> {
  late SupportCategory _category = widget.category ?? SupportCategory.other;
  late final _title = TextEditingController(text: widget.title);
  late final _details = TextEditingController(text: widget.details);
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _title.dispose();
    _details.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final problem = validateTicket(subject: _title.text, description: _details.text);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final t = await ref
          .read(backendProvider)
          .submitSupportTicket(
            category: _category,
            subject: _title.text.trim(),
            description: _details.text.trim(),
            // The server decides the real priority (Safety is always High); General enquiries are sent as Low.
            priority: _category == SupportCategory.other ? TicketPriority.low : TicketPriority.normal,
            botConversationId: widget.botConversationId,
          );
      Fx.instance.request();
      ref.invalidate(myTicketsProvider);
      if (!mounted) return;
      showSnack(
        context,
        'Your support request has been submitted successfully. Ticket ${t.ticketNo}.',
        icon: PhosphorIconsFill.checkCircle,
      );
      Navigator.pushReplacement(context, MaterialPageRoute(builder: (_) => TicketDetailScreen(ticket: t)));
    } on AppException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Scaffold(
      appBar: AppBar(title: const Text('New request')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          const _Label('Issue category'),
          DropdownButtonFormField<SupportCategory>(
            isExpanded: true,
            initialValue: _category,
            icon: Icon(PhosphorIconsRegular.caretDown, size: 18, color: c.muted),
            items: [for (final s in SupportCategory.values) DropdownMenuItem(value: s, child: Text(s.label))],
            onChanged: (v) => setState(() => _category = v ?? _category),
          ),
          const SizedBox(height: 20),
          const _Label('Subject'),
          TextField(
            controller: _title,
            maxLength: 120,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'A short summary', counterText: ''),
          ),
          const SizedBox(height: 20),
          const _Label('Description'),
          TextField(
            controller: _details,
            minLines: 6,
            maxLines: 10,
            maxLength: 4000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(hintText: 'What happened? What did you expect?', counterText: ''),
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: c.goldSoft, borderRadius: BorderRadius.circular(18)),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(PhosphorIconsRegular.lockKey, size: 20, color: c.gold),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Please don’t share passwords or one-time codes (OTPs). Our team will never ask for them.',
                    style: TextStyle(fontSize: 13.5, height: 1.4, color: c.goldTitle),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              'Your app version, device and chat are added automatically. We set the priority for you, and safety issues are '
              'looked at first.',
              style: TextStyle(fontSize: 13, height: 1.4, color: c.muted),
            ),
          ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
              child: Text(_error!, style: TextStyle(fontSize: 14, height: 1.35, color: c.accent)),
            ),
          const SizedBox(height: 24),
          PillButton(label: 'Submit request', busy: _busy, onTap: _busy ? null : _submit),
        ],
      ),
    );
  }
}

class _Label extends StatelessWidget {
  const _Label(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
    child: Text(
      text,
      style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: context.fc.ink2),
    ),
  );
}
