import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../models_vouby.dart';
import '../pick_image.dart';
import '../ui.dart';

/// Engage → Vouby messages. A message from Vouby that lands in people's Vouby chat thread: a category tag, a title, text,
/// an optional image and an optional https link button. Optionally also a phone popup, and it can be scheduled.
class VoubyMessagesPage extends StatefulWidget {
  const VoubyMessagesPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<VoubyMessagesPage> createState() => _VoubyMessagesPageState();
}

class _VoubyMessagesPageState extends State<VoubyMessagesPage> {
  final _title = TextEditingController();
  final _body = TextEditingController();
  final _phone = TextEditingController();
  final _label = TextEditingController();
  final _url = TextEditingController();
  String _category = 'announcement';
  String _audience = 'all';
  String _style = 'solid';
  bool _link = false;
  bool _popup = true;
  bool _later = false;
  DateTime? _when;
  VoubyImageFile? _image;
  String? _imageProblem;
  bool _busy = false;
  late Future<List<VoubyBroadcast>> _log = widget.api.voubyBroadcasts();

  @override
  void dispose() {
    for (final c in [_title, _body, _phone, _label, _url]) {
      c.dispose();
    }
    super.dispose();
  }

  String? get _linkProblem {
    if (!_link) return null;
    if (_label.text.trim().isEmpty) return 'Add the button text.';
    return voubyLinkProblem(_url.text);
  }

  bool get _valid =>
      _title.text.trim().isNotEmpty &&
      _title.text.trim().length <= voubyTitleMax &&
      _body.text.trim().isNotEmpty &&
      _body.text.trim().length <= voubyBodyMax &&
      _linkProblem == null &&
      (_audience != 'user' || _phone.text.trim().isNotEmpty) &&
      (!_later || _when != null);

  Future<void> _pickImage() async {
    final f = await pickVoubyImage();
    if (f == null || !mounted) return;
    final problem = voubyImageProblem(mime: f.mime, bytes: f.bytes.length);
    setState(() {
      _imageProblem = problem;
      if (problem == null) _image = f;
    });
  }

  Future<void> _pickWhen() async {
    final now = DateTime.now();
    final d = await showDatePicker(
      context: context,
      initialDate: _when ?? now.add(const Duration(days: 1)),
      firstDate: now,
      lastDate: now.add(const Duration(days: 60)),
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_when ?? now.add(const Duration(hours: 1))),
    );
    if (t == null || !mounted) return;
    setState(() => _when = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _send({bool test = false}) async {
    if (!test) {
      final who = pushAudiences[_audience]!;
      final ok = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(_later ? 'Schedule this message?' : 'Send this message?'),
          content: Text(
            '"${_title.text.trim()}"\n\nTo: $who${_later ? '\nWhen: ${_whenLabel(_when!)}' : ''}\n\n'
            '${_later ? 'You can cancel it until it goes out.' : 'You can\'t unsend it.'}',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(_later ? 'Schedule' : 'Send')),
          ],
        ),
      );
      if (ok != true || !mounted) return;
    }
    setState(() => _busy = true);
    try {
      final r = await widget.api.sendVouby(
        category: _category,
        title: _title.text.trim(),
        body: _body.text.trim(),
        audience: _audience,
        phone: _audience == 'user' ? _phone.text.trim() : null,
        image: _image,
        linkLabel: _link ? _label.text.trim() : null,
        linkUrl: _link ? _url.text.trim() : null,
        linkStyle: _style,
        popup: _popup,
        when: _later && !test ? _when : null,
        test: test,
      );
      if (!mounted) return;
      toast(
        context,
        test
            ? 'Test sent to your own Vouby chat.'
            : r.scheduled
            ? 'Scheduled for ${_whenLabel(_when!)}.'
            : 'Sent to ${r.recipients} ${r.recipients == 1 ? 'person' : 'people'}.',
      );
      if (!test) {
        _title.clear();
        _body.clear();
        _label.clear();
        _url.clear();
        _image = null;
        _link = false;
        _later = false;
        _when = null;
      }
      setState(() {
        _log = widget.api.voubyBroadcasts();
      });
    } on AdminException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancel(VoubyBroadcast b) async {
    try {
      final ok = await widget.api.cancelVouby(b.id);
      if (!mounted) return;
      toast(context, ok ? 'Cancelled.' : 'It has already been sent.');
      setState(() {
        _log = widget.api.voubyBroadcasts();
      });
    } on AdminException catch (e) {
      if (mounted) toast(context, e.message);
    }
  }

  Widget _form() => SectionCard(
    title: 'New message',
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text('Category', style: TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final c in voubyCategories)
              ChoiceChip(
                key: ValueKey('cat-${c.id}'),
                label: Text(c.label),
                selected: _category == c.id,
                selectedColor: c.color.withValues(alpha: 0.25),
                onSelected: (_) => setState(() => _category = c.id),
              ),
          ],
        ),
        const SizedBox(height: 14),
        DropdownButtonFormField<String>(
          isExpanded: true,
          initialValue: _audience,
          decoration: const InputDecoration(labelText: 'Send to'),
          items: [
            for (final e in pushAudiences.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) => setState(() => _audience = v ?? 'all'),
        ),
        if (_audience == 'user') ...[
          const SizedBox(height: 12),
          TextField(
            controller: _phone,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(labelText: 'Mobile number', hintText: '98765 43210'),
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('vm-title'),
          controller: _title,
          maxLength: voubyTitleMax,
          decoration: const InputDecoration(labelText: 'Title'),
          onChanged: (_) => setState(() {}),
        ),
        TextField(
          key: const ValueKey('vm-body'),
          controller: _body,
          maxLength: voubyBodyMax,
          maxLines: 5,
          minLines: 3,
          decoration: const InputDecoration(labelText: 'Message'),
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 8),
        _imageRow(),
        SwitchListTile(
          key: const ValueKey('vm-link'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Add a link button'),
          subtitle: const Text('Opens a web page (https only).'),
          value: _link,
          onChanged: (v) => setState(() => _link = v),
        ),
        if (_link) ...[
          TextField(
            key: const ValueKey('vm-label'),
            controller: _label,
            maxLength: voubyLabelMax,
            decoration: const InputDecoration(labelText: 'Button text'),
            onChanged: (_) => setState(() {}),
          ),
          TextField(
            key: const ValueKey('vm-url'),
            controller: _url,
            keyboardType: TextInputType.url,
            decoration: InputDecoration(
              labelText: 'Link',
              hintText: 'https://…',
              errorText: _url.text.isEmpty ? null : voubyLinkProblem(_url.text),
            ),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 10),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'solid', label: Text('Solid')),
              ButtonSegment(value: 'outline', label: Text('Outline')),
            ],
            selected: {_style},
            onSelectionChanged: (s) => setState(() => _style = s.first),
          ),
        ],
        SwitchListTile(
          key: const ValueKey('vm-popup'),
          contentPadding: EdgeInsets.zero,
          title: const Text('Also send a popup'),
          subtitle: const Text('A phone notification. It always appears in the Vouby chat.'),
          value: _popup,
          onChanged: (v) => setState(() => _popup = v),
        ),
        const SizedBox(height: 4),
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Send now'), icon: Icon(Icons.bolt, size: 16)),
            ButtonSegment(value: true, label: Text('Schedule'), icon: Icon(Icons.schedule, size: 16)),
          ],
          selected: {_later},
          onSelectionChanged: (s) => setState(() => _later = s.first),
        ),
        if (_later)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                key: const ValueKey('vm-when'),
                onPressed: _pickWhen,
                icon: const Icon(Icons.event, size: 18),
                label: Text(_when == null ? 'Pick date and time' : _whenLabel(_when!)),
              ),
            ),
          ),
        const SizedBox(height: 14),
        Wrap(
          alignment: WrapAlignment.end,
          spacing: 10,
          runSpacing: 8,
          children: [
            OutlinedButton(
              key: const ValueKey('vm-test'),
              onPressed: _title.text.trim().isNotEmpty && _body.text.trim().isNotEmpty && _linkProblem == null && !_busy
                  ? () => _send(test: true)
                  : null,
              child: const Text('Send me a test'),
            ),
            FilledButton.icon(
              key: const ValueKey('vm-send'),
              onPressed: _valid && !_busy ? _send : null,
              icon: Icon(_later ? Icons.schedule_send_outlined : Icons.send_outlined, size: 18),
              label: Text(_busy ? 'Working…' : (_later ? 'Schedule message' : 'Send message')),
            ),
          ],
        ),
      ],
    ),
  );

  Widget _imageRow() => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          OutlinedButton.icon(
            key: const ValueKey('vm-image'),
            onPressed: _pickImage,
            icon: const Icon(Icons.image_outlined, size: 18),
            label: Text(_image == null ? 'Add an image' : 'Change image'),
          ),
          if (_image != null) ...[
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                _image!.name,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: muted),
              ),
            ),
            IconButton(
              tooltip: 'Remove image',
              onPressed: () => setState(() => _image = null),
              icon: const Icon(Icons.close, size: 18),
            ),
          ] else
            const Expanded(
              child: Padding(
                padding: EdgeInsets.only(left: 10),
                child: Text('JPG, PNG or WebP · up to 5 MB', style: TextStyle(color: muted, fontSize: 12)),
              ),
            ),
        ],
      ),
      if (_imageProblem != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Text(_imageProblem!, style: const TextStyle(color: dangerRed, fontSize: 12)),
        ),
    ],
  );

  Widget _preview() => SectionCard(
    title: 'Preview',
    child: Center(
      child: VoubyPhonePreview(
        category: _category,
        title: _title.text,
        body: _body.text,
        image: _image,
        linkLabel: _link ? _label.text : null,
        linkStyle: _style,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Vouby messages',
    subtitle: 'A message from Vouby that appears in people\'s Vouby chat. They can read it but not reply.',
    children: [
      LayoutBuilder(
        builder: (context, box) {
          if (box.maxWidth < 900) return Column(children: [_form(), _preview()]);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 6, child: _form()),
              Expanded(flex: 4, child: _preview()),
            ],
          );
        },
      ),
      SectionCard(
        title: 'Recent sends',
        child: FutureBuilder<List<VoubyBroadcast>>(
          future: _log,
          builder: (context, s) {
            if (s.hasError) return const Text('Couldn\'t load the log.', style: TextStyle(color: muted));
            final items = s.data ?? const <VoubyBroadcast>[];
            if (items.isEmpty) return const Text('Nothing sent yet.', style: TextStyle(color: muted));
            return AdminTable(
              columns: const [
                Col('Message', flex: 3),
                Col('Category'),
                Col('Audience', flex: 2, tablet: false),
                Col('Sent'),
                Col('Delivered'),
                Col('Opened'),
                Col('Clicks'),
              ],
              rows: [for (final b in items) _row(b)],
            );
          },
        ),
      ),
    ],
  );

  List<Widget> _row(VoubyBroadcast b) {
    final c = voubyCategory(b.category);
    return [
      Text(b.isTest ? '${b.title} (test)' : b.title, overflow: TextOverflow.ellipsis),
      StatusChip(c.label, color: c.color),
      Text(pushAudiences[b.audience] ?? b.audience, overflow: TextOverflow.ellipsis),
      b.isScheduled
          ? Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text('Due ${_whenLabel(b.releaseAt!)}', overflow: TextOverflow.ellipsis)),
                TextButton(onPressed: () => _cancel(b), child: const Text('Cancel')),
              ],
            )
          : Text(_whenLabel(b.releasedAt!)),
      Text(b.isScheduled ? '—' : '${b.recipients}'),
      Text(b.isScheduled ? '—' : _pct(b.opened, b.recipients)),
      Text(b.isScheduled || !b.hasLink ? '—' : '${b.clicked}'),
    ];
  }
}

String _pct(int n, int of) => of == 0 ? '0' : '$n (${(n * 100 / of).round()}%)';

String _whenLabel(DateTime d) {
  final l = d.toLocal();
  String two(int n) => n.toString().padLeft(2, '0');
  return '${l.year}-${two(l.month)}-${two(l.day)} ${two(l.hour)}:${two(l.minute)}';
}

/// The card as people will see it in their Vouby chat (same tag colours as the app).
class VoubyPhonePreview extends StatelessWidget {
  const VoubyPhonePreview({
    super.key,
    required this.category,
    required this.title,
    required this.body,
    this.image,
    this.linkLabel,
    this.linkStyle = 'solid',
  });
  final String category, title, body, linkStyle;
  final VoubyImageFile? image;
  final String? linkLabel;

  @override
  Widget build(BuildContext context) {
    final cat = voubyCategory(category);
    const ink = Color(0xFF16161A);
    final hasLink = (linkLabel ?? '').trim().isNotEmpty;
    return Container(
      width: 300,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFFF6F6F4),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor: accent,
                child: Text('V', style: TextStyle(color: Colors.white, fontSize: 13)),
              ),
              SizedBox(width: 8),
              Text(
                'Vouby',
                style: TextStyle(color: ink, fontWeight: FontWeight.w600),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            key: const ValueKey('vm-preview-card'),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: hair),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(color: cat.tint, borderRadius: BorderRadius.circular(99)),
                  child: Text(
                    cat.label,
                    style: TextStyle(color: cat.color, fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  title.trim().isEmpty ? 'Your title' : title.trim(),
                  style: TextStyle(color: title.trim().isEmpty ? muted : ink, fontSize: 15, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                Text(
                  body.trim().isEmpty ? 'Your message appears here.' : body.trim(),
                  style: TextStyle(color: body.trim().isEmpty ? muted : const Color(0xFF55555C), fontSize: 14, height: 1.35),
                ),
                if (image != null) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 130,
                      width: double.infinity,
                      child: Image.memory(
                        image!.bytes,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => const ColoredBox(color: hair),
                      ),
                    ),
                  ),
                ],
                if (hasLink) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const ValueKey('vm-preview-button'),
                    height: 40,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: linkStyle == 'solid' ? const Color(0xFFFF4A2B) : Colors.white,
                      borderRadius: BorderRadius.circular(99),
                      border: Border.all(color: linkStyle == 'solid' ? const Color(0xFFFF4A2B) : hair),
                    ),
                    child: Text(
                      linkLabel!.trim(),
                      style: TextStyle(
                        color: linkStyle == 'solid' ? Colors.white : ink,
                        fontWeight: FontWeight.w600,
                        fontSize: 14,
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 8),
                const Text('now', style: TextStyle(color: muted, fontSize: 11)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
