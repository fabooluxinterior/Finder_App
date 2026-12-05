import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/errors.dart';
import '../../core/phosphor.dart';
import '../../core/theme.dart';
import '../../core/widgets.dart';
import '../../models/music_taste.dart';
import '../../providers.dart';

/// Circle for an artist: a free-licensed Wikimedia portrait, or coloured initials (also if the picture fails to load).
class TasteAvatar extends StatelessWidget {
  const TasteAvatar({super.key, required this.name, this.photo, this.size = 56, this.ring = false});
  final String name;
  final String? photo;
  final double size;
  final bool ring;

  static const _palette = [
    Color(0xFFE8541E),
    Color(0xFF7C5CFF),
    Color(0xFF0EA5E9),
    Color(0xFF10B981),
    Color(0xFFF59E0B),
    Color(0xFFEC4899),
  ];

  static String initials(String name) {
    final w = name.replaceAll(RegExp(r'[^A-Za-z0-9 ]'), ' ').split(' ').where((e) => e.isNotEmpty).toList();
    if (w.isEmpty) return '?';
    return (w.length == 1 ? w.first[0] : '${w.first[0]}${w.last[0]}').toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final color = _palette[name.codeUnits.fold<int>(0, (a, b) => (a * 31 + b) & 0xFFFF) % _palette.length];
    final fallback = Container(
      color: color,
      alignment: Alignment.center,
      child: Text(
        initials(name),
        style: TextStyle(color: Colors.white, fontWeight: FontWeight.w700, fontSize: size * 0.34),
      ),
    );
    final inner = ClipOval(
      child: SizedBox.square(
        dimension: ring ? size - 6 : size,
        child: photo == null
            ? fallback
            : Image.network(
                photo!,
                fit: BoxFit.cover,
                errorBuilder: (_, _, _) => fallback,
                loadingBuilder: (_, child, p) => p == null ? child : fallback,
              ),
      ),
    );
    if (!ring) return Semantics(label: name, image: true, child: inner);
    return Semantics(
      label: name,
      image: true,
      child: Container(
        width: size,
        height: size,
        padding: const EdgeInsets.all(1.5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: c.accent, width: 2),
        ),
        child: inner,
      ),
    );
  }
}

class _Cover extends StatelessWidget {
  const _Cover({required this.url, this.size = 48});
  final String? url;
  final double size;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final fallback = Container(
      width: size,
      height: size,
      decoration: BoxDecoration(color: c.hair, borderRadius: BorderRadius.circular(10)),
      child: Icon(PhosphorIconsFill.musicNotes, size: size * 0.42, color: c.muted),
    );
    if (url == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: Image.network(url!, width: size, height: size, fit: BoxFit.cover, errorBuilder: (_, _, _) => fallback),
    );
  }
}

Future<void> _open(BuildContext context, String? url) async {
  final u = Uri.tryParse(url ?? '');
  if (u == null || u.scheme != 'https') return;
  if (!await launchUrl(u, mode: LaunchMode.externalApplication) && context.mounted) showSnack(context, 'Couldn’t open the link.');
}

// =====================================================================================================================
// Profile preview: "Music taste" (artists in small rings, songs as rows that open Apple Music, credits behind the "i").
// =====================================================================================================================

/// Shows someone's Music Taste on their profile. Renders nothing when they haven't picked any.
class MusicTasteSection extends ConsumerWidget {
  const MusicTasteSection({super.key, required this.userId});
  final String userId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final taste = ref.watch(musicTasteProvider(userId)).value;
    if (taste == null || taste.isEmpty) return const SizedBox.shrink();
    return MusicTasteCard(taste: taste);
  }
}

class MusicTasteCard extends StatelessWidget {
  const MusicTasteCard({super.key, required this.taste});
  final MusicTaste taste;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.fromLTRB(18, 18, 18, 10),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: c.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsFill.musicNotes, size: 20, color: c.accent),
              const SizedBox(width: 8),
              Text(
                'Music taste',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.ink),
              ),
            ],
          ),
          if (taste.artists.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text('FAVOURITE ARTISTS', style: _label(c)),
            const SizedBox(height: 12),
            LayoutBuilder(
              builder: (context, box) {
                final w = (box.maxWidth - 24) / 3;
                return Wrap(
                  spacing: 12,
                  runSpacing: 14,
                  children: [
                    for (final a in taste.artists)
                      SizedBox(
                        width: w,
                        child: Column(
                          children: [
                            TasteAvatar(name: a.name, photo: a.photo, size: 60, ring: true),
                            const SizedBox(height: 6),
                            Text(
                              a.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: c.ink),
                            ),
                          ],
                        ),
                      ),
                  ],
                );
              },
            ),
          ],
          if (taste.songs.isNotEmpty) ...[
            const SizedBox(height: 20),
            Text('FAV SONGS', style: _label(c)),
            const SizedBox(height: 6),
            for (final s in taste.songs)
              InkWell(
                borderRadius: BorderRadius.circular(12),
                onTap: s.url == null ? null : () => _open(context, s.url),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      _Cover(url: s.art),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              s.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink),
                            ),
                            if (s.artist.isNotEmpty)
                              Text(
                                s.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 13, color: c.muted),
                              ),
                          ],
                        ),
                      ),
                      if (s.url != null) Text('↗', style: TextStyle(fontSize: 16, color: c.muted)),
                    ],
                  ),
                ),
              ),
          ],
          Row(
            children: [
              IconButton(
                tooltip: 'Photo credits and sources',
                visualDensity: VisualDensity.compact,
                icon: Icon(PhosphorIconsRegular.info, size: 20, color: c.muted),
                onPressed: () => _credits(context, taste),
              ),
              const Spacer(),
              Text('Zero audio stored', style: TextStyle(fontSize: 11, color: c.muted)),
            ],
          ),
        ],
      ),
    );
  }

  static TextStyle _label(FinderColors c) =>
      TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 1, color: c.muted);

  static void _credits(BuildContext context, MusicTaste taste) {
    final c = context.fc;
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ListView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 28),
        shrinkWrap: true,
        children: [
          Text(
            'Credits & sources',
            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: c.ink),
          ),
          const SizedBox(height: 12),
          for (final a in taste.artists)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    a.name,
                    style: TextStyle(fontWeight: FontWeight.w600, color: c.ink),
                  ),
                  if (a.photo != null)
                    Text(
                      'Photo: ${a.credit ?? 'Unknown author'} · ${a.license ?? ''} · Wikimedia',
                      style: TextStyle(fontSize: 13, color: c.muted),
                    )
                  else
                    Text('No free-licensed photo found. Initials shown.', style: TextStyle(fontSize: 13, color: c.muted)),
                  if (a.source != null)
                    TextButton(
                      style: TextButton.styleFrom(
                        padding: EdgeInsets.zero,
                        minimumSize: const Size(0, 32),
                        alignment: Alignment.centerLeft,
                      ),
                      onPressed: () => _open(context, a.source),
                      child: const Text('Source ↗'),
                    ),
                ],
              ),
            ),
          for (final s in taste.songs)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${s.name}${s.artist.isEmpty ? '' : ' · ${s.artist}'}',
                      style: TextStyle(fontSize: 13, color: c.ink),
                    ),
                  ),
                  if (s.url != null) TextButton(onPressed: () => _open(context, s.url), child: const Text('Apple Music ↗')),
                ],
              ),
            ),
          const SizedBox(height: 8),
          Text(
            'No audio or image files are stored by Vouby. Photos load from Wikimedia under the licences shown; song covers and links come from Apple’s iTunes Search API.',
            style: TextStyle(fontSize: 12, height: 1.4, color: c.muted),
          ),
        ],
      ),
    );
  }
}

// =====================================================================================================================
// Editing: a compact panel (profile creation + profile editor) that opens the picker.
// =====================================================================================================================

class MusicTastePanel extends ConsumerWidget {
  const MusicTastePanel({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final c = context.fc;
    final me = ref.watch(myProfileProvider).value;
    final taste = me == null ? null : ref.watch(musicTasteProvider(me.id)).value;
    final has = taste != null && taste.isNotEmpty;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: c.surface,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: c.hair),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(PhosphorIconsFill.musicNotes, size: 20, color: c.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Music taste',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700, color: c.ink),
                ),
              ),
              Text(
                has ? '${taste.artists.length}/6 artists · ${taste.songs.length}/6 songs' : 'Optional',
                style: TextStyle(fontSize: 12.5, color: c.muted),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            has
                ? 'This is what people see on your profile.'
                : 'Add up to 6 favourite artists and 6 songs. They show on your profile, and help people start a conversation.',
            style: TextStyle(fontSize: 14, height: 1.4, color: c.muted),
          ),
          if (has && taste.artists.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [for (final a in taste.artists) TasteAvatar(name: a.name, photo: a.photo, size: 44)],
            ),
          ],
          const SizedBox(height: 14),
          PillButton(
            label: has ? 'Edit music taste' : 'Add music taste',
            icon: PhosphorIconsFill.musicNotes,
            height: 48,
            dark: !has,
            onTap: me == null ? null : () => showMusicTastePicker(context, me.id),
          ),
          if (has) ...[const SizedBox(height: 14), MusicTasteCard(taste: taste)],
        ],
      ),
    );
  }
}

Future<void> showMusicTastePicker(BuildContext context, String myId) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  showDragHandle: true,
  builder: (_) => MusicTastePickerSheet(myId: myId),
);

class MusicTastePickerSheet extends ConsumerStatefulWidget {
  const MusicTastePickerSheet({super.key, required this.myId});
  final String myId;

  @override
  ConsumerState<MusicTastePickerSheet> createState() => _MusicTastePickerSheetState();
}

class _MusicTastePickerSheetState extends ConsumerState<MusicTastePickerSheet> {
  static const _max = MusicTaste.maxPerList;
  static const _quick = {
    true: ['A. R. Rahman', 'Shreya Ghoshal', 'Anirudh Ravichander', 'Arijit Singh', 'Sid Sriram'],
    false: ['Kesariya', 'Naatu Naatu', 'Why This Kolaveri Di', 'Jimikki Kammal'],
  };

  final _q = TextEditingController();
  Timer? _debounce;
  bool _artistsTab = true;
  bool _loading = false;
  bool _saving = false;
  String? _error;
  int _req = 0;
  var _artistResults = <TasteArtist>[];
  var _songResults = <TasteSong>[];
  final _artists = <TasteArtist>[];
  final _songs = <TasteSong>[];

  @override
  void initState() {
    super.initState();
    final t = ref.read(musicTasteProvider(widget.myId)).value;
    if (t != null) {
      _artists.addAll(t.artists);
      _songs.addAll(t.songs);
    }
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _q.dispose();
    super.dispose();
  }

  void _onChanged(String v) {
    setState(() {});
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 400), () => _search(v));
  }

  Future<void> _search(String raw) async {
    final q = raw.trim();
    final id = ++_req;
    if (q.length < 2) {
      setState(() {
        _artistResults = [];
        _songResults = [];
        _loading = false;
        _error = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    final client = ref.read(musicTasteClientProvider);
    try {
      if (_artistsTab) {
        final r = await client.searchArtists(q);
        if (!mounted || id != _req) return;
        setState(() {
          _artistResults = r;
          _loading = false;
        });
        unawaited(_portraits(r.take(8).toList(), id));
      } else {
        final r = await client.searchSongs(q);
        if (!mounted || id != _req) return;
        setState(() {
          _songResults = r;
          _loading = false;
        });
      }
    } catch (_) {
      if (!mounted || id != _req) return;
      setState(() {
        _loading = false;
        _error = 'Couldn’t reach the music search. Check your connection and try again.';
      });
    }
  }

  /// Fills in portraits two at a time so Wikimedia isn't hit with a burst of requests.
  Future<void> _portraits(List<TasteArtist> list, int id) async {
    final client = ref.read(musicTasteClientProvider);
    for (var i = 0; i < list.length; i += 2) {
      final batch = list.skip(i).take(2).toList();
      final done = await Future.wait(batch.map(client.withPortrait));
      if (!mounted || id != _req) return;
      setState(() {
        for (final a in done) {
          final k = _artistResults.indexWhere((x) => x.id == a.id);
          if (k >= 0) _artistResults[k] = a.photo == null ? _artistResults[k] : a;
          final p = _artists.indexWhere((x) => x.id == a.id);
          if (p >= 0 && _artists[p].photo == null && a.photo != null) _artists[p] = a;
        }
      });
    }
  }

  void _toggleArtist(TasteArtist a) {
    final i = _artists.indexWhere((x) => x.id == a.id);
    if (i >= 0) {
      setState(() => _artists.removeAt(i));
    } else if (_artists.length >= _max) {
      showSnack(context, 'You can add up to $_max artists. Remove one to add another.');
    } else {
      setState(() => _artists.add(a));
    }
  }

  void _toggleSong(TasteSong s) {
    final i = _songs.indexWhere((x) => x.id == s.id);
    if (i >= 0) {
      setState(() => _songs.removeAt(i));
    } else if (_songs.length >= _max) {
      showSnack(context, 'You can add up to $_max songs. Remove one to add another.');
    } else {
      setState(() => _songs.add(s));
    }
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      // Make sure every picked artist had its portrait lookup (they usually already have).
      final client = ref.read(musicTasteClientProvider);
      final withPhotos = await Future.wait(
        _artists.map(
          (a) =>
              a.photo == null ? client.withPortrait(a).timeout(const Duration(seconds: 6), onTimeout: () => a) : Future.value(a),
        ),
      );
      await ref.read(backendProvider).saveMusicTaste(MusicTaste(artists: withPhotos, songs: List.of(_songs)));
      ref.invalidate(musicTasteProvider(widget.myId));
      ref.invalidate(myProfileProvider);
      if (mounted) Navigator.of(context).pop();
    } on AppException catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, e.message);
      }
    } catch (_) {
      if (mounted) {
        setState(() => _saving = false);
        showSnack(context, 'Couldn’t save. Try again.');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    final bottom = MediaQuery.viewInsetsOf(context).bottom;
    final picked = _artistsTab ? _artists.length : _songs.length;
    final q = _q.text.trim();
    return Padding(
      padding: EdgeInsets.only(bottom: bottom),
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.88,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Music taste',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700, color: c.ink),
              ),
            ),
            const SizedBox(height: 4),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                'Search and tap to add. Up to $_max artists and $_max songs.',
                style: TextStyle(fontSize: 14, color: c.muted),
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              child: Row(
                children: [
                  _Tab(label: 'Artists ${_artists.length}/$_max', on: _artistsTab, onTap: () => _switch(true)),
                  const SizedBox(width: 8),
                  _Tab(label: 'Songs ${_songs.length}/$_max', on: !_artistsTab, onTap: () => _switch(false)),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              child: TextField(
                controller: _q,
                onChanged: _onChanged,
                textInputAction: TextInputAction.search,
                onSubmitted: _search,
                decoration: InputDecoration(
                  hintText: _artistsTab ? 'Search artists' : 'Search songs',
                  suffixIcon: q.isEmpty
                      ? null
                      : IconButton(
                          tooltip: 'Clear',
                          icon: const Icon(PhosphorIconsRegular.x, size: 18),
                          onPressed: () {
                            _q.clear();
                            _onChanged('');
                          },
                        ),
                ),
              ),
            ),
            if (picked > 0)
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: () => setState(() => _artistsTab ? _artists.clear() : _songs.clear()),
                  child: const Text('Clear picks'),
                ),
              ),
            Expanded(child: _body(c, q)),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
                child: PillButton(label: 'Save', busy: _saving, onTap: _saving ? null : _save),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _switch(bool artists) {
    if (_artistsTab == artists) return;
    setState(() => _artistsTab = artists);
    _search(_q.text);
  }

  Widget _body(FinderColors c, String q) {
    if (_loading) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (_error != null) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              _error!,
              textAlign: TextAlign.center,
              style: TextStyle(color: c.muted),
            ),
            TextButton(onPressed: () => _search(_q.text), child: const Text('Try again')),
          ],
        ),
      );
    }
    final results = _artistsTab ? _artistResults.length : _songResults.length;
    if (q.length < 2 || results == 0) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
        children: [
          if (q.length >= 2)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Text('No results for “$q”. Try another spelling.', style: TextStyle(color: c.muted)),
            ),
          Text('QUICK PICKS', style: MusicTasteCard._label(c)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in _quick[_artistsTab]!)
                ActionChip(
                  label: Text(s),
                  onPressed: () {
                    _q.text = s;
                    _onChanged(s);
                  },
                ),
            ],
          ),
        ],
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
      itemCount: results,
      itemBuilder: (_, i) {
        if (_artistsTab) {
          final a = _artistResults[i];
          final on = _artists.any((x) => x.id == a.id);
          return _Row(
            lead: TasteAvatar(name: a.name, photo: a.photo, size: 44),
            title: a.name,
            subtitle: a.genre,
            on: on,
            onTap: () => _toggleArtist(on ? _artists.firstWhere((x) => x.id == a.id) : a),
          );
        }
        final s = _songResults[i];
        final on = _songs.any((x) => x.id == s.id);
        return _Row(
          lead: _Cover(url: s.art, size: 44),
          title: s.name,
          subtitle: s.artist,
          on: on,
          onTap: () => _toggleSong(s),
        );
      },
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.on, required this.onTap});
  final String label;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Expanded(
      child: Semantics(
        button: true,
        selected: on,
        child: InkWell(
          borderRadius: BorderRadius.circular(99),
          onTap: onTap,
          child: Container(
            height: 42,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: on ? c.accent : c.surface,
              borderRadius: BorderRadius.circular(99),
              border: Border.all(color: on ? c.accent : c.hair),
            ),
            child: Text(
              label,
              style: TextStyle(fontWeight: FontWeight.w700, color: on ? Colors.white : c.muted),
            ),
          ),
        ),
      ),
    );
  }
}

class _Row extends StatelessWidget {
  const _Row({required this.lead, required this.title, required this.subtitle, required this.on, required this.onTap});
  final Widget lead;
  final String title;
  final String subtitle;
  final bool on;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = context.fc;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Material(
        color: on ? c.accentSoft : c.surface,
        borderRadius: BorderRadius.circular(18),
        child: InkWell(
          borderRadius: BorderRadius.circular(18),
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: on ? c.accent : c.hair),
            ),
            child: Row(
              children: [
                lead,
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600, color: c.ink),
                      ),
                      if (subtitle.isNotEmpty)
                        Text(
                          subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 13, color: c.muted),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: on ? c.accent : Colors.transparent,
                    borderRadius: BorderRadius.circular(99),
                    border: Border.all(color: on ? c.accent : c.hair),
                  ),
                  child: Text(
                    on ? 'Added ✓' : '+ Add',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: on ? Colors.white : c.ink),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
