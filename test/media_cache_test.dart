import 'dart:io';
import 'dart:typed_data';

import 'package:finder_app/core/media_auth.dart';
import 'package:finder_app/core/media_cache.dart';
import 'package:finder_app/core/widgets.dart';
import 'package:finder_app/data/demo_backend.dart';
import 'package:finder_app/models/profile.dart';
import 'package:finder_app/providers.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const _id1 = '11111111-1111-4111-8111-111111111111';
const _id2 = '22222222-2222-4222-8222-222222222222';
const _base = 'https://x.supabase.co/functions/v1/media/';

void main() {
  _cardRefreshTests();
  late Directory tmp;
  late int calls;
  late List<Map<String, String>> sentHeaders;
  var status = 200;

  MediaDiskCache make({int maxBytes = 150 * 1024 * 1024}) {
    final client = MockClient((req) async {
      calls++;
      sentHeaders.add(req.headers);
      return http.Response.bytes(Uint8List.fromList(List.filled(1000, 7)), status);
    });
    return MediaDiskCache(baseDir: () async => tmp, client: client, maxBytes: maxBytes);
  }

  setUp(() {
    tmp = Directory.systemTemp.createTempSync('vouby_media_test');
    calls = 0;
    sentHeaders = [];
    status = 200;
  });
  tearDown(() => tmp.deleteSync(recursive: true));

  test('first view downloads with the auth headers, later views come from disk', () async {
    final c = make();
    final h = {'Authorization': 'Bearer t'};
    final a = await c.get('$_base$_id1', scope: 'u1', headers: h);
    expect(a.length, 1000);
    expect(calls, 1);
    expect(sentHeaders.single['Authorization'], 'Bearer t');
    final again = await make().get('$_base$_id1', scope: 'u1', headers: h); // a new cache object = a new app launch
    expect(again.length, 1000);
    expect(calls, 1, reason: 'second launch reads the stored copy');
  });

  test('simultaneous requests for one photo share a single download', () async {
    final c = make();
    await Future.wait([for (var i = 0; i < 5; i++) c.get('$_base$_id1', scope: 'u1', headers: null)]);
    expect(calls, 1);
  });

  test('a failed download throws and stores nothing', () async {
    status = 404;
    final c = make();
    await expectLater(c.get('$_base$_id1', scope: 'u1', headers: null), throwsA(isA<HttpException>()));
    status = 200;
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    expect(calls, 2, reason: 'nothing was cached from the failure');
  });

  test('copies are per account and never shared', () async {
    final c = make();
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    await c.get('$_base$_id1', scope: 'u2', headers: null);
    expect(calls, 2);
  });

  test('without an account or a media id nothing is stored', () async {
    final c = make();
    await c.get('$_base$_id1', scope: null, headers: null);
    await c.get('$_base$_id1', scope: null, headers: null);
    await c.get('$_base-not-an-id', scope: 'u1', headers: null);
    expect(calls, 3);
  });

  test('clear removes one account only; trim drops the oldest first', () async {
    final c = make(maxBytes: 1500);
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    await c.get('$_base$_id2', scope: 'u1', headers: null);
    await c.get('$_base$_id1', scope: 'u2', headers: null);
    final u1 = Directory('${tmp.path}/vouby_media/u1');
    File('${u1.path}/$_id1').setLastModifiedSync(DateTime(2020));
    await c.trim('u1');
    expect(File('${u1.path}/$_id1').existsSync(), isFalse, reason: 'oldest copy evicted');
    expect(File('${u1.path}/$_id2').existsSync(), isTrue);
    await c.clear('u1');
    expect(u1.existsSync(), isFalse);
    expect(Directory('${tmp.path}/vouby_media/u2').existsSync(), isTrue);
  });

  test('ProfilePhoto uses the disk-backed provider for media URLs only', () {
    MediaAuth.baseUrl = _base;
    addTearDown(() => MediaAuth.baseUrl = null);
    expect(ProfilePhoto.provider('$_base$_id1', 400), isA<ResizeImage>());
    final r = ProfilePhoto.provider('$_base$_id1', 400)! as ResizeImage;
    expect(r.imageProvider, isA<CachedMediaImage>());
    final other = ProfilePhoto.provider('https://example.com/a.png', 400)! as ResizeImage;
    expect(other.imageProvider, isA<NetworkImage>());
    expect(const CachedMediaImage('$_base$_id1'), const CachedMediaImage('$_base$_id1'));
  });

  test('evict drops the stored copies of deleted photos and tells the screens', () async {
    final c = make();
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    await c.get('$_base$_id2', scope: 'u1', headers: null);
    expect(await c.cachedIds('u1'), unorderedEquals([_id1, _id2]));
    final before = mediaDropped.value;
    final dropped = await c.evict('u1', [_id1, '33333333-3333-4333-8333-333333333333', 'not-an-id']);
    expect(dropped, [_id1], reason: 'only what was stored, and only real ids');
    expect(await c.cachedIds('u1'), [_id2]);
    expect(mediaDropped.value, before + 1);
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    expect(calls, 3, reason: 'a dropped photo is fetched again (and the server says if it is gone)');
  });

  test('reconcile asks the server which stored photos are gone and drops exactly those', () async {
    final c = make();
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    await c.get('$_base$_id2', scope: 'u1', headers: null);
    List<String>? asked;
    final dropped = await c.reconcile('u1', (ids) async {
      asked = ids;
      return [_id2];
    });
    expect(asked, unorderedEquals([_id1, _id2]));
    expect(dropped, [_id2]);
    expect(await c.cachedIds('u1'), [_id1]);
  });

  test('reconcile does nothing when the server cannot be asked (offline or an older server)', () async {
    final c = make();
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    final dropped = await c.reconcile('u1', (ids) async => throw StateError('offline'));
    expect(dropped, isEmpty);
    expect(await c.cachedIds('u1'), [_id1]);
  });

  test('another account\'s photos and an empty scope are never touched', () async {
    final c = make();
    await c.get('$_base$_id1', scope: 'u1', headers: null);
    expect(await c.evict('u2', [_id1]), isEmpty);
    expect(await c.evict(null, [_id1]), isEmpty);
    expect(await c.cachedIds('u1'), [_id1]);
  });
}

class _CardCounter extends DemoBackend {
  int cards = 0;
  @override
  Future<PublicProfile> profileCard(String userId) async {
    cards++;
    return (await fetchFeed()).first;
  }
}

void _cardRefreshTests() {
  test('a viewed profile card is fetched again when one of the stored photos was deleted by its owner', () async {
    final backend = _CardCounter();
    final container = ProviderContainer(overrides: [backendProvider.overrideWithValue(backend)]);
    addTearDown(container.dispose);
    final sub = container.listen(profileCardProvider('someone'), (_, _) {});
    addTearDown(sub.close);
    await container.read(profileCardProvider('someone').future);
    expect(backend.cards, 1);
    // Reopening the same profile uses the kept copy.
    await container.read(profileCardProvider('someone').future);
    expect(backend.cards, 1, reason: 'no refetch without a change');
    // The owner replaced a photo: this phone dropped its stored copy.
    mediaDropped.value++;
    await container.read(profileCardProvider('someone').future);
    expect(backend.cards, 2, reason: 'the card is loaded again with the new photo');
  });
}
