#!/usr/bin/env bash
# 在 `flutter create` 產生的 AndroidManifest.xml 裡，補上 audio_service
# 套件需要的權限與 service 宣告（背景播放、鎖屏通知控制）。
# 參考 audio_service 官方套件安裝說明所需的設定。
set -euo pipefail

MANIFEST="android/app/src/main/AndroidManifest.xml"

if [ ! -f "$MANIFEST" ]; then
  echo "找不到 $MANIFEST，略過修補（可能是尚未產生 android 專案）。"
  exit 0
fi

# 避免重複修補：如果已經有 FOREGROUND_SERVICE 權限，代表補過了。
if grep -q "FOREGROUND_SERVICE_MEDIA_PLAYBACK" "$MANIFEST"; then
  echo "AndroidManifest 已經修補過，略過。"
  exit 0
fi

python3 << 'PYEOF'
import re

path = "android/app/src/main/AndroidManifest.xml"
with open(path, encoding="utf-8") as f:
    content = f.read()

permissions = """
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE"/>
    <uses-permission android:name="android.permission.FOREGROUND_SERVICE_MEDIA_PLAYBACK"/>
    <uses-permission android:name="android.permission.POST_NOTIFICATIONS"/>
    <uses-permission android:name="android.permission.WAKE_LOCK"/>
    <uses-permission android:name="android.permission.RECEIVE_BOOT_COMPLETED"/>
    <uses-permission android:name="android.permission.INTERNET"/>
    <uses-permission android:name="android.permission.REQUEST_IGNORE_BATTERY_OPTIMIZATIONS"/>
    <uses-permission android:name="android.permission.ACCESS_NETWORK_STATE"/>
"""

# 在 <manifest ...> 開頭標籤後插入權限宣告。
content = re.sub(
    r'(<manifest[^>]*>)',
    r'\1' + permissions,
    content,
    count=1,
)

import os
admob_app_id = os.environ.get("ADMOB_APP_ID", "")
if admob_app_id:
    admob_meta = (
        f'        <meta-data\n'
        f'            android:name="com.google.android.gms.ads.APPLICATION_ID"\n'
        f'            android:value="{admob_app_id}"/>\n'
    )
    content = content.replace("</application>", admob_meta + "    </application>")
    print("已加入 AdMob App ID meta-data")

# 統計與當機報告預設不蒐集：App 確認地區（或使用者同意）後才打開，見 usage_consent.dart。
# 廣告用途的兩項同意在歐盟政策適用地區預設為拒絕（Google consent mode 的 eu_consent_policy）。
for name, value in [
    ("firebase_analytics_collection_enabled", "false"),
    ("firebase_crashlytics_collection_enabled", "false"),
    ("google_analytics_default_allow_ad_user_data", "eu_consent_policy"),
    ("google_analytics_default_allow_ad_personalization_signals", "eu_consent_policy"),
]:
    content = content.replace("</application>",
        f'        <meta-data android:name="{name}" android:value="{value}"/>\n    </application>')
print("已加入 Firebase 蒐集預設值 meta-data")

service_block = """
        <service
            android:name="com.ryanheise.audioservice.AudioService"
            android:foregroundServiceType="mediaPlayback"
            android:exported="true">
            <intent-filter>
                <action android:name="android.media.browse.MediaBrowserService" />
            </intent-filter>
        </service>
        <!-- 每日複習提醒：flutter_local_notifications 定時通知必須宣告這兩個接收器，
             少了它們排程會「顯示成功」但時間到永遠不會跳出（2026-09-27 修正）。
             BootReceiver 讓手機重開機或 App 更新後自動重新排程。 -->
        <receiver
            android:exported="false"
            android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationReceiver" />
        <receiver
            android:exported="false"
            android:name="com.dexterous.flutterlocalnotifications.ScheduledNotificationBootReceiver">
            <intent-filter>
                <action android:name="android.intent.action.BOOT_COMPLETED"/>
                <action android:name="android.intent.action.MY_PACKAGE_REPLACED"/>
                <action android:name="android.intent.action.QUICKBOOT_POWERON" />
                <action android:name="com.htc.intent.action.QUICKBOOT_POWERON"/>
            </intent-filter>
        </receiver>
        <!-- 0.3.0：每日提醒的「稍後提醒」按鈕（不開 App）需要這個接收器。 -->
        <receiver
            android:exported="false"
            android:name="com.dexterous.flutterlocalnotifications.ActionBroadcastReceiver" />
        <receiver
            android:name="com.ryanheise.audioservice.MediaButtonReceiver"
            android:exported="true">
            <intent-filter>
                <action android:name="android.intent.action.MEDIA_BUTTON" />
            </intent-filter>
        </receiver>
"""

# 在 </application> 前插入 service/receiver 宣告。
content = content.replace("</application>", service_block + "    </application>")

# Android 11+（API 30+）有套件可見性限制，url_launcher 要能正常開啟
# https 連結（點擊授權條款/原作品連結用），需要在 <queries> 宣告
# 允許查詢處理 VIEW 動作的瀏覽器，否則 canLaunchUrl 會回傳 false。
queries_block = """    <queries>
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:scheme="https" />
        </intent>
    </queries>
"""
if "<queries>" not in content:
    content = re.sub(r'(</manifest>)', queries_block + r'\1', content, count=1)

with open(path, "w", encoding="utf-8") as f:
    f.write(content)

print("AndroidManifest.xml 修補完成")
PYEOF

# v38 桌面小工具
bash "$(dirname "$0")/patch_android_widget.sh"
