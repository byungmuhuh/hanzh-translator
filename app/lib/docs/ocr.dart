/// 문자 인식(OCR). Windows 내장 OCR, Android·iOS 는 앱 내장 ML Kit.
library;

export 'ocr_stub.dart' if (dart.library.io) 'ocr_io.dart';
