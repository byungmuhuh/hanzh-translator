import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../core/lang.dart';
import '../core/settings.dart';
import '../records/pipeline.dart';
import '../records/record_model.dart';
import '../records/record_store.dart';
import '../speech/speech_types.dart';
import 'home.dart';
import 'record_detail_screen.dart';

/// 회의·수업 녹음 화면: 녹음하면서 바로 받아쓰고, 외국어는 한국어로 번역해 보여준다.
/// 멈추면 화자 구분(회의) → 저장 → 상세 화면으로.
class RecordingScreen extends StatefulWidget {
  const RecordingScreen({super.key, required this.kind});
  final RecordKind kind;

  @override
  State<RecordingScreen> createState() => _RecordingScreenState();
}

enum _Phase { ready, starting, recording, finishing }

class _RecordingScreenState extends State<RecordingScreen> {
  late AppState _app;
  late final RecordSession _rec;
  final _title = TextEditingController();
  final _scroll = ScrollController();
  _Phase _phase = _Phase.ready;
  String _status = '';
  String _partial = '';
  WavSink? _sink;
  StreamSubscription<Float32List>? _micSub;
  StreamSubscription<SpeechEvent>? _evSub;
  Timer? _tick;
  Timer? _autosave;
  Future<void> _translating = Future.value();
  Completer<void>? _lastFinal;
  bool _inited = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      final now = DateTime.now();
      _rec = RecordSession(
        id: 'r${now.millisecondsSinceEpoch}',
        title: '${widget.kind.label} ${now.month}/${now.day} ${now.hour}:${now.minute.toString().padLeft(2, '0')}',
        kind: widget.kind,
        createdAt: now,
        hasAudio: true,
      );
      _title.text = _rec.title;
    }
  }

  @override
  void dispose() {
    _tick?.cancel();
    _autosave?.cancel();
    _micSub?.cancel();
    _evSub?.cancel();
    if (_phase == _Phase.recording) {
      _app.mic.stop();
      _sink?.close();
      WakelockPlus.disable().catchError((_) {});
    }
    _title.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _start() async {
    final app = _app;
    if (!await app.speech.installed(SttModelId.senseVoice)) {
      _snack('음성 인식 모델이 없습니다. 설정 → 음성 인식에서 먼저 받으세요.');
      return;
    }
    setState(() {
      _phase = _Phase.starting;
      _status = '음성 인식 준비 중…';
    });
    try {
      await app.speech.start();
      _sink = await app.records.openWav(_rec.id);
      app.speech.resetLive();
      _evSub = app.speech.events.listen(_onSpeech);
      final stream = await app.mic.start();
      _micSub = stream.listen((s) {
        _sink?.add(s);
        app.speech.feed(s);
      });
      unawaited(WakelockPlus.enable().catchError((_) {}));
      _tick = Timer.periodic(const Duration(seconds: 1), (_) {
        if (mounted) setState(() {});
      });
      _autosave = Timer.periodic(const Duration(seconds: 30), (_) => _save());
      setState(() {
        _phase = _Phase.recording;
        _status = '';
      });
    } catch (e) {
      await _evSub?.cancel();
      await _sink?.close();
      await app.records.delete(_rec.id);
      _sink = null;
      setState(() => _phase = _Phase.ready);
      _snack('녹음 시작 실패: ${'$e'.replaceFirst('Exception: ', '')}');
    }
  }

  void _onSpeech(SpeechEvent e) {
    if (!mounted) return;
    if (!e.isFinal) {
      setState(() => _partial = e.text);
      return;
    }
    _lastFinal?.complete();
    _lastFinal = null;
    setState(() => _partial = '');
    if (e.text.isEmpty) return;
    final seg = Segment(start: e.start, end: e.end, lang: e.lang, text: e.text);
    setState(() => _rec.segments.add(seg));
    if (seg.lang != Lang.ko) {
      _translating = _translating.then((_) async {
        try {
          await translateOne(_app.translator, _rec, seg);
          if (mounted) setState(() {});
        } catch (_) {
          // 번역은 나중에 상세 화면에서 다시 할 수 있다.
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_scroll.hasClients) _scroll.jumpTo(_scroll.position.maxScrollExtent);
    });
  }

  Future<void> _save() async {
    _rec.title = _title.text.trim().isEmpty ? _rec.title : _title.text.trim();
    _rec.duration = _sink?.seconds ?? _rec.duration;
    try {
      await _app.records.save(_rec);
    } catch (_) {}
  }

  Future<void> _stop() async {
    final app = _app;
    setState(() {
      _phase = _Phase.finishing;
      _status = '마지막 문장 받아쓰는 중…';
    });
    _tick?.cancel();
    _autosave?.cancel();
    await _micSub?.cancel();
    _micSub = null;
    await app.mic.stop();
    _lastFinal = Completer<void>();
    app.speech.flush();
    await _lastFinal!.future.timeout(const Duration(seconds: 6), onTimeout: () {});
    await _evSub?.cancel();
    _evSub = null;
    _rec.duration = _sink?.seconds ?? 0;
    await _sink?.close();
    _sink = null;
    unawaited(WakelockPlus.disable().catchError((_) {}));

    if (widget.kind == RecordKind.meeting && _rec.segments.isNotEmpty) {
      setState(() => _status = '화자 구분 중…');
      try {
        final path = await app.records.audioPath(_rec.id);
        if (path != null) {
          final (samples, _) = await app.records.readWav(path);
          await diarizeInto(app.speech, _rec, samples);
        }
      } catch (e) {
        _snack('화자 구분 실패 (기록은 저장됩니다): $e');
      }
    }
    setState(() => _status = '번역 마무리 중…');
    await _translating;
    try {
      await translateSegments(app.docTranslator, _rec);
    } catch (_) {}
    await _save();
    app.recordsChanged.value++;
    if (!mounted) return;
    await Navigator.of(context)
        .pushReplacement(MaterialPageRoute<void>(builder: (_) => RecordDetailScreen(record: _rec)));
  }

  Future<bool> _confirmLeave() async {
    if (_phase == _Phase.ready) return true;
    if (_phase != _Phase.recording) return false;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('녹음을 멈추고 저장할까요?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('계속 녹음')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('멈추고 저장')),
        ],
      ),
    );
    if (ok == true) await _stop();
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final secs = _sink?.seconds ?? 0;
    final recording = _phase == _Phase.recording;
    return PopScope(
      canPop: _phase == _Phase.ready,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmLeave() && context.mounted) Navigator.of(context).pop();
      },
      child: Scaffold(
        appBar: AppBar(
          title: TextField(
            controller: _title,
            style: Theme.of(context).textTheme.titleMedium,
            decoration: const InputDecoration(border: InputBorder.none, hintText: '제목'),
          ),
        ),
        body: Column(
          children: [
            Container(
              width: double.infinity,
              color: recording ? cs.errorContainer : cs.surfaceContainerHighest,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  Icon(recording ? Icons.fiber_manual_record : Icons.mic_none, color: recording ? cs.error : null),
                  const SizedBox(width: 8),
                  Text(
                    recording ? '녹음 중 ${fmtTime(secs)}' : (_status.isEmpty ? '녹음 준비' : _status),
                    style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  const Spacer(),
                  Text('${_rec.segments.length}문장'),
                ],
              ),
            ),
            if (_phase == _Phase.finishing || _phase == _Phase.starting) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _rec.segments.isEmpty && _partial.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _phase == _Phase.ready
                              ? '녹음을 시작하면 들리는 말을 바로 받아쓰고,\n중국어 · 영어는 한국어 번역을 함께 보여줍니다.\n\n'
                                    '• 녹음하는 동안 화면이 꺼지지 않게 둡니다.\n'
                                    '• 휴대폰은 말하는 사람 가까이 두세요.\n'
                                    '${widget.kind == RecordKind.meeting ? '• 멈추면 화자를 자동으로 나눕니다 (화자 구분 모델이 있을 때).' : '• 멈추면 AI 수업 노트를 만들 수 있습니다.'}'
                              : '듣고 있습니다…',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Theme.of(context).hintColor),
                        ),
                      ),
                    )
                  : ListView(
                      controller: _scroll,
                      padding: const EdgeInsets.all(12),
                      children: [
                        for (final s in _rec.segments)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  '${fmtTime(s.start)} · ${s.lang.koName}',
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                                Text(s.text, style: const TextStyle(fontSize: 16)),
                                if (s.lang != Lang.ko)
                                  Text(
                                    s.translation.isEmpty ? '번역 중…' : s.translation,
                                    style: TextStyle(fontSize: 16, color: cs.primary, fontWeight: FontWeight.w600),
                                  ),
                              ],
                            ),
                          ),
                        if (_partial.isNotEmpty)
                          Text(
                            '$_partial …',
                            style: TextStyle(color: Theme.of(context).hintColor, fontStyle: FontStyle.italic),
                          ),
                      ],
                    ),
            ),
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: SizedBox(
                  width: double.infinity,
                  height: 56,
                  child: switch (_phase) {
                    _Phase.ready => FilledButton.icon(
                      onPressed: _start,
                      icon: const Icon(Icons.fiber_manual_record),
                      label: Text('${widget.kind.label} 녹음 시작', style: const TextStyle(fontSize: 17)),
                    ),
                    _Phase.recording => FilledButton.icon(
                      style: FilledButton.styleFrom(backgroundColor: cs.error),
                      onPressed: _stop,
                      icon: const Icon(Icons.stop),
                      label: const Text('멈추고 저장', style: TextStyle(fontSize: 17)),
                    ),
                    _ => FilledButton.icon(
                      onPressed: null,
                      icon: const Icon(Icons.hourglass_top),
                      label: Text(_status),
                    ),
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
