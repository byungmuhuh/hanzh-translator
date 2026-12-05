/// 내장 엔진을 쓸 수 없는 플랫폼(웹)용.
class LocalLlama {
  LocalLlama({this.port = 18080, this.model = GgufModel.hyMt3});

  final int port;
  final GgufModel model;

  bool get supported => false;
  String get baseUrl => 'http://127.0.0.1:$port';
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

class GgufModel {
  const GgufModel({required this.label, required this.subdir});
  final String label;
  final String subdir;
  static const hyMt3 = GgufModel(label: '번역 모델 Hy-MT3 1.8B', subdir: 'models');
  static const qwen3 = GgufModel(label: '정리 모델 Qwen3 1.7B', subdir: 'llm');
}
