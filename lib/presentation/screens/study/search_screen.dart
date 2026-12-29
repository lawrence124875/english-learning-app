import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/word_item.dart';
import '../../../domain/services/free_tier.dart';
import '../../../domain/services/word_search.dart';
import '../../../data/sources/analytics_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../../practical_english/domain/models/sentence.dart';
import '../../../data/sources/background_l10n.dart';
import '../../dataset_labels.dart';
import '../../providers/app_state.dart';
import '../../widgets/free_limit_sheet.dart';
import '../paywall_screen.dart';

/// v40 搜尋單字：英文或目前翻譯語言。不在免費範圍內的字只顯示翻譯與發音，
/// 不能加入播放、不顯示例句（不繞過免費範圍）。
class WordSearchScreen extends StatefulWidget {
  const WordSearchScreen({super.key});

  @override
  State<WordSearchScreen> createState() => _WordSearchScreenState();
}

class _WordSearchScreenState extends State<WordSearchScreen> {
  final _controller = TextEditingController();
  Timer? _debounce;
  List<WordSearchHit> _hits = const [];
  bool _logged = false;

  void _onChanged(String text) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 200), () {
      if (!mounted) return;
      final app = context.read<AppState>();
      setState(() {
        _hits = WordSearch.search(app.datasets, text,
            meaningOf: app.meaningIn, preferred: app.isUnlocked);
      });
      if (!_logged && text.trim().isNotEmpty) {
        _logged = true;
        AnalyticsService.featureUse('search');
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final app = context.watch<AppState>();
    final hasQuery = _controller.text.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(
        title: TextField(
          key: const Key('word_search_field'),
          controller: _controller,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: l.searchHint,
            border: InputBorder.none,
            suffixIcon: hasQuery
                ? IconButton(
                    icon: const Icon(Icons.clear),
                    onPressed: () {
                      _controller.clear();
                      _onChanged('');
                    },
                  )
                : null,
          ),
          onChanged: _onChanged,
        ),
      ),
      body: !hasQuery
          ? const SizedBox.shrink()
          : _hits.isEmpty
              ? Center(child: Text(l.searchNoResult))
              : ListView.separated(
                  itemCount: _hits.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, i) {
                    final h = _hits[i];
                    final unlocked = app.isUnlocked(h.dataset, h.index);
                    final meaning = app.meaningIn(h.dataset, h.item);
                    return ListTile(
                      title: Text(h.item.word,
                          style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text(
                        [if (meaning.isNotEmpty) meaning, datasetShortName(h.dataset, l)]
                            .join('  ·  '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      trailing: unlocked
                          ? (app.isStarredIn(h.dataset.id, h.index)
                              ? const Icon(Icons.star, color: Colors.orange)
                              : null)
                          : const Icon(Icons.lock_outline, size: 20),
                      onTap: () => _showDetail(context, h),
                    );
                  },
                ),
    );
  }

  Future<void> _showDetail(BuildContext context, WordSearchHit h) {
    context.read<AppState>().speakItem(h.dataset, h.item);
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _WordDetailSheet(dataset: h.dataset, index: h.index),
    );
  }
}

class _WordDetailSheet extends StatefulWidget {
  final WordDataset dataset;
  final int index;
  const _WordDetailSheet({required this.dataset, required this.index});

  @override
  State<_WordDetailSheet> createState() => _WordDetailSheetState();
}

class _WordDetailSheetState extends State<_WordDetailSheet> {
  Future<List<Sentence>>? _examples;

  @override
  void initState() {
    super.initState();
    final app = context.read<AppState>();
    if (app.isUnlocked(widget.dataset, widget.index)) {
      _examples = app.examplesIn(widget.dataset, widget.dataset.items[widget.index]);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    final app = context.watch<AppState>();
    final ds = widget.dataset;
    final item = ds.items[widget.index];
    final unlocked = app.isUnlocked(ds, widget.index);
    final starred = app.isStarredIn(ds.id, widget.index);
    final meaning = app.meaningIn(ds, item);
    final scheme = Theme.of(context).colorScheme;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(item.word,
                      style: const TextStyle(
                          fontSize: 28, fontWeight: FontWeight.w700)),
                ),
                IconButton(
                  tooltip: l.quizReplay,
                  icon: const Icon(Icons.volume_up),
                  onPressed: () => app.speakItem(ds, item, withMeaning: true),
                ),
                if (unlocked)
                  IconButton(
                    icon: Icon(starred ? Icons.star : Icons.star_border,
                        color: starred ? Colors.orange : null),
                    onPressed: () async {
                      final r = await app.setStar(ds.id, widget.index, !starred);
                      if (r == StarToggleResult.limitReached && context.mounted) {
                        await showFreeLimitSheet(context,
                            title: l.starLimitTitle,
                            body: l.starLimitBody,
                            source: 'starred');
                      }
                    },
                  ),
              ],
            ),
            if (meaning.isNotEmpty)
              Text(meaning,
                  textDirection: app.meaningIsRtlIn(ds, item)
                      ? TextDirection.rtl
                      : null,
                  style: const TextStyle(fontSize: 18)),
            const SizedBox(height: 4),
            Text(datasetName(ds, l),
                style: TextStyle(color: scheme.outline, fontSize: 13)),
            const SizedBox(height: 16),
            if (!unlocked) ...[
              Row(children: [
                const Icon(Icons.lock_outline, size: 18),
                const SizedBox(width: 6),
                Expanded(child: Text(l.searchLocked)),
              ]),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PaywallScreen(source: 'search'))),
                child: Text(l.menuPremium),
              ),
            ] else ...[
              FilledButton.icon(
                icon: const Icon(Icons.play_arrow),
                label: Text(l.searchPlayFromHere),
                onPressed: () {
                  Navigator.of(context)
                    ..pop()
                    ..pop();
                  app.playFromWord(ds, widget.index);
                },
              ),
              FutureBuilder<List<Sentence>>(
                future: _examples,
                builder: (context, snap) {
                  final list = (snap.data ?? const <Sentence>[]).take(3).toList();
                  if (list.isEmpty) return const SizedBox.shrink();
                  final key = BackgroundL10n.translationKey();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: 16),
                      Text(l.searchExamples,
                          style: const TextStyle(fontWeight: FontWeight.w700)),
                      for (final s in list)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(s.sentenceText),
                              if (key != 'en' && s.translationFor(key) != null)
                                Text(s.translationFor(key)!.text,
                                    style: TextStyle(
                                        color: scheme.outline, fontSize: 13)),
                            ],
                          ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}
