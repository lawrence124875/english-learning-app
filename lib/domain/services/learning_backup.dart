import 'dart:convert';

import '../models/word_item.dart';

/// 學習紀錄「備份與還原」的檔案格式與合併規則（純資料，無 IO，方便測試）。
///
/// 格式 `lclab-learning-backup` v1（中文版之後沿用同一份格式，見 builds HANDOFF）：
/// ```
/// {
///   "format": "lclab-learning-backup", "version": 1,
///   "app": "tw.bcc.englishapp", "createdAt": "2026-12-30T20:00:00.000",
///   "counts": {"starred": 2205, "learned": 3000, "review": 120, "customDatasets": 1},
///   "starred":  {"<教材id>": [["<單字id>", "<單字>"], ...]},   // 不熟悉 ★
///   "learned":  {"<教材id>": [["<單字id>", "<單字>"], ...]},   // 聽過的字
///   "review":   {"<教材id>": [["<單字id>", "<單字>", box, due, reps, lapses], ...]},
///   "progress": {"<教材id>": {"ids": ["<單字id>", ...], "step": 0, "cycle": 1}},
///   "settings": {...PlaybackSettings.toJson()，不含 shareUsage...},
///   "streak":   {"days": 5, "last": "2026-12-30"},
///   "customDatasets": [{"id","name","short","primaryLocale","wordLocale","items":[{"id","w","m"}]}]
/// }
/// ```
/// - 每個字記「單字 id」＋單字本身，不記它在詞表的位置；還原時先用 id 找，
///   找不到再用單字（不分大小寫）找，詞表改版也不會對錯字。
/// - 不存免費次數、看廣告解鎖、訂閱，避免靠匯入繞過限制。
/// - 還原只補上沒有的紀錄，不覆蓋這支手機上已有的。
class LearningBackup {
  LearningBackup._();

  static const format = 'lclab-learning-backup';
  static const version = 1;
  static const appId = 'tw.bcc.englishapp';

  /// 檔名：english_cruise_backup_20261230_2005.json
  static String fileName(DateTime now) {
    String two(int n) => n.toString().padLeft(2, '0');
    return 'english_cruise_backup_${now.year}${two(now.month)}${two(now.day)}'
        '_${two(now.hour)}${two(now.minute)}.json';
  }

  static Map<String, Object?> datasetToJson(WordDataset d) => {
        'id': d.id,
        'name': d.name,
        'short': d.shortName,
        'primaryLocale': d.primaryLocale,
        'wordLocale': d.wordLocale,
        'items': [
          for (final w in d.items) {'id': w.id, 'w': w.word, 'm': w.translations}
        ],
      };

  /// 打包目前的紀錄。[learnedKeys]／[review] 的 key 是 App 內部的 `教材id:index`。
  static Map<String, Object?> build({
    required List<WordDataset> datasets,
    required Map<String, Set<int>> starred,
    required List<String> learnedKeys,
    required Map<String, List<int>> review,
    required Map<String, DatasetPlaybackJson> progress,
    Map<String, Object?>? settings,
    int streakDays = 0,
    String? streakLast,
    required DateTime now,
  }) {
    final byId = {for (final d in datasets) d.id: d};
    List<Object?>? entry(String ds, int i) {
      final d = byId[ds];
      if (d == null || i < 0 || i >= d.items.length) return null;
      return [d.items[i].id, d.items[i].word];
    }

    final star = <String, List<Object?>>{};
    var starCount = 0;
    starred.forEach((ds, set) {
      final list = [for (final i in (set.toList()..sort())) entry(ds, i)]
          .whereType<List<Object?>>()
          .toList();
      if (list.isNotEmpty) {
        star[ds] = list;
        starCount += list.length;
      }
    });

    final learned = <String, List<Object?>>{};
    var learnedCount = 0;
    for (final k in learnedKeys) {
      final (ds, i) = splitKey(k);
      final e = i == null ? null : entry(ds, i);
      if (e == null) continue;
      (learned[ds] ??= []).add(e);
      learnedCount++;
    }

    final rev = <String, List<Object?>>{};
    var reviewCount = 0;
    review.forEach((k, v) {
      final (ds, i) = splitKey(k);
      final e = i == null ? null : entry(ds, i);
      if (e == null) return;
      (rev[ds] ??= []).add([...e, ...v]);
      reviewCount++;
    });

    final prog = <String, Object?>{};
    progress.forEach((ds, p) {
      final d = byId[ds];
      if (d == null || p.playlist.isEmpty) return;
      final ids = [
        for (final i in p.playlist)
          if (i >= 0 && i < d.items.length) d.items[i].id
      ];
      if (ids.isNotEmpty) {
        prog[ds] = {'ids': ids, 'step': p.currentStep, 'cycle': p.cycleCount};
      }
    });

    final custom = [
      for (final d in datasets)
        if (!d.builtIn) datasetToJson(d)
    ];
    final cleanSettings =
        settings == null ? null : (Map<String, Object?>.from(settings)..remove('shareUsage'));

    return {
      'format': format,
      'version': version,
      'app': appId,
      'createdAt': now.toIso8601String(),
      'counts': {
        'starred': starCount,
        'learned': learnedCount,
        'review': reviewCount,
        'customDatasets': custom.length,
      },
      'starred': star,
      'learned': learned,
      'review': rev,
      'progress': prog,
      if (cleanSettings != null) 'settings': cleanSettings,
      if (streakDays > 0 && streakLast != null)
        'streak': {'days': streakDays, 'last': streakLast},
      'customDatasets': custom,
    };
  }

  static String encode(Map<String, Object?> data) => jsonEncode(data);

  /// 讀檔；不是本格式丟 [FormatException]。
  static Map<String, Object?> decode(String text) {
    final raw = jsonDecode(text);
    if (raw is! Map || raw['format'] != format || raw['version'] is! int) {
      throw const FormatException('not a learning backup');
    }
    if ((raw['version'] as int) > version) {
      throw const FormatException('backup from a newer app version');
    }
    return raw.cast<String, Object?>();
  }

  static BackupCounts countsOf(Map<String, Object?> data) {
    final c = data['counts'];
    int at(String k) => c is Map && c[k] is int ? c[k] as int : 0;
    return BackupCounts(
        starred: at('starred'),
        learned: at('learned'),
        review: at('review'),
        customDatasets: at('customDatasets'));
  }

  /// 備份檔裡、這支手機還沒有的自訂教材。
  static List<WordDataset> missingCustomDatasets(
      Map<String, Object?> data, Iterable<String> haveIds) {
    final have = haveIds.toSet();
    final out = <WordDataset>[];
    final list = data['customDatasets'];
    if (list is! List) return out;
    for (final raw in list) {
      try {
        final d = WordDataset.fromJson(
            (raw as Map).cast<String, dynamic>()..remove('builtIn'));
        if (!have.contains(d.id) && d.items.isNotEmpty) {
          out.add(d);
          have.add(d.id);
        }
      } catch (_) {}
    }
    return out;
  }

  /// 算出要補上的紀錄。[datasets] 要包含剛補上的自訂教材。
  /// [starRoom]：免費版還能加幾個 ★（null＝不限）。
  static RestorePlan plan(
    Map<String, Object?> data, {
    required List<WordDataset> datasets,
    required Map<String, Set<int>> starred,
    required Set<String> learnedKeys,
    required Set<String> reviewKeys,
    required Set<String> progressDatasets,
    int? starRoom,
  }) {
    final resolver = _Resolver(datasets);
    final res = RestorePlan();

    Iterable<(String, int?, List<Object?>)> entries(String key) sync* {
      final m = data[key];
      if (m is! Map) return;
      for (final e in m.entries) {
        final list = e.value;
        if (list is! List) continue;
        for (final item in list) {
          if (item is! List || item.length < 2) {
            res.skipped++;
            continue;
          }
          yield (e.key.toString(), resolver.index(e.key.toString(), item[0], item[1]), item);
        }
      }
    }

    var room = starRoom;
    for (final (ds, i, _) in entries('starred')) {
      if (i == null) {
        res.skipped++;
        continue;
      }
      final have = starred[ds] ?? const <int>{};
      final adding = res.starred[ds] ??= <int>{};
      if (have.contains(i) || adding.contains(i)) continue;
      if (room != null && room <= 0) {
        res.starLimited++;
        continue;
      }
      adding.add(i);
      if (room != null) room--;
    }
    res.starred.removeWhere((_, s) => s.isEmpty);

    for (final (ds, i, _) in entries('learned')) {
      if (i == null) {
        res.skipped++;
        continue;
      }
      final k = '$ds:$i';
      if (!learnedKeys.contains(k) && !res.learned.contains(k)) {
        res.learned.add(k);
      }
    }

    for (final (ds, i, item) in entries('review')) {
      if (i == null) {
        res.skipped++;
        continue;
      }
      final k = '$ds:$i';
      if (reviewKeys.contains(k) || res.review.containsKey(k)) continue;
      res.review[k] = [
        for (var j = 2; j < item.length && j < 6; j++)
          item[j] is int ? item[j] as int : 0
      ];
    }

    final prog = data['progress'];
    if (prog is Map) {
      prog.forEach((ds, p) {
        if (progressDatasets.contains(ds) || p is! Map || p['ids'] is! List) {
          return;
        }
        final idx = [
          for (final id in p['ids'] as List) resolver.index(ds.toString(), id, null)
        ].whereType<int>().toList();
        if (idx.isEmpty) return;
        final step = p['step'] is int ? p['step'] as int : 0;
        res.progress[ds.toString()] = DatasetPlaybackJson(
            idx, step.clamp(0, idx.length - 1), p['cycle'] is int ? p['cycle'] as int : 1);
      });
    }

    final s = data['settings'];
    if (s is Map) res.settings = s.cast<String, Object?>()..remove('shareUsage');
    final st = data['streak'];
    if (st is Map && st['days'] is int && st['last'] is String) {
      res.streakDays = st['days'] as int;
      res.streakLast = st['last'] as String;
    }
    return res;
  }

  /// `教材id:index` → (教材id, index)。教材 id 本身可能含冒號，以最後一個為準。
  static (String, int?) splitKey(String key) {
    final p = key.lastIndexOf(':');
    if (p <= 0) return (key, null);
    return (key.substring(0, p), int.tryParse(key.substring(p + 1)));
  }
}

/// 播放位置（index 版本，App 內部用）。
class DatasetPlaybackJson {
  final List<int> playlist;
  final int currentStep;
  final int cycleCount;
  const DatasetPlaybackJson(this.playlist, this.currentStep, this.cycleCount);
}

class BackupCounts {
  final int starred;
  final int learned;
  final int review;
  final int customDatasets;
  const BackupCounts(
      {this.starred = 0, this.learned = 0, this.review = 0, this.customDatasets = 0});
  bool get isEmpty =>
      starred == 0 && learned == 0 && review == 0 && customDatasets == 0;
}

class RestorePlan {
  final Map<String, Set<int>> starred = {};
  final List<String> learned = [];
  final Map<String, List<int>> review = {};
  final Map<String, DatasetPlaybackJson> progress = {};
  Map<String, Object?>? settings;
  int streakDays = 0;
  String? streakLast;

  /// 對不到單字（教材不在、單字已不存在）的筆數。
  int skipped = 0;

  /// 免費版 ★ 上限而沒加入的筆數。
  int starLimited = 0;

  /// 補上的自訂教材份數（由 AppState 填）。
  int customDatasets = 0;

  int get starredCount => starred.values.fold(0, (n, s) => n + s.length);
}

/// 用單字 id、其次單字本身，找出在目前詞表的位置。
class _Resolver {
  final Map<String, WordDataset> _byId;
  final Map<String, Map<String, int>> _ids = {};
  final Map<String, Map<String, int>> _words = {};
  _Resolver(List<WordDataset> datasets)
      : _byId = {for (final d in datasets) d.id: d};

  int? index(String ds, Object? id, Object? word) {
    final d = _byId[ds];
    if (d == null) return null;
    final ids = _ids[ds] ??= {
      for (var i = 0; i < d.items.length; i++) d.items[i].id: i
    };
    if (id is String && ids.containsKey(id)) return ids[id];
    if (word is! String) return null;
    final words = _words[ds] ??= () {
      final m = <String, int>{};
      for (var i = 0; i < d.items.length; i++) {
        m.putIfAbsent(d.items[i].word.trim().toLowerCase(), () => i);
      }
      return m;
    }();
    return words[word.trim().toLowerCase()];
  }
}
