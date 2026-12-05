import 'dart:math' as math;
import 'dart:typed_data';

import '../core/lang.dart';

/// 음성 인식 모델 종류.
enum SttModelId {
  /// SenseVoice: 한·중·영 인식 + 언어 판별 (필수, 약 160MB)
  senseVoice('음성 인식 (SenseVoice · 한중영 + 언어 판별)', '약 160MB', true),

  /// Whisper small: 한국어를 더 정확하게 다시 인식 (선택)
  whisperKo('한국어 정밀 인식 (Whisper small)', '약 400MB', false),

  /// 화자 구분: pyannote + CAM++ (회의기록용, 선택)
  diarization('화자 구분 (회의기록)', '약 30MB', false);

  const SttModelId(this.title, this.size, this.required);
  final String title;
  final String size;
  final bool required;
}

/// 음성 인식 결과 (실시간 중간 결과 또는 확정 문장).
class SpeechEvent {
  SpeechEvent({required this.text, required this.lang, required this.isFinal, this.start = 0, this.end = 0});

  final String text;
  final Lang lang;
  final bool isFinal;

  /// 녹음 시작 기준 초.
  final double start;
  final double end;
}

/// 화자 구분 구간.
class SpeakerTurn {
  SpeakerTurn(this.start, this.end, this.speaker);
  final double start;
  final double end;
  final int speaker;
}

/// SenseVoice 의 언어 태그(<|zh|> 등)를 앱 언어로. 일본어·광둥어 등은 글자로 다시 판단.
Lang mapSttLang(String tag, String text) {
  final t = tag.replaceAll(RegExp(r'[<|>]'), '').trim();
  switch (t) {
    case 'ko':
      return Lang.ko;
    case 'zh' || 'yue':
      return Lang.zh;
    case 'en':
      return Lang.en;
  }
  return detectLang(text);
}

/// 인식 결과 정리: SenseVoice 의 특수 태그 제거, 의미 없는 짧은 소리 버리기.
String cleanSttText(String s) {
  final t = s.replaceAll(RegExp(r'<\|[^|]*\|>'), '').trim();
  if (RegExp(r'^[\s.,。，、?？!！嗯啊呃哦]*$').hasMatch(t)) return '';
  return t;
}

/// 16kHz 가 아닌 소리를 16kHz 로 (선형 보간).
Float32List resampleTo16k(Float32List s, int rate) {
  if (rate == 16000) return s;
  final n = (s.length * 16000 / rate).floor();
  final out = Float32List(n);
  for (var i = 0; i < n; i++) {
    final x = i * rate / 16000;
    final j = x.floor();
    final f = x - j;
    final a = s[math.min(j, s.length - 1)], b = s[math.min(j + 1, s.length - 1)];
    out[i] = a + (b - a) * f;
  }
  return out;
}
