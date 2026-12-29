import 'dart:math';

import 'package:flutter_test/flutter_test.dart';
import 'package:english_learning_app/domain/models/word_item.dart';
import 'package:english_learning_app/domain/services/listening_quiz.dart';
import 'package:english_learning_app/domain/services/spaced_review.dart';
import 'package:english_learning_app/domain/services/word_search.dart';
import 'package:shared_preferences/shared_preferences.dart';

WordItem w(String id, String word, Map<String, String> m) =>
    WordItem(id: id, word: word, translations: m);

void main() {
  group('WordSearch', () {
    final ds = WordDataset(id: 'a', name: 'A', shortName: 'A', builtIn: true, items: [
      w('1', 'apple', {'zh-TW': '蘋果', 'ja': 'リンゴ', 'vi': 'quả táo', 'ar': 'تُفَّاحَة', 'fr': 'pomme', 'tr': 'elma'}),
      w('2', 'café', {'zh-TW': '咖啡館', 'de': 'Café', 'th': 'ร้านกาแฟ', 'pl': 'kawiarnia'}),
      w('3', 'apply', {'zh-TW': '申請；應用', 'es': 'solicitar', 'ko': '신청하다'}),
      w('4', 'Istanbul', {'tr': 'İstanbul'}),
    ]);
    List<String> find(String q, String locale) => WordSearch.search([ds], q,
            meaningOf: (d, i) => i.translations[locale] ?? '')
        .map((h) => h.item.word)
        .toList();

    test('English: prefix, case-insensitive, exact first', () {
      expect(find('APPL', 'zh-TW'), ['apple', 'apply']);
      expect(find('apply', 'zh-TW').first, 'apply');
    });
    test('accents folded both ways', () {
      expect(find('cafe', 'zh-TW'), ['café']);
      expect(find('qua tao', 'vi'), ['apple']);
      expect(find('istanbul', 'tr'), ['Istanbul']);
    });
    test('CJK / Thai / Korean partial match', () {
      expect(find('蘋', 'zh-TW'), ['apple']);
      expect(find('應用', 'zh-TW'), ['apply']);
      expect(find('りんご', 'ja'), ['apple']); // hiragana finds katakana
      expect(find('กาแฟ', 'th'), ['café']);
      expect(find('신청', 'ko'), ['apply']);
    });
    test('Arabic ignores harakat', () {
      expect(find('تفاحة', 'ar'), ['apple']);
    });
    test('empty query returns nothing', () {
      expect(find('  ', 'zh-TW'), isEmpty);
    });
    test('duplicate word keeps preferred (unlocked) dataset', () {
      final b = WordDataset(id: 'b', name: 'B', shortName: 'B', items: [
        w('x', 'apple', {'zh-TW': '蘋果'})
      ]);
      final hits = WordSearch.search([ds, b], 'apple',
          meaningOf: (d, i) => '', preferred: (d, i) => d.id == 'b');
      expect(hits.single.dataset.id, 'b');
    });
  });

  group('SpacedReview', () {
    test('remembered grows interval, forgot resets to tomorrow', () {
      var c = const ReviewCard('a:1', due: 100);
      c = c.remembered(100);
      expect([c.box, c.due], [1, 101]);
      c = c.remembered(101);
      expect([c.box, c.due], [2, 103]);
      c = c.forgot(103);
      expect([c.box, c.due, c.lapses], [0, 104, 1]);
    });
    test('plan: due cards + new (starred first), respects availability', () {
      final plan = ReviewPlan.build(
        cards: {
          'a:1': const ReviewCard('a:1', due: 9),
          'a:2': const ReviewCard('a:2', due: 11),
          'a:9': const ReviewCard('a:9', due: 5),
        },
        starred: ['a:5'],
        learned: ['a:1', 'a:3', 'a:4', 'a:99'],
        isAvailable: (k) => k != 'a:9' && k != 'a:99',
        today: 10,
        newAllowance: 2,
      );
      expect(plan.keys, ['a:1', 'a:5', 'a:3']);
    });
    test('store: free daily limit counts only first grading', () async {
      SharedPreferences.setMockInitialValues({
        'starred_v1_a': ['1'],
        'stats_all_learned_v1': ['a:1'],
      });
      final store = ReviewStore(today: () => 50);
      await store.load();
      expect(store.remainingToday(premium: false), 10);
      expect(store.remainingToday(premium: true), isNull);
      await store.grade('a:1', false);
      await store.grade('a:1', true, counted: false);
      expect(store.remainingToday(premium: false), 9);
      final prefs = await SharedPreferences.getInstance();
      // existing records untouched
      expect(prefs.getStringList('starred_v1_a'), ['1']);
      expect(prefs.getStringList('stats_all_learned_v1'), ['a:1']);
      final again = ReviewStore(today: () => 50);
      await again.load();
      expect(again.cards['a:1']!.reps, 2);
      final tomorrow = ReviewStore(today: () => 51);
      await tomorrow.load();
      expect(tomorrow.remainingToday(premium: false), 10);
    });
  });

  group('ListeningQuiz', () {
    test('10 questions, 4 distinct options incl. answer', () {
      final labels = List<String>.generate(30, (i) => 'm$i');
      final qs = ListeningQuiz.build(
          pool: List.generate(30, (i) => i),
          labelOf: (i) => labels[i],
          preferFirst: [3, 4],
          random: Random(1));
      expect(qs.length, 10);
      for (final q in qs) {
        expect(q.options.length, 4);
        expect(q.options, contains(q.index));
        expect(q.options.map((o) => labels[o]).toSet().length, 4);
      }
      expect(qs.map((q) => q.index), containsAll([3, 4]));
    });
    test('too few distinct labels -> empty', () {
      expect(
          ListeningQuiz.build(pool: [0, 1, 2], labelOf: (i) => 'x$i'), isEmpty);
    });
  });
}
