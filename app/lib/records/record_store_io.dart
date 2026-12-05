import 'dart:io';
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';

import '../speech/speech_types.dart' show resampleTo16k;
import 'record_model.dart';

/// 기록 저장: `앱 데이터/records/(id)/record.json`, `audio.wav`
class RecordStore {
  RecordStore({String? root}) : _rootOverride = root;
  final String? _rootOverride;

  bool get supported => true;

  Future<Directory> _root() async {
    final base = _rootOverride ?? (await getApplicationSupportDirectory()).path;
    final d = Directory('$base${Platform.pathSeparator}records');
    await d.create(recursive: true);
    return d;
  }

  Future<Directory> _dir(String id) async {
    final d = Directory('${(await _root()).path}${Platform.pathSeparator}$id');
    await d.create(recursive: true);
    return d;
  }

  Future<List<RecordSession>> list() async {
    final out = <RecordSession>[];
    for (final d in (await _root()).listSync().whereType<Directory>()) {
      final f = File('${d.path}${Platform.pathSeparator}record.json');
      if (!f.existsSync()) continue;
      try {
        out.add(RecordSession.fromJsonString(await f.readAsString()));
      } catch (_) {}
    }
    out.sort((a, b) => b.createdAt.compareTo(a.createdAt));
    return out;
  }

  Future<void> save(RecordSession r) async {
    final f = File('${(await _dir(r.id)).path}${Platform.pathSeparator}record.json');
    final tmp = File('${f.path}.tmp');
    await tmp.writeAsString(r.toJsonString(), flush: true);
    await tmp.rename(f.path);
  }

  Future<void> delete(String id) async {
    final d = await _dir(id);
    if (d.existsSync()) await d.delete(recursive: true);
  }

  Future<String?> audioPath(String id) async {
    final f = File('${(await _dir(id)).path}${Platform.pathSeparator}audio.wav');
    return f.existsSync() ? f.path : null;
  }

  /// 녹음하면서 바로 파일에 쓴다 (앱이 꺼져도 그때까지는 남도록 머리말을 주기적으로 갱신).
  Future<WavSink> openWav(String id) async =>
      _FileWavSink(await File('${(await _dir(id)).path}${Platform.pathSeparator}audio.wav').open(mode: FileMode.write));

  /// 16bit PCM WAV 읽기 → (소리, 샘플레이트). 여러 채널이면 섞어서 하나로.
  Future<(Float32List, int)> readWav(String path) async => parseWav(await File(path).readAsBytes());

  /// 가져온 WAV 를 16kHz 로 바꿔 기록 폴더에 저장하고, 그 소리를 돌려준다.
  Future<Float32List> importAudio(String id, Uint8List bytes) async {
    final (raw, rate) = parseWav(bytes);
    final s = resampleTo16k(raw, rate);
    final sink = await openWav(id);
    for (var i = 0; i < s.length; i += 160000) {
      sink.add(Float32List.sublistView(s, i, (i + 160000).clamp(0, s.length)));
    }
    await sink.close();
    return s;
  }

  static (Float32List, int) parseWav(Uint8List b) {
    final bd = ByteData.sublistView(b);
    if (b.length < 12 || String.fromCharCodes(b.sublist(0, 4)) != 'RIFF') {
      throw Exception('WAV 파일이 아닙니다 (지금은 WAV 만 지원).');
    }
    var p = 12, rate = 16000, channels = 1, bits = 16;
    while (p + 8 <= b.length) {
      final id = String.fromCharCodes(b.sublist(p, p + 4));
      var size = bd.getUint32(p + 4, Endian.little);
      if (id == 'fmt ') {
        channels = bd.getUint16(p + 10, Endian.little);
        rate = bd.getUint32(p + 12, Endian.little);
        bits = bd.getUint16(p + 22, Endian.little);
      } else if (id == 'data') {
        if (bits != 16) throw Exception('16bit WAV 만 지원합니다 (이 파일: ${bits}bit).');
        if (p + 8 + size > b.length) size = b.length - p - 8;
        final frames = size ~/ (2 * channels);
        final out = Float32List(frames);
        for (var i = 0; i < frames; i++) {
          var v = 0;
          for (var c = 0; c < channels; c++) {
            v += bd.getInt16(p + 8 + (i * channels + c) * 2, Endian.little);
          }
          out[i] = v / channels / 32768;
        }
        return (out, rate);
      }
      p += 8 + size + (size.isOdd ? 1 : 0);
    }
    throw Exception('WAV 에 소리 데이터가 없습니다.');
  }
}

abstract class WavSink {
  void add(Float32List samples);
  double get seconds;
  Future<void> close();
}

class _FileWavSink implements WavSink {
  _FileWavSink(this._f) {
    _f.writeFromSync(_header(0));
  }

  final RandomAccessFile _f;
  int _samples = 0;
  int _sinceHeader = 0;

  @override
  double get seconds => _samples / 16000;

  @override
  void add(Float32List s) {
    final bytes = ByteData(s.length * 2);
    for (var i = 0; i < s.length; i++) {
      bytes.setInt16(i * 2, (s[i].clamp(-1.0, 1.0) * 32767).round(), Endian.little);
    }
    _f.writeFromSync(bytes.buffer.asUint8List());
    _samples += s.length;
    _sinceHeader += s.length;
    if (_sinceHeader > 16000 * 10) {
      _sinceHeader = 0;
      _fixHeader();
    }
  }

  void _fixHeader() {
    final pos = _f.positionSync();
    _f.setPositionSync(0);
    _f.writeFromSync(_header(_samples * 2));
    _f.setPositionSync(pos);
  }

  @override
  Future<void> close() async {
    _fixHeader();
    await _f.close();
  }

  static Uint8List _header(int dataBytes) {
    final h = ByteData(44);
    void str(int o, String s) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(o + i, s.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    h.setUint32(4, 36 + dataBytes, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, 1, Endian.little);
    h.setUint32(24, 16000, Endian.little);
    h.setUint32(28, 32000, Endian.little);
    h.setUint16(32, 2, Endian.little);
    h.setUint16(34, 16, Endian.little);
    str(36, 'data');
    h.setUint32(40, dataBytes, Endian.little);
    return h.buffer.asUint8List();
  }
}
