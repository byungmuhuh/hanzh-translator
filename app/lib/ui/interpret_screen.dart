import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/lang.dart';
import '../core/settings.dart';
import '../engines/translation_engine.dart';
import '../records/record_model.dart';
import '../speech/speech_types.dart';
import 'home.dart';

/// 대화 한 줄: 원문 + 번역.
class Utterance {
  Utterance(this.result, this.at, {this.voice = false});
  final TranslationResult result;
  final DateTime at;

  /// 말로 들어온 문장인지 (글자 입력이면 false).
  final bool voice;
}

enum InterpretMode { realtime, sentence }

/// 통역 화면.
/// - 실시간 통역: 마이크를 켜 두면 들리는 언어를 자동 판별해서 한국어 ↔ 상대 언어로 계속 통역.
/// - 문장 통역: 두 사람이 화면을 나눠 쓰고, 각자 마이크를 눌러 한 문장씩 말한다.
/// 폰은 위아래(위쪽은 상대가 보도록 180° 회전), 태블릿·Windows 는 좌우.
class InterpretScreen extends StatefulWidget {
  const InterpretScreen({super.key});

  @override
  State<InterpretScreen> createState() => _InterpretScreenState();
}

class _InterpretScreenState extends State<InterpretScreen> {
  InterpretMode _mode = InterpretMode.realtime;
  final List<Utterance> _log = [];
  int _pending = 0;
  Future<void> _chain = Future.value();
  late AppState _app;

  // 실시간 듣기
  bool _listening = false;
  bool _starting = false;
  String _partial = '';
  Lang? _partialLang;
  StreamSubscription<SpeechEvent>? _evSub;
  StreamSubscription<Float32List>? _micSub;

  // 문장 통역: 마이크를 누른 쪽 언어와 그동안 모은 소리
  Lang? _holdLang;
  final List<Float32List> _holdBuf = [];
  bool _recognizing = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
  }

  @override
  void dispose() {
    _stopAll();
    super.dispose();
  }

  void _snack(String msg) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  /// 번역은 순서대로 하나씩 (앞 문장이 끝나야 다음 문장).
  void _enqueue(String text, {Lang? spoken, bool voice = false}) {
    if (text.trim().isEmpty) return;
    setState(() => _pending++);
    _chain = _chain.then((_) => _submit(text, spoken: spoken, voice: voice)).whenComplete(() {
      if (mounted) setState(() => _pending--);
    });
  }

  Future<void> _submit(String text, {Lang? spoken, bool voice = false}) async {
    final app = _app;
    final from = spoken ?? detectLang(text);
    // 상대 언어 자동 전환: 들린 외국어가 지금 상대 언어와 다르면 바꾼다.
    if (from != app.myLang && from != app.partnerLang && !app.partnerLocked) {
      await app.update(partnerLang: from);
    }
    final to = interpretTarget(from, mine: app.myLang, partner: app.partnerLang);
    try {
      final ctx = _log.reversed.take(2).map((u) => u.result.text).toList().reversed.join('\n');
      final r = await app.translator.translate(text, from: from, to: to, context: ctx);
      if (!mounted) return;
      setState(() => _log.add(Utterance(r, DateTime.now(), voice: voice)));
      final mode = to == app.myLang ? app.toMeOutput : app.toPartnerOutput;
      // 음성은 기다리지 않는다: 말하는 동안에도 다음 문장을 받을 수 있게.
      if (mode.speaks) unawaited(app.speaker.speak(r.output, to));
    } catch (e) {
      _snack('번역 실패: $e');
    }
  }

  /// 음성 인식 모델을 확인하고 작업 스레드를 띄운다.
  Future<bool> _ensureSpeech() async {
    final speech = _app.speech;
    if (!speech.supported) {
      _snack('이 기기에서는 음성 인식을 쓸 수 없습니다.');
      return false;
    }
    if (!await speech.installed(SttModelId.senseVoice)) {
      _snack('음성 인식 모델이 없습니다. 설정 → 음성 인식에서 먼저 받으세요 (약 160MB).');
      return false;
    }
    try {
      await speech.start();
      return true;
    } catch (e) {
      _snack('음성 인식 시작 실패: $e');
      return false;
    }
  }

  // ───────── 실시간 통역 ─────────

  Future<void> _toggleListening() async {
    if (_listening) return _stopListening();
    setState(() => _starting = true);
    try {
      if (!await _ensureSpeech()) return;
      final app = _app;
      app.speech.resetLive();
      _evSub = app.speech.events.listen(_onSpeech);
      final stream = await app.mic.start();
      _micSub = stream.listen((s) {
        // 앱이 말하는 동안 들어오는 소리는 버린다 (자기 목소리를 다시 통역하지 않게).
        if (!app.speaker.speaking.value) app.speech.feed(s);
      });
      app.speaker.speaking.addListener(_onSpeakingChanged);
      unawaited(WakelockPlus.enable().catchError((_) {}));
      if (mounted) setState(() => _listening = true);
    } catch (e) {
      await _evSub?.cancel();
      _evSub = null;
      _snack('$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  void _onSpeakingChanged() {
    // 말하기 시작·끝날 때 반쯤 들은 소리를 버린다.
    _app.speech.resetLive();
    if (mounted) setState(() => _partial = '');
  }

  void _onSpeech(SpeechEvent e) {
    if (!mounted) return;
    if (!e.isFinal) {
      setState(() {
        _partial = e.text;
        _partialLang = e.lang;
      });
      return;
    }
    setState(() => _partial = '');
    if (e.text.isNotEmpty) _enqueue(e.text, spoken: e.lang, voice: true);
  }

  Future<void> _stopListening() async {
    final app = _app;
    app.speaker.speaking.removeListener(_onSpeakingChanged);
    await _micSub?.cancel();
    _micSub = null;
    await app.mic.stop();
    app.speech.flush(); // 말하던 문장은 마저 통역
    // 마지막 문장 결과를 잠깐 기다린 뒤 구독을 끊는다.
    final sub = _evSub;
    _evSub = null;
    Future.delayed(const Duration(seconds: 4), () => sub?.cancel());
    unawaited(WakelockPlus.disable().catchError((_) {}));
    if (mounted) {
      setState(() {
        _listening = false;
        _partial = '';
      });
    }
  }

  void _stopAll() {
    if (_listening) {
      _app.speaker.speaking.removeListener(_onSpeakingChanged);
      _micSub?.cancel();
      _evSub?.cancel();
      _app.mic.stop();
      WakelockPlus.disable().catchError((_) {});
    }
    if (_holdLang != null) _app.mic.stop();
  }

  // ───────── 문장 통역: 눌러서 말하고, 다시 눌러 끝 ─────────

  Future<void> _toggleHold(Lang lang) async {
    final app = _app;
    if (_holdLang != null) {
      final was = _holdLang!;
      await _micSub?.cancel();
      _micSub = null;
      await app.mic.stop();
      final total = _holdBuf.fold<int>(0, (n, b) => n + b.length);
      final all = Float32List(total);
      var o = 0;
      for (final b in _holdBuf) {
        all.setAll(o, b);
        o += b.length;
      }
      _holdBuf.clear();
      setState(() {
        _holdLang = null;
        _recognizing = true;
      });
      try {
        if (total < 16000 * 0.3) return;
        final r = await app.speech.recognize(all, force: was);
        if (r == null) {
          _snack('말소리를 알아듣지 못했습니다. 다시 말해 주세요.');
        } else {
          _enqueue(r.text, spoken: was, voice: true);
        }
      } catch (e) {
        _snack('음성 인식 실패: $e');
      } finally {
        if (mounted) setState(() => _recognizing = false);
      }
      return;
    }
    if (_listening) await _stopListening();
    if (!await _ensureSpeech()) return;
    await app.speaker.stop();
    try {
      _holdBuf.clear();
      final stream = await app.mic.start();
      _micSub = stream.listen(_holdBuf.add);
      if (mounted) setState(() => _holdLang = lang);
    } catch (e) {
      _snack('$e'.replaceFirst('Exception: ', ''));
    }
  }

  // ───────── 대화 저장 ─────────

  Future<void> _saveConversation() async {
    final app = _app;
    if (_log.isEmpty) return;
    final t0 = _log.first.at;
    final now = DateTime.now();
    final langs = {for (final u in _log) u.result.from, for (final u in _log) u.result.to}..remove(Lang.ko);
    final r = RecordSession(
      id: 'c${now.millisecondsSinceEpoch}',
      title: '통역 대화 ${langs.map((l) => l.koName).join('·')} ${_stamp(t0)}',
      kind: RecordKind.conversation,
      createdAt: t0,
      duration: _log.last.at.difference(t0).inMilliseconds / 1000,
      segments: [
        for (final u in _log)
          Segment(
            start: u.at.difference(t0).inMilliseconds / 1000,
            end: u.at.difference(t0).inMilliseconds / 1000,
            lang: u.result.from,
            text: u.result.text,
            translation: u.result.output,
            speaker: u.result.from == app.myLang ? 0 : 1,
          ),
      ],
      speakerNames: {0: '나', 1: '상대'},
    );
    try {
      await app.records.save(r);
      app.recordsChanged.value++;
      _snack('기록 탭에 저장했습니다: ${r.title}');
    } catch (e) {
      _snack('저장 실패: $e');
    }
  }

  static String _stamp(DateTime d) =>
      '${d.month}/${d.day} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final busy = _pending > 0 || _recognizing;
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
                  onSelected: (_) async {
                    if (_listening) await _stopListening();
                    setState(() => _mode = m);
                  },
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('상대 '),
                  DropdownButton<Lang>(
                    value: app.partnerLang,
                    items: [
                      for (final l in Lang.values.where((l) => l != app.myLang))
                        DropdownMenuItem(value: l, child: Text(l.koName)),
                    ],
                    onChanged: (l) => app.update(partnerLang: l),
                  ),
                  IconButton(
                    tooltip: app.partnerLocked ? '상대 언어 고정됨 (누르면 자동 전환)' : '들린 외국어로 자동 전환 (누르면 고정)',
                    icon: Icon(app.partnerLocked ? Icons.lock : Icons.lock_open),
                    onPressed: () => app.update(partnerLocked: !app.partnerLocked),
                  ),
                  IconButton(
                    tooltip: '대화를 기록에 저장',
                    icon: const Icon(Icons.save_alt),
                    onPressed: _log.isEmpty ? null : _saveConversation,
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
        if (busy) const LinearProgressIndicator(minHeight: 2) else const SizedBox(height: 2),
        Expanded(child: _mode == InterpretMode.sentence ? _splitView(context, app) : _realtimeView(context, app)),
      ],
    );
  }

  /// 실시간: 한 줄기 대화 목록 + 큰 마이크 버튼 + 입력줄. 언어는 자동 판별.
  Widget _realtimeView(BuildContext context, AppState app) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      children: [
        Expanded(
          child: _log.isEmpty && _partial.isEmpty
              ? _Hint(
                  _listening
                      ? '듣고 있습니다… 한국어나 ${app.partnerLang.koName}로 말하세요.'
                      : '마이크를 켜면 들리는 말을 자동으로 알아듣고\n한국어 ↔ 상대 언어로 계속 통역합니다.\n(글자로 입력해도 됩니다)',
                )
              : ListView.builder(
                  reverse: true,
                  padding: const EdgeInsets.all(12),
                  itemCount: _log.length + (_partial.isEmpty ? 0 : 1),
                  itemBuilder: (_, i) {
                    if (_partial.isNotEmpty) {
                      if (i == 0) {
                        return _PartialBubble(text: _partial, lang: _partialLang, mine: _partialLang == app.myLang);
                      }
                      i--;
                    }
                    final u = _log[_log.length - 1 - i];
                    return _Bubble(u: u, mine: u.result.from == app.myLang);
                  },
                ),
        ),
        Padding(
          padding: const EdgeInsets.only(top: 4),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                height: 56,
                child: FilledButton.icon(
                  style: FilledButton.styleFrom(
                    backgroundColor: _listening ? cs.error : null,
                    padding: const EdgeInsets.symmetric(horizontal: 28),
                  ),
                  onPressed: _starting ? null : _toggleListening,
                  icon: _starting
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                      : Icon(_listening ? Icons.stop : Icons.mic),
                  label: Text(_listening ? '듣기 멈춤' : '실시간 통역 시작', style: const TextStyle(fontSize: 17)),
                ),
              ),
              if (_listening)
                ValueListenableBuilder<bool>(
                  valueListenable: app.speaker.speaking,
                  builder: (_, s, _) => Padding(
                    padding: const EdgeInsets.only(left: 12),
                    child: Text(s ? '🔊 말하는 중' : '🎙 듣는 중', style: TextStyle(color: cs.onSurfaceVariant)),
                  ),
                ),
            ],
          ),
        ),
        _InputBar(hint: '아무 언어로 입력 (자동 판별)', onSubmit: (t) => _enqueue(t)),
      ],
    );
  }

  /// 문장 통역: 화면을 둘로 나눔. 각 칸은 그 사람의 언어로 대화를 보여준다.
  Widget _splitView(BuildContext context, AppState app) {
    final wide = isWideLayout(context);
    Widget pane(Lang lang) => _SpeakerPane(
      lang: lang,
      log: _log,
      recording: _holdLang == lang,
      micEnabled: !_recognizing && (_holdLang == null || _holdLang == lang),
      onSubmit: (t) => _enqueue(t, spoken: lang),
      onMic: () => _toggleHold(lang),
      onReplay: (text, l) => app.speaker.speak(text, l),
    );
    final partnerPane = pane(app.partnerLang);
    final myPane = pane(app.myLang);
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
    required this.onReplay,
    required this.recording,
    required this.micEnabled,
  });

  final Lang lang;
  final List<Utterance> log;
  final ValueChanged<String> onSubmit;
  final VoidCallback onMic;
  final void Function(String, Lang) onReplay;
  final bool recording;
  final bool micEnabled;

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
          color: recording ? cs.errorContainer : cs.secondaryContainer,
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 12),
          child: Text(
            recording ? '${lang.koName} · ${_listeningLabel(lang)}' : lang.koName,
            style: TextStyle(
              color: recording ? cs.onErrorContainer : cs.onSecondaryContainer,
              fontWeight: FontWeight.bold,
            ),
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
                          child: InkWell(
                            onTap: () => onReplay(l.$1, lang),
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
                      ),
                  ],
                ),
        ),
        _InputBar(
          hint: _inputHint(lang),
          onSubmit: onSubmit,
          onMic: micEnabled ? onMic : null,
          micActive: recording,
          micTooltip: recording ? '말 끝 (누르면 번역)' : '눌러서 말하기',
        ),
      ],
    );
  }

  static String _listeningLabel(Lang l) => switch (l) {
    Lang.ko => '듣는 중… 다 말하면 다시 누르세요',
    Lang.zh => '正在听… 说完请再按一次',
    Lang.en => 'Listening… tap again when done',
  };

  static String _greeting(Lang l) => switch (l) {
    Lang.ko => '마이크를 누르고 말하세요',
    Lang.zh => '请按麦克风说话',
    Lang.en => 'Tap the mic and speak',
  };

  static String _inputHint(Lang l) => switch (l) {
    Lang.ko => '한국어 입력',
    Lang.zh => '输入中文',
    Lang.en => 'Type in English',
  };
}

/// 아직 말하는 중인 문장 (회색).
class _PartialBubble extends StatelessWidget {
  const _PartialBubble({required this.text, required this.lang, required this.mine});
  final String text;
  final Lang? lang;
  final bool mine;

  @override
  Widget build(BuildContext context) => Align(
    alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: Text(
        '${lang == null ? '' : '[${lang!.koName}] '}$text …',
        style: TextStyle(color: Theme.of(context).hintColor, fontSize: 17, fontStyle: FontStyle.italic),
      ),
    ),
  );
}

class _Bubble extends StatelessWidget {
  const _Bubble({required this.u, required this.mine});
  final Utterance u;
  final bool mine;

  Future<void> _backTranslate(BuildContext context) async {
    final app = AppScope.of(context);
    final r = u.result;
    try {
      final back = await app.translator.translate(r.output, from: r.to, to: r.from);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('되번역 (뜻이 맞게 전달됐는지 확인)'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('원문: ${r.text}'),
              const SizedBox(height: 8),
              Text('되번역: ${back.output}', style: const TextStyle(fontWeight: FontWeight.w600)),
            ],
          ),
          actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('닫기'))],
        ),
      );
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('되번역 실패: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final app = AppScope.of(context);
    final r = u.result;
    const dense = VisualDensity(horizontal: -4, vertical: -4);
    return Align(
      alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 640),
        child: Card(
          color: mine ? cs.primaryContainer : cs.surfaceContainerHighest,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 4, 2),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${u.voice ? '🎙 ' : ''}${r.from.koName} → ${r.to.koName}',
                  style: Theme.of(context).textTheme.labelSmall,
                ),
                Text(r.text, style: TextStyle(color: cs.onSurfaceVariant)),
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: Text(r.output, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
                ),
                if (r.hasWarning) _Warning(r),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      visualDensity: dense,
                      iconSize: 18,
                      tooltip: '다시 듣기',
                      icon: const Icon(Icons.volume_up),
                      onPressed: () => app.speaker.speak(r.output, r.to),
                    ),
                    IconButton(
                      visualDensity: dense,
                      iconSize: 18,
                      tooltip: '되번역으로 확인',
                      icon: const Icon(Icons.swap_horiz),
                      onPressed: () => _backTranslate(context),
                    ),
                    IconButton(
                      visualDensity: dense,
                      iconSize: 18,
                      tooltip: '번역문 복사',
                      icon: const Icon(Icons.copy),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: r.output));
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('복사했습니다')));
                      },
                    ),
                  ],
                ),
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
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(color: Theme.of(context).hintColor),
      ),
    ),
  );
}

class _InputBar extends StatefulWidget {
  const _InputBar({required this.hint, required this.onSubmit, this.onMic, this.micActive = false, this.micTooltip});
  final String hint;
  final ValueChanged<String> onSubmit;
  final VoidCallback? onMic;
  final bool micActive;
  final String? micTooltip;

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
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
      child: Row(
        children: [
          if (widget.micActive || widget.onMic != null || widget.micTooltip != null) ...[
            IconButton.filled(
              style: IconButton.styleFrom(
                backgroundColor: widget.micActive ? cs.error : cs.secondaryContainer,
                foregroundColor: widget.micActive ? cs.onError : cs.onSecondaryContainer,
                minimumSize: const Size(52, 52),
              ),
              icon: Icon(widget.micActive ? Icons.stop : Icons.mic, size: 28),
              onPressed: widget.onMic,
              tooltip: widget.micTooltip ?? '음성 입력',
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
            child: TextField(
              controller: _c,
              decoration: InputDecoration(hintText: widget.hint, border: const OutlineInputBorder(), isDense: true),
              onSubmitted: (_) => _send(),
            ),
          ),
          IconButton(icon: const Icon(Icons.send), onPressed: _send),
        ],
      ),
    );
  }
}
