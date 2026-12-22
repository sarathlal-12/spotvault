import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'app_state.dart' show lyricsService;
import 'phone_dedupe.dart';
import 'library_store.dart';
import 'phone_engine.dart';
import 'sync_service.dart';

/// A song found by searching online (on the phone or through the PC).
class OnlineSong {
  final String title;
  final String artist;
  final String duration;
  final String url;
  final String thumb;

  OnlineSong({required this.title, required this.artist, required this.duration, required this.url, required this.thumb});

  factory OnlineSong.fromJson(Map<String, dynamic> j) => OnlineSong(
        title: (j['title'] as String?) ?? '',
        artist: (j['artist'] as String?) ?? '',
        duration: (j['duration'] as String?) ?? '',
        url: (j['url'] as String?) ?? '',
        thumb: (j['thumb'] as String?) ?? '',
      );

  Map<String, dynamic> toJson() => {'title': title, 'artist': artist, 'duration': duration, 'url': url, 'thumb': thumb};
}

enum DlState { connecting, downloading, copying, saved, failed }

/// One "Save" tap: the phone (or the PC) downloads the song into a playlist.
class DlJob {
  final OnlineSong song;
  final String folder;
  final String playlistTitle;

  /// Ghost Queue: play this song next as soon as it reaches the phone.
  final bool playWhenReady;
  DlState state = DlState.connecting;
  String message;

  /// Every playlist the song should end up in.
  final List<PlaylistInfo> playlists;

  /// The song can't be downloaded, but this other upload of it can. Nothing is
  /// saved until the user says so ([PcLink.saveOther]).
  OnlineSong? other;
  DlJob(this.song, this.folder, this.playlistTitle, {this.playWhenReady = false, this.playlists = const [], bool onPhone = true})
      : message = onPhone ? 'Starting…' : 'Connecting to your PC…';

  bool get finished => state == DlState.saved || state == DlState.failed;
}

class PcException implements Exception {
  final String message;
  PcException(this.message);
  @override
  String toString() => message;
}

/// Finds, previews and saves songs. By default the phone does it itself
/// ([PhoneEngine]); with "Use my PC" on, the SpotVault PC does the work and
/// the phone copies the file over (the original bridge). Both speak the
/// same HTTP API.
class PcLink extends ChangeNotifier {
  final LibraryStore store;
  final SyncService sync;
  PcLink(this.store, this.sync);

  String? _host;
  int _port = kHttpPort;
  final List<DlJob> jobs = [];
  Future<void> _syncChain = Future.value();

  /// Called after a download has been copied to the phone.
  Future<void> Function()? afterSync;

  /// Ghost Queue: called with the song once it is on the phone.
  Future<void> Function(Track)? onReady;

  /// A song couldn't be downloaded, but another version was found ([DlJob.other]).
  void Function(DlJob)? onOtherVersion;

  /// True when songs are downloaded on the phone, false when the PC does it.
  bool get onPhone => !store.useBridge;

  String get _token => onPhone ? PhoneEngine.instance.token : store.pin;

  Future<void> setUseBridge(bool v) async {
    if (store.useBridge == v) return;
    store.useBridge = v;
    _host = null;
    _port = kHttpPort;
    store.changed();
    notifyListeners();
  }

  Map<String, String> get _headers => {
        'X-SpotVault-Pin': _token,
        'X-SpotVault-Device': Platform.isAndroid ? 'Android phone' : 'Phone',
      };

  String get _hostText => _port == kHttpPort ? _host! : '$_host:$_port';

  Uri _uri(String path, [Map<String, String>? q]) => Uri(scheme: 'http', host: _host, port: _port, path: path, queryParameters: q);

  Future<bool> _alive(String host, int port) async {
    try {
      final res = await http.get(Uri(scheme: 'http', host: host, port: port, path: '/api/status')).timeout(const Duration(seconds: 4));
      return res.statusCode == 200 && jsonDecode(res.body)['app'] == 'SpotVault';
    } catch (_) {
      return false;
    }
  }

  /// Starts the phone's downloader, or finds the PC: the last one used
  /// first, then a Wi-Fi scan.
  Future<void> connect() async {
    if (onPhone) {
      final e = PhoneEngine.instance;
      try {
        await e.ensureStarted(
          musicDir: store.musicDir.path,
          artDir: '${store.baseDir.path}/engine_art',
          dataDir: store.baseDir.path,
        );
      } on EngineException catch (x) {
        throw PcException(x.message);
      }
      _host = '127.0.0.1';
      _port = e.port;
      return;
    }
    if (_host == '127.0.0.1') _host = null;
    if (store.pin.isEmpty) {
      throw PcException('Connect this phone to your PC once first: open the Sync tab, enter the address and PIN, and tap Sync now.');
    }
    if (_host != null && await _alive(_host!, _port)) return;
    if (store.lastHost.isNotEmpty) {
      final (h, p) = SyncService.parseHost(store.lastHost);
      if (await _alive(h, p)) {
        _host = h;
        _port = p;
        return;
      }
    }
    final found = await sync.discover();
    for (final pc in found) {
      if (await _alive(pc.host, pc.port)) {
        _host = pc.host;
        _port = pc.port;
        store.lastHost = _hostText;
        await store.save();
        return;
      }
    }
    _host = null;
    throw PcException('No PC found. Open SpotVault on your PC and make sure this phone is on the same Wi-Fi.');
  }

  void _checkStatus(http.Response res) {
    if (res.statusCode == 401) throw PcException('The PIN changed on your PC. Enter the new PIN in the Sync tab.');
    if (res.statusCode == 429) throw PcException('Too many wrong PINs. Wait a minute and try again.');
    if (res.statusCode != 200) {
      String msg = 'PC answered ${res.statusCode}';
      try {
        msg = (jsonDecode(utf8.decode(res.bodyBytes))['error'] as String?) ?? msg;
      } catch (_) {}
      throw PcException(msg);
    }
  }

  /// [source] limits the phone's search to one source ('ytmusic', 'soundcloud', 'youtube').
  Future<List<OnlineSong>> search(String query, {String source = ''}) async {
    await connect();
    try {
      final res = await http
          .get(_uri('/api/search', {'q': query, if (source.isNotEmpty) 'src': source}), headers: _headers)
          .timeout(const Duration(seconds: 70));
      _checkStatus(res);
      final list = (jsonDecode(utf8.decode(res.bodyBytes))['results'] as List).cast<Map<String, dynamic>>();
      return [for (final j in list) OnlineSong.fromJson(j)].where((s) => s.url.isNotEmpty).toList();
    } catch (e) {
      if (onPhone) await PhoneEngine.instance.note('search "$query" failed: $e');
      rethrow;
    }
  }

  /// Trending charts: {"charts": [{id, title}], "songs": [{title, artist, art, url, secs}]}.
  Future<Map<String, dynamic>> trending({String country = 'IN', String chart = 'apple'}) async {
    await connect();
    final res = await http
        .get(_uri('/api/trending', {'country': country, 'chart': chart}), headers: _headers)
        .timeout(const Duration(seconds: 40));
    _checkStatus(res);
    return (jsonDecode(utf8.decode(res.bodyBytes)) as Map).cast<String, dynamic>();
  }

  /// Search suggestions while typing. Never throws; empty when unavailable.
  Future<List<String>> suggest(String text) async {
    try {
      await connect();
      final res = await http.get(_uri('/api/suggest', {'q': text}), headers: _headers).timeout(const Duration(seconds: 6));
      if (res.statusCode != 200) return const [];
      return List<String>.from(jsonDecode(utf8.decode(res.bodyBytes))['suggestions'] as List);
    } catch (_) {
      return const [];
    }
  }

  /// The phone downloader's log, for the "Downloader log" screen.
  Future<String> engineLog() {
    PhoneEngine.instance.logPath ??= '${store.baseDir.path}/engine.log';
    return PhoneEngine.instance.readLog();
  }

  /// Stream address for listening to a song before downloading it.
  Future<Uri> previewUri(OnlineSong song) async {
    await connect();
    return _uri('/api/preview', {'url': song.url, 'pin': _token});
  }

  /// A stream for a chart song: its link, or the best match for its name.
  Future<Uri> streamFor(Map<String, dynamic> s) async {
    await connect();
    final url = '${s['url'] ?? ''}';
    return _uri('/api/preview', {
      if (url.isNotEmpty) 'url': url else 'q': '${s['title']} ${s['artist'] ?? ''}'.trim(),
      'pin': _token,
    });
  }

  DlJob? jobFor(OnlineSong song) {
    for (final j in jobs.reversed) {
      if (j.song.url == song.url) return j;
    }
    return null;
  }

  /// Downloads [song] into [playlist]: on the phone, or on the PC followed
  /// by a copy to the phone.
  /// Saves [song] into [playlist], and into [also] too: downloaded once, shown in each.
  Future<void> download(OnlineSong song, PlaylistInfo playlist, {List<PlaylistInfo> also = const [], bool playWhenReady = false}) async {
    final phone = onPhone;
    final job = DlJob(song, playlist.folder, playlist.name, playWhenReady: playWhenReady, playlists: [playlist, ...also], onPhone: phone);
    jobs.add(job);
    notifyListeners();
    // Already on this phone: list that copy in the playlists, don't download again.
    final have = phone ? songOnPhone(song.title, song.artist, _secs(song.duration)) : null;
    if (have != null) {
      final targets = [playlist, ...also];
      final wasThere = targets.every((p) => store.playlists.any((x) => x.folder == p.folder && x.trackIds.contains(have.id)));
      for (final p in targets) {
        store.addPhoneTrack(have, folder: p.folder, title: p.name);
      }
      final where = also.isEmpty ? playlist.name : '${also.length + 1} playlists';
      _set(job, DlState.saved, wasThere ? 'Already in $where' : 'Already on your phone · added to $where');
      if (job.playWhenReady) await onReady?.call(have);
      return;
    }
    try {
      await connect();
      final res = await http
          .post(_uri('/api/download'),
              headers: {..._headers, 'Content-Type': 'application/json'},
              body: jsonEncode({
                'url': song.url,
                'folder': playlist.folder,
                'title': song.title,
                'artist': song.artist,
                'thumb': song.thumb,
                if (phone) 'secs': _secs(song.duration),
                if (also.isNotEmpty && !phone) 'also': [for (final p in also) p.folder],
              }))
          .timeout(const Duration(seconds: 20));
      if (res.statusCode == 400) {
        final err = (jsonDecode(utf8.decode(res.bodyBytes))['error'] as String?) ?? '';
        throw PcException(err.contains('not on this PC')
            ? '"${playlist.name}" is not on your PC. Pick a playlist that came from the PC, or switch off "Use my PC".'
            : err);
      }
      _checkStatus(res);
      final id = jsonDecode(res.body)['id'] as String;

      _set(job, DlState.downloading, phone ? 'Downloading…' : 'Downloading on your PC…');
      final deadline = DateTime.now().add(const Duration(minutes: 10));
      Map<String, dynamic> j;
      var lostSince = DateTime.now();
      var lost = false;
      while (true) {
        await Future.delayed(Duration(milliseconds: phone ? 800 : 2000));
        http.Response r;
        try {
          r = await http.get(_uri('/api/job', {'id': id}), headers: _headers).timeout(const Duration(seconds: 15));
        } catch (e) {
          // The phone may have put the app to sleep for a moment; the
          // downloader comes back on the same port and keeps the job.
          if (!lost) {
            lost = true;
            lostSince = DateTime.now();
            if (phone) await PhoneEngine.instance.note('job $id: lost contact ($e), waiting');
          }
          if (DateTime.now().difference(lostSince) > const Duration(seconds: 60)) rethrow;
          continue;
        }
        lost = false;
        _checkStatus(r);
        j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
        if (j['state'] == 'done' || j['state'] == 'failed') break;
        final step = (j['step'] as String?) ?? '';
        if (step.isNotEmpty && step != job.message) _set(job, DlState.downloading, step);
        if (DateTime.now().isAfter(deadline)) {
          throw PcException(phone ? 'This download is taking too long. Try again later.' : 'The PC is taking too long. Try again later.');
        }
      }
      if (j['state'] == 'failed') {
        final why = (j['error'] as String?) ?? '';
        if (j['alt'] is Map) {
          job.other = OnlineSong.fromJson((j['alt'] as Map).cast<String, dynamic>());
          _set(job, DlState.failed, "This one can't be downloaded. Found another version:");
          await PhoneEngine.instance.note('save "${song.title}" failed ($why), offered ${job.other!.url}');
          onOtherVersion?.call(job);
          return;
        }
        throw PcException(phone ? phoneError(why) : 'The PC could not download this song.');
      }

      Track? saved;
      if (phone) {
        saved = await _addPhoneSong(j, playlist);
      } else {
        _set(job, DlState.copying, 'Copying to your phone…');
        await _syncOnce();
        if (sync.state == SyncState.error) throw PcException(sync.message);
        final path = (j['path'] as String?) ?? '';
        final arrived = path.isEmpty || store.tracks.values.any((t) => t.path == path);
        if (!arrived) throw PcException('Downloaded on the PC, but copying failed. Sync again from the Sync tab.');
        saved = store.tracks.values.where((t) => t.path == path).firstOrNull;
      }
      // The other playlists list the same song (no second copy on the phone).
      if (saved != null) {
        for (final o in also) {
          if (o.folder != playlist.folder) store.addPhoneTrack(saved, folder: o.folder, title: o.name);
        }
      }
      final where = also.isEmpty ? playlist.name : '${also.length + 1} playlists';
      _set(job, DlState.saved, j['already'] == true ? 'Already in ${playlist.name}' : 'Saved to $where');
      if (job.playWhenReady && saved != null) {
        await onReady?.call(saved);
        _set(job, DlState.saved, 'Saved to ${playlist.name} · playing next');
      }
    } on PcException catch (e) {
      _set(job, DlState.failed, e.message);
    } on TimeoutException {
      _set(job, DlState.failed, phone ? 'The downloader stopped responding. Try again.' : 'Your PC stopped responding.');
    } catch (e) {
      _set(job, DlState.failed, phone ? 'Lost contact with the downloader. Try again.' : 'Download failed: $e');
    }
    if (phone && job.state == DlState.failed) {
      await PhoneEngine.instance.note('save "${song.title}" failed: ${job.message}');
    }
  }

  /// Saves the other version of a song that couldn't be downloaded, under the
  /// name and cover the user picked.
  Future<void> saveOther(DlJob job) async {
    final o = job.other;
    if (o == null || !jobs.remove(job)) return;
    final song = OnlineSong(title: job.song.title, artist: job.song.artist, duration: o.duration, url: o.url, thumb: job.song.thumb);
    await download(song, job.playlists.first, also: job.playlists.skip(1).toList(), playWhenReady: job.playWhenReady);
  }

  /// "3:45" (or "1:02:03") in seconds; 0 when unknown.
  static double _secs(String d) {
    final parts = d.trim().split(':').map(int.tryParse).toList();
    if (parts.isEmpty || parts.any((x) => x == null)) return 0;
    return parts.fold<int>(0, (s, x) => s * 60 + x!).toDouble();
  }

  /// Registers a song the phone's downloader saved in the music folder.
  Future<Track> _addPhoneSong(Map<String, dynamic> j, PlaylistInfo playlist) async {
    final path = j['path'] as String;
    final id = 'ph_${base64Url.encode(utf8.encode(path)).replaceAll('=', '')}';
    final t = Track(
      id: id,
      path: path,
      title: (j['title'] as String?) ?? '',
      artist: (j['artist'] as String?) ?? '',
      album: (j['album'] as String?) ?? '',
      size: ((j['size'] as num?) ?? 0).toInt(),
      mtime: ((j['mtime'] as num?) ?? 0).toInt(),
      duration: ((j['duration'] as num?) ?? 0).toDouble(),
      addedAt: store.tracks[id]?.addedAt,
      phoneOnly: true,
    );
    final art = (j['art'] as String?) ?? '';
    if (art.isNotEmpty) {
      try {
        final src = File(art);
        if (await src.exists()) {
          await src.copy(store.artFile(t).path);
          await src.delete();
          t.hasArt = true;
        }
      } catch (_) {}
    } else if (store.tracks[id]?.hasArt == true) {
      t.hasArt = true;
    }
    final saved = store.addPhoneTrack(t, folder: playlist.folder, title: playlist.name);
    lyricsService.prefetch(saved); // so lyrics work offline later
    return saved;
  }

  /// Plain-language reason for a failed on-phone download.
  static String phoneError(String why) {
    final w = why.toLowerCase();
    if (w.contains('sign in') || w.contains('bot')) {
      return "YouTube is blocking this song right now, and there's no other version of it. Try again later.";
    }
    if (w.contains('403') || w.contains('forbidden')) {
      return "YouTube refused this download, and there's no other version of it. Try again in a minute.";
    }
    if (w.contains('unavailable') || w.contains('private') || w.contains('removed')) {
      return 'This song is not available. Try another version.';
    }
    if (w.contains('format') || w.contains('no playable')) {
      return 'No phone-friendly audio for this one. Try another version.';
    }
    if (w.contains('network') || w.contains('timed out') || w.contains('connection') || w.contains('resolve')) {
      return 'No internet connection. Check your connection and try again.';
    }
    return why.isEmpty ? 'Download failed. Try again.' : 'Download failed: $why';
  }

  /// Runs one library sync at a time; downloads finishing together share it.
  Future<void> _syncOnce() {
    final next = _syncChain.then((_) async {
      while (sync.busy) {
        await Future.delayed(const Duration(milliseconds: 500));
      }
      await sync.sync(_hostText, store.pin);
      await afterSync?.call();
    });
    _syncChain = next.catchError((_) {});
    return next;
  }

  void _set(DlJob job, DlState state, String message) {
    job.state = state;
    job.message = message;
    notifyListeners();
  }

  void clearFinished() {
    jobs.removeWhere((j) => j.finished);
    notifyListeners();
  }
}
