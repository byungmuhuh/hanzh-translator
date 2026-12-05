import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import '../core/settings.dart';
import '../engines/speech.dart';
import '../engines/translation_engine.dart';
import 'home.dart';

/// 대화 한 줄: 원문 + 번역.
class Utterance {
  Utterance(this.result, this.at);
  final TranslationResult result;
  final DateTime at;
}

enum InterpretMode { realtime, sentence }

/// 통역 화면.
/// - 실시간 통역: 들리는 언어를 자동 판별해서 한국어↔상대 언어로 계속 통역.
/// - 문장 통역: 두 사람이 화면을 나눠 쓰고, 한 문장씩 말하고 번역.
/// 폰은 위아래(위쪽은 상대가 보도록 180° 회전), 태블릿·Windows 는 좌우.
class InterpretScreen extends StatefulWidget {
  const InterpretScreen({super.key});

  @override
  State<InterpretScreen> createState() => _InterpretScreenState();
}

class _InterpretScreenState extends State<InterpretScreen> {
  InterpretMode _mode = InterpretMode.sentence;
  final List<Utterance> _log = [];
  final _speaker = Speaker();
  final SttEngine _stt = UnavailableStt();
  bool _busy = false;

  Future<void> _submit(String text, {Lang? spoken}) async {
    final app = AppScope.of(context);
    if (text.trim().isEmpty) return;
    final from = spoken ?? detectLang(text);
    final to = interpretTarget(from, mine: app.myLang, partner: app.partnerLang);
    setState(() => _busy = true);
    try {
      final r = await app.translator.translate(text, from: from, to: to);
      if (!mounted) return;
      setState(() => _log.add(Utterance(r, DateTime.now())));
      final mode = to == app.myLang ? app.toMeOutput : app.toPartnerOutput;
      // 음성은 기다리지 않는다: 말하는 동안에도 다음 문장을 받을 수 있게.
      if (mode.speaks) unawaited(_speaker.speak(r.output, to));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('번역 실패: $e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _micPressed() {
    if (!_stt.available) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('음성 인식 모델(SenseVoice/Whisper)은 다음 단계에서 연결됩니다. 지금은 글자로 입력하세요.')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Wrap(
            spacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (m, label) in const [(InterpretMode.realtime, '실시간 통역'), (InterpretMode.sentence, '문장 통역')])
                ChoiceChip(
                  label: Text(label),
                  selected: _mode == m,
                  showCheckmark: false,
                  onSelected: (_) => setState(() => _mode = m),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('상대 언어 '),
                  DropdownButton<Lang>(
                    value: app.partnerLang,
                    items: [
                      for (final l in Lang.values.where((l) => l != app.myLang))
                        DropdownMenuItem(value: l, child: Text(l.koName)),
                    ],
                    onChanged: (l) => app.update(partnerLang: l),
                  ),
                  IconButton(
                    tooltip: '대화 지우기',
                    icon: const Icon(Icons.delete_sweep),
                    onPressed: _log.isEmpty ? null : () => setState(_log.clear),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (_busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
        Expanded(child: _mode == InterpretMode.sentence ? _splitView(context, app) : _realtimeView(context, app)),
      ],
    );
  }

  /// 실시간: 한 줄기 대화 목록 + 입력줄. 언어는 자동 판별.
  Widget _realtimeView(BuildContext context, AppState app) {
    return Column(
      children: [
        Expanded(
          child: _log.isEmpty
              ? const _Hint('말하거나 입력하면 언어를 자동으로 알아내서\n한국어 ↔ 상대 언어로 통역합니다.')
              : ListView.builder(
                  padding: const EdgeInsets.all(12),
                  itemCount: _log.length,
                  itemBuilder: (_, i) => _Bubble(u: _log[i], mine: _log[i].result.from == app.myLang),
                ),
        ),
        _InputBar(hint: '아무 언어로 입력 (자동 판별)', onSubmit: _submit, onMic: _micPressed, enabled: !_busy),
      ],
    );
  }

  /// 문장 통역: 화면을 둘로 나눔. 각 칸은 그 사람의 언어로 대화를 보여준다.
  Widget _splitView(BuildContext context, AppState app) {
    final wide = isWideLayout(context);
    Widget pane(Lang lang, {required bool partner}) => _SpeakerPane(
      lang: lang,
      log: _log,
      enabled: !_busy,
      onSubmit: (t) => _submit(t, spoken: lang),
      onMic: _micPressed,
    );
    final partnerPane = pane(app.partnerLang, partner: true);
    final myPane = pane(app.myLang, partner: false);
    if (wide) {
      return Row(
        children: [
          Expanded(child: partnerPane),
          const VerticalDivider(width: 1),
          Expanded(child: myPane),
        ],
      );
    }
    return Column(
      children: [
        // 폰을 테이블에 놓고 마주 앉으면 상대가 바로 읽을 수 있게 뒤집는다.
        Expanded(child: RotatedBox(quarterTurns: 2, child: partnerPane)),
        const Divider(height: 1),
        Expanded(child: myPane),
      ],
    );
  }
}

/// 한 사람 몫의 화면: 그 사람 언어로 된 문장(본인이 한 말 원문 + 상대 말 번역)만 보여준다.
class _SpeakerPane extends StatelessWidget {
  const _SpeakerPane({
    required this.lang,
    required this.log,
    required this.onSubmit,
    required this.onMic,
    required this.enabled,
  });

  final Lang lang;
  final List<Utterance> log;
  final ValueChanged<String> onSubmit;
  final VoidCallback onMic;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final lines = [
      for (final u in log)
        if (u.result.from == lang)
          (u.result.text, true, u.result)
        else if (u.result.to == lang)
          (u.result.output, false, u.result),
    ];
    return Column(
      children: [
        Container(
          width: double.infinity,
          color: cs.secondaryContainer,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
          child: Text(
            lang.koName,
            style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.bold),
          ),
        ),
        Expanded(
          child: lines.isEmpty
              ? _Hint(_greeting(lang))
              : ListView(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  children: [
                    for (final l in lines.reversed)
                      Align(
                        alignment: l.$2 ? Alignment.centerRight : Alignment.centerLeft,
                        child: Card(
                          color: l.$2 ? cs.primaryContainer : cs.surfaceContainerHighest,
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(l.$1, style: const TextStyle(fontSize: 20)),
                                if (!l.$2 && l.$3.hasWarning) _Warning(l.$3),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
        ),
        _InputBar(hint: _inputHint(lang), onSubmit: onSubmit, onMic: onMic, enabled: enabled),
      ],
    );
  }

  static String _greeting(Lang l) => switch (l) {
    Lang.ko => '말하거나 입력하세요',
    Lang.zh => '请说话或输入文字',
    Lang.en => 'Speak or type',
  };

  static String _inputHint(Lang l) => switch (l) {
    Lang.ko => '한국어 입력',
    Lang.zh => '输入中文',
    Lang.en => 'Type in English',
  };
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.u, required this.mine});
  final Utterance u;
  final bool mine;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = u.result;
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card(
          color: mine ? cs.primaryContainer : cs.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${r.from.koName} → ${r.to.koName}', style: Theme.of(context).textTheme.labelSmall),
                Text(r.text, style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                Text(r.output, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                if (r.hasWarning) _Warning(r),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _Warning extends StatelessWidget {
  const _Warning(this.r);
  final TranslationResult r;

  @override
  Widget build(BuildContext context) {
    final parts = [
      if (r.missingNumbers.isNotEmpty) '숫자 확인: ${r.missingNumbers.join(', ')}',
      if (r.missingTerms.isNotEmpty) '단어장 미반영: ${r.missingTerms.join(', ')}',
    ];
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Text('⚠ ${parts.join(' · ')}', style: TextStyle(color: Theme.of(context).colorScheme.error, fontSize: 12)),
    );
  }
}

class _Hint extends StatelessWidget {
  const _Hint(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Center(
    child: Text(
      text,
      textAlign: TextAlign.center,
      style: TextStyle(color: Theme.of(context).hintColor),
    ),
  );
}

class _InputBar extends StatefulWidget {
  const _InputBar({required this.hint, required this.onSubmit, required this.onMic, required this.enabled});
  final String hint;
  final ValueChanged<String> onSubmit;
  final VoidCallback onMic;
  final bool enabled;

  @override
  State<_InputBar> createState() => _InputBarState();
}

class _InputBarState extends State<_InputBar> {
  final _c = TextEditingController();

  void _send() {
    final t = _c.text;
    if (t.trim().isEmpty) return;
    _c.clear();
    widget.onSubmit(t);
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
    child: Row(
      children: [
        IconButton.filledTonal(icon: const Icon(Icons.mic), onPressed: widget.onMic, tooltip: '음성 입력'),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: _c,
            enabled: widget.enabled,
            decoration: InputDecoration(hintText: widget.hint, border: const OutlineInputBorder(), isDense: true),
            onSubmitted: (_) => _send(),
          ),
        ),
        IconButton(icon: const Icon(Icons.send), onPressed: widget.enabled ? _send : null),
      ],
    ),
  );
}
