/// Windows 에서는 PDF 번역기(Bon PDF번역기)와 같은 폴더의 번역 모델을 같이 쓴다.
library;

import 'dart:io';

/// 두 앱이 함께 쓰는 폴더: %LOCALAPPDATA%\AIModels
String? sharedModelDir(Map<String, String> env) {
  final local = env['LOCALAPPDATA'];
  return local == null || local.isEmpty ? null : [local, 'AIModels'].join(Platform.pathSeparator);
}

bool _complete(File f, int size) => f.existsSync() && f.lengthSync() == size;

/// 같은 데이터에 이름을 하나 더 붙인다(하드링크): 공간을 더 쓰지 않고 원래 앱도 계속 쓴다.
Future<bool> _hardLink(String existing, String link) async {
  try {
    final r = Platform.isWindows
        ? await Process.run('cmd', ['/c', 'mklink', '/H', link, existing])
        : await Process.run('ln', [existing, link]);
    return r.exitCode == 0;
  } catch (_) {
    return false;
  }
}

/// 공용 폴더의 모델 경로. 없으면 [earlier] (전에 받아 둔 곳)에서 찾아 연결한다. 없으면 null.
Future<String?> findSharedModel(String dir, String file, int size, List<String> earlier) async {
  final target = File('$dir${Platform.pathSeparator}$file');
  if (_complete(target, size)) return target.path;
  for (final folder in earlier) {
    final old = File('$folder${Platform.pathSeparator}$file');
    if (!_complete(old, size)) continue;
    await Directory(dir).create(recursive: true);
    return await _hardLink(old.path, target.path) ? target.path : old.path;
  }
  return null;
}
