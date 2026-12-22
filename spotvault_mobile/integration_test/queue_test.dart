// The queue with the phone's real player: a long list, songs ending on their own,
// repeat, shuffle and queue edits. Runs in device-test.yml on the iPhone simulator
// (third_party/just_audio prepares songs only when they're about to play there),
// and on Windows:
//
//   flutter test integration_test/queue_test.dart -d windows
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_media_kit/just_audio_media_kit.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/library_store.dart';

import 'tone.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('a long queue plays in the right order', (tester) async {
    if (Platform.isWindows) JustAudioMediaKit.ensureInitialized(windows: true);
    final tmp = Directory.systemTemp.createTempSync('sv_queue');
    store.baseDir = tmp;
    store.musicDir = Directory('${tmp.path}/Music')..createSync();
    store.artDir = Directory('${tmp.path}/art')..createSync();
    store.coverDir = Directory('${tmp.path}/covers')..createSync();
    store.autoplay = false;

    // Song i is 5, 6, 7 or 8 seconds long, so a wrong song also has a wrong length.
    int seconds(String id) => 5 + int.parse(id.substring(1)) % 4;
    final files = [for (var s = 5; s < 9; s++) File('${tmp.path}/$s.wav')..writeAsBytesSync(wav(s))];
    final all = <Track>[];
    for (var i = 0; i < 240; i++) {
      final t = Track(id: 'q$i', path: 'Test/q$i.wav', title: 'Song $i', artist: 'Test', album: '', size: 1, mtime: 0, duration: 5 + i % 4, addedAt: i, hasArt: false);
      store.tracks[t.id] = t;
      playerService.extraFiles[t.id] = files[i % 4].path;
      all.add(t);
    }
    final a = all.take(150).toList(), b = all.skip(150).toList();

    final ps = playerService, p = ps.player;
    await ps.init();
    await p.setVolume(0.02);

    Future<void> until(String what, bool Function() ok, {int seconds = 15}) async {
      final w = Stopwatch()..start();
      while (!ok()) {
        if (w.elapsed.inSeconds >= seconds) {
          fail('$what: song=${ps.current?.id} index=${p.currentIndex} pos=${p.position} length=${p.duration} playing=${p.playing} state=${p.processingState}');
        }
        await Future.delayed(const Duration(milliseconds: 50));
      }
    }

    /// [id] is the song, it has its own length, and it's really moving.
    Future<void> plays(String id, String what) async {
      await until(what, () => ps.current?.id == id && p.playing && p.processingState == ProcessingState.ready);
      await until('$what (length)', () => ((p.duration ?? Duration.zero).inMilliseconds - seconds(id) * 1000).abs() < 400);
      final from = p.position;
      await until('$what (moving)', () => p.position > from + const Duration(milliseconds: 300) || p.position < from);
      expect(ps.current?.id, id, reason: what);
      // ignore: avoid_print
      print('OK $what: $id');
    }

    Future<void> nearEnd() => p.seek(Duration(milliseconds: seconds(ps.current!.id) * 1000 - 1500));

    await ps.playTracks(a, start: 0, shuffle: false);
    await plays('q0', 'first song');
    await nearEnd();
    await plays('q1', 'next song by itself');
    await ps.playTracks(a, start: 120);
    await plays('q120', 'tap far down the list');
    await nearEnd();
    await plays('q121', 'next song by itself after a tap');
    await ps.next();
    await plays('q122', 'next');
    await p.seek(Duration.zero);
    await ps.previous();
    await plays('q121', 'previous');
    await ps.playTracks(a, start: 3);
    await plays('q3', 'tap back up the list');

    // ---- editing the queue, and the screens hear about it
    var heard = 0;
    void count() => heard++;
    ps.addListener(count);
    List<String> ids() => [for (final t in ps.queue) t.id];
    await ps.removeAt(4);
    await until('screens hear about a removed song', () => heard > 0);
    expect(ids()[4], 'q5');
    heard = 0;
    await ps.move(4, 6); // q5 goes after q7
    await until('screens hear about a moved song', () => heard > 0);
    expect(ids().sublist(3, 8), ['q3', 'q6', 'q7', 'q5', 'q8']);
    heard = 0;
    await ps.playNext(all[200]);
    await until('screens hear about an added song', () => heard > 0);
    ps.removeListener(count);
    await nearEnd();
    await plays('q200', 'queued song by itself');
    await ps.next();
    await plays('q6', 'after the queued song');

    // ---- repeat all: from the last song to the first, more than once
    await ps.playTracks(a, start: 149, shuffle: false);
    await plays('q149', 'last song');
    await ps.cycleLoop();
    for (var round = 1; round <= 2; round++) {
      await nearEnd();
      await plays('q0', 'repeat all, round $round');
      await nearEnd();
      await plays('q1', 'after repeat all, round $round');
      await ps.jumpTo(149);
      await plays('q149', 'last song again, round $round');
    }

    // ---- repeat one
    await ps.jumpTo(10);
    await plays('q10', 'before repeat one');
    await ps.cycleLoop();
    for (var round = 1; round <= 3; round++) {
      await nearEnd();
      await until('repeat one, near the end', () => p.position.inMilliseconds > seconds('q10') * 1000 - 2000);
      await until('repeat one, back to the start', () => p.position < const Duration(seconds: 2));
      await plays('q10', 'repeat one, round $round');
    }
    await ps.next();
    await until('next during repeat one', () => ps.current?.id != 'q10' || p.position < const Duration(seconds: 1));
    await ps.cycleLoop();
    await ps.jumpTo(20);
    await plays('q20', 'repeat off');
    await nearEnd();
    await plays('q21', 'next song by itself, repeat off');

    // ---- shuffle: the queue shown is the order played
    await ps.toggleShuffle();
    await until('shuffle on', () => ps.shuffleOn);
    await plays('q21', 'shuffle keeps the song');
    for (var i = 0; i < 3; i++) {
      final order = ps.playOrder;
      final next = ids()[order[order.indexOf(p.currentIndex!) + 1]];
      await (i.isEven ? nearEnd() : ps.next());
      await plays(next, 'shuffled song ${i + 1}');
    }

    // ---- another list while this one plays
    await ps.playTracks(b, start: 40, shuffle: false);
    await plays('q190', 'another list');
    await nearEnd();
    await plays('q191', 'next song by itself in the other list');
    await p.stop();
  }, timeout: const Timeout(Duration(minutes: 6)));
}
