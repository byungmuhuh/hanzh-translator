import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 기기 안 번역 엔진.
/// - Windows: 앱 폴더\llama\llama-server.exe
/// - Android: APK 의 네이티브 라이브러리 폴더에 든 libllama_server.so (실행 파일)
/// 모델은 앱 데이터 폴더(models) 에 받는다.
class LocalLlama {
  LocalLlama({this.port = 18080, this.size = '1.8B', this.quant = 'Q4_K_M'});

  final int port;
  final String size;
  final String quant;

  Process? _proc;
  Future<void>? _starting;
  bool _cancel = false;
  final List<String> _log = [];

  String get baseUrl => 'http://127.0.0.1:$port';

  String? _androidExe;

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

  Future<String> modelDir() async {
    final base = await getApplicationSupportDirectory();
    final d = Directory('${base.path}${Platform.pathSeparator}models');
    await d.create(recursive: true);
    return d.path;
  }

  /// 받아 둔 모델 중 가장 작은 것.
  Future<String?> findModel() async {
    final files =
        Directory(await modelDir())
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
    final repo = 'Hy-MT3-$size-GGUF';
    final sources = [
      ('https://huggingface.co/api/models/tencent/$repo', 'https://huggingface.co/tencent/$repo/resolve/main/'),
      ('https://hf-mirror.com/api/models/tencent/$repo', 'https://hf-mirror.com/tencent/$repo/resolve/main/'),
      (
        'https://modelscope.cn/api/v1/models/Tencent-Hunyuan/$repo/repo/files?Revision=master',
        'https://modelscope.cn/models/Tencent-Hunyuan/$repo/resolve/master/',
      ),
    ];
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
          final pick = names.where((n) => n.toLowerCase().endsWith('.gguf') && n.contains(quant)).firstOrNull;
          if (pick == null) throw '$quant 파일 없음';
          final dest = File('${await modelDir()}${Platform.pathSeparator}${pick.split('/').last}');
          if (dest.existsSync()) return;
          final part = File('${dest.path}.part');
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
          await part.rename(dest.path);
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
  Future<void> start() => _starting ??= _start().whenComplete(() => _starting = null);

  Future<void> _start() async {
    if (await _healthy()) return;
    final exe = serverExe;
    if (exe == null) throw Exception('내장 엔진(llama-server)이 설치되어 있지 않습니다.');
    final model = await findModel();
    if (model == null) throw Exception('번역 모델이 없습니다. 설정에서 "모델 받기"를 누르세요.');
    _log.clear();
    final p = await Process.start(exe, [
      '-m',
      model,
      '--host',
      '127.0.0.1',
      '--port',
      '$port',
      '-c',
      '8192',
      '--jinja',
    ], workingDirectory: File(exe).parent.path);
    _proc = p;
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
    _proc?.kill();
    _proc = null;
  }
}
