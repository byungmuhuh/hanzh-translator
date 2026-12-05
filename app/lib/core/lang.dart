/// 지원 언어: 한국어·중국어·영어 세 가지.
enum Lang {
  ko('한국어', '韩语', 'Korean', 'ko-KR'),
  zh('중국어', '中文', 'Chinese', 'zh-CN'),
  en('영어', '英语', 'English', 'en-US');

  const Lang(this.koName, this.zhName, this.enName, this.locale);

  /// 화면 표시용 이름.
  final String koName;

  /// Hy-MT3 중국어 프롬프트에 쓰는 이름.
  final String zhName;

  /// Hy-MT3 영어 프롬프트에 쓰는 이름.
  final String enName;

  /// 음성 출력(TTS) 로케일.
  final String locale;

  static Lang? fromCode(String? code) {
    for (final l in Lang.values) {
      if (l.name == code) return l;
    }
    return null;
  }
}

/// 글자 종류로 언어를 추정한다. (음성은 SenseVoice/Whisper 언어 식별을 쓰고,
/// 문자 입력은 이 함수로 충분하다.)
Lang detectLang(String text) {
  var hangul = 0, han = 0, latin = 0;
  for (final r in text.runes) {
    if ((r >= 0xAC00 && r <= 0xD7A3) || (r >= 0x1100 && r <= 0x11FF) || (r >= 0x3130 && r <= 0x318F)) {
      hangul++;
    } else if ((r >= 0x4E00 && r <= 0x9FFF) || (r >= 0x3400 && r <= 0x4DBF)) {
      han++;
    } else if ((r >= 0x41 && r <= 0x5A) || (r >= 0x61 && r <= 0x7A)) {
      latin++;
    }
  }
  if (hangul == 0 && han == 0 && latin == 0) return Lang.ko;
  // 한국어 문장에 한자가 섞여도 한글이 있으면 한국어로 본다.
  if (hangul > 0 && hangul * 2 >= han) return Lang.ko;
  if (han > 0 && han * 2 >= latin) return Lang.zh;
  return latin > 0 ? Lang.en : Lang.zh;
}

/// 통역 방향: 내 언어(한국어)로 말하면 상대 언어로, 상대 언어면 한국어로.
Lang interpretTarget(Lang spoken, {required Lang mine, required Lang partner}) => spoken == mine ? partner : mine;
