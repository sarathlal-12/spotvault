import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'library_store.dart';

/// The time ranges of "Your listening".
enum ListenRange {
  today('Today'),
  week('7 days'),
  month('Month'),
  year('Year'),
  all('All time');

  final String label;
  const ListenRange(this.label);

  /// "Sarath's last 7 days", "this month"… on the Home card and the shared image.
  String get phrase => switch (this) { today => 'today', week => 'last 7 days', month => 'this month', year => 'this year', all => 'all time' };
}

/// Decides when a song counts as played: after 20 seconds of listening
/// (or nearly all of a shorter song). Skipping through songs doesn't count.
class PlayCounter {
  static const _need = 20000;
  String? _id;
  int _heard = 0;
  int _lastPos = 0;
  bool _counted = false;

  /// Call while a song plays, with the time since the last call. True once per play.
  bool tick(String id, {required int elapsedMs, required int positionMs, required int lengthMs, bool looping = false}) {
    // The same song from its start again (repeat, or played again) is a new play.
    final again = _counted && !looping && positionMs < 4000 && positionMs < _lastPos;
    if (id != _id || again) {
      _id = id;
      _heard = 0;
      _counted = false;
    }
    _lastPos = positionMs;
    _heard += elapsedMs;
    final need = lengthMs > 0 && lengthMs * 0.8 < _need ? (lengthMs * 0.8).round() : _need;
    if (_counted || _heard < need) return false;
    return _counted = true;
  }
}

/// One song in the history. Songs are remembered by name, so deleting a song,
/// merging copies or moving to another phone doesn't lose or split it.
class HeardSong {
  final String key;
  String title, artist;

  /// The library song it was last played as.
  String id;

  /// Null: not looked up yet. Empty: looked up, not found.
  String? genre;
  HeardSong(this.key, {required this.title, required this.artist, this.id = '', this.genre});

  String get mainArtist => ListenHistory.mainArtist(artist);
}

class RankedSong {
  final HeardSong song;
  final int plays, ms;
  RankedSong(this.song, this.plays, this.ms);
}

class ListenBar {
  final String label;
  final int ms;
  ListenBar(this.label, this.ms);
}

/// Everything the summary page and the shared image show for one range.
class ListenSummary {
  final ListenRange range;
  final int totalMs;
  final List<ListenBar> bars;
  final List<RankedSong> songs;

  /// (artist, time, a song of theirs for the picture)
  final List<(String, int, HeardSong?)> artists;

  /// (genre, share of the listening with a known genre, 0..1)
  final List<(String, double)> genres;

  /// Songs were only recorded from this day on, and the range starts earlier.
  final DateTime? songsSince;
  ListenSummary({required this.range, required this.totalMs, required this.bars, required this.songs, required this.artists, required this.genres, this.songsSince});

  bool get isEmpty => totalMs == 0 && songs.isEmpty;
}

/// What was played on which day (songs, plays, time), kept in listening.json
/// next to the library. The totals per day from before 3.0 stay in the library file.
class ListenHistory extends ChangeNotifier {
  final LibraryStore store;
  final DateTime Function() now;
  final http.Client Function() client;
  ListenHistory(this.store, {DateTime Function()? now, http.Client Function()? client})
      : now = now ?? DateTime.now,
        client = client ?? http.Client.new;

  final Map<String, HeardSong> songs = {};

  /// day -> song key -> [plays, ms]
  final Map<String, Map<String, List<int>>> days = {};

  /// Listening per hour of the latest day (for "Today").
  String _hoursDay = '';
  List<int> _hours = List.filled(24, 0);

  static String mainArtist(String artist) => artist.split(RegExp(r',|;| & | feat\.? | ft\.? ', caseSensitive: false)).first.trim();
  static String keyOf(String title, String artist) => '${title.trim().toLowerCase()}\n${mainArtist(artist).toLowerCase()}';

  // ---------------------------------------------------------------- recording
  /// Adds [ms] of listening to [t]; [counted] when this makes it a play.
  void heard(Track t, int ms, {bool counted = false}) {
    final d = now(), day = LibraryStore.dayKey(d);
    final key = keyOf(t.title, t.artist);
    final song = songs.putIfAbsent(key, () => HeardSong(key, title: t.title, artist: t.artist));
    if (store.tracks.containsKey(t.id)) song.id = t.id;
    final row = days.putIfAbsent(day, () => {}).putIfAbsent(key, () => [0, 0]);
    if (counted) row[0]++;
    row[1] += ms;
    if (_hoursDay != day) {
      _hoursDay = day;
      _hours = List.filled(24, 0);
    }
    _hours[d.hour] += ms;
    _dirty = true;
    if (counted) {
      notifyListeners();
      unawaited(findGenres([song]));
    }
  }

  // ---------------------------------------------------------------- file
  bool _dirty = false;
  Future<void>? _writing;
  bool _unreadable = false;
  File get _file => File('${store.baseDir.path}/listening.json');

  Future<void> load() async {
    try {
      if (!await _file.exists()) return;
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      (j['songs'] as Map? ?? const {}).forEach((k, v) {
        final m = v as Map;
        songs['$k'] = HeardSong('$k', title: '${m['t'] ?? ''}', artist: '${m['a'] ?? ''}', id: '${m['i'] ?? ''}', genre: m['g'] as String?);
      });
      (j['days'] as Map? ?? const {}).forEach((d, rows) {
        days['$d'] = {
          for (final e in (rows as Map).entries) '${e.key}': [((e.value as List)[0] as num).toInt(), ((e.value as List)[1] as num).toInt()],
        };
      });
      final h = (j['hours'] as List?)?.map((x) => (x as num).toInt()).toList();
      if (h != null && h.length == 24) {
        _hours = h;
        _hoursDay = '${j['hoursDay'] ?? ''}';
      }
    } catch (e) {
      debugPrint('listening.json unreadable: $e');
      _unreadable = true;
    }
  }

  /// Writes the history if it changed (temp file + rename, so a crash never breaks it).
  Future<void> save() => _writing ??= _write().whenComplete(() => _writing = null);

  Future<void> _write() async {
    if (!_dirty) return;
    _dirty = false;
    try {
      if (_unreadable && await _file.exists()) await _file.rename('${_file.path}.broken');
      _unreadable = false;
      final tmp = File('${_file.path}.tmp');
      await tmp.writeAsString(
          jsonEncode({
            'songs': {
              for (final s in songs.values) s.key: {'t': s.title, 'a': s.artist, if (s.id.isNotEmpty) 'i': s.id, if (s.genre != null) 'g': s.genre},
            },
            'days': days,
            'hoursDay': _hoursDay,
            'hours': _hours,
          }),
          flush: true);
      await tmp.rename(_file.path);
    } catch (e) {
      _dirty = true;
      debugPrint('listening.json not saved: $e');
    }
  }

  // ---------------------------------------------------------------- summary
  DateTime? _start(ListenRange r) {
    final d = now(), today = DateTime(d.year, d.month, d.day);
    return switch (r) {
      ListenRange.today => today,
      ListenRange.week => DateTime(d.year, d.month, d.day - 6),
      ListenRange.month => DateTime(d.year, d.month),
      ListenRange.year => DateTime(d.year),
      ListenRange.all => null,
    };
  }

  ListenSummary summary(ListenRange range) {
    final from = _start(range);
    final fromKey = from == null ? '' : LibraryStore.dayKey(from);
    final rows = <String, List<int>>{};
    days.forEach((day, songs) {
      if (day.compareTo(fromKey) < 0) return;
      songs.forEach((k, v) {
        final r = rows.putIfAbsent(k, () => [0, 0]);
        r[0] += v[0];
        r[1] += v[1];
      });
    });
    if (range == ListenRange.all) {
      // Plays counted before the history existed.
      final before = <String, int>{};
      store.playCounts.forEach((id, n) {
        final t = store.tracks[id];
        if (t == null) return;
        final key = keyOf(t.title, t.artist);
        songs.putIfAbsent(key, () => HeardSong(key, title: t.title, artist: t.artist)).id = id;
        before[key] = (before[key] ?? 0) + n;
      });
      before.forEach((k, n) {
        final r = rows.putIfAbsent(k, () => [0, 0]);
        if (n > r[0]) r[0] = n;
      });
    }
    final ranked = [
      for (final e in rows.entries)
        if (songs[e.key] != null) RankedSong(songs[e.key]!, e.value[0], e.value[1]),
    ]..sort((a, b) => b.plays != a.plays ? b.plays.compareTo(a.plays) : b.ms.compareTo(a.ms));

    final byArtist = <String, (String, int, HeardSong?)>{};
    for (final r in ranked) {
      final name = r.song.mainArtist;
      if (name.isEmpty) continue;
      final old = byArtist[name.toLowerCase()];
      byArtist[name.toLowerCase()] = (old?.$1 ?? name, (old?.$2 ?? 0) + r.ms, old?.$3 ?? r.song);
    }
    if (range == ListenRange.all) {
      store.listenArtists.forEach((raw, ms) {
        final name = mainArtist(raw), old = byArtist[name.toLowerCase()];
        if (name.isNotEmpty && ms > (old?.$2 ?? 0)) byArtist[name.toLowerCase()] = (old?.$1 ?? name, ms, old?.$3);
      });
    }
    final artists = byArtist.values.where((a) => a.$2 > 0).toList()..sort((a, b) => b.$2.compareTo(a.$2));

    // Plays from before the history have no time, so all of "All time" is weighed by plays.
    final genres = <String, int>{};
    var known = 0;
    for (final r in ranked) {
      final g = r.song.genre ?? '';
      final weight = range == ListenRange.all ? r.plays : r.ms;
      if (g.isEmpty || weight == 0) continue;
      genres[g] = (genres[g] ?? 0) + weight;
      known += weight;
    }
    final topGenres = genres.entries.toList()..sort((a, b) => b.value.compareTo(a.value));

    var total = 0;
    store.listenDays.forEach((day, ms) {
      if (day.compareTo(fromKey) >= 0) total += ms;
    });
    if (range == ListenRange.all) {
      final artistsTotal = store.listenArtists.values.fold<int>(0, (a, b) => a + b);
      if (artistsTotal > total) total = artistsTotal; // days older than a year are dropped
    }

    final first = days.isEmpty ? null : days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    final older = first != null && store.listenDays.keys.any((d) => d.compareTo(fromKey) >= 0 && d.compareTo(first) < 0);
    return ListenSummary(
      range: range,
      totalMs: total,
      bars: _bars(range),
      songs: ranked.where((r) => r.plays > 0).toList(),
      artists: artists,
      genres: [for (final e in topGenres) (e.key, e.value / known)],
      songsSince: older && range != ListenRange.all ? DateTime.parse(first) : null,
    );
  }

  List<ListenBar> _bars(ListenRange range) {
    final d = now();
    int sum(bool Function(DateTime) test) {
      var ms = 0;
      store.listenDays.forEach((k, v) {
        final day = DateTime.tryParse(k);
        if (day != null && test(day)) ms += v;
      });
      return ms;
    }

    switch (range) {
      case ListenRange.today:
        final hours = _hoursDay == LibraryStore.dayKey(d) ? _hours : List.filled(24, 0);
        const labels = ['12a', '3a', '6a', '9a', '12p', '3p', '6p', '9p'];
        return [for (var i = 0; i < 8; i++) ListenBar(labels[i], hours[i * 3] + hours[i * 3 + 1] + hours[i * 3 + 2])];
      case ListenRange.week:
        const names = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
        return [
          for (var i = 6; i >= 0; i--)
            () {
              final day = DateTime(d.year, d.month, d.day - i);
              return ListenBar(names[day.weekday - 1], store.listenDays[LibraryStore.dayKey(day)] ?? 0);
            }(),
        ];
      case ListenRange.month:
        final last = DateTime(d.year, d.month + 1, 0).day;
        return [
          for (var a = 1; a <= last; a += 7)
            ListenBar(a + 6 >= last && a == last ? '$a' : '$a–${a + 6 > last ? last : a + 6}',
                sum((x) => x.year == d.year && x.month == d.month && x.day >= a && x.day < a + 7)),
        ];
      case ListenRange.year:
        return [for (var m = 1; m <= 12; m++) ListenBar('JFMAMJJASOND'[m - 1], sum((x) => x.year == d.year && x.month == m))];
      case ListenRange.all:
        var first = d.year;
        for (final k in store.listenDays.keys) {
          final y = DateTime.tryParse(k)?.year;
          if (y != null && y < first) first = y;
        }
        return [for (var y = first; y <= d.year; y++) ListenBar('$y', sum((x) => x.year == y))];
    }
  }

  // ---------------------------------------------------------------- genres
  final List<HeardSong> _wanted = [];
  bool _looking = false;

  /// True while genres are being looked up.
  bool get findingGenres => _looking;

  /// Between two lookups: Apple's free search allows about 20 a minute.
  @visibleForTesting
  Duration genrePause = const Duration(milliseconds: 3200);

  /// Looks up missing genres one by one and remembers them.
  Future<void> findGenres(Iterable<HeardSong> list) async {
    for (final s in list) {
      if (s.genre == null && !_wanted.contains(s)) _wanted.add(s);
    }
    if (_looking || _wanted.isEmpty) return;
    _looking = true;
    notifyListeners();
    final c = client();
    try {
      while (_wanted.isNotEmpty) {
        final s = _wanted.first;
        s.genre = await _genreOf(c, s);
        _wanted.remove(s);
        _dirty = true;
        notifyListeners();
        if (_wanted.isNotEmpty) await Future.delayed(genrePause);
      }
    } catch (e) {
      // Offline or asked too often: the songs stay unknown and are tried again later.
      debugPrint('genre lookup stopped: $e');
      _wanted.clear();
    } finally {
      c.close();
      _looking = false;
      notifyListeners();
      unawaited(save());
    }
  }

  static Set<String> _words(String s) => {
        for (final w in s
            .toLowerCase()
            .replaceAll(RegExp(r'[\(\[].*?[\)\]]'), ' ')
            .split(RegExp(r'[^\p{L}\p{M}\p{N}]+', unicode: true)))
          if (w.isNotEmpty) w,
      };

  /// The song's genre in Apple's music search; else what its artist mostly makes; else ''.
  Future<String> _genreOf(http.Client c, HeardSong s) async {
    final title = _words(s.title), artist = _words(s.mainArtist);
    if (title.isEmpty) return '';
    final hits = await _search(c, '${title.join(' ')} ${s.mainArtist}'.trim());
    bool by(Map r) => artist.isNotEmpty && _words('${r['artistName']}').intersection(artist).isNotEmpty;
    String genre(Map r) => '${r['primaryGenreName'] ?? ''}'.trim();
    for (final r in hits) {
      if (genre(r).isEmpty || !_words('${r['trackName']}').containsAll(title)) continue;
      if (artist.isEmpty || by(r)) return genre(r);
    }
    final counts = <String, int>{};
    for (final r in hits.where(by)) {
      if (genre(r).isNotEmpty) counts[genre(r)] = (counts[genre(r)] ?? 0) + 1;
    }
    if (counts.isEmpty) return '';
    return (counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value))).first.key;
  }

  Future<List<Map>> _search(http.Client c, String term) async {
    final res = await c
        .get(Uri.https('itunes.apple.com', '/search', {'term': term, 'media': 'music', 'entity': 'song', 'limit': '10', 'country': store.trendCountry, 'lang': 'en_us'}))
        .timeout(const Duration(seconds: 12));
    if (res.statusCode != 200) throw HttpException('search answered ${res.statusCode}');
    return [for (final r in (jsonDecode(utf8.decode(res.bodyBytes))['results'] as List)) r as Map];
  }
}

/// "48 min", "5 h 12 min", "186 h".
String listenTime(int ms) {
  final (big, unit) = listenTimeParts(ms);
  return unit.isEmpty ? big : '$big $unit';
}

(String, String) listenTimeParts(int ms) {
  final m = ms ~/ 60000;
  if (m < 60) return ('$m', 'min');
  if (m < 100 * 60) return m % 60 == 0 ? ('${m ~/ 60}', 'h') : ('${m ~/ 60} h ${m % 60}', 'min');
  return ('${m ~/ 60}', 'h');
}
