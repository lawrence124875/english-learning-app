import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../../domain/models/word_item.dart';
import '../../../domain/services/free_tier.dart';
import '../../../domain/services/listening_quiz.dart';
import '../../../data/sources/analytics_service.dart';
import '../../../l10n/app_localizations.dart';
import '../../providers/app_state.dart';

/// v40 聽力小測驗：目前教材免費範圍內出 10 題，聽發音選意思
/// （介面沒有翻譯時改選單字）。答錯自動加入「不熟悉」（守免費 30 個上限）
/// 並排進明天的智慧複習。
class ListeningQuizScreen extends StatefulWidget {
  const ListeningQuizScreen({super.key});

  @override
  State<ListeningQuizScreen> createState() => _ListeningQuizScreenState();
}

class _ListeningQuizScreenState extends State<ListeningQuizScreen> {
  late WordDataset _ds;
  late bool _meaningMode;
  List<QuizQuestion>? _questions;
  int _pos = 0;
  int _correct = 0;
  int? _picked;
  StarToggleResult? _wrongResult;
  bool _started = false;
  late final AppState _app;

  @override
  void initState() {
    super.initState();
    final app = _app = context.read<AppState>();
    _ds = app.currentDataset;
    _meaningMode = _ds.items.isNotEmpty &&
        app.meaningIn(_ds, _ds.items.first).isNotEmpty;
  }

  String _label(int i) {
    final item = _ds.items[i];
    return _meaningMode ? context.read<AppState>().meaningIn(_ds, item) : item.word;
  }

  void _start() {
    final app = context.read<AppState>();
    final allowed = app.unlockedCount(_ds).clamp(0, _ds.items.length);
    final prefer = [
      ...app.starredIndexesFor(_ds.id),
    ];
    setState(() {
      _questions = ListeningQuiz.build(
          pool: List<int>.generate(allowed, (i) => i),
          labelOf: _label,
          preferFirst: prefer);
      _pos = 0;
      _correct = 0;
      _picked = null;
      _wrongResult = null;
      _started = true;
    });
    AnalyticsService.featureUse('quiz', 'start');
    _speak();
  }

  void _speak() {
    final q = _questions;
    if (q == null || _pos >= q.length) return;
    final app = context.read<AppState>();
    app.speakItem(_ds, _ds.items[q[_pos].index]);
  }

  Future<void> _pick(int option) async {
    if (_picked != null) return;
    final q = _questions![_pos];
    final right = option == q.index;
    setState(() {
      _picked = option;
      if (right) _correct++;
    });
    if (!right) {
      final r = await context.read<AppState>().markQuizWrong(_ds, q.index);
      if (mounted) setState(() => _wrongResult = r);
    }
  }

  void _next() {
    setState(() {
      _pos++;
      _picked = null;
      _wrongResult = null;
    });
    if (_pos >= _questions!.length) {
      AnalyticsService.featureUse('quiz', 'done_$_correct');
    } else {
      _speak();
    }
  }

  @override
  void dispose() {
    _app.stopSpeaking();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l = AppLocalizations.of(context)!;
    return Scaffold(
      appBar: AppBar(title: Text(l.quizTitle)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: _content(context, l),
        ),
      ),
    );
  }

  Widget _content(BuildContext context, AppLocalizations l) {
    final scheme = Theme.of(context).colorScheme;
    if (!_started) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.hearing, size: 56, color: scheme.primary),
          const SizedBox(height: 16),
          Text(_meaningMode ? l.quizIntro : l.quizIntroWord,
              textAlign: TextAlign.center, style: const TextStyle(fontSize: 16)),
          const SizedBox(height: 24),
          FilledButton(
            key: const Key('quiz_start'),
            onPressed: _start,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            child: Text(l.quizStart),
          ),
        ],
      );
    }
    final qs = _questions!;
    if (qs.isEmpty) {
      return Center(child: Text(l.quizNotEnough, textAlign: TextAlign.center));
    }
    if (_pos >= qs.length) {
      return Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Icon(Icons.emoji_events_outlined, size: 56, color: scheme.primary),
          const SizedBox(height: 12),
          Text(l.quizResult(_correct, qs.length),
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 24),
          FilledButton(onPressed: _start, child: Text(l.quizAgain)),
        ],
      );
    }
    final q = qs[_pos];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text('${_pos + 1} / ${qs.length}', textAlign: TextAlign.center),
        const SizedBox(height: 16),
        Center(
          child: IconButton.filledTonal(
            iconSize: 44,
            tooltip: l.quizReplay,
            onPressed: _speak,
            icon: const Icon(Icons.volume_up),
          ),
        ),
        if (_picked != null && _meaningMode)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(_ds.items[q.index].word,
                textAlign: TextAlign.center,
                style:
                    const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          ),
        const SizedBox(height: 16),
        for (final o in q.options)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: OutlinedButton(
              style: OutlinedButton.styleFrom(
                minimumSize: const Size(0, 52),
                backgroundColor: _picked == null
                    ? null
                    : o == q.index
                        ? Colors.green.withValues(alpha: 0.18)
                        : o == _picked
                            ? Colors.red.withValues(alpha: 0.18)
                            : null,
              ),
              onPressed: () => _pick(o),
              child: Text(_label(o),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 16)),
            ),
          ),
        const Spacer(),
        if (_picked != null) ...[
          Text(
            _picked == q.index
                ? l.quizCorrect
                : _wrongResult == StarToggleResult.limitReached
                    ? l.quizWrongStarFull
                    : l.quizWrongStarred,
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _next,
            style: FilledButton.styleFrom(minimumSize: const Size(0, 52)),
            child: Text(l.quizNext),
          ),
        ],
      ],
    );
  }
}
