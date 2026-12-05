import 'lang.dart';

/// Tencent Hy-MT3 권장 프롬프트. 시스템 프롬프트는 쓰지 않는다.
/// 원문이나 대상이 중국어면 중국어 템플릿, 아니면 영어 템플릿을 쓴다.
class HyMtPrompt {
  static String build({
    required String text,
    required Lang from,
    required Lang to,
    List<({String source, String target})> glossary = const [],
    String context = '',
  }) {
    final zhTemplate = from == Lang.zh || to == Lang.zh;
    final b = StringBuffer();
    if (glossary.isNotEmpty) {
      b.writeln('参考下面的翻译：');
      for (final g in glossary) {
        b.writeln('${g.source} 翻译成 ${g.target}');
      }
      b.writeln();
    }
    if (context.trim().isNotEmpty) {
      b.writeln('【背景信息】');
      b.writeln(context.trim());
      b.writeln();
      b.writeln(
        zhTemplate
            ? '请结合背景信息将以下文本翻译为${to.zhName}，注意只需要输出翻译后的结果，不要额外解释：'
            : 'Considering the background information, translate the following text into ${to.enName}. '
                  'Note that you should only output the translated result without any additional explanation:',
      );
    } else {
      b.writeln(
        zhTemplate
            ? '将以下文本翻译为${to.zhName}，注意只需要输出翻译后的结果，不要额外解释：'
            : 'Translate the following text into ${to.enName}. '
                  'Note that you should only output the translated result without any additional explanation:',
      );
    }
    b.writeln();
    b.write(text);
    return b.toString();
  }
}
