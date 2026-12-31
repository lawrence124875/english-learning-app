#!/usr/bin/env bash
set -u
PKG=tw.bcc.englishapp.personal
adb root; sleep 3
dump() {
  echo "::group::DIAG $1"
  adb shell "cat /data/data/$PKG/shared_prefs/HomeWidgetPreferences.xml" > hw.xml 2>&1
  python3 - << 'PY'
import re
s=open('hw.xml',encoding='utf-8',errors='replace').read()
keys=re.findall(r'name="([^"]+)"',s)
print('DIAG keys',len(keys),sorted(keys)[:40])
m=re.search(r'name="ew_all">(.*?)</string>',s,re.S)
print('DIAG ew_all len',len(m.group(1)) if m else None, (m.group(1)[:200] if m else s[:300]))
PY
  adb logcat -d | grep -iE "flutter|WordWidget|AndroidRuntime|FATAL|小工具" | grep -viE "flutter_local|FlutterJNI|Choreographer" | tail -40 | sed 's/^/DIAG log /'
  echo "::endgroup::"
}
adb install run37.apk && adb logcat -c
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1; sleep 45
dump run37
adb install -r run38.apk && adb logcat -c
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1; sleep 45
dump run38
adb shell am force-stop $PKG; adb logcat -c
adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1; sleep 45
dump run38-relaunch
