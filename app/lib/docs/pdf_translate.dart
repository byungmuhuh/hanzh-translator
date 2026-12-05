import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:pdf/pdf.dart' as pw_core;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

import 'layout.dart';
import 'ocr.dart';
import 'overlay.dart';

typedef BlockTranslateFn = Future<String?> Function(String text);

/// 한 페이지(또는 이미지)의 번역 결과.
class PageResult {
  PageResult(this.png, this.pairs);
  final Uint8List png;
  final List<(String, String)> pairs;
}

/// 이미지 한 장: 문자 인식 → 문단 묶기 → 번역 → 덮어 그리기.
Future<PageResult> translateImage(
  ui.Image image,
  BlockTranslateFn translate, {
  List<TextLine>? lines,
  OcrEngine? ocr,
  Uint8List? pngForOcr,
  List<String>? ocrLangs,
  bool ocrStrict = false,
  ui.Locale? locale,
}) async {
  var src = lines;
  if (src == null) {
    final engine = ocr ?? OcrEngine();
    final bytes = pngForOcr ?? (await image.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    src = ocrLangs == null
        ? await engine.recognize(bytes)
        : await engine.recognize(bytes, langs: ocrLangs, strict: ocrStrict);
  }
  final blocks = groupIntoBlocks(src);
  final items = <OverlayItem>[];
  final pairs = <(String, String)>[];
  for (final b in blocks) {
    final t = b.text;
    final out = await translate(t);
    if (out == null || out.trim().isEmpty || out == t) continue;
    items.add(OverlayItem(b.rect, out, lineHeight: b.lineHeight));
    pairs.add((t, out));
  }
  return PageResult(await renderOverlay(image, items, locale: locale), pairs);
}

/// PDF: 페이지마다 글자 위치를 읽어(없으면 OCR) 번역문을 덮어 그린 새 PDF 를 만든다.
Future<(Uint8List, List<PageResult>)> translatePdf(
  Uint8List bytes,
  BlockTranslateFn translate, {
  void Function(int page, int pages)? onPage,
  double scale = 2.0,
  List<String>? ocrLangs,
  bool ocrStrict = false,
  ui.Locale? locale,
}) async {
  final doc = await PdfDocument.openData(bytes);
  final out = pw.Document();
  final results = <PageResult>[];
  try {
    for (final page in doc.pages) {
      onPage?.call(page.pageNumber, doc.pages.length);
      final fw = (page.width * scale).round(), fh = (page.height * scale).round();
      final rendered = await page.render(fullWidth: fw.toDouble(), fullHeight: fh.toDouble());
      if (rendered == null) continue;
      final image = await rendered.createImage();
      rendered.dispose();

      final text = await page.loadStructuredText(ensureLoaded: true);
      List<TextLine>? lines;
      if (text.fullText.trim().isNotEmpty) {
        final size = ui.Size(fw.toDouble(), fh.toDouble());
        lines = mergeIntoLines([
          for (final f in text.fragments)
            if (f.text.trim().isNotEmpty) TextLine(f.text, f.bounds.toRect(page: page, scaledPageSize: size)),
        ]);
      }
      // 글자 정보가 없으면 스캔본 → OCR
      final r = await translateImage(
        image,
        translate,
        lines: lines,
        ocrLangs: ocrLangs,
        ocrStrict: ocrStrict,
        locale: locale,
      );
      image.dispose();
      results.add(r);
      out.addPage(
        pw.Page(
          pageFormat: pw_core.PdfPageFormat(page.width, page.height),
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Image(pw.MemoryImage(r.png), fit: pw.BoxFit.fill),
        ),
      );
    }
  } finally {
    await doc.dispose();
  }
  return (await out.save(), results);
}
