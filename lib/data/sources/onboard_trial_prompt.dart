import 'package:shared_preferences/shared_preferences.dart';

/// 新使用者「免費試用」提示（2026-12，v34）：一生只跳一次。
///
/// 原本付費牆只在聽完免費 1/3、★ 滿 30、實用英文每天 5 句用完時出現，
/// 多數人一週內就離開、看不到年繳 7 天免費試用。改成：
/// - 第一次「真的聽過」（一次播放至少念完 [minWords] 個字，或聽了 [minListen]）
///   之後記下 [_kTasted]；
/// - 使用者自己在前景按停（或鎖屏暫停後回到首頁再按停）時，免費版、還沒跳過
///   → 首頁跳一次底部提示，跳出當下記下 [_kShown]，之後永不再跳。
/// 不在首次介紹畫面、插頁廣告或免費額度提示上面疊加（由首頁檢查畫面狀態）。
class OnboardTrialPrompt {
  OnboardTrialPrompt._();

  static const minWords = 3;
  static const minListen = Duration(minutes: 1);

  static const _kTasted = 'onboard_trial_tasted_v1';
  static const _kShown = 'onboard_trial_shown_v1';

  /// 純函式：這次播放算不算「真的聽過」。
  static bool qualifies({required int words, required Duration listened}) =>
      words >= minWords || listened >= minListen;

  /// 純函式：該不該跳提示。
  static bool due(
          {required bool isPremium,
          required bool tasted,
          required bool shown}) =>
      !isPremium && tasted && !shown;

  /// 一次播放結束時呼叫：夠格就記下「已聽過」（只記，不跳）。
  static Future<void> recordSession(
      {required int words, required Duration listened}) async {
    if (!qualifies(words: words, listened: listened)) return;
    try {
      final p = await SharedPreferences.getInstance();
      if (p.getBool(_kTasted) ?? false) return;
      await p.setBool(_kTasted, true);
    } catch (_) {}
  }

  /// 現在是否該跳（不記錄）。
  static Future<bool> isDue({required bool isPremium}) async {
    if (isPremium) return false;
    try {
      final p = await SharedPreferences.getInstance();
      return due(
          isPremium: isPremium,
          tasted: p.getBool(_kTasted) ?? false,
          shown: p.getBool(_kShown) ?? false);
    } catch (_) {
      return false;
    }
  }

  /// 真的要跳出時呼叫：還該跳就記下「已跳過」並回傳 true；否則 false。
  static Future<bool> take({required bool isPremium}) async {
    if (!await isDue(isPremium: isPremium)) return false;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setBool(_kShown, true);
      return true;
    } catch (_) {
      return false;
    }
  }
}
