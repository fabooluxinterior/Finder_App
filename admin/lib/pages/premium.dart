import 'dart:async';

import 'package:flutter/material.dart';

import '../api.dart';
import '../models_premium.dart';
import '../ui.dart';

const _red = Color(0xFFFF5468);

Color _statusColor(PremiumStatus s) => switch (s) {
  PremiumStatus.active => okGreen,
  PremiumStatus.lifetime => accent,
  PremiumStatus.expiringSoon => warnAmber,
  PremiumStatus.expired => muted,
  PremiumStatus.revoked => _red,
};

String _fmtDay(DateTime? d) {
  if (d == null) return 'Never';
  const m = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
  return '${d.day.toString().padLeft(2, '0')} ${m[d.month - 1]} ${d.year}';
}

String _fmtStamp(DateTime d) => '${_fmtDay(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// Premium management: give people complimentary Premium (with Fast-Track), see who has it, revoke it, read the history.
/// Complimentary access is kept apart from paid plans on the server; nothing here touches a purchase.
class PremiumPage extends StatefulWidget {
  const PremiumPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<PremiumPage> createState() => _PremiumPageState();
}

class _PremiumPageState extends State<PremiumPage> {
  int _tab = 0;
  int _gen = 0; // bumps after a grant or revoke so the counters, list and history reload

  Future<void> _grant() async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => GrantPremiumDialog(api: widget.api),
    );
    if (done == true && mounted) setState(() => _gen++);
  }

  @override
  Widget build(BuildContext context) => PageFrame(
    title: 'Premium',
    subtitle: 'Give complimentary Premium and Fast-Track to chosen people. This is separate from anything they paid for.',
    actions: [FilledButton.icon(onPressed: _grant, icon: const Icon(Icons.add, size: 18), label: const Text('Grant Premium'))],
    children: [
      Loader<PremiumOverview>(
        key: ValueKey('ov$_gen'),
        load: widget.api.premiumOverview,
        builder: (context, o, _) => Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            StatTile(label: 'Total members', value: '${o.total}'),
            StatTile(label: 'Active', value: '${o.active}', color: okGreen),
            StatTile(label: 'Expired', value: '${o.expired + o.revoked}'),
            StatTile(label: 'Lifetime', value: '${o.lifetime}', color: accent),
            StatTile(label: 'Expiring in 30 days', value: '${o.expiringSoon}', color: warnAmber),
            StatTile(label: 'Granted in 7 days', value: '${o.recent}'),
          ],
        ),
      ),
      const SizedBox(height: 18),
      _Tabs(
        labels: const ['Members', 'Activity history', 'How it works'],
        index: _tab,
        onChanged: (i) => setState(() => _tab = i),
      ),
      const SizedBox(height: 14),
      if (_tab == 0) _Members(key: ValueKey('m$_gen'), api: widget.api, onChanged: () => setState(() => _gen++)),
      if (_tab == 1) _History(key: ValueKey('h$_gen'), api: widget.api),
      if (_tab == 2) const _Rules(),
    ],
  );
}

class _Tabs extends StatelessWidget {
  const _Tabs({required this.labels, required this.index, required this.onChanged});
  final List<String> labels;
  final int index;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    scrollDirection: Axis.horizontal,
    child: Container(
      decoration: const BoxDecoration(
        border: Border(bottom: BorderSide(color: hair)),
      ),
      child: Row(
        children: [
          for (final (i, l) in labels.indexed)
            InkWell(
              onTap: () => onChanged(i),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: i == index ? accent : Colors.transparent, width: 2)),
                ),
                child: Text(
                  l,
                  style: TextStyle(fontWeight: FontWeight.w600, color: i == index ? Colors.white : muted),
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

// ---------------------------------------------------------------------------------------------------- members

class _Members extends StatefulWidget {
  const _Members({super.key, required this.api, required this.onChanged});
  final AdminApi api;
  final VoidCallback onChanged;

  @override
  State<_Members> createState() => _MembersState();
}

class _MembersState extends State<_Members> {
  static const _size = 25;
  final _search = TextEditingController();
  Timer? _debounce;
  String _filter = 'all', _sort = 'expiry';
  int _page = 0;
  late Future<PremiumMemberPage> _f = _load();

  Future<PremiumMemberPage> _load() =>
      widget.api.premiumMembers(query: _search.text, filter: _filter, sort: _sort, offset: _page * _size, limit: _size);

  void _reload() => setState(() => _f = _load());

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  Future<void> _revoke(PremiumMember m) async {
    final done = await showDialog<bool>(
      context: context,
      builder: (_) => RevokePremiumDialog(api: widget.api, member: m),
    );
    if (done == true) widget.onChanged();
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 320,
            child: TextField(
              controller: _search,
              decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Search by name or user ID'),
              onChanged: (_) {
                _debounce?.cancel();
                _debounce = Timer(const Duration(milliseconds: 350), () {
                  _page = 0;
                  if (mounted) _reload();
                });
              },
            ),
          ),
          _Drop(
            value: _filter,
            items: const {
              'all': 'All members',
              'active': 'Active',
              'expired': 'Expired or revoked',
              'lifetime': 'Lifetime',
              '3m': '3 months',
              '6m': '6 months',
              '1y': '1 year',
            },
            onChanged: (v) {
              _filter = v;
              _page = 0;
              _reload();
            },
          ),
          _Drop(
            value: _sort,
            items: const {'expiry': 'Sort: expiry', 'name': 'Sort: name', 'granted': 'Sort: newest'},
            onChanged: (v) {
              _sort = v;
              _page = 0;
              _reload();
            },
          ),
        ],
      ),
      const SizedBox(height: 12),
      FutureBuilder<PremiumMemberPage>(
        future: _f,
        builder: (context, s) {
          if (s.hasError) {
            return Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  const Icon(Icons.error_outline, color: accent, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text('${s.error}', style: const TextStyle(color: muted)),
                  ),
                  TextButton(onPressed: _reload, child: const Text('Retry')),
                ],
              ),
            );
          }
          if (!s.hasData) {
            return const Padding(
              padding: EdgeInsets.all(28),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final page = s.data!;
          if (page.rows.isEmpty) {
            return const Padding(
              padding: EdgeInsets.all(20),
              child: Text('No members match. Try another search or filter.', style: TextStyle(color: muted)),
            );
          }
          final from = _page * _size + 1, to = _page * _size + page.rows.length;
          return Card(
            child: Column(
              children: [
                LayoutBuilder(
                  builder: (context, box) {
                    final wide = box.maxWidth >= 760;
                    return Column(
                      children: [
                        if (wide) const _HeadRow(),
                        for (final m in page.rows) ...[
                          if (wide) const Divider(height: 1),
                          wide ? _WideRow(m: m, onRevoke: () => _revoke(m)) : _CardRow(m: m, onRevoke: () => _revoke(m)),
                          if (!wide) const Divider(height: 1),
                        ],
                      ],
                    );
                  },
                ),
                Padding(
                  padding: const EdgeInsets.all(12),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      Text('$from–$to of ${page.total}', style: const TextStyle(color: muted, fontSize: 13)),
                      OutlinedButton(
                        onPressed: _page == 0
                            ? null
                            : () {
                                _page--;
                                _reload();
                              },
                        child: const Text('Previous'),
                      ),
                      OutlinedButton(
                        onPressed: to >= page.total
                            ? null
                            : () {
                                _page++;
                                _reload();
                              },
                        child: const Text('Next'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    ],
  );
}

class _Drop extends StatelessWidget {
  const _Drop({required this.value, required this.items, required this.onChanged});
  final String value;
  final Map<String, String> items;
  final ValueChanged<String> onChanged;

  @override
  Widget build(BuildContext context) => ConstrainedBox(
    constraints: const BoxConstraints(maxWidth: 230),
    child: DropdownButtonHideUnderline(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          border: Border.all(color: hair),
          borderRadius: BorderRadius.circular(8),
        ),
        child: DropdownButton<String>(
          isExpanded: true,
          value: value,
          borderRadius: BorderRadius.circular(12),
          items: [
            for (final e in items.entries)
              DropdownMenuItem(
                value: e.key,
                child: Text(e.value, overflow: TextOverflow.ellipsis),
              ),
          ],
          onChanged: (v) {
            if (v != null) onChanged(v);
          },
        ),
      ),
    ),
  );
}

const _cols = [3, 2, 2, 2, 2, 2];

class _HeadRow extends StatelessWidget {
  const _HeadRow();
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
    child: Row(
      children: [
        for (final (i, l) in const ['MEMBER', 'STATUS', 'LENGTH', 'ACTIVATED', 'EXPIRES', ''].indexed)
          Expanded(
            flex: _cols[i],
            child: Text(
              l,
              style: const TextStyle(color: muted, fontSize: 11, letterSpacing: 0.8, fontWeight: FontWeight.w600),
            ),
          ),
      ],
    ),
  );
}

class _Who extends StatelessWidget {
  const _Who(this.m);
  final PremiumMember m;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      CircleAvatar(radius: 17, backgroundColor: hair, child: Text(m.name.isEmpty ? '?' : m.name[0].toUpperCase())),
      const SizedBox(width: 10),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              m.name,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            Text(
              '${m.userId.length > 8 ? '${m.userId.substring(0, 8)}…' : m.userId}${m.phone == null ? '' : ' · ${m.phone}'}',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: muted, fontSize: 12),
            ),
          ],
        ),
      ),
    ],
  );
}

Widget _action(PremiumMember m, VoidCallback onRevoke) => m.status.isLive
    ? OutlinedButton(
        onPressed: onRevoke,
        style: OutlinedButton.styleFrom(
          foregroundColor: _red,
          side: const BorderSide(color: _red),
        ),
        child: const Text('Revoke'),
      )
    : const SizedBox.shrink();

class _WideRow extends StatelessWidget {
  const _WideRow({required this.m, required this.onRevoke});
  final PremiumMember m;
  final VoidCallback onRevoke;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
    child: Row(
      children: [
        Expanded(flex: _cols[0], child: _Who(m)),
        Expanded(
          flex: _cols[1],
          child: Align(
            alignment: Alignment.centerLeft,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: StatusChip(m.status.label, color: _statusColor(m.status)),
            ),
          ),
        ),
        Expanded(flex: _cols[2], child: Text(m.duration.label)),
        Expanded(
          flex: _cols[3],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_fmtDay(m.grantedAt)),
              if (m.grantedBy != null)
                Text(
                  'by ${m.grantedBy}',
                  style: const TextStyle(color: muted, fontSize: 11.5),
                  overflow: TextOverflow.ellipsis,
                ),
            ],
          ),
        ),
        Expanded(flex: _cols[4], child: Text(_fmtDay(m.expiresAt))),
        Expanded(
          flex: _cols[5],
          child: Align(alignment: Alignment.centerRight, child: _action(m, onRevoke)),
        ),
      ],
    ),
  );
}

class _CardRow extends StatelessWidget {
  const _CardRow({required this.m, required this.onRevoke});
  final PremiumMember m;
  final VoidCallback onRevoke;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(14),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _Who(m),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            StatusChip(m.status.label, color: _statusColor(m.status)),
            Text(m.duration.label, style: const TextStyle(color: muted)),
            Text('Expires ${_fmtDay(m.expiresAt)}', style: const TextStyle(color: muted)),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          'Activated ${_fmtDay(m.grantedAt)}${m.grantedBy == null ? '' : ' by ${m.grantedBy}'}',
          style: const TextStyle(color: muted, fontSize: 12),
        ),
        if (m.status.isLive) ...[const SizedBox(height: 10), _action(m, onRevoke)],
      ],
    ),
  );
}

// ---------------------------------------------------------------------------------------------------- history

class _History extends StatefulWidget {
  const _History({super.key, required this.api});
  final AdminApi api;
  @override
  State<_History> createState() => _HistoryState();
}

class _HistoryState extends State<_History> {
  final _rows = <PremiumEvent>[];
  bool _loading = true, _more = true;
  Object? _error;

  @override
  void initState() {
    super.initState();
    _next();
  }

  Future<void> _next() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final r = await widget.api.premiumHistory(offset: _rows.length);
      if (!mounted) return;
      setState(() {
        _rows.addAll(r);
        _more = r.length >= 50;
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e;
          _loading = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_rows.isEmpty && _loading) {
      return const Padding(
        padding: EdgeInsets.all(28),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _rows.isEmpty) {
      return Row(
        children: [
          Expanded(
            child: Text('$_error', style: const TextStyle(color: muted)),
          ),
          TextButton(onPressed: _next, child: const Text('Retry')),
        ],
      );
    }
    if (_rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Text('Nothing has happened yet.', style: TextStyle(color: muted)),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Card(
          child: Column(
            children: [
              for (final (i, e) in _rows.indexed) ...[
                if (i > 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          StatusChip(
                            switch (e.event) {
                              'granted' => 'Granted',
                              'revoked' => 'Revoked',
                              _ => 'Expired',
                            },
                            color: switch (e.event) {
                              'granted' => okGreen,
                              'revoked' => _red,
                              _ => muted,
                            },
                          ),
                          Text(e.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                          Text(_fmtStamp(e.at), style: const TextStyle(color: muted, fontSize: 12.5)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(switch (e.event) {
                        'granted' => '${e.duration.label}${e.expiresAt == null ? '' : ' · ends ${_fmtDay(e.expiresAt)}'}',
                        'revoked' => 'Was ${e.previousStatus ?? 'active'}, now revoked',
                        _ => 'Ended automatically (${e.duration.label})',
                      }, style: const TextStyle(color: muted)),
                      if (e.reason != null && e.event == 'revoked')
                        Text('Reason: ${e.reason}', style: const TextStyle(color: muted)),
                      Text('By ${e.actor ?? 'the system'}', style: const TextStyle(color: muted, fontSize: 12)),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        if (_more)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Center(
              child: OutlinedButton(onPressed: _loading ? null : _next, child: Text(_loading ? 'Loading…' : 'Load more')),
            ),
          ),
        const SizedBox(height: 10),
        const Text(
          'History is never deleted. Revoked and expired entries stay here for the audit trail.',
          style: TextStyle(color: muted, fontSize: 12.5),
        ),
      ],
    );
  }
}

// ---------------------------------------------------------------------------------------------------- rules

class _Rules extends StatelessWidget {
  const _Rules();
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: const [
      SectionCard(
        title: 'How long it lasts',
        subtitle:
            'The server works out the end date and switches access off by itself. It does not depend on this page being open.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('3 months — ends after 3 calendar months'),
            Text('6 months — ends after 6 calendar months'),
            Text('1 year — ends after 12 calendar months'),
            Text('Lifetime — never ends by itself'),
          ],
        ),
      ),
      SectionCard(
        title: 'Separate from paid plans',
        subtitle: 'Complimentary Premium is kept apart from anything a person paid for.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• Granting never changes a paid subscription or its dates.'),
            Text('• Revoking never cancels a paid subscription.'),
            Text('• If someone has both, they keep access while either is valid.'),
            Text('• Payment history is never touched.'),
          ],
        ),
      ),
      SectionCard(
        title: 'Private to the member',
        subtitle: 'The Premium card is shown only to the account owner and to admins.',
        child: Text(
          'Other people never see it in profiles, previews, search or any public data. This is enforced on the server.',
        ),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------------- grant

class GrantPremiumDialog extends StatefulWidget {
  const GrantPremiumDialog({super.key, required this.api});
  final AdminApi api;
  @override
  State<GrantPremiumDialog> createState() => _GrantPremiumDialogState();
}

class _GrantPremiumDialogState extends State<GrantPremiumDialog> {
  int _step = 0;
  final _q = TextEditingController();
  Timer? _debounce;
  List<PremiumCandidate> _found = const [];
  bool _searching = false;
  final _picked = <String, String>{}; // id → name
  PremiumDuration _dur = PremiumDuration.sixMonths;
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _onSearch(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      if (v.trim().length < 2) {
        if (mounted) setState(() => _found = const []);
        return;
      }
      setState(() => _searching = true);
      try {
        final r = await widget.api.premiumCandidates(v);
        if (mounted) {
          setState(() {
            _found = r;
            _searching = false;
            _error = null;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _searching = false;
            _error = '$e';
          });
        }
      }
    });
  }

  Future<void> _confirm() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await widget.api.grantPremium(_picked.keys.toList(), _dur);
      if (!mounted) return;
      Navigator.pop(context, true);
      toast(
        context,
        r.skipped.isEmpty
            ? 'Premium granted to ${r.granted}.'
            : 'Premium granted to ${r.granted}. ${r.skipped.length} skipped (already has it).',
      );
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final steps = ['People', 'Length', 'Review'];
    return Dialog(
      insetPadding: const EdgeInsets.all(12),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 560, maxHeight: 640),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  for (final (i, l) in steps.indexed) ...[
                    if (i > 0) const Icon(Icons.chevron_right, size: 16, color: muted),
                    Text(
                      '${i + 1} $l',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: i == _step ? Colors.white : muted),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 14),
              Flexible(child: SingleChildScrollView(child: _body())),
              if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: const TextStyle(color: _red))],
              const SizedBox(height: 14),
              _actions(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _body() {
    switch (_step) {
      case 0:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Who should get Premium?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            TextField(
              controller: _q,
              autofocus: true,
              onChanged: _onSearch,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Search by name or user ID (2+ letters)',
              ),
            ),
            const SizedBox(height: 10),
            if (_searching) const LinearProgressIndicator(),
            for (final c in _found)
              CheckboxListTile(
                value: _picked.containsKey(c.userId),
                onChanged: c.hasActive
                    ? null
                    : (v) => setState(() {
                        if (v == true) {
                          _picked[c.userId] = c.name;
                        } else {
                          _picked.remove(c.userId);
                        }
                      }),
                title: Text(c.name),
                subtitle: Text(c.hasActive ? 'Already has Premium' : (c.city ?? c.userId)),
                controlAffinity: ListTileControlAffinity.trailing,
                contentPadding: EdgeInsets.zero,
              ),
            if (_picked.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('Selected', style: TextStyle(color: muted, fontSize: 12.5)),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  for (final e in _picked.entries)
                    InputChip(label: Text(e.value), onDeleted: () => setState(() => _picked.remove(e.key))),
                ],
              ),
            ],
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('How long?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            RadioGroup<PremiumDuration>(
              groupValue: _dur,
              onChanged: (v) => setState(() => _dur = v ?? _dur),
              child: Column(
                children: [
                  for (final d in PremiumDuration.values)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        decoration: BoxDecoration(
                          border: Border.all(color: d == _dur ? accent : hair, width: 1.5),
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: RadioListTile<PremiumDuration>(
                          value: d,
                          title: Text(d.label, style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text(
                            d == PremiumDuration.lifetime ? 'Never expires' : 'Ends ${_fmtDay(d.endsFrom(DateTime.now()))}',
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ],
        );
      default:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Review and confirm', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            _kv('People', _picked.values.join(', ')),
            _kv('Length', _dur.label),
            _kv('Ends', _dur == PremiumDuration.lifetime ? 'Never' : _fmtDay(_dur.endsFrom(DateTime.now()))),
            _kv('Includes', 'Premium and Fast-Track, no payment'),
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: okGreen.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
              child: const Text('Their paid plans, if any, stay exactly as they are.', style: TextStyle(color: okGreen)),
            ),
          ],
        );
    }
  }

  Widget _kv(String k, String v) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 4),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 84,
          child: Text(k, style: const TextStyle(color: muted)),
        ),
        Expanded(child: Text(v)),
      ],
    ),
  );

  Widget _actions() => Row(
    children: [
      if (_step == 0) Text('${_picked.length} selected', style: const TextStyle(color: muted)),
      const Spacer(),
      TextButton(
        onPressed: _busy ? null : () => _step == 0 ? Navigator.pop(context, false) : setState(() => _step--),
        child: Text(_step == 0 ? 'Cancel' : 'Back'),
      ),
      const SizedBox(width: 8),
      FilledButton(
        onPressed: _busy || (_step == 0 && _picked.isEmpty) ? null : () => _step == 2 ? _confirm() : setState(() => _step++),
        child: Text(_step == 2 ? (_busy ? 'Granting…' : 'Grant Premium') : (_step == 1 ? 'Review' : 'Next')),
      ),
    ],
  );
}

// ---------------------------------------------------------------------------------------------------- revoke

class RevokePremiumDialog extends StatefulWidget {
  const RevokePremiumDialog({super.key, required this.api, required this.member});
  final AdminApi api;
  final PremiumMember member;
  @override
  State<RevokePremiumDialog> createState() => _RevokePremiumDialogState();
}

class _RevokePremiumDialogState extends State<RevokePremiumDialog> {
  final _reason = TextEditingController();
  bool _final = false, _busy = false;
  String? _error;

  @override
  void dispose() {
    _reason.dispose();
    super.dispose();
  }

  Future<void> _go() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.api.revokePremium(widget.member.userId, _reason.text.trim());
      if (!mounted) return;
      Navigator.pop(context, true);
      toast(context, 'Premium revoked for ${widget.member.name}.');
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = '$e';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.member;
    final ok = _reason.text.trim().length >= 3;
    return AlertDialog(
      title: Text(_final ? 'Final confirmation' : 'Revoke Premium for ${m.name}?'),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!_final) ...[
                const Text(
                  'Their complimentary Premium and Fast-Track stop at once and the card disappears from their account. '
                  'Anything they paid for is not touched.',
                  style: TextStyle(color: muted, height: 1.4),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _reason,
                  maxLength: 300,
                  minLines: 2,
                  maxLines: 4,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(labelText: 'Reason (required)', hintText: 'Why is access being removed?'),
                ),
              ] else ...[
                Text('Person: ${m.name}'),
                Text('Was: ${m.duration.label} · ${m.status.label}'),
                Text('Reason: ${_reason.text.trim()}'),
                const SizedBox(height: 10),
                const Text(
                  'This is recorded in the history with your name. You can grant Premium again later.',
                  style: TextStyle(color: muted),
                ),
              ],
              if (_error != null) ...[const SizedBox(height: 8), Text(_error!, style: const TextStyle(color: _red))],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => _final ? setState(() => _final = false) : Navigator.pop(context, false),
          child: Text(_final ? 'Back' : 'Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: _red),
          onPressed: _busy || !ok ? null : () => _final ? _go() : setState(() => _final = true),
          child: Text(_final ? (_busy ? 'Revoking…' : 'Revoke Premium') : 'Continue'),
        ),
      ],
    );
  }
}
