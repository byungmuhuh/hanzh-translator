import 'dart:isolate';
import 'dart:typed_data';

import 'package:sherpa_onnx/sherpa_onnx.dart' as so;

/// 음성 인식 작업 스레드(Isolate). 화면 스레드를 막지 않도록 VAD·인식·화자 구분을 모두 여기서 한다.
///
/// 받는 명령(Map): init / feed / flush / reset / recognize / file / diarize
/// 보내는 이벤트(Map): ready / error / partial / final / reply / progress
void speechWorkerMain(SendPort toMain) {
  final port = ReceivePort();
  toMain.send(port.sendPort);
  _Worker? w;
  port.listen((msg) {
    final m = msg as Map;
    try {
      switch (m['cmd']) {
        case 'init':
          w?.dispose();
          w = _Worker(m, toMain);
          toMain.send({'ev': 'ready'});
        case 'feed':
          w?.feed(m['samples'] as Float32List);
        case 'flush':
          w?.flush();
        case 'reset':
          w?.resetLive();
        case 'recognize':
          final r = w!.recognize(m['samples'] as Float32List, force: m['force'] as String?);
          toMain.send({'ev': 'reply', 'id': m['id'], 'text': r.$1, 'lang': r.$2});
        case 'file':
          final segs = w!.transcribeAll(m['samples'] as Float32List, (d, n) {
            toMain.send({'ev': 'progress', 'id': m['id'], 'done': d, 'total': n});
          });
          toMain.send({'ev': 'reply', 'id': m['id'], 'segments': segs});
        case 'diarize':
          final turns = w!.diarize(m['samples'] as Float32List, m['speakers'] as int?);
          toMain.send({'ev': 'reply', 'id': m['id'], 'turns': turns});
        case 'stop':
          w?.dispose();
          port.close();
      }
    } catch (e) {
      toMain.send({'ev': 'error', 'id': m['id'], 'msg': '$e'});
    }
  });
}

const _sr = 16000;

class _Worker {
  _Worker(Map m, this.toMain) {
    final lib = m['lib'] as String?;
    so.initBindings(lib);
    threads = (m['threads'] as int?) ?? 2;
    vadPath = m['vad'] as String;
    final sense = (m['sense'] as Map).cast<String, String>();
    senseVoice = so.OfflineRecognizer(
      so.OfflineRecognizerConfig(
        model: so.OfflineModelConfig(
          senseVoice: so.OfflineSenseVoiceModelConfig(model: sense['model.onnx']!, useInverseTextNormalization: true),
          tokens: sense['tokens.txt']!,
          numThreads: threads,
          debug: false,
        ),
      ),
    );
    final wh = (m['whisper'] as Map?)?.cast<String, String>();
    if (wh != null) {
      whisper = so.OfflineRecognizer(
        so.OfflineRecognizerConfig(
          model: so.OfflineModelConfig(
            whisper: so.OfflineWhisperModelConfig(
              encoder: wh['encoder.onnx']!,
              decoder: wh['decoder.onnx']!,
              language: 'ko',
              task: 'transcribe',
            ),
            tokens: wh['tokens.txt']!,
            numThreads: threads,
            debug: false,
          ),
        ),
      );
    }
    diar = (m['diar'] as Map?)?.cast<String, String>();
    vad = _newVad(maxSpeech: 15, minSilence: 0.5);
  }

  final SendPort toMain;
  late final int threads;
  late final String vadPath;
  late final so.OfflineRecognizer senseVoice;
  so.OfflineRecognizer? whisper;
  Map<String, String>? diar;
  late so.VoiceActivityDetector vad;

  // 실시간 처리 상태
  final _pending = <double>[]; // 512 단위로 VAD 에 넣기 전 대기
  final _speech = <double>[]; // 지금 말하는 중인 소리 (중간 결과용)
  int _sinceInterim = 0;
  int _vadBase = 0; // 마지막 리셋 전까지 흘러간 샘플 수
  int _sinceReset = 0; // 마지막 리셋 뒤 VAD 에 넣은 샘플 수

  so.VoiceActivityDetector _newVad({required double maxSpeech, required double minSilence}) => so.VoiceActivityDetector(
    config: so.VadModelConfig(
      sileroVad: so.SileroVadModelConfig(
        model: vadPath,
        threshold: 0.5,
        minSilenceDuration: minSilence,
        minSpeechDuration: 0.25,
        maxSpeechDuration: maxSpeech,
        windowSize: 512,
      ),
      sampleRate: _sr,
      numThreads: 1,
      debug: false,
    ),
    bufferSizeInSeconds: 60,
  );

  (String, String) _decode(so.OfflineRecognizer r, Float32List s) {
    final st = r.createStream();
    st.acceptWaveform(samples: s, sampleRate: _sr);
    r.decode(st);
    final res = r.getResult(st);
    st.free();
    return (res.text, res.lang);
  }

  /// SenseVoice 로 인식·언어 판별 → 한국어면 (있으면) Whisper 로 다시 인식.
  (String, String) recognize(Float32List s, {String? force, bool allowWhisper = true}) {
    var (text, lang) = _decode(senseVoice, s);
    final isKo = force == 'ko' || (force == null && lang.contains('ko'));
    if (force != null) lang = force;
    final w = whisper;
    if (allowWhisper && isKo && w != null && s.length > _sr * 0.4) {
      final (wt, _) = _decode(w, s);
      final secs = s.length / _sr;
      // Whisper 가 없는 말을 지어내는 경우(너무 길거나 빈 결과)는 SenseVoice 결과를 쓴다.
      if (wt.trim().isNotEmpty && wt.length < secs * 15 + 10) {
        text = wt;
        lang = 'ko';
      }
    }
    return (text, lang);
  }

  void feed(Float32List samples) {
    _pending.addAll(samples);
    var i = 0;
    while (_pending.length - i >= 512) {
      final win = Float32List.fromList(_pending.sublist(i, i + 512));
      i += 512;
      _sinceReset += 512;
      vad.acceptWaveform(win);
      if (vad.isDetected()) {
        _speech.addAll(win);
        _sinceInterim += 512;
        if (_sinceInterim >= _sr * 0.8 && _speech.length > _sr * 0.6) {
          _sinceInterim = 0;
          final tail = _speech.length > _sr * 12 ? _speech.sublist(_speech.length - _sr * 12) : _speech;
          final (t, l) = recognize(Float32List.fromList(tail), allowWhisper: false);
          if (t.trim().isNotEmpty) toMain.send({'ev': 'partial', 'text': t, 'lang': l});
        }
      }
      _drain();
    }
    _pending.removeRange(0, i);
  }

  void _drain() {
    while (!vad.isEmpty()) {
      final seg = vad.front();
      vad.pop();
      _speech.clear();
      _sinceInterim = 0;
      final (t, l) = recognize(seg.samples);
      toMain.send({
        'ev': 'final',
        'text': t,
        'lang': l,
        'start': (_vadBase + seg.start) / _sr,
        'end': (_vadBase + seg.start + seg.samples.length) / _sr,
      });
    }
  }

  void flush() {
    vad.flush();
    _drain();
  }

  /// 지금까지 들어온 소리를 버린다 (앱이 스스로 말하는 동안 등). 시간 기준은 유지.
  void resetLive() {
    // 버린 소리도 시간은 흘렀으므로 기준 시각에 더한다.
    _vadBase += _sinceReset + _pending.length;
    _sinceReset = 0;
    vad.reset();
    _pending.clear();
    _speech.clear();
    _sinceInterim = 0;
  }

  /// 녹음 파일 전체: VAD 로 문장 나누기 → 문장마다 인식.
  List<Map<String, Object>> transcribeAll(Float32List all, void Function(int, int) progress) {
    final v = _newVad(maxSpeech: 20, minSilence: 0.4);
    final segs = <so.SpeechSegment>[];
    for (var i = 0; i + 512 <= all.length; i += 512) {
      v.acceptWaveform(Float32List.sublistView(all, i, i + 512));
      while (!v.isEmpty()) {
        segs.add(v.front());
        v.pop();
      }
    }
    v.flush();
    while (!v.isEmpty()) {
      segs.add(v.front());
      v.pop();
    }
    v.free();
    final out = <Map<String, Object>>[];
    for (var k = 0; k < segs.length; k++) {
      progress(k, segs.length);
      final s = segs[k];
      final (t, l) = recognize(s.samples);
      out.add({'text': t, 'lang': l, 'start': s.start / _sr, 'end': (s.start + s.samples.length) / _sr});
    }
    progress(segs.length, segs.length);
    return out;
  }

  List<List<num>> diarize(Float32List all, int? speakers) {
    final d = diar;
    if (d == null) throw Exception('화자 구분 모델이 없습니다');
    final sd = so.OfflineSpeakerDiarization(
      so.OfflineSpeakerDiarizationConfig(
        segmentation: so.OfflineSpeakerSegmentationModelConfig(
          pyannote: so.OfflineSpeakerSegmentationPyannoteModelConfig(model: d['segmentation.onnx']!),
          numThreads: threads,
          debug: false,
        ),
        embedding: so.SpeakerEmbeddingExtractorConfig(model: d['embedding.onnx']!, numThreads: threads, debug: false),
        clustering: so.FastClusteringConfig(numClusters: speakers ?? -1, threshold: 0.6),
        minDurationOn: 0.3,
        minDurationOff: 0.5,
      ),
    );
    final r = sd.process(samples: all);
    sd.free();
    return [
      for (final s in r) [s.start, s.end, s.speaker],
    ];
  }

  void dispose() {
    vad.free();
    senseVoice.free();
    whisper?.free();
  }
}
