import 'package:english_learning_app/data/sources/usage_consent.dart';
import 'package:english_learning_app/domain/models/playback_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart' show ConsentStatus;

void main() {
  test('歐洲等需要同意的地區：沒選過就不蒐集，回過廣告表單也一樣', () {
    expect(UsageConsent.decide(choice: null, status: ConsentStatus.required),
        isFalse);
    expect(UsageConsent.decide(choice: null, status: ConsentStatus.obtained),
        isFalse);
  });

  test('不需要同意的地區：預設蒐集', () {
    expect(UsageConsent.decide(choice: null, status: ConsentStatus.notRequired),
        isTrue);
  });

  test('地區未知：不改變現狀（第一次開啟時維持關閉）', () {
    expect(UsageConsent.decide(choice: null, status: ConsentStatus.unknown),
        isNull);
    expect(UsageConsent.regionDefault.value, isFalse);
  });

  test('使用者自己選過，任何地區都照他的', () {
    for (final s in ConsentStatus.values) {
      expect(UsageConsent.decide(choice: true, status: s), isTrue);
      expect(UsageConsent.decide(choice: false, status: s), isFalse);
    }
  });

  test('設定：沒選過是 null，選過會保留', () {
    expect(const PlaybackSettings().shareUsage, isNull);
    final plain = PlaybackSettings.fromJson(const PlaybackSettings().toJson());
    expect(plain.shareUsage, isNull);
    for (final v in [true, false]) {
      final s = const PlaybackSettings().copyWith(shareUsage: v);
      expect(PlaybackSettings.fromJson(s.toJson()).shareUsage, v);
      // 改別的設定不會清掉選擇
      expect(s.copyWith(repeatCount: 3).shareUsage, v);
    }
  });
}
