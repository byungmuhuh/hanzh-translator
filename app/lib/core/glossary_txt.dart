import 'dart:convert';
import 'dart:typed_data';

import 'glossary.dart';
import 'lang.dart';

/// 단어장 TXT 파일 읽기 · 쓰기.
///
/// 한 줄에 한 항목:
///   품질검사 = 质检
///   납기 = 交货期 = delivery date        (세 언어도 한 줄에)
///   검수	验收                          (탭으로 나눠도 됨: 엑셀에서 복사·붙여넣기)
///   견적서, 报价单                        (쉼표도 됨: 엑셀 CSV)
///   샘플 = 样品  # 메모는 # 뒤에
/// '#' 으로 시작하는 줄은 설명으로 보고 건너뛴다.
/// 언어는 글자로 알아낸다. 첫 줄을 "한국어, 중국어, 영어" 처럼 쓰면 칸마다 그 언어로 본다.
class GlossaryTxt {
  /// 나누는 기호 (앞의 것부터 시도).
  static const _separators = ['\t', '=>', '->', '→', '⇒', '=', '|', '｜', ',', '，', ';', '；'];

  static final _langNames = <String, Lang>{
    for (final l in Lang.values) ...{l.koName: l, l.zhName: l, l.enName.toLowerCase(): l, l.name: l},
    '한글': Lang.ko,
    '중문': Lang.zh,
    '中文': Lang.zh,
    '汉语': Lang.zh,
    '韩文': Lang.ko,
    '韩国语': Lang.ko,
    '英文': Lang.en,
    '영문': Lang.en,
  };

  /// 파일 바이트 → 글자. UTF-8(BOM 포함) · UTF-16(메모장 "유니코드") 을 알아본다.
  static String decode(Uint8List b) {
    if (b.length >= 2 && b[0] == 0xFF && b[1] == 0xFE) return _utf16(b.sublist(2), little: true);
    if (b.length >= 2 && b[0] == 0xFE && b[1] == 0xFF) return _utf16(b.sublist(2), little: false);
    var start = 0;
    if (b.length >= 3 && b[0] == 0xEF && b[1] == 0xBB && b[2] == 0xBF) start = 3;
    return utf8.decode(b.sublist(start), allowMalformed: true);
  }

  static String _utf16(Uint8List b, {required bool little}) {
    final bd = ByteData.sublistView(b);
    final units = [for (var i = 0; i + 1 < b.length; i += 2) bd.getUint16(i, little ? Endian.little : Endian.big)];
    return String.fromCharCodes(units);
  }

  /// UTF-8 로 읽었는데 깨진 글자가 많으면 (중국어 Windows 의 GBK, 한국어 Windows 의 ANSI 등) true.
  static bool looksMisencoded(String s) => s.isNotEmpty && '�'.allMatches(s).length * 20 > s.length;

  static List<String> _split(String line) {
    for (final sep in _separators) {
      if (!line.contains(sep)) continue;
      final parts = line.split(sep).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
      if (parts.length >= 2) return parts;
    }
    return [line.trim()];
  }

  static bool _hasLetters(String s) => RegExp(r'[A-Za-z가-힣一-鿿]').hasMatch(s);

  /// [src] 는 이 항목들이 어느 파일에서 왔는지 (다시 읽을 때 그 파일 항목만 바꾸려고).
  static GlossaryParse parse(String text, {String src = ''}) {
    final entries = <GlossaryEntry>[];
    final skipped = <String>[];
    final seen = <String>{};
    List<Lang>? columns;
    var n = 0;
    final lines = const LineSplitter().convert(text);
    for (var li = 0; li < lines.length; li++) {
      var line = lines[li].replaceAll('﻿', '').trim();
      if (line.isEmpty || line.startsWith('#') || line.startsWith('//')) continue;
      var note = '';
      final hash = line.indexOf(' #');
      if (hash > 0) {
        note = line.substring(hash + 2).trim();
        line = line.substring(0, hash).trim();
      }
      // 엑셀 CSV 의 따옴표
      final parts = _split(line).map((p) => p.replaceAll(RegExp(r'^"|"$'), '').trim()).toList();

      // 머리줄: 칸마다 언어 이름이면 그 순서를 기억한다.
      final asLangs = parts.map((p) => _langNames[p.toLowerCase()] ?? _langNames[p]).toList();
      if (parts.length >= 2 && asLangs.every((l) => l != null)) {
        columns = asLangs.cast<Lang>();
        continue;
      }
      if (parts.length < 2) {
        skipped.add('${li + 1}줄: 번역어가 없습니다 ("$line")');
        continue;
      }

      final terms = <(Lang, String)>[];
      final extra = <String>[];
      for (var i = 0; i < parts.length; i++) {
        final p = parts[i];
        if (!_hasLetters(p) && columns == null) {
          extra.add(p);
          continue;
        }
        final lang = (columns != null && i < columns.length) ? columns[i] : detectLang(p);
        if (terms.any((t) => t.$1 == lang)) {
          extra.add(p); // 같은 언어가 또 나오면 메모로
        } else {
          terms.add((lang, p));
        }
      }
      if (terms.length < 2) {
        skipped.add('${li + 1}줄: 두 언어를 찾지 못했습니다 ("$line")');
        continue;
      }
      if (extra.isNotEmpty) note = [...extra, if (note.isNotEmpty) note].join(' · ');

      // 한국어가 있으면 한국어를 원문으로. 언어 짝마다 한 항목.
      terms.sort((a, b) => a.$1.index.compareTo(b.$1.index));
      for (var i = 0; i < terms.length; i++) {
        for (var j = i + 1; j < terms.length; j++) {
          final (sl, s) = terms[i];
          final (tl, t) = terms[j];
          final key = '${sl.name}|${tl.name}|${s.toLowerCase()}';
          if (!seen.add(key)) continue;
          entries.add(
            GlossaryEntry(
              id: 'f${DateTime.now().microsecondsSinceEpoch}_${n++}',
              source: s,
              sourceLang: sl,
              target: t,
              targetLang: tl,
              note: note,
              src: src,
            ),
          );
        }
      }
    }
    return GlossaryParse(entries, skipped);
  }

  /// 단어장 → TXT (다른 기기로 옮기기 · 엑셀에서 고치기용). 메모장에서 바로 열리게 UTF-8 BOM.
  static Uint8List encode(List<GlossaryEntry> list) {
    final b = StringBuffer()
      ..writeln('# 한중 통번역 단어장')
      ..writeln('# 한 줄에 하나: 원문 = 번역   (세 언어도 됨: 한국어 = 中文 = English)')
      ..writeln('# = 대신 탭이나 쉼표로 나눠도 됩니다. # 뒤는 메모. 이 파일을 앱의 단어장 화면에 끌어다 놓거나 불러오세요.')
      ..writeln();
    for (final e in list) {
      b.writeln('${e.source} = ${e.target}${e.note.isEmpty ? '' : '  # ${e.note}'}');
    }
    return Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(b.toString())]);
  }

  /// 처음 쓰는 사람을 위한 예시 파일.
  static Uint8List sample() => Uint8List.fromList([
    0xEF,
    0xBB,
    0xBF,
    ...utf8.encode(
      '# 한중 통번역 단어장 예시\n'
      '# 한 줄에 하나: 원문 = 번역. 세 언어도 한 줄에 쓸 수 있습니다.\n'
      '# = 대신 탭(엑셀에서 두 칸 복사)이나 쉼표를 써도 됩니다. # 뒤는 메모입니다.\n'
      '\n'
      '품질검사 = 质检\n'
      '납기 = 交货期 = delivery date\n'
      '견적서 = 报价单\n'
      '검수 = 验收  # 입고 후 확인\n'
      '불량률 = 不良率\n'
      '샘플 = 样品 = sample\n',
    ),
  ]);

  /// 새로 읽은 항목을 기존 단어장에 합친다.
  /// [replaceSrc] 가 있으면 그 파일에서 왔던 예전 항목은 지우고 새 것으로 (파일 다시 읽기).
  /// 같은 원문·언어 짝은 새 번역어로 바꾼다.
  static List<GlossaryEntry> merge(List<GlossaryEntry> old, List<GlossaryEntry> add, {String? replaceSrc}) {
    String key(GlossaryEntry e) => '${e.sourceLang.name}|${e.targetLang.name}|${e.source.toLowerCase()}';
    final keep = [
      for (final e in old)
        if (replaceSrc == null || e.src != replaceSrc) e,
    ];
    final byKey = {for (var i = 0; i < keep.length; i++) key(keep[i]): i};
    for (final e in add) {
      final i = byKey[key(e)];
      if (i != null) {
        keep[i] = e;
      } else {
        byKey[key(e)] = keep.length;
        keep.add(e);
      }
    }
    return keep;
  }
}

class GlossaryParse {
  GlossaryParse(this.entries, this.skipped);
  final List<GlossaryEntry> entries;

  /// 읽지 못한 줄과 이유.
  final List<String> skipped;
}
