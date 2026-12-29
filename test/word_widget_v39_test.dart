import 'package:english_learning_app/data/repositories/stats_repository.dart';
import 'package:english_learning_app/data/sources/word_widget_service.dart';
import 'package:english_learning_app/domain/models/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('widgetHideMeaning 預設關、JSON 來回保留', () {
    expect(const PlaybackSettings().widgetHideMeaning, isFalse);
    final s = const PlaybackSettings().copyWith(widgetHideMeaning: true);
    expect(PlaybackSettings.fromJson(s.toJson()).widgetHideMeaning, isTrue);
    expect(PlaybackSettings.fromJson(const {}).widgetHideMeaning, isFalse);
  });

  test('WidgetWord JSON 帶教材 id 與 index', () {
    const w = WidgetWord(
        word: 'cruise',
        meaning: '巡航',
        wordLocale: 'en-US',
        datasetId: 'ngsl',
        index: 7);
    expect(w.toJson(),
        {'w': 'cruise', 'm': '巡航', 'l': 'en-US', 'd': 'ngsl', 'i': 7});
  });

  test('WidgetStarOp.parse：依 seq 排序、壞資料略過', () {
    final ops = WidgetStarOp.parse(
        '[{"d":"a","i":2,"a":0,"q":20},{"d":"a","i":1,"a":1,"q":10},'
        '{"x":1},{"d":"a","i":"bad","a":1,"q":5}]');
    expect(ops.map((o) => o.seq), [10, 20]);
    expect(ops.first.add, isTrue);
    expect(ops.last.add, isFalse);
    expect(WidgetStarOp.parse('not json'), isEmpty);
    expect(WidgetStarOp.parse(null), isEmpty);
  });

  group('連續學習天數', () {
    final d = DateTime(2026, 12, 29, 10);
    test('同一天不重複加', () {
      expect(StatsRepository.nextStreak(3, '2026-12-29', d), (3, '2026-12-29'));
    });
    test('昨天有學 +1、跨月也算', () {
      expect(StatsRepository.nextStreak(3, '2026-12-28', d), (4, '2026-12-29'));
      expect(StatsRepository.nextStreak(1, '2026-11-30', DateTime(2026, 12, 1)),
          (2, '2026-12-01'));
    });
    test('中斷或第一次從 1 開始', () {
      expect(StatsRepository.nextStreak(9, '2026-12-20', d), (1, '2026-12-29'));
      expect(StatsRepository.nextStreak(0, null, d), (1, '2026-12-29'));
    });
    test('顯示：今天或昨天才算，否則 0', () {
      const s = LearningStats(streakDays: 5, streakLast: '2026-12-28');
      expect(s.currentStreak(d), 5);
      expect(s.currentStreak(DateTime(2026, 12, 31)), 0);
      expect(const LearningStats().currentStreak(d), 0);
    });
  });
}
