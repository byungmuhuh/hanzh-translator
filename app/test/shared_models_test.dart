import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/engines/shared_models.dart';

void main() {
  test('PDF 번역기와 모델 파일을 같이 쓴다', () async {
    final root = Directory.systemTemp.createTempSync('shared');
    addTearDown(() => root.deleteSync(recursive: true));
    final sep = Platform.pathSeparator;
    final shared = sharedModelDir({'LOCALAPPDATA': root.path})!;
    expect(shared, '${root.path}${sep}AIModels');
    expect(sharedModelDir({}), isNull);

    final old = Directory('${root.path}${sep}old')..createSync();
    final file = File('${old.path}${sep}m.gguf')..writeAsStringSync('12');
    expect(await findSharedModel(shared, 'm.gguf', 4, [old.path]), isNull, reason: '받다 만 파일');
    file.writeAsStringSync('1234');
    expect(await findSharedModel(shared, 'm.gguf', 4, [old.path]), '$shared${sep}m.gguf');
    expect(file.existsSync(), isTrue, reason: '원래 앱의 파일은 그대로');
    file.deleteSync();
    expect(await findSharedModel(shared, 'm.gguf', 4, [old.path]), '$shared${sep}m.gguf');
  });
}
