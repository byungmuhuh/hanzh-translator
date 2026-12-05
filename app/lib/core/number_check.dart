/// 숫자 검증: 원문의 숫자가 번역문에 그대로 있는지 본다.
/// (가격·날짜·수량 오역은 통역에서 가장 치명적이라 따로 확인한다.)
/// 번역문에 한자 숫자(两, 三十五, 三万 등)로 쓰인 것도 인정한다.
class NumberChecker {
  static final _num = RegExp(r'\d+(?:[.,]\d+)*');
  static final _cn = RegExp('[零〇一二两三四五六七八九十百千万]+');

  static const _digit = {
    '零': 0,
    '〇': 0,
    '一': 1,
    '二': 2,
    '两': 2,
    '三': 3,
    '四': 4,
    '五': 5,
    '六': 6,
    '七': 7,
    '八': 8,
    '九': 9,
  };
  static const _unit = {'十': 10, '百': 100, '千': 1000};

  static List<String> _numbers(String s) => _num.allMatches(s).map((m) => m.group(0)!.replaceAll(',', '')).toList();

  /// 한자 숫자 → 정수. 예) 三十五 → 35, 两千 → 2000, 三十五万 → 350000
  static int? parseChinese(String s) {
    var total = 0, section = 0, digit = 0;
    var any = false;
    for (final ch in s.split('')) {
      final d = _digit[ch];
      if (d != null) {
        digit = d;
        any = true;
      } else if (_unit[ch] != null) {
        section += (digit == 0 ? 1 : digit) * _unit[ch]!;
        digit = 0;
        any = true;
      } else if (ch == '万') {
        total += (section + digit) * 10000;
        section = 0;
        digit = 0;
        any = true;
      }
    }
    return any ? total + section + digit : null;
  }

  /// 번역문에서 빠진 원문 숫자 목록. 비어 있으면 통과.
  static List<String> missing(String source, String output) {
    final out = _numbers(output);
    for (final m in _cn.allMatches(output)) {
      final v = parseChinese(m.group(0)!);
      if (v != null) {
        out.add('$v');
        if (v % 10000 == 0 && v > 0) out.add('${v ~/ 10000}'); // 35만 ↔ 三十五万
      }
    }
    final miss = <String>[];
    for (final n in _numbers(source)) {
      if (!out.remove(n)) miss.add(n);
    }
    return miss;
  }
}
