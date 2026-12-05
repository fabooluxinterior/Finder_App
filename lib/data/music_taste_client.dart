import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../models/music_taste.dart';

/// Searches Apple's public iTunes Search API (no key, no login) and finds artist portraits on Wikimedia. Runs on the phone;
/// nothing is downloaded or re-hosted: only text and links are kept. Only portraits with a free licence are used.
class MusicTasteClient {
  MusicTasteClient({http.Client? client, this.timeout = const Duration(seconds: 9)}) : _http = client ?? http.Client();

  final http.Client _http;
  final Duration timeout;
  final Map<String, Future<TasteArtist>> _photoJobs = {};

  static const _imgHosts = ['upload.wikimedia.org', 'mzstatic.com'];
  static const _storeHosts = ['apple.com'];
  static const _sourceHosts = ['wikimedia.org', 'wikipedia.org'];

  /// Returns [url] if it is https on one of [hosts], else null (API text is never trusted).
  static String? safeUrl(String? url, List<String> hosts) {
    final u = Uri.tryParse(url ?? '');
    if (u == null || u.scheme != 'https') return null;
    return hosts.any((h) => u.host == h || u.host.endsWith('.$h')) ? u.toString() : null;
  }

  static String norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

  Future<Map<String, dynamic>> _json(Uri url) async {
    for (var attempt = 1; ; attempt++) {
      try {
        final res = await _http.get(url).timeout(timeout);
        if (res.statusCode != 200) throw http.ClientException('http ${res.statusCode}', url);
        return (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, dynamic>();
      } catch (_) {
        if (attempt >= 2) rethrow;
        await Future<void>.delayed(const Duration(milliseconds: 600));
      }
    }
  }

  Future<List<Map<String, dynamic>>> _itunes(String term, String entity, int limit) async {
    final j = await _json(
      Uri.https('itunes.apple.com', '/search', {
        'term': term,
        'country': 'IN',
        'media': 'music',
        'entity': entity,
        'limit': '$limit',
      }),
    );
    return [
      for (final r in (j['results'] as List? ?? const []))
        if (r is Map) r.cast<String, dynamic>(),
    ];
  }

  Future<List<TasteArtist>> searchArtists(String query) async {
    final seen = <String>{};
    return [
      for (final r in await _itunes(query, 'musicArtist', 12))
        if (r['artistId'] != null && '${r['artistName'] ?? ''}'.isNotEmpty && seen.add('${r['artistId']}'))
          TasteArtist(id: '${r['artistId']}', name: '${r['artistName']}', genre: '${r['primaryGenreName'] ?? ''}'),
    ];
  }

  Future<List<TasteSong>> searchSongs(String query) async {
    final seen = <String>{};
    return [
      for (final r in await _itunes(query, 'song', 12))
        if (r['trackId'] != null && '${r['trackName'] ?? ''}'.isNotEmpty && seen.add('${r['trackId']}'))
          TasteSong(
            id: '${r['trackId']}',
            name: '${r['trackName']}',
            artist: '${r['artistName'] ?? ''}',
            art: safeUrl('${r['artworkUrl100'] ?? ''}'.replaceFirst('100x100bb', '300x300bb'), _imgHosts),
            url: safeUrl(r['trackViewUrl'] as String?, _storeHosts),
          ),
    ];
  }

  // ------------------------------------------------------------ portraits (Wikipedia, then Commons)

  static final _freeLicense = RegExp(
    r'(^cc|cc0|public domain|^pd|gfdl|free art|attribution|open government)',
    caseSensitive: false,
  );

  static String _stripHtml(String? s) => (s ?? '').replaceAll(RegExp(r'<[^>]*>'), ' ').replaceAll(RegExp(r'\s+'), ' ').trim();

  static bool _nameMatches(String title, String name) {
    final t = ' ${norm(title)} ';
    final tokens = norm(name).split(' ').where((w) => w.length >= 3).toList();
    if (tokens.isEmpty) return t.contains(norm(name));
    final hits = tokens.where((w) => t.contains(' $w ')).length;
    return hits == tokens.length || (tokens.length >= 3 && hits >= tokens.length - 1);
  }

  /// A photo qualifies only when it is explicitly free and not a "non-free / fair use" file.
  static ({String url, String credit, String license, String? source})? _freePhoto(Map<String, dynamic>? info) {
    if (info == null) return null;
    final meta = (info['extmetadata'] as Map?)?.cast<String, dynamic>();
    if (meta == null) return null;
    String v(String k) => '${(meta[k] as Map?)?['value'] ?? ''}';
    if (v('NonFree').toLowerCase() == 'true') return null;
    final license = _stripHtml(v('LicenseShortName'));
    if (!_freeLicense.hasMatch(license)) return null;
    final url = safeUrl((info['thumburl'] ?? info['url']) as String?, _imgHosts);
    if (url == null) return null;
    final credit = _stripHtml(v('Artist'));
    return (
      url: url,
      credit: credit.isEmpty ? 'Unknown author' : credit,
      license: license,
      source: safeUrl(info['descriptionurl'] as String?, _sourceHosts),
    );
  }

  Uri _api(String host, Map<String, String> p) =>
      Uri.https(host, '/w/api.php', {'action': 'query', 'format': 'json', 'origin': '*', ...p});

  Map<String, dynamic>? _firstInfo(Map<String, dynamic> j) {
    final pages = ((j['query'] as Map?)?['pages'] as Map?)?.values ?? const [];
    for (final p in pages) {
      final ii = (p as Map)['imageinfo'] as List?;
      if (ii != null && ii.isNotEmpty) return (ii.first as Map).cast<String, dynamic>();
    }
    return null;
  }

  Future<({String url, String credit, String license, String? source})?> _fileInfo(String file) async => _freePhoto(
    _firstInfo(
      await _json(
        _api('en.wikipedia.org', {'titles': 'File:$file', 'prop': 'imageinfo', 'iiprop': 'extmetadata|url', 'iiurlwidth': '300'}),
      ),
    ),
  );

  List<Map<String, dynamic>> _pages(Map<String, dynamic> j) {
    final pages = [
      for (final p in (((j['query'] as Map?)?['pages'] as Map?)?.values ?? const [])) (p as Map).cast<String, dynamic>(),
    ];
    pages.sort((a, b) => ((a['index'] as num?) ?? 0).compareTo((b['index'] as num?) ?? 0));
    return pages;
  }

  Future<({String url, String credit, String license, String? source})?> _wikipedia(String name) async {
    try {
      // Exact article title first (redirects followed), then a text search.
      final j = await _json(_api('en.wikipedia.org', {'titles': name, 'redirects': '1', 'prop': 'pageimages', 'piprop': 'name'}));
      for (final p in _pages(j)) {
        final f = p['pageimage'] as String?;
        if (f != null && _nameMatches('${p['title']}', name)) {
          final photo = await _fileInfo(f);
          if (photo != null) return photo;
        }
      }
    } catch (_) {}
    final j = await _json(
      _api('en.wikipedia.org', {
        'generator': 'search',
        'gsrsearch': '$name singer OR musician OR composer OR playback',
        'gsrlimit': '5',
        'prop': 'pageimages',
        'piprop': 'name',
      }),
    );
    var tried = 0;
    for (final p in _pages(j)) {
      if (tried >= 3) break;
      final f = p['pageimage'] as String?;
      if (f == null || !_nameMatches('${p['title']}', name)) continue;
      tried++;
      final photo = await _fileInfo(f);
      if (photo != null) return photo;
    }
    return null;
  }

  Future<({String url, String credit, String license, String? source})?> _commons(String name) async {
    final j = await _json(
      _api('commons.wikimedia.org', {
        'generator': 'search',
        'gsrnamespace': '6',
        'gsrsearch': '$name filetype:bitmap',
        'gsrlimit': '6',
        'prop': 'imageinfo',
        'iiprop': 'url|extmetadata',
        'iiurlwidth': '300',
      }),
    );
    for (final p in _pages(j)) {
      if (!_nameMatches('${p['title']}', name)) continue;
      final ii = p['imageinfo'] as List?;
      if (ii == null || ii.isEmpty) continue;
      final photo = _freePhoto((ii.first as Map).cast<String, dynamic>());
      if (photo != null) return photo;
    }
    return null;
  }

  /// Adds a free-licensed portrait when one exists; otherwise returns the artist unchanged (initials are shown).
  /// A network failure is not remembered, so the next call tries again.
  Future<TasteArtist> withPortrait(TasteArtist artist) {
    if (artist.photo != null) return Future.value(artist);
    final key = norm(artist.name);
    return _photoJobs.putIfAbsent(key, () async {
      var failed = false;
      ({String url, String credit, String license, String? source})? photo;
      try {
        photo = await _wikipedia(artist.name);
      } catch (_) {
        failed = true;
      }
      if (photo == null) {
        try {
          photo = await _commons(artist.name);
          failed = false;
        } catch (_) {
          failed = true;
        }
      }
      if (failed && photo == null) unawaited(Future.microtask(() => _photoJobs.remove(key)));
      return photo == null
          ? artist
          : artist.withPhoto(photo: photo.url, credit: photo.credit, license: photo.license, source: photo.source);
    });
  }

  void close() => _http.close();
}
