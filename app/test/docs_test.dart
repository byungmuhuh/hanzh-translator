import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/docs/layout.dart';
import 'package:hanzh_translator/docs/ooxml.dart';

void main() {
  group('Word·PPT', () {
    Future<String> fake(String t) async => '[ZH]$t';

    test('docx: 본문·표·머리글 문단을 번역하고 형식 유지', () async {
      final bytes = File('test/fixtures/sample.docx').readAsBytesSync();
      final before = OfficeTranslator.extract(bytes, OfficeKind.docx);
      expect(before, containsAll(['품질검사 보고서', '내일 오전 10시에 회의실에서 뵙겠습니다.', '1,250원', '사내 문서']));
      final out = await OfficeTranslator.translate(bytes, OfficeKind.docx, fake);
      File('build/test_out.docx')
        ..createSync(recursive: true)
        ..writeAsBytesSync(out);
      final after = OfficeTranslator.extract(out, OfficeKind.docx);
      expect(after, contains('[ZH]내일 오전 10시에 회의실에서 뵙겠습니다.'));
      expect(after, contains('[ZH]사내 문서'));
      expect(after.every((t) => t.startsWith('[ZH]')), isTrue);
    });

    test('pptx: 슬라이드·노트 번역', () async {
      final bytes = File('test/fixtures/sample.pptx').readAsBytesSync();
      final out = await OfficeTranslator.translate(bytes, OfficeKind.pptx, fake);
      File('build/test_out.pptx').writeAsBytesSync(out);
      final after = OfficeTranslator.extract(out, OfficeKind.pptx);
      expect(after, containsAll(['[ZH]납기 일정', '[ZH]감사합니다', '[ZH]발표 메모']));
    });

    test('같은 문장은 한 번만 번역', () async {
      final bytes = File('test/fixtures/sample.docx').readAsBytesSync();
      var calls = 0;
      int? total;
      await OfficeTranslator.translate(bytes, OfficeKind.docx, (t) async {
        calls++;
        return t;
      }, onProgress: (d, n) => total = n);
      expect(calls, total);
    });
  });

  group('문단 묶기', () {
    test('PDF 조각 → 줄 → 문단', () {
      final lines = mergeIntoLines([
        TextLine('Hello', const Rect.fromLTWH(10, 10, 50, 20)),
        TextLine('world', const Rect.fromLTWH(66, 11, 50, 20)),
        TextLine('second line', const Rect.fromLTWH(10, 34, 120, 20)),
        TextLine('제목', const Rect.fromLTWH(10, 200, 100, 40)),
      ]);
      expect(lines.map((l) => l.text), ['Hello world', 'second line', '제목']);
      final blocks = groupIntoBlocks(lines);
      expect(blocks.map((b) => b.text), ['Hello world second line', '제목']);
    });

    test('중국어 줄은 띄어쓰기 없이 잇기, OCR 공백 제거', () {
      final b = TextBlock([
        TextLine(normalizeOcrText('明 天 的 会 议'), const Rect.fromLTWH(0, 0, 100, 20)),
        TextLine('几点开始？', const Rect.fromLTWH(0, 24, 100, 20)),
      ]);
      expect(b.text, '明天的会议几点开始？');
    });
  });
}
