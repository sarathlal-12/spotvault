import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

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
  HeardSong(this.key, {required this.title, required this.artist, this.id = ''});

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

  /// The "All time" bar next to the months of a year.
  final bool total;
  ListenBar(this.label, this.ms, {this.total = false});
}

/// Everything the summary page and the shared image show for one range.
class ListenSummary {
  final ListenRange range;
  final int totalMs;
  final List<ListenBar> bars;
  final List<RankedSong> songs;

  /// (artist, time, a song of theirs for the picture)
  final List<(String, int, HeardSong?)> artists;

  /// Songs were only recorded from this day on, and the range starts earlier.
  final DateTime? songsSince;
  ListenSummary({required this.range, required this.totalMs, required this.bars, required this.songs, required this.artists, this.songsSince});

  bool get isEmpty => totalMs == 0 && songs.isEmpty;
}

/// What was played on which day (songs, plays, time), kept in listening.json
/// next to the library. The totals per day from before 3.0 stay in the library file.
class ListenHistory extends ChangeNotifier {
  final LibraryStore store;
  final DateTime Function() now;
  ListenHistory(this.store, {DateTime Function()? now}) : now = now ?? DateTime.now;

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
    if (counted) notifyListeners();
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
        songs['$k'] = HeardSong('$k', title: '${m['t'] ?? ''}', artist: '${m['a'] ?? ''}', id: '${m['i'] ?? ''}');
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
              for (final s in songs.values) s.key: {'t': s.title, 'a': s.artist, if (s.id.isNotEmpty) 'i': s.id},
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

  /// The first day anything was heard on, or null.
  DateTime? get _firstDay {
    final all = [...store.listenDays.keys, ...days.keys];
    return all.isEmpty ? null : DateTime.tryParse(all.reduce((a, b) => a.compareTo(b) < 0 ? a : b));
  }

  ListenSummary summary(ListenRange range) {
    // Plays from before the history (3.0) have no day. In the year it all began
    // that doesn't matter: they belong to this year, so Year is the same as All time.
    final first = _firstDay;
    final whole = range == ListenRange.all || (range == ListenRange.year && (first == null || first.year == now().year));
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
    if (whole) {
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
    if (whole) {
      store.listenArtists.forEach((raw, ms) {
        final name = mainArtist(raw), old = byArtist[name.toLowerCase()];
        if (name.isNotEmpty && ms > (old?.$2 ?? 0)) byArtist[name.toLowerCase()] = (old?.$1 ?? name, ms, old?.$3);
      });
    }
    final artists = byArtist.values.where((a) => a.$2 > 0).toList()..sort((a, b) => b.$2.compareTo(a.$2));

    final total = _total(fromKey, whole);

    final recorded = days.isEmpty ? null : days.keys.reduce((a, b) => a.compareTo(b) < 0 ? a : b);
    final older = recorded != null && store.listenDays.keys.any((d) => d.compareTo(fromKey) >= 0 && d.compareTo(recorded) < 0);
    return ListenSummary(
      range: range,
      totalMs: total,
      bars: _bars(range),
      songs: ranked.where((r) => r.plays > 0).toList(),
      artists: artists,
      songsSince: older && !whole ? DateTime.parse(recorded) : null,
    );
  }

  int _total(String fromKey, bool whole) {
    var total = 0;
    store.listenDays.forEach((day, ms) {
      if (day.compareTo(fromKey) >= 0) total += ms;
    });
    // Days older than a year are dropped; the time per artist isn't.
    return whole ? math.max(total, store.listenArtists.values.fold<int>(0, (a, b) => a + b)) : total;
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
        final began = _firstDay;
        return [
          // No empty months from before the first song.
          for (var m = began?.year == d.year ? began!.month : 1; m <= d.month; m++) ListenBar(_months[m - 1], sum((x) => x.year == d.year && x.month == m)),
          ListenBar('All time', _total('', true), total: true),
        ];
      case ListenRange.all:
        final began = _firstDay ?? d, first = began.year;
        final months = (d.year - first) * 12 + d.month - began.month + 1;
        // Years say nothing until there are more than twelve months.
        if (months <= 12) {
          return [
            for (var i = 0; i < months; i++)
              () {
                final m = DateTime(first, began.month + i);
                return ListenBar(_months[m.month - 1], sum((x) => x.year == m.year && x.month == m.month));
              }(),
          ];
        }
        return [for (var y = first; y <= d.year; y++) ListenBar('$y', sum((x) => x.year == y))];
    }
  }
}

const _months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];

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
