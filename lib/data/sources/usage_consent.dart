import 'package:flutter/foundation.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart'
    show ConsentInformation, ConsentStatus;

import 'ads_service.dart';
import 'analytics_service.dart';

/// 匿名使用統計與當機報告（Firebase Analytics、Crashlytics）何時可以蒐集。
///
/// - 歐洲經濟區、英國、瑞士：使用者在設定面板打開「分享匿名使用統計與當機報告」後才開始。
/// - 其他地區：預設開，使用者可隨時關掉。
///
/// AndroidManifest 把兩者的蒐集預設成關（scripts/patch_android_manifest.sh），
/// 確認地區前不會送出任何資料。地區由 Google UMP 判斷：不需要同意的地區回報
/// [ConsentStatus.notRequired]。廣告同意表單只問廣告，沒有問統計，所以在表單按
/// 「同意」不算同意統計。Firebase SDK 會記住最後一次的開關，之後啟動直接沿用。
class UsageConsent {
  UsageConsent._();

  /// 使用者沒有自己選過時，這個地區的預設值；確認地區前是 false。
  static final ValueNotifier<bool> regionDefault = ValueNotifier(false);

  /// 要套用的開關：使用者選過就照他的；否則只有「不需要同意的地區」才開。
  /// 地區還不知道（例如離線）時回傳 null＝維持現狀，不改 Firebase 的開關。
  static bool? decide({required bool? choice, required ConsentStatus status}) {
    if (choice != null) return choice;
    switch (status) {
      case ConsentStatus.notRequired:
        return true;
      case ConsentStatus.required:
      case ConsentStatus.obtained:
        return false;
      case ConsentStatus.unknown:
        return null;
    }
  }

  /// 啟動時呼叫（免費版與訂閱會員都要）：只查地區，不顯示任何表單。
  /// [choice] 在查完地區後才讀，避免蓋掉使用者剛切換的設定。
  static Future<void> applyOnStart(bool? Function() choice) async {
    try {
      await AdsService.updateConsentInfo();
      final status = await ConsentInformation.instance.getConsentStatus();
      regionDefault.value = status == ConsentStatus.notRequired;
      final on = decide(choice: choice(), status: status);
      if (on != null) await AnalyticsService.setSharing(on);
    } catch (e) {
      debugPrint('統計同意檢查略過：$e');
    }
  }
}
