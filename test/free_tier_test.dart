import 'package:english_learning_app/data/repositories/progress_repository.dart';
import 'package:english_learning_app/data/repositories/word_repository.dart';
import 'package:english_learning_app/data/sources/tts_service.dart';
import 'package:english_learning_app/domain/models/word_item.dart';
import 'package:english_learning_app/presentation/providers/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

class _Tts implements TtsService {
  @override
  Future<TtsLanguageStatus> checkLanguage(String languageCode) async =>
      TtsLanguageStatus.unavailable;
  @override
  dynamic noSuchMethod(Invocation invocation) => Future.value();
}

class _Words implements WordRepository {
  @override
  dynamic noSuchMethod(Invocation invocation) => Future.value();
}

WordDataset _ds(int n, {bool builtIn = false}) => WordDataset(
      id: builtIn ? 'ngsl' : 'custom_1',
      name: 'x',
      shortName: 'x',
      builtIn: builtIn,
      wordLocale: builtIn ? 'en-US' : 'es-ES',
      items: [
        for (var i = 0; i < n; i++)
          WordItem(id: '$i', word: 'w$i', translations: const {})
      ],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  AppState state() => AppState(
      wordRepository: _Words(),
      progressRepository: ProgressRepository(),
      ttsService: _Tts());

  test('free tier: starts at 20 (2026-12-21), never more than 1/3', () {
    final s = state();
    expect(s.unlockedCount(_ds(2809, builtIn: true)), 20);
    expect(s.unlockedCount(_ds(300, builtIn: true)), 20);
    expect(s.unlockedCount(_ds(30, builtIn: true)), 10); // 小清單：1/3 比 20 少
    // v37：使用者自己匯入的教材不設限。
    expect(s.unlockedCount(_ds(300)), 300);
    s.isPremium = true;
    expect(s.unlockedCount(_ds(300)), 300);
  });

  test('checkTtsLanguage passes the service result through', () async {
    expect(await state().checkTtsLanguage('th'), TtsLanguageStatus.unavailable);
  });
}
