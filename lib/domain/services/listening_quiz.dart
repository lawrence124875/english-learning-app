import 'dart:math';

/// v40 聽力小測驗：聽發音，從 4 個選項選出意思（沒有翻譯時改選單字）。
class QuizQuestion {
  final int index; // 教材裡的 index
  final List<int> options; // 4 個 index（含正解），已打亂
  const QuizQuestion(this.index, this.options);
}

class ListeningQuiz {
  static const questionCount = 10;
  static const optionCount = 4;

  /// 從 [pool]（可出題的 index，例如免費範圍內）出題；[labelOf] 是選項顯示的文字，
  /// 相同文字的字不會同時當選項。[preferFirst]（★、聽過的字）優先出題。
  /// 可用的字不足 [optionCount] 個不同選項時回傳空清單。
  static List<QuizQuestion> build({
    required List<int> pool,
    required String Function(int index) labelOf,
    List<int> preferFirst = const [],
    Random? random,
    int count = questionCount,
  }) {
    final rnd = random ?? Random();
    final usable = pool.where((i) => labelOf(i).trim().isNotEmpty).toList();
    final labels = {for (final i in usable) labelOf(i).trim().toLowerCase()};
    if (labels.length < optionCount) return const [];

    final usableSet = usable.toSet();
    final preferred = preferFirst.where(usableSet.contains).toSet().toList()
      ..shuffle(rnd);
    final rest = usable.where((i) => !preferred.contains(i)).toList()
      ..shuffle(rnd);
    // 一半來自 ★／聽過的字，其他隨機，避免每次都一樣。
    final half = (count / 2).ceil();
    final picks = <int>[...preferred.take(half)];
    for (final i in [...rest, ...preferred.skip(half)]) {
      if (picks.length >= count) break;
      if (!picks.contains(i)) picks.add(i);
    }
    picks.shuffle(rnd);

    return [
      for (final answer in picks)
        QuizQuestion(answer, _options(answer, usable, labelOf, rnd)),
    ];
  }

  static List<int> _options(
      int answer, List<int> usable, String Function(int) labelOf, Random rnd) {
    final used = {labelOf(answer).trim().toLowerCase()};
    final opts = [answer];
    final shuffled = List<int>.from(usable)..shuffle(rnd);
    for (final i in shuffled) {
      if (opts.length >= optionCount) break;
      final l = labelOf(i).trim().toLowerCase();
      if (used.add(l)) opts.add(i);
    }
    opts.shuffle(rnd);
    return opts;
  }
}
