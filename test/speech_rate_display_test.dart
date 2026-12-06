import 'package:flutter_test/flutter_test.dart';
import 'package:english_learning_app/domain/models/playback_settings.dart';

void main() {
  test('0.4 shows as 1.0x, one decimal only', () {
    expect(formatSpeechRate(0.4), '1.0');
    expect(formatSpeechRate(0.8), '2.0');
    expect(formatSpeechRate(0.44000000000000006), '1.1');
  });
}
