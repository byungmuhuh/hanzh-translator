import 'dart:io';
import 'dart:typed_data';

/// 파일 내용과 마지막 수정 시각. 없거나 읽을 수 없으면 null.
Future<(Uint8List, DateTime)?> readFileWithTime(String path) async {
  try {
    final f = File(path);
    if (!f.existsSync()) return null;
    return (await f.readAsBytes(), f.lastModifiedSync());
  } catch (_) {
    return null;
  }
}
