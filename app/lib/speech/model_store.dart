import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'speech_types.dart';

/// 모델 파일 하나를 구하는 방법: 파일 직접 받기 또는 압축 묶음에서 꺼내기.
class _Source {
  const _Source.file(this.url) : inner = null;
  const _Source.tar(this.url, this.inner);
  final String url;
  final String? inner;
}

class _Part {
  const _Part(this.name, this.sources);
  final String name;
  final List<_Source> sources;
}

const _gh = 'https://github.com/k2-fsa/sherpa-onnx/releases/download';
const _hfHosts = ['https://hf-mirror.com', 'https://huggingface.co'];

List<_Source> _hf(String repo, String file) => [for (final h in _hfHosts) _Source.file('$h/$repo/resolve/main/$file')];

/// 순서: 중국 안(VPN 없음)에서도 되는 곳을 섞어 차례로 시도한다.
final Map<SttModelId, List<_Part>> _specs = {
  SttModelId.senseVoice: [
    _Part('model.onnx', [
      const _Source.tar(
        '$_gh/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17.tar.bz2',
        'model.int8.onnx',
      ),
      ..._hf('csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17', 'model.int8.onnx'),
    ]),
    _Part('tokens.txt', [
      const _Source.tar(
        '$_gh/asr-models/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-int8-2024-07-17.tar.bz2',
        'tokens.txt',
      ),
      ..._hf('csukuangfj/sherpa-onnx-sense-voice-zh-en-ja-ko-yue-2024-07-17', 'tokens.txt'),
    ]),
  ],
  SttModelId.whisperKo: [
    _Part('encoder.onnx', [
      ..._hf('csukuangfj/sherpa-onnx-whisper-small', 'small-encoder.int8.onnx'),
      const _Source.tar('$_gh/asr-models/sherpa-onnx-whisper-small.tar.bz2', 'small-encoder.int8.onnx'),
    ]),
    _Part('decoder.onnx', [
      ..._hf('csukuangfj/sherpa-onnx-whisper-small', 'small-decoder.int8.onnx'),
      const _Source.tar('$_gh/asr-models/sherpa-onnx-whisper-small.tar.bz2', 'small-decoder.int8.onnx'),
    ]),
    _Part('tokens.txt', [
      ..._hf('csukuangfj/sherpa-onnx-whisper-small', 'small-tokens.txt'),
      const _Source.tar('$_gh/asr-models/sherpa-onnx-whisper-small.tar.bz2', 'small-tokens.txt'),
    ]),
  ],
  SttModelId.diarization: [
    _Part('segmentation.onnx', [
      const _Source.tar(
        '$_gh/speaker-segmentation-models/sherpa-onnx-pyannote-segmentation-3-0.tar.bz2',
        'model.int8.onnx',
      ),
      ..._hf('csukuangfj/sherpa-onnx-pyannote-segmentation-3-0', 'model.int8.onnx'),
    ]),
    _Part('embedding.onnx', [
      const _Source.file('$_gh/speaker-recongition-models/3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx'),
      ..._hf('csukuangfj/speaker-embedding-models', '3dspeaker_speech_campplus_sv_zh_en_16k-common_advanced.onnx'),
    ]),
  ],
};

typedef DownloadProgress = void Function(String label, int received, int? total);

/// 음성 인식 모델 보관소: <앱 데이터>/stt/<모델>/
class SttModelStore {
  SttModelStore({String? root}) : _rootOverride = root;

  final String? _rootOverride;
  String? _root;
  bool _cancel = false;

  Future<String> root() async {
    if (_root != null) return _root!;
    if (_rootOverride != null) return _root = _rootOverride;
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}stt');
    await d.create(recursive: true);
    return _root = d.path;
  }

  Future<String> dirOf(SttModelId id) async {
    final d = Directory('${await root()}${Platform.pathSeparator}${id.name}');
    await d.create(recursive: true);
    return d.path;
  }

  /// 모델 파일 경로 (없으면 null).
  Future<Map<String, String>?> paths(SttModelId id) async {
    final dir = await dirOf(id);
    final m = <String, String>{};
    for (final p in _specs[id]!) {
      final f = File('$dir${Platform.pathSeparator}${p.name}');
      if (!f.existsSync() || f.lengthSync() == 0) return null;
      m[p.name] = f.path;
    }
    return m;
  }

  Future<bool> installed(SttModelId id) async => await paths(id) != null;

  Future<void> remove(SttModelId id) async {
    final d = Directory(await dirOf(id));
    if (d.existsSync()) await d.delete(recursive: true);
  }

  void cancel() => _cancel = true;

  Future<void> download(SttModelId id, {DownloadProgress? onProgress}) async {
    _cancel = false;
    final dir = await dirOf(id);
    final tmp = await Directory(dir).createTemp('dl');
    final extracted = <String, String>{}; // tar url → 풀린 폴더
    final client = http.Client();
    try {
      for (final part in _specs[id]!) {
        final dest = File('$dir${Platform.pathSeparator}${part.name}');
        if (dest.existsSync() && dest.lengthSync() > 0) continue;
        final errors = <String>[];
        var ok = false;
        for (final src in part.sources) {
          if (_cancel) throw Exception('취소됨');
          try {
            if (src.inner == null) {
              await _fetch(client, src.url, dest.path, (r, t) => onProgress?.call(part.name, r, t));
            } else {
              var out = extracted[src.url];
              if (out == null) {
                final tarPath = '${tmp.path}${Platform.pathSeparator}pkg.tar.bz2';
                await _fetch(client, src.url, tarPath, (r, t) => onProgress?.call('${id.name} 묶음', r, t));
                onProgress?.call('압축 풀기', 0, null);
                out = '${tmp.path}${Platform.pathSeparator}x${extracted.length}';
                final o = out;
                // 큰 파일이라 화면이 멈추지 않도록 다른 스레드에서 푼다.
                await Isolate.run(() => extractFileToDisk(tarPath, o));
                File(tarPath).deleteSync();
                extracted[src.url] = out;
              }
              final found = Directory(out)
                  .listSync(recursive: true)
                  .whereType<File>()
                  .where((f) => f.uri.pathSegments.last == src.inner)
                  .firstOrNull;
              if (found == null) throw Exception('묶음 안에 ${src.inner} 없음');
              await found.rename(dest.path).catchError((_) => found.copy(dest.path));
            }
            ok = true;
            break;
          } catch (e) {
            if (_cancel) rethrow;
            errors.add('${Uri.parse(src.url).host}: $e');
          }
        }
        if (!ok) throw Exception('${part.name} 을(를) 받지 못했습니다.\n${errors.join('\n')}');
      }
    } finally {
      client.close();
      try {
        tmp.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  Future<void> _fetch(http.Client client, String url, String path, void Function(int, int?) progress) async {
    final resp = await client.send(http.Request('GET', Uri.parse(url))).timeout(const Duration(seconds: 30));
    if (resp.statusCode != 200) throw Exception('HTTP ${resp.statusCode}');
    final part = File('$path.part');
    final sink = part.openWrite();
    var got = 0;
    try {
      await for (final chunk in resp.stream.timeout(const Duration(seconds: 60))) {
        if (_cancel) throw Exception('취소됨');
        sink.add(chunk);
        got += chunk.length;
        progress(got, resp.contentLength);
      }
    } finally {
      await sink.close();
    }
    if (resp.contentLength != null && got != resp.contentLength) throw Exception('받다가 끊김');
    await part.rename(path);
  }
}
