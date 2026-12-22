// The Home Screen widgets on a real phone system: the player's summary arrives, the
// buttons work, and the widget is drawn (pictures go to SHOTS, see device-test.yml).
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:path_provider/path_provider.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/library_store.dart';

import 'tone.dart';

const shots = String.fromEnvironment('SHOTS');

Future<Uint8List> picture(List<Color> colors) async {
  final rec = ui.PictureRecorder();
  const size = Rect.fromLTWH(0, 0, 400, 400);
  Canvas(rec).drawRect(size, Paint()..shader = LinearGradient(colors: colors, begin: Alignment.topLeft, end: Alignment.bottomRight).createShader(size));
  final image = await rec.endRecording().toImage(400, 400);
  return (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('widgets follow the player and their buttons work', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: ColoredBox(color: Colors.black)));
    final tmp = Directory('${(await getApplicationSupportDirectory()).path}/widget_test');
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
    tmp.createSync(recursive: true);
    store.baseDir = tmp;
    store.musicDir = Directory('${tmp.path}/Music')..createSync();
    store.artDir = Directory('${tmp.path}/art')..createSync();
    store.coverDir = Directory('${tmp.path}/covers')..createSync();
    store.autoplay = false;
    final looks = [
      [const Color(0xFF3F5BFF), const Color(0xFFA05BC0), const Color(0xFFFF4F77)],
      [const Color(0xFFFFFFFF), const Color(0xFFFFF3C4)], // a white cover: the text must stay readable
      [const Color(0xFF4FB3AE), const Color(0xFF1DB67F)],
    ];
    final titles = [('Slow Motion', 'Low Tide'), ('A very long song title that does not fit on one line', 'Someone, Somebody Else and Their Friends'), ('Neon Rain', 'Mira Vale')];
    final list = <Track>[];
    for (var i = 0; i < 3; i++) {
      final t = Track(id: 'w$i', path: 'Test/w$i.wav', title: titles[i].$1, artist: titles[i].$2, album: '', size: 1, mtime: 0, duration: 60, addedAt: i, hasArt: true);
      store.tracks[t.id] = t;
      final f = store.localFile(t);
      f.parent.createSync(recursive: true);
      f.writeAsBytesSync(wav(60));
      store.artFile(t)
        ..parent.createSync(recursive: true)
        ..writeAsBytesSync(await picture(looks[i]));
      list.add(t);
    }
    final ps = playerService, phone = homeWidgets.channel;
    await ps.init();
    await ps.player.setVolume(0.02);
    await homeWidgets.start();

    Future<void> until(String what, bool Function() ok) async {
      final w = Stopwatch()..start();
      while (!ok()) {
        if (w.elapsed.inSeconds > 15) fail('$what: song=${ps.current?.id} playing=${ps.player.playing}');
        await Future.delayed(const Duration(milliseconds: 50));
      }
      // ignore: avoid_print
      print('OK $what');
    }

    Future<void> shot(String name, [String widget = 'player']) async {
      final png = await phone.invokeMethod<Uint8List>('draw', widget);
      expect(png, isNotNull, reason: 'the widget was not drawn');
      if (shots.isNotEmpty) await http.post(Uri.parse('$shots/$name.png'), body: png);
    }

    final os = Platform.operatingSystem;
    await ps.playTracks(list, start: 0, shuffle: false);
    await until('playing', () => ps.player.playing && ps.current?.id == 'w0');
    await ps.player.seek(const Duration(seconds: 23));
    // True: the phone wrote the shared file, so the widget can read it.
    expect(await phone.invokeMethod('update', jsonEncode(homeWidgets.snapshot())), isTrue, reason: 'the shared folder is missing');
    await homeWidgets.push(force: true);
    await shot('$os-player-playing');
    final others = ['listening', 'everything', if (Platform.isIOS) ...['lock-playing', 'lock-today']];
    for (final w in others) {
      await shot('$os-$w-new', w);
    }
    // A week of listening.
    final now = DateTime.now();
    for (final (i, min) in [38, 58, 31, 68, 45, 65, 7].indexed) {
      store.listenDays[LibraryStore.dayKey(DateTime(now.year, now.month, now.day - 6 + i))] = min * 60000;
    }
    for (final (i, n) in [21, 17, 1].indexed) {
      for (var k = 0; k < n; k++) {
        listenHistory.heard(list[i], 60000, counted: true);
      }
    }
    await homeWidgets.push(force: true);
    for (final w in others) {
      await shot('$os-$w', w);
    }

    // The way a real button goes: phone -> player -> widgets, and back.
    await phone.invokeMethod('press', 'like');
    expect(store.isLiked('w0'), isTrue);
    await phone.invokeMethod('press', 'next');
    await until('next', () => ps.current?.id == 'w1');
    await phone.invokeMethod('press', 'toggle');
    await until('pause', () => !ps.player.playing);
    await shot('$os-player-paused-white-cover');
    await phone.invokeMethod('press', 'toggle');
    await until('play', () => ps.player.playing);
    await phone.invokeMethod('press', 'previous');
    await until('previous', () => ps.current?.id == 'w0');
    await shot('$os-player-liked');
    homeWidgets.stop();
    await ps.player.stop();
  }, timeout: const Timeout(Duration(minutes: 4)));
}
