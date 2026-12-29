import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../data/sources/word_widget_service.dart';
import '../../l10n/app_localizations.dart';

/// v39：引導加入桌面小工具（一生一次）。開 App、首次介紹／新功能介紹關掉後就跳，
/// 不等聽完一輪（Lawrence 2026-12-29）。只在 Android 啟動器支援「直接加入小工具」時顯示。
/// 跳過的這次開啟，新使用者試用提示（v34）延到下次開 App，避免兩張底部提示連著跳。
class WidgetPrompt {
  WidgetPrompt._();

  static const shownKey = 'widget_prompt_shown_v1';

  /// 這次開 App 是否已跳過小工具提示。
  static bool shownThisSession = false;

  static Future<void> maybeShow(BuildContext context) async {
    if (!await WordWidgetService.canRequestPin()) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(shownKey) ?? false) return;
      if (!context.mounted) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
      await prefs.setBool(shownKey, true);
    } catch (_) {
      return;
    }
    shownThisSession = true;
    if (!context.mounted) return;
    final add = await showWidgetPromptSheet(context);
    if (add == true) await WordWidgetService.requestPin();
  }
}

Future<bool?> showWidgetPromptSheet(BuildContext context) {
  final l = AppLocalizations.of(context)!;
  return showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(l.widgetPromptTitle,
                style:
                    const TextStyle(fontWeight: FontWeight.w700, fontSize: 18)),
            const SizedBox(height: 8),
            Text(l.widgetPromptBody),
            const SizedBox(height: 16),
            FilledButton.icon(
              key: const Key('widget_prompt_add'),
              onPressed: () => Navigator.pop(sheetContext, true),
              icon: const Icon(Icons.widgets_outlined),
              label: Text(l.widgetPromptAdd),
            ),
            TextButton(
              onPressed: () => Navigator.pop(sheetContext, false),
              child: Text(l.onboardTrialNotNow),
            ),
          ],
        ),
      ),
    ),
  );
}
