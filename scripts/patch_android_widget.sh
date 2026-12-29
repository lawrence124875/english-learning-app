#!/usr/bin/env bash
# v38 桌面小工具（home_widget）：原生 Provider、版面、資源在 android_extra/widget/。
# 由 patch_android_manifest.sh 結尾呼叫（正式版與私人版建置都會跑），不另改 workflow。
set -euo pipefail

MANIFEST=android/app/src/main/AndroidManifest.xml
MAIN_ACTIVITY=$(find android/app/src/main -name "MainActivity.kt" | head -n 1)
[ -n "$MAIN_ACTIVITY" ] || { echo "::error::找不到 MainActivity.kt，無法加入桌面小工具"; exit 1; }
KT_DIR=$(dirname "$MAIN_ACTIVITY")
grep -q "^package tw.bcc.english_learning_app" "$MAIN_ACTIVITY" || { echo "::error::MainActivity 套件名稱改了，請同步 WordWidgetProvider.kt"; exit 1; }

cp android_extra/widget/kotlin/*.kt "$KT_DIR/"
cp -r android_extra/widget/res/. android/app/src/main/res/

python3 - "$MANIFEST" << 'PYEOF'
import sys
p = sys.argv[1]
m = open(p, encoding="utf-8").read()
if "WordWidgetProvider" not in m:
    receiver = (
        '    <receiver android:name="tw.bcc.english_learning_app.WordWidgetProvider" android:exported="true">\n'
        '            <intent-filter><action android:name="android.appwidget.action.APPWIDGET_UPDATE"/></intent-filter>\n'
        '            <meta-data android:name="android.appwidget.provider" android:resource="@xml/ew_word_widget_info"/>\n'
        '        </receiver>\n    </application>')
    m = m.replace("</application>", receiver, 1)
# 小工具喇叭用系統 TTS（Android 11+ 套件可見性）
if "android.intent.action.TTS_SERVICE" not in m:
    q = '        <intent>\n            <action android:name="android.intent.action.TTS_SERVICE" />\n        </intent>\n'
    if "<queries>" in m:
        m = m.replace("<queries>\n", "<queries>\n" + q, 1)
    else:
        m = m.replace("</manifest>", "    <queries>\n" + q + "    </queries>\n</manifest>", 1)
open(p, "w", encoding="utf-8").write(m)
PYEOF

grep -q "WordWidgetProvider" "$MANIFEST" && grep -q "TTS_SERVICE" "$MANIFEST" && [ -f "$KT_DIR/WordWidgetProvider.kt" ] \
  && echo "桌面小工具已加入" || { echo "::error::桌面小工具設定失敗"; exit 1; }
