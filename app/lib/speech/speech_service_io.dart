import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter/services.dart';

import '../core/lang.dart';
import 'model_store.dart';
import 'speech_types.dart';
import 'speech_worker.dart';

/// 음성 인식 서비스: 모델 관리 + 작업 스레드와의 연락.
class SpeechService {
  SpeechService({this.libPath, String? modelRoot}) : store = SttModelStore(root: modelRoot);

  /// 테스트에서만: sherpa-onnx 네이티브 라이브러리 폴더.
  final String? libPath;

  final SttModelStore store;
  bool get supported => true;

  /// 한국어는 Whisper 로 다시 인식 (모델이 있을 때).
  bool koWhisper = true;

  final _events = StreamController<SpeechEvent>.broadcast();
  Stream<SpeechEvent> get events => _events.stream;

  Isolate? _iso;
  SendPort? _send;
  Future<void>? _starting;
  int _nextId = 0;
  final _waiting = <int, Completer<Map>>{};
  final _progress = <int, void Function(int, int)>{};

  Future<bool> installed(SttModelId id) => store.installed(id);
  Future<void> download(SttModelId id, {DownloadProgress? onProgress}) => store.download(id, onProgress: onProgress);
  void cancelDownload() => store.cancel();
  Future<void> remove(SttModelId id) async {
    await stop();
    await store.remove(id);
  }

  /// 모델을 바꿨을 때 다시 불러온다.
  Future<void> restart() async {
    await stop();
    await start();
  }

  Future<String> _vadPath() async {
    final f = File('${await store.root()}${Platform.pathSeparator}silero_vad.onnx');
    if (!f.existsSync()) {
      final data = await rootBundle.load('assets/models/silero_vad.onnx');
      await f.writeAsBytes(data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes));
    }
    return f.path;
  }

  /// 작업 스레드를 띄우고 모델을 불러온다. 음성 인식 모델이 없으면 예외.
  Future<void> start() => _starting ??= _start().catchError((Object e) {
    _starting = null;
    throw e;
  });

  Future<void> _start() async {
    final sense = await store.paths(SttModelId.senseVoice);
    if (sense == null) throw Exception('음성 인식 모델이 없습니다. 설정 → 음성 인식에서 받으세요.');
    final whisper = koWhisper ? await store.paths(SttModelId.whisperKo) : null;
    final diar = await store.paths(SttModelId.diarization);
    final vad = libPath == null ? await _vadPath() : '${await store.root()}/silero_vad.onnx';

    final fromWorker = ReceivePort();
    final ready = Completer<void>();
    fromWorker.listen((msg) {
      if (msg is SendPort) {
        _send = msg;
        msg.send({
          'cmd': 'init',
          'lib': libPath,
          'vad': vad,
          'sense': sense,
          'whisper': whisper,
          'diar': diar,
          'threads': (Platform.numberOfProcessors ~/ 2).clamp(1, 4),
        });
        return;
      }
      final m = msg as Map;
      switch (m['ev']) {
        case 'ready':
          if (!ready.isCompleted) ready.complete();
        case 'error':
          final id = m['id'] as int?;
          final err = Exception(m['msg']);
          if (id != null && _waiting.containsKey(id)) {
            _waiting.remove(id)!.completeError(err);
          } else if (!ready.isCompleted) {
            ready.completeError(err);
          }
        case 'partial' || 'final':
          final text = cleanSttText(m['text'] as String);
          if (text.isEmpty && m['ev'] == 'partial') return;
          _events.add(
            SpeechEvent(
              text: text,
              lang: mapSttLang(m['lang'] as String, text),
              isFinal: m['ev'] == 'final',
              start: (m['start'] as num?)?.toDouble() ?? 0,
              end: (m['end'] as num?)?.toDouble() ?? 0,
            ),
          );
        case 'progress':
          _progress[m['id']]?.call(m['done'] as int, m['total'] as int);
        case 'reply':
          _waiting.remove(m['id'])?.complete(m);
      }
    });
    _iso = await Isolate.spawn(speechWorkerMain, fromWorker.sendPort);
    await ready.future;
  }

  Future<Map> _ask(Map cmd, {void Function(int, int)? onProgress}) async {
    await start();
    final id = _nextId++;
    final c = Completer<Map>();
    _waiting[id] = c;
    if (onProgress != null) _progress[id] = onProgress;
    _send!.send({...cmd, 'id': id});
    try {
      return await c.future;
    } finally {
      _progress.remove(id);
    }
  }

  /// 실시간: 마이크 소리 조각을 넣는다 (16kHz mono float).
  void feed(Float32List samples) => _send?.send({'cmd': 'feed', 'samples': samples});

  /// 실시간: 말하던 문장을 마무리한다 (마이크를 끌 때).
  void flush() => _send?.send({'cmd': 'flush'});

  /// 실시간: 쌓인 소리를 버린다 (앱이 음성으로 말하는 동안 자기 목소리를 듣지 않게).
  void resetLive() => _send?.send({'cmd': 'reset'});

  /// 한 문장 인식 (문장 통역: 누르고 말하기).
  Future<SpeechEvent?> recognize(Float32List samples, {Lang? force}) async {
    final r = await _ask({'cmd': 'recognize', 'samples': samples, 'force': force?.name});
    final text = cleanSttText(r['text'] as String);
    if (text.isEmpty) return null;
    return SpeechEvent(text: text, lang: force ?? mapSttLang(r['lang'] as String, text), isFinal: true);
  }

  /// 녹음 전체를 문장 단위로 받아쓴다.
  Future<List<SpeechEvent>> transcribe(Float32List samples, {void Function(int, int)? onProgress}) async {
    final r = await _ask({'cmd': 'file', 'samples': samples}, onProgress: onProgress);
    return [
      for (final s in (r['segments'] as List).cast<Map>())
        if (cleanSttText(s['text'] as String).isNotEmpty)
          SpeechEvent(
            text: cleanSttText(s['text'] as String),
            lang: mapSttLang(s['lang'] as String, s['text'] as String),
            isFinal: true,
            start: (s['start'] as num).toDouble(),
            end: (s['end'] as num).toDouble(),
          ),
    ];
  }

  /// 화자 구분. [speakers] 를 모르면 null (자동).
  Future<List<SpeakerTurn>> diarize(Float32List samples, {int? speakers}) async {
    final r = await _ask({'cmd': 'diarize', 'samples': samples, 'speakers': speakers});
    return [
      for (final t in (r['turns'] as List).cast<List>())
        SpeakerTurn((t[0] as num).toDouble(), (t[1] as num).toDouble(), (t[2] as num).toInt()),
    ];
  }

  Future<void> stop() async {
    _send?.send({'cmd': 'stop'});
    _iso?.kill(priority: Isolate.beforeNextEvent);
    _iso = null;
    _send = null;
    _starting = null;
    for (final c in _waiting.values) {
      c.completeError(Exception('음성 인식이 중지되었습니다'));
    }
    _waiting.clear();
  }
}
