import 'package:flutter_test/flutter_test.dart';
import 'package:english_learning_app/domain/models/word_item.dart';
import 'package:english_learning_app/domain/services/learning_backup.dart';

WordDataset ds(String id, int n, {bool builtIn = true, List<int>? order}) {
  final idx = order ?? List.generate(n, (i) => i);
  return WordDataset(
    id: id,
    name: id,
    shortName: id,
    builtIn: builtIn,
    items: [
      for (final i in idx)
        WordItem(id: '${id}_$i', word: 'word$i', translations: {'zh-TW': '字$i'})
    ],
  );
}

void main() {
  final ngsl = ds('ngsl', 2809);
  final spoken = ds('spoken', 720);
  final custom = ds('my', 50, builtIn: false);
  final now = DateTime(2026, 12, 30, 20, 5);

  Map<String, Object?> roundTrip(Map<String, Object?> m) =>
      LearningBackup.decode(LearningBackup.encode(m));

  test('2,205+ ★ export then import into an empty phone: same count and words', () {
    final starred = {
      'ngsl': {for (var i = 0; i < 2000; i++) i},
      'spoken': {for (var i = 0; i < 205; i++) i * 3},
      'my': {1, 2, 3},
    };
    final learned = [for (var i = 0; i < 2500; i++) 'ngsl:$i'];
    final data = roundTrip(LearningBackup.build(
      datasets: [ngsl, spoken, custom],
      starred: starred,
      learnedKeys: learned,
      review: {'ngsl:5': [2, 20000, 3, 1]},
      progress: {'ngsl': const DatasetPlaybackJson([3, 2, 1], 1, 4)},
      settings: {'speechRate': 0.4, 'shareUsage': true},
      streakDays: 5,
      streakLast: '2026-12-30',
      now: now,
    ));
    final c = LearningBackup.countsOf(data);
    expect(c.starred, 2208);
    expect(c.learned, 2500);
    expect(c.review, 1);
    expect(c.customDatasets, 1);
    expect((data['settings'] as Map).containsKey('shareUsage'), isFalse);

    // 新手機：自訂教材還沒有
    final missing = LearningBackup.missingCustomDatasets(data, ['ngsl', 'spoken']);
    expect(missing.single.id, 'my');
    expect(missing.single.items.length, 50);
    final plan = LearningBackup.plan(data,
        datasets: [ngsl, spoken, ...missing],
        starred: {},
        learnedKeys: {},
        reviewKeys: {},
        progressDatasets: {});
    expect(plan.starredCount, 2208);
    expect(plan.starred['ngsl'], starred['ngsl']);
    expect(plan.starred['spoken'], starred['spoken']);
    expect(plan.starred['my'], {1, 2, 3});
    expect(plan.learned.toSet(), learned.toSet());
    expect(plan.review['ngsl:5'], [2, 20000, 3, 1]);
    expect(plan.progress['ngsl']!.playlist, [3, 2, 1]);
    expect(plan.progress['ngsl']!.currentStep, 1);
    expect(plan.streakDays, 5);
    expect(plan.skipped, 0);
  });

  test('word list reordered: restored by word id, not position', () {
    final data = roundTrip(LearningBackup.build(
      datasets: [ngsl],
      starred: {'ngsl': {0, 10, 2808}},
      learnedKeys: const [],
      review: const {},
      progress: const {},
      now: now,
    ));
    final reversed = ds('ngsl', 2809, order: List.generate(2809, (i) => 2808 - i));
    final plan = LearningBackup.plan(data,
        datasets: [reversed],
        starred: {},
        learnedKeys: {},
        reviewKeys: {},
        progressDatasets: {});
    final words = plan.starred['ngsl']!.map((i) => reversed.items[i].word).toSet();
    expect(words, {'word0', 'word10', 'word2808'});
  });

  test('id gone: falls back to the word text; unknown words are skipped', () {
    final data = {
      'format': LearningBackup.format,
      'version': 1,
      'starred': {
        'ngsl': [
          ['old_id', 'WORD7'],
          ['nope', 'zzz'],
        ],
        'deleted_list': [
          ['x', 'y'],
        ],
      },
    };
    final plan = LearningBackup.plan(data,
        datasets: [ngsl],
        starred: {},
        learnedKeys: {},
        reviewKeys: {},
        progressDatasets: {});
    expect(plan.starred['ngsl'], {7});
    expect(plan.skipped, 2);
  });

  test('only adds missing records, never removes existing ones', () {
    final data = roundTrip(LearningBackup.build(
      datasets: [ngsl],
      starred: {'ngsl': {1, 2, 3}},
      learnedKeys: ['ngsl:1', 'ngsl:2'],
      review: {'ngsl:1': [5, 1, 1, 0], 'ngsl:2': [0, 1, 0, 0]},
      progress: {'ngsl': const DatasetPlaybackJson([9], 0, 1)},
      now: now,
    ));
    final plan = LearningBackup.plan(data,
        datasets: [ngsl],
        starred: {'ngsl': {3, 100}},
        learnedKeys: {'ngsl:2'},
        reviewKeys: {'ngsl:1'},
        progressDatasets: {'ngsl'});
    expect(plan.starred['ngsl'], {1, 2});
    expect(plan.learned, ['ngsl:1']);
    expect(plan.review.keys, ['ngsl:2']);
    expect(plan.progress, isEmpty);
  });

  test('free tier: ★ capped by room, rest counted', () {
    final data = roundTrip(LearningBackup.build(
      datasets: [ngsl],
      starred: {'ngsl': {for (var i = 0; i < 100; i++) i}},
      learnedKeys: const [],
      review: const {},
      progress: const {},
      now: now,
    ));
    final plan = LearningBackup.plan(data,
        datasets: [ngsl],
        starred: {'ngsl': {500}},
        learnedKeys: {},
        reviewKeys: {},
        progressDatasets: {},
        starRoom: 29);
    expect(plan.starredCount, 29);
    expect(plan.starLimited, 71);
  });

  test('backup has no free-tier or subscription data', () {
    final data = LearningBackup.build(
      datasets: [ngsl],
      starred: {'ngsl': {1}},
      learnedKeys: const [],
      review: const {},
      progress: const {},
      now: now,
    );
    final text = LearningBackup.encode(data);
    for (final k in ['free_ad_unlock', 'free_daily', 'premium', 'legacy']) {
      expect(text.contains(k), isFalse, reason: k);
    }
  });

  test('rejects other files', () {
    expect(() => LearningBackup.decode('{"a":1}'), throwsFormatException);
    expect(() => LearningBackup.decode('{"format":"lclab-learning-backup","version":99}'),
        throwsFormatException);
    expect(() => LearningBackup.decode('not json'), throwsFormatException);
  });

  test('file name', () {
    expect(LearningBackup.fileName(now), 'english_cruise_backup_20261230_2005.json');
  });
}
