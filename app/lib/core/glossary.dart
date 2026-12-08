import 'dart:convert';

import 'lang.dart';

/// 커스텀 단어장 항목. 단어·문장 모두 가능하다.
class GlossaryEntry {
  GlossaryEntry({
    required this.id,
    required this.source,
    required this.sourceLang,
    required this.target,
    required this.targetLang,
    this.note = '',
    this.src = '',
  });

  final String id;
  final String source;
  final Lang sourceLang;
  final String target;
  final Lang targetLang;

  /// 뜻·메모 (번역에는 쓰지 않음).
  final String note;

  /// 불러온 TXT 파일 이름 (직접 입력한 항목은 빈칸).
  final String src;

  Map<String, Object?> toJson() => {
    'id': id,
    'source': source,
    'sourceLang': sourceLang.name,
    'target': target,
    'targetLang': targetLang.name,
    'note': note,
    if (src.isNotEmpty) 'src': src,
  };

  static GlossaryEntry fromJson(Map<String, Object?> j) => GlossaryEntry(
    id: j['id'] as String,
    source: j['source'] as String,
    sourceLang: Lang.fromCode(j['sourceLang'] as String?) ?? Lang.ko,
    target: j['target'] as String,
    targetLang: Lang.fromCode(j['targetLang'] as String?) ?? Lang.zh,
    note: (j['note'] as String?) ?? '',
    src: (j['src'] as String?) ?? '',
  );

  static String encodeAll(List<GlossaryEntry> list) =>
      const JsonEncoder.withIndent('  ').convert(list.map((e) => e.toJson()).toList());

  static List<GlossaryEntry> decodeAll(String s) {
    if (s.trim().isEmpty) return [];
    final raw = jsonDecode(s) as List;
    return raw.map((e) => GlossaryEntry.fromJson((e as Map).cast<String, Object?>())).toList();
  }
}

/// 번역할 문장에 해당하는 단어장 항목을 고르고, 번역 결과에 지정한 번역어가
/// 들어갔는지 확인한다.
class GlossaryApplier {
  GlossaryApplier(this.entries);

  final List<GlossaryEntry> entries;

  /// 원문에 나오는 항목만 고른다. 긴 항목(문장) 우선.
  /// 양방향으로 쓸 수 있도록, 방향이 반대인 항목은 뒤집어서 쓴다.
  List<({String source, String target})> matches(String text, Lang from, Lang to) {
    final found = <({String source, String target})>[];
    final seen = <String>{};
    final lower = text.toLowerCase();
    for (final e in entries) {
      String? s, t;
      if (e.sourceLang == from && e.targetLang == to) {
        s = e.source;
        t = e.target;
      } else if (e.sourceLang == to && e.targetLang == from) {
        s = e.target;
        t = e.source;
      }
      if (s == null || t == null || s.trim().isEmpty) continue;
      if (lower.contains(s.toLowerCase()) && seen.add(s)) {
        found.add((source: s, target: t));
      }
    }
    found.sort((a, b) => b.source.length.compareTo(a.source.length));
    return found;
  }

  /// 번역 결과에 빠진 번역어 목록.
  static List<String> missingTerms(String output, List<({String source, String target})> used) => [
    for (final m in used)
      if (!output.toLowerCase().contains(m.target.toLowerCase())) m.target,
  ];
}
