/// 문자 인식(OCR). 지금은 Windows 내장 OCR, 이후 PaddleOCR(온디바이스)로 교체·추가.
library;

export 'ocr_stub.dart' if (dart.library.io) 'ocr_io.dart';
