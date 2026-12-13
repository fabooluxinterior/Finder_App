import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../models/support.dart';
import '../../providers.dart';
import 'my_tickets_screen.dart';
import 'raise_ticket_screen.dart';
import 'support_chat_screen.dart';

IconData supportIcon(SupportCategory c) => switch (c) {
  SupportCategory.account => PhosphorIconsRegular.user,
  SupportCategory.profile => PhosphorIconsRegular.camera,
  SupportCategory.discovery => PhosphorIconsRegular.heart,
  SupportCategory.chat => PhosphorIconsRegular.chatCircle,
  SupportCategory.subscription => PhosphorIconsRegular.sparkle,
  SupportCategory.privacy => PhosphorIconsRegular.shieldCheck,
  SupportCategory.safety => PhosphorIconsRegular.flag,
  SupportCategory.technical => PhosphorIconsRegular.lifebuoy,
  SupportCategory.other => PhosphorIconsRegular.lifebuoy,
};

/// Help & Support: search the FAQ, browse by topic, chat with the help assistant or open your tickets.
class HelpCenterScreen extends ConsumerStatefulWidget {
  const HelpCenterScreen({super.key});

  @override
  ConsumerState<HelpCenterScreen> createState() => _HelpCenterScreenState();
}

class _HelpCenterScreenState extends ConsumerState<HelpCenterScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  List<FaqEntry>? _results;
  bool _searching = false;

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    _debounce?.cancel();
    if (v.trim().length < 2) {
      setState(() => _results = null);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      setState(() => _searching = true);
      try {
        final r = await ref.read(backendProvider).supportFaqs(query: v.trim());
        if (mounted && _search.text.trim() == v.trim()) setState(() => _results = r);
      } catch (_) {
        if (mounted) setState(() => _results = const []);
      } finally {
        if (mounted) setState(() => _searching = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Scaffold(
      appBar: AppBar(title: const Text('Help & Support')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
        children: [
          TextField(
            controller: _search,
            onChanged: _onChanged,
            textInputAction: TextInputAction.search,
            decoration: InputDecoration(
              hintText: 'Search help',
              prefixIcon: Icon(PhosphorIconsRegular.magnifyingGlass, color: c.muted, size: 22),
              suffixIcon: _searching
                  ? const Padding(
                      padding: EdgeInsets.all(16),
                      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
                    )
                  : (_search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(PhosphorIconsRegular.x, size: 20),
                            tooltip: 'Clear',
                            onPressed: () {
                              _search.clear();
                              setState(() => _results = null);
                            },
                          )),
            ),
          ),
          const SizedBox(height: 16),
          if (_results != null) ...[
            if (_results!.isEmpty) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                child: Text(
                  'No answers found. Try the chat or create a support request.',
                  style: TextStyle(fontSize: 15, height: 1.4, color: c.muted),
                ),
              ),
              const _HelpActions(),
            ],
            for (final f in _results!) FaqTile(entry: f),
          ] else ...[
            const _SectionLabel('Help categories'),
            GridView.count(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              childAspectRatio: 1.45,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              children: [
                for (final cat in SupportCategoryX.helpTopics)
                  _CategoryCard(
                    icon: supportIcon(cat),
                    title: cat.label,
                    onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => FaqListScreen(category: cat))),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            const _SectionLabel('Need more help?'),
            const _HelpActions(),
          ],
        ],
      ),
    );
  }
}

/// "Chat with Vouby Support" and "My support requests": the two ways past the FAQ.
class _HelpActions extends StatelessWidget {
  const _HelpActions();
  @override
  Widget build(BuildContext context) => Column(
    children: [
      _Row(
        icon: PhosphorIconsRegular.chatCircle,
        title: 'Chat with Vouby Support',
        subtitle: 'Ask a question and get an answer straight away',
        accent: true,
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportChatScreen())),
      ),
      _Row(
        icon: PhosphorIconsRegular.envelopeSimple,
        title: 'My support requests',
        subtitle: 'Your requests and replies from our team',
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MyTicketsScreen())),
      ),
    ],
  );
}

class _SectionLabel extends StatelessWidget {
  const _SectionLabel(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(4, 4, 4, 10),
    child: Text(
      text.toUpperCase(),
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, letterSpacing: 0.5, color: context.fc.muted),
    ),
  );
}

class _CategoryCard extends StatelessWidget {
  const _CategoryCard({required this.icon, required this.title, required this.onTap});
  final IconData icon;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return InkWell(
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: c.hair),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Icon(icon, size: 22, color: c.ink2),
            Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, height: 1.25, color: c.ink),
            ),
          ],
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.icon, required this.title, required this.onTap, this.subtitle, this.accent = false});
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool accent;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: accent ? c.accentSoft : c.surface,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: accent ? c.accent.withValues(alpha: 0.5) : c.hair),
          ),
          child: Row(
            children: [
              Icon(icon, size: 22, color: accent ? c.accent : c.ink2),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600, height: 1.3, color: c.ink),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(subtitle!, style: TextStyle(fontSize: 13, height: 1.35, color: c.muted)),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Icon(PhosphorIconsRegular.caretRight, size: 18, color: c.muted),
            ],
          ),
        ),
      ),
    );
  }
}

class FaqTile extends StatelessWidget {
  const FaqTile({super.key, required this.entry});
  final FaqEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: c.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: BorderSide(color: c.hair),
        ),
        child: Theme(
          data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
          child: ExpansionTile(
            tilePadding: const EdgeInsets.symmetric(horizontal: 14),
            childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 14),
            expandedAlignment: Alignment.centerLeft,
            title: Text(
              entry.title,
              style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w600, color: c.ink),
            ),
            children: [Text(entry.answer, style: TextStyle(fontSize: 14.5, height: 1.45, color: c.ink3))],
          ),
        ),
      ),
    );
  }
}

/// All questions in one topic.
class FaqListScreen extends ConsumerWidget {
  const FaqListScreen({super.key, required this.category});
  final SupportCategory category;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    return Scaffold(
      appBar: AppBar(title: Text(category.label)),
      body: FutureBuilder<List<FaqEntry>>(
        future: ref.read(backendProvider).supportFaqs(category: category),
        builder: (context, snap) {
          if (snap.hasError) {
            return Center(
              child: Text('Couldn’t load help. Check your connection.', style: TextStyle(color: c.muted)),
            );
          }
          final list = snap.data;
          if (list == null) return const Center(child: CircularProgressIndicator());
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 40),
            children: [
              if (list.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 8, 4, 16),
                  child: Text(
                    'No questions here yet. Chat with Vouby Support or create a support request.',
                    style: TextStyle(fontSize: 15, height: 1.4, color: c.muted),
                  ),
                ),
              for (final f in list) FaqTile(entry: f),
              const SizedBox(height: 8),
              const _SectionLabel('Still need help?'),
              _Row(
                icon: PhosphorIconsRegular.chatCircle,
                title: 'Chat with Vouby Support',
                accent: true,
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SupportChatScreen())),
              ),
              _Row(
                icon: PhosphorIconsRegular.plus,
                title: 'Create support request',
                subtitle: 'Opens with “${category.label}” selected',
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => RaiseTicketScreen(category: category))),
              ),
            ],
          );
        },
      ),
    );
  }
}
