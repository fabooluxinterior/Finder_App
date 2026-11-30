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
                children: [
                  for (final m in items)
                    SizedBox(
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
                                      headers: api.mediaHeaders,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => const ColoredBox(
                                        color: hair,
                                        child: Icon(Icons.broken_image_outlined, color: muted),
                                      ),
                                    ),
                            ),
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text('${m.kind} · ${_short(m.ownerId)}', style: const TextStyle(color: muted)),
                                  ),
                                  IconButton(
                                    tooltip: 'Reject',
                                    onPressed: () async {
                                      await api.reviewMedia(m.id, approve: false);
                                      reload();
                                    },
                                    icon: const Icon(Icons.close, color: accent),
                                  ),
                                  IconButton(
                                    tooltip: 'Approve',
                                    onPressed: () async {
                                      await api.reviewMedia(m.id, approve: true);
                                      reload();
                                    },
                                    icon: const Icon(Icons.check, color: okGreen),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
      ),
    ],
  );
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
    subtitle: 'Profile photos can be approved automatically; selfie verification (front, left, right) is checked by a person unless you switch it on.',
    children: [
      SectionCard(
        title: 'Photo review',
        child: Loader<({bool auto, int spotCheckPercent, bool profilePhotosAuto})>(
          load: api.verificationSettings,
          builder: (context, s, reload) =>
              _AutoApproval(api: api, auto: s.auto, percent: s.spotCheckPercent, profileAuto: s.profilePhotosAuto),
        ),
      ),
      SectionCard(
        title: 'Re-verification',
        child: _ReverifyPush(api: api),
      ),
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
                      subtitle: v.poseOk == null
                          ? 'Single selfie · ${fmtDate(v.submittedAt)}'
                          : (v.poseOk! ? 'Pose check passed (spot check) · ' : 'Pose check not sure, needs a look · ') +
                                fmtDate(v.submittedAt),
                      child: Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        crossAxisAlignment: WrapCrossAlignment.end,
                        children: [
                          _photo(v.selfieUrl, v.leftUrl == null ? 'Selfie' : 'Front'),
                          if (v.leftUrl != null) _photo(v.leftUrl, 'Left'),
                          if (v.rightUrl != null) _photo(v.rightUrl, 'Right'),
                          _photo(v.profileUrl, 'Profile photo'),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FilledButton(
                                onPressed: () async {
                                  await api.reviewVerification(v.requestId, approve: true);
                                  reload();
                                },
                                child: const Text('Approve'),
                              ),
                              const SizedBox(height: 8),
                              OutlinedButton(
                                onPressed: () async {
                                  await api.reviewVerification(v.requestId, approve: false);
                                  reload();
                                },
                                child: const Text('Reject'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    ],
  );
}

class _AutoApproval extends StatefulWidget {
  const _AutoApproval({required this.api, required this.auto, required this.percent, required this.profileAuto});
  final AdminApi api;
  final bool auto;
  final int percent;
  final bool profileAuto;

  @override
  State<_AutoApproval> createState() => _AutoApprovalState();
}

class _AutoApprovalState extends State<_AutoApproval> {
  late bool _auto = widget.auto;
  late bool _profileAuto = widget.profileAuto;
  late final _pct = TextEditingController(text: '${widget.percent}');
  String? _msg;

  @override
  void dispose() {
    _pct.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final p = int.tryParse(_pct.text.trim());
    if (p == null || p < 0 || p > 100) {
      setState(() => _msg = 'Enter a whole number from 0 to 100.');
      return;
    }
    try {
      await widget.api.setVerificationSettings(auto: _auto, spotCheckPercent: p, profilePhotosAuto: _profileAuto);
      setState(() => _msg = 'Saved.');
    } on AdminException catch (e) {
      setState(() => _msg = e.message);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text('Profile photos', style: TextStyle(fontWeight: FontWeight.w700)),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(_profileAuto ? 'Automatic' : 'Manual'),
        subtitle: const Text(
          'Automatic: a photo goes live when the safety scan has no objection. Manual: every photo waits for a person. '
          'Flagged photos always wait for review.',
        ),
        value: _profileAuto,
        onChanged: (v) => setState(() => _profileAuto = v),
      ),
      const Divider(),
      const Text('Selfie verification', style: TextStyle(fontWeight: FontWeight.w700)),
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(_auto ? 'Automatic' : 'Manual'),
        subtitle: const Text(
          'Manual (recommended): a person compares the three selfies with the profile photo. '
          'Automatic: the badge is given when all three photos pass the phone\'s face check.',
        ),
        value: _auto,
        onChanged: (v) => setState(() => _auto = v),
      ),
      if (_auto)
        SizedBox(
          width: 160,
          child: TextField(
            controller: _pct,
            keyboardType: TextInputType.number,
            decoration: const InputDecoration(labelText: 'Spot check (%)', isDense: true),
          ),
        ),
      const SizedBox(height: 8),
      Row(
        children: [
          FilledButton(onPressed: _save, child: const Text('Save')),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              _msg ?? 'The spot check sends this share of automatic selfie approvals to the queue for a person to confirm.',
              style: const TextStyle(color: muted, fontSize: 13),
            ),
          ),
        ],
      ),
    ],
  );
}

/// One button: a push to every user asking them to verify again. Nobody loses their badge or account; people who
/// are already verified are simply invited to refresh it with the new three-photo selfie check.
class _ReverifyPush extends StatefulWidget {
  const _ReverifyPush({required this.api});
  final AdminApi api;

  @override
  State<_ReverifyPush> createState() => _ReverifyPushState();
}

class _ReverifyPushState extends State<_ReverifyPush> {
  static const _title = 'Verify your profile again 🔵';
  static const _body = 'Take a quick 3-photo selfie check to get or keep your blue tick. It takes under a minute.';
  bool _busy = false;
  String? _msg;

  Future<void> _send() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Send re-verification push to all users?'),
        content: const Text('"$_title"\n$_body\n\nNobody loses their badge or account. This can\'t be recalled.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Send to everyone')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    setState(() => _busy = true);
    try {
      final r = await widget.api.sendPush(title: _title, body: _body, audience: 'all');
      setState(
        () => _msg = r.pushConfigured
            ? 'Sent to ${r.recipients} people: ${r.delivered} phones reached, ${r.failed} failed.'
            : 'Saved in ${r.recipients} in-app lists. Phone popups need Firebase set up (Integrations).',
      );
    } on AdminException catch (e) {
      setState(() => _msg = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Text(
        'Ask every user to do the selfie check again. Existing badges stay until a person is reviewed or removes them.',
        style: TextStyle(color: muted, fontSize: 13),
      ),
      const SizedBox(height: 10),
      FilledButton.icon(
        onPressed: _busy ? null : _send,
        icon: const Icon(Icons.verified_outlined),
        label: const Text('Send re-verification push to all users'),
      ),
      if (_msg != null) Padding(padding: const EdgeInsets.only(top: 8), child: Text(_msg!)),
    ],
  );
}

const _outcomeTabs = <(String?, String)>[
  (null, 'All'),
  ('approved', 'Approved'),
  ('pending', 'Pending review'),
  ('held', 'Held (not scanned)'),
  ('rejected', 'Rejected'),
  ('malware', 'Malware alerts'),
];

String _reasonText(String? r) => switch (r) {
  'explicit_content' => 'Nudity or explicit content',
  'security_threat' => 'Potential security threat',
  'unsupported_format' => 'Unsupported format',
  'too_large' => 'Too large',
  'invalid_image' => 'Invalid or corrupted image',
  'manual_review' => 'Needs a person to look',
  'scan_unavailable' => 'Waiting for the security scan',
  null => '',
  _ => r.replaceAll('_', ' '),
};

Color _outcomeColor(String o) => switch (o) {
  'approved' => okGreen,
  'pending' || 'held' => warnAmber,
  _ => const Color(0xFFFF4D4D),
};

/// Every upload attempt: approved, held, pending, rejected, malware. Review of uncertain photos stays on "Photo review",
/// where a photo that has not passed the security scan cannot be approved (the database refuses it).
class PhotoSafetyPage extends StatefulWidget {
  const PhotoSafetyPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<PhotoSafetyPage> createState() => _PhotoSafetyPageState();
}

class _PhotoSafetyPageState extends State<PhotoSafetyPage> {
  String? _outcome;

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Photo safety',
    subtitle: 'Every photo upload: format and security checks, malware scan and content moderation.',
    children: [
      SectionCard(
        title: 'Last 24 hours',
        child: Loader<List<UploadStat>>(
          load: widget.api.uploadStats,
          builder: (context, stats, reload) => Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              for (final s in stats) StatTile(label: s.outcome, value: '${s.last24h}'),
              if (stats.isEmpty) const Text('No uploads yet.', style: TextStyle(color: muted)),
            ],
          ),
        ),
      ),
      SectionCard(
        title: 'History',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final t in _outcomeTabs)
                  ChoiceChip(label: Text(t.$2), selected: _outcome == t.$1, onSelected: (_) => setState(() => _outcome = t.$1)),
              ],
            ),
            const SizedBox(height: 12),
            Loader<List<UploadAuditRow>>(
              key: ValueKey(_outcome),
              load: () => widget.api.uploadAudit(outcome: _outcome),
              builder: (context, rows, reload) => rows.isEmpty
                  ? const Padding(
                      padding: EdgeInsets.all(8),
                      child: Text('Nothing here.', style: TextStyle(color: muted)),
                    )
                  : Column(
                      children: [
                        for (final r in rows)
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: StatusChip(r.outcome, color: _outcomeColor(r.outcome)),
                            title: Text(
                              '${r.name.isEmpty ? 'User' : r.name} · ${_short(r.userId)}',
                              style: const TextStyle(fontWeight: FontWeight.w600),
                            ),
                            subtitle: Text(
                              [
                                r.createdAt.toLocal().toString().substring(0, 16),
                                r.kind,
                                _reasonText(r.reason),
                                if (r.scan != null) 'scan: ${r.scan}',
                                for (final e in r.labels.entries)
                                  if (e.key != 'provider' && e.key != 'scan' && e.key != 'intended') '${e.key} ${e.value}',
                              ].where((x) => x.isNotEmpty).join(' · '),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    ],
  );
}
