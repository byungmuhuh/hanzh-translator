import 'dart:async';
import 'dart:typed_data';

import 'package:record/record.dart';

/// 마이크 입력: 16kHz mono, -1~1 float 조각으로 흘려보낸다.
class Mic {
  AudioRecorder? _recorder;
  AudioRecorder get _rec => _recorder ??= AudioRecorder();
  StreamSubscription<Uint8List>? _sub;
  int? _carry; // 조각 경계에서 잘린 바이트

  bool get active => _sub != null;

  /// 마이크는 앱 전체에서 하나만 쓴다 (통역과 녹음이 동시에 잡지 않게).
  Future<Stream<Float32List>> start() async {
    if (active) throw Exception('마이크를 다른 화면(통역 또는 녹음)에서 쓰고 있습니다. 그쪽을 먼저 멈추세요.');
    if (!await _rec.hasPermission()) throw Exception('마이크 권한이 없습니다. 휴대폰 설정에서 마이크를 허용하세요.');
    final out = StreamController<Float32List>();
    final s = await _rec.startStream(
      const RecordConfig(
        encoder: AudioEncoder.pcm16bits,
        sampleRate: 16000,
        numChannels: 1,
        echoCancel: true,
        noiseSuppress: true,
        autoGain: true,
      ),
    );
    _carry = null;
    _sub = s.listen((bytes) => out.add(_toFloat(bytes)), onDone: out.close, onError: out.addError);
    return out.stream;
  }

  Float32List _toFloat(Uint8List b) {
    var bytes = b;
    if (_carry != null) {
      bytes = Uint8List(b.length + 1)
        ..[0] = _carry!
        ..setRange(1, b.length + 1, b);
      _carry = null;
    }
    final n = bytes.length ~/ 2;
    if (bytes.length.isOdd) _carry = bytes.last;
    final bd = ByteData.sublistView(bytes);
    final out = Float32List(n);
    for (var i = 0; i < n; i++) {
      out[i] = bd.getInt16(i * 2, Endian.little) / 32768.0;
    }
    return out;
  }

  Future<void> stop() async {
    await _sub?.cancel();
    _sub = null;
    try {
      await _recorder?.stop();
    } catch (_) {}
  }

  Future<void> dispose() async {
    await stop();
    await _recorder?.dispose();
    _recorder = null;
  }
}
