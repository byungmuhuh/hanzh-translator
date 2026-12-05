import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

/// 원본 이미지 위에 번역문을 덮어 그린다. 글자 영역은 주변 배경색으로 지우고,
/// 번역문은 영역 안에 들어가도록 글자 크기를 줄여 가며 맞춘다.
class OverlayItem {
  OverlayItem(this.rect, this.text, {this.lineHeight});
  final Rect rect;
  final String text;
  final double? lineHeight;
}

Future<ui.Image> decodeImage(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(bytes);
  return (await codec.getNextFrame()).image;
}

/// [locale] 은 번역문 언어: 같은 한자라도 중국어·한국어 글꼴이 달라서 알맞은 글꼴을 고르게 한다.
Future<Uint8List> renderOverlay(ui.Image src, List<OverlayItem> items, {Locale? locale}) async {
  final fallback = switch (locale?.languageCode) {
    'zh' => const ['Microsoft YaHei', 'Noto Sans SC', 'Noto Sans CJK SC', 'PingFang SC', 'SimHei'],
    'ko' => const ['Malgun Gothic', 'Noto Sans KR', 'Noto Sans CJK KR', 'Apple SD Gothic Neo'],
    _ => const ['Segoe UI', 'Roboto', 'Arial'],
  };
  final rgba = (await src.toByteData(format: ui.ImageByteFormat.rawRgba))!;
  final w = src.width, h = src.height;

  Color pixel(int x, int y) {
    x = x.clamp(0, w - 1);
    y = y.clamp(0, h - 1);
    final i = (y * w + x) * 4;
    return Color.fromARGB(255, rgba.getUint8(i), rgba.getUint8(i + 1), rgba.getUint8(i + 2));
  }

  /// 영역 테두리 바로 바깥 픽셀들의 중앙값 = 배경색.
  Color background(Rect r) {
    final samples = <Color>[];
    const n = 12;
    for (var k = 0; k <= n; k++) {
      final x = (r.left + r.width * k / n).round(), y = (r.top + r.height * k / n).round();
      samples
        ..add(pixel(x, r.top.round() - 2))
        ..add(pixel(x, r.bottom.round() + 2))
        ..add(pixel(r.left.round() - 2, y))
        ..add(pixel(r.right.round() + 2, y));
    }
    int med(int Function(Color) f) => (samples.map(f).toList()..sort())[samples.length ~/ 2];
    return Color.fromARGB(
      255,
      med((c) => (c.r * 255).round()),
      med((c) => (c.g * 255).round()),
      med((c) => (c.b * 255).round()),
    );
  }

  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.drawImage(src, Offset.zero, Paint());
  for (final it in items) {
    final r = it.rect.inflate(math.max(1, it.rect.height * 0.04));
    final bg = background(r);
    canvas.drawRect(r, Paint()..color = bg);
    final fg = bg.computeLuminance() > 0.45 ? const Color(0xFF111111) : Colors.white;
    var size = (it.lineHeight ?? r.height) * 0.8;
    TextPainter tp;
    do {
      tp = TextPainter(
        text: TextSpan(
          text: it.text,
          style: TextStyle(color: fg, fontSize: size, height: 1.15, locale: locale, fontFamilyFallback: fallback),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: math.max(r.width, 10));
      if (tp.height <= r.height * 1.05 || size <= 6) break;
      size *= 0.92;
    } while (true);
    canvas.save();
    canvas.clipRect(r.inflate(2));
    tp.paint(canvas, Offset(r.left, r.top + math.max(0, (r.height - tp.height) / 2)));
    canvas.restore();
  }
  final pic = recorder.endRecording();
  final img = await pic.toImage(w, h);
  final png = (await img.toByteData(format: ui.ImageByteFormat.png))!;
  img.dispose();
  return png.buffer.asUint8List();
}
