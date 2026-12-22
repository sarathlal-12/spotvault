import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:spotvault_mobile/app_expiry.dart';
import 'package:spotvault_mobile/app_state.dart';
import 'package:spotvault_mobile/pc_link.dart';
import 'package:spotvault_mobile/ui/lab_screen.dart';
import 'package:spotvault_mobile/ui/other_version.dart';

void main() {
  test('blocked errors never send the user to the PC', () {
    for (final why in ["Sign in to confirm you're not a bot", 'HTTP Error 403: Forbidden', 'timed out', 'Video unavailable']) {
      expect(PcLink.phoneError(why), isNot(contains('PC')), reason: why);
    }
  });

  test('reminders are every 2 days at 6 pm, and opening the app does not move them', () {
    final now = DateTime(2026, 12, 22, 12);
    final a = reminderTimes(now);
    expect(a.length, 10);
    expect(a.every((t) => t.isAfter(now) && t.hour == 18), isTrue);
    for (var i = 1; i < a.length; i++) {
      expect(DateTime(a[i].year, a[i].month, a[i].day).difference(DateTime(a[i - 1].year, a[i - 1].month, a[i - 1].day)).inHours, inInclusiveRange(47, 49));
    }
    // One day later the same dates are planned.
    final b = reminderTimes(now.add(const Duration(days: 1)));
    expect(a.toSet().intersection(b.toSet()).length, greaterThanOrEqualTo(9));
    // Across a new year too.
    expect(reminderTimes(DateTime(2026, 12, 31, 20)).first.isBefore(DateTime(2027, 1, 3)), isTrue);
  });

  testWidgets('the AltStore card has no countdown', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: AltStoreCard())));
    expect(find.text('Open AltStore'), findsOneWidget);
    expect(find.textContaining('Expired'), findsNothing);
    expect(find.textContaining(' left'), findsNWidgets(1)); // "AltStore shows the days left"
  });

  testWidgets('the other version offers Listen and Download', (tester) async {
    final job = DlJob(
      OnlineSong(title: 'Aeroplane', artist: 'Paal Dabba', duration: '2:49', url: 'https://a', thumb: ''),
      'Test',
      'Test',
    )..other = OnlineSong.fromJson(jsonDecode('{"title":"Aeroplane (Lyrics)","artist":"D-Muze","duration":"2:40","url":"https://b"}') as Map<String, dynamic>);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navKey,
      home: Scaffold(body: Builder(builder: (_) => TextButton(onPressed: () => announceOtherVersion(job), child: const Text('go')))),
    ));
    await tester.tap(find.text('go'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Listen'));
    await tester.pumpAndSettle();
    expect(find.text('Aeroplane (Lyrics)'), findsOneWidget);
    expect(find.text('D-Muze · 2:40'), findsOneWidget);
    expect(find.text('Download'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
