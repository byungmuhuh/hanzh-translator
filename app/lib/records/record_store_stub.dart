import 'dart:typed_data';

import 'record_model.dart';

class RecordStore {
  bool get supported => false;
  Future<List<RecordSession>> list() async => [];
  Future<void> save(RecordSession r) async {}
  Future<void> delete(String id) async {}
  Future<String?> audioPath(String id) async => null;
  Future<WavSink> openWav(String id) => throw UnsupportedError('이 플랫폼에서는 녹음을 지원하지 않습니다.');
  Future<(Float32List, int)> readWav(String path) => throw UnsupportedError('지원하지 않음');
  Future<Float32List> importAudio(String id, Uint8List bytes, {String name = ''}) => throw UnsupportedError('지원하지 않음');
}

abstract class WavSink {
  void add(Float32List samples);
  double get seconds;
  Future<void> close();
}
