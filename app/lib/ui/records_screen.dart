import 'package:material_ui/material_ui.dart';

/// 회의 기록 · 수업 정리. 녹음 → 음성 인식 → 한국어 번역 → Word/PDF 내보내기.
/// 음성 인식 연결(2단계) 후 구현한다. 지금은 계획만 보여준다.
class RecordsScreen extends StatelessWidget {
  const RecordsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    const items = [
      (Icons.mic, '녹음', '회의·수업을 녹음하고 화자별로 나눔'),
      (Icons.subtitles, '받아쓰기', '중국어 SenseVoice, 한국어 Whisper'),
      (Icons.translate, '번역', '영어·중국어 내용을 한국어로 (Hy-MT3, 단어장 반영)'),
      (Icons.summarize, '정리', '요점·결정사항·할 일 요약 (Qwen3, 해외에서는 Claude 선택)'),
      (Icons.picture_as_pdf, '내보내기', 'Word(.docx) / PDF'),
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text('회의 기록 · 수업 정리', style: Theme.of(context).textTheme.headlineSmall),
        const SizedBox(height: 4),
        const Text('음성 인식 엔진을 연결하는 다음 단계에서 사용할 수 있습니다.'),
        const SizedBox(height: 12),
        for (final i in items) ListTile(leading: Icon(i.$1), title: Text(i.$2), subtitle: Text(i.$3)),
      ],
    );
  }
}
