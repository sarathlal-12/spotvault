import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:test/test.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/sync_service.dart';

/// Two-way sync against the real PC sync server (src/phone_sync.py, started by
/// test/two_way_pc_server.py on a temporary music folder): a song saved on the
/// phone goes to the PC, into the same playlists, and isn't copied back.
/// Needs Python with mutagen. (No Flutter test binding: it would block real HTTP.)
String? _python() {
  for (final exe in ['python', 'python3']) {
    try {
      if (Process.runSync(exe, ['-c', 'import mutagen']).exitCode == 0) return exe;
    } catch (_) {}
  }
  return null;
}

void main() {
  final python = _python();
  test('phone songs go to the PC and stay single', () async {
    final pcDir = await Directory.systemTemp.createTemp('sv_pc');
    Directory('${pcDir.path}/Hindi').createSync();
    final pcSong = List<int>.generate(40000, (i) => i % 241);
    File('${pcDir.path}/Hindi/Tum Hi Ho.mp3').writeAsBytesSync(pcSong);

    final server = await Process.start(python!, ['test/two_way_pc_server.py', pcDir.path]);
    addTearDown(server.kill);
    final port = await server.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .firstWhere((l) => l.startsWith('PORT '))
        .then((l) => l.substring(5).trim())
        .timeout(const Duration(seconds: 20));
    final host = '127.0.0.1:$port';

    final base = await Directory.systemTemp.createTemp('sv_phone2');
    final store = LibraryStore()
      ..baseDir = base
      ..musicDir = Directory('${base.path}/Music')
      ..artDir = Directory('${base.path}/art')
      ..coverDir = Directory('${base.path}/covers');
    store.musicDir.createSync();
    store.artDir.createSync();
    store.coverDir.createSync();
    final sync = SyncService(store);

    await sync.sync(host, '123456');
    expect(sync.state, SyncState.done, reason: sync.message);
    expect(store.tracks.length, 1);

    // A song saved on the phone, in a phone playlist "Gym" and in "Hindi".
    final mine = List<int>.generate(30000, (i) => (i * 7) % 251);
    final t = Track(
        id: 'ph_x', path: 'Gym/Kesariya.m4a', title: 'Kesariya', artist: 'Arijit Singh', album: '',
        size: mine.length, mtime: 0, duration: 268, phoneOnly: true);
    store.localFile(t)
      ..createSync(recursive: true)
      ..writeAsBytesSync(mine);
    store.addPhoneTrack(t, folder: 'Gym', title: 'Gym');
    store.playlistByFolder('Hindi')!.trackIds.add(t.id);

    await sync.sync(host, '123456');
    expect(sync.state, SyncState.done, reason: sync.message);
    expect(sync.sent, 1, reason: sync.message);
    expect(sync.filesTotal, 0, reason: 'the phone must not copy its own song back');
    expect(File('${pcDir.path}/Gym/Kesariya.m4a').readAsBytesSync(), mine);
    expect(File('${pcDir.path}/Hindi/Kesariya.m4a').existsSync(), isTrue, reason: 'shown in Hindi on the PC too');
    expect(store.tracks.keys.toSet(), {...store.tracks.keys.where((k) => k != 'ph_x'), 'ph_x'});
    expect(store.tracks.values.where((x) => x.title == 'Kesariya').length, 1, reason: 'one copy on the phone');
    expect(store.playlistByFolder('Gym')!.trackIds, ['ph_x']);
    expect(store.playlistByFolder('Hindi')!.trackIds, contains('ph_x'));

    // Next sync: nothing sent, nothing copied.
    await sync.sync(host, '123456');
    expect(sync.sent, 0);
    expect(sync.filesTotal, 0);
    expect(store.tracks.length, 2);
  }, skip: python == null ? 'needs Python with mutagen' : false);
}
