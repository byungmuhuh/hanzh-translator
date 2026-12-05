/// 음성 인식 서비스. 웹에서는 지원하지 않는 버전을 쓴다.
library;

export 'speech_service_stub.dart' if (dart.library.io) 'speech_service_io.dart';
