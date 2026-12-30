/// 播放範圍模式，對應原網頁版四種模式。
enum ScopeMode {
  allRandom, // 全部清單（隨機播放）
  allSequential, // 全部清單（依序播放）
  starredRandom, // 僅不熟悉（隨機播放）
  starredSequential, // 僅不熟悉（依序播放）
}

/// 朗讀內容模式。
enum ReadMode {
  englishOnly, // 純英文
  bilingual, // 英雙讀（先英文，再中文）
}

/// 0.3.0：首頁單字大小三段（小／中／大）。
enum WordSize { small, medium, large }

/// 0.3.0：外觀（跟隨系統／淺色／深色）。
enum AppearanceMode { system, light, dark }

/// 對應原網頁版的播放設定（語速、間隔、重複次數等）。
/// 這組設定是「全域」的，四份教材共用同一組朗讀偏好。
/// TTS 實際速率 0.4 = 正常語速，顯示為 1.0x；其他按比例換算（只改顯示，不改儲存值）。
const double kNormalSpeechRate = 0.4;

String formatSpeechRate(double rate) =>
    (rate / kNormalSpeechRate).toStringAsFixed(1);

class PlaybackSettings {
  final ScopeMode scopeMode;
  final ReadMode readMode;
  final int repeatCount; // 英文重複朗讀次數：1-3
  final bool speakOnManualNavigate; // 手動切換單字時是否發音
  final bool showTranslation; // 顯示中文翻譯
  final double intervalSeconds; // 單字間隔停頓（秒）
  final double speechRate; // 朗讀語速
  final String? voiceId; // 選定的語音（系統 TTS voice identifier）
  final bool settingsPanelExpanded; // 設定面板是否展開（記住上次狀態）
  final WordSize wordSize; // 0.3.0：首頁單字大小
  final AppearanceMode appearance; // 0.3.0：外觀（深色模式）
  final bool speakExample; // v29：單字念完接著念一句例句（預設關）
  final bool speakExampleTranslation; // v29：例句後念翻譯
  final bool widgetSpeakOnNext; // v38：桌面小工具按「下一個」時朗讀（預設關）
  final bool widgetHideMeaning; // v39：桌面小工具先藏翻譯，點一下才顯示（預設關）
  /// 分享匿名使用統計與當機報告：null＝使用者沒選過，依地區決定（見 UsageConsent）。
  final bool? shareUsage;

  const PlaybackSettings({
    this.scopeMode = ScopeMode.allRandom,
    this.readMode = ReadMode.bilingual,
    this.repeatCount = 2,
    this.speakOnManualNavigate = true,
    this.showTranslation = true,
    this.intervalSeconds = 1.5,
    this.speechRate = kNormalSpeechRate, // 新使用者預設 1.0x（v33）
    this.voiceId,
    this.settingsPanelExpanded = false,
    this.wordSize = WordSize.small,
    this.appearance = AppearanceMode.system,
    this.speakExample = false,
    this.speakExampleTranslation = true,
    this.widgetSpeakOnNext = false,
    this.widgetHideMeaning = false,
    this.shareUsage,
  });

  PlaybackSettings copyWith({
    ScopeMode? scopeMode,
    ReadMode? readMode,
    int? repeatCount,
    bool? speakOnManualNavigate,
    bool? showTranslation,
    double? intervalSeconds,
    double? speechRate,
    String? voiceId,
    bool clearVoiceId = false,
    bool? settingsPanelExpanded,
    WordSize? wordSize,
    AppearanceMode? appearance,
    bool? speakExample,
    bool? speakExampleTranslation,
    bool? widgetSpeakOnNext,
    bool? widgetHideMeaning,
    bool? shareUsage,
  }) {
    return PlaybackSettings(
      scopeMode: scopeMode ?? this.scopeMode,
      readMode: readMode ?? this.readMode,
      repeatCount: repeatCount ?? this.repeatCount,
      speakOnManualNavigate:
          speakOnManualNavigate ?? this.speakOnManualNavigate,
      showTranslation: showTranslation ?? this.showTranslation,
      intervalSeconds: intervalSeconds ?? this.intervalSeconds,
      speechRate: speechRate ?? this.speechRate,
      voiceId: clearVoiceId ? null : (voiceId ?? this.voiceId),
      settingsPanelExpanded:
          settingsPanelExpanded ?? this.settingsPanelExpanded,
      wordSize: wordSize ?? this.wordSize,
      appearance: appearance ?? this.appearance,
      speakExample: speakExample ?? this.speakExample,
      speakExampleTranslation:
          speakExampleTranslation ?? this.speakExampleTranslation,
      widgetSpeakOnNext: widgetSpeakOnNext ?? this.widgetSpeakOnNext,
      widgetHideMeaning: widgetHideMeaning ?? this.widgetHideMeaning,
      shareUsage: shareUsage ?? this.shareUsage,
    );
  }

  Map<String, dynamic> toJson() => {
        'scopeMode': scopeMode.index,
        'readMode': readMode.index,
        'repeatCount': repeatCount,
        'speakOnManualNavigate': speakOnManualNavigate,
        'showTranslation': showTranslation,
        'intervalSeconds': intervalSeconds,
        'speechRate': speechRate,
        'voiceId': voiceId,
        'settingsPanelExpanded': settingsPanelExpanded,
        'wordSize': wordSize.index,
        'appearance': appearance.index,
        'speakExample': speakExample,
        'speakExampleTranslation': speakExampleTranslation,
        'widgetSpeakOnNext': widgetSpeakOnNext,
        'widgetHideMeaning': widgetHideMeaning,
        'shareUsage': shareUsage,
      };

  factory PlaybackSettings.fromJson(Map<String, dynamic> json) {
    return PlaybackSettings(
      scopeMode: ScopeMode.values[json['scopeMode'] as int? ?? 0],
      readMode: ReadMode.values[json['readMode'] as int? ?? 1],
      repeatCount: json['repeatCount'] as int? ?? 2,
      speakOnManualNavigate: json['speakOnManualNavigate'] as bool? ?? true,
      showTranslation: json['showTranslation'] as bool? ?? true,
      intervalSeconds:
          (json['intervalSeconds'] as num?)?.toDouble() ?? 1.5,
      speechRate: (json['speechRate'] as num?)?.toDouble() ?? 0.9,
      voiceId: json['voiceId'] as String?,
      settingsPanelExpanded: json['settingsPanelExpanded'] as bool? ?? false,
      wordSize: _enumAt(WordSize.values, json['wordSize'], WordSize.small),
      appearance: _enumAt(
          AppearanceMode.values, json['appearance'], AppearanceMode.system),
      speakExample: json['speakExample'] as bool? ?? false,
      speakExampleTranslation:
          json['speakExampleTranslation'] as bool? ?? true,
      widgetSpeakOnNext: json['widgetSpeakOnNext'] as bool? ?? false,
      widgetHideMeaning: json['widgetHideMeaning'] as bool? ?? false,
      shareUsage: json['shareUsage'] as bool?,
    );
  }

  static T _enumAt<T>(List<T> values, Object? raw, T fallback) {
    final i = raw is int ? raw : -1;
    return i >= 0 && i < values.length ? values[i] : fallback;
  }
}

/// 每份教材各自獨立的播放進度狀態，對應原網頁版 datasetStates。
class DatasetPlaybackState {
  final List<int> playlist; // 洗牌/排序後的 index 清單
  final int currentStep;
  final int cycleCount;

  const DatasetPlaybackState({
    this.playlist = const [],
    this.currentStep = 0,
    this.cycleCount = 1,
  });

  DatasetPlaybackState copyWith({
    List<int>? playlist,
    int? currentStep,
    int? cycleCount,
  }) {
    return DatasetPlaybackState(
      playlist: playlist ?? this.playlist,
      currentStep: currentStep ?? this.currentStep,
      cycleCount: cycleCount ?? this.cycleCount,
    );
  }

  Map<String, dynamic> toJson() => {
        'playlist': playlist,
        'currentStep': currentStep,
        'cycleCount': cycleCount,
      };

  factory DatasetPlaybackState.fromJson(Map<String, dynamic> json) {
    return DatasetPlaybackState(
      playlist: (json['playlist'] as List<dynamic>? ?? [])
          .map((e) => e as int)
          .toList(),
      currentStep: json['currentStep'] as int? ?? 0,
      cycleCount: json['cycleCount'] as int? ?? 1,
    );
  }
}
