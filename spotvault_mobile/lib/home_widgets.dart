import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:audio_service/audio_service.dart' show MediaItem;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart' show ProcessingState;

import 'library_store.dart';
import 'listening.dart';
import 'player_service.dart';

/// Home Screen and Lock Screen widgets.
///
/// Sends the phone a small summary (song, cover, minutes per day, top songs) when
/// something changes, and does what the widget buttons ask for. The widgets draw
/// themselves: ios/Widgets + ios/Shared, and packages/spotvault_widgets for Android.
/// Covers are shrunk there too: iPhone doesn't let Flutter handle pictures while
/// the app is in the background, which is when songs mostly change.
class HomeWidgets {
  HomeWidgets(this.ps, this.store, this.history, {this.channel = const MethodChannel('spotvault/widgets'), DateTime Function()? now}) : now = now ?? DateTime.now;

  final PlayerService ps;
  final LibraryStore store;
  final ListenHistory history;
  final MethodChannel channel;
  final DateTime Function() now;

  static bool get supported => Platform.isIOS || Platform.isAndroid;

  Timer? _debounce, _slow;
  StreamSubscription? _jumps;
  bool _topOld = true;
  List<Map<String, Object?>> _top = const [];
  String _topDay = '';

  /// Call once the player is ready (its saved queue is back): a button pressed
  /// while the app was closed is waiting for this.
  Future<void> start() async {
    channel.setMethodCallHandler((call) async {
      if (call.method == 'action') await act('${call.arguments}');
    });
    ps.addListener(_soon);
    store.addListener(_soon);
    history.addListener(_newPlay);
    _jumps = ps.player.positionDiscontinuityStream.listen((_) => _soon());
    // Android's progress line doesn't move by itself, and the minutes go up.
    _slow = Timer.periodic(const Duration(seconds: 30), (_) {
      if (ps.player.playing) push(force: Platform.isAndroid);
    });
    try {
      await push();
      await channel.invokeMethod('ready');
    } on MissingPluginException {
      stop();
    }
  }

  void stop() {
    ps.removeListener(_soon);
    store.removeListener(_soon);
    history.removeListener(_newPlay);
    _debounce?.cancel();
    _slow?.cancel();
    _jumps?.cancel();
  }

  void _newPlay() {
    _topOld = true;
    _soon();
  }

  /// A song change reports many times within a moment; the widgets need the end of it.
  void _soon() => _debounce ??= Timer(const Duration(milliseconds: 400), () {
        _debounce = null;
        push();
      });

  // ---------------------------------------------------------------- buttons
  Future<void> act(String what) async {
    final p = ps.player;
    if (what == 'like') {
      final id = ps.current?.id;
      if (id != null && store.tracks.containsKey(id)) store.toggleLike(id);
    } else if (ps.hasQueue) {
      switch (what) {
        case 'toggle':
          p.playing ? await p.pause() : unawaited(p.play());
        case 'next':
          await ps.next();
          if (!p.playing) unawaited(p.play());
        case 'previous':
          await ps.previous();
          if (!p.playing) unawaited(p.play());
      }
      // Give the player a moment, so the widget is redrawn with the new song.
      await Future.delayed(const Duration(milliseconds: 200));
    }
    await push(force: true);
  }

  // ---------------------------------------------------------------- sending
  Map<String, Object?> snapshot() {
    final p = ps.player, state = p.sequenceState, d = now();
    final tag = state.currentSource?.tag;
    final item = tag is MediaItem ? tag : null;
    final track = item == null ? null : store.tracks[item.id];
    final day = LibraryStore.dayKey(d);
    if (_topOld || _topDay != day) {
      _topOld = false;
      _topDay = day;
      _top = [
        for (final r in history.summary(ListenRange.week).songs.take(3))
          {'title': r.song.title, 'artist': r.song.artist, 'plays': r.plays, 'cover': _artOf(store.tracks[r.song.id])},
      ];
    }
    return {
      'title': item?.title ?? '',
      'artist': item?.artist ?? '',
      'cover': _coverPath(item?.artUri),
      'canLike': track != null,
      'liked': track != null && store.isLiked(track.id),
      'playing': p.playing && p.processingState != ProcessingState.completed && p.processingState != ProcessingState.idle,
      'pos': p.position.inMilliseconds,
      'len': (p.duration ?? item?.duration ?? Duration.zero).inMilliseconds,
      'speed': p.speed,
      'at': d.millisecondsSinceEpoch,
      // By day, not as a total: the widget moves on at midnight without the app.
      'days': {
        for (var i = 0; i < 7; i++) LibraryStore.dayKey(DateTime(d.year, d.month, d.day - i)): store.listenDays[LibraryStore.dayKey(DateTime(d.year, d.month, d.day - i))] ?? 0,
      },
      'top': _top,
    };
  }

  String _artOf(Track? t) => t == null ? '' : store.artFor(t)?.path ?? '';

  // Online songs: their cover is saved to a file first.
  String _webUrl = '', _webFile = '';
  String _coverPath(Uri? art) {
    if (art == null) return '';
    if (art.isScheme('file')) return art.toFilePath();
    if (!art.isScheme('http') && !art.isScheme('https')) return '';
    final url = '$art';
    if (url != _webUrl) {
      _webUrl = url;
      _webFile = '';
      unawaited(_fetchCover(art));
    }
    return _webFile;
  }

  Future<void> _fetchCover(Uri art) async {
    try {
      final res = await http.get(art).timeout(const Duration(seconds: 12));
      if (res.statusCode != 200 || '$art' != _webUrl) return;
      // Two names in turn, so a new cover is never mistaken for the old one.
      _webTurn = !_webTurn;
      final f = File('${Directory.systemTemp.path}/widget_cover_${_webTurn ? 1 : 2}');
      await f.writeAsBytes(res.bodyBytes, flush: true);
      if ('$art' != _webUrl) return;
      _webFile = f.path;
      _soon();
    } catch (e) {
      debugPrint('widget cover: $e');
    }
  }

  bool _webTurn = false;
  String _sent = '';
  int _sentStart = 0;
  Future<void>? _sending;
  bool _again = false, _forceAgain = false;

  /// Sends the summary if something a widget shows has changed.
  Future<void> push({bool force = false}) {
    if (_sending != null) {
      _again = true;
      _forceAgain |= force;
      return _sending!;
    }
    return _sending = _push(force).whenComplete(() => _sending = null);
  }

  Future<void> _push(bool force) async {
    do {
      _again = false;
      final s = snapshot();
      // When the song started, as the clock says: only a jump or a pause changes it.
      final start = (s['at'] as int) - (s['pos'] as int);
      final looks = jsonEncode({
        ...s,
        'pos': s['playing'] == true ? 0 : (s['pos'] as int) ~/ 1000,
        'at': 0,
        'days': {for (final e in (s['days'] as Map).entries) e.key: (e.value as int) ~/ 300000},
      });
      final jumped = s['playing'] == true && (start - _sentStart).abs() > 1500;
      if (force || _forceAgain || looks != _sent || jumped) {
        _forceAgain = false;
        _sent = looks;
        _sentStart = start;
        try {
          await channel.invokeMethod('update', jsonEncode(s));
        } on PlatformException catch (e) {
          debugPrint('widgets not updated: $e');
        }
      }
      force = false;
    } while (_again);
  }
}
