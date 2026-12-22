import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/listening.dart';
import 'package:spotvault_mobile/main.dart';
import 'package:spotvault_mobile/ui/glass.dart';
import 'package:spotvault_mobile/ui/listening_ui.dart';

double _lum(Color c) {
  double f(double x) => x <= 0.04045 ? x / 12.92 : math.pow((x + 0.055) / 1.055, 2.4).toDouble();
  return 0.2126 * f(c.r) + 0.7152 * f(c.g) + 0.0722 * f(c.b);
}

double contrast(Color a, Color b) {
  final x = _lum(a) + 0.05, y = _lum(b) + 0.05;
  return x > y ? x / y : y / x;
}

void main() {
  test('text stays readable on any cover', () {
    for (final cover in [Colors.white, Colors.black, Colors.yellow, Colors.red, const Color(0xFF3F5BFF), Colors.lightGreenAccent, Colors.grey]) {
      for (final (dark, p) in [(true, kGlassDark), (false, kGlassLight)]) {
        final px = Uint8List.fromList([for (var i = 0; i < 64; i++) ...[(cover.r * 255).round(), (cover.g * 255).round(), (cover.b * 255).round(), 255]]);
        toneGlow(px, dark: dark);
        final glow = Color.fromARGB(255, px[0], px[1], px[2]);
        for (final panel in [glow, Color.alphaBlend(p.surface, glow)]) {
          expect(contrast(p.text, panel), greaterThan(4.5), reason: 'text on $cover, dark $dark, $panel');
          expect(contrast(Color.alphaBlend(p.muted, panel), panel), greaterThan(4.0), reason: 'small text on $cover, dark $dark, $panel');
        }
      }
    }
  });

  testWidgets('the shared picture is a 1080 x 1920 PNG, also with long names', (tester) async {
    store.baseDir = Directory.systemTemp.createTempSync('sv_share');
    store.artDir = Directory('${store.baseDir.path}/art')..createSync();
    store.userName = 'A very long name that goes on and on';
    final long = Track(id: 'x', path: 'a/x.m4a', title: 'A really long song title ' * 4, artist: 'An artist with a long name ' * 3, album: '', size: 1, mtime: 0, duration: 200);
    final h = ListenHistory(store)..heard(long, 60000, counted: true);
    store.addListening(long, 400 * 3600000);
    final key = GlobalKey();
    await tester.pumpWidget(MaterialApp(home: Center(child: FittedBox(child: RepaintBoundary(key: key, child: ListeningShareCard(h.summary(ListenRange.week)))))));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.takeException(), isNull);
    final png = await tester.runAsync(() => listeningPng(key));
    final b = ByteData.sublistView(Uint8List.fromList(png!));
    expect(png.sublist(1, 4), 'PNG'.codeUnits);
    expect([b.getUint32(16), b.getUint32(20)], [1080, 1920]);
  });

  testWidgets('top songs: five, and the rest behind See all', (tester) async {
    store.baseDir = Directory.systemTemp.createTempSync('sv_all');
    store.artDir = Directory('${store.baseDir.path}/art')..createSync();
    tester.view.physicalSize = const Size(400, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    addTearDown(() {
      listenHistory.songs.clear();
      listenHistory.days.clear();
    });
    for (var i = 1; i <= 14; i++) {
      listenHistory.heard(Track(id: 'a$i', path: 'a/$i.m4a', title: 'Heard $i', artist: 'Artist', album: '', size: 1, mtime: 0, duration: 200), 60000 - i, counted: true);
    }
    await tester.pumpWidget(const MaterialApp(home: ListeningScreen()));
    expect(find.textContaining('genre', findRichText: true), findsNothing);
    expect(find.text('Heard 5'), findsOneWidget);
    expect(find.text('Heard 6'), findsNothing);
    await tester.tap(find.text('See all 14 songs'));
    await tester.pumpAndSettle();
    expect(find.text('7 days · 14 songs'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Heard 14'), 100, scrollable: find.descendant(of: find.byType(ListeningSongs), matching: find.byType(Scrollable)).first);
    expect(tester.takeException(), isNull);
  });

  testWidgets('summary: ranges switch, empty and large text fit', (tester) async {
    store.baseDir = Directory.systemTemp.createTempSync('sv_sum');
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    for (final look in ['glass', 'minimal', 'cloud', 'crimson']) {
      themeStyle.value = look;
      await tester.pumpWidget(MaterialApp(
        theme: buildTheme(pal),
        home: MediaQuery(data: const MediaQueryData(size: Size(360, 640), textScaler: TextScaler.linear(1.4)), child: ListeningScreen(key: ValueKey(look))),
      ));
      for (final r in ListenRange.values) {
        await tester.tap(find.text(r.label).first); // the tab; Year also has an "All time" bar
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull, reason: '$look ${r.label}');
      }
    }
    themeStyle.value = 'minimal';
  });
}
