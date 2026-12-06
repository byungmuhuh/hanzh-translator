import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import 'home.dart';

/// 번역문을 그 언어 음성으로 읽어 주는 버튼. 읽는 중에 누르면 멈춘다.
class SpeakButton extends StatelessWidget {
  const SpeakButton({super.key, required this.text, required this.lang, this.label});

  final String text;
  final Lang lang;

  /// 있으면 글자가 붙은 버튼, 없으면 아이콘만.
  final String? label;

  Future<void> _press(BuildContext context) async {
    final speaker = AppScope.of(context).speaker;
    if (speaker.speaking.value) {
      await speaker.stop();
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    if (await speaker.hasVoice(lang) == false) {
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 8),
          content: Text(
            '이 기기에 ${lang.koName} 음성이 없습니다.\n'
            'Windows: 설정 → 시간 및 언어 → 음성 → 음성 추가에서 ${lang.koName}를 추가하세요.\n'
            '휴대폰: 설정 → 텍스트 음성 변환(TTS)에서 ${lang.koName} 음성 데이터를 받으세요.',
          ),
        ),
      );
      return;
    }
    await speaker.speak(text, lang);
  }

  @override
  Widget build(BuildContext context) {
    final speaker = AppScope.of(context).speaker;
    return ValueListenableBuilder<bool>(
      valueListenable: speaker.speaking,
      builder: (context, speaking, _) {
        final icon = Icon(speaking ? Icons.stop_circle_outlined : Icons.volume_up);
        final tip = speaking ? '읽기 멈춤' : '${lang.koName}로 읽어 주기';
        if (label == null) {
          return IconButton(icon: icon, tooltip: tip, onPressed: text.trim().isEmpty ? null : () => _press(context));
        }
        return OutlinedButton.icon(
          icon: icon,
          label: Text(speaking ? '멈춤' : label!),
          onPressed: text.trim().isEmpty ? null : () => _press(context),
        );
      },
    );
  }
}
