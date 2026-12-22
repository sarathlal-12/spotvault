#!/bin/bash
# On the emulator: the widget test, then a widget button with the app closed.
set -eu
flutter test integration_test/widgets_test.dart -d emulator-5554 --dart-define=SHOTS=http://10.0.2.2:8099 --reporter expanded
flutter build apk --debug --target-platform android-x64
APP=com.spotvault.app.spotvault_mobile
adb install -r build/app/outputs/flutter-apk/app-debug.apk
adb root; sleep 3; adb wait-for-device
adb shell am force-stop $APP
adb logcat -c
adb shell am broadcast -n $APP/com.spotvault.widgets.WidgetAction -a toggle -f 0x10000020
sleep 25
adb logcat -d | grep -iE "SpotVaultWidgets|warmed up|AndroidRuntime|FATAL" || true
adb logcat -d | grep -q "flutterEngine warmed up" || { echo "The button did not start the player"; exit 1; }
if adb logcat -d | grep -q "FATAL EXCEPTION"; then adb logcat -d | grep -A25 "FATAL EXCEPTION"; exit 1; fi
adb shell pidof $APP
