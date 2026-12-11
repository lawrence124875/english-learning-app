import 'package:english_learning_app/data/sources/review_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('due：次數、天數、間隔都要到', () {
    expect(ReviewService.due(positives: 3, usedDays: 5, daysSinceLast: null), isFalse);
    expect(ReviewService.due(positives: 9, usedDays: 1, daysSinceLast: null), isFalse);
    expect(ReviewService.due(positives: 4, usedDays: 2, daysSinceLast: null), isTrue);
    expect(ReviewService.due(positives: 4, usedDays: 2, daysSinceLast: 119), isFalse);
  });

  test('首日不請求；隔天累積夠才請求一次，之後 120 天內不再請求', () async {
    SharedPreferences.setMockInitialValues({});
    var now = DateTime(2026, 12, 1, 10);
    for (var i = 0; i < 6; i++) {
      await ReviewService.recordPositive(now: now);
    }
    expect(await ReviewService.takeIfDue(now: now), isFalse);

    now = now.add(const Duration(days: 1));
    await ReviewService.recordPositive(now: now);
    expect(await ReviewService.takeIfDue(now: now), isTrue);
    expect(await ReviewService.takeIfDue(now: now), isFalse);

    for (var d = 0; d < 10; d++) {
      now = now.add(const Duration(days: 1));
      await ReviewService.recordPositive(now: now);
    }
    expect(await ReviewService.takeIfDue(now: now), isFalse);

    now = now.add(const Duration(days: 120));
    expect(await ReviewService.takeIfDue(now: now), isTrue);
  });
}
