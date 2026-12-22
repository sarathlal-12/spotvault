// Renders the Glass look and "Your listening" (3.0) for a visual check:
//   flutter test test_shots/glass_test.dart --update-goldens  ->  test_shots/out/glass/*.png
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/desktop/desktop_shell.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/listening.dart';
import 'package:spotvault_mobile/main.dart';
import 'package:spotvault_mobile/pc_link.dart';
import 'package:spotvault_mobile/ui/listening_ui.dart';
import 'package:spotvault_mobile/ui/now_playing_screen.dart';
import 'package:spotvault_mobile/ui/track_list_screen.dart';
import 'package:spotvault_mobile/ui/welcome_screen.dart';

const _fonts = 'G:/APPS/flutter/bin/cache/artifacts/material_fonts';

Future<void> _font(String family, List<String> files) async {
  final l = FontLoader(family);
  for (final f in files) {
    l.addFont(Future.value(ByteData.sublistView(File(f).readAsBytesSync())));
  }
  await l.load();
}

const _titles = ['Midnight Drive', 'Slow Motion', 'Neon Rain', 'Highway Hum', 'Golden Hour', 'Paper Planes', 'City Lights', 'Ocean Eyes'];
const _artists = ['Night Cassette', 'Low Tide', 'Mira Vale', 'Night Cassette', 'Juno Bay'];

void main() {
  setUpAll(() async {
    final m = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
    for (final c in ['com.llfbandit.app_links/messages', 'com.llfbandit.app_links/events']) {
      m.setMockMethodCallHandler(MethodChannel(c), (_) async => null);
    }
    await _font('Roboto', ['$_fonts/roboto-regular.ttf', '$_fonts/roboto-medium.ttf', '$_fonts/roboto-bold.ttf', '$_fonts/roboto-black.ttf']);
    await _font('MaterialIcons', ['$_fonts/materialicons-regular.otf']);
    await _font('Georgia', ['C:/Windows/Fonts/georgia.ttf', 'C:/Windows/Fonts/georgiab.ttf']);
    store.baseDir = Directory.systemTemp.createTempSync('sv_glass');
    store.musicDir = Directory('${store.baseDir.path}/Music')..createSync();
    store.artDir = Directory('${store.baseDir.path}/art')..createSync();
    store.coverDir = Directory('${store.baseDir.path}/covers')..createSync();
    for (var i = 0; i < 9; i++) {
      final t = Track(
          id: 't$i', path: 'Drive mix/$i.m4a', title: i == 8 ? 'White Cover' : _titles[i], artist: _artists[i % 5], album: '', size: 1, mtime: 0, duration: 200.0 + i * 7, addedAt: i, hasArt: true);
      store.tracks[t.id] = t;
      File('test_shots/promo_art/c${i % 8}.png').copySync(store.artFile(t).path);
    }
    store.playlists = [
      for (final (i, n) in ['Liked songs', 'Drive mix', 'Late night lo-fi', 'Gym rotation'].indexed)
        PlaylistInfo(folder: n, title: n, trackIds: [for (var k = 0; k < 8; k++) 't${(k + i * 2) % 8}']),
    ];
    store.recent = ['t5', 't1', 't2'];
    store.userName = 'Sarath';
    store.themeStyle = 'glass';
    store.useBridge = true; // don't start the phone's downloader here
    store.favorites.addAll(['t0', 't3', 't5']);
    final now = DateTime.now();
    for (var d = 0; d < 7; d++) {
      store.listenDays[LibraryStore.dayKey(DateTime(now.year, now.month, now.day - d))] = [39, 58, 40, 61, 28, 52, 34][d] * 60000;
    }
    for (var i = 0; i < 8; i++) {
      for (var n = 0; n < 23 - i * 3; n++) {
        listenHistory.heard(store.tracks['t$i']!, 180000, counted: true);
      }
    }
  });

  Future<void> shot(WidgetTester tester, Widget w, String name,
      {bool dark = true, String look = 'glass', String song = 't1', Size size = const Size(390, 844), Future<void> Function()? after}) async {
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    darkMode.value = dark;
    themeStyle.value = look;
    playerService.debugCurrent = store.tracks[song];
    addTearDown(() => playerService.debugCurrent = null);
    final report = FlutterError.onError;
    FlutterError.onError = (d) {
      debugPrint('LAYOUT ${d.toString().split('\n').where((l) => l.contains('.dart') || l.contains('overflowed') || l.contains('constraints')).take(6).join(' | ')}');
      report?.call(d);
    };
    addTearDown(() => FlutterError.onError = report);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      debugShowCheckedModeBanner: false,
      theme: buildTheme(pal).copyWith(textTheme: buildTheme(pal).textTheme.apply(fontFamily: 'Roboto')),
      home: w,
    ));
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.runAsync(() => Future.delayed(const Duration(milliseconds: 50)));
        await tester.pump(const Duration(milliseconds: 300));
      }
    }

    await settle();
    if (after != null) {
      await after();
      await settle();
    }
    final error = tester.takeException();
    await expectLater(find.byType(MaterialApp), matchesGoldenFile('out/glass/$name-${dark ? 'dark' : 'light'}.png'));
    FlutterError.onError = report;
    expect(error, isNull, reason: error is FlutterError ? error.toStringDeep() : '');
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 5)); // let delayed starts finish
  }

  for (final dark in [true, false]) {
    testWidgets('home $dark', (t) => shot(t, const HomeShell(), 'home', dark: dark));
    testWidgets('player $dark', (t) => shot(t, const NowPlayingScreen(), 'player', dark: dark));
    testWidgets('summary $dark', (t) => shot(t, const ListeningScreen(), 'summary', dark: dark, size: const Size(390, 1330)));
    for (final r in [ListenRange.year, ListenRange.all]) {
      testWidgets('summary ${r.name} $dark', (t) async {
        store.listenDays['2026-11-20'] = 18 * 3600000;
        addTearDown(() => store.listenDays.remove('2026-11-20'));
        await shot(t, const ListeningScreen(), 'summary-${r.name}', dark: dark, size: const Size(390, 1330), after: () => t.tap(find.text(r.label)));
      });
    }
    testWidgets('all songs $dark', (t) => shot(t, const Scaffold(body: SafeArea(child: ListeningSongs(range: ListenRange.week))), 'songs', dark: dark));
    testWidgets('studio $dark', (t) => shot(t, const HomeShell(), 'studio', dark: dark, after: () async => currentTab.value = 2));
    testWidgets('search $dark', (t) => shot(t, const HomeShell(), 'search', dark: dark, after: () async => currentTab.value = 1));
    testWidgets('playlist $dark', (t) {
      currentTab.value = 0;
      final p = store.playlists[1];
      return shot(t, TrackListScreen(title: p.name, playlistFolder: p.folder, source: () => store.tracksOf(p)), 'playlist', dark: dark);
    });
    testWidgets('share $dark', (t) => shot(t, const ListeningScreen(), 'share', dark: dark, after: () async {
          showListeningShare(navKey.currentContext!, listenHistory.summary(ListenRange.week));
        }));
    testWidgets('windows home $dark', (t) {
      dPage.value = DPage.home;
      return shot(t, const DesktopShell(), 'win-home', dark: dark, size: const Size(1360, 860));
    });
    testWidgets('windows summary $dark', (t) {
      dPage.value = DPage.listening;
      return shot(t, const DesktopShell(), 'win-summary', dark: dark, size: const Size(1360, 860));
    });
  }
  for (final dark in [true, false]) {
    testWidgets('more jobs $dark', (t) async {
      final song = OnlineSong(title: 'Aeroplane (From "Think Indie")', artist: 'Paal Dabba', duration: '2:49', url: 'https://a', thumb: '');
      pcLink.jobs
        ..clear()
        ..add(DlJob(song, 'Drive mix', 'Drive mix')
          ..state = DlState.failed
          ..message = PcLink.phoneError('HTTP Error 403: Forbidden'))
        ..add(DlJob(song, 'Drive mix', 'Drive mix')
          ..state = DlState.failed
          ..message = "This one can't be downloaded. Found another version:"
          ..other = OnlineSong(title: 'Aeroplane (Lyrics) - Paal Dabba', artist: 'D-Muze India', duration: '2:40', url: 'https://b', thumb: ''));
      await shot(t, const HomeShell(), 'jobs', dark: dark, after: () async {
        currentTab.value = 1;
        await t.pump();
        await t.tap(find.text('Find new songs'));
      });
    });
    testWidgets('more sync $dark', (t) => shot(t, const HomeShell(), 'sync', dark: dark, after: () async => currentTab.value = 3));
    testWidgets('more tools $dark', (t) async {
      playerService
        ..loopA = const Duration(seconds: 1)
        ..loopB = const Duration(seconds: 9);
      addTearDown(playerService.clearAbLoop);
      await shot(t, const NowPlayingScreen(), 'tools', dark: dark);
    });
    testWidgets('more windows player $dark', (t) async {
      dPage.value = DPage.home;
      addTearDown(() => dPlayerOpen.value = false);
      await shot(t, const DesktopShell(), 'win-player', dark: dark, size: const Size(1360, 860), after: () async => dPlayerOpen.value = true);
    });
    testWidgets('more windows settings $dark', (t) {
      dPage.value = DPage.settings;
      return shot(t, const DesktopShell(), 'win-settings', dark: dark, size: const Size(1360, 860));
    });
  }
  testWidgets('extra player, small phone', (t) => shot(t, const NowPlayingScreen(), 'player-small', size: const Size(360, 640)));
  testWidgets('extra player, sideways', (t) => shot(t, const NowPlayingScreen(), 'player-wide', size: const Size(844, 390)));
  testWidgets('extra welcome', (t) => shot(t, WelcomeScreen(onDone: () {}), 'welcome'));
  testWidgets('extra home, minimal', (t) => shot(t, const HomeShell(), 'home-minimal', look: 'minimal'));
  testWidgets('extra home, crimson', (t) => shot(t, const HomeShell(), 'home-crimson', look: 'crimson'));
  testWidgets('extra summary, crimson', (t) => shot(t, const ListeningScreen(), 'summary-crimson', look: 'crimson', dark: false, size: const Size(390, 1330)));
}
