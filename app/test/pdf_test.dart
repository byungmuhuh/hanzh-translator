import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/docs/layout.dart';
import 'package:hanzh_translator/docs/overlay.dart';
import 'package:hanzh_translator/docs/pdf_translate.dart';
import 'package:pdf/pdf.dart' as pc;
import 'package:pdf/widgets.dart' as pw;
import 'package:pdfrx/pdfrx.dart';

void main() {
  testWidgets('이미지 위 번역문 덮어쓰기', (tester) async {
    await tester.runAsync(() async {
      final rec = ui.PictureRecorder();
      ui.Canvas(rec).drawRect(const ui.Rect.fromLTWH(0, 0, 200, 100), ui.Paint()..color = const ui.Color(0xFFFFFFFF));
      final img = await rec.endRecording().toImage(200, 100);
      final r = await translateImage(
        img,
        (t) async => 'X$t',
        lines: [TextLine('abc', const ui.Rect.fromLTWH(10, 10, 80, 20))],
      );
      expect(r.pairs, [('abc', 'Xabc')]);
      final back = await decodeImage(r.png);
      expect(back.width, 200);
      expect(back.height, 100);
    });
  });

  testWidgets('PDF: 글자 위치 읽기 → 번역 → 새 PDF', (tester) async {
    await tester.runAsync(() async {
      await pdfrxInitialize();
      final doc = pw.Document()
        ..addPage(
          pw.Page(
            pageFormat: pc.PdfPageFormat.a5,
            build: (_) => pw.Column(
              crossAxisAlignment: pw.CrossAxisAlignment.start,
              children: [
                pw.Text('Quality report', style: const pw.TextStyle(fontSize: 24)),
                pw.SizedBox(height: 40),
                pw.Text('The meeting starts at 10 am.'),
              ],
            ),
          ),
        );
      final src = await doc.save();
      final (out, pages) = await translatePdf(src, (t) async => '[KO]$t', scale: 1);
      File('build/test_out.pdf').writeAsBytesSync(out);
      expect(pages.length, 1);
      expect(pages.first.pairs.map((p) => p.$1), ['Quality report', 'The meeting starts at 10 am.']);
      final check = await PdfDocument.openData(out);
      expect(check.pages.length, 1);
      await check.dispose();
    });
  }, timeout: const Timeout(Duration(minutes: 3)));
}
