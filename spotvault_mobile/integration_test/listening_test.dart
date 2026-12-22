// Windows: the Glass look and "Your listening" with the real mpv player.
//
//   flutter test integration_test/listening_test.dart -d windows
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/desktop/desktop_shell.dart';
import 'package:spotvault_mobile/desktop/eq.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/listening.dart';
import 'package:spotvault_mobile/main.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('20 seconds count as a play, a skipped song does not', (tester) async {
    JustAudioMediaKit.ensureInitialized(windows: true);
    Eq.instance.attach();
    final tmp = Directory.systemTemp.createTempSync('sv_listening');
    store.baseDir = tmp;
    store.musicDir = Directory('${tmp.path}/Music')..createSync();
    store.artDir = Directory('${tmp.path}/art')..createSync();
    store.coverDir = Directory('${tmp.path}/covers')..createSync();
    store.themeStyle = themeStyle.value = 'glass';
    final tracks = [
      for (var i = 0; i < 2; i++)
        Track(id: 'li$i', path: 'Mix/$i.m4a', title: 'Tone $i', artist: 'Test', album: '', size: 1, mtime: 0, duration: 45, hasArt: true),
    ];
    for (final (i, t) in tracks.indexed) {
      store.tracks[t.id] = t;
      File('test_shots/promo_art/c${i + 1}.png').copySync(store.artFile(t).path);
      playerService.extraFiles[t.id] = File('integration_test/assets/tone${i + 1}.m4a').absolute.path;
    }
    final ps = playerService;
    await ps.init();
    await ps.player.setVolume(0.02);
    dPage.value = DPage.listening;
    await tester.pumpWidget(MaterialApp(theme: buildTheme(pal), navigatorKey: navKey, home: const DesktopShell()));

    Future<void> play(int seconds) async {
      for (var i = 0; i < seconds * 2; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 500)));
        await tester.pump();
      }
    }

    await ps.playTracks(tracks);
    await play(8);
    expect(ps.player.playing, isTrue);
    expect(store.playCounts, isEmpty, reason: 'counted too early');
    await ps.next(); // skipped after 8 s
    await play(24);
    final s = listenHistory.summary(ListenRange.today);
    // ignore: avoid_print
    print('COUNTS ${store.playCounts} total=${s.totalMs} songs=${[for (final r in s.songs) r.song.title]}');
    expect(store.playCounts, {'li1': 1});
    expect(s.songs.single.song.title, 'Tone 1');
    expect(s.totalMs, inInclusiveRange(24000, 36000));
    expect(tester.takeException(), isNull);
    await ps.player.pause();
    await play(1);
    expect(File('${tmp.path}/listening.json').existsSync(), isTrue, reason: 'saved on pause');
    await tester.pumpWidget(const SizedBox());
  });
}
