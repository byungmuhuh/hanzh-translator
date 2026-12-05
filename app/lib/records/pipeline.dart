import 'dart:typed_data';

import '../core/lang.dart';
import '../engines/translation_engine.dart';
import '../speech/speech_service.dart';
import '../speech/speech_types.dart';
import 'record_model.dart';

/// 한국어가 아닌 문장을 한국어로 번역해 [Segment.translation] 에 넣는다.
/// [onlyMissing] 이면 이미 번역된 문장은 건너뛴다.
Future<void> translateSegments(
  Translator tr,
  RecordSession r, {
  bool onlyMissing = true,
  void Function(int done, int total)? onProgress,
  bool Function()? cancelled,
}) async {
  final todo = [
    for (final s in r.segments)
      if (s.lang != Lang.ko && (!onlyMissing || s.translation.isEmpty)) s,
  ];
  for (var i = 0; i < todo.length; i++) {
    if (cancelled?.call() ?? false) return;
    onProgress?.call(i, todo.length);
    await translateOne(tr, r, todo[i]);
  }
  onProgress?.call(todo.length, todo.length);
}

/// 한 문장 번역 (앞 문장을 문맥으로).
Future<void> translateOne(Translator tr, RecordSession r, Segment s) async {
  if (s.lang == Lang.ko) {
    s.translation = '';
    return;
  }
  final i = r.segments.indexOf(s);
  final ctx = i > 0 ? r.segments[i - 1].text : '';
  final res = await tr.translate(s.text, from: s.lang, to: Lang.ko, context: ctx);
  s.translation = res.output;
}

/// 화자 구분을 해서 문장마다 화자 번호를 붙인다. 모델이 없으면 아무것도 안 한다.
Future<bool> diarizeInto(SpeechService speech, RecordSession r, Float32List samples, {int? speakers}) async {
  if (!await speech.installed(SttModelId.diarization)) return false;
  final turns = await speech.diarize(samples, speakers: speakers);
  if (turns.isEmpty) return false;
  r.applySpeakerTurns([for (final t in turns) (t.start, t.end, t.speaker)]);
  return true;
}
