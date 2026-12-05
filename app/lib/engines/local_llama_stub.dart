/// 내장 엔진을 쓸 수 없는 플랫폼(웹)용.
class LocalLlama {
  LocalLlama({this.port = 18080});

  final int port;

  bool get supported => false;
  bool get canOpenModelDir => false;
  Future<void> init() async {}
  String? get serverExe => null;
  Future<String> modelDir() async => '';
  Future<String?> findModel() async => null;
  Future<void> download({void Function(int received, int? total)? onProgress}) =>
      throw UnsupportedError('이 플랫폼에서는 내장 엔진을 쓸 수 없습니다.');
  void cancelDownload() {}
  Future<void> start() => throw UnsupportedError('이 플랫폼에서는 내장 엔진을 쓸 수 없습니다.');
  Future<void> stop() async {}
  Future<void> openModelDir() async {}
  bool get running => false;
}
