import 'package:flutter/material.dart';

import '../../l10n/app_localizations.dart';
import '../app_theme.dart';
import '../providers/app_state.dart';
import '../screens/study/quiz_screen.dart';
import '../screens/study/review_screen.dart';
import '../screens/study/search_screen.dart';

/// v40 首頁：智慧複習／聽力測驗／搜尋單字 三個入口。
class StudyToolsRow extends StatelessWidget {
  final AppState appState;
  const StudyToolsRow({super.key, required this.appState});

  static const height = 58.0;

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final due = appState.reviewDueCount;
    Widget tile(Key key, IconData icon, String label, Widget page,
            {int badge = 0}) =>
        Expanded(
          child: _Tile(
            key: key,
            icon: icon,
            label: label,
            badge: badge,
            onTap: () => Navigator.push(
                context, MaterialPageRoute(builder: (_) => page)),
          ),
        );
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: SizedBox(
        height: 48,
        child: Row(
          children: [
            tile(const Key('home_smart_review'), Icons.auto_awesome,
                l.reviewTitle, const SmartReviewScreen(),
                badge: due > 0 ? due : 0),
            const SizedBox(width: 8),
            tile(const Key('home_quiz'), Icons.hearing, l.quizTitle,
                const ListeningQuizScreen()),
            const SizedBox(width: 8),
            tile(const Key('home_search'), Icons.search, l.toolsSearch,
                const WordSearchScreen()),
          ],
        ),
      ),
    );
  }
}

class _Tile extends StatelessWidget {
  final IconData icon;
  final String label;
  final int badge;
  final VoidCallback onTap;
  const _Tile(
      {super.key,
      required this.icon,
      required this.label,
      required this.badge,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final palette = AppPalette.of(context);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: palette.softRow,
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Badge(
                isLabelVisible: badge > 0,
                label: Text(badge > 99 ? '99+' : '$badge'),
                child: Icon(icon, size: 20, color: scheme.primary),
              ),
              const SizedBox(width: 6),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(label,
                      maxLines: 1,
                      style: const TextStyle(
                          fontSize: 13.5, fontWeight: FontWeight.w600)),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 睡眠定時（首頁右上角月亮）。
Future<void> showSleepTimerSheet(BuildContext context, AppState appState) {
  final l = AppLocalizations.of(context)!;
  final end = appState.sleepTimerEnd;
  final left = end == null
      ? null
      : (end.difference(DateTime.now()).inSeconds / 60).ceil().clamp(1, 999);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
            child: Column(children: [
              Text(l.sleepTimerTitle,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text(left == null ? l.sleepTimerHint : l.sleepTimerActive(left),
                  textAlign: TextAlign.center),
            ]),
          ),
          for (final m in const [15, 30, 45, 60, 90])
            ListTile(
              leading: const Icon(Icons.bedtime_outlined),
              title: Text(l.sleepTimerMinutes(m)),
              onTap: () {
                appState.setSleepTimer(m);
                Navigator.pop(sheet);
              },
            ),
          if (end != null)
            ListTile(
              leading: const Icon(Icons.timer_off_outlined),
              title: Text(l.sleepTimerOff),
              onTap: () {
                appState.setSleepTimer(null);
                Navigator.pop(sheet);
              },
            ),
        ],
      ),
    ),
  );
}
