import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

import 'gpu.dart';
import 'shared_models.dart';

/// 기기 안 번역 엔진.
/// - Windows: 앱 폴더\llama\llama-server.exe
/// - Android: APK 의 네이티브 라이브러리 폴더에 든 libllama_server.so (실행 파일)
/// 모델은 앱 데이터 폴더(models) 에 받는다.
class LocalLlama {
  LocalLlama({this.port = 18080, this.model = GgufModel.hyMt3});

  final int port;

  /// 지금 쓰는 모델. 바꿀 때는 [switchModel] (실행 중인 엔진을 내린다).
  GgufModel model;

  Future<void> switchModel(GgufModel m) async {
    if (m.id == model.id) return;
    await stop();
    model = m;
  }

  Process? _proc;
  Future<void>? _starting;
  bool _cancel = false;
  final List<String> _log = [];

  String get baseUrl => 'http://127.0.0.1:$port';

  /// 설정의 "GPU 사용". Windows 에서만 쓴다.
  static bool useGpu = true;
  static bool _gpuFailed = false;
  static Future<String>? _gpuName;

  /// 지금 떠 있는 엔진이 쓰는 그래픽 장치 ('' 이면 CPU).
  String device = '';
  bool _stopRequested = false;

  Future<String> gpuName() async {
    final exe = serverExe;
    if (exe == null || !Platform.isWindows) return '';
    return _gpuName ??= Process.run(exe, ['--list-devices'], workingDirectory: File(exe).parent.path)
        .timeout(const Duration(seconds: 60))
        .then((r) => parseGpuName('${r.stdout}'), onError: (_) => '');
  }

  /// 그래픽 드라이버 문제: 앱을 다시 켤 때까지 CPU 로 번역한다.
  Future<void> fallBackToCpu() async {
    _gpuFailed = true;
    await stop();
    device = '';
  }

  static String? _androidExe;

  /// 앱 시작 때 한 번 호출 (Android 는 실행 파일 위치를 네이티브 쪽에 물어봐야 한다).
  Future<void> init() async {
    if (!Platform.isAndroid) return;
    try {
      final dir = await const MethodChannel('hanzh/native').invokeMethod<String>('nativeLibraryDir');
      // 최신 폰(ARM dotprod 지원)은 빠른 버전, 아니면 기본 버전.
      var dotprod = false;
      try {
        dotprod = File('/proc/cpuinfo').readAsStringSync().contains('asimddp');
      } catch (_) {}
      for (final name in [if (dotprod) 'libllama_server.so', 'libllama_server_basic.so']) {
        final exe = File('$dir/$name');
        if (exe.existsSync()) {
          _androidExe = exe.path;
          break;
        }
      }
    } catch (_) {}
  }

  String? get serverExe {
    if (Platform.isAndroid) return _androidExe;
    if (!Platform.isWindows) return null;
    final dir = File(Platform.resolvedExecutable).parent.path;
    final exe = File('$dir\\llama\\llama-server.exe');
    return exe.existsSync() ? exe.path : null;
  }

  /// 모델 폴더를 탐색기로 열 수 있는지 (Windows 만).
  bool get canOpenModelDir => Platform.isWindows;

  bool get supported => serverExe != null;

  bool get running => _proc != null;

  /// Windows 에서 PDF 번역기와 같이 쓰는 모델이면 공용 폴더, 아니면 null.
  String? get _shared => model.file != null && Platform.isWindows ? sharedModelDir(Platform.environment) : null;

  Future<String> modelDir() async {
    final shared = _shared;
    if (shared != null) {
      await Directory(shared).create(recursive: true);
      return shared;
    }
    return _ownDir();
  }

  Future<String> _ownDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}${model.subdir}');
    await d.create(recursive: true);
    return d.path;
  }

  /// 받아 둔 모델 중 가장 작은 것.
  Future<String?> findModel() async {
    final shared = _shared;
    if (shared != null) {
      final env = Platform.environment;
      final found = await findSharedModel(shared, model.file!, model.size!, [
        await _ownDir(), // 이전 버전에서 받은 것
        '${env['LOCALAPPDATA']}\\BonPDF\\models',
      ]);
      if (found != null) return found;
    }
    // 직접 넣은 다른 .gguf 파일 (공용 폴더에는 여러 모델이 있으므로 자기 폴더만 본다)
    final files =
        Directory(await _ownDir())
            .listSync()
            .whereType<File>()
            .where((f) => f.path.toLowerCase().endsWith('.gguf'))
            .toList()
          ..sort((a, b) => a.lengthSync().compareTo(b.lengthSync()));
    return files.isEmpty ? null : files.first.path;
  }

  Future<void> openModelDir() async {
    if (Platform.isWindows) await Process.run('explorer', [await modelDir()]);
  }

  /// 모델 받기: huggingface.co → hf-mirror.com → modelscope.cn 순서.
  Future<void> download({void Function(int received, int? total)? onProgress}) async {
    _cancel = false;
    final sources = model.sources;
    final errors = <String>[];
    final client = http.Client();
    try {
      for (final (listUrl, fileBase) in sources) {
        try {
          final r = await client.get(Uri.parse(listUrl)).timeout(const Duration(seconds: 20));
          if (r.statusCode != 200) throw 'HTTP ${r.statusCode}';
          final j = jsonDecode(utf8.decode(r.bodyBytes));
          final names = <String>[
            if (j is Map && j['siblings'] is List)
              for (final s in j['siblings'] as List) '${s['rfilename']}',
            if (j is Map && j['Data'] is Map && j['Data']['Files'] is List)
              for (final s in j['Data']['Files'] as List) '${s['Path']}',
          ];
          String? pick;
          for (final q in model.quants) {
            pick = names
                .where((n) => n.toLowerCase().endsWith('.gguf') && n.toLowerCase().contains(q.toLowerCase()))
                .where((n) => model.file == null || n == model.file)
                .firstOrNull;
            if (pick != null) break;
          }
          if (pick == null) throw '${model.quants.join('/')} 파일 없음';
          final dest = File('${await modelDir()}${Platform.pathSeparator}${pick.split('/').last}');
          if (dest.existsSync() && (model.size == null || dest.lengthSync() == model.size)) return;
          final part = File('${dest.path}.hanzh.part'); // PDF 번역기와 겹치지 않게
          final resp = await client.send(http.Request('GET', Uri.parse('$fileBase$pick')));
          if (resp.statusCode != 200) throw '다운로드 HTTP ${resp.statusCode}';
          final sink = part.openWrite();
          var got = 0;
          try {
            await for (final chunk in resp.stream) {
              if (_cancel) throw '취소됨';
              sink.add(chunk);
              got += chunk.length;
              onProgress?.call(got, resp.contentLength);
            }
          } finally {
            await sink.close();
          }
          if (resp.contentLength != null && got != resp.contentLength) throw '받다가 끊김';
          if (model.size != null && got != model.size) throw '받은 파일 크기가 다름';
          if (dest.existsSync() && dest.lengthSync() == got) {
            await part.delete(); // PDF 번역기가 먼저 받았다
          } else {
            await part.rename(dest.path);
          }
          return;
        } catch (e) {
          if (_cancel) rethrow;
          errors.add('${Uri.parse(listUrl).host}: $e');
        }
      }
    } finally {
      client.close();
    }
    throw Exception('모델을 받지 못했습니다.\n${errors.join('\n')}');
  }

  void cancelDownload() => _cancel = true;

  Future<bool> _healthy() async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/health')).timeout(const Duration(seconds: 2));
      return r.statusCode == 200;
    } catch (_) {
      return false;
    }
  }

  /// 엔진이 꺼져 있으면 켜고 모델이 올라올 때까지 기다린다.
  Future<void> start() => _starting ??= _startWithFallback().whenComplete(() => _starting = null);

  Future<void> _startWithFallback() async {
    _stopRequested = false;
    try {
      await _start();
    } catch (_) {
      if (device.isEmpty || _stopRequested) rethrow;
      await fallBackToCpu();
      _stopRequested = false;
      await _start();
    }
  }

  Future<void> _start() async {
    if (await _healthy()) return;
    final exe = serverExe;
    if (exe == null) throw Exception('내장 엔진(llama-server)이 설치되어 있지 않습니다.');
    final modelPath = await findModel();
    if (modelPath == null) throw Exception('${model.label} 이(가) 없습니다. 설정에서 "모델 받기"를 누르세요.');
    _log.clear();
    device = useGpu && !_gpuFailed ? await gpuName() : '';
    if (_stopRequested) throw Exception('번역 엔진 시작을 멈췄습니다.');
    final p = await Process.start(exe, [
      '-m',
      modelPath,
      '--host',
      '127.0.0.1',
      '--port',
      '$port',
      '-c',
      Platform.isAndroid ? '4096' : '8192',
      '--jinja',
      if (Platform.isWindows && device.isEmpty) ...['--device', 'none'],
      if (Platform.isAndroid) ...['-t', '${(Platform.numberOfProcessors ~/ 2).clamp(2, 6)}'],
    ], workingDirectory: File(exe).parent.path);
    _proc = p;
    if (_stopRequested) p.kill(); // 켜는 사이에 앱을 닫았다
    void keep(String line) {
      _log.add(line);
      if (_log.length > 30) _log.removeAt(0);
    }

    p.stdout.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);
    p.stderr.transform(utf8.decoder).transform(const LineSplitter()).listen(keep);
    var exited = false;
    unawaited(
      p.exitCode.then((_) {
        exited = true;
        if (identical(_proc, p)) _proc = null;
      }),
    );
    final deadline = DateTime.now().add(const Duration(minutes: 3));
    while (DateTime.now().isBefore(deadline)) {
      if (exited) throw Exception('번역 엔진이 시작되지 못했습니다:\n${_log.join('\n')}');
      if (await _healthy()) return;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw Exception('번역 엔진 시작 시간 초과');
  }

  Future<void> stop() async {
    _stopRequested = true;
    _proc?.kill();
    _proc = null;
  }
}

/// 기기 안에서 돌리는 GGUF 모델 종류와 받는 곳.
class GgufModel {
  const GgufModel({
    required this.id,
    required this.label,
    required this.subdir,
    required this.sources,
    required this.quants,
    this.note = '',
    this.file,
    this.size,
    this.noThinking = false,
  });

  /// 설정에 저장하는 이름.
  final String id;
  final String label;

  /// 설정 화면 설명 (크기 · 권장 기기).
  final String note;
  final String subdir;

  /// (파일 목록 API, 파일 받는 주소 앞부분)
  final List<(String, String)> sources;
  final List<String> quants;

  /// PDF 번역기와 같이 쓰는 모델: 정확한 파일 이름과 크기.
  final String? file;
  final int? size;

  /// Qwen3.5: 번역할 때 생각 과정을 끈다.
  final bool noThinking;

  /// 번역: Tencent Hy-MT3 1.8B
  static const hyMt3 = GgufModel(
    id: 'hy-mt3-1.8b',
    label: 'Hy-MT3 1.8B · 빠름',
    note: '약 1.1GB · 메모리 4GB 이상 · 폰 권장',
    subdir: 'models',
    quants: ['Q4_K_M'],
    sources: [
      (
        'https://huggingface.co/api/models/tencent/Hy-MT3-1.8B-GGUF',
        'https://huggingface.co/tencent/Hy-MT3-1.8B-GGUF/resolve/main/',
      ),
      (
        'https://hf-mirror.com/api/models/tencent/Hy-MT3-1.8B-GGUF',
        'https://hf-mirror.com/tencent/Hy-MT3-1.8B-GGUF/resolve/main/',
      ),
      (
        'https://modelscope.cn/api/v1/models/Tencent-Hunyuan/Hy-MT3-1.8B-GGUF/repo/files?Revision=master',
        'https://modelscope.cn/models/Tencent-Hunyuan/Hy-MT3-1.8B-GGUF/resolve/master/',
      ),
    ],
  );

  /// 번역: Tencent Hy-MT3 7B (같은 계열의 큰 모델, 품질 우선)
  static const hyMt3Large = GgufModel(
    id: 'hy-mt3-7b',
    label: 'Hy-MT3 7B · 고품질',
    note: '약 5.1GB · 메모리 8GB 이상 · PC 권장 (1.8B 보다 2~4배 느림) · PDF 번역기와 같이 씀',
    file: 'Hy-MT3-7B-Q4_K_M.gguf',
    size: 5145531232,
    subdir: 'models-7b',
    quants: ['Q4_K_M'],
    sources: [
      (
        'https://huggingface.co/api/models/tencent/Hy-MT3-7B-GGUF',
        'https://huggingface.co/tencent/Hy-MT3-7B-GGUF/resolve/main/',
      ),
      (
        'https://hf-mirror.com/api/models/tencent/Hy-MT3-7B-GGUF',
        'https://hf-mirror.com/tencent/Hy-MT3-7B-GGUF/resolve/main/',
      ),
      (
        'https://modelscope.cn/api/v1/models/Tencent-Hunyuan/Hy-MT3-7B-GGUF/repo/files?Revision=master',
        'https://modelscope.cn/models/Tencent-Hunyuan/Hy-MT3-7B-GGUF/resolve/master/',
      ),
    ],
  );

  /// 번역: Qwen3.5 4B (PDF 번역기와 같이 씀)
  static const qwen35 = GgufModel(
    id: 'qwen3.5-4b',
    label: 'Qwen3.5 4B',
    note: '약 2.7GB · 메모리 8GB 이상 · PC 권장 · PDF 번역기와 같이 씀',
    subdir: 'models-qwen',
    quants: ['Q4_K_M'],
    file: 'Qwen3.5-4B-Q4_K_M.gguf',
    size: 2740937888,
    noThinking: true,
    sources: [
      (
        'https://huggingface.co/api/models/unsloth/Qwen3.5-4B-GGUF',
        'https://huggingface.co/unsloth/Qwen3.5-4B-GGUF/resolve/main/',
      ),
      (
        'https://hf-mirror.com/api/models/unsloth/Qwen3.5-4B-GGUF',
        'https://hf-mirror.com/unsloth/Qwen3.5-4B-GGUF/resolve/main/',
      ),
      (
        'https://modelscope.cn/api/v1/models/unsloth/Qwen3.5-4B-GGUF/repo/files?Revision=master',
        'https://modelscope.cn/models/unsloth/Qwen3.5-4B-GGUF/resolve/master/',
      ),
    ],
  );

  /// 고를 수 있는 번역 모델.
  static const translation = [hyMt3, hyMt3Large, qwen35];

  static GgufModel byId(String? id) => translation.firstWhere((m) => m.id == id, orElse: () => hyMt3);

  /// 요약·정리: Qwen3 1.7B
  static const qwen3 = GgufModel(
    id: 'qwen3-1.7b',
    label: '정리 모델 Qwen3 1.7B (약 1.1~1.8GB)',
    subdir: 'llm',
    quants: ['Q4_K_M', 'Q8_0'],
    sources: [
      (
        'https://hf-mirror.com/api/models/unsloth/Qwen3-1.7B-GGUF',
        'https://hf-mirror.com/unsloth/Qwen3-1.7B-GGUF/resolve/main/',
      ),
      (
        'https://huggingface.co/api/models/unsloth/Qwen3-1.7B-GGUF',
        'https://huggingface.co/unsloth/Qwen3-1.7B-GGUF/resolve/main/',
      ),
      (
        'https://modelscope.cn/api/v1/models/Qwen/Qwen3-1.7B-GGUF/repo/files?Revision=master',
        'https://modelscope.cn/models/Qwen/Qwen3-1.7B-GGUF/resolve/master/',
      ),
      (
        'https://hf-mirror.com/api/models/Qwen/Qwen3-1.7B-GGUF',
        'https://hf-mirror.com/Qwen/Qwen3-1.7B-GGUF/resolve/main/',
      ),
    ],
  );
}
