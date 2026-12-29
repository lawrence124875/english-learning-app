import 'dart:convert';

/// 免費版規則（2026-10-28 定案，v24 起）。數字集中在這裡，畫面與測試共用。
class FreeTierRules {
  /// 單字教材：免費版最多開到前 1/3（2026-12-21 起要看廣告逐步開到這裡）。
  static const unlockFraction = 1 / 3;

  /// 一開始免費開放的數量（2026-12-21 Lawrence 定案：先開 20 個）。
  static const freeStartCount = 20;

  /// 每看一次獎勵廣告多開的數量（累積保留、不限次，開到前 1/3 為止）。
  static const rewardedUnlockAmount = 20;

  /// 舊版（v24–0.5.3）每日 3 次、當天有效的上限；只剩 [FreeDailyState] 相容用，畫面已不使用。
  static const rewardedDailyLimit = 3;

  /// 不熟悉單字庫：所有教材合計上限。
  static const starredLimit = 30;

  /// v40 智慧複習：免費版每天可複習幾個字（訂閱不限）。
  /// 暫定值，待 Lawrence 確認（2026-12-29）。
  static const reviewDailyFree = 10;

  /// V2 實用英文：每天最多幾句。
  static const peDailySentences = 5;
}

/// 本機日期字串（yyyy-mm-dd），當作「當天」的判斷依據。
String freeTierDayKey(DateTime now) =>
    '${now.year.toString().padLeft(4, '0')}-'
    '${now.month.toString().padLeft(2, '0')}-'
    '${now.day.toString().padLeft(2, '0')}';

/// 免費版「當天」的額度紀錄：獎勵廣告次數與各教材額外解鎖量、
/// 今天已使用的 V2 句子。存在 SharedPreferences，重開 App 仍保留；
/// 日期一換就全部歸零、不累積。
class FreeDailyState {
  final String day;
  final int rewardedUses;
  final Map<String, int> extraUnlocked;
  final Set<String> peSentenceIds;

  const FreeDailyState({
    required this.day,
    this.rewardedUses = 0,
    this.extraUnlocked = const {},
    this.peSentenceIds = const {},
  });

  static const prefsKey = 'free_daily_v1';

  /// 若紀錄不是 [today] 的，回傳全新的一天。
  FreeDailyState forDay(String today) =>
      day == today ? this : FreeDailyState(day: today);

  int get rewardedLeft =>
      (FreeTierRules.rewardedDailyLimit - rewardedUses).clamp(0, 1 << 30);

  bool get canUseRewarded => rewardedLeft > 0;

  /// 用掉一次獎勵廣告，[datasetId] 多開 20 個。已達上限時回傳 null。
  FreeDailyState? withRewardedUnlock(String datasetId) {
    if (!canUseRewarded) return null;
    return FreeDailyState(
      day: day,
      rewardedUses: rewardedUses + 1,
      extraUnlocked: {
        ...extraUnlocked,
        datasetId:
            (extraUnlocked[datasetId] ?? 0) + FreeTierRules.rewardedUnlockAmount,
      },
      peSentenceIds: peSentenceIds,
    );
  }

  /// 今天還能不能開這一句（已開過的句子重看不另計）。
  bool canUsePeSentence(String id) =>
      peSentenceIds.contains(id) ||
      peSentenceIds.length < FreeTierRules.peDailySentences;

  FreeDailyState withPeSentence(String id) => peSentenceIds.contains(id)
      ? this
      : FreeDailyState(
          day: day,
          rewardedUses: rewardedUses,
          extraUnlocked: extraUnlocked,
          peSentenceIds: {...peSentenceIds, id},
        );

  String toJsonString() => jsonEncode({
        'day': day,
        'rewardedUses': rewardedUses,
        'extra': extraUnlocked,
        'pe': peSentenceIds.toList(),
      });

  /// 解析失敗（舊格式、損毀）時當成全新的一天，絕不丟例外。
  static FreeDailyState fromJsonString(String? raw, String today) {
    if (raw == null) return FreeDailyState(day: today);
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return FreeDailyState(
        day: m['day'] as String,
        rewardedUses: (m['rewardedUses'] as num).toInt(),
        extraUnlocked: (m['extra'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toInt())),
        peSentenceIds: (m['pe'] as List).cast<String>().toSet(),
      ).forDay(today);
    } catch (_) {
      return FreeDailyState(day: today);
    }
  }
}

/// 看廣告累積解鎖（2026-12-21 起，Lawrence 定案）：
/// - 每份教材一開始開 [FreeTierRules.freeStartCount] 個；
/// - 每看一次獎勵廣告多開 20 個，不限次、不分日、不歸零；
/// - 最多開到前 1/3，之後只能訂閱。
/// 舊使用者（改版前已聽過單字）保留原本的前 1/3，不收回。
class AdUnlocks {
  final Map<String, int> extra;
  final bool legacyFullFree;

  const AdUnlocks({this.extra = const {}, this.legacyFullFree = false});

  static const prefsKey = 'free_ad_unlock_v1';

  /// 免費版上限：前 1/3。
  static int capFor(int total) =>
      (total * FreeTierRules.unlockFraction).floor();

  int unlockedFor(String datasetId, int total) {
    final cap = capFor(total);
    if (legacyFullFree) return cap;
    return (FreeTierRules.freeStartCount + (extra[datasetId] ?? 0))
        .clamp(0, cap);
  }

  bool canUnlockMore(String datasetId, int total) =>
      unlockedFor(datasetId, total) < capFor(total);

  AdUnlocks withUnlock(String datasetId) => AdUnlocks(
        extra: {
          ...extra,
          datasetId:
              (extra[datasetId] ?? 0) + FreeTierRules.rewardedUnlockAmount,
        },
        legacyFullFree: legacyFullFree,
      );

  String toJsonString() =>
      jsonEncode({'extra': extra, 'legacy': legacyFullFree});

  /// 解析失敗時回傳 null（呼叫端當成第一次）。
  static AdUnlocks? fromJsonString(String? raw) {
    if (raw == null) return null;
    try {
      final m = jsonDecode(raw) as Map<String, dynamic>;
      return AdUnlocks(
        extra: (m['extra'] as Map<String, dynamic>)
            .map((k, v) => MapEntry(k, (v as num).toInt())),
        legacyFullFree: m['legacy'] as bool? ?? false,
      );
    } catch (_) {
      return null;
    }
  }
}

/// 加星號的結果：已加入、已移除，或免費版已滿 30 個而沒加入。
enum StarToggleResult { added, removed, limitReached }
