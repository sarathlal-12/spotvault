import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// iPhone only: SpotVault is installed with AltStore, which has to refresh it
/// every 7 days. A refresh doesn't change anything the app can read, so there
/// is no countdown here, only a reminder every 2 days. Android and Windows
/// installs never expire, so none of this runs there.
class AppExpiry {
  static const _ch = MethodChannel('spotvault/expiry');

  /// Only iPhones need the refresh.
  static bool get supported => !kIsWeb && Platform.isIOS;

  /// Plans the next reminders, replacing the ones planned before.
  static Future<void> planReminders() async {
    if (!supported) return;
    final times = reminderTimes(DateTime.now());
    try {
      await _ch.invokeMethod('schedule', {
        'times': [for (final t in times) t.millisecondsSinceEpoch],
        'title': 'Refresh SpotVault',
        'bodies': [for (final _ in times) 'Open AltStore and refresh SpotVault so it keeps opening.'],
      });
    } catch (_) {}
  }
}

/// 6 pm every second day. The days are fixed on the calendar, so opening the
/// app every day doesn't keep pushing the next reminder away.
List<DateTime> reminderTimes(DateTime now, {int count = 10}) {
  final today = DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch ~/ Duration.millisecondsPerDay;
  final out = <DateTime>[];
  for (var d = today.isEven ? 0 : 1; out.length < count; d += 2) {
    final t = DateTime(now.year, now.month, now.day + d, 18);
    if (t.isAfter(now)) out.add(t);
  }
  return out;
}
