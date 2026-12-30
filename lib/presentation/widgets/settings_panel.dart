import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../domain/models/playback_settings.dart';
import '../providers/app_state.dart';
import '../../l10n/app_localizations.dart';
import '../app_theme.dart';
import 'lc_lab_apps_section.dart';
import '../../data/sources/analytics_service.dart';
import '../../data/sources/usage_consent.dart';
import '../../practical_english/practical_english_release.dart';
import '../../data/sources/word_widget_service.dart';

/// 可收合的播放設定面板。
/// 預設收合、記住上次展開狀態、收合時顯示目前設定摘要。
class SettingsPanel extends StatelessWidget {
  const SettingsPanel({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final settings = appState.settings;
    final l = AppLocalizations.of(context)!;

    final palette = AppPalette.of(context);
    return Material(
      color: palette.softRow,
      borderRadius: BorderRadius.circular(16),
      clipBehavior: Clip.antiAlias,
      child: ExpansionTile(
        shape: const Border(),
        collapsedShape: const Border(),
        leading: Icon(Icons.tune, color: Theme.of(context).colorScheme.primary),
        title: Text(l.settingsTitle,
            style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text(l.settingsSummaryLine(
          settings.readMode == ReadMode.bilingual
              ? l.summaryReadBilingual
              : l.summaryReadEnglishOnly,
          settings.repeatCount,
          formatSpeechRate(settings.speechRate),
        )),
        initiallyExpanded: settings.settingsPanelExpanded,
        onExpansionChanged: (expanded) {
          appState.updateSettings(
              settings.copyWith(settingsPanelExpanded: expanded));
        },
        children: [
          _ScopeModeDropdown(settings: settings),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: Text(l.starredCountLabel(appState.currentStarred.length),
                  style: TextStyle(color: palette.star)),
            ),
          ),
          const SizedBox(height: 8),
          _ReadModeDropdown(settings: settings),
          _RepeatCountDropdown(settings: settings),
          SwitchListTile(
            title: Text(l.speakOnManualNavigateLabel),
            value: settings.speakOnManualNavigate,
            onChanged: (v) => appState.updateSettings(
                settings.copyWith(speakOnManualNavigate: v)),
          ),
          if (PracticalEnglishRelease.enabled) ...[
            SwitchListTile(
              key: const Key('settings_speak_example'),
              title: Text(l.speakExampleLabel),
              subtitle: appState.isPremium ? null : Text(l.speakExampleFreeHint),
              value: settings.speakExample,
              onChanged: (v) =>
                  appState.updateSettings(settings.copyWith(speakExample: v)),
            ),
            if (settings.speakExample)
              SwitchListTile(
                key: const Key('settings_speak_example_translation'),
                title: Text(l.speakExampleTranslationLabel),
                value: settings.speakExampleTranslation,
                onChanged: (v) => appState.updateSettings(
                    settings.copyWith(speakExampleTranslation: v)),
              ),
          ],
          SwitchListTile(
            title: Text(l.showTranslationLabel),
            value: settings.showTranslation,
            onChanged: (v) => appState
                .updateSettings(settings.copyWith(showTranslation: v)),
          ),
          if (WordWidgetService.supported)
            SwitchListTile(
              key: const Key('settings_widget_speak_on_next'),
              title: Text(l.widgetSpeakOnNextLabel),
              value: settings.widgetSpeakOnNext,
              onChanged: (v) => appState
                  .updateSettings(settings.copyWith(widgetSpeakOnNext: v)),
            ),
          if (WordWidgetService.supported)
            SwitchListTile(
              key: const Key('settings_widget_hide_meaning'),
              title: Text(l.widgetHideMeaningLabel),
              value: settings.widgetHideMeaning,
              onChanged: (v) => appState
                  .updateSettings(settings.copyWith(widgetHideMeaning: v)),
            ),
          if (WordWidgetService.supported)
            FutureBuilder<bool>(
              future: WordWidgetService.canRequestPin(),
              builder: (context, snap) => snap.data == true
                  ? ListTile(
                      key: const Key('settings_widget_add'),
                      leading: const Icon(Icons.widgets_outlined),
                      title: Text(l.widgetAddToHome),
                      onTap: WordWidgetService.requestPin,
                    )
                  : const SizedBox.shrink(),
            ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.intervalSecondsLabel(
                    settings.intervalSeconds.toStringAsFixed(1))),
                Slider(
                  value: settings.intervalSeconds,
                  min: 0.5,
                  max: 5.0,
                  divisions: 45,
                  onChanged: (v) => appState
                      .updateSettings(settings.copyWith(intervalSeconds: v)),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(l.speechRateLabel(formatSpeechRate(settings.speechRate))),
                Slider(
                  value: settings.speechRate,
                  min: 0.3,
                  max: 1.5,
                  divisions: 24,
                  onChanged: (v) =>
                      appState.updateSettings(settings.copyWith(speechRate: v)),
                ),
              ],
            ),
          ),
          // 0.3.0 新增：單字大小、外觀（深色模式）。（鎖屏大字封面開關 0.3.1 移除）
          _StackedSettingRow(
            title: l.wordSizeLabel,
            control: SegmentedButton<WordSize>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(value: WordSize.small, label: Text(l.wordSizeSmall)),
                ButtonSegment(value: WordSize.medium, label: Text(l.wordSizeMedium)),
                ButtonSegment(value: WordSize.large, label: Text(l.wordSizeLarge)),
              ],
              selected: {settings.wordSize},
              onSelectionChanged: (v) => appState
                  .updateSettings(settings.copyWith(wordSize: v.first)),
            ),
          ),
          _StackedSettingRow(
            title: l.appearanceLabel,
            control: SegmentedButton<AppearanceMode>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                    value: AppearanceMode.system,
                    label: Text(l.appearanceSystem,
                        maxLines: 2, textAlign: TextAlign.center)),
                ButtonSegment(
                    value: AppearanceMode.light,
                    label: Text(l.appearanceLight)),
                ButtonSegment(
                    value: AppearanceMode.dark, label: Text(l.appearanceDark)),
              ],
              selected: {settings.appearance},
              onSelectionChanged: (v) => appState
                  .updateSettings(settings.copyWith(appearance: v.first)),
            ),
          ),
          // 歐洲等地區預設關，打開才算同意；其他地區預設開。
          ValueListenableBuilder<bool>(
            valueListenable: UsageConsent.regionDefault,
            builder: (context, regionDefault, _) => SwitchListTile(
              key: const Key('settings_share_usage'),
              title: Text(l.shareUsageLabel),
              value: settings.shareUsage ?? regionDefault,
              onChanged: (v) {
                appState.updateSettings(settings.copyWith(shareUsage: v));
                AnalyticsService.setSharing(v);
              },
            ),
          ),
          const LcLabAppsSection(),
          const SizedBox(height: 12),
        ],
      ),
    );
  }
}

/// 直排版設定列：標題在上，控制項在下並佔滿寬度，
/// 避免直屏時標題文字跟下拉選單擠在同一行造成重疊。
class _StackedSettingRow extends StatelessWidget {
  final String title;
  final Widget control;
  const _StackedSettingRow({required this.title, required this.control});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 15)),
          const SizedBox(height: 6),
          SizedBox(width: double.infinity, child: control),
        ],
      ),
    );
  }
}

class _ScopeModeDropdown extends StatelessWidget {
  final PlaybackSettings settings;
  const _ScopeModeDropdown({required this.settings});

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    final l = AppLocalizations.of(context)!;
    final labels = {
      ScopeMode.allRandom: l.scopeAllRandom,
      ScopeMode.allSequential: l.scopeAllSequential,
      ScopeMode.starredRandom: l.scopeStarredRandom,
      ScopeMode.starredSequential: l.scopeStarredSequential,
    };
    return _StackedSettingRow(
      title: l.scopeModeLabel,
      control: DropdownButtonFormField<ScopeMode>(
        initialValue: settings.scopeMode,
        isExpanded: true,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(),
        ),
        items: labels.entries
            .map((e) => DropdownMenuItem(value: e.key, child: Text(e.value)))
            .toList(),
        onChanged: (v) {
          if (v != null) {
            appState.updateSettings(settings.copyWith(scopeMode: v));
          }
        },
      ),
    );
  }
}

class _ReadModeDropdown extends StatelessWidget {
  final PlaybackSettings settings;
  const _ReadModeDropdown({required this.settings});

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    final l = AppLocalizations.of(context)!;
    return _StackedSettingRow(
      title: l.readModeLabel,
      control: DropdownButtonFormField<ReadMode>(
        initialValue: settings.readMode,
        isExpanded: true,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(),
        ),
        items: [
          DropdownMenuItem(
              value: ReadMode.bilingual, child: Text(l.readModeBilingual)),
          DropdownMenuItem(
              value: ReadMode.englishOnly, child: Text(l.readModeEnglishOnly)),
        ],
        onChanged: (v) {
          if (v != null) {
            appState.updateSettings(settings.copyWith(readMode: v));
          }
        },
      ),
    );
  }
}

class _RepeatCountDropdown extends StatelessWidget {
  final PlaybackSettings settings;
  const _RepeatCountDropdown({required this.settings});

  @override
  Widget build(BuildContext context) {
    final appState = context.read<AppState>();
    final l = AppLocalizations.of(context)!;
    return _StackedSettingRow(
      title: l.repeatCountLabel,
      control: DropdownButtonFormField<int>(
        initialValue: settings.repeatCount,
        isExpanded: true,
        decoration: const InputDecoration(
          contentPadding: EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          border: OutlineInputBorder(),
        ),
        items: [
          DropdownMenuItem(value: 1, child: Text(l.repeatOnce)),
          DropdownMenuItem(value: 2, child: Text(l.repeatTwice)),
          DropdownMenuItem(value: 3, child: Text(l.repeatThrice)),
        ],
        onChanged: (v) {
          if (v != null) {
            appState.updateSettings(settings.copyWith(repeatCount: v));
          }
        },
      ),
    );
  }
}
