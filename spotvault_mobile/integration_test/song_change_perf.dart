// How long the interface is stuck when the song changes, with a big library
// (732 songs, a queue of 473, like a real one). Run in profile mode:
//
//   flutter drive --profile -d windows --driver=test_driver/integration_test.dart --target=integration_test/song_change_perf.dart
import 'dart:async';
import 'dart:io';

import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/audio_handler.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/main.dart';
import 'package:spotvault_mobile/ui/common.dart';

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.framePolicy = LiveTestWidgetsFlutterBindingFramePolicy.fullyLive;

  testWidgets('song change', (tester) async {
    JustAudioMediaKit.ensureInitialized(windows: true);
    final root = Directory.current.path;
    final tmp = Directory.systemTemp.createTempSync('sv_perf');
    store.baseDir = tmp;
    store.musicDir = Directory('${tmp.path}/Music/Mix')..createSync(recursive: true);
    store.musicDir = store.musicDir.parent;
    store.artDir = Directory('${tmp.path}/art')..createSync();
    store.coverDir = Directory('${tmp.path}/covers')..createSync();
    store.useBridge = true;
    final tones = [for (var i = 1; i <= 3; i++) File('$root/integration_test/assets/tone$i.m4a').readAsBytesSync()];
    final arts = [for (var i = 0; i < 8; i++) File('$root/test_shots/promo_art/c$i.png').readAsBytesSync()];
    for (var i = 0; i < 732; i++) {
      final t = Track(id: 'id${i}abcdef0123', path: 'Mix/Some Artist - Song number $i.m4a', title: 'Song number $i (From "Some Film")', artist: 'Some Artist $i, Another Singer', album: 'Album $i', size: 4000000, mtime: 1700000000, duration: 45, hasArt: true);
      store.tracks[t.id] = t;
      store.localFile(t).writeAsBytesSync(tones[i % 3]);
      store.artFile(t).writeAsBytesSync(arts[i % 8]);
    }
    final all = store.tracks.values.toList();
    store.playlists = [PlaylistInfo(folder: 'Mix', title: 'Mix', trackIds: [for (final t in all.take(473)) t.id])];
    final list = all.take(473).toList();
    final other = all.skip(732 - 473).toList();
    await playerService.init();
    await playerService.player.setVolume(0.01);

    // The media controls, encoded the way the plugin sends them to the phone.
    final handler = SpotVaultAudioHandler(playerService, store);
    var queues = 0, items = 0, sentUs = 0;
    const codec = StandardMethodCodec();
    Map<String, dynamic> map(MediaItem m) => {'id': m.id, 'title': m.title, 'album': m.album, 'artist': m.artist, 'genre': null, 'duration': m.duration?.inMilliseconds, 'artUri': m.artUri?.toString(), 'playable': true, 'displayTitle': null, 'displaySubtitle': null, 'displayDescription': null, 'rating': null, 'extras': null};
    handler.queue.listen((q) {
      final w = Stopwatch()..start();
      final bytes = codec.encodeMethodCall(MethodCall('setQueue', {'queue': [for (final m in q) map(m)]}));
      codec.decodeMethodCall(bytes); // the phone reads it on the same thread
      sentUs += w.elapsedMicroseconds;
      queues++;
    });
    handler.mediaItem.listen((_) => items++);
    // The Home Screen widgets, with a phone that only counts.
    var widgets = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(homeWidgets.channel, (call) async {
      if (call.method == 'update') widgets++;
      return null;
    });
    await homeWidgets.start();

    final timings = <FrameTiming>[];
    SchedulerBinding.instance.addTimingsCallback(timings.addAll);
    for (final look in ['glass']) {
      themeStyle.value = look;
      await tester.pumpWidget(MaterialApp(key: ValueKey(look), navigatorKey: navKey, theme: buildTheme(pal), home: const Center(child: SizedBox(width: 390, height: 844, child: HomeShell()))));
      await tester.pump(const Duration(seconds: 1));
      for (final screen in ['home', 'player']) {
        await playerService.playTracks(list, start: 3);
        await tester.pump(const Duration(seconds: 1));
        if (screen == 'player') {
          openNowPlaying(navKey.currentContext!);
          await tester.pump(const Duration(seconds: 2));
        }
        for (final how in ['next', 'tap', 'other list']) {
          timings.clear();
          queues = items = sentUs = widgets = 0;
          var worst = 0, stuck = 0, last = DateTime.now().microsecondsSinceEpoch;
          final beat = Timer.periodic(const Duration(milliseconds: 1), (_) {
            final now = DateTime.now().microsecondsSinceEpoch, gap = now - last;
            last = now;
            if (gap > worst) worst = gap;
            if (gap > 16000) stuck += gap;
          });
          const n = 5;
          for (var i = 0; i < n; i++) {
            if (how == 'next') {
              await playerService.next();
            } else if (how == 'other list') {
              // Has to load the whole other list.
              await playerService.playTracks(i.isEven ? other : list, start: 20 + i * 31);
            } else {
              await playerService.playTracks(list, start: 20 + i * 31);
            }
            await Future.delayed(const Duration(milliseconds: 1500));
          }
          beat.cancel();
          await Future.delayed(const Duration(milliseconds: 300));
          double ms(Duration d) => d.inMicroseconds / 1000;
          final b = timings.map((t) => ms(t.buildDuration)).toList()..sort(), r = timings.map((t) => ms(t.rasterDuration)).toList()..sort();
          // ignore: avoid_print
          print('PERF $look/$screen/$how worst=${(worst / 1000).toStringAsFixed(0)}ms stuck/change=${(stuck / 1000 / n).toStringAsFixed(0)}ms '
              'queueSends=${queues / n} queueMs=${(sentUs / 1000 / n).toStringAsFixed(1)} items=${items / n} widgets=${widgets / n} '
              'frames=${b.length} buildMax=${b.isEmpty ? 0 : b.last.toStringAsFixed(1)} rasterMax=${r.isEmpty ? 0 : r.last.toStringAsFixed(1)} rasterP50=${r.isEmpty ? 0 : r[r.length ~/ 2].toStringAsFixed(1)}');
        }
        if (screen == 'player') navKey.currentState!.pop();
        await tester.pump(const Duration(seconds: 1));
      }
      // One library save, on its own.
      final w = Stopwatch()..start();
      final f = store.save();
      // ignore: avoid_print
      print('PERF save blocks ${w.elapsedMicroseconds / 1000}ms');
      await f;
    }
    homeWidgets.stop();
    await playerService.player.stop();
  }, timeout: const Timeout(Duration(minutes: 5)));
}
