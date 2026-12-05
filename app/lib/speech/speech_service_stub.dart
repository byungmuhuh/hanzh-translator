import 'dart:async';
import 'dart:typed_data';

import '../core/lang.dart';
import 'speech_types.dart';

class SpeechService {
  bool get supported => false;
  bool koWhisper = true;
  Stream<SpeechEvent> get events => const Stream.empty();
  Future<bool> installed(SttModelId id) async => false;
  Future<void> download(SttModelId id, {void Function(String, int, int?)? onProgress}) =>
      throw UnsupportedError('이 플랫폼에서는 음성 인식을 지원하지 않습니다.');
  void cancelDownload() {}
  Future<void> remove(SttModelId id) async {}
  Future<void> start() => throw UnsupportedError('이 플랫폼에서는 음성 인식을 지원하지 않습니다.');
  void feed(Float32List samples) {}
  void flush() {}
  void resetLive() {}
  Future<SpeechEvent?> recognize(Float32List samples, {Lang? force}) async => null;
  Future<List<SpeechEvent>> transcribe(Float32List samples, {void Function(int, int)? onProgress}) async => [];
  Future<List<SpeakerTurn>> diarize(Float32List samples, {int? speakers}) async => [];
  Future<void> restart() async {}
  Future<void> stop() async {}
}
