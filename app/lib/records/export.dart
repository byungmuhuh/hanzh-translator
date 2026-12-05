import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:archive/archive.dart';
import 'package:material_ui/material_ui.dart';
import 'package:pdf/pdf.dart' as pc;
import 'package:pdf/widgets.dart' as pw;

import 'record_model.dart';

/// 본문 보기 방식: ① 한국어만 ② 원문 + 한국어 ③ 원문만
enum ExportView {
  korean('한국어만'),
  bilingual('원문 + 한국어'),
  original('원문만');

  const ExportView(this.label);
  final String label;
}

enum ExportFormat {
  docx('Word (.docx)', 'docx'),
  pdf('PDF', 'pdf'),
  txt('텍스트 (.txt)', 'txt'),
  srt('자막 (.srt)', 'srt');

  const ExportFormat(this.label, this.ext);
  final String label;
  final String ext;
}

String _date(DateTime d) =>
    '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')} '
    '${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';

/// 표지 정보 (제목 아래 표).
List<(String, String)> coverInfo(RecordSession r) => [
  ('종류', r.kind.label),
  ('일시', _date(r.createdAt)),
  if (r.place.isNotEmpty) ('장소', r.place),
  if (r.attendees.isNotEmpty) ('참석자', r.attendees),
  ('녹음 길이', fmtTime(r.duration)),
  ('사용 언어', r.languages.map((l) => l.koName).join(', ')),
];

String _meta(RecordSession r, Segment s) {
  final spk = r.speakerName(s.speaker);
  return '[${fmtTime(s.start)}]${spk.isEmpty ? '' : ' $spk'} · ${s.lang.koName}';
}

/// 보기 방식에 따른 문장의 (원문, 번역) — 없으면 빈 문자열.
(String, String) _texts(Segment s, ExportView v) => switch (v) {
  ExportView.korean => ('', s.korean),
  ExportView.original => (s.text, ''),
  ExportView.bilingual => (s.text, s.lang.name == 'ko' ? '' : s.translation),
};

Future<Uint8List> exportRecord(RecordSession r, ExportFormat f, ExportView v) async => switch (f) {
  ExportFormat.txt => Uint8List.fromList(utf8.encode(_txt(r, v))),
  ExportFormat.srt => Uint8List.fromList(utf8.encode(_srt(r, v))),
  ExportFormat.docx => _docx(r, v),
  ExportFormat.pdf => await _pdf(r, v),
};

String _txt(RecordSession r, ExportView v) {
  final b = StringBuffer('${r.title}\n');
  for (final (k, val) in coverInfo(r)) {
    b.writeln('$k: $val');
  }
  if (r.summary.trim().isNotEmpty) b.write('\n=== 정리 ===\n${r.summary.trim()}\n');
  b.write('\n=== 녹취록 ===\n');
  for (final s in r.segments) {
    final (o, k) = _texts(s, v);
    b.writeln(_meta(r, s));
    if (o.isNotEmpty) b.writeln(o);
    if (k.isNotEmpty) b.writeln(k);
    b.writeln();
  }
  return b.toString();
}

String _srt(RecordSession r, ExportView v) {
  String t(double sec) {
    final ms = (sec * 1000).round();
    String p(int x, [int w = 2]) => x.toString().padLeft(w, '0');
    return '${p(ms ~/ 3600000)}:${p(ms ~/ 60000 % 60)}:${p(ms ~/ 1000 % 60)},${p(ms % 1000, 3)}';
  }

  final b = StringBuffer();
  var i = 1;
  for (final s in r.segments) {
    final (o, k) = _texts(s, v);
    b
      ..writeln(i++)
      ..writeln('${t(s.start)} --> ${t(s.end)}');
    if (o.isNotEmpty) b.writeln(o);
    if (k.isNotEmpty) b.writeln(k);
    b.writeln();
  }
  return b.toString();
}

// ---------------- Word (.docx) ----------------

String _esc(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll(RegExp(r'[\x00-\x08\x0B\x0C\x0E-\x1F]'), '');

String _run(String text, {bool bold = false, int size = 22, String? color}) {
  final rpr = [
    '<w:rFonts w:ascii="Malgun Gothic" w:hAnsi="Malgun Gothic" w:eastAsia="Malgun Gothic"/>',
    if (bold) '<w:b/>',
    if (color != null) '<w:color w:val="$color"/>',
    '<w:sz w:val="$size"/>',
  ].join();
  return '<w:r><w:rPr>$rpr</w:rPr><w:t xml:space="preserve">${_esc(text)}</w:t></w:r>';
}

String _p(String text, {bool bold = false, int size = 22, String? color, int after = 80}) =>
    '<w:p><w:pPr><w:spacing w:after="$after"/></w:pPr>${_run(text, bold: bold, size: size, color: color)}</w:p>';

String _cell(String inner, int width, {String? fill}) =>
    '<w:tc><w:tcPr><w:tcW w:w="$width" w:type="dxa"/>${fill == null ? '' : '<w:shd w:val="clear" w:color="auto" w:fill="$fill"/>'}</w:tcPr>$inner</w:tc>';

String _table(List<List<String>> rows, List<int> widths, {bool header = false}) {
  final b = StringBuffer(
    '<w:tbl><w:tblPr><w:tblW w:w="0" w:type="auto"/><w:tblBorders>'
    '<w:top w:val="single" w:sz="4" w:color="BBBBBB"/><w:bottom w:val="single" w:sz="4" w:color="BBBBBB"/>'
    '<w:insideH w:val="single" w:sz="4" w:color="DDDDDD"/><w:insideV w:val="single" w:sz="4" w:color="DDDDDD"/>'
    '</w:tblBorders></w:tblPr><w:tblGrid>${widths.map((w) => '<w:gridCol w:w="$w"/>').join()}</w:tblGrid>',
  );
  for (var i = 0; i < rows.length; i++) {
    final h = header && i == 0;
    b.write('<w:tr>');
    for (var c = 0; c < rows[i].length; c++) {
      final paras = rows[i][c].split('\n').map((l) => _p(l, bold: h, size: c == 0 && !h ? 18 : 21, after: 0)).join();
      b.write(_cell(paras, widths[c], fill: h ? 'EEF2F8' : null));
    }
    b.write('</w:tr>');
  }
  b.write('</w:tbl>');
  return b.toString();
}

/// 요약(마크다운 비슷한 글)을 문단으로.
String _markdownToDocx(String md) {
  final b = StringBuffer();
  final tableRows = <List<String>>[];
  void flushTable() {
    if (tableRows.isEmpty) return;
    final cols = tableRows.map((r) => r.length).reduce(math.max);
    final rows = [
      for (final r in tableRows) [...r, for (var i = r.length; i < cols; i++) ''],
    ];
    b.write(_table(rows, List.filled(cols, 9000 ~/ cols), header: true));
    b.write(_p('', after: 0));
    tableRows.clear();
  }

  for (final raw in md.split('\n')) {
    final line = raw.trimRight();
    if (line.trim().startsWith('|')) {
      final cells = line.trim().replaceAll(RegExp(r'^\||\|$'), '').split('|').map((c) => c.trim()).toList();
      if (cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c))) continue;
      tableRows.add(cells.map((c) => c.replaceAll('**', '')).toList());
      continue;
    }
    flushTable();
    final t = line.replaceAll('**', '');
    if (t.startsWith('#')) {
      b.write(_p(t.replaceFirst(RegExp(r'^#+\s*'), ''), bold: true, size: 26, after: 60));
    } else if (RegExp(r'^\s*[-*]\s').hasMatch(t)) {
      b.write(_p('•  ${t.replaceFirst(RegExp(r'^\s*[-*]\s'), '')}'));
    } else if (t.trim().isNotEmpty) {
      b.write(_p(t));
    }
  }
  flushTable();
  return b.toString();
}

Uint8List _docx(RecordSession r, ExportView v) {
  final body = StringBuffer()
    ..write(_p(r.title, bold: true, size: 36, after: 200))
    ..write(
      _table(
        [
          for (final (k, val) in coverInfo(r)) [k, val],
        ],
        [1800, 7200],
      ),
    )
    ..write(_p('', after: 120));
  if (r.summary.trim().isNotEmpty) {
    body
      ..write(_p('정리', bold: true, size: 30, after: 120))
      ..write(_markdownToDocx(r.summary))
      ..write(_p('', after: 120));
  }
  body.write(_p('녹취록', bold: true, size: 30, after: 120));
  if (v == ExportView.bilingual) {
    body.write(
      _table(
        [
          ['시간 · 화자', '원문', '한국어 번역'],
          for (final s in r.segments) [_meta(r, s), s.text, s.lang.name == 'ko' ? '' : s.translation],
        ],
        [1800, 3600, 3600],
        header: true,
      ),
    );
  } else {
    for (final s in r.segments) {
      final (o, k) = _texts(s, v);
      body
        ..write(_p(_meta(r, s), size: 17, color: '777777', after: 0))
        ..write(_p(o.isNotEmpty ? o : k, after: 140));
    }
  }

  const ns =
      'xmlns:w="http://schemas.openxmlformats.org/wordprocessingml/2006/main" '
      'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships"';
  final doc =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?><w:document $ns><w:body>$body'
      '<w:sectPr><w:pgSz w:w="11906" w:h="16838"/><w:pgMar w:top="1134" w:right="1134" w:bottom="1134" w:left="1134" '
      'w:header="567" w:footer="567" w:gutter="0"/></w:sectPr></w:body></w:document>';
  const types =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
      '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
      '<Default Extension="xml" ContentType="application/xml"/>'
      '<Override PartName="/word/document.xml" '
      'ContentType="application/vnd.openxmlformats-officedocument.wordprocessingml.document.main+xml"/></Types>';
  const rels =
      '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>'
      '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
      '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" '
      'Target="word/document.xml"/></Relationships>';
  final a = Archive()
    ..addFile(ArchiveFile.string('[Content_Types].xml', types))
    ..addFile(ArchiveFile.string('_rels/.rels', rels))
    ..addFile(ArchiveFile.bytes('word/document.xml', utf8.encode(doc)));
  return ZipEncoder().encodeBytes(a);
}

// ---------------- PDF ----------------
// 한글·한자 글꼴을 PDF 에 넣지 않아도 되도록, 화면 글꼴로 페이지를 그려서 이미지로 담는다.

class _Block {
  _Block(this.spans, {this.left, this.right, this.gap = 6});
  final List<TextSpan> spans;
  final List<TextSpan>? left;
  final List<TextSpan>? right;
  final double gap;
}

Future<Uint8List> _pdf(RecordSession r, ExportView v) async {
  const pageW = 595.0, pageH = 842.0, margin = 42.0, scale = 2.0;
  const width = pageW - margin * 2;
  const base = TextStyle(color: Color(0xFF111111), fontSize: 10.5, height: 1.45);
  TextSpan t(String s, {double size = 10.5, bool bold = false, Color? color}) => TextSpan(
    text: s,
    style: base.copyWith(fontSize: size, fontWeight: bold ? FontWeight.bold : null, color: color),
  );

  final blocks = <_Block>[
    _Block([t(r.title, size: 18, bold: true)], gap: 10),
    for (final (k, val) in coverInfo(r))
      _Block([t('$k  ', bold: true, color: const Color(0xFF555555)), t(val)], gap: 2),
    _Block([t('')], gap: 8),
  ];
  if (r.summary.trim().isNotEmpty) {
    blocks.add(_Block([t('정리', size: 14, bold: true)]));
    for (final line in r.summary.split('\n')) {
      final l = line.replaceAll('**', '').trimRight();
      if (l.trim().isEmpty || RegExp(r'^\s*\|?\s*:?-{2,}').hasMatch(l)) continue;
      if (l.startsWith('#')) {
        blocks.add(_Block([t(l.replaceFirst(RegExp(r'^#+\s*'), ''), size: 12, bold: true)], gap: 3));
      } else {
        blocks.add(_Block([t(l.replaceFirst(RegExp(r'^\s*[-*]\s'), '•  '))], gap: 2));
      }
    }
    blocks.add(_Block([t('')], gap: 8));
  }
  blocks.add(_Block([t('녹취록', size: 14, bold: true)]));
  for (final s in r.segments) {
    final (o, k) = _texts(s, v);
    final meta = t('${_meta(r, s)}\n', size: 8.5, color: const Color(0xFF777777));
    if (v == ExportView.bilingual && k.isNotEmpty) {
      blocks.add(_Block([meta], left: [t(o)], right: [t(k)], gap: 8));
    } else {
      blocks.add(_Block([meta, t(o.isNotEmpty ? o : k)], gap: 8));
    }
  }

  // 배치: 블록 높이를 재서 페이지를 나눈다.
  TextPainter lay(List<TextSpan> spans, double w) => TextPainter(
    text: TextSpan(children: spans),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: w);
  final pages = <List<(double, _Block)>>[[]];
  var y = margin;
  for (final b in blocks) {
    var h = lay(b.spans, width).height;
    if (b.left != null) {
      h += math.max(lay(b.left!, width / 2 - 6).height, lay(b.right!, width / 2 - 6).height);
    }
    if (y + h > pageH - margin && pages.last.isNotEmpty) {
      pages.add([]);
      y = margin;
    }
    pages.last.add((y, b));
    y += h + b.gap;
  }

  final doc = pw.Document();
  for (var i = 0; i < pages.length; i++) {
    final rec = ui.PictureRecorder();
    final c = Canvas(rec)..scale(scale);
    c.drawRect(const Rect.fromLTWH(0, 0, pageW, pageH), Paint()..color = const Color(0xFFFFFFFF));
    for (final (top, b) in pages[i]) {
      final head = lay(b.spans, width)..paint(c, Offset(margin, top));
      if (b.left != null) {
        final y2 = top + head.height;
        lay(b.left!, width / 2 - 6).paint(c, Offset(margin, y2));
        lay(b.right!, width / 2 - 6).paint(c, Offset(margin + width / 2 + 6, y2));
      }
    }
    lay([
      t('${i + 1} / ${pages.length}', size: 8, color: const Color(0xFF999999)),
    ], width).paint(c, Offset(pageW / 2 - 10, pageH - margin / 2 - 6));
    final img = await rec.endRecording().toImage((pageW * scale).round(), (pageH * scale).round());
    final png = (await img.toByteData(format: ui.ImageByteFormat.png))!.buffer.asUint8List();
    img.dispose();
    doc.addPage(
      pw.Page(
        pageFormat: pc.PdfPageFormat.a4,
        margin: pw.EdgeInsets.zero,
        build: (_) => pw.Image(pw.MemoryImage(png), fit: pw.BoxFit.fill),
      ),
    );
  }
  return doc.save();
}
