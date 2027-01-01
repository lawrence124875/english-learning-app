#!/usr/bin/env bash
# audio_service 套件要求 MainActivity 繼承 AudioServiceActivity，
# 而不是 `flutter create` 預設產生的 FlutterActivity，
# 否則背景播放服務初始化時會直接丟例外，App 開起來就是白畫面閃退。
set -euo pipefail

MAIN_ACTIVITY=$(find android/app/src/main -name "MainActivity.kt" | head -n 1)

if [ -z "$MAIN_ACTIVITY" ]; then
  echo "找不到 MainActivity.kt，略過修補。"
  exit 0
fi

echo "修補 $MAIN_ACTIVITY..."

python3 << PYEOF
path = "$MAIN_ACTIVITY"
with open(path, encoding="utf-8") as f:
    content = f.read()

content = content.replace(
    "import io.flutter.embedding.android.FlutterActivity",
    "import com.ryanheise.audioservice.AudioServiceActivity",
)
content = content.replace(
    "class MainActivity: FlutterActivity()",
    "class MainActivity: AudioServiceActivity()",
)
content = content.replace(
    "class MainActivity : FlutterActivity()",
    "class MainActivity : AudioServiceActivity()",
)

with open(path, "w", encoding="utf-8") as f:
    f.write(content)

print("已將 MainActivity 改為繼承 AudioServiceActivity")
PYEOF

# ── MainActivity 啟動模式改為 singleTask（第十四版，2026-09-29）──
# 問題：點每日提醒通知回到 App，畫面停住不能操作。
# 原因：flutter create 範本的 MainActivity 是 launchMode="singleTop"（新版範本
# 還加了 taskAffinity=""）。通知的 PendingIntent（flutter_local_notifications
# 用啟動 Intent＋SELECT_NOTIFICATION）在 App 已在背景時，會再建立「第二個」
# MainActivity。AudioServiceActivity 讓所有 MainActivity 共用同一個快取的
# FlutterEngine，新的畫面接上引擎後，舊的那個被銷毀時把引擎一起拆離，
# 新畫面就只剩最後一格影像、無法操作。
# 修法：singleTask 保證只會有一個 MainActivity，通知/桌面圖示都回到同一個
# （走 onNewIntent），不會再重複建立。
MANIFEST="android/app/src/main/AndroidManifest.xml"
if [ -f "$MANIFEST" ]; then
python3 << 'PYEOF'
import re
path = "android/app/src/main/AndroidManifest.xml"
with open(path, encoding="utf-8") as f:
    content = f.read()
m = re.search(r'<activity\b[^>]*android:name="\.MainActivity"[^>]*>', content, re.S)
if not m:
    raise SystemExit("找不到 MainActivity 的 <activity> 標籤，請檢查 manifest")
tag = m.group(0)
if 'android:launchMode=' in tag:
    new_tag = re.sub(r'android:launchMode="[^"]*"', 'android:launchMode="singleTask"', tag)
else:
    new_tag = tag.replace('android:name=".MainActivity"',
                          'android:name=".MainActivity"\n            android:launchMode="singleTask"', 1)
content = content.replace(tag, new_tag, 1)
with open(path, "w", encoding="utf-8") as f:
    f.write(content)
print("MainActivity launchMode 已設為 singleTask")
PYEOF
fi

# ── 明確啟用無邊框（第三十五版，2026-12-18）──
# Play Console 提醒「可能不會向所有使用者顯示無邊框畫面」：Android 15 以前的
# 裝置需由 App 自己啟用無邊框。FlutterActivity 不是 ComponentActivity，
# 不能呼叫 enableEdgeToEdge()，改用 WindowCompat（效果相同）。Dart 端早已
# SystemUiMode.edgeToEdge＋透明系統列＋SafeArea，畫面不變。
MAIN_ACTIVITY=$(find android/app/src/main -name "MainActivity.kt" | head -n 1)
if [ -n "$MAIN_ACTIVITY" ]; then
MAIN_ACTIVITY="$MAIN_ACTIVITY" python3 << 'PYEOF'
import os, re
path = os.environ["MAIN_ACTIVITY"]
with open(path, encoding="utf-8") as f:
    content = f.read()
if "setDecorFitsSystemWindows" not in content:
    content = re.sub(r'^(package [^\n]+\n)',
                     r'\1\nimport android.os.Bundle\nimport androidx.core.view.WindowCompat\n',
                     content, count=1, flags=re.M)
    body = (
        "class MainActivity : AudioServiceActivity() {\n"
        "    override fun onCreate(savedInstanceState: Bundle?) {\n"
        "        WindowCompat.setDecorFitsSystemWindows(window, false)\n"
        "        super.onCreate(savedInstanceState)\n"
        "    }\n"
        "}\n"
    )
    content, n = re.subn(r'class MainActivity\s*:\s*AudioServiceActivity\(\)\s*(\{\s*\})?\s*$',
                         body, content, flags=re.S)
    if n != 1:
        raise SystemExit("MainActivity 結構不符，無法加入無邊框設定")
    with open(path, "w", encoding="utf-8") as f:
        f.write(content)
print("MainActivity 已明確啟用無邊框")
PYEOF
fi

# v42：桌面小工具頻道 englishapp/widget（App 直接在自己的程序重畫小工具，不只靠廣播；
# Redmi／MIUI 等手機廣播送不到小工具，畫面會一直停在初始版面「打開 App 開始」）。
# 必須在上面的無邊框設定之後加（那段會整個重寫 class）。
if [ -f "$(dirname "$MAIN_ACTIVITY")/WordWidgetProvider.kt" ]; then
MAIN_ACTIVITY="$MAIN_ACTIVITY" python3 << 'PYEOF'
import os
p = os.environ["MAIN_ACTIVITY"]
s = open(p, encoding="utf-8").read()
if "englishapp/widget" not in s:
    head = "class MainActivity : AudioServiceActivity() {\n"
    assert head in s, "MainActivity 結構不符，無法加入小工具頻道"
    method = (
        '    override fun configureFlutterEngine(flutterEngine: io.flutter.embedding.engine.FlutterEngine) {\n'
        '        super.configureFlutterEngine(flutterEngine)\n'
        '        io.flutter.plugin.common.MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "englishapp/widget")\n'
        '            .setMethodCallHandler { call, result ->\n'
        '                if (call.method == "render") {\n'
        '                    try {\n'
        '                        result.success(WordWidget.renderAll(applicationContext))\n'
        '                    } catch (e: Throwable) {\n'
        '                        result.error("render", e.toString(), null)\n'
        '                    }\n'
        '                } else {\n'
        '                    result.notImplemented()\n'
        '                }\n'
        '            }\n'
        '    }\n')
    s = s.replace(head, head + method, 1)
    open(p, "w", encoding="utf-8").write(s)
print("MainActivity 已加入小工具頻道")
PYEOF
fi
