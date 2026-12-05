import '../engines/local_llama.dart';
import '../engines/translation_engine.dart';
import 'record_model.dart';

/// AI 정리 양식 (기본: 기기 안 Qwen3).
enum SummaryTemplate {
  meeting('회의록'),
  lecture('수업 노트'),
  short('3줄 요약'),
  custom('직접 지시');

  const SummaryTemplate(this.label);
  final String label;
}

/// 녹취록 → 정리본. 길면 나눠서 요약한 뒤 다시 합친다.
class Summarizer {
  Summarizer(this.local);

  final LocalLlama local;

  static const _params = <String, Object>{
    'temperature': 0.7,
    'top_p': 0.8,
    'top_k': 20,
    'repeat_penalty': 1.05,
    'max_tokens': 2048,
  };

  static String transcript(RecordSession r) => [
    for (final s in r.segments)
      '[${fmtTime(s.start)}] ${r.speakerName(s.speaker).isEmpty ? '' : '${r.speakerName(s.speaker)}: '}${s.korean}',
  ].join('\n');

  static String _instruction(SummaryTemplate t, RecordSession r, String custom) => switch (t) {
    SummaryTemplate.meeting =>
      '다음은 회의 녹취록이다. 이 내용으로 한국어 회의록을 마크다운으로 작성하라.\n'
          '형식:\n## 회의 개요\n## 참석자\n## 안건별 논의\n## 결정사항\n## 할 일\n'
          '| 할 일 | 담당자 | 기한 |\n|---|---|---|\n'
          '녹취록에 없는 내용은 지어내지 말고, 모르는 칸은 "미정"으로 적어라.'
          '${r.attendees.isEmpty ? '' : '\n참석자 명단: ${r.attendees}'}',
    SummaryTemplate.lecture =>
      '다음은 수업 녹취록이다. 이 내용으로 한국어 수업 노트를 마크다운으로 작성하라.\n'
          '형식:\n## 강의 개요\n## 핵심 개념\n## 용어 정리\n## 예시\n## 복습 질문\n'
          '녹취록에 없는 내용은 지어내지 마라.',
    SummaryTemplate.short => '다음 녹취록의 핵심을 한국어 3줄로 요약하라. 각 줄은 "- " 로 시작한다.',
    SummaryTemplate.custom => custom,
  };

  static String _clean(String s) =>
      s.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').replaceAll(RegExp(r'</?think>'), '').trim();

  Future<String> summarize(
    RecordSession r,
    SummaryTemplate t, {
    String custom = '',
    int chunkChars = 5000,
    void Function(String status)? onStatus,
  }) async {
    final text = transcript(r);
    if (text.trim().isEmpty) throw Exception('정리할 내용이 없습니다.');
    onStatus?.call('정리 모델 준비 중');
    await local.start();
    final llm = LlamaServerEngine(baseUrl: local.baseUrl, timeout: const Duration(minutes: 15));
    Future<String> ask(String prompt) async => _clean(await llm.chat('$prompt /no_think', _params));

    var source = text;
    if (text.length > chunkChars) {
      final chunks = <String>[];
      var cur = StringBuffer();
      for (final line in text.split('\n')) {
        if (cur.length + line.length > chunkChars && cur.isNotEmpty) {
          chunks.add(cur.toString());
          cur = StringBuffer();
        }
        cur.writeln(line);
      }
      if (cur.isNotEmpty) chunks.add(cur.toString());
      final notes = <String>[];
      for (var i = 0; i < chunks.length; i++) {
        onStatus?.call('나눠서 요약 ${i + 1} / ${chunks.length}');
        notes.add(
          await ask(
            '다음은 긴 녹취록의 일부(${i + 1}/${chunks.length})다. 중요한 내용·숫자·결정·할 일을 빠짐없이 '
            '한국어 글머리표로 정리하라. 시각 표시는 유지하라.\n\n${chunks[i]}',
          ),
        );
      }
      source = notes.join('\n');
    }
    onStatus?.call('정리 작성 중');
    return ask('${_instruction(t, r, custom)}\n\n녹취록:\n$source');
  }
}
