/// 내장 엔진을 쓸 수 없는 플랫폼(웹)용.
class LocalLlama {
  LocalLlama({this.port = 18080, this.model = GgufModel.hyMt3});

  final int port;
  GgufModel model;
  Future<void> switchModel(GgufModel m) async => model = m;

  static bool useGpu = true;
  String device = '';
  Future<String> gpuName() async => '';
  Future<void> fallBackToCpu() async {}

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
  const GgufModel({required this.id, required this.label, required this.subdir, this.note = '', this.noThinking = false});
  final String id;
  final String label;
  final String subdir;
  final String note;
  final bool noThinking;
  static const hyMt3 = GgufModel(id: 'hy-mt3-1.8b', label: 'Hy-MT3 1.8B · 빠름', subdir: 'models');
  static const hyMt3Large = GgufModel(id: 'hy-mt3-7b', label: 'Hy-MT3 7B · 고품질', subdir: 'models-7b');
  static const qwen35 = GgufModel(id: 'qwen3.5-4b', label: 'Qwen3.5 4B', subdir: 'models-qwen', noThinking: true);
  static const translation = [hyMt3, hyMt3Large, qwen35];
  static GgufModel byId(String? id) => translation.firstWhere((m) => m.id == id, orElse: () => hyMt3);
  static const qwen3 = GgufModel(id: 'qwen3-1.7b', label: '정리 모델 Qwen3 1.7B', subdir: 'llm');
}
