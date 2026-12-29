import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/word_item.dart';
import '../../../domain/services/free_tier.dart';
import '../../../domain/services/spaced_review.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/app_state.dart';
import '../../widgets/free_limit_sheet.dart';
import '../paywall_screen.dart';

/// v40 智慧複習：依記憶曲線（間隔重複）安排今天要複習的字。
/// 免費每天 [FreeTierRules.reviewDailyFree] 個，到了直接開訂閱頁。
class SmartReviewScreen extends StatefulWidget {
  const SmartReviewScreen({super.key});

  @override
  State<SmartReviewScreen> createState() => _SmartReviewScreenState();
}

class _SmartReviewScreenState extends State<SmartReviewScreen> {
  List<String>? _queue;
  final Set<String> _requeued = {};
  int _pos = 0;
  bool _revealed = false;
  bool _limitHit = false;
  String? _lastNote;

  late final AppState _app;

  @override
  void initState() {
    super.initState();
    _app = context.read<AppState>();
    _load();
  }

  Future<void> _load() async {
    final app = context.read<AppState>();
    final plan = await app.buildReviewPlan();
    if (!mounted) return;
    setState(() {
      _queue = plan.keys;
      _pos = 0;
      _revealed = false;
    });
    _speakCurrent();
  }

  (WordDataset, int)? _resolve(String key) {
    final app = context.read<AppState>();
    final cut = key.lastIndexOf(':');
    final ds = app.datasetById(key.substring(0, cut));
    final idx = int.tryParse(key.substring(cut + 1));
    if (ds == null || idx == null || idx >= ds.items.length) return null;
    return (ds, idx);
  }

  void _speakCurrent() {
    final q = _queue;
    if (q == null || _pos >= q.length || _limitHit) return;
    final r = _resolve(q[_pos]);
    if (r == null) return;
    context.read<AppState>().speakItem(r.$1, r.$1.items[r.$2]);
  }

  Future<void> _grade(bool remembered) async {
    final app = context.read<AppState>();
    final key = _queue![_pos];
    final counted = !_requeued.contains(key);
    if (counted && (app.reviewRemainingToday ?? 1) <= 0) {
      setState(() => _limitHit = true);
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const PaywallScreen(source: 'review_limit')));
      if (!mounted) return;
      if (app.isPremium) setState(() => _limitHit = false);
      return;
    }
    final card = await app.gradeReview(key, remembered, counted: counted);
    if (!mounted) return;
    final l = AppLocalizations.of(context)!;
    final today = SpacedReview.dayNumber(DateTime.now());
    setState(() {
      if (!remembered && counted) {
        _queue!.add(key); // 忘了：這一輪最後再來一次（不再算額度）
        _requeued.add(key);
      }
      _lastNote = remembered ? l.reviewNextIn(card.daysUntilDue(today)) : null;
      _pos++;
      _revealed = false;
    });
    if (_pos >= _queue!.length) {
      app.refreshReviewDue();
    } else {
      _speakCurrent();
    }
  }

  @override
  void dispose() {
    _app.stopSpeaking();
    _app.refreshReviewDue();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final app = context.watch<AppState>();
    final q = _queue;
    final remaining = app.reviewRemainingToday;
    return Scaffold(
      appBar: AppBar(
        title: Text(l.reviewTitle),
        actions: [
          IconButton(
            tooltip: l.reviewAboutTitle,
            icon: const Icon(Icons.info_outline),
            onPressed: () => _showAbout(context),
          ),
        ],
      ),
      body: SafeArea(
        child: q == null
            ? const Center(child: CircularProgressIndicator())
            : Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Text(l.reviewIntro,
                        style: TextStyle(
                            color: Theme.of(context).colorScheme.outline)),
                    if (q.isNotEmpty && _pos < q.length)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: LinearProgressIndicator(
                            value: _pos / q.length, minHeight: 6),
                      ),
                    if (remaining != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Text(
                            l.reviewFreeLeft(remaining, FreeTierRules.reviewDailyFree),
                            style: const TextStyle(fontSize: 12)),
                      ),
                    const SizedBox(height: 12),
                    Expanded(child: _body(context, app, q)),
                  ],
                ),
              ),
      ),
    );
  }

  Widget _body(BuildContext context, AppState app, List<String> q) {
    final l = AppLocalizations.of(context)!;
    if (_limitHit) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(l.reviewLimitBody(FreeTierRules.reviewDailyFree),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const PaywallScreen(source: 'review_limit'))),
            child: Text(l.menuPremium),
          ),
        ],
      );
    }
    if (q.isEmpty || _pos >= q.length) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(q.isEmpty ? Icons.hourglass_empty : Icons.check_circle_outline,
                size: 56, color: Theme.of(context).colorScheme.primary),
            const SizedBox(height: 12),
            Text(q.isEmpty ? l.reviewNothing : l.reviewDone,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 16)),
            if (_lastNote != null && q.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(_lastNote!),
            ],
          ],
        ),
      );
    }
    final r = _resolve(q[_pos]);
    if (r == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _pos++);
      });
      return const SizedBox.shrink();
    }
    final ds = r.$1;
    final idx = r.$2;
    final item = ds.items[idx];
    final meaning = app.meaningIn(ds, item);
    final starred = app.isStarredIn(ds.id, idx);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${_pos + 1} / ${q.length}', textAlign: TextAlign.center),
        Expanded(
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(item.word,
                        style: const TextStyle(
                            fontSize: 36, fontWeight: FontWeight.w700)),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      IconButton(
                        tooltip: l.quizReplay,
                        icon: const Icon(Icons.volume_up),
                        onPressed: () => app.speakItem(ds, item),
                      ),
                      IconButton(
                        icon: Icon(starred ? Icons.star : Icons.star_border,
                            color: starred ? Colors.orange : null),
                        onPressed: () async {
                          final res = await app.setStar(ds.id, idx, !starred);
                          if (res == StarToggleResult.limitReached &&
                              context.mounted) {
                            await showFreeLimitSheet(context,
                                title: l.starLimitTitle,
                                body: l.starLimitBody,
                                source: 'starred');
                          }
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  if (_revealed && meaning.isNotEmpty)
                    Text(meaning,
                        textAlign: TextAlign.center,
                        textDirection:
                            app.meaningIsRtlIn(ds, item) ? TextDirection.rtl : null,
                        style: const TextStyle(fontSize: 22)),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        if (!_revealed && meaning.isNotEmpty)
          FilledButton.tonal(
            onPressed: () => setState(() => _revealed = true),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            child: Text(l.reviewShowAnswer),
          )
        else
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  key: const Key('review_forgot'),
                  onPressed: () => _grade(false),
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 52)),
                  child: Text(l.reviewForgot),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: FilledButton(
                  key: const Key('review_remembered'),
                  onPressed: () => _grade(true),
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
                  child: Text(l.reviewRemembered),
                ),
              ),
            ],
          ),
      ],
    );
  }

  void _showAbout(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l.reviewAboutTitle,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Text(l.reviewAbout1),
              const SizedBox(height: 10),
              Text(l.reviewAbout2),
              const SizedBox(height: 10),
              Text(l.reviewAbout3),
              const SizedBox(height: 16),
              Text(l.reviewAboutSources,
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 6),
              const Text(_sources, style: TextStyle(fontSize: 12.5)),
            ],
          ),
        ),
      ),
    );
  }
}

/// 研究來源（原文書目，不翻譯；2026-12-29 查證）。
const _sources =
    '• Ebbinghaus, H. (1885). Über das Gedächtnis. Leipzig: Duncker & Humblot.\n'
    '• Murre, J. M. J., & Dros, J. (2015). Replication and analysis of '
    'Ebbinghaus’ forgetting curve. PLoS ONE, 10(7), e0120644.\n'
    '• Cepeda, N. J., Pashler, H., Vul, E., Wixted, J. T., & Rohrer, D. (2006). '
    'Distributed practice in verbal recall tasks: A review and quantitative '
    'synthesis. Psychological Bulletin, 132(3), 354–380.\n'
    '• Leitner, S. (1972). So lernt man lernen. Freiburg: Herder.';
