import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../core/lang.dart';

/// 음성 출력. 지금은 OS 기본 TTS(flutter_tts), 이후 CosyVoice 2 로 교체.
/// 문장을 차례로 읽고, 읽는 동안 [speaking] 이 true 다 (그동안 마이크 입력을 버려 자기 목소리를 통역하지 않게).
class Speaker {
  FlutterTts? _tts;
  final speaking = ValueNotifier<bool>(false);
  final _queue = <(String, Lang)>[];
  bool _running = false;

  /// 말하기 속도 (0.3~1.0, 기본 0.5).
  double rate = 0.5;

  FlutterTts _engine() {
    final t = _tts ??= FlutterTts();
    return t;
  }

  /// 줄을 세워 읽는다. 앞 문장이 끝나면 다음 문장.
  Future<void> speak(String text, Lang lang) async {
    if (text.trim().isEmpty) return;
    _queue.add((text, lang));
    if (_running) return;
    _running = true;
    speaking.value = true;
    try {
      while (_queue.isNotEmpty) {
        final (t, l) = _queue.removeAt(0);
        try {
          final tts = _engine();
          await tts.awaitSpeakCompletion(true);
          await tts.setLanguage(l.locale);
          await tts.setSpeechRate(rate);
          final words = t.length;
          await tts.speak(t).timeout(Duration(seconds: 10 + words ~/ 3));
        } catch (_) {
          // 해당 언어 음성이 설치되지 않은 기기에서는 조용히 넘어간다.
        }
      }
    } finally {
      _running = false;
      speaking.value = false;
    }
  }

  /// 이 기기에 [l] 음성이 있는지. 알 수 없으면 null.
  Future<bool?> hasVoice(Lang l) async {
    try {
      final voices = await _engine().getVoices;
      if (voices is List && voices.isNotEmpty) {
        return voices.any((v) {
          if (v is! Map) return false;
          final loc = '${v['locale'] ?? v['language'] ?? ''}'.toLowerCase().replaceAll('_', '-');
          return loc.startsWith(l.name);
        });
      }
    } catch (_) {}
    return null;
  }

  Future<void> stop() async {
    _queue.clear();
    try {
      await _tts?.stop();
    } catch (_) {}
  }
}
