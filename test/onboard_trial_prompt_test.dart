import 'package:english_learning_app/data/sources/onboard_trial_prompt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('qualifies：念完 3 個字或聽滿 1 分鐘才算聽過', () {
    expect(OnboardTrialPrompt.qualifies(words: 2, listened: const Duration(seconds: 59)), isFalse);
    expect(OnboardTrialPrompt.qualifies(words: 3, listened: Duration.zero), isTrue);
    expect(OnboardTrialPrompt.qualifies(words: 0, listened: const Duration(minutes: 1)), isTrue);
  });

  test('due：免費版、聽過、還沒跳過', () {
    expect(OnboardTrialPrompt.due(isPremium: false, tasted: true, shown: false), isTrue);
    expect(OnboardTrialPrompt.due(isPremium: true, tasted: true, shown: false), isFalse);
    expect(OnboardTrialPrompt.due(isPremium: false, tasted: false, shown: false), isFalse);
    expect(OnboardTrialPrompt.due(isPremium: false, tasted: true, shown: true), isFalse);
  });

  test('太短的播放不觸發；聽過之後按停才跳，而且一生只跳一次', () async {
    SharedPreferences.setMockInitialValues({});
    await OnboardTrialPrompt.recordSession(words: 1, listened: const Duration(seconds: 10));
    expect(await OnboardTrialPrompt.isDue(isPremium: false), isFalse);
    expect(await OnboardTrialPrompt.take(isPremium: false), isFalse);

    await OnboardTrialPrompt.recordSession(words: 5, listened: const Duration(seconds: 20));
    expect(await OnboardTrialPrompt.isDue(isPremium: false), isTrue);
    // isDue 只判斷不記錄：畫面不允許時下次按停還能再試。
    expect(await OnboardTrialPrompt.isDue(isPremium: false), isTrue);

    expect(await OnboardTrialPrompt.take(isPremium: false), isTrue);
    expect(await OnboardTrialPrompt.isDue(isPremium: false), isFalse);
    expect(await OnboardTrialPrompt.take(isPremium: false), isFalse);

    // 之後再聽多久都不再跳。
    await OnboardTrialPrompt.recordSession(words: 100, listened: const Duration(hours: 1));
    expect(await OnboardTrialPrompt.take(isPremium: false), isFalse);
  });

  test('Premium 不跳，也不會用掉一生一次的機會', () async {
    SharedPreferences.setMockInitialValues({});
    await OnboardTrialPrompt.recordSession(words: 3, listened: Duration.zero);
    expect(await OnboardTrialPrompt.take(isPremium: true), isFalse);
    expect(await OnboardTrialPrompt.take(isPremium: false), isTrue);
  });

  test('已跳過的舊紀錄（重開 App）不再跳', () async {
    SharedPreferences.setMockInitialValues({
      'onboard_trial_tasted_v1': true,
      'onboard_trial_shown_v1': true,
    });
    expect(await OnboardTrialPrompt.isDue(isPremium: false), isFalse);
  });
}
