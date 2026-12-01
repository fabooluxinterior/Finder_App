import 'dart:convert';

import 'package:flutter/material.dart';

import '../api.dart';
import '../models.dart';
import '../ui.dart';

String _short(String id) => id.length > 8 ? '${id.substring(0, 8)}…' : id;

class SecurityPage extends StatelessWidget {
  const SecurityPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Safety overview',
    subtitle: 'Open work and recent security events.',
    children: [
      Loader<Map<String, dynamic>>(
        load: api.securityOverview,
        builder: (context, m, reload) {
          final scalars = {
            for (final e in m.entries)
              if (e.value is num) e.key: e.value as num,
          };
          final maps = {
            for (final e in m.entries)
              if (e.value is Map) e.key: (e.value as Map).cast<String, dynamic>(),
          };
          final lists = {
            for (final e in m.entries)
              if (e.value is List) e.key: e.value as List,
          };
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SectionCard(
                title: 'Now',
                trailing: IconButton(onPressed: reload, icon: const Icon(Icons.refresh), tooltip: 'Refresh'),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [for (final e in scalars.entries) StatTile(label: e.key.replaceAll('_', ' '), value: '${e.value}')],
                ),
              ),
              for (final e in maps.entries)
                SectionCard(
                  title: e.key.replaceAll('_', ' '),
                  child: Column(
                    children: [
                      for (final kv in e.value.entries)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(kv.key),
                          trailing: Text('${kv.value}'),
                        ),
                    ],
                  ),
                ),
              for (final e in lists.entries)
                SectionCard(
                  title: e.key.replaceAll('_', ' '),
                  child: Column(
                    children: [
                      for (final row in e.value.take(30))
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(row is Map ? '${row['kind'] ?? row['action'] ?? ''}' : '$row'),
                          subtitle: row is Map ? Text(jsonEncode(row['details'] ?? row['target_type'] ?? ''), maxLines: 2) : null,
                        ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key, required this.api});
  final AdminApi api;

  Future<void> _open(BuildContext context, ReportItem r) async {
    final reason = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Open report evidence'),
        content: TextField(
          controller: reason,
          decoration: const InputDecoration(labelText: 'Why are you opening it? (logged)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Open')),
        ],
      ),
    );
    if (ok != true || !context.mounted) return;
    try {
      final ev = await api.openReportEvidence(r.id, reason.text.trim().isEmpty ? 'review' : reason.text.trim());
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text('Report · ${r.reason}'),
          content: SingleChildScrollView(child: SelectableText(const JsonEncoder.withIndent('  ').convert(ev))),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))],
        ),
      );
    } on AdminException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  Future<void> _resolve(BuildContext context, ReportItem r, bool actioned, VoidCallback reload) async {
    try {
      await api.resolveReport(r.id, actioned: actioned, resolution: actioned ? 'Actioned from admin web' : 'Dismissed');
      reload();
    } on AdminException catch (e) {
      if (context.mounted) toast(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Reports',
    subtitle: 'Opening evidence is logged with your reason.',
    children: [
      Loader<List<ReportItem>>(
        load: api.openReports,
        builder: (context, items, reload) => items.isEmpty
            ? const SectionCard(
                title: 'No open reports',
                child: Text('All caught up.', style: TextStyle(color: muted)),
              )
            : Column(
                children: [
                  for (final r in items)
                    SectionCard(
                      title: r.reason.replaceAll('_', ' '),
                      subtitle: 'User ${_short(r.reportedId)} · ${r.reportCount} report(s) · ${fmtDate(r.createdAt)}',
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          if (r.hasEvidence)
                            OutlinedButton(onPressed: () => _open(context, r), child: const Text('Open evidence')),
                          FilledButton(onPressed: () => _resolve(context, r, true, reload), child: const Text('Take action')),
                          TextButton(onPressed: () => _resolve(context, r, false, reload), child: const Text('Dismiss')),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    ],
  );
}

class MediaReviewPage extends StatelessWidget {
  const MediaReviewPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Photo review',
    subtitle: 'Photos the automatic check flagged for a person to look at.',
    children: [
      _AutoApproveSwitch(api: api),
      const SizedBox(height: 12),
      Loader<List<MediaItem>>(
        load: api.pendingMedia,
        builder: (context, items, reload) => items.isEmpty
            ? const SectionCard(
                title: 'Nothing to review',
                child: Text('All caught up.', style: TextStyle(color: muted)),
              )
            : Wrap(
                spacing: 16,
                runSpacing: 16,
                children: [for (final m in items) _MediaCard(key: ValueKey(m.id), api: api, item: m, onDone: reload)],
              ),
      ),
    ],
  );
}

class _AutoApproveSwitch extends StatefulWidget {
  const _AutoApproveSwitch({required this.api});
  final AdminApi api;

  @override
  State<_AutoApproveSwitch> createState() => _AutoApproveSwitchState();
}

class _AutoApproveSwitchState extends State<_AutoApproveSwitch> {
  bool? _on;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    widget.api
        .photoAutoApprove()
        .then((v) {
          if (mounted) setState(() => _on = v);
        })
        .catchError((Object _) {});
  }

  Future<void> _set(bool v) async {
    setState(() => _saving = true);
    try {
      await widget.api.setPhotoAutoApprove(v);
      if (mounted) setState(() => _on = v);
    } on AdminException catch (e) {
      if (mounted) toast(context, e.message);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => SectionCard(
    title: 'Approve photos automatically',
    subtitle:
        'New profile photos go live within seconds unless a safety check flagged them. Selfies are always reviewed by a person.',
    child: SwitchListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_on == null ? 'Checking…' : (_on! ? 'On' : 'Off: every photo waits for a person')),
      value: _on ?? false,
      onChanged: _on == null || _saving ? null : _set,
    ),
  );
}

class _MediaCard extends StatefulWidget {
  const _MediaCard({super.key, required this.api, required this.item, required this.onDone});
  final AdminApi api;
  final MediaItem item;
  final VoidCallback onDone;

  @override
  State<_MediaCard> createState() => _MediaCardState();
}

class _MediaCardState extends State<_MediaCard> {
  var _busy = false;

  Future<void> _decide(bool approve) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await widget.api.reviewMedia(widget.item.id, approve: approve);
      if (mounted) toast(context, approve ? 'Photo approved.' : 'Photo rejected.');
      widget.onDone();
    } on AdminException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (_) {
      if (mounted) toast(context, 'Couldn’t save that. Check your connection and try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.item;
    final who = m.ownerName.isEmpty ? _short(m.ownerId) : '${m.ownerName} · ${_short(m.ownerId)}';
    return SizedBox(
      width: 260,
      child: Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AspectRatio(
              aspectRatio: 4 / 5,
              child: m.url.isEmpty
                  ? const ColoredBox(
                      color: hair,
                      child: Icon(Icons.image_outlined, size: 48, color: muted),
                    )
                  : Image.network(
                      m.url,
                      headers: widget.api.mediaHeaders,
                      fit: BoxFit.cover,
                      errorBuilder: (_, _, _) => const ColoredBox(
                        color: hair,
                        child: Padding(
                          padding: EdgeInsets.all(14),
                          child: Center(
                            child: Text(
                              'Couldn’t load the photo. Sign in with your two-step code, then reload this page.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: muted, fontSize: 12.5),
                            ),
                          ),
                        ),
                      ),
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 10, 6, 6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${m.kind} · $who', style: const TextStyle(color: muted)),
                        if (m.ownerPhotos != null)
                          Text(
                            m.isReplacement ? 'Replaces one of their photos' : '${m.ownerPhotos} of 6 photos already',
                            style: TextStyle(color: m.ownerFull ? accent : muted, fontSize: 12.5),
                          ),
                      ],
                    ),
                  ),
                  if (_busy)
                    const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  else ...[
                    IconButton(
                      tooltip: 'Reject',
                      onPressed: () => _decide(false),
                      icon: const Icon(Icons.close, color: accent),
                    ),
                    IconButton(
                      tooltip: m.ownerFull ? 'Can’t approve: they already have 6 photos' : 'Approve',
                      onPressed: m.ownerFull ? null : () => _decide(true),
                      icon: Icon(Icons.check, color: m.ownerFull ? muted : okGreen),
                    ),
                  ],
                ],
              ),
            ),
            if (m.ownerFull)
              const Padding(
                padding: EdgeInsets.fromLTRB(12, 0, 12, 10),
                child: Text(
                  'This person already has 6 photos, so this one can only be rejected.',
                  style: TextStyle(color: accent, fontSize: 12),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class VerificationPage extends StatelessWidget {
  const VerificationPage({super.key, required this.api});
  final AdminApi api;

  Widget _photo(String? url, String label) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: muted, fontSize: 12.5)),
      const SizedBox(height: 4),
      ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SizedBox(
          width: 180,
          height: 225,
          child: url == null
              ? const ColoredBox(
                  color: hair,
                  child: Icon(Icons.person_outline, size: 48, color: muted),
                )
              : Image.network(url, headers: api.mediaHeaders, fit: BoxFit.cover),
        ),
      ),
    ],
  );

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Verification',
    subtitle: 'Compare the live selfie (with the requested pose) to the profile photo.',
    children: [
      Loader<List<VerificationQueueItem>>(
        load: api.verificationQueue,
        builder: (context, items, reload) => items.isEmpty
            ? const SectionCard(
                title: 'No pending selfies',
                child: Text('All caught up.', style: TextStyle(color: muted)),
              )
            : Column(
                children: [
                  for (final v in items)
                    SectionCard(
                      title: v.name,
                      subtitle: 'Pose: ${v.pose} · ${fmtDate(v.submittedAt)}',
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [
                          _photo(v.selfieUrl, 'Selfie'),
                          _photo(v.profileUrl, 'Profile photo'),
                          _ReviewBox(api: api, requestId: v.requestId, onDone: reload),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    ],
  );
}

/// The three choices for one selfie, with the reason typed by the reviewer. Decline and Re-verify need a reason; the
/// person gets it as a notification and sees it in their verification window.
class _ReviewBox extends StatefulWidget {
  const _ReviewBox({required this.api, required this.requestId, required this.onDone});
  final AdminApi api;
  final String requestId;
  final VoidCallback onDone;

  @override
  State<_ReviewBox> createState() => _ReviewBoxState();
}

class _ReviewBoxState extends State<_ReviewBox> {
  final _reason = TextEditingController();
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _send(String decision) async {
    final text = _reason.text.trim();
    if (decision != 'verify' && text.length < 3) {
      setState(() => _error = 'Write a reason for the person first.');
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.reviewVerificationWithReason(widget.requestId, decision: decision, reason: text.isEmpty ? null : text);
      if (mounted) {
        toast(context, switch (decision) {
          'verify' => 'Verified.',
          'decline' => 'Declined. The person was told why.',
          _ => 'Asked to verify again. The person was told why.',
        });
        widget.onDone();
      }
    } on AdminException catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 320,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _reason,
          minLines: 2,
          maxLines: 4,
          maxLength: 500,
          decoration: InputDecoration(
            labelText: 'Reason (the person will read this)',
            hintText: 'Needed for Decline and Re-verify',
            errorText: _error,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton(onPressed: _busy ? null : () => _send('verify'), child: const Text('Verify')),
            OutlinedButton(onPressed: _busy ? null : () => _send('reverify'), child: const Text('Re-verify')),
            OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFD93636)),
              onPressed: _busy ? null : () => _send('decline'),
              child: const Text('Decline'),
            ),
          ],
        ),
      ],
    ),
  );
}
