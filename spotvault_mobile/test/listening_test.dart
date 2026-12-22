import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/listening.dart';
import 'package:test/test.dart';

Track song(String id, String title, String artist, {double secs = 200}) =>
    Track(id: id, path: 'A/$id.m4a', title: title, artist: artist, album: '', size: 1, mtime: 0, duration: secs);

void main() {
  late LibraryStore store;
  late DateTime clock;
  setUp(() async {
    store = LibraryStore()..baseDir = await Directory.systemTemp.createTemp('sv_listen');
    clock = DateTime(2026, 12, 22, 15);
  });
  http.Client offline() => MockClient((_) async => throw const SocketException('offline'));
  ListenHistory make([http.Client Function()? c]) => ListenHistory(store, now: () => clock, client: c ?? offline)..genrePause = Duration.zero;

  /// Listens for [secs] seconds like the player does.
  void listen(ListenHistory h, PlayCounter c, Track t, int secs, {int from = 0}) {
    for (var s = 1; s <= secs; s++) {
      final counted = c.tick(t.id, elapsedMs: 1000, positionMs: (from + s) * 1000, lengthMs: t.length.inMilliseconds);
      store.addListening(t, 1000, at: clock);
      if (counted) store.countPlay(t.id);
      h.heard(t, 1000, counted: counted);
    }
  }

  group('a play counts', () {
    int plays(int secs, {int length = 200000, int start = 0}) {
      final c = PlayCounter();
      var n = 0;
      for (var s = 1; s <= secs; s++) {
        if (c.tick('a', elapsedMs: 1000, positionMs: start + s * 1000, lengthMs: length)) n++;
      }
      return n;
    }

    test('after 20 seconds, once', () {
      expect(plays(19), 0);
      expect(plays(20), 1);
      expect(plays(190), 1);
      expect(plays(12, length: 15000), 1, reason: 'a very short song');
      expect(plays(30, length: 0), 1, reason: 'unknown length');
    });
    test('again on repeat, but not inside an A-B loop', () {
      final c = PlayCounter();
      var n = 0;
      for (var round = 0; round < 3; round++) {
        for (var s = 0; s < 60; s++) {
          if (c.tick('a', elapsedMs: 1000, positionMs: s * 1000, lengthMs: 60000)) n++;
        }
      }
      expect(n, 3);
      final loop = PlayCounter();
      n = 0;
      for (var i = 0; i < 100; i++) {
        if (loop.tick('a', elapsedMs: 1000, positionMs: (i % 10) * 1000, lengthMs: 60000, looping: true)) n++;
      }
      expect(n, 1);
    });
    test('not when skipping through songs', () {
      final c = PlayCounter();
      var n = 0;
      for (var i = 0; i < 20; i++) {
        for (var s = 0; s < 10; s++) {
          if (c.tick('s$i', elapsedMs: 1000, positionMs: s * 1000, lengthMs: 200000)) n++;
        }
      }
      expect(n, 0);
    });
  });

  test('ranges, order and saving', () async {
    final h = make(), c = PlayCounter();
    final a = song('1', 'Midnight Drive', 'Night Cassette'), b = song('2', 'Slow Motion', 'Low Tide, Mira Vale');
    store.tracks.addAll({'1': a, '2': b});
    clock = DateTime(2026, 11, 30, 22);
    listen(h, c, b, 100);
    clock = DateTime(2026, 12, 17, 9);
    listen(h, c, b, 60);
    clock = DateTime(2026, 12, 22, 15);
    listen(h, c, a, 120);
    listen(h, c, b, 10); // skipped

    final today = h.summary(ListenRange.today);
    expect(today.totalMs, 130000);
    expect(today.songs.map((s) => s.song.title), ['Midnight Drive']);
    expect(today.bars.length, 8);
    expect(today.bars[5].ms, 130000, reason: '3 pm to 6 pm');
    final week = h.summary(ListenRange.week);
    expect(week.totalMs, 190000);
    expect(week.bars.length, 7);
    expect(week.bars.last.label, 'T'); // 22 December 2026 is a Tuesday
    expect(week.bars[1].ms, 60000);
    expect(week.artists.first.$1, 'Night Cassette');
    expect(h.summary(ListenRange.month).totalMs, 190000);
    expect(h.summary(ListenRange.month).bars.map((b) => b.label), ['1–7', '8–14', '15–21', '22–28', '29–31']);
    final year = h.summary(ListenRange.year);
    expect(year.totalMs, 290000);
    expect(year.bars[10].ms, 100000);
    expect(year.songs.first.song.title, 'Slow Motion');
    expect(year.songs.first.plays, 2);
    expect(year.artists.first.$1, 'Low Tide');

    await h.save();
    final again = make();
    await again.load();
    expect(again.summary(ListenRange.year).songs.first.plays, 2);
    expect(again.summary(ListenRange.today).bars[5].ms, 130000);
  });

  test('older minutes and play counts are kept', () {
    store.listenDays['2026-12-20'] = 600000;
    store.listenArtists['Low Tide'] = 600000;
    store.tracks['2'] = song('2', 'Slow Motion', 'Low Tide');
    store.playCounts['2'] = 14;
    final h = make();
    listen(h, PlayCounter(), store.tracks['2']!, 30);
    final week = h.summary(ListenRange.week);
    expect(week.totalMs, 630000);
    expect(week.songsSince, DateTime(2026, 12, 22));
    expect(h.summary(ListenRange.today).songsSince, isNull);
    final all = h.summary(ListenRange.all);
    expect(all.songs.single.plays, 15);
    expect(all.artists.single.$2, 630000);
  });

  test('deleted songs and copies stay one entry', () {
    final h = make();
    listen(h, PlayCounter(), song('pc1', 'Slow Motion', 'Low Tide'), 30);
    listen(h, PlayCounter(), song('ph1', 'slow motion ', 'Low Tide, Mira Vale'), 30);
    expect(h.summary(ListenRange.today).songs.single.plays, 2);
  });

  test('a damaged file is kept aside, not overwritten', () async {
    final f = File('${store.baseDir.path}/listening.json')..writeAsStringSync('{oops');
    final h = make();
    await h.load();
    listen(h, PlayCounter(), song('1', 'A', 'B'), 30);
    await h.save();
    expect(File('${f.path}.broken').readAsStringSync(), '{oops');
    expect(jsonDecode(f.readAsStringSync())['songs'], isNotEmpty);
  });

  test('genres: matched, by artist, not found, and offline', () async {
    var asked = 0, online = true;
    final h = make(() => MockClient((r) async {
          asked++;
          if (!online) throw const SocketException('offline');
          final term = r.url.queryParameters['term']!;
          return http.Response.bytes(
              utf8.encode(jsonEncode({
                'results': [
                  if (term.contains('aeroplane')) ...[
                    {'trackName': 'Aeroplane', 'artistName': 'Red Hot Chili Peppers', 'primaryGenreName': 'Rock'},
                    {'trackName': 'Aeroplane (From "Think Indie")', 'artistName': 'Paal Dabba', 'primaryGenreName': 'Tamil'},
                  ],
                  if (term.contains('Tide')) {'trackName': 'Other', 'artistName': 'Low Tide', 'primaryGenreName': 'Lo-fi'},
                ],
              })),
              200);
        }));
    HeardSong s(String t, String a) => h.songs[ListenHistory.keyOf(t, a)] = HeardSong(ListenHistory.keyOf(t, a), title: t, artist: a);
    final a = s('Aeroplane (From "Think Indie")', 'Paal Dabba'), b = s('Slow Motion', 'Low Tide'), c = s('Zzz', 'Nobody');
    await h.findGenres([a, b, c]);
    expect([a.genre, b.genre, c.genre], ['Tamil', 'Lo-fi', '']);
    await h.findGenres([a, b, c]);
    expect(asked, 3, reason: 'never asked twice');
    online = false;
    final d = s('New', 'Low Tide');
    await h.findGenres([d]);
    expect(d.genre, isNull, reason: 'tried again next time');
    expect(h.findingGenres, isFalse);
  });

  test('times read naturally', () {
    expect([for (final m in [0, 48, 60, 312, 11180]) listenTime(m * 60000)], ['0 min', '48 min', '1 h', '5 h 12 min', '186 h']);
  });
}
