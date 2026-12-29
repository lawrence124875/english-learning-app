import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:home_widget/home_widget.dart';

/// 桌面小工具上的一個字（v38）。
class WidgetWord {
  final String word;
  final String meaning;
  final String example;
  final String exampleTranslation;

  /// 單字朗讀語言（內建教材 en-US；自訂教材依匯入語言）。
  final String wordLocale;

  const WidgetWord({
    required this.word,
    required this.meaning,
    this.example = '',
    this.exampleTranslation = '',
    required this.wordLocale,
  });

  Map<String, String> toJson() => {
        'w': word,
        'm': meaning,
        if (example.isNotEmpty) 'e': example,
        if (exampleTranslation.isNotEmpty) 't': exampleTranslation,
        'l': wordLocale,
      };
}

/// 把小工具要顯示的字寫給原生端（Android `android_extra/`、iOS `ios_extra/WordWidget`）。
///
/// 寫入的 key（原生端只讀）：`ew_all` 全部單字、`ew_star` 不熟悉（★）、`ew_rate` 語速、
/// `ew_hint` 沒有 ★ 時的提示、`ew_autospeak` 按「下一個」時朗讀（1／0）。原生端自己寫的 key：`ew_mode`（all／star）、`ew_ofs`（按「下一個」）。
class WordWidgetService {
  WordWidgetService._();

  static const androidName = 'tw.bcc.english_learning_app.WordWidgetProvider';
  static const iOSName = 'WordWidget';

  static bool get supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool _groupReady = false;

  static Future<void> _ensureGroup() async {
    if (_groupReady || !Platform.isIOS) return;
    String? id;
    try {
      id = await const MethodChannel('englishapp/appgroup')
          .invokeMethod<String>('groupId');
    } catch (_) {}
    await HomeWidget.setAppGroupId(id ?? 'group.tw.bcc.englishapp');
    _groupReady = true;
  }

  static Future<void> save({
    required List<WidgetWord> all,
    required List<WidgetWord> starred,
    required double speechRate,
    required bool speakOnNext,
    required String noStarredHint,
  }) async {
    if (!supported) return;
    try {
      await _ensureGroup();
      await HomeWidget.saveWidgetData<String>(
          'ew_all', jsonEncode([for (final w in all) w.toJson()]));
      await HomeWidget.saveWidgetData<String>(
          'ew_star', jsonEncode([for (final w in starred) w.toJson()]));
      await HomeWidget.saveWidgetData<String>('ew_rate', '$speechRate');
      await HomeWidget.saveWidgetData<String>('ew_hint', noStarredHint);
      await HomeWidget.saveWidgetData<String>(
          'ew_autospeak', speakOnNext ? '1' : '0');
      await HomeWidget.updateWidget(
          qualifiedAndroidName: androidName, iOSName: iOSName);
    } catch (e) {
      debugPrint('桌面小工具同步失敗（不影響 App）：$e');
    }
  }
}
