import 'package:flutter/material.dart';

import 'api.dart';
import 'models_mod.dart';
import 'pages/data_migration.dart';
import 'pages/fun_lines.dart';
import 'pages/integrations.dart';
import 'pages/moderation.dart';
import 'pages/notifications.dart';
import 'pages/premium.dart';
import 'pages/safety.dart';
import 'pages/support.dart';
import 'pages/vouby_messages.dart';
import 'ui.dart';

class _Dest {
  const _Dest(this.label, this.icon, this.group, this.adminOnly, this.build, {this.isNew = false, this.badge});
  final String label;
  final IconData icon;
  final String group;
  final bool adminOnly;
  final bool isNew;

  /// Which overview counter to show next to the name (null for none).
  final int Function(Overview o)? badge;
  final Widget Function(AdminApi api) build;
}

/// Built per session: some pages need to jump to others and know the role.
/// Every page of the earlier dashboard is still here, under clearer groups.
List<_Dest> _destinations(bool isAdmin, void Function(String) go) => [
  _Dest('Overview', Icons.space_dashboard_outlined, 'Dashboard', false, (a) => OverviewPage(api: a, onGo: go)),
  _Dest('Users', Icons.people_outline, 'People', false, (a) => UsersPage(api: a, isAdmin: isAdmin)),
  _Dest(
    'Suspended accounts',
    Icons.pause_circle_outline,
    'People',
    false,
    (a) => SuspendedPage(api: a, isAdmin: isAdmin),
    badge: (o) => o.n('suspended') + o.n('restricted') + o.n('banned') + o.n('removal_pending'),
  ),
  _Dest('Verification', Icons.verified_outlined, 'People', false, (a) => VerificationPage(api: a)),
  _Dest('Premium', Icons.workspace_premium_outlined, 'People', true, (a) => PremiumPage(api: a), isNew: true),
  _Dest(
    'Reports',
    Icons.flag_outlined,
    'Safety',
    false,
    (a) => ReportsQueuePage(api: a, isAdmin: isAdmin),
    badge: (o) => o.n('open_reports'),
  ),
  _Dest('Photo review', Icons.image_outlined, 'Safety', false, (a) => MediaReviewPage(api: a)),
  _Dest('Security events', Icons.shield_outlined, 'Safety', false, (a) => SecurityPage(api: a)),
  _Dest('Audit log', Icons.history, 'Safety', false, (a) => AuditPage(api: a)),
  _Dest(
    'Support tickets',
    Icons.support_agent_outlined,
    'Support',
    false,
    (a) => SupportPage(api: a),
    badge: (o) => o.n('open_tickets'),
  ),
  _Dest('Auto-replies', Icons.smart_toy_outlined, 'Support', true, (a) => AutoReplyPage(api: a)),
  _Dest('Notifications', Icons.notifications_outlined, 'Engage', true, (a) => NotificationsPage(api: a)),
  _Dest('Vouby messages', Icons.campaign_outlined, 'Engage', true, (a) => VoubyMessagesPage(api: a), isNew: true),
  _Dest('Fun lines & calling', Icons.celebration_outlined, 'Engage', true, (a) => FunLinesPage(api: a)),
  _Dest('Staff', Icons.badge_outlined, 'System', true, (a) => StaffPage(api: a)),
  _Dest('Integrations & credentials', Icons.key_outlined, 'System', true, (a) => IntegrationsPage(api: a)),
  _Dest('Database & Data Migration', Icons.storage_outlined, 'System', true, (a) => DataMigrationPage(api: a)),
];

/// Full sidebar on wide screens, icon rail on tablets, drawer on phones. Settings pages are for admins; moderators see
/// Safety, People and Support only (the database enforces this too).
class AdminShell extends StatefulWidget {
  const AdminShell({super.key, required this.api, required this.isAdmin});
  final AdminApi api;
  final bool isAdmin;

  @override
  State<AdminShell> createState() => _AdminShellState();
}

class _AdminShellState extends State<AdminShell> {
  static const _keepFor = Duration(seconds: 90); // a page revisited sooner than this is shown as it was, not reloaded

  String _label = 'Overview';
  final _search = TextEditingController();
  final _built = <String, ({Widget page, DateTime at})>{};
  int _rev = 0;
  Overview? _counts;
  DateTime? _countsAt;
  final _scaffold = GlobalKey<ScaffoldState>();

  List<_Dest> get _all => [
    for (final d in _destinations(widget.isAdmin, _go))
      if (widget.isAdmin || !d.adminOnly) d,
  ];

  @override
  void initState() {
    super.initState();
    _loadCounts();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _loadCounts() async {
    final last = _countsAt;
    if (last != null && DateTime.now().difference(last) < const Duration(seconds: 120)) return;
    _countsAt = DateTime.now();
    try {
      final o = await widget.api.overview();
      if (mounted) setState(() => _counts = o);
    } catch (_) {
      // The badges are a convenience; the pages show their own errors.
    }
  }

  void _go(String label) {
    if (_all.every((d) => d.label != label)) return;
    final old = _built[_label];
    if (old != null && DateTime.now().difference(old.at) > _keepFor) _built.remove(_label);
    setState(() => _label = label);
    _loadCounts();
  }

  Widget _page(_Dest d) {
    final hit = _built[d.label];
    if (hit != null && DateTime.now().difference(hit.at) <= _keepFor) return hit.page;
    final page = KeyedSubtree(key: ValueKey('${d.label}#${_rev++}'), child: d.build(widget.api));
    _built[d.label] = (page: page, at: DateTime.now());
    return page;
  }

  Widget _nav({required bool rail, required bool inDrawer}) {
    return StatefulBuilder(
      builder: (context, setLocal) {
        final q = _search.text.trim().toLowerCase();
        final items = [
          for (final d in _all)
            if (q.isEmpty || d.label.toLowerCase().contains(q) || d.group.toLowerCase().contains(q)) d,
        ];
        String? group;
        return ListView(
          padding: EdgeInsets.symmetric(vertical: 14, horizontal: rail ? 8 : 10),
          children: [
            Padding(
              padding: EdgeInsets.fromLTRB(rail ? 0 : 10, 2, rail ? 0 : 10, 14),
              child: Row(
                mainAxisAlignment: rail ? MainAxisAlignment.center : MainAxisAlignment.start,
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(color: accent, borderRadius: BorderRadius.circular(10)),
                    alignment: Alignment.center,
                    child: const Text(
                      'V',
                      style: TextStyle(fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                  if (!rail) ...[
                    const SizedBox(width: 10),
                    const Flexible(
                      child: Text(
                        'Vouby admin',
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, letterSpacing: -0.3),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (!rail)
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 0, 4, 6),
                child: TextField(
                  controller: _search,
                  onChanged: (_) => setLocal(() {}),
                  decoration: const InputDecoration(prefixIcon: Icon(Icons.search, size: 18), hintText: 'Find a page'),
                ),
              ),
            for (final d in items) ...[
              if (!rail && d.group != group)
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 16, 12, 6),
                  child: Text(
                    (group = d.group).toUpperCase(),
                    style: const TextStyle(color: muted, fontSize: 11, letterSpacing: 1, fontWeight: FontWeight.w600),
                  ),
                ),
              if (rail && d.group != group) ...[
                if (group != null) const Divider(height: 18),
                () {
                  group = d.group;
                  return const SizedBox.shrink();
                }(),
              ],
              _item(d, rail: rail, inDrawer: inDrawer),
            ],
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text('No page matches.', style: TextStyle(color: muted)),
              ),
            const Divider(height: 32),
            rail
                ? IconButton(tooltip: 'Sign out', onPressed: widget.api.signOut, icon: const Icon(Icons.logout, size: 20))
                : ListTile(
                    dense: true,
                    leading: const Icon(Icons.logout, size: 20),
                    title: Text(widget.api.identity ?? 'Sign out', overflow: TextOverflow.ellipsis),
                    subtitle: const Text('Sign out'),
                    onTap: widget.api.signOut,
                  ),
          ],
        );
      },
    );
  }

  Widget _item(_Dest d, {required bool rail, required bool inDrawer}) {
    final selected = d.label == _label;
    final n = _counts == null ? 0 : (d.badge?.call(_counts!) ?? 0);
    void tap() {
      _go(d.label);
      if (inDrawer) _scaffold.currentState?.closeDrawer();
    }

    if (rail) {
      return Tooltip(
        message: d.label,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: tap,
          child: Container(
            height: 44,
            margin: const EdgeInsets.symmetric(vertical: 2),
            decoration: BoxDecoration(
              color: selected ? accent.withValues(alpha: 0.14) : null,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Badge(
              isLabelVisible: n > 0,
              label: Text('$n'),
              backgroundColor: accent,
              child: Icon(d.icon, size: 21, color: selected ? accent : muted),
            ),
          ),
        ),
      );
    }
    return ListTile(
      dense: true,
      selected: selected,
      selectedColor: accent,
      selectedTileColor: accent.withValues(alpha: 0.12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Icon(d.icon, size: 20),
      title: Text(d.label, overflow: TextOverflow.ellipsis),
      trailing: d.isNew
          ? const StatusChip('NEW', color: accent)
          : (n > 0
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(color: selected ? accent : hair, borderRadius: BorderRadius.circular(99)),
                    child: Text(
                      '$n',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: selected ? Colors.white : muted),
                    ),
                  )
                : null),
      onTap: tap,
    );
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final wide = width >= 1000, tablet = width >= 600 && !wide, narrow = width < 600;
    final all = _all;
    final dest = all.firstWhere((d) => d.label == _label, orElse: () => all.first);
    final index = all.indexOf(dest);

    final body = Column(
      children: [
        if (widget.api.isDemo)
          Container(
            width: double.infinity,
            color: warnAmber.withValues(alpha: 0.15),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: const Text(
              'Sample data preview — not connected to the live database.',
              style: TextStyle(color: warnAmber, fontWeight: FontWeight.w600),
            ),
          ),
        Expanded(
          child: IndexedStack(
            index: index,
            children: [for (final d in all) d == dest || _built.containsKey(d.label) ? _page(d) : const SizedBox.shrink()],
          ),
        ),
      ],
    );

    Widget topBar() => Container(
      height: 56,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: context.panelColor,
        border: const Border(bottom: BorderSide(color: hair)),
      ),
      child: Row(
        children: [
          if (!wide)
            IconButton(tooltip: 'Menu', icon: const Icon(Icons.menu), onPressed: () => _scaffold.currentState?.openDrawer()),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              dest.label,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
            ),
          ),
          if (widget.api.isDemo && !narrow) const StatusChip('Sample data', color: accent),
          ValueListenableBuilder<ThemeMode>(
            valueListenable: themeMode,
            builder: (context, mode, _) => IconButton(
              tooltip: switch (mode) {
                ThemeMode.light => 'Light look (tap for dark)',
                ThemeMode.dark => 'Dark look (tap for automatic)',
                ThemeMode.system => 'Automatic look (tap for light)',
              },
              icon: Icon(switch (mode) {
                ThemeMode.light => Icons.light_mode_outlined,
                ThemeMode.dark => Icons.dark_mode_outlined,
                ThemeMode.system => Icons.brightness_auto_outlined,
              }),
              onPressed: () => themeMode.value = switch (mode) {
                ThemeMode.system => ThemeMode.light,
                ThemeMode.light => ThemeMode.dark,
                ThemeMode.dark => ThemeMode.system,
              },
            ),
          ),
        ],
      ),
    );

    return Scaffold(
      key: _scaffold,
      drawer: wide
          ? null
          : Drawer(
              backgroundColor: context.panelColor,
              child: SafeArea(child: _nav(rail: false, inDrawer: true)),
            ),
      body: SafeArea(
        child: Row(
          children: [
            if (wide)
              SizedBox(
                width: 264,
                child: Material(
                  color: context.panelColor,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      border: Border(right: BorderSide(color: hair)),
                    ),
                    child: _nav(rail: false, inDrawer: false),
                  ),
                ),
              ),
            if (tablet)
              SizedBox(
                width: 72,
                child: Material(
                  color: context.panelColor,
                  child: DecoratedBox(
                    decoration: const BoxDecoration(
                      border: Border(right: BorderSide(color: hair)),
                    ),
                    child: _nav(rail: true, inDrawer: false),
                  ),
                ),
              ),
            Expanded(
              child: Column(
                children: [
                  topBar(),
                  Expanded(child: body),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
