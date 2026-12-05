import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/docs/layout.dart';
import 'package:archive/archive.dart';
import 'package:hanzh_translator/core/lang.dart';
import 'package:hanzh_translator/docs/ocr_io.dart' show ocrScriptScore;
import 'package:hanzh_translator/docs/ooxml.dart';
import 'package:hanzh_translator/ui/document_view.dart' show dominantLang;

String utf8Decode(String latin1) => const Utf8Decoder().convert(latin1.codeUnits);

void main() {
  test('원문 언어 짐작 · OCR 점수', () {
    expect(dominantLang('품질검사 보고서 내일 오전 10시에 회의실'), Lang.ko);
    expect(dominantLang('我们明天上午十点在会议室见面'), Lang.zh);
    expect(dominantLang('See you tomorrow at ten in the meeting room'), Lang.en);
    expect(dominantLang('12'), isNull);
    // 중국어 엔진이 한글 이미지를 엉뚱한 한자로 읽어도 한국어 엔진 결과가 이긴다.
    expect(ocrScriptScore('ko', '내일 회의'), greaterThan(ocrScriptScore('zh-Hans-CN', '내일 회의')));
    expect(ocrScriptScore('zh-Hans-CN', '明天开会'), 8);
  });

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

    String part(List<int> zip, String name) =>
        String.fromCharCodes(ZipDecoder().decodeBytes(zip).findFile(name)!.content as List<int>);

    test('한국어 docx → 중국어: 글자 언어·중국어 글꼴 지정', () async {
      final bytes = File('test/fixtures/sample.docx').readAsBytesSync();
      final out = await OfficeTranslator.translate(bytes, OfficeKind.docx, (t) async => '我们明天见', target: Lang.zh);
      File('build/test_out_zh.docx').writeAsBytesSync(out);
      final xml = utf8Decode(part(out, 'word/document.xml'));
      expect(xml, contains('我们明天见'));
      // rPr 는 run 의 첫 자식, rFonts 는 rPr 의 첫 자식이어야 Word 가 연다.
      expect(
        xml,
        contains('<w:r><w:rPr><w:rFonts w:eastAsia="Microsoft YaHei"/><w:b/><w:lang w:eastAsia="zh-CN"/></w:rPr>'),
      );
      expect(xml, contains('<w:r><w:rPr><w:rFonts w:eastAsia="Microsoft YaHei"/><w:lang w:eastAsia="zh-CN"/></w:rPr>'));
    });

    test('한국어 pptx → 영어/중국어: 언어 표시', () async {
      final bytes = File('test/fixtures/sample.pptx').readAsBytesSync();
      final zh = await OfficeTranslator.translate(bytes, OfficeKind.pptx, (t) async => '交货日程', target: Lang.zh);
      File('build/test_out_zh.pptx').writeAsBytesSync(zh);
      final x = utf8Decode(part(zh, 'ppt/slides/slide1.xml'));
      expect(x, contains('lang="zh-CN"'));
      expect(x, contains('<a:ea typeface="Microsoft YaHei"/>'));
      final en = await OfficeTranslator.translate(bytes, OfficeKind.pptx, (t) async => 'Delivery', target: Lang.en);
      expect(utf8Decode(part(en, 'ppt/slides/slide1.xml')), contains('lang="en-US"'));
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
