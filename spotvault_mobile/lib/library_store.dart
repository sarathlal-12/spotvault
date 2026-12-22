import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart' show imageCache;
import 'package:path_provider/path_provider.dart';

/// One song that lives on the phone.
class Track {
  final String id;
  final String path; // "<Playlist folder>/<file name>", same as on the PC
  final String title;
  final String artist;
  final String album;
  final int size;
  final int mtime;
  final double duration;
  bool hasArt;
  final int addedAt;

  /// Downloaded on the phone itself (not on the PC), so PC syncs keep it.
  final bool phoneOnly;

  /// Even volume: dB to turn this song down by (measured on the PC), or null.
  final double? gain;

  Track({
    required this.id,
    required this.path,
    required this.title,
    required this.artist,
    required this.album,
    required this.size,
    required this.mtime,
    required this.duration,
    this.hasArt = false,
    int? addedAt,
    this.phoneOnly = false,
    this.gain,
  }) : addedAt = addedAt ?? DateTime.now().millisecondsSinceEpoch;

  String get folder => path.split('/').first;
  String get subtitle => artist.isEmpty ? (album.isEmpty ? 'Unknown artist' : album) : artist;
  Duration get length => Duration(milliseconds: (duration * 1000).round());

  factory Track.fromServer(Map<String, dynamic> j, {Track? previous}) => Track(
        id: j['id'] as String,
        path: j['path'] as String,
        title: (j['title'] as String?)?.trim().isNotEmpty == true ? j['title'] : j['file'],
        artist: (j['artist'] as String?) ?? '',
        album: (j['album'] as String?) ?? '',
        size: (j['size'] as num).toInt(),
        mtime: (j['mtime'] as num).toInt(),
        duration: ((j['duration'] as num?) ?? 0).toDouble(),
        hasArt: previous?.hasArt ?? false,
        addedAt: previous?.addedAt,
        gain: (j['gain'] as num?)?.toDouble(),
      );

  factory Track.fromJson(Map<String, dynamic> j) => Track(
        id: j['id'],
        path: j['path'],
        title: j['title'] ?? '',
        artist: j['artist'] ?? '',
        album: j['album'] ?? '',
        size: j['size'] ?? 0,
        mtime: j['mtime'] ?? 0,
        duration: (j['duration'] ?? 0).toDouble(),
        hasArt: j['hasArt'] ?? false,
        addedAt: j['addedAt'],
        phoneOnly: j['phone'] ?? false,
        gain: (j['gain'] as num?)?.toDouble(),
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'path': path,
        'title': title,
        'artist': artist,
        'album': album,
        'size': size,
        'mtime': mtime,
        'duration': duration,
        'hasArt': hasArt,
        'addedAt': addedAt,
        if (phoneOnly) 'phone': true,
        if (gain != null) 'gain': gain,
      };
}

/// A playlist: mirrored from the PC (one folder on the PC = one playlist) or
/// made on the phone. Phone-side edits (name, cover, order, pin) survive syncs.
class PlaylistInfo {
  final String folder;
  final String title; // the PC's name
  final List<String> trackIds;
  bool hasCover;
  bool pinned;
  String? customTitle; // renamed on the phone
  bool customCover; // cover picked on the phone
  bool customOrder; // songs reordered on the phone
  bool phoneOnly; // made on the phone
  /// PC songs taken out of this playlist on the phone (kept out on syncs).
  final Set<String> removed;

  PlaylistInfo({
    required this.folder,
    required this.title,
    required this.trackIds,
    this.hasCover = false,
    this.pinned = false,
    this.customTitle,
    this.customCover = false,
    this.customOrder = false,
    this.phoneOnly = false,
    Set<String>? removed,
  }) : removed = removed ?? {};

  /// The name shown in the app.
  String get name => (customTitle ?? '').trim().isNotEmpty ? customTitle!.trim() : title;

  factory PlaylistInfo.fromJson(Map<String, dynamic> j) => PlaylistInfo(
        folder: j['folder'],
        title: j['title'] ?? j['folder'],
        trackIds: List<String>.from(j['trackIds'] ?? const []),
        hasCover: j['hasCover'] ?? false,
        pinned: j['pinned'] ?? false,
        customTitle: j['customTitle'],
        customCover: j['customCover'] ?? false,
        customOrder: j['customOrder'] ?? false,
        phoneOnly: j['phoneOnly'] ?? false,
        removed: Set<String>.from(j['removed'] ?? const []),
      );

  Map<String, dynamic> toJson() => {
        'folder': folder,
        'title': title,
        'trackIds': trackIds,
        'hasCover': hasCover,
        if (pinned) 'pinned': true,
        if (customTitle != null) 'customTitle': customTitle,
        if (customCover) 'customCover': true,
        if (customOrder) 'customOrder': true,
        if (phoneOnly) 'phoneOnly': true,
        if (removed.isNotEmpty) 'removed': removed.toList(),
      };

  /// Keeps the phone's edits when the PC sends a fresh copy of this playlist.
  void takeEditsFrom(PlaylistInfo old) {
    pinned = old.pinned;
    customTitle = old.customTitle;
    customCover = old.customCover;
    customOrder = old.customOrder;
    removed
      ..clear()
      ..addAll(old.removed);
    final fresh = trackIds.where((id) => !removed.contains(id)).toList();
    trackIds.clear();
    if (old.customOrder) {
      // The phone's order and added songs, then anything new from the PC.
      trackIds
        ..addAll(old.trackIds)
        ..addAll(fresh.where((id) => !old.trackIds.contains(id)));
    } else {
      trackIds.addAll(fresh);
    }
  }
}

enum TrackSort { pcOrder, title, artist, recentlyAdded }

/// Everything the phone remembers: songs, playlists, likes, history, settings.
/// Saved as one JSON file next to the music.
class LibraryStore extends ChangeNotifier {
  late Directory baseDir;
  late Directory musicDir;
  late Directory artDir;
  late Directory coverDir;

  final Map<String, Track> tracks = {};
  List<PlaylistInfo> playlists = [];
  final Set<String> favorites = {};
  final Map<String, int> playCounts = {};
  List<String> recent = [];

  // Connection memory
  String lastHost = '';
  String pcName = '';
  String pin = '';
  int lastSync = 0;

  // Settings
  bool mirrorDeletes = true;
  String skipUpdate = ''; // version the user chose to skip
  bool darkTheme = true;
  /// 'crimson' (the 1.x look) or 'minimal' (2.0). Empty until the welcome screen.
  String themeStyle = '';

  /// Windows: how solid the glass panels are, 0 (see-through) to 1 (solid).
  double glassSolid = 0.35;

  /// Player style: 'classic' or 'focus' (wavy cover, the ring as the timeline, lyrics card).
  String playerLook = 'classic';

  /// Phone player timeline: 'wavy' (thin line with the moving wave) or 'classic'
  /// (the wave slider). Empty: each look's own (Minimal/Cloud wavy, Crimson classic).
  String seekStyle = '';

  /// Trending tab: which country's charts (ISO code).
  String trendCountry = 'IN';

  /// Windows EQ: on/off, 5 band gains in dB, and the user's own presets.
  bool eqOn = false;
  List<double> eqGains = [0, 0, 0, 0, 0];
  Map<String, List<double>> eqPresets = {};
  /// Shown as "Good evening, <name>".
  String userName = '';
  /// Sort order chosen per playlist (folder -> 'pc' | 'recent' | 'title' | 'artist').
  final Map<String, String> playlistSort = {};
  /// Jam: phones you joined before ({name, id, host, port}), newest first.
  List<Map<String, dynamic>> savedPhones = [];
  /// Jam "Everyone in sync": play this many ms early to make up for a Bluetooth speaker's delay.
  int jamDelayMs = 0;
  bool smartSleep = true; // fade out slowly before the sleep timer stops
  bool autoplay = true; // when what you played ends, similar songs keep playing (2.5.0)
  bool ghostQueue = true; // songs saved from search play next once they arrive
  bool useBridge = false; // download through the PC instead of on the phone
  // Nearby phones (share and Jam)
  String deviceName = '';
  String deviceId = '';
  // Sound
  int crossfadeSec = 0; // 0 = off; fade between songs
  bool evenVolume = true; // turn loud songs down to a common level
  String eqPreset = 'off'; // Android equalizer
  List<double> eqCustom = []; // dB per band for the "custom" preset
  /// PC songs and playlists removed on the phone: syncs skip them.
  final Set<String> excludedTracks = {};

  /// Copies merged by "Clean up duplicates": removed song id -> the id kept.
  /// A PC sync follows this, so a merged copy never comes back (2.4.4).
  final Map<String, String> mergedInto = {};

  /// Two-way sync (2.5.0): send songs saved on the phone to the PC.
  bool sendToPc = true;

  /// Phone songs already sent to the PC: phone id -> "PC id\nPC path".
  final Map<String, String> sentToPc = {};

  /// The song [id] was merged into, if that song is still on the phone.
  String? keptFor(String id) {
    var cur = id;
    for (var i = 0; i < 10; i++) {
      final next = mergedInto[cur];
      if (next == null) break;
      cur = next;
    }
    if (cur == id) return null;
    final t = tracks[cur];
    return t != null && localFile(t).existsSync() ? cur : null;
  }
  final Set<String> excludedFolders = {};

  /// Deletions to send to the PC at the next sync (song paths, playlist folders).
  final Set<String> pcDeletePaths = {};
  final Set<String> pcDeleteFolders = {};

  /// Songs recently opened from online search (newest first), as OnlineSong JSON.
  List<Map<String, dynamic>> recentSearches = [];

  // Vault Lab
  /// Moments: favourite spots in a song, in milliseconds, per track id.
  final Map<String, List<int>> moments = {};

  /// Rewind: listening time per day ("2026-11-13" -> ms) and per artist.
  final Map<String, int> listenDays = {};
  final Map<String, int> listenArtists = {};

  // Playback resume
  List<String> resumeQueue = [];
  int resumeIndex = 0;
  int resumePositionMs = 0;
  bool resumeShuffle = false;
  int resumeLoop = 0;

  File get _file => File('${baseDir.path}/library.json');

  Future<void> load() async {
    Directory? ext;
    if (Platform.isAndroid) {
      ext = await getExternalStorageDirectory();
    }
    baseDir = ext ?? (Platform.isWindows ? await getApplicationSupportDirectory() : await getApplicationDocumentsDirectory());
    musicDir = Directory('${baseDir.path}/Music');
    artDir = Directory('${baseDir.path}/art');
    coverDir = Directory('${baseDir.path}/covers');
    for (final d in [musicDir, artDir, coverDir]) {
      await d.create(recursive: true);
    }

    try {
      await _loadFile();
    } finally {
      // A stable id and a friendly default name for nearby sharing.
      if (deviceId.isEmpty) {
        deviceId = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
      }
      if (deviceName.isEmpty) {
        deviceName = '${Platform.isIOS ? 'iPhone' : 'Phone'} ${deviceId.substring(deviceId.length - 3).toUpperCase()}';
      }
    }
  }

  Future<void> _loadFile() async {
    if (!await _file.exists()) return;
    try {
      final j = jsonDecode(await _file.readAsString()) as Map<String, dynamic>;
      for (final t in (j['tracks'] as List? ?? const [])) {
        final track = Track.fromJson(Map<String, dynamic>.from(t));
        tracks[track.id] = track;
      }
      playlists = [for (final p in (j['playlists'] as List? ?? const [])) PlaylistInfo.fromJson(Map<String, dynamic>.from(p))];
      favorites.addAll(List<String>.from(j['favorites'] ?? const []));
      playCounts.addAll(Map<String, int>.from(j['playCounts'] ?? const {}));
      recent = List<String>.from(j['recent'] ?? const []);
      lastHost = j['lastHost'] ?? '';
      pcName = j['pcName'] ?? '';
      pin = j['pin'] ?? '';
      lastSync = j['lastSync'] ?? 0;
      mirrorDeletes = j['mirrorDeletes'] ?? true;
      skipUpdate = j['skipUpdate'] ?? '';
      darkTheme = j['darkTheme'] ?? true;
      themeStyle = j['themeStyle'] ?? '';
      glassSolid = ((j['glassSolid'] ?? 0.35) as num).toDouble().clamp(0.0, 1.0);
      playerLook = j['playerLook'] == 'focus' ? 'focus' : 'classic';
      seekStyle = const {'wavy', 'classic'}.contains(j['seekStyle']) ? j['seekStyle'] as String : '';
      trendCountry = (j['trendCountry'] as String?) ?? 'IN';
      eqOn = j['eqOn'] == true;
      final g = (j['eqGains'] as List?)?.map((x) => (x as num).toDouble()).toList();
      if (g != null && g.length == 5) eqGains = g;
      eqPresets = {
        for (final e in ((j['eqPresets'] as Map?) ?? const {}).entries)
          if (e.value is List && (e.value as List).length == 5) '${e.key}': [for (final x in e.value as List) (x as num).toDouble()],
      };
      userName = j['userName'] ?? '';
      playlistSort.addAll(Map<String, String>.from(j['playlistSort'] ?? const {}));
      savedPhones = [for (final p in (j['savedPhones'] as List? ?? const [])) Map<String, dynamic>.from(p as Map)];
      jamDelayMs = (j['jamDelayMs'] as num?)?.toInt() ?? 0;
      smartSleep = j['smartSleep'] ?? true;
      autoplay = j['autoplay'] ?? true;
      ghostQueue = j['ghostQueue'] ?? true;
      useBridge = j['useBridge'] ?? false;
      deviceName = j['deviceName'] ?? '';
      deviceId = j['deviceId'] ?? '';
      crossfadeSec = j['crossfadeSec'] ?? 0;
      evenVolume = j['evenVolume'] ?? true;
      eqPreset = j['eqPreset'] ?? 'off';
      eqCustom = [for (final v in (j['eqCustom'] as List? ?? const [])) (v as num).toDouble()];
      excludedTracks.addAll(List<String>.from(j['excludedTracks'] ?? const []));
      mergedInto.addAll(Map<String, String>.from(j['mergedInto'] ?? const {}));
      sentToPc.addAll(Map<String, String>.from(j['sentToPc'] ?? const {}));
      sendToPc = j['sendToPc'] ?? true;
      excludedFolders.addAll(List<String>.from(j['excludedFolders'] ?? const []));
      pcDeletePaths.addAll(List<String>.from(j['pcDeletePaths'] ?? const []));
      pcDeleteFolders.addAll(List<String>.from(j['pcDeleteFolders'] ?? const []));
      recentSearches = [for (final r in (j['recentSearches'] as List? ?? const [])) Map<String, dynamic>.from(r as Map)];
      final m = Map<String, dynamic>.from(j['moments'] ?? const {});
      m.forEach((k, v) => moments[k] = List<int>.from(v as List));
      listenDays.addAll(Map<String, int>.from(j['listenDays'] ?? const {}));
      listenArtists.addAll(Map<String, int>.from(j['listenArtists'] ?? const {}));
      final r = Map<String, dynamic>.from(j['resume'] ?? const {});
      resumeQueue = List<String>.from(r['queue'] ?? const []);
      resumeIndex = r['index'] ?? 0;
      resumePositionMs = r['position'] ?? 0;
      resumeShuffle = r['shuffle'] ?? false;
      resumeLoop = r['loop'] ?? 0;
    } catch (e) {
      debugPrint('library.json unreadable: $e');
    }
  }

  bool _saving = false;
  bool _saveAgain = false;

  Timer? _soon;

  /// Saves in a moment. A song change asks for several saves at once; one is enough.
  void saveSoon() => _soon ??= Timer(const Duration(milliseconds: 1500), save);

  /// Writes atomically (temp file + rename) so a crash never corrupts it.
  Future<void> save() async {
    _soon?.cancel();
    _soon = null;
    if (_saving) {
      _saveAgain = true;
      return;
    }
    _saving = true;
    try {
      do {
        _saveAgain = false;
        final data = jsonEncode({
          'tracks': tracks.values.map((t) => t.toJson()).toList(),
          'playlists': playlists.map((p) => p.toJson()).toList(),
          'favorites': favorites.toList(),
          'playCounts': playCounts,
          'recent': recent,
          'lastHost': lastHost,
          'pcName': pcName,
          'pin': pin,
          'lastSync': lastSync,
          'mirrorDeletes': mirrorDeletes,
          'skipUpdate': skipUpdate,
          'darkTheme': darkTheme,
          'themeStyle': themeStyle,
          'glassSolid': glassSolid,
          'playerLook': playerLook,
          'seekStyle': seekStyle,
          'trendCountry': trendCountry,
          'eqOn': eqOn,
          'eqGains': eqGains,
          'eqPresets': eqPresets,
          'userName': userName,
          'playlistSort': playlistSort,
          'savedPhones': savedPhones,
          'jamDelayMs': jamDelayMs,
          'smartSleep': smartSleep,
          'autoplay': autoplay,
          'ghostQueue': ghostQueue,
          'useBridge': useBridge,
          'deviceName': deviceName,
          'deviceId': deviceId,
          'crossfadeSec': crossfadeSec,
          'evenVolume': evenVolume,
          'eqPreset': eqPreset,
          'eqCustom': eqCustom,
          'recentSearches': recentSearches,
          'excludedTracks': excludedTracks.toList(),
          'mergedInto': mergedInto,
          'sentToPc': sentToPc,
          'sendToPc': sendToPc,
          'excludedFolders': excludedFolders.toList(),
          'pcDeletePaths': pcDeletePaths.toList(),
          'pcDeleteFolders': pcDeleteFolders.toList(),
          'moments': moments,
          'listenDays': listenDays,
          'listenArtists': listenArtists,
          'resume': {
            'queue': resumeQueue,
            'index': resumeIndex,
            'position': resumePositionMs,
            'shuffle': resumeShuffle,
            'loop': resumeLoop,
          },
        });
        final tmp = File('${_file.path}.tmp');
        await tmp.writeAsString(data, flush: true);
        await tmp.rename(_file.path);
      } while (_saveAgain);
    } finally {
      _saving = false;
    }
  }

  void changed({bool persist = true}) {
    notifyListeners();
    if (persist) save();
  }

  // ---------------------------------------------------------- playlists
  /// Pinned playlists first, then the rest in their usual order.
  List<PlaylistInfo> get sortedPlaylists => [
        ...playlists.where((p) => p.pinned),
        ...playlists.where((p) => !p.pinned),
      ];

  PlaylistInfo? playlistByFolder(String folder) => playlists.where((p) => p.folder == folder).firstOrNull;

  /// A new, empty playlist that lives only on the phone.
  PlaylistInfo createPlaylist(String name) {
    final clean = name.replaceAll(RegExp(r'[\\/:*?"<>|]'), ' ').trim();
    var folder = clean.isEmpty ? 'New playlist' : clean;
    var n = 2;
    final base = folder;
    while (playlists.any((p) => p.folder.toLowerCase() == folder.toLowerCase())) {
      folder = '$base ${n++}';
    }
    final p = PlaylistInfo(folder: folder, title: folder, trackIds: [], phoneOnly: true);
    playlists = [...playlists, p];
    excludedFolders.remove(folder);
    changed();
    return p;
  }

  void renamePlaylist(PlaylistInfo p, String name) {
    p.customTitle = name.trim().isEmpty || name.trim() == p.title ? null : name.trim();
    changed();
  }

  void setPinned(PlaylistInfo p, bool pinned) {
    p.pinned = pinned;
    changed();
  }

  /// Returns false if the song was already in the playlist.
  bool addToPlaylist(PlaylistInfo p, Track t) {
    if (p.trackIds.contains(t.id)) return false;
    p.trackIds.add(t.id);
    p.removed.remove(t.id);
    p.customOrder = true; // keep it there when the PC sends this playlist again
    changed();
    return true;
  }

  void removeFromPlaylist(PlaylistInfo p, String id) {
    p.trackIds.remove(id);
    p.removed.add(id);
    changed();
  }

  /// New order for the songs shown; songs not shown keep their place at the end.
  void setPlaylistOrder(PlaylistInfo p, List<String> ids) {
    final rest = p.trackIds.where((id) => !ids.contains(id)).toList();
    p.trackIds
      ..clear()
      ..addAll(ids)
      ..addAll(rest);
    p.customOrder = true;
    changed();
  }

  void reorderPlaylist(PlaylistInfo p, int from, int to) {
    if (to > from) to -= 1;
    final id = p.trackIds.removeAt(from);
    p.trackIds.insert(to, id);
    p.customOrder = true;
    changed();
  }

  /// A cover the user picked on the phone (kept apart from the PC's cover).
  File customCoverFile(String folder) => File('${coverDir.path}/c_${base64Url.encode(utf8.encode(folder)).replaceAll('=', '')}.img');

  Future<void> setCustomCover(PlaylistInfo p, List<int>? bytes) async {
    final f = customCoverFile(p.folder);
    if (bytes == null) {
      if (await f.exists()) await f.delete();
      p.customCover = false;
    } else {
      await f.writeAsBytes(bytes, flush: true);
      p.customCover = true;
    }
    imageCache.clear();
    changed();
  }

  /// Deletes songs from the phone. PC songs stay away on later syncs; with
  /// [alsoPc] the PC deletes its copy at the next sync too.
  Future<void> removeSongs(Iterable<String> ids, {bool alsoPc = false}) async {
    for (final id in ids.toList()) {
      final t = tracks[id];
      if (t == null) continue;
      if (!t.phoneOnly) {
        excludedTracks.add(id);
        if (alsoPc) pcDeletePaths.add(t.path);
      }
      // A phone song that was sent to the PC: keep the PC's copy away too.
      final sentTo = sentToPc.remove(id);
      if (sentTo != null) {
        final pc = sentTo.split('\n');
        excludedTracks.add(pc.first);
        if (alsoPc && pc.length > 1) pcDeletePaths.add(pc[1]);
      }
      await deleteTrack(id);
    }
    changed();
  }

  /// Deletes a playlist and the songs only it had. PC playlists stay away on
  /// later syncs; with [alsoPc] the PC removes the playlist and its folder.
  Future<void> deletePlaylist(PlaylistInfo p, {bool alsoPc = false}) async {
    final others = {
      for (final o in playlists)
        if (o.folder != p.folder) ...o.trackIds
    };
    final only = p.trackIds.where((id) => !others.contains(id)).toList();
    playlists = playlists.where((o) => o.folder != p.folder).toList();
    if (!p.phoneOnly) {
      excludedFolders.add(p.folder);
      if (alsoPc) pcDeleteFolders.add(p.folder);
    }
    for (final id in only) {
      final t = tracks[id];
      if (t != null && !t.phoneOnly) excludedTracks.add(id);
      await deleteTrack(id);
    }
    for (final f in [coverFile(p.folder), customCoverFile(p.folder)]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    changed();
  }

  /// Lets songs and playlists removed on the phone come back at the next sync.
  void restoreHidden() {
    excludedTracks.clear();
    excludedFolders.clear();
    changed();
  }

  /// Remembers a song opened from online search (most recent first, 20 max).
  void addRecentSearch(Map<String, dynamic> song) {
    recentSearches.removeWhere((r) => r['url'] == song['url']);
    recentSearches.insert(0, song);
    if (recentSearches.length > 20) recentSearches = recentSearches.sublist(0, 20);
    changed();
  }

  void clearRecentSearches() {
    recentSearches = [];
    changed();
  }

  /// Adds a song the phone downloaded itself to [folder] (creating the
  /// playlist if needed). Returns the stored track.
  Track addPhoneTrack(Track t, {required String folder, required String title}) {
    final prev = tracks[t.id];
    if (prev != null) t.hasArt = prev.hasArt || t.hasArt;
    tracks[t.id] = t;
    var p = playlists.where((p) => p.folder == folder).firstOrNull;
    if (p == null) {
      p = PlaylistInfo(folder: folder, title: title, trackIds: [], phoneOnly: true);
      playlists = [...playlists, p];
    }
    if (!p.trackIds.contains(t.id)) p.trackIds.add(t.id);
    changed();
    return t;
  }

  // ---------------------------------------------------------------- files
  File localFile(Track t) => File('${musicDir.path}/${t.path}');
  File artFile(Track t) => File('${artDir.path}/${t.id}.img');
  File coverFile(String folder) => File('${coverDir.path}/${base64Url.encode(utf8.encode(folder)).replaceAll('=', '')}.img');

  File? artFor(Track t) => t.hasArt ? artFile(t) : null;

  File? coverFor(PlaylistInfo p) {
    if (p.customCover) {
      final c = customCoverFile(p.folder);
      if (c.existsSync()) return c;
    }
    if (p.hasCover) return coverFile(p.folder);
    for (final id in p.trackIds) {
      final t = tracks[id];
      if (t != null && t.hasArt) return artFile(t);
    }
    return null;
  }

  // ---------------------------------------------------------------- views
  List<Track> tracksOf(PlaylistInfo p) => [
        for (final id in p.trackIds)
          if (tracks[id] != null) tracks[id]!
      ];

  List<Track> get allTracks => sortTracks(tracks.values.toList(), TrackSort.title);

  List<Track> get likedTracks => [
        for (final id in favorites)
          if (tracks[id] != null) tracks[id]!
      ];

  List<Track> get recentTracks => [
        for (final id in recent)
          if (tracks[id] != null) tracks[id]!
      ];

  List<Track> get mostPlayed {
    final list = [
      for (final id in playCounts.keys)
        if (tracks[id] != null) tracks[id]!
    ];
    list.sort((a, b) => (playCounts[b.id] ?? 0).compareTo(playCounts[a.id] ?? 0));
    return list.take(50).toList();
  }

  List<Track> search(String q) {
    final needle = q.trim().toLowerCase();
    if (needle.isEmpty) return const [];
    return allTracks
        .where((t) =>
            t.title.toLowerCase().contains(needle) || t.artist.toLowerCase().contains(needle) || t.album.toLowerCase().contains(needle))
        .toList();
  }

  static List<Track> sortTracks(List<Track> list, TrackSort sort) {
    final out = List<Track>.from(list);
    switch (sort) {
      case TrackSort.pcOrder:
        break;
      case TrackSort.title:
        out.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
      case TrackSort.artist:
        out.sort((a, b) {
          final c = a.artist.toLowerCase().compareTo(b.artist.toLowerCase());
          return c != 0 ? c : a.title.toLowerCase().compareTo(b.title.toLowerCase());
        });
      case TrackSort.recentlyAdded:
        out.sort((a, b) => b.addedAt.compareTo(a.addedAt));
    }
    return out;
  }

  // ---------------------------------------------------------------- user data
  bool isLiked(String id) => favorites.contains(id);

  void toggleLike(String id) {
    if (!favorites.remove(id)) favorites.add(id);
    changed();
  }

  /// A song was really listened to (see PlayCounter), not just skipped past.
  void countPlay(String id) {
    if (!tracks.containsKey(id)) return;
    playCounts[id] = (playCounts[id] ?? 0) + 1;
    changed();
  }

  /// A song started: it goes to the top of "Recently played".
  void markPlayed(String id) {
    recent.remove(id);
    recent.insert(0, id);
    if (recent.length > 50) recent = recent.sublist(0, 50);
    changed(persist: false);
    saveSoon();
  }

  // ---------------------------------------------------------------- Vault Lab
  List<int> momentsOf(String id) => moments[id] ?? const [];

  /// Saves a Moment; ignores one within 2 s of an existing Moment.
  bool addMoment(String id, int ms) {
    final list = moments.putIfAbsent(id, () => []);
    if (list.any((x) => (x - ms).abs() < 2000)) return false;
    list
      ..add(ms)
      ..sort();
    changed();
    return true;
  }

  void removeMoment(String id, int ms) {
    final list = moments[id];
    if (list == null) return;
    list.remove(ms);
    if (list.isEmpty) moments.remove(id);
    changed();
  }

  static String dayKey(DateTime d) => '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  /// Adds listening time for Rewind. Saved with the next save().
  void addListening(Track t, int ms, {DateTime? at}) {
    final day = dayKey(at ?? DateTime.now());
    listenDays[day] = (listenDays[day] ?? 0) + ms;
    final artist = t.artist.split(',').first.trim();
    if (artist.isNotEmpty) listenArtists[artist] = (listenArtists[artist] ?? 0) + ms;
    // Keep about a year of days.
    if (listenDays.length > 400) {
      final keys = listenDays.keys.toList()..sort();
      for (final k in keys.take(listenDays.length - 400)) {
        listenDays.remove(k);
      }
    }
  }

  /// Listening time in the last [days] days, oldest first.
  List<int> listeningByDay(int days) {
    final now = DateTime.now();
    return [
      for (var i = days - 1; i >= 0; i--) listenDays[dayKey(now.subtract(Duration(days: i)))] ?? 0,
    ];
  }

  int listeningSince(DateTime from) {
    final key = dayKey(from);
    var total = 0;
    listenDays.forEach((k, v) {
      if (k.compareTo(key) >= 0) total += v;
    });
    return total;
  }

  String? get topArtist {
    if (listenArtists.isEmpty) return null;
    return listenArtists.entries.reduce((a, b) => a.value >= b.value ? a : b).key;
  }

  void setMirrorDeletes(bool v) {
    mirrorDeletes = v;
    changed();
  }

  /// Removes a track from the phone (file, art, likes, history).
  Future<void> deleteTrack(String id) async {
    final t = tracks.remove(id);
    if (t == null) return;
    // On Windows the songs are the PC's own files: only the PC engine deletes them.
    for (final f in [if (!Platform.isWindows) localFile(t), artFile(t)]) {
      try {
        if (await f.exists()) await f.delete();
      } catch (_) {}
    }
    favorites.remove(id);
    moments.remove(id);
    playCounts.remove(id);
    recent.remove(id);
    for (final p in playlists) {
      p.trackIds.remove(id);
    }
  }

  Future<int> storageBytes() async {
    var total = 0;
    if (!await musicDir.exists()) return 0;
    await for (final e in musicDir.list(recursive: true, followLinks: false)) {
      if (e is File) total += await e.length();
    }
    return total;
  }
}

String formatDuration(Duration d) {
  final h = d.inHours;
  final m = d.inMinutes.remainder(60);
  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:$s' : '$m:$s';
}

String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(0)} KB';
  if (bytes < 1024 * 1024 * 1024) return '${(bytes / 1024 / 1024).toStringAsFixed(1)} MB';
  return '${(bytes / 1024 / 1024 / 1024).toStringAsFixed(2)} GB';
}
