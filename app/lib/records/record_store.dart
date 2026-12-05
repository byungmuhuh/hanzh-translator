/// 기록 저장소 (파일). 웹에서는 지원하지 않는 버전을 쓴다.
library;

export 'record_store_stub.dart' if (dart.library.io) 'record_store_io.dart';
