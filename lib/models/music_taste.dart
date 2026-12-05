/// One favourite artist. The photo (if any) comes from Wikimedia under a free licence; [credit], [license] and [source]
/// say who made it. Apple's search has no artist portraits, so an artist without a free photo shows initials.
class TasteArtist {
  const TasteArtist({required this.id, required this.name, this.genre = '', this.photo, this.credit, this.license, this.source});

  final String id;
  final String name;

  /// Shown while searching only; not stored.
  final String genre;
  final String? photo;
  final String? credit;
  final String? license;
  final String? source;

  factory TasteArtist.fromJson(Map<String, dynamic> m) => TasteArtist(
    id: '${m['id']}',
    name: '${m['name']}',
    photo: m['photo'] as String?,
    credit: m['credit'] as String?,
    license: m['license'] as String?,
    source: m['source'] as String?,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'photo': photo,
    'credit': credit,
    'license': license,
    'source': source,
  };

  TasteArtist withPhoto({String? photo, String? credit, String? license, String? source}) =>
      TasteArtist(id: id, name: name, genre: genre, photo: photo, credit: credit, license: license, source: source);
}

/// One favourite song: metadata only (title, artist, cover link, Apple Music link). No audio is ever stored.
class TasteSong {
  const TasteSong({required this.id, required this.name, this.artist = '', this.art, this.url});

  final String id;
  final String name;
  final String artist;
  final String? art;
  final String? url;

  /// The song itself on Apple Music (not its album page, which is what the catalogue link points at). Falls back to the stored
  /// link for anything without a numeric catalogue id.
  String? get songUrl => RegExp(r'^\d{4,15}$').hasMatch(id) ? 'https://music.apple.com/in/song/$id' : url;

  factory TasteSong.fromJson(Map<String, dynamic> m) => TasteSong(
    id: '${m['id']}',
    name: '${m['name']}',
    artist: (m['artist'] as String?) ?? '',
    art: m['art'] as String?,
    url: m['url'] as String?,
  );

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'artist': artist, 'art': art, 'url': url};
}

class MusicTaste {
  const MusicTaste({this.artists = const [], this.songs = const []});

  static const maxPerList = 6;
  static const empty = MusicTaste();

  final List<TasteArtist> artists;
  final List<TasteSong> songs;

  bool get isEmpty => artists.isEmpty && songs.isEmpty;
  bool get isNotEmpty => !isEmpty;

  factory MusicTaste.fromJson(Object? json) {
    if (json is! Map) return empty;
    List<T> list<T>(Object? v, T Function(Map<String, dynamic>) f) => [
      for (final e in (v is List ? v : const []))
        if (e is Map) f(e.cast<String, dynamic>()),
    ];
    return MusicTaste(artists: list(json['artists'], TasteArtist.fromJson), songs: list(json['songs'], TasteSong.fromJson));
  }

  MusicTaste copyWith({List<TasteArtist>? artists, List<TasteSong>? songs}) =>
      MusicTaste(artists: artists ?? this.artists, songs: songs ?? this.songs);
}
