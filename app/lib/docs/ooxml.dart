import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:xml/xml.dart';

import '../core/lang.dart';

/// Word(.docx)·PowerPoint(.pptx) 번역.
/// 파일 안 XML 의 문단(w:p / a:p) 글자만 바꾸고 나머지(서식·표·그림·레이아웃)는 그대로 둔다.
/// 한 문단 안에 서식이 여러 개면 번역문은 첫 서식으로 들어간다.
enum OfficeKind { docx, pptx }

typedef TranslateFn = Future<String> Function(String text);
typedef ProgressFn = void Function(int done, int total);

class OfficeTranslator {
  static OfficeKind? kindOf(String fileName) {
    final n = fileName.toLowerCase();
    if (n.endsWith('.docx')) return OfficeKind.docx;
    if (n.endsWith('.pptx')) return OfficeKind.pptx;
    return null;
  }

  static bool _isTextPart(OfficeKind kind, String name) => switch (kind) {
    OfficeKind.docx => RegExp(r'^word/(document|header\d*|footer\d*|footnotes|endnotes|comments)\.xml$').hasMatch(name),
    OfficeKind.pptx => RegExp(r'^ppt/(slides/slide\d+|notesSlides/notesSlide\d+)\.xml$').hasMatch(name),
  };

  /// 번역할 문단 목록 (번역 전 미리보기·진행률 계산용).
  static List<String> extract(Uint8List bytes, OfficeKind kind) {
    final arc = ZipDecoder().decodeBytes(bytes);
    return [
      for (final f in arc.files)
        if (f.isFile && _isTextPart(kind, f.name))
          for (final p in _paragraphs(XmlDocument.parse(_utf8(f.content)), kind)) p.text,
    ].where((t) => t.trim().isNotEmpty).toList();
  }

  static Future<Uint8List> translate(
    Uint8List bytes,
    OfficeKind kind,
    TranslateFn translate, {
    ProgressFn? onProgress,
    Lang? target,
  }) async {
    final arc = ZipDecoder().decodeBytes(bytes);
    final docs = <String, XmlDocument>{};
    final paras = <_Para>[];
    for (final f in arc.files) {
      if (!f.isFile || !_isTextPart(kind, f.name)) continue;
      final doc = XmlDocument.parse(_utf8(f.content));
      docs[f.name] = doc;
      paras.addAll(_paragraphs(doc, kind).where((p) => p.text.trim().isNotEmpty));
    }
    // 같은 문장은 한 번만 번역한다.
    final unique = paras.map((p) => p.text).toSet().toList();
    final done = <String, String>{};
    for (var i = 0; i < unique.length; i++) {
      onProgress?.call(i, unique.length);
      done[unique[i]] = await translate(unique[i]);
    }
    onProgress?.call(unique.length, unique.length);
    for (final p in paras) {
      final out = done[p.text] ?? p.text;
      p.replace(out);
      // 번역된 문단은 글자 언어·글꼴을 목표 언어로 (한국어 글꼴엔 간체자가 없는 경우가 많다).
      if (target != null && out != p.original) p.setLanguage(target);
    }

    final out = Archive();
    for (final f in arc.files) {
      if (!f.isFile) continue;
      final doc = docs[f.name];
      final data = doc == null ? f.content : utf8.encode(doc.toXmlString());
      out.addFile(ArchiveFile.bytes(f.name, data));
    }
    return ZipEncoder().encodeBytes(out);
  }

  static List<_Para> _paragraphs(XmlDocument doc, OfficeKind kind) {
    final pName = kind == OfficeKind.docx ? 'w:p' : 'a:p';
    final tName = kind == OfficeKind.docx ? 'w:t' : 'a:t';
    final result = <_Para>[];
    for (final p in doc.descendants.whereType<XmlElement>().where((e) => e.name.qualified == pName)) {
      // 글상자 안의 문단은 따로 처리되므로, 가장 가까운 문단이 자기 자신인 글자만 모은다.
      final ts = p.descendants
          .whereType<XmlElement>()
          .where((t) => t.name.qualified == tName && _nearestPara(t, pName) == p)
          .toList();
      if (ts.isNotEmpty) result.add(_Para(ts));
    }
    return result;
  }

  static XmlElement? _nearestPara(XmlElement e, String pName) {
    XmlNode? n = e.parent;
    while (n != null) {
      if (n is XmlElement && n.name.qualified == pName) return n;
      n = n.parent;
    }
    return null;
  }
}

class _Para {
  _Para(this.ts) : original = ts.map((t) => t.innerText).join();
  final List<XmlElement> ts;
  final String original;

  String get text => ts.map((t) => t.innerText).join();

  /// 번역문이 들어간 첫 글자 묶음(run)의 언어 표시와 동아시아 글꼴을 바꾼다.
  void setLanguage(Lang to) {
    final run = ts.first.parent;
    if (run is! XmlElement) return;
    if (ts.first.name.prefix == 'w') {
      _wordRun(run, to);
    } else {
      _slideRun(run, to);
    }
  }

  static XmlElement _child(XmlElement parent, String qname, {int? at, List<String> before = const []}) {
    for (final c in parent.childElements) {
      if (c.name.qualified == qname) return c;
    }
    final e = XmlElement(XmlName(qname));
    if (at != null) {
      parent.children.insert(at, e);
      return e;
    }
    final i = parent.children.indexWhere((c) => c is XmlElement && before.contains(c.name.qualified));
    if (i < 0) {
      parent.children.add(e);
    } else {
      parent.children.insert(i, e);
    }
    return e;
  }

  static void _wordRun(XmlElement run, Lang to) {
    final rPr = _child(run, 'w:rPr', at: 0);
    final fonts = _child(rPr, 'w:rFonts', at: 0);
    final lang = _child(rPr, 'w:lang', before: const ['w:eastAsianLayout', 'w:specVanish', 'w:oMath']);
    switch (to) {
      case Lang.zh:
        fonts.removeAttribute('w:eastAsiaTheme');
        fonts.setAttribute('w:eastAsia', 'Microsoft YaHei');
        lang.setAttribute('w:eastAsia', 'zh-CN');
      case Lang.ko:
        fonts.removeAttribute('w:eastAsiaTheme');
        fonts.setAttribute('w:eastAsia', '맑은 고딕');
        lang.setAttribute('w:eastAsia', 'ko-KR');
      case Lang.en:
        lang.setAttribute('w:val', 'en-US');
    }
  }

  static void _slideRun(XmlElement run, Lang to) {
    final rPr = _child(run, 'a:rPr', at: 0);
    rPr.setAttribute('lang', to.locale.replaceAll('_', '-'));
    rPr.removeAttribute('altLang');
    final face = switch (to) {
      Lang.zh => 'Microsoft YaHei',
      Lang.ko => '맑은 고딕',
      Lang.en => null,
    };
    if (face == null) return;
    // 스키마 순서: ... latin, ea, cs, sym, hlinkClick ...
    final ea = _child(
      rPr,
      'a:ea',
      before: const ['a:cs', 'a:sym', 'a:hlinkClick', 'a:hlinkMouseOver', 'a:rtl', 'a:extLst'],
    );
    ea.setAttribute('typeface', face);
  }

  void replace(String translated) {
    ts.first.innerText = translated;
    if (ts.first.name.prefix == 'w') ts.first.setAttribute('xml:space', 'preserve');
    for (final t in ts.skip(1)) {
      t.innerText = '';
    }
  }
}

String _utf8(List<int> b) => utf8.decode(b, allowMalformed: true);
