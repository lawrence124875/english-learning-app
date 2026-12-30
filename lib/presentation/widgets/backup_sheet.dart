import 'dart:convert';
import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../data/sources/ads_service.dart';
import '../../data/sources/analytics_service.dart';
import '../../domain/services/learning_backup.dart';
import '../../l10n/app_localizations.dart';
import '../providers/app_state.dart';

/// 選單「備份與還原」：匯出成檔案（分享到雲端硬碟／LINE／Email），新手機選檔還原。
/// 免費版也可用；不含免費次數、看廣告解鎖、訂閱。
void showBackupSheet(BuildContext context, AppState appState) {
  final l = AppLocalizations.of(context)!;
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          leading: const Icon(Icons.file_upload_outlined),
          title: Text(l.backupExport),
          subtitle: Text(l.backupExportHint),
          onTap: () {
            Navigator.pop(sheet);
            _export(context, appState);
          },
        ),
        ListTile(
          leading: const Icon(Icons.file_download_outlined),
          title: Text(l.backupRestore),
          subtitle: Text(l.backupRestoreHint),
          onTap: () {
            Navigator.pop(sheet);
            _restore(context, appState);
          },
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

Future<void> _info(BuildContext context, String title, String body) =>
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: Text(body),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(d),
              child: Text(AppLocalizations.of(context)!.peWhatsNewDone)),
        ],
      ),
    );

Future<void> _export(BuildContext context, AppState appState) async {
  final l = AppLocalizations.of(context)!;
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  try {
    final data = await appState.buildBackup();
    final c = LearningBackup.countsOf(data);
    if (!context.mounted) return;
    if (c.isEmpty) return _info(context, l.backupExport, l.backupEmpty);
    final file = File(
        '${(await getTemporaryDirectory()).path}/${LearningBackup.fileName(DateTime.now())}');
    await file.writeAsString(LearningBackup.encode(data));
    AnalyticsService.featureUse('backup', 'export');
    AdsService.skipNextAppOpenAd();
    await Share.shareXFiles(
      [XFile(file.path, mimeType: 'application/json')],
      subject: l.backupSubject,
      sharePositionOrigin: origin,
    );
    if (!context.mounted) return;
    await _info(context, l.backupExport,
        l.backupExportDone(c.starred, c.learned, c.review, c.customDatasets));
  } catch (e) {
    debugPrint('備份匯出失敗：$e');
    if (context.mounted) await _info(context, l.backupExport, l.backupFailed);
  }
}

Future<void> _restore(BuildContext context, AppState appState) async {
  final l = AppLocalizations.of(context)!;
  try {
    AdsService.skipNextAppOpenAd();
    final picked = await FilePicker.platform
        .pickFiles(type: FileType.any, withData: true);
    final f = picked?.files.single;
    if (f == null) return;
    final bytes = f.bytes ?? await File(f.path!).readAsBytes();
    final Map<String, Object?> data;
    try {
      data = LearningBackup.decode(utf8.decode(bytes));
    } catch (_) {
      if (context.mounted) await _info(context, l.backupRestore, l.backupRestoreBadFile);
      return;
    }
    final plan = await appState.restoreBackup(data);
    AnalyticsService.featureUse('backup', 'restore');
    if (!context.mounted) return;
    final lines = [
      l.backupRestoreDone(plan.starredCount, plan.learned.length,
          plan.review.length, plan.customDatasets),
      if (plan.starLimited > 0) l.backupRestoreStarLimited(plan.starLimited),
      if (plan.skipped > 0) l.backupRestoreSkipped(plan.skipped),
    ];
    await _info(context, l.backupRestore, lines.join('\n\n'));
  } catch (e) {
    debugPrint('備份還原失敗：$e');
    if (context.mounted) await _info(context, l.backupRestore, l.backupFailed);
  }
}
