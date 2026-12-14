import 'package:flutter/material.dart';
import '../../data/sources/analytics_service.dart';
import '../../l10n/app_localizations.dart';
import '../../practical_english/practical_english_release.dart';
import '../screens/paywall_screen.dart';

/// 新使用者免費試用提示（v34，一生一次；時機見 OnboardTrialPrompt）：
/// 標題「{days} 天免費試用」（讀不到試用就用一般 Premium 標題）、
/// 付費好處、「開始免費試用／升級 Premium」→ 付費牆 source=onboard_trial、「先不用」。
Future<void> showOnboardTrialSheet(BuildContext context,
    {required int? trialDays}) async {
  final l = AppLocalizations.of(context)!;
  final primary = Theme.of(context).colorScheme.primary;
  AnalyticsService.onboardTrialShown();

  Widget benefit(String text) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            Icon(Icons.check_circle, color: primary, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(text)),
          ],
        ),
      );

  final tapped = await showModalBottomSheet<bool>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              trialDays != null
                  ? l.paywallHeadlineTrial(trialDays)
                  : l.paywallHeadline,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 18),
            ),
            const SizedBox(height: 8),
            Text(l.onboardTrialBody),
            const SizedBox(height: 12),
            benefit(l.paywallBenefitAllContent),
            if (PracticalEnglishRelease.enabled)
              benefit(l.paywallBenefitPeUnlimited),
            benefit(l.paywallBenefitNoAds),
            if (trialDays != null) ...[
              const SizedBox(height: 8),
              Text(l.paywallTrialNote,
                  style: Theme.of(sheetContext).textTheme.bodySmall),
            ],
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: () => Navigator.pop(sheetContext, true),
              icon: const Icon(Icons.workspace_premium),
              label: Text(
                  trialDays != null ? l.paywallStartTrial : l.menuPremium),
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

  if (tapped != true) {
    AnalyticsService.onboardTrialDismiss();
    return;
  }
  AnalyticsService.onboardTrialTap();
  if (!context.mounted) return;
  await Navigator.push(
    context,
    MaterialPageRoute(
        builder: (_) => const PaywallScreen(source: 'onboard_trial')),
  );
}
