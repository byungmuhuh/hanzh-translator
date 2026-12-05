/// 이 PC 안에서 Hy-MT3 를 돌리는 내장 번역 엔진 관리자.
/// Windows 설치본에는 llama-server 가 함께 들어 있고, 모델은 처음 실행할 때 받는다.
/// 웹 빌드에서는 dart:io 가 없으므로 지원하지 않는 버전을 쓴다.
library;

export 'local_llama_stub.dart' if (dart.library.io) 'local_llama_io.dart';
