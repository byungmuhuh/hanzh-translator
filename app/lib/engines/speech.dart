import 'package:flutter_tts/flutter_tts.dart';

import '../core/lang.dart';

/// 음성 인식 결과 한 조각.
class SttSegment {
  SttSegment(this.text, this.lang, {this.isFinal = true});
  final String text;
  final Lang lang;
  final bool isFinal;
}

/// 음성 인식 인터페이스.
/// 실제 구현: sherpa-onnx (중국어 SenseVoice, 한국어 Whisper) — 2단계에서 연결.
abstract class SttEngine {
  bool get available;
  Stream<SttSegment> listen({Set<Lang> langs});
  Future<void> stop();
}

/// 아직 음성 인식 모델이 없을 때 쓰는 자리 표시 구현.
class UnavailableStt implements SttEngine {
  @override
  bool get available => false;

  @override
  Stream<SttSegment> listen({Set<Lang> langs = const {}}) => const Stream.empty();

  @override
  Future<void> stop() async {}
}

/// 음성 출력. 지금은 OS 기본 TTS(flutter_tts), 이후 CosyVoice 2 로 교체.
class Speaker {
  final _tts = FlutterTts();

  Future<void> speak(String text, Lang lang) async {
    try {
      await _tts.stop();
      await _tts.setLanguage(lang.locale);
      await _tts.speak(text).timeout(const Duration(seconds: 30));
    } catch (_) {
      // 해당 언어 음성이 설치되지 않은 PC 에서는 조용히 넘어간다.
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }
}
