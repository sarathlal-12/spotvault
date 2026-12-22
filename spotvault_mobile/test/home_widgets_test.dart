import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:spotvault_mobile/home_widgets.dart';
import 'package:spotvault_mobile/library_store.dart';
import 'package:spotvault_mobile/listening.dart';
import 'package:spotvault_mobile/player_service.dart';

void main() {
  final messenger = TestWidgetsFlutterBinding.ensureInitialized().defaultBinaryMessenger;
  late LibraryStore store;
  late ListenHistory history;
  late HomeWidgets widgets;
  late List<Map> sent;
  var clock = DateTime(2026, 12, 22, 10);

  setUp(() {
    clock = DateTime(2026, 12, 22, 10);
    store = LibraryStore()..baseDir = Directory.systemTemp.createTempSync('sv_widgets');
    store.artDir = Directory('${store.baseDir.path}/art')..createSync();
    history = ListenHistory(store, now: () => clock);
    widgets = HomeWidgets(PlayerService(store), store, history, now: () => clock);
    sent = [];
    messenger.setMockMethodCallHandler(widgets.channel, (call) async {
      if (call.method == 'update') sent.add(jsonDecode(call.arguments as String) as Map);
      return null;
    });
  });

  test('nothing playing: no song, no like, seven days', () {
    final s = widgets.snapshot();
    expect(s['title'], '');
    expect(s['canLike'], false);
    expect(s['playing'], false);
    expect((s['days'] as Map).keys, ['2026-12-22', '2026-12-21', '2026-12-20', '2026-12-19', '2026-12-18', '2026-12-17', '2026-12-16']);
  });

  test('sends only when a widget would look different', () async {
    await widgets.push();
    await widgets.push();
    expect(sent.length, 1);
    store.listenDays['2026-12-22'] = 60000; // a minute more: not worth a redraw yet
    await widgets.push();
    expect(sent.length, 1);
    store.listenDays['2026-12-22'] = 6 * 60000;
    await widgets.push();
    expect(sent.length, 2);
    expect(sent.last['days']['2026-12-22'], 6 * 60000);
    clock = DateTime(2026, 12, 23, 0, 1);
    await widgets.push();
    expect(sent.length, 3, reason: 'a new day');
    await widgets.push(force: true);
    expect(sent.length, 4);
  });

  test('pushes at the same time end with the newest summary', () async {
    final a = widgets.push();
    store.listenDays['2026-12-22'] = 20 * 60000;
    await Future.wait([a, widgets.push(), widgets.push(force: true)]);
    expect(sent.last['days']['2026-12-22'], 20 * 60000);
  });

  test('buttons without a song do nothing bad', () async {
    for (final b in ['toggle', 'next', 'previous', 'like', 'nonsense']) {
      await widgets.act(b);
    }
    expect(sent.length, 5);
  });
}
