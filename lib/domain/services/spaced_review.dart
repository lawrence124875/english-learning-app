import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'free_tier.dart';

/// v40 智慧複習（間隔重複，Leitner 盒子）。
///
/// - 聽過的字（`stats_all_learned_v1`，只讀）與 ★ 不熟悉的字會被排進複習；
///   每天最多新加入 [SpacedReview.newPerDay] 個（★ 優先）。
/// - 記得 → 間隔拉長（1、2、4、7、15、30、60、120 天）；忘了 → 明天再來。
/// - 複習紀錄存在新的 key [cardsKey]／[dailyKey]，不動既有的「不熟悉」與統計紀錄。
/// - 免費每天可評 [FreeTierRules.reviewDailyFree] 個，訂閱不限。
class SpacedReview {
  static const cardsKey = 'srs_cards_v1';
  static const dailyKey = 'srs_daily_v1';
  static const learnedKey = 'stats_all_learned_v1';
  static const intervals = [1, 2, 4, 7, 15, 30, 60, 120];
  static const newPerDay = 10;

  /// 以本機日期算的「第幾天」（跟時區、夏令時間無關）。
  static int dayNumber(DateTime now) =>
      DateTime.utc(now.year, now.month, now.day).millisecondsSinceEpoch ~/
      Duration.millisecondsPerDay;
}

class ReviewCard {
  final String key; // datasetId:index
  final int box;
  final int due; // dayNumber
  final int reps;
  final int lapses;
  const ReviewCard(this.key,
      {this.box = 0, required this.due, this.reps = 0, this.lapses = 0});

  String get datasetId => key.substring(0, key.lastIndexOf(':'));
  int get index => int.parse(key.substring(key.lastIndexOf(':') + 1));

  /// 記得：下次 = 今天 + intervals[box]，盒子往上一格。
  ReviewCard remembered(int today) {
    final b = box.clamp(0, SpacedReview.intervals.length - 1);
    return ReviewCard(key,
        box: (b + 1).clamp(0, SpacedReview.intervals.length - 1),
        due: today + SpacedReview.intervals[b],
        reps: reps + 1,
        lapses: lapses);
  }

  /// 忘了：回到第一格，明天再複習。
  ReviewCard forgot(int today) =>
      ReviewCard(key, box: 0, due: today + 1, reps: reps + 1, lapses: lapses + 1);

  List<int> toJson() => [box, due, reps, lapses];

  static ReviewCard? fromJson(String key, Object? v) {
    if (v is! List || v.length < 2) return null;
    int at(int i) => i < v.length && v[i] is int ? v[i] as int : 0;
    return ReviewCard(key, box: at(0), due: at(1), reps: at(2), lapses: at(3));
  }

  /// 下次複習還有幾天（記得之後顯示用）。
  int daysUntilDue(int today) => due - today;
}

/// 當天的複習量（換日歸零）。
class ReviewDaily {
  final int day;
  final int reviewed;
  final int introduced;
  const ReviewDaily(this.day, {this.reviewed = 0, this.introduced = 0});

  ReviewDaily forDay(int today) => day == today ? this : ReviewDaily(today);

  Map<String, int> toJson() =>
      {'d': day, 'r': reviewed, 'n': introduced};

  static ReviewDaily fromJsonString(String? raw, int today) {
    try {
      final m = jsonDecode(raw ?? '') as Map<String, dynamic>;
      return ReviewDaily(m['d'] as int,
              reviewed: m['r'] as int? ?? 0, introduced: m['n'] as int? ?? 0)
          .forDay(today);
    } catch (_) {
      return ReviewDaily(today);
    }
  }
}

/// 今天的複習清單（純計算，畫面與測試共用）。
class ReviewPlan {
  final List<ReviewCard> due;
  final List<String> fresh; // 今天新加入的 key
  const ReviewPlan(this.due, this.fresh);
  int get total => due.length + fresh.length;
  List<String> get keys => [...due.map((c) => c.key), ...fresh];

  /// [isAvailable]：這個字現在還存在、且在免費範圍內（訂閱＝整份）。
  /// [starred]：★ 的 key（新字優先排它們）。[learned]：聽過的 key（照聽的順序）。
  static ReviewPlan build({
    required Map<String, ReviewCard> cards,
    required List<String> starred,
    required List<String> learned,
    required bool Function(String key) isAvailable,
    required int today,
    required int newAllowance,
  }) {
    final due = cards.values
        .where((c) => c.due <= today && isAvailable(c.key))
        .toList()
      ..sort((a, b) {
        final d = a.due.compareTo(b.due);
        return d != 0 ? d : a.box.compareTo(b.box);
      });
    final fresh = <String>[];
    if (newAllowance > 0) {
      for (final k in [...starred, ...learned]) {
        if (fresh.length >= newAllowance) break;
        if (cards.containsKey(k) || fresh.contains(k) || !isAvailable(k)) {
          continue;
        }
        fresh.add(k);
      }
    }
    return ReviewPlan(due, fresh);
  }
}

/// 讀寫 SharedPreferences 的部分。
class ReviewStore {
  final int Function() today;
  ReviewStore({int Function()? today})
      : today = today ?? (() => SpacedReview.dayNumber(DateTime.now()));

  Map<String, ReviewCard> cards = {};
  ReviewDaily daily = const ReviewDaily(0);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    cards = {};
    try {
      final m = jsonDecode(prefs.getString(SpacedReview.cardsKey) ?? '{}')
          as Map<String, dynamic>;
      m.forEach((k, v) {
        final c = ReviewCard.fromJson(k, v);
        if (c != null) cards[k] = c;
      });
    } catch (_) {}
    daily = ReviewDaily.fromJsonString(
        prefs.getString(SpacedReview.dailyKey), today());
  }

  Future<List<String>> learnedKeys() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getStringList(SpacedReview.learnedKey) ?? const [];
  }

  Future<void> _save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(SpacedReview.cardsKey,
        jsonEncode({for (final c in cards.values) c.key: c.toJson()}));
    await prefs.setString(SpacedReview.dailyKey, jsonEncode(daily.toJson()));
  }

  /// 免費版今天還能評幾個（訂閱回傳 null＝不限）。
  int? remainingToday({required bool premium}) => premium
      ? null
      : (FreeTierRules.reviewDailyFree - daily.forDay(today()).reviewed)
          .clamp(0, 1 << 30);

  int get newAllowance =>
      (SpacedReview.newPerDay - daily.forDay(today()).introduced)
          .clamp(0, SpacedReview.newPerDay);

  /// 評分一張卡。[counted] = false：同一輪裡重來的卡，不再算進今天的額度。
  Future<ReviewCard> grade(String key, bool remembered,
      {bool counted = true}) async {
    final t = today();
    var d = daily.forDay(t);
    final existing = cards[key];
    final card = existing ?? ReviewCard(key, due: t);
    final next = remembered ? card.remembered(t) : card.forgot(t);
    cards[key] = next;
    if (counted) {
      d = ReviewDaily(t,
          reviewed: d.reviewed + 1,
          introduced: d.introduced + (existing == null ? 1 : 0));
    }
    daily = d;
    await _save();
    return next;
  }

  /// 測驗答錯：排進明天的複習（已在複習中就退回第一格）。
  Future<void> markWeak(String key) async {
    final t = today();
    final existing = cards[key];
    cards[key] = existing == null
        ? ReviewCard(key, due: t + 1)
        : ReviewCard(key,
            box: 0,
            due: existing.due < t + 1 ? existing.due : t + 1,
            reps: existing.reps,
            lapses: existing.lapses + 1);
    await _save();
  }
}
