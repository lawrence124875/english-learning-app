#!/usr/bin/env bash
set -u
PKG=tw.bcc.englishapp.personal
BT=$(ls -d $ANDROID_HOME/build-tools/* | sort -V | tail -1)
JAR=$(ls -d $ANDROID_HOME/platforms/android-* | sort -V | tail -1)/android.jar
H=tool/diag/host; mkdir -p /tmp/h/c /tmp/h/d
javac -source 8 -target 8 -bootclasspath $JAR -d /tmp/h/c $(find $H/src -name '*.java') 2>&1 | tail -3
$BT/d8 --lib $JAR --output /tmp/h/d $(find /tmp/h/c -name '*.class')
$BT/aapt2 link -o /tmp/h/u.apk --manifest $H/AndroidManifest.xml -I $JAR
(cd /tmp/h/d && zip -q /tmp/h/u.apk classes.dex)
$BT/zipalign -f 4 /tmp/h/u.apk /tmp/h/a.apk
keytool -genkeypair -keystore /tmp/h/k.jks -storepass android -keypass android -alias a -dname CN=d -keyalg RSA -validity 999 >/dev/null 2>&1
$BT/apksigner sign --ks /tmp/h/k.jks --ks-pass pass:android --out /tmp/h/host.apk /tmp/h/a.apk
adb install /tmp/h/host.apk | tail -1
adb shell appwidget grantbind --package diag.host
show() {
  sleep 6
  adb shell uiautomator dump /sdcard/u.xml >/dev/null 2>&1
  adb shell cat /sdcard/u.xml | grep -oE 'text="[^"]+"' | head -12 | tr '\n' ' ' | sed "s/^/DIAG [$1] /"; echo
  adb logcat -d | grep -E "DIAGHOST|AndroidRuntime: (FATAL|java|Caused)|WordWidget|E flutter|Exception" | grep -v "won't be persisted" | tail -15 | sed "s/^/DIAG log [$1] /"
  adb logcat -c
}
app() { adb shell monkey -p $PKG -c android.intent.category.LAUNCHER 1 >/dev/null 2>&1; sleep 40; }
hostv() { adb shell am start -S -n diag.host/.Main "$@" >/dev/null; }
adb install run37.apk | tail -1; adb logcat -c
hostv; show "run37 剛加、沒開過 App"
app; hostv; show "run37 開過 App"
adb install -r run38.apk | tail -1
hostv; show "run38 覆蓋後舊小工具"
app; hostv; show "run38 開 App 後舊小工具"
hostv --ez new true; show "run38 新加一個"
