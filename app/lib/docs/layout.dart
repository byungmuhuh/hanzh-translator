import 'dart:math' as math;
import 'dart:ui' show Rect;

/// 페이지·이미지 위의 글자 한 줄(또는 조각)과 위치 (픽셀 좌표, 왼쪽 위가 원점).
class TextLine {
  TextLine(this.text, this.rect);
  final String text;
  final Rect rect;

  @override
  String toString() => 'TextLine($text, $rect)';
}

/// 번역 단위: 이어지는 줄들을 묶은 문단.
class TextBlock {
  TextBlock(this.lines);
  final List<TextLine> lines;

  Rect get rect => lines.map((l) => l.rect).reduce((a, b) => a.expandToInclude(b));

  String get text {
    final b = StringBuffer();
    for (final l in lines) {
      final t = l.text.trim();
      if (t.isEmpty) continue;
      if (b.isNotEmpty) {
        final prev = b.toString();
        // 영어 줄 끝의 하이픈 단어 나눔은 붙인다.
        if (prev.endsWith('-') && _isLatin(t.codeUnitAt(0))) {
          final s = prev.substring(0, prev.length - 1);
          b
            ..clear()
            ..write(s);
        } else if (needsSpace(prev, t)) {
          b.write(' ');
        }
      }
      b.write(t);
    }
    return b.toString();
  }

  double get lineHeight => lines.map((l) => l.rect.height).reduce((a, b) => a + b) / lines.length;
}

bool _isCjk(int c) =>
    (c >= 0x4E00 && c <= 0x9FFF) ||
    (c >= 0x3400 && c <= 0x4DBF) ||
    (c >= 0x3000 && c <= 0x303F) ||
    (c >= 0xFF00 && c <= 0xFFEF) ||
    (c >= 0x3040 && c <= 0x30FF);

bool _isLatin(int c) => (c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A);

/// 두 조각을 이을 때 띄어쓰기가 필요한지. 중국어끼리는 붙이고, 나머지(한국어·영어)는 띄운다.
bool needsSpace(String a, String b) {
  if (a.isEmpty || b.isEmpty) return false;
  final x = a.codeUnitAt(a.length - 1), y = b.codeUnitAt(0);
  if (a.endsWith(' ') || b.startsWith(' ')) return false;
  return !(_isCjk(x) && _isCjk(y));
}

/// Windows OCR 등은 중국어 글자 사이에 공백을 넣는다. 한자·문장부호 사이 공백을 없앤다.
String normalizeOcrText(String s) =>
    s.replaceAllMapped(RegExp(r'(?<=[　-〿㐀-䶿一-鿿＀-￯]) +(?=[　-〿㐀-䶿一-鿿＀-￯])'), (_) => '').trim();

double _vOverlap(Rect a, Rect b) => math.max(0, math.min(a.bottom, b.bottom) - math.max(a.top, b.top));

/// 같은 높이에 나란히 있는 조각(PDF 글자 조각)을 한 줄로 합친다.
List<TextLine> mergeIntoLines(List<TextLine> frags) {
  final sorted = [...frags.where((f) => f.text.trim().isNotEmpty)]
    ..sort((a, b) {
      final dy = a.rect.center.dy - b.rect.center.dy;
      if (dy.abs() > math.min(a.rect.height, b.rect.height) / 2) return dy.sign.toInt();
      return a.rect.left.compareTo(b.rect.left);
    });
  final out = <TextLine>[];
  for (final f in sorted) {
    if (out.isNotEmpty) {
      final last = out.last;
      final h = math.min(last.rect.height, f.rect.height);
      final gap = f.rect.left - last.rect.right;
      if (_vOverlap(last.rect, f.rect) > h * 0.5 && gap > -h && gap < h * 1.5) {
        final sep = gap > h * 0.25 && needsSpace(last.text, f.text) ? ' ' : '';
        out[out.length - 1] = TextLine('${last.text}$sep${f.text}', last.rect.expandToInclude(f.rect));
        continue;
      }
    }
    out.add(f);
  }
  return out;
}

/// 줄들을 문단으로 묶는다: 바로 아래에 있고, 글자 크기가 비슷하고, 가로로 겹치는 줄.
List<TextBlock> groupIntoBlocks(List<TextLine> lines) {
  final sorted = [...lines.where((l) => l.text.trim().isNotEmpty)]..sort((a, b) => a.rect.top.compareTo(b.rect.top));
  final blocks = <TextBlock>[];
  for (final l in sorted) {
    TextBlock? target;
    for (final b in blocks.reversed) {
      final last = b.lines.last.rect;
      final h = b.lineHeight;
      final gap = l.rect.top - last.bottom;
      final sizeOk = l.rect.height < h * 1.4 && l.rect.height > h / 1.4;
      final hOverlap = math.min(last.right, l.rect.right) - math.max(last.left, l.rect.left);
      if (gap > -h * 0.3 && gap < h * 0.9 && sizeOk && hOverlap > 0) {
        target = b;
        break;
      }
    }
    if (target != null) {
      target.lines.add(l);
    } else {
      blocks.add(TextBlock([l]));
    }
  }
  return blocks;
}
