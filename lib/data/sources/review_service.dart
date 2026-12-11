import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:in_app_review/in_app_review.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// App 內評分邀請（Google Play In-App Review，2026-12）。
///
/// - 只數「完成學習」的正向操作：整輪聽完（[recordPositive]）、標記不熟的字。
/// - 首次使用不打斷：累積 [minPositive] 次、分布在 [minDays] 個不同天才請求。
/// - 請求時機在使用者自己停下播放時（[maybeAsk]），且 App 在前景；
///   不在每輪播完時請求，避免和免費版插頁廣告疊在一起。
/// - 每次請求後間隔 [cooldownDays] 天並重新累積。沒有任何評分獎勵（Play 政策）。
/// - 只在 Android 的 Play 版（iOS、除錯版、私人版 FORCE_PREMIUM 不請求）；Google 自己控制顯示頻率。
class ReviewService {
  ReviewService._();

  static const minPositive = 4;
  static const minDays = 2;
  static const cooldownDays = 120;

  static const _kPositives = 'review_positives_v1';
  static const _kDays = 'review_days_v1';
  static const _kLast = 'review_last_v1';
  static const _personal = bool.fromEnvironment('FORCE_PREMIUM', defaultValue: false);

  /// 純函式，可測試：是否該請求評分。
  static bool due({required int positives, required int usedDays, required int? daysSinceLast}) =>
      positives >= minPositive && usedDays >= minDays && (daysSinceLast == null || daysSinceLast >= cooldownDays);

  static String _day(DateTime t) => '${t.year}-${t.month}-${t.day}';

  /// 記一次正向操作（不請求）。
  static Future<void> recordPositive({DateTime? now}) async {
    try {
      final p = await SharedPreferences.getInstance();
      final t = now ?? DateTime.now();
      final days = p.getStringList(_kDays) ?? <String>[];
      if (!days.contains(_day(t))) {
        days.add(_day(t));
        await p.setStringList(_kDays, days.length > 30 ? days.sublist(days.length - 30) : days);
      }
      await p.setInt(_kPositives, (p.getInt(_kPositives) ?? 0) + 1);
    } catch (_) {}
  }

  /// 條件到了就記下已請求並回傳 true（重設次數與天數）；可測試，不碰 Play。
  static Future<bool> takeIfDue({DateTime? now}) async {
    final p = await SharedPreferences.getInstance();
    final t = now ?? DateTime.now();
    final last = p.getInt(_kLast);
    final ok = due(
      positives: p.getInt(_kPositives) ?? 0,
      usedDays: (p.getStringList(_kDays) ?? const []).length,
      daysSinceLast: last == null ? null : t.difference(DateTime.fromMillisecondsSinceEpoch(last)).inDays,
    );
    if (!ok) return false;
    await p.setInt(_kLast, t.millisecondsSinceEpoch);
    await p.setInt(_kPositives, 0);
    await p.setStringList(_kDays, <String>[]);
    return true;
  }

  /// 使用者停下播放時呼叫：App 在前景且條件到了才請求一次。
  static Future<void> maybeAsk() async {
    if (!Platform.isAndroid || kDebugMode || _personal) return;
    if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) return;
    try {
      final r = InAppReview.instance;
      if (!await r.isAvailable()) return;
      if (!await takeIfDue()) return;
      await r.requestReview();
    } catch (e) {
      debugPrint('評分請求失敗（不影響 App）：$e');
    }
  }
}
