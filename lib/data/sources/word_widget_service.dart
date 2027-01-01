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

  /// v39：小工具標 ★ 用（教材 id＋教材內 index，同 App 的 ★ 紀錄）。
  final String datasetId;
  final int index;

  const WidgetWord({
    required this.word,
    required this.meaning,
    this.example = '',
    this.exampleTranslation = '',
    required this.wordLocale,
    this.datasetId = '',
    this.index = -1,
  });

  Map<String, Object> toJson() => {
        'w': word,
        'm': meaning,
        if (example.isNotEmpty) 'e': example,
        if (exampleTranslation.isNotEmpty) 't': exampleTranslation,
        'l': wordLocale,
        if (datasetId.isNotEmpty) 'd': datasetId,
        if (index >= 0) 'i': index,
      };
}

/// v39：小工具上按 ★ 的一筆紀錄（`ew_star_ops`）。值是絕對的（add=true 加入、false 移出），
/// 重複套用結果相同；`seq` 為小工具寫入時的毫秒時間，App 只套用大於 `ew_star_applied` 的。
class WidgetStarOp {
  final String datasetId;
  final int index;
  final bool add;
  final int seq;

  const WidgetStarOp(this.datasetId, this.index, this.add, this.seq);

  /// 解析小工具寫的 JSON；壞資料略過，不丟例外。依 seq 排序。
  static List<WidgetStarOp> parse(String? raw) {
    if (raw == null || raw.isEmpty) return const [];
    try {
      final list = jsonDecode(raw);
      if (list is! List) return const [];
      final ops = <WidgetStarOp>[];
      for (final o in list) {
        if (o is! Map) continue;
        final d = o['d'], i = o['i'], a = o['a'], q = o['q'];
        if (d is! String || i is! num || a is! num || q is! num) continue;
        ops.add(WidgetStarOp(d, i.toInt(), a.toInt() == 1, q.toInt()));
      }
      ops.sort((x, y) => x.seq.compareTo(y.seq));
      return ops;
    } catch (_) {
      return const [];
    }
  }
}

/// 把小工具要顯示的字寫給原生端（Android `android_extra/`、iOS `ios_extra/WordWidget`）。
///
/// 寫入的 key（原生端只讀）：`ew_all` 全部單字、`ew_star` 不熟悉（★）、`ew_rate` 語速、
/// `ew_hint` 沒有 ★ 時的提示、`ew_autospeak` 按「下一個」時朗讀（1／0）。
/// v39 加：`ew_ds` 目前教材、`ew_star_set` 目前教材 ★ 的 index、`ew_star_room` 還能加幾個 ★、
/// `ew_star_applied` App 已套用到的小工具 ★ 紀錄、`ew_star_full` ★ 滿時提示、`ew_hide` 先藏翻譯（1／0）、
/// `ew_reveal_txt` 點一下顯示翻譯、`ew_streak`／`ew_streak_last`／`ew_streak_txt` 連續天數。
/// 原生端自己寫的 key：`ew_mode`（all／star）、`ew_ofs`（按「下一個」）、`ew_cur`、`ew_hist`／`ew_fwd`／`ew_pin`（上一個）、
/// `ew_reveal`、`ew_msg`、`ew_star_ops`（小工具按 ★，App 讀取後套用到同一份「不熟悉」紀錄）。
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
    String datasetId = '',
    Iterable<int> starredIndexes = const [],
    int starRoom = 1 << 30,
    int starApplied = 0,
    String starFullHint = '',
    bool hideMeaning = false,
    String revealHint = '',
    int streakDays = 0,
    String streakLast = '',
    String streakText = '',
    List<WidgetWord> review = const [],
    String reviewLabel = '',
    String noReviewHint = '',
  }) async {
    if (!supported) return;
    String hms() => DateTime.now().toIso8601String().substring(11, 19);
    try {
      await _ensureGroup();
      // 私人診斷版：記下 App 開始寫入的時間。
      await HomeWidget.saveWidgetData<String>('ew_t0', hms());
      await HomeWidget.saveWidgetData<String>(
          'ew_all', jsonEncode([for (final w in all) w.toJson()]));
      await HomeWidget.saveWidgetData<String>(
          'ew_star', jsonEncode([for (final w in starred) w.toJson()]));
      await HomeWidget.saveWidgetData<String>('ew_rate', '$speechRate');
      await HomeWidget.saveWidgetData<String>('ew_hint', noStarredHint);
      await HomeWidget.saveWidgetData<String>(
          'ew_autospeak', speakOnNext ? '1' : '0');
      await HomeWidget.saveWidgetData<String>('ew_ds', datasetId);
      await HomeWidget.saveWidgetData<String>(
          'ew_star_set', jsonEncode(starredIndexes.toList()));
      await HomeWidget.saveWidgetData<String>('ew_star_room', '$starRoom');
      await HomeWidget.saveWidgetData<String>(
          'ew_star_applied', '$starApplied');
      await HomeWidget.saveWidgetData<String>('ew_star_full', starFullHint);
      await HomeWidget.saveWidgetData<String>('ew_hide', hideMeaning ? '1' : '0');
      await HomeWidget.saveWidgetData<String>('ew_reveal_txt', revealHint);
      await HomeWidget.saveWidgetData<String>('ew_streak', '$streakDays');
      await HomeWidget.saveWidgetData<String>('ew_streak_last', streakLast);
      await HomeWidget.saveWidgetData<String>('ew_streak_txt', streakText);
      // v40：小工具「智慧複習」範圍（目前教材今天要複習的字）。
      await HomeWidget.saveWidgetData<String>(
          'ew_review', jsonEncode([for (final w in review) w.toJson()]));
      await HomeWidget.saveWidgetData<String>('ew_review_lbl', reviewLabel);
      await HomeWidget.saveWidgetData<String>('ew_review_none', noReviewHint);
      // 這次成功寫入：清掉上次的錯誤訊息。
      await HomeWidget.saveWidgetData<String>('ew_err', null);
      await HomeWidget.saveWidgetData<String>('ew_t', hms());
      try {
        final r = await HomeWidget.updateWidget(
            qualifiedAndroidName: androidName, iOSName: iOSName);
        await HomeWidget.saveWidgetData<String>('ew_upd', 'ok$r');
      } catch (e) {
        final m = '$e';
        await HomeWidget.saveWidgetData<String>(
            'ew_upd', m.length > 80 ? m.substring(0, 80) : m);
      }
      if (Platform.isIOS) {
        // 側載沒給 App Group 時（Sideloadly＋免費 Apple ID），經鑰匙圈轉交小工具。
        try {
          await const MethodChannel('englishapp/appgroup')
              .invokeMethod<void>('publish');
        } catch (_) {}
      }
      await HomeWidget.updateWidget(
          qualifiedAndroidName: androidName, iOSName: iOSName);
      await renderNow();
    } catch (e) {
      debugPrint('桌面小工具同步失敗（不影響 App）：$e');
      // 交給 AppState 記下原因並改寫簡化版。
      rethrow;
    }
  }

  /// Android：直接在 App 程序裡重畫小工具（不經廣播；有些手機廣播送不到小工具）。
  /// 回傳重畫的小工具個數，失敗回傳 -1。
  static Future<int> renderNow() async {
    if (kIsWeb || !Platform.isAndroid) return 0;
    try {
      return await const MethodChannel('englishapp/widget')
              .invokeMethod<int>('render') ??
          0;
    } catch (e) {
      debugPrint('小工具直接重畫失敗：$e');
      return -1;
    }
  }

  /// 同步失敗時把原因寫給小工具（沒有單字時顯示在底列），方便回報。
  static Future<void> saveError(String message) async {
    if (!supported) return;
    try {
      await _ensureGroup();
      final m = message.length > 160 ? message.substring(0, 160) : message;
      await HomeWidget.saveWidgetData<String>('ew_err', m);
      await HomeWidget.updateWidget(
          qualifiedAndroidName: androidName, iOSName: iOSName);
    } catch (_) {}
  }

  /// v39：讀小工具按 ★ 的紀錄（App 只讀，不刪；用 `ew_star_applied` 記套用到哪）。
  static Future<List<WidgetStarOp>> readStarOps() async {
    if (!supported) return const [];
    try {
      await _ensureGroup();
      return WidgetStarOp.parse(
          await HomeWidget.getWidgetData<String>('ew_star_ops'));
    } catch (e) {
      debugPrint('讀取小工具 ★ 失敗（不影響 App）：$e');
      return const [];
    }
  }

  /// v39：App 已套用到哪一筆（小工具用來清掉舊紀錄）。
  static Future<int> readStarApplied() async {
    if (!supported) return 0;
    try {
      await _ensureGroup();
      final v = await HomeWidget.getWidgetData<String>('ew_star_applied');
      return int.tryParse(v ?? '') ?? 0;
    } catch (_) {
      return 0;
    }
  }

  /// v39：Android 桌面可直接「加入小工具」（Android 8+、啟動器支援才有）。
  static Future<bool> canRequestPin() async {
    if (kIsWeb || !Platform.isAndroid) return false;
    try {
      return await HomeWidget.isRequestPinWidgetSupported() ?? false;
    } catch (_) {
      return false;
    }
  }

  static Future<void> requestPin() async {
    try {
      await HomeWidget.requestPinWidget(qualifiedAndroidName: androidName);
    } catch (e) {
      debugPrint('加入桌面小工具失敗：$e');
    }
  }
}
