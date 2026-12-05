import 'dart:typed_data';

import 'layout.dart';

class OcrEngine {
  bool get available => false;
  String get unavailableReason => '이 플랫폼에서는 아직 문자 인식(OCR)을 지원하지 않습니다.';
  Future<List<TextLine>> recognize(Uint8List image, {List<String> langs = const [], bool strict = false}) =>
      throw UnsupportedError(unavailableReason);
}
