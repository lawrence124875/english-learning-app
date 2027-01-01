import 'dart:async';
import 'dart:convert';
import 'dart:math' show Random, max;
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart'
    show WidgetsBinding, AppLifecycleState, AppLifecycleListener;
import 'package:purchases_flutter/purchases_flutter.dart' show Package;
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/models/word_item.dart';
import '../../domain/models/playback_settings.dart';
import '../../domain/services/playlist_builder.dart';
import '../../domain/services/free_tier.dart';
import '../../domain/services/spaced_review.dart';
import '../../domain/services/learning_backup.dart';
import '../../data/repositories/word_repository.dart';
import '../../data/repositories/progress_repository.dart';
import '../../data/sources/onboard_trial_prompt.dart';
import '../../data/sources/review_service.dart';
import '../../data/sources/tts_service.dart';
import '../../data/sources/tts_audio_handler.dart';
import '../../data/sources/subscription_service.dart';
import '../../data/sources/ads_service.dart';
import '../../data/sources/analytics_service.dart';
import '../../data/sources/usage_consent.dart';
import '../../data/sources/paywall_offer.dart';
import '../../data/repositories/stats_repository.dart';
import '../../data/sources/notification_service.dart';
import '../../data/sources/background_l10n.dart';
import '../../data/sources/cover_art.dart';
import '../../data/sources/word_widget_service.dart';
import '../../data/repositories/custom_dataset_repository.dart';
import '../../practical_english/domain/services/playback_coordinator.dart';
import '../../practical_english/data/sentence_repository.dart';
import '../../practical_english/domain/models/pe_language.dart';
import '../../practical_english/domain/models/sentence.dart';
import '../../practical_english/domain/models/word_ref.dart';
import '../../practical_english/domain/services/sentence_access.dart';
import '../../practical_english/domain/services/word_ref_index.dart';
import '../../practical_english/practical_english_release.dart';

/// App 的核心狀態管理，整合資料層與播放邏輯，供 UI 層使用。
class AppState extends ChangeNotifier {
  final WordRepository _wordRepository;
  final ProgressRepository _progressRepository;
  final TtsService _ttsService;
  final TtsAudioHandler? _audioHandler;
  final StatsRepository _statsRepository = StatsRepository();
  final CustomDatasetRepository _customDatasetRepository =
      CustomDatasetRepository();

  LearningStats stats = const LearningStats();
  bool reminderEnabled = false;
  int reminderHour = 20;
  int reminderMinute = 0;

  AppState({
    required WordRepository wordRepository,
    required ProgressRepository progressRepository,
    required TtsService ttsService,
    TtsAudioHandler? audioHandler,
    DateTime Function()? now,
  })  : _now = now ?? DateTime.now,
        _wordRepository = wordRepository,
        _progressRepository = progressRepository,
        _ttsService = ttsService,
        _audioHandler = audioHandler {
    _audioHandler?.bindCallbacks(
      onPlay: startCruise,
      onPause: () async => stopCruise(userPaused: true),
      onSkipNext: () => next(),
      onSkipPrevious: () => previous(),
    );
    NotificationService.startRequests.addListener(_onStartRequest);
    // V2：Practical English 開始朗讀時停止 V1（SPEC §10）。
    playbackCoordinator.registerStopper(
        PlaybackOwner.v1, () async => stopCruise());
    // v38：桌面小工具。資料（教材、免費範圍、★、語言、語速）有變才重寫。
    if (WordWidgetService.supported) {
      addListener(_scheduleWidgetSync);
      // v39：回到 App 時套用小工具上按的 ★（同一份「不熟悉」紀錄）。
      _lifecycle = AppLifecycleListener(onResume: () {
        unawaited(applyWidgetStarOps().whenComplete(_scheduleWidgetSync));
        // 回到 App 時也直接重畫一次（不靠廣播）。
        unawaited(WordWidgetService.renderNow());
      });
    }
  }

  AppLifecycleListener? _lifecycle;

  // ---- v39：小工具上按 ★ ----
  /// App 已套用到哪一筆（-1＝還沒從小工具資料讀過）。
  int _widgetStarApplied = -1;
  Future<void>? _applyingStarOps;

  /// 讀小工具的 ★ 紀錄並寫回 App 的 ★（`starred_v1_<教材>`，與首頁按 ★ 同一份）。
  /// App 是 ★ 紀錄唯一的寫入者：小工具只排隊、不直接改，所以不會覆蓋或遺失既有紀錄。
  /// 免費版 ★ 合計 30 個的上限照樣檢查（超過的加入略過）。
  Future<void> applyWidgetStarOps() {
    if (!WordWidgetService.supported || isLoading || datasets.isEmpty) {
      return Future.value();
    }
    return _applyingStarOps ??=
        _applyWidgetStarOps().whenComplete(() => _applyingStarOps = null);
  }

  Future<void> _applyWidgetStarOps() async {
    if (_widgetStarApplied < 0) {
      _widgetStarApplied = await WordWidgetService.readStarApplied();
    }
    final ops = (await WordWidgetService.readStarOps())
        .where((o) => o.seq > _widgetStarApplied)
        .toList();
    if (ops.isEmpty) return;
    final changed = <String, Set<int>>{};
    for (final op in ops) {
      final ds = datasets.where((d) => d.id == op.datasetId);
      if (ds.isNotEmpty && op.index >= 0 && op.index < ds.first.items.length) {
        final set = changed[op.datasetId] ??=
            Set<int>.from(_starredSets[op.datasetId] ?? const <int>{});
        if (op.add) {
          if (!set.contains(op.index)) {
            final total = totalStarredCount +
                changed.entries.fold<int>(
                    0,
                    (n, e) =>
                        n + e.value.length - (_starredSets[e.key]?.length ?? 0));
            if (isPremium || total < FreeTierRules.starredLimit) {
              set.add(op.index);
              AnalyticsService.starWord(op.datasetId);
            }
          }
        } else {
          set.remove(op.index);
        }
      }
      _widgetStarApplied = max(_widgetStarApplied, op.seq);
    }
    for (final e in changed.entries) {
      _starredSets[e.key] = e.value;
      await _progressRepository.saveStarred(e.key, e.value);
      final dataset = datasets.firstWhere((d) => d.id == e.key);
      if (settings.scopeMode == ScopeMode.starredRandom ||
          settings.scopeMode == ScopeMode.starredSequential) {
        _playbackStates[dataset.id] = _rebuildPlaylist(dataset, e.value);
        await _progressRepository.saveProgress(
            dataset.id, _playbackStates[dataset.id]!);
      }
    }
    notifyListeners();
  }

  // ---- v38：桌面小工具同步 ----
  Timer? _widgetTimer;
  String? _widgetSig;
  bool _widgetSyncing = false;

  void _scheduleWidgetSync() {
    if (isLoading || datasets.isEmpty) return;
    String sig;
    try {
      sig = _widgetSignature();
    } catch (e) {
      sig = 'err:$e';
    }
    if (sig == _widgetSig) return;
    // 已排好就不重排：播放中一直有畫面更新時，原本每次都把 2 秒往後延，可能永遠不寫入小工具。
    if (_widgetTimer?.isActive ?? false) return;
    _widgetTimer = Timer(const Duration(seconds: 2), _syncWidget);
  }

  String _widgetSignature() {
    final ds = currentDataset;
    final starred = currentStarred.toList()..sort();
    return '${ds.id}|${ds.items.length}|${unlockedCount(ds)}|'
        '${starred.join(',')}|${BackgroundL10n.translationKey()}|'
        '${settings.speechRate}|${settings.widgetSpeakOnNext}|'
        '${settings.widgetHideMeaning}|$isPremium|$totalStarredCount|'
        '$_widgetStarApplied|${stats.streakDays}|${stats.streakLast}|'
        '$reviewDueCount';
  }

  /// 全部單字取 60 個（免費範圍內隨機）、★ 最多 200 個，各附一句可看的例句。
  Future<void> _syncWidget() async {
    if (_widgetSyncing) return;
    _widgetSyncing = true;
    try {
      // 第一次（開 App 後）先寫不含例句的單字，小工具馬上有字；
      // 例句要載入整個句庫，較慢，接著再寫完整版。
      if (_widgetSig == null) await _syncWidgetBody(plain: true);
      await _syncWidgetBody();
    } catch (e, st) {
      // 寫入失敗也不能讓小工具一直停在「打開 App 開始」：記下原因（小工具上會顯示），
      // 並至少寫入不含例句的單字。
      debugPrint('桌面小工具同步失敗：$e\n$st');
      await WordWidgetService.saveError('$e');
      try {
        await _syncWidgetBody(plain: true);
      } catch (e2) {
        await WordWidgetService.saveError('$e / $e2');
      }
    } finally {
      _widgetSyncing = false;
    }
    // 同步期間又有變動就再排一次。
    _scheduleWidgetSync();
  }

  Future<void> _syncWidgetBody({bool plain = false}) async {
    {
      // 先套用小工具上按的 ★，再把最新的 ★ 寫回去。
      if (!plain) await applyWidgetStarOps();
      final sig = _widgetSignature();
      final ds = currentDataset;
      final l10n = BackgroundL10n.current();
      final allowed = unlockedCount(ds);
      final rnd = Random();
      final all = List<int>.generate(allowed, (i) => i)..shuffle(rnd);
      final starred = currentStarred.where((i) => i < allowed).toList()
        ..shuffle(rnd);
      Future<WidgetWord> entry(int i) async {
        final word = ds.items[i];
        Sentence? s;
        try {
          final pool =
              plain ? const <Sentence>[] : await _accessibleExamples(word);
          if (pool.isNotEmpty) s = pool[rnd.nextInt(pool.length)];
        } catch (_) {}
        return WidgetWord(
          word: word.word,
          meaning: meaningOf(word),
          example: s?.sentenceText ?? '',
          exampleTranslation: s
                  ?.translationFor(BackgroundL10n.translationKey())
                  ?.text ??
              '',
          wordLocale: ds.wordLocale,
          datasetId: ds.id,
          index: i,
        );
      }

      final allWords = [for (final i in all.take(60)) await entry(i)];
      final starWords = [for (final i in starred.take(200)) await entry(i)];
      // v40：今天要智慧複習的字（只取目前教材、免費範圍內）。
      var reviewIdx = <int>[];
      try {
        final plan = await buildReviewPlan();
        final prefix = '${ds.id}:';
        reviewIdx = [
          for (final k in plan.keys)
            if (k.startsWith(prefix)) int.tryParse(k.substring(prefix.length)) ?? -1
        ].where((i) => i >= 0 && i < allowed).take(60).toList();
      } catch (_) {}
      final reviewWords = [for (final i in reviewIdx) await entry(i)];
      await WordWidgetService.save(
        all: allWords,
        starred: starWords,
        speechRate: settings.speechRate,
        speakOnNext: settings.widgetSpeakOnNext,
        noStarredHint: l10n.widgetNoStarredHint,
        datasetId: ds.id,
        starredIndexes: currentStarred.where((i) => i < allowed),
        starRoom: isPremium
            ? 1 << 30
            : max(0, FreeTierRules.starredLimit - totalStarredCount),
        starApplied: max(0, _widgetStarApplied),
        starFullHint: l10n.widgetStarFull,
        hideMeaning: settings.widgetHideMeaning,
        revealHint: l10n.widgetTapToReveal,
        streakDays: stats.streakDays,
        streakLast: stats.streakLast ?? '',
        // 小工具端把 987654321 換成天數。
        streakText: l10n.widgetStreak('987654321'),
        review: reviewWords,
        reviewLabel: l10n.reviewTitle,
        noReviewHint: l10n.widgetReviewNone,
      );
      _widgetSig = sig;
    }
  }

  /// V1／V2 共用 TTS 的朗讀擁有者（SPEC §10）。V1 只在 [_speakCurrent]
  /// 開頭 claim、在朗讀結束與 [stopCruise] 時歸還，其餘播放邏輯不變。
  final PlaybackCoordinator playbackCoordinator = PlaybackCoordinator();

  /// 背景播放／鎖屏控制（V2 句子播放接管鎖屏用）；初始化失敗時為 null。
  TtsAudioHandler? get audioHandler => _audioHandler;
  PlaybackLease? _v1Lease;

  void _releaseV1Playback() {
    playbackCoordinator.release(_v1Lease);
    _v1Lease = null;
  }

  // --- 0.3.0：每日提醒的「▶ 開始朗讀」與提醒內文 ---
  bool _pendingStart = false;

  void _onStartRequest() {
    if (isLoading || datasets.isEmpty) {
      _pendingStart = true;
    } else {
      unawaited(startCruise());
    }
  }

  Timer? _reminderDebounce;
  DateTime _lastReminderRefresh = DateTime.fromMillisecondsSinceEpoch(0);

  /// 換字後節流更新提醒內文（最多每 3 分鐘一次），避免巡航時一直重排。
  void _scheduleReminderRefresh({bool force = false}) {
    if (!force &&
        DateTime.now().difference(_lastReminderRefresh) <
            const Duration(minutes: 3)) {
      return;
    }
    _reminderDebounce?.cancel();
    _reminderDebounce =
        Timer(const Duration(seconds: 5), () => unawaited(_refreshReminders()));
  }

  /// 依目前資料更新提醒內文與大圖示，並重新排程每日提醒與久未使用提醒。
  /// 內文是排程當下的資料（不是即時的）。失敗不影響 App。
  Future<void> _refreshReminders() async {
    _lastReminderRefresh = DateTime.now();
    try {
      final word = currentWord;
      final state = currentPlaybackState;
      final hasProgress = state.currentStep > 0 || state.cycleCount > 1;
      final starred =
          _starredSets.values.fold<int>(0, (sum, s) => sum + s.length);
      String? lastHeard;
      if (word != null && hasProgress) {
        final meaning = meaningOf(word);
        lastHeard = meaning.isEmpty ? word.word : '${word.word} $meaning';
      }
      await NotificationService.setReminderContent(
        lastHeard: lastHeard,
        starredCount: starred,
        iconWord: word?.word,
      );
      if (reminderEnabled) {
        await NotificationService.scheduleDailyReminder(
            hour: reminderHour, minute: reminderMinute);
      }
      await NotificationService.rescheduleInactivityReminder();
    } catch (e) {
      debugPrint('提醒內文更新失敗（不影響 App）：$e');
    }
  }

  List<WordDataset> datasets = [];
  int currentDatasetIndex = 0;
  PlaybackSettings settings = const PlaybackSettings();

  final Map<String, DatasetPlaybackState> _playbackStates = {};
  final Map<String, Set<int>> _starredSets = {};

  bool isPlaying = false;
  bool isLoading = true;
  Timer? _cruiseTimer;

  /// 朗讀世代編號：每開始一次新的朗讀（或停止）就 +1。
  /// 舊的朗讀流程在每個 await 之後檢查編號，發現已過期就立刻結束，
  /// 避免快速連按上一個/下一個時，舊單字的重複朗讀或翻譯接著念出來，
  /// 把新單字的聲音蓋掉（沒聲音、聲音和畫面上的字不同步）。
  int _speakGen = 0;
  bool _speechActive = false;

  /// 巡航迴圈世代編號：暫停後很快又按播放時，舊迴圈醒來會發現已過期而結束，
  /// 不會出現兩個迴圈同時推進（單字跳得比設定的間隔快）。
  int _cruiseGen = 0;

  // --- 免費版 / 訂閱相關（規則見 FreeTierRules）---
  bool isPremium = false;

  final DateTime Function() _now;

  /// 免費版當天的額度（獎勵廣告次數與額外解鎖、V2 今日句子）。
  /// 存在 SharedPreferences：重開 App 仍保留，隔天歸零不累積。
  FreeDailyState _daily = const FreeDailyState(day: '');

  FreeDailyState get _today => _daily.forDay(freeTierDayKey(_now()));

  /// 看廣告累積解鎖的數量（不分日、不歸零，開到前 1/3 為止）。
  AdUnlocks _adUnlocks = const AdUnlocks();

  @visibleForTesting
  Future<void> loadFreeDaily() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _daily = FreeDailyState.fromJsonString(
          prefs.getString(FreeDailyState.prefsKey), freeTierDayKey(_now()));
      final saved = AdUnlocks.fromJsonString(prefs.getString(AdUnlocks.prefsKey));
      if (saved != null) {
        _adUnlocks = saved;
      } else {
        // 第一次用新規則：改版前已聽過單字的舊使用者保留原本的前 1/3。
        final legacy =
            (prefs.getStringList('stats_all_learned_v1') ?? const []).isNotEmpty;
        _adUnlocks = AdUnlocks(legacyFullFree: legacy);
        await prefs.setString(AdUnlocks.prefsKey, _adUnlocks.toJsonString());
      }
    } catch (e) {
      debugPrint('免費版每日額度讀取失敗（當成新的一天）：$e');
    }
  }

  Future<void> _saveDaily() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(FreeDailyState.prefsKey, _daily.toJsonString());
    } catch (e) {
      debugPrint('免費版每日額度寫入失敗：$e');
    }
  }

  /// 免費版使用者目前可以存取的項目數（超過這個範圍的單字不會出現在播放清單裡）。
  /// Premium 使用者永遠回傳整份教材的長度。
  int unlockedCount(WordDataset dataset) {
    if (isPremium) return dataset.items.length;
    return _adUnlocks
        .unlockedFor(dataset.id, dataset.items.length)
        .clamp(0, dataset.items.length);
  }

  /// 目前教材還能不能看廣告多開 20 個（不限次，開到前 1/3 為止）。
  bool get canUnlockMoreWithAd =>
      !isPremium &&
      _adUnlocks.canUnlockMore(currentDataset.id, currentDataset.items.length);

  /// 所有教材合計的 ★ 數（免費版上限 30）。
  int get totalStarredCount =>
      _starredSets.values.fold<int>(0, (sum, s) => sum + s.length);

  /// 免費版還能不能再加 ★（已超過 30 的舊使用者保留，只是不能新增）。
  bool get canAddStar =>
      isPremium || totalStarredCount < FreeTierRules.starredLimit;

  /// V2：今天還能不能開這一句（Premium 不限；免費每天 5 句，重看不另計）。
  bool canUsePeSentence(String sentenceId) =>
      isPremium || _today.canUsePeSentence(sentenceId);

  /// V2：記下今天用過這一句。
  Future<void> recordPeSentence(String sentenceId) async {
    if (isPremium) return;
    final next = _today.withPeSentence(sentenceId);
    if (identical(next, _daily)) return;
    _daily = next;
    await _saveDaily();
  }

  static const _freeRangePromptKey = 'free_range_prompt_day_v1';

  /// 免費範圍整輪聽完時遞增；首頁看到變化就跳出解鎖選項（每天最多一次）。
  int freeRangePromptTick = 0;

  /// 今天還沒提示過就記下今天並回傳 true。
  Future<bool> _markFreeRangePromptToday() async {
    final today = freeTierDayKey(_now());
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString(_freeRangePromptKey) == today) return false;
      await prefs.setString(_freeRangePromptKey, today);
      return true;
    } catch (_) {
      return false;
    }
  }

  static const _firstPlayKey = 'analytics_first_play_v1';
  bool _firstPlayLogged = false;

  /// 第一次按播放（V1 或 V2）時記一次 first_play，之後不再記。
  Future<void> markFirstPlay() async {
    if (_firstPlayLogged) return;
    _firstPlayLogged = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_firstPlayKey) ?? false) return;
      await prefs.setBool(_firstPlayKey, true);
      AnalyticsService.firstPlay();
    } catch (_) {}
  }

  bool get currentDatasetFullyUnlocked =>
      isPremium || unlockedCount(currentDataset) >= currentDataset.items.length;

  WordDataset get currentDataset => datasets[currentDatasetIndex];

  DatasetPlaybackState get currentPlaybackState =>
      _playbackStates[currentDataset.id] ?? const DatasetPlaybackState();

  Set<int> get currentStarred => _starredSets[currentDataset.id] ?? <int>{};

  /// 目前單字是否已加入不熟悉單字庫（首頁星號實心／空心）。
  bool get isCurrentStarred {
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return false;
    return currentStarred
        .contains(state.playlist[state.currentStep % state.playlist.length]);
  }

  WordItem? get currentWord {
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return null;
    final idx = state.playlist[state.currentStep % state.playlist.length];
    return currentDataset.items[idx];
  }

  /// 目前單字在整份教材裡的編號（從 1 開始），用於畫面顯示「128 / 2809」。
  int? get currentWordNumber {
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return null;
    final idx = state.playlist[state.currentStep % state.playlist.length];
    return idx + 1;
  }

  double get progressRatio {
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return 0;
    return (state.currentStep + 1) / state.playlist.length;
  }

  /// 目前是第幾輪學習（每播完一整輪、重新洗牌後會 +1）。
  int get currentCycleNumber => currentPlaybackState.cycleCount;

  /// 本輪已經播到第幾個（從1開始）。
  int get roundHeardCount => currentPlaybackState.currentStep + 1;

  /// 本輪總共有幾個項目（依目前播放範圍/模式決定，例如僅不熟悉時
  /// 會比全部清單少）。
  int get roundTotalCount => currentPlaybackState.playlist.length;

  /// 只給介面截圖測試用：不碰任何外掛，直接放入教材與播放位置。
  @visibleForTesting
  void debugPreview({
    required List<WordDataset> data,
    PlaybackSettings? newSettings,
    bool premium = false,
    int step = 0,
    int index = 0,
  }) {
    datasets = data;
    currentDatasetIndex = index;
    if (newSettings != null) settings = newSettings;
    isPremium = premium;
    for (final d in data) {
      _starredSets[d.id] = <int>{};
      _playbackStates[d.id] = DatasetPlaybackState(
        playlist: List.generate(d.items.length, (i) => i),
        currentStep: step.clamp(0, d.items.length - 1),
      );
    }
    isLoading = false;
    notifyListeners();
  }

  Future<void> initialize() async {
    isLoading = true;
    notifyListeners();

    isPremium = await SubscriptionService.isPremium();
    AdsService.adsEnabled = !isPremium;
    // v37：訂閱到期／續訂，或啟動時逾時被當免費版，之後 RevenueCat 拿到結果都會更新。
    SubscriptionService.listen(_onPremiumChanged);
    // 第十七版：免費版才走廣告同意（UMP）流程並初始化廣告；不等它完成。
    if (!isPremium) unawaited(AdsService.startConsentAndAds());
    AnalyticsService.setUserProperties(isPremium: isPremium);
    await loadFreeDaily();
    stats = await _statsRepository.loadStats();
    reminderEnabled = await _progressRepository.loadReminderEnabled();
    final reminderTime = await _progressRepository.loadReminderTime();
    reminderHour = reminderTime.$1;
    reminderMinute = reminderTime.$2;
    // 通知排程失敗絕不能中斷 initialize()，否則畫面會一直卡在載入中
    // （第 9～10 版 Crashlytics 回報的 NotificationService.requestPermission 當機）。
    // 啟動時也不再請求通知權限：使用者開啟每日提醒時（setReminder）已經問過，
    // 啟動時沒有使用者操作、Activity 可能還沒就緒，正是出錯的時機。
    try {
      if (reminderEnabled) {
        // 重新排程一次，確保裝置重開機等情況下提醒仍然有效。
        await NotificationService.scheduleDailyReminder(
            hour: reminderHour, minute: reminderMinute);
      }
    } catch (e) {
      debugPrint('每日提醒重新排程失敗（不影響 App）：$e');
    }
    // 久未使用提醒：不受使用者是否關閉每日提醒影響，每次啟動都重新
    // 排到 3 天後，只要持續正常使用就永遠不會真的跳出來。
    try {
      await NotificationService.rescheduleInactivityReminder();
    } catch (e) {
      debugPrint('久未使用提醒排程失敗（不影響 App）：$e');
    }
    datasets = await _wordRepository.loadAllDatasets();
    datasets.addAll(await _customDatasetRepository.loadAll());
    settings = await _progressRepository.loadSettings();
    // 統計與當機報告預設不蒐集；確認地區或使用者同意後才打開（不等它完成）。
    // 使用者屬性在關閉時設定會被忽略，所以打開後再設一次。
    unawaited(UsageConsent.applyOnStart(() => settings.shareUsage).then(
        (_) => AnalyticsService.setUserProperties(isPremium: isPremium)));
    await _applyVoiceIfNeeded();
    await _ttsService.setRate(settings.speechRate);

    for (final dataset in datasets) {
      _starredSets[dataset.id] =
          await _progressRepository.loadStarred(dataset.id);
      final saved = await _progressRepository.loadProgress(dataset.id);
      // 存檔的清單若含有目前不能聽的字（例如試用／訂閱已結束，清單還是整份），
      // 或超出教材範圍，就依目前免費範圍重建（v37）。
      final allowed = unlockedCount(dataset);
      final valid = saved.playlist.isNotEmpty &&
          saved.playlist.every((i) => i >= 0 && i < allowed);
      _playbackStates[dataset.id] = valid
          ? saved
          : _rebuildPlaylist(dataset, _starredSets[dataset.id]!);
    }

    isLoading = false;
    _updateNowPlaying();
    notifyListeners();
    unawaited(applyWidgetStarOps());
    unawaited(_refreshReminders());
    unawaited(refreshReviewDue());
    // 0.3.0：從提醒的「▶ 開始朗讀」按鈕開啟 App 時，直接開始巡航。
    if (_pendingStart || await NotificationService.launchedByStartAction()) {
      _pendingStart = false;
      unawaited(startCruise());
    }
  }

  /// 依照 settings.voiceId 重新把先前選定的語音套用到 TTS 引擎，
  /// 確保「語音測試/預覽」頁選好的語音，在 App 重開之後還是有效
  /// （不然選好的語音只會在當次執行期間生效）。
  Future<void> _applyVoiceIfNeeded() async {
    final voiceId = settings.voiceId;
    if (voiceId == null) return;
    try {
      final voices = await _ttsService.getVoices();
      final match = voices.firstWhere(
        (v) => v['name'] == voiceId,
        orElse: () => <String, String>{},
      );
      if (match.isNotEmpty) {
        await _ttsService.setVoice(match);
      }
    } catch (_) {
      // 找不到裝置上對應的語音（例如換了手機）就略過，改用系統預設語音。
    }
  }

  DatasetPlaybackState _rebuildPlaylist(
      WordDataset dataset, Set<int> starred) {
    final playlist = PlaylistBuilder.build(
      totalCount: dataset.items.length,
      starredIndices: starred,
      scopeMode: settings.scopeMode,
      allowedCount: unlockedCount(dataset),
    );
    return DatasetPlaybackState(playlist: playlist, currentStep: 0);
  }

  /// 看完一次獎勵廣告（或廣告載入失敗／無填充）後呼叫：目前教材多開 20 個並保留。
  /// 已開到前 1/3 時不解鎖，回傳 false。
  Future<bool> unlockMoreViaRewardedAd() async {
    final dataset = currentDataset;
    if (!canUnlockMoreWithAd) return false;
    _adUnlocks = _adUnlocks.withUnlock(dataset.id);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AdUnlocks.prefsKey, _adUnlocks.toJsonString());
    } catch (e) {
      debugPrint('看廣告解鎖寫入失敗：$e');
    }
    _playbackStates[dataset.id] = _rebuildPlaylist(dataset, currentStarred);
    await _persistCurrentProgress();
    notifyListeners();
    return true;
  }

  Future<PurchaseOutcome> purchasePremiumPackage(dynamic package) async {
    final packageId = _packageIdOf(package);
    AnalyticsService.purchaseStart(packageId);
    // Google Play 付款畫面會暫時離開 App，回來時不要跳開啟應用程式廣告。
    AdsService.skipNextAppOpenAd();
    final outcome = await SubscriptionService.purchase(package);
    final success = outcome == PurchaseOutcome.success;
    if (success) {
      isPremium = true;
      AdsService.adsEnabled = false;
      AnalyticsService.purchaseSuccess(packageId);
      if (_hasFreeTrial(package)) AnalyticsService.trialStart(packageId);
      AnalyticsService.setUserProperties(isPremium: true);
      // 訂閱成功後，所有教材的播放清單都要重新建構成完整版（不再受限）。
      for (final dataset in datasets) {
        _playbackStates[dataset.id] =
            _rebuildPlaylist(dataset, _starredSets[dataset.id] ?? {});
      }
      notifyListeners();
    }
    return outcome;
  }

  void _onPremiumChanged(bool premium) {
    if (premium == isPremium) return;
    isPremium = premium;
    AdsService.adsEnabled = !premium;
    // 還在啟動中：清單稍後由 initialize() 依新狀態建立。
    if (isLoading) return;
    if (!premium) unawaited(AdsService.startConsentAndAds());
    AnalyticsService.setUserProperties(isPremium: premium);
    for (final dataset in datasets) {
      final state = _playbackStates[dataset.id];
      final allowed = unlockedCount(dataset);
      // 升級：整份重建；到期：只重建含有不能聽的字的清單。
      if (premium ||
          state == null ||
          state.playlist.any((i) => i >= allowed)) {
        _playbackStates[dataset.id] =
            _rebuildPlaylist(dataset, _starredSets[dataset.id] ?? {});
      }
    }
    _updateNowPlaying();
    notifyListeners();
  }

  static bool _hasFreeTrial(dynamic package) {
    try {
      return PaywallOffer.trialDays((package as Package).storeProduct) != null;
    } catch (_) {
      return false;
    }
  }

  static String _packageIdOf(dynamic package) {
    try {
      return package.identifier as String;
    } catch (_) {
      return 'unknown';
    }
  }

  /// 取得指定教材「已學習」（曾被朗讀過）的項目數，供學習統計畫面使用。
  Future<int> learnedCountForDataset(String datasetId) =>
      _statsRepository.learnedCountForDataset(datasetId);

  /// 匯入一份新的自訂教材：存檔、加進目前的教材清單，並幫它初始化
  /// 播放狀態（跟 initialize() 裡對內建教材做的事一樣）。
  Future<void> addCustomDataset(WordDataset dataset) async {
    await _customDatasetRepository.save(dataset);
    AnalyticsService.importCsv(dataset.items.length);
    datasets.add(dataset);
    _starredSets[dataset.id] = <int>{};
    _playbackStates[dataset.id] = _rebuildPlaylist(dataset, <int>{});
    notifyListeners();
  }

  // ---- 備份與還原（格式見 LearningBackup） ----

  /// 打包目前的學習紀錄（★、聽過、複習、播放位置、設定、連續天數、自訂教材）。
  Future<Map<String, Object?>> buildBackup() async {
    await applyWidgetStarOps();
    await _persistCurrentProgress();
    final prefs = await SharedPreferences.getInstance();
    final review = <String, List<int>>{};
    try {
      final m = jsonDecode(prefs.getString(SpacedReview.cardsKey) ?? '{}')
          as Map<String, dynamic>;
      m.forEach((k, v) {
        if (v is List) review[k] = [for (final x in v) x is int ? x : 0];
      });
    } catch (_) {}
    Map<String, Object?>? savedSettings;
    try {
      final raw = prefs.getString('settings_v1');
      if (raw != null) savedSettings = (jsonDecode(raw) as Map).cast();
    } catch (_) {}
    return LearningBackup.build(
      datasets: datasets,
      starred: _starredSets,
      learnedKeys: prefs.getStringList(SpacedReview.learnedKey) ?? const [],
      review: review,
      progress: {
        for (final e in _playbackStates.entries)
          e.key: DatasetPlaybackJson(
              e.value.playlist, e.value.currentStep, e.value.cycleCount)
      },
      settings: savedSettings,
      streakDays: stats.streakDays,
      streakLast: stats.streakLast,
      now: DateTime.now(),
    );
  }

  /// 從備份補上沒有的紀錄，不覆蓋已有的；免費版 ★ 照 30 上限。
  Future<RestorePlan> restoreBackup(Map<String, Object?> data) async {
    await applyWidgetStarOps();
    if (isPlaying) stopCruise();
    final prefs = await SharedPreferences.getInstance();

    final newCustom = LearningBackup.missingCustomDatasets(
        data, datasets.map((d) => d.id));
    for (final d in newCustom) {
      await _customDatasetRepository.save(d);
      datasets.add(d);
      _starredSets[d.id] = <int>{};
    }

    final learned = prefs.getStringList(SpacedReview.learnedKey) ?? <String>[];
    Map<String, dynamic> cards = {};
    try {
      cards = jsonDecode(prefs.getString(SpacedReview.cardsKey) ?? '{}')
          as Map<String, dynamic>;
    } catch (_) {}
    final plan = LearningBackup.plan(
      data,
      datasets: datasets,
      starred: _starredSets,
      learnedKeys: learned.toSet(),
      reviewKeys: cards.keys.toSet(),
      progressDatasets: {
        for (final d in datasets)
          if (prefs.containsKey('progress_v1_${d.id}')) d.id
      },
      starRoom: isPremium
          ? null
          : max(0, FreeTierRules.starredLimit - totalStarredCount),
    );
    plan.customDatasets = newCustom.length;

    for (final e in plan.starred.entries) {
      final set = {...?_starredSets[e.key], ...e.value};
      _starredSets[e.key] = set;
      await _progressRepository.saveStarred(e.key, set);
    }
    if (plan.learned.isNotEmpty) {
      await prefs.setStringList(
          SpacedReview.learnedKey, [...learned, ...plan.learned]);
    }
    if (plan.review.isNotEmpty) {
      await prefs.setString(SpacedReview.cardsKey,
          jsonEncode({...cards, ...plan.review}));
    }
    if (plan.streakDays > 0 &&
        (prefs.getInt('stats_streak_days_v1') ?? 0) == 0) {
      await prefs.setInt('stats_streak_days_v1', plan.streakDays);
      await prefs.setString('stats_streak_last_v1', plan.streakLast!);
    } else {
      plan.streakDays = 0;
    }

    // 播放清單：這支手機沒存過的才用備份的位置；不合目前免費範圍就重建。
    for (final d in datasets) {
      final p = plan.progress[d.id];
      final allowed = unlockedCount(d);
      if (p != null && p.playlist.every((i) => i < allowed)) {
        _playbackStates[d.id] = DatasetPlaybackState(
            playlist: p.playlist,
            currentStep: p.currentStep,
            cycleCount: p.cycleCount);
        await _progressRepository.saveProgress(d.id, _playbackStates[d.id]!);
      } else if (!_playbackStates.containsKey(d.id) ||
          (plan.starred.containsKey(d.id) &&
              (settings.scopeMode == ScopeMode.starredRandom ||
                  settings.scopeMode == ScopeMode.starredSequential))) {
        _playbackStates[d.id] = _rebuildPlaylist(d, _starredSets[d.id]!);
        await _progressRepository.saveProgress(d.id, _playbackStates[d.id]!);
      }
    }

    // 設定：這支手機從沒改過設定才套用（統計同意不還原，照這支手機的地區／選擇）。
    final s = plan.settings;
    if (s != null && !prefs.containsKey('settings_v1')) {
      try {
        await updateSettings(PlaybackSettings.fromJson({...s})
            .copyWith(shareUsage: settings.shareUsage));
      } catch (_) {
        plan.settings = null;
      }
    } else {
      plan.settings = null;
    }

    stats = await _statsRepository.loadStats();
    _updateNowPlaying();
    notifyListeners();
    unawaited(refreshReviewDue());
    return plan;
  }

  /// 刪除一份自訂教材。如果使用者當下正切在這份教材上，會自動切回
  /// 第一份教材，避免畫面停留在一份已經不存在的教材上。
  Future<void> removeCustomDataset(String datasetId) async {
    final removingCurrent = currentDataset.id == datasetId;
    // 正在播的教材被刪掉時先停止，不要自動接著播第一份教材（v37）。
    if (removingCurrent && isPlaying) stopCruise();
    await _customDatasetRepository.delete(datasetId);
    datasets.removeWhere((d) => d.id == datasetId);
    _starredSets.remove(datasetId);
    _playbackStates.remove(datasetId);
    if (removingCurrent) {
      currentDatasetIndex = 0;
    } else if (currentDatasetIndex >= datasets.length) {
      currentDatasetIndex = datasets.length - 1;
    }
    notifyListeners();
  }

  Future<bool> restorePremium() async {
    AdsService.skipNextAppOpenAd();
    final restored = await SubscriptionService.restorePurchases();
    if (restored) {
      isPremium = true;
      AdsService.adsEnabled = false;
      AnalyticsService.setUserProperties(isPremium: true);
      for (final dataset in datasets) {
        _playbackStates[dataset.id] =
            _rebuildPlaylist(dataset, _starredSets[dataset.id] ?? {});
      }
      notifyListeners();
    }
    return restored;
  }

  /// 設定/更新每日複習提醒。enabled=false 時會取消排程。
  /// 打開時先確認通知權限：系統會問就問；拒絕或系統已不再詢問（此時帶去
  /// 通知設定頁）→ 開關維持關閉。
  Future<void> setReminder({
    required bool enabled,
    required int hour,
    required int minute,
  }) async {
    reminderEnabled = enabled;
    reminderHour = hour;
    reminderMinute = minute;
    notifyListeners(); // 先更新畫面，避免使用者覺得沒反應；儲存/排程在背景繼續處理。

    if (enabled) {
      final granted =
          await NotificationService.ensurePermission(openSettingsIfBlocked: true);
      if (!granted) {
        await _turnOffReminderAfterDenied();
        return;
      }
    }

    await _progressRepository.saveReminderSettings(
        enabled: enabled, hour: hour, minute: minute);

    if (enabled) {
      await NotificationService.scheduleDailyReminder(hour: hour, minute: minute);
    } else {
      await NotificationService.cancelReminder();
    }
  }

  Future<void> _turnOffReminderAfterDenied() async {
    reminderEnabled = false;
    notifyListeners();
    await _progressRepository.saveReminderSettings(
        enabled: false, hour: reminderHour, minute: reminderMinute);
    await NotificationService.cancelReminder();
  }

  void switchDataset(int index) {
    stopCruise();
    currentDatasetIndex = index;
    AnalyticsService.datasetSwitch(currentDataset.id);
    notifyListeners();
  }

  Future<void> updateSettings(PlaybackSettings newSettings) async {
    final scopeChanged = newSettings.scopeMode != settings.scopeMode;
    final voiceChanged = newSettings.voiceId != settings.voiceId;
    final rateChanged = newSettings.speechRate != settings.speechRate;
    final nowPlayingChanged =
        newSettings.showTranslation != settings.showTranslation;
    settings = newSettings;
    if (nowPlayingChanged) _updateNowPlaying();
    await _progressRepository.saveSettings(settings);
    if (voiceChanged) {
      await _applyVoiceIfNeeded();
    }
    if (rateChanged) {
      await _ttsService.setRate(settings.speechRate);
    }
    if (scopeChanged) {
      // 範圍模式改變時，該教材要重新建構播放清單。
      final dataset = currentDataset;
      _playbackStates[dataset.id] =
          _rebuildPlaylist(dataset, currentStarred);
      await _progressRepository.saveProgress(
          dataset.id, _playbackStates[dataset.id]!);
    }
    notifyListeners();
  }

  /// 切換目前單字的 ★。免費版合計已滿 30 個時不加入，回傳
  /// [StarToggleResult.limitReached]（畫面顯示付費牆）。
  Future<StarToggleResult> toggleStarCurrent() async {
    // v39：先套用小工具上按的 ★，App 這次的操作才是最後一個。
    await applyWidgetStarOps();
    final dataset = currentDataset;
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return StarToggleResult.removed;
    final idx = state.playlist[state.currentStep % state.playlist.length];

    final starred = Set<int>.from(currentStarred);
    final StarToggleResult result;
    if (starred.contains(idx)) {
      starred.remove(idx);
      result = StarToggleResult.removed;
    } else {
      if (!canAddStar) {
        AnalyticsService.hitFreeLimit('starred');
        return StarToggleResult.limitReached;
      }
      starred.add(idx);
      result = StarToggleResult.added;
      AnalyticsService.starWord(dataset.id);
      unawaited(ReviewService.recordPositive());
    }
    _starredSets[dataset.id] = starred;
    await _progressRepository.saveStarred(dataset.id, starred);

    // 如果目前是「僅不熟悉」模式,拿掉星號後播放清單要重建。
    if (settings.scopeMode == ScopeMode.starredRandom ||
        settings.scopeMode == ScopeMode.starredSequential) {
      _playbackStates[dataset.id] = _rebuildPlaylist(dataset, starred);
      await _progressRepository.saveProgress(
          dataset.id, _playbackStates[dataset.id]!);
    }
    notifyListeners();
    return result;
  }

  // --- V2 Practical English 相容掛勾（SPEC §3、§9.2）；不改變 V1 既有行為 ---

  /// 某份教材目前的 ★ index 集合（唯讀副本）。
  Set<int> starredIndexesFor(String datasetId) =>
      Set<int>.unmodifiable(_starredSets[datasetId] ?? const <int>{});

  /// Practical English 標記／取消弱字時寫回 V1 ★：與 [toggleStarCurrent]
  /// 相同的存檔與播放清單重建方式，key 與資料格式不變。
  Future<void> replaceStarredFromPracticalEnglish(
      String datasetId, Set<int> starred) async {
    final matches = datasets.where((d) => d.id == datasetId);
    if (matches.isEmpty) return;
    final dataset = matches.first;
    final updated = Set<int>.from(starred);
    _starredSets[dataset.id] = updated;
    await _progressRepository.saveStarred(dataset.id, updated);
    if (settings.scopeMode == ScopeMode.starredRandom ||
        settings.scopeMode == ScopeMode.starredSequential) {
      _playbackStates[dataset.id] = _rebuildPlaylist(dataset, updated);
      await _progressRepository.saveProgress(
          dataset.id, _playbackStates[dataset.id]!);
    }
    notifyListeners();
  }

  /// 這個項目實際要顯示/朗讀的翻譯語言。內建教材跟著介面語言，
  /// 自訂教材用匯入時選的語言；該語言還沒翻譯時退回中文。
  String meaningLocaleFor(WordItem word) {
    final preferred = currentDataset.builtIn
        ? BackgroundL10n.translationKey()
        : currentDataset.primaryLocale;
    return word.resolveLocale(preferred);
  }

  /// 英文介面（含不支援語言）下，內建教材沒有對應翻譯，不顯示也不朗讀翻譯
  /// （不能退回中文給英文介面的使用者看）。
  ///
  /// 第 11 版起改為逐項判斷：非中文介面（泰、阿…）若某個內建項目還沒有
  /// 該語言翻譯，也不顯示、不朗讀（不退回中文），讓教材翻譯可以分批補齊。
  bool _hideBuiltInTranslationFor(WordItem word) {
    if (!currentDataset.builtIn) return false;
    final key = BackgroundL10n.translationKey();
    if (key == 'en') return true;
    return !key.startsWith('zh') && !word.translations.containsKey(key);
  }

  /// 右到左書寫的語言（阿拉伯文等）。單字卡依「內容的語言」決定文字方向，
  /// 不是依介面語言：阿拉伯文介面下英文單字仍左到右，中文介面下匯入的
  /// 阿拉伯文翻譯仍右到左（標點與括號位置才會正確）。
  static bool isRtlLanguage(String code) {
    final lang = code.split(RegExp('[-_]')).first.toLowerCase();
    return const {'ar', 'he', 'iw', 'fa', 'ur'}.contains(lang);
  }

  bool get wordIsRtl => isRtlLanguage(currentDataset.wordLocale);

  bool meaningIsRtl(WordItem word) => isRtlLanguage(meaningLocaleFor(word));

  /// 手機是否有這個語言的朗讀語音（匯入畫面用）。
  Future<bool> isTtsLanguageAvailable(String languageCode) =>
      _ttsService.isLanguageAvailable(languageCode);

  /// 匯入畫面選語言時的語音檢查（可用／沒有／無法確認）。
  Future<TtsLanguageStatus> checkTtsLanguage(String languageCode) =>
      _ttsService.checkLanguage(languageCode);

  String meaningOf(WordItem word) =>
      _hideBuiltInTranslationFor(word) ? '' : word.meaningFor(meaningLocaleFor(word));

  /// 同步目前單字/播放狀態到鎖屏與通知列顯示（背景播放時看得到）。
  /// 0.3.1：封面是固定的無字綠底（見 CoverArt.lockScreen）。
  /// 連續快速換字時只送最後一次（世代編號比對），避免舊字蓋掉新字。
  int _nowPlayingGen = 0;

  void _updateNowPlaying() {
    final word = currentWord;
    if (word == null || _audioHandler == null) return;
    final gen = ++_nowPlayingGen;
    final state = currentPlaybackState;
    var title = word.word;
    var meaning = settings.showTranslation ? meaningOf(word) : '';
    // v30：念例句時鎖屏／通知列改顯示例句（＋翻譯），換字後回到單字。
    final example = settings.speakExample ? currentExampleText : null;
    if (example != null) {
      title = example;
      meaning = settings.showTranslation
          ? (currentExampleTranslation ?? '')
          : '';
    }
    final index = state.playlist.isEmpty ? 0 : state.currentStep + 1;
    final total = state.playlist.length;
    final playing = isPlaying;

    void push(Uri? art) {
      if (gen != _nowPlayingGen) return;
      _audioHandler?.updateNowPlaying(
        word: title,
        meaning: meaning,
        playing: playing,
        currentIndex: index,
        totalCount: total,
        artUri: art,
      );
    }

    _scheduleReminderRefresh();
    CoverArt.lockScreen()
        .timeout(const Duration(seconds: 2))
        .then(push, onError: (_) => push(null));
  }

  Future<void> _persistCurrentProgress() async {
    final dataset = currentDataset;
    await _progressRepository.saveProgress(
        dataset.id, _playbackStates[dataset.id]!);
  }

  /// [fromCruise] 只給巡航自動播放迴圈內部呼叫使用。使用者手動按「下一個」
  /// 時會先暫停巡航（避免跟自動播放的計時器同時搶著推進進度，
  /// 導致偶爾跳兩個單字、或巡航按鈕狀態跟實際播放狀況對不起來）。
  Future<void> next({bool speak = true, bool fromCruise = false}) async {
    if (!fromCruise && isPlaying) {
      stopCruise();
    }
    final dataset = currentDataset;
    var state = currentPlaybackState;
    if (state.playlist.isEmpty) return;
    var nextStep = state.currentStep + 1;
    var cycleCount = state.cycleCount;
    var cycleCompleted = false;
    if (nextStep >= state.playlist.length) {
      nextStep = 0;
      cycleCount += 1;
      cycleCompleted = true;
      // 每輪播完重新洗牌（若是隨機模式）。
      final reshuffled = _rebuildPlaylist(dataset, currentStarred);
      state = reshuffled.copyWith(currentStep: 0, cycleCount: cycleCount);
    } else {
      state = state.copyWith(currentStep: nextStep);
    }
    _playbackStates[dataset.id] = state;
    await _persistCurrentProgress();
    _updateNowPlaying();
    notifyListeners();
    if (cycleCompleted) {
      AnalyticsService.roundComplete(dataset.id, cycleCount);
      unawaited(ReviewService.recordPositive()); // 只記；停下播放時才請求評分
      var promptShown = false;
      if (!isPremium && !currentDatasetFullyUnlocked) {
        // 免費範圍整輪聽完、後面還有鎖住的字。
        // 每天第一次：請首頁跳出「看廣告 +20／免費試用」卡片，這一輪不放插頁廣告。
        // hit_free_limit 也只在這時記（v37：20 字一輪，每輪都記會灌爆事件數）。
        promptShown = await _markFreeRangePromptToday();
        if (promptShown) {
          AnalyticsService.hitFreeLimit('words');
          freeRangePromptTick++;
          notifyListeners();
        }
      }
      if (!isPremium && !promptShown) {
        // 免費版：每輪播完一次插頁廣告。App 在前景才會立刻顯示；
        // 鎖屏/背景收聽時先記下，等使用者回到 App 再顯示（AdMob 政策）。
        AdsService.onRoundComplete();
      }
    }
    if (speak) await _speakCurrent();
  }

  Future<void> previous({bool speak = true}) async {
    if (isPlaying) {
      stopCruise();
    }
    final dataset = currentDataset;
    final state = currentPlaybackState;
    if (state.playlist.isEmpty) return;
    final prevStep =
        (state.currentStep - 1 + state.playlist.length) % state.playlist.length;
    _playbackStates[dataset.id] = state.copyWith(currentStep: prevStep);
    await _persistCurrentProgress();
    _updateNowPlaying();
    notifyListeners();
    if (speak) await _speakCurrent();
  }

  Future<void> jumpTo(int oneBasedNumber) async {
    if (isPlaying) stopCruise();
    final dataset = currentDataset;
    final state = currentPlaybackState;
    final targetIndex = oneBasedNumber - 1;
    final maxAllowed = unlockedCount(dataset);
    if (targetIndex < 0 || targetIndex >= maxAllowed) return;
    final posInPlaylist = state.playlist.indexOf(targetIndex);
    final step = posInPlaylist >= 0 ? posInPlaylist : 0;
    _playbackStates[dataset.id] = state.copyWith(currentStep: step);
    await _persistCurrentProgress();
    _updateNowPlaying();
    notifyListeners();
    await _speakCurrent();
  }

  Future<void> replay() async {
    if (isPlaying) stopCruise();
    await _speakCurrent();
  }

  Future<void> _speakCurrent() async {
    final gen = ++_speakGen;
    // V2 正在朗讀時先停止 V2；V1 已是擁有者時不等待（時序與原本相同）。
    if (!playbackCoordinator.isCurrent(_v1Lease)) {
      final lease = await playbackCoordinator.claim(PlaybackOwner.v1);
      if (!playbackCoordinator.isCurrent(lease)) return;
      _v1Lease = lease;
      if (gen != _speakGen) return;
    }
    // 上一個單字還在念（手動快速切換）：先確實停止，再念新的。
    if (_speechActive) {
      await _ttsService.stop();
      if (gen != _speakGen) return;
    }
    final word = currentWord;
    if (word == null) return;
    _speechActive = true;
    try {
      await _speakWord(word, gen);
    } finally {
      if (gen == _speakGen) {
        _speechActive = false;
        if (!isPlaying) _releaseV1Playback();
      }
    }
  }

  Future<void> _speakWord(WordItem word, int gen) async {
    for (var i = 0; i < settings.repeatCount; i++) {
      // 第一欄語言：內建教材固定英文；自訂教材依匯入時選的語言朗讀。
      await _ttsService.speak(word.word,
          languageCode: currentDataset.wordLocale);
      if (gen != _speakGen) return;
    }
    if (settings.readMode == ReadMode.bilingual &&
        !_hideBuiltInTranslationFor(word)) {
      final locale = meaningLocaleFor(word);
      // 「〜」「~」「…」是釋義裡的占位符號，部分 TTS 引擎會把它念成
      // 「から」「물결」之類的字，朗讀前先拿掉（畫面顯示不受影響）。
      final spoken = word
          .meaningFor(locale)
          .replaceAll(RegExp(r'[〜～~…]'), ' ')
          .trim();
      if (spoken.isNotEmpty) {
        await _ttsService.speak(spoken, languageCode: locale);
        if (gen != _speakGen) return;
      }
    }
    if (settings.speakExample) {
      await _speakExample(word, gen);
      if (gen != _speakGen) return;
    }
    final state = currentPlaybackState;
    if (state.playlist.isNotEmpty) {
      final idx = state.playlist[state.currentStep % state.playlist.length];
      stats = await _statsRepository.markLearned(currentDataset.id, idx);
      notifyListeners();
    }
  }

  // ---- v29：單字念完接著念例句（設定「朗讀例句」，預設關） ----
  Future<SentenceRepository?>? _exampleRepo;
  WordRefIndex? _exampleIndex;
  List<WordDataset>? _exampleIndexSource;
  int _exampleIndexLength = -1;
  final Random _exampleRandom = Random();

  Future<SentenceRepository?> _loadExampleRepo() async {
    try {
      final repo = SentenceRepository();
      await repo.load();
      return repo;
    } catch (_) {
      _exampleRepo = null; // 下次再試
      return null;
    }
  }

  /// 目前單字可念的例句：照實用英文的免費規則（規則 A＋每天 5 句），
  /// 主要詞優先、隨機挑一句；沒有可用的句子就回傳 null（不跳付費牆）。
  @visibleForTesting
  Future<Sentence?> exampleSentenceFor(WordItem word) async {
    if (!PracticalEnglishRelease.enabled) return null;
    final pool = await _accessibleExamples(word);
    final usable = pool.where((s) => canUsePeSentence(s.id)).toList();
    if (usable.isEmpty) return null;
    return usable[_exampleRandom.nextInt(usable.length)];
  }

  /// 目前教材這個字符合規則 A 的例句（主要詞優先；不計每日句數）。
  Future<List<Sentence>> _accessibleExamples(WordItem word,
      {WordDataset? dataset}) async {
    if (!PracticalEnglishRelease.enabled) return const [];
    final repo = await (_exampleRepo ??= _loadExampleRepo());
    if (repo == null) return const [];
    if (_exampleIndex == null ||
        !identical(_exampleIndexSource, datasets) ||
        _exampleIndexLength != datasets.length) {
      _exampleIndex = WordRefIndex.build(datasets);
      _exampleIndexSource = datasets;
      _exampleIndexLength = datasets.length;
    }
    final access = SentenceAccess(_exampleIndex!, unlockedCount);
    final ref = WordRef.of(dataset ?? currentDataset, word);
    final accessible =
        repo.sentencesForWord(ref).where(access.isAccessible).toList();
    final primary = accessible.where((s) => s.wordIds.contains(ref)).toList();
    return primary.isNotEmpty ? primary : accessible;
  }

  String? _exampleWordId;
  String? _exampleText;
  SentenceTranslation? _exampleTranslation;

  /// 首頁顯示：目前單字最近念過的例句（換字後自動不顯示）。
  String? get currentExampleText =>
      _exampleWordId != null && _exampleWordId == currentWord?.id
          ? _exampleText
          : null;
  String? get currentExampleTranslation =>
      currentExampleText == null ? null : _exampleTranslation?.text;
  bool get currentExampleTranslationIsRtl =>
      _exampleTranslation?.code.startsWith('ar') ?? false;

  Future<void> _speakExample(WordItem word, int gen) async {
    final sentence = await exampleSentenceFor(word);
    if (sentence == null || gen != _speakGen) return;
    await recordPeSentence(sentence.id);
    final t = sentence.translationFor(BackgroundL10n.translationKey());
    _exampleWordId = word.id;
    _exampleText = sentence.sentenceText;
    _exampleTranslation = t;
    notifyListeners();
    _updateNowPlaying();
    await _ttsService.speak(sentence.sentenceText,
        languageCode: sentence.targetLanguage);
    if (gen != _speakGen || !settings.speakExampleTranslation) return;
    if (t == null) return;
    final lang = PeLanguages.lookup(t.code);
    await _ttsService.speak(t.text, languageCode: lang?.ttsCode ?? t.code);
  }

  Future<void> togglePlay() async {
    if (isPlaying) {
      stopCruise(userPaused: true);
    } else {
      await startCruise();
    }
  }

  Future<void> startCruise() async {
    if (isPlaying) return;
    isPlaying = true;
    _sessionWords = 0;
    _sessionStart = _now();
    AnalyticsService.playStart(currentDataset.id);
    unawaited(markFirstPlay());
    unawaited(_askNotificationPermissionOnce());
    _updateNowPlaying();
    notifyListeners();
    await _cruiseLoop();
  }

  /// 每日提醒預設開啟，但 Android 13+／iOS 要使用者同意通知權限才會跳出。
  /// 啟動時不問（v9～10 當機教訓），改在使用者第一次按播放（有使用者操作、
  /// Activity 已就緒）時問一次；拒絕 → 提醒開關變關閉，之後在統計頁再打開時會再問。
  Future<void> _askNotificationPermissionOnce() async {
    try {
      if (!reminderEnabled) return;
      final prefs = await SharedPreferences.getInstance();
      const key = 'notif_permission_asked_v1';
      if (prefs.getBool(key) ?? false) return;
      await prefs.setBool(key, true);
      final granted = await NotificationService.ensurePermission();
      if (!granted) await _turnOffReminderAfterDenied();
    } catch (e) {
      debugPrint('通知權限詢問失敗（不影響 App）：$e');
    }
  }

  // --- v34：新使用者免費試用提示（OnboardTrialPrompt）---
  int _sessionWords = 0;
  DateTime? _sessionStart;

  /// 該跳「免費試用」提示時遞增；首頁看到變化、畫面允許時才真的跳（一生一次）。
  int onboardTrialPromptTick = 0;

  /// 一次播放結束：記下是否「真的聽過」；使用者自己按停且在前景時，
  /// 該跳試用提示就通知首頁（這次不請求評分，避免疊在一起），否則照舊請求評分。
  Future<void> _endListeningSession(
      {required int words, required Duration? listened, required bool userPaused}) async {
    try {
      if (listened != null) {
        await OnboardTrialPrompt.recordSession(words: words, listened: listened);
      }
      if (userPaused &&
          !isPlaying &&
          WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed &&
          await OnboardTrialPrompt.isDue(isPremium: isPremium)) {
        onboardTrialPromptTick++;
        notifyListeners();
        return;
      }
    } catch (e) {
      debugPrint('試用提示判斷略過：$e');
    }
    await ReviewService.maybeAsk(); // 使用者停下＝自然的段落，條件到了才請求評分
  }

  /// [userPaused]：使用者自己按暫停（首頁播放鍵、鎖屏／通知列暫停）。
  /// 換教材、手動上一個／下一個、V2 接管等內部停止為 false。
  void stopCruise({bool userPaused = false}) {
    final words = _sessionWords;
    final start = _sessionStart;
    _sessionWords = 0;
    _sessionStart = null;
    isPlaying = false;
    _cruiseGen++;
    _speakGen++; // 讓正在進行的朗讀流程不再接著念重複/翻譯
    _speechActive = false;
    _cruiseTimer?.cancel();
    _ttsService.stop();
    _releaseV1Playback();
    _updateNowPlaying();
    notifyListeners();
    unawaited(_endListeningSession(
        words: words,
        listened: start == null ? null : _now().difference(start),
        userPaused: userPaused));
  }

  Future<void> _cruiseLoop() async {
    final gen = ++_cruiseGen;
    bool alive() => isPlaying && gen == _cruiseGen;
    while (alive()) {
      await _speakCurrent();
      if (!alive()) break;
      _sessionWords++;
      await Future.delayed(
          Duration(milliseconds: (settings.intervalSeconds * 1000).round()));
      if (!alive()) break;
      await next(speak: false, fromCruise: true);
    }
  }


  // ======== v40：搜尋單字、聽力測驗、智慧複習、睡眠定時 ========

  /// 任一份教材的翻譯（規則同 [meaningOf]，但不限目前教材）。
  String meaningIn(WordDataset ds, WordItem word) {
    if (!ds.builtIn) return word.meaningFor(ds.primaryLocale);
    final key = BackgroundL10n.translationKey();
    if (key == 'en') return '';
    if (!key.startsWith('zh') && !word.translations.containsKey(key)) return '';
    return word.meaningFor(word.resolveLocale(key));
  }

  bool meaningIsRtlIn(WordDataset ds, WordItem word) => isRtlLanguage(
      ds.builtIn ? BackgroundL10n.translationKey() : ds.primaryLocale);

  /// 是否在免費範圍內（訂閱＝整份）。
  bool isUnlocked(WordDataset ds, int index) => index < unlockedCount(ds);

  WordDataset? datasetById(String id) {
    for (final d in datasets) {
      if (d.id == id) return d;
    }
    return null;
  }

  bool isStarredIn(String datasetId, int index) =>
      _starredSets[datasetId]?.contains(index) ?? false;

  /// 設定任一個字的 ★（搜尋、測驗、複習用）；免費版合計滿 30 個時不加入。
  Future<StarToggleResult> setStar(String datasetId, int index, bool on) async {
    final dataset = datasetById(datasetId);
    if (dataset == null) return StarToggleResult.removed;
    final starred = Set<int>.from(_starredSets[datasetId] ?? const <int>{});
    if (on == starred.contains(index)) {
      return on ? StarToggleResult.added : StarToggleResult.removed;
    }
    if (on) {
      if (!canAddStar) {
        AnalyticsService.hitFreeLimit('starred');
        return StarToggleResult.limitReached;
      }
      starred.add(index);
      AnalyticsService.starWord(datasetId);
    } else {
      starred.remove(index);
    }
    await replaceStarredFromPracticalEnglish(datasetId, starred);
    return on ? StarToggleResult.added : StarToggleResult.removed;
  }

  /// 單獨念一個字（搜尋、測驗、複習）。會先停掉巡航與實用英文的朗讀。
  /// [withMeaning]：接著念翻譯（有翻譯時）。
  Future<void> speakItem(WordDataset ds, WordItem word,
      {bool withMeaning = false}) async {
    if (isPlaying) stopCruise();
    final gen = ++_speakGen;
    if (!playbackCoordinator.isCurrent(_v1Lease)) {
      final lease = await playbackCoordinator.claim(PlaybackOwner.v1);
      if (!playbackCoordinator.isCurrent(lease)) return;
      _v1Lease = lease;
    }
    if (gen != _speakGen) return;
    await _ttsService.stop();
    if (gen != _speakGen) return;
    _speechActive = true;
    try {
      await _ttsService.speak(word.word, languageCode: ds.wordLocale);
      if (withMeaning && gen == _speakGen) {
        final m = meaningIn(ds, word).replaceAll(RegExp(r'[〜～~…]'), ' ').trim();
        if (m.isNotEmpty) {
          await _ttsService.speak(m,
              languageCode: ds.builtIn
                  ? word.resolveLocale(BackgroundL10n.translationKey())
                  : ds.primaryLocale);
        }
      }
    } finally {
      if (gen == _speakGen) {
        _speechActive = false;
        if (!isPlaying) _releaseV1Playback();
      }
    }
  }

  void stopSpeaking() {
    _speakGen++;
    _speechActive = false;
    _ttsService.stop();
    if (!isPlaying) _releaseV1Playback();
  }

  /// 搜尋結果的例句：照實用英文規則 A（不計每日 5 句，只顯示不朗讀）。
  Future<List<Sentence>> examplesIn(WordDataset ds, WordItem word) =>
      _accessibleExamples(word, dataset: ds);

  /// 從這個字開始在首頁播放（切到該教材；字不在目前播放清單時從頭）。
  Future<void> playFromWord(WordDataset ds, int index) async {
    final di = datasets.indexWhere((d) => d.id == ds.id);
    if (di < 0 || !isUnlocked(ds, index)) return;
    if (di != currentDatasetIndex) switchDataset(di);
    await jumpTo(index + 1);
  }

  // ---- 智慧複習 ----
  final ReviewStore reviewStore = ReviewStore();
  bool _reviewLoaded = false;

  /// 首頁「今日複習」顯示的數字（-1＝還沒算）。
  int reviewDueCount = -1;

  bool _reviewAvailable(String key) {
    final cut = key.lastIndexOf(':');
    if (cut <= 0) return false;
    final ds = datasetById(key.substring(0, cut));
    final idx = int.tryParse(key.substring(cut + 1));
    return ds != null && idx != null && idx < ds.items.length && isUnlocked(ds, idx);
  }

  Future<ReviewPlan> buildReviewPlan() async {
    if (!_reviewLoaded) {
      await reviewStore.load();
      _reviewLoaded = true;
    }
    final starred = [
      for (final e in _starredSets.entries)
        for (final i in e.value) '${e.key}:$i',
    ];
    final plan = ReviewPlan.build(
      cards: reviewStore.cards,
      starred: starred,
      learned: await reviewStore.learnedKeys(),
      isAvailable: _reviewAvailable,
      today: reviewStore.today(),
      newAllowance: reviewStore.newAllowance,
    );
    if (reviewDueCount != plan.total) {
      reviewDueCount = plan.total;
      notifyListeners();
    }
    return plan;
  }

  Future<void> refreshReviewDue() async {
    try {
      await buildReviewPlan();
    } catch (e) {
      debugPrint('複習數量計算略過：$e');
    }
  }

  Future<ReviewCard> gradeReview(String key, bool remembered,
      {bool counted = true}) async {
    final card = await reviewStore.grade(key, remembered, counted: counted);
    AnalyticsService.featureUse('review', remembered ? 'remembered' : 'forgot');
    return card;
  }

  int? get reviewRemainingToday => reviewStore.remainingToday(premium: isPremium);

  /// 測驗答錯：加 ★（守免費 30 個上限）並排進明天的複習。
  Future<StarToggleResult> markQuizWrong(WordDataset ds, int index) async {
    try {
      if (!_reviewLoaded) {
        await reviewStore.load();
        _reviewLoaded = true;
      }
      await reviewStore.markWeak('${ds.id}:$index');
    } catch (e) {
      debugPrint('複習紀錄略過：$e');
    }
    return setStar(ds.id, index, true);
  }

  // ---- 睡眠定時 ----
  Timer? _sleepTimer;
  DateTime? sleepTimerEnd;

  /// [minutes] 為 null 或 0 ＝關閉。時間到停止單字巡航與實用英文播放。
  void setSleepTimer(int? minutes) {
    _sleepTimer?.cancel();
    _sleepTimer = null;
    if (minutes == null || minutes <= 0) {
      sleepTimerEnd = null;
    } else {
      sleepTimerEnd = _now().add(Duration(minutes: minutes));
      _sleepTimer = Timer(Duration(minutes: minutes), _onSleepTimer);
      AnalyticsService.featureUse('sleep_timer', '$minutes');
    }
    notifyListeners();
  }

  Future<void> _onSleepTimer() async {
    _sleepTimer = null;
    sleepTimerEnd = null;
    if (isPlaying) stopCruise();
    // 實用英文在播時：V1 取得所有權會叫它停，再馬上放掉。
    try {
      final lease = await playbackCoordinator.claim(PlaybackOwner.v1);
      playbackCoordinator.release(lease);
    } catch (_) {}
    await _ttsService.stop();
    notifyListeners();
  }

  @override
  void dispose() {
    _sleepTimer?.cancel();
    NotificationService.startRequests.removeListener(_onStartRequest);
    _reminderDebounce?.cancel();
    _cruiseTimer?.cancel();
    _widgetTimer?.cancel();
    _lifecycle?.dispose();
    super.dispose();
  }
}
