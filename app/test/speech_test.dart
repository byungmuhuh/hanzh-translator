// 실제 음성 인식 모델로 시험한다. 모델이 있는 환경(STT_MODEL_ROOT)에서만 실행된다.
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/lang.dart';
import 'package:hanzh_translator/speech/speech_service_io.dart';
import 'package:hanzh_translator/speech/speech_types.dart';

final _root = Platform.environment['STT_MODEL_ROOT'];
final _wavs = Platform.environment['STT_TEST_WAVS'];
final _lib = Platform.environment['SHERPA_LIB'];

/// 16bit PCM wav 읽기 (테스트용).
(Float32List, int) readWav(String path) {
  final b = File(path).readAsBytesSync();
  final bd = ByteData.sublistView(b);
  var p = 12;
  int rate = 16000;
  while (p < b.length - 8) {
    final id = String.fromCharCodes(b.sublist(p, p + 4));
    final size = bd.getUint32(p + 4, Endian.little);
    if (id == 'fmt ') rate = bd.getUint32(p + 12, Endian.little);
    if (id == 'data') {
      final n = size ~/ 2;
      final out = Float32List(n);
      for (var i = 0; i < n; i++) {
        out[i] = bd.getInt16(p + 8 + i * 2, Endian.little) / 32768;
      }
      return (out, rate);
    }
    p += 8 + size;
  }
  throw 'no data';
}

void main() {
  final skip = _root == null ? 'STT_MODEL_ROOT 없음' : null;

  test(
    '문장 인식 + 언어 판별 (한·중·영)',
    () async {
      final s = SpeechService(libPath: _lib, modelRoot: _root);
      for (final (f, lang) in [('ko.wav', Lang.ko), ('zh.wav', Lang.zh), ('en.wav', Lang.en)]) {
        final (pcm, rate) = readWav('$_wavs/$f');
        final r = await s.recognize(resampleTo16k(pcm, rate));
        // ignore: avoid_print
        print('$f → [${r?.lang.name}] ${r?.text}');
        expect(r?.lang, lang);
        expect(r!.text, isNotEmpty);
      }
      await s.stop();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    '실시간: 조각으로 흘려 넣으면 중간 결과와 확정 문장이 나온다',
    () async {
      final s = SpeechService(libPath: _lib, modelRoot: _root);
      await s.start();
      final events = <SpeechEvent>[];
      final sub = s.events.listen(events.add);
      final ko = readWav('$_wavs/ko.wav').$1, zh = readWav('$_wavs/zh.wav').$1;
      final silence = Float32List(16000);
      final all = Float32List.fromList([...silence, ...ko, ...silence, ...silence, ...zh, ...silence, ...silence]);
      for (var i = 0; i < all.length; i += 1600) {
        s.feed(Float32List.sublistView(all, i, (i + 1600).clamp(0, all.length)));
      }
      s.flush();
      await Future<void>.delayed(const Duration(seconds: 1));
      final deadline = DateTime.now().add(const Duration(seconds: 60));
      while (events.where((e) => e.isFinal).length < 2 && DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      await sub.cancel();
      for (final e in events) {
        // ignore: avoid_print
        print(
          '${e.isFinal ? '확정' : '중간'} [${e.lang.name}] ${e.start.toStringAsFixed(1)}-${e.end.toStringAsFixed(1)} ${e.text}',
        );
      }
      final finals = events.where((e) => e.isFinal).toList();
      expect(finals.map((e) => e.lang), [Lang.ko, Lang.zh]);
      expect(finals.first.start, inInclusiveRange(1.0, 2.5));
      expect(events.any((e) => !e.isFinal), isTrue);
      await s.stop();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 3)),
  );

  test(
    '녹음 파일 받아쓰기 + 화자 구분',
    () async {
      final s = SpeechService(libPath: _lib, modelRoot: _root);
      final (pcm, rate) = readWav('$_wavs/../../four-speakers-zh.wav');
      final samples = resampleTo16k(pcm, rate);
      final segs = await s.transcribe(samples);
      final turns = await s.diarize(samples);
      // ignore: avoid_print
      print('문장 ${segs.length}개, 화자 ${turns.map((t) => t.speaker).toSet().length}명');
      for (final e in segs.take(4)) {
        // ignore: avoid_print
        print('${e.start.toStringAsFixed(1)} [${e.lang.name}] ${e.text}');
      }
      expect(segs, isNotEmpty);
      expect(turns.map((t) => t.speaker).toSet().length, greaterThanOrEqualTo(2));
      await s.stop();
    },
    skip: skip,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
