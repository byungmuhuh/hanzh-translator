import 'dart:convert';

import '../core/lang.dart';

enum RecordKind {
  meeting('회의기록'),
  lecture('수업정리'),
  conversation('통역 대화');

  const RecordKind(this.label);
  final String label;
}

/// 받아쓴 문장 하나.
class Segment {
  Segment({
    required this.start,
    required this.end,
    required this.lang,
    required this.text,
    this.translation = '',
    this.speaker = -1,
  });

  double start;
  double end;
  Lang lang;
  String text;

  /// 한국어 번역 (원문이 한국어면 비어 있음).
  String translation;

  /// 화자 번호 (0부터). -1 = 모름.
  int speaker;

  /// 한국어로 읽을 문장.
  String get korean => lang == Lang.ko ? text : (translation.isEmpty ? text : translation);

  Map<String, Object?> toJson() => {'s': start, 'e': end, 'l': lang.name, 't': text, 'k': translation, 'p': speaker};

  static Segment fromJson(Map<String, dynamic> j) => Segment(
    start: (j['s'] as num).toDouble(),
    end: (j['e'] as num).toDouble(),
    lang: Lang.fromCode(j['l'] as String?) ?? Lang.ko,
    text: j['t'] as String,
    translation: (j['k'] as String?) ?? '',
    speaker: (j['p'] as int?) ?? -1,
  );
}

/// 회의기록·수업정리·통역 대화 기록 하나.
class RecordSession {
  RecordSession({
    required this.id,
    required this.title,
    required this.kind,
    required this.createdAt,
    this.duration = 0,
    this.hasAudio = false,
    List<Segment>? segments,
    Map<int, String>? speakerNames,
    this.summary = '',
    this.place = '',
    this.attendees = '',
  }) : segments = segments ?? [],
       speakerNames = speakerNames ?? {};

  final String id;
  String title;
  RecordKind kind;
  final DateTime createdAt;
  double duration;
  bool hasAudio;
  final List<Segment> segments;
  final Map<int, String> speakerNames;
  String summary;
  String place;
  String attendees;

  String speakerName(int s) => s < 0 ? '' : (speakerNames[s] ?? '화자 ${s + 1}');

  Set<Lang> get languages => segments.map((s) => s.lang).toSet();

  String toJsonString() => const JsonEncoder.withIndent(' ').convert({
    'id': id,
    'title': title,
    'kind': kind.name,
    'createdAt': createdAt.toIso8601String(),
    'duration': duration,
    'hasAudio': hasAudio,
    'segments': [for (final s in segments) s.toJson()],
    'speakers': {for (final e in speakerNames.entries) '${e.key}': e.value},
    'summary': summary,
    'place': place,
    'attendees': attendees,
  });

  static RecordSession fromJsonString(String s) {
    final j = jsonDecode(s) as Map<String, dynamic>;
    return RecordSession(
      id: j['id'] as String,
      title: j['title'] as String,
      kind: RecordKind.values.asNameMap()[j['kind']] ?? RecordKind.meeting,
      createdAt: DateTime.parse(j['createdAt'] as String),
      duration: (j['duration'] as num?)?.toDouble() ?? 0,
      hasAudio: (j['hasAudio'] as bool?) ?? false,
      segments: [for (final m in (j['segments'] as List)) Segment.fromJson((m as Map).cast<String, dynamic>())],
      speakerNames: {
        for (final e in ((j['speakers'] as Map?) ?? {}).entries) int.parse(e.key as String): e.value as String,
      },
      summary: (j['summary'] as String?) ?? '',
      place: (j['place'] as String?) ?? '',
      attendees: (j['attendees'] as String?) ?? '',
    );
  }

  /// 화자 구분 결과를 문장에 붙인다: 문장과 가장 많이 겹치는 화자.
  void applySpeakerTurns(List<(double, double, int)> turns) {
    for (final s in segments) {
      final overlap = <int, double>{};
      for (final (a, b, spk) in turns) {
        final o = (b < s.end ? b : s.end) - (a > s.start ? a : s.start);
        if (o > 0) overlap[spk] = (overlap[spk] ?? 0) + o;
      }
      if (overlap.isNotEmpty) {
        s.speaker = (overlap.entries.toList()..sort((x, y) => y.value.compareTo(x.value))).first.key;
      }
    }
    // 화자 번호를 처음 말한 순서대로 다시 매긴다.
    final order = <int, int>{};
    for (final s in segments) {
      if (s.speaker >= 0) order.putIfAbsent(s.speaker, () => order.length);
    }
    for (final s in segments) {
      if (s.speaker >= 0) s.speaker = order[s.speaker]!;
    }
  }
}

String fmtTime(double sec) {
  final t = sec.round();
  final h = t ~/ 3600, m = (t % 3600) ~/ 60, s = t % 60;
  String two(int v) => v.toString().padLeft(2, '0');
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${two(m)}:${two(s)}';
}
