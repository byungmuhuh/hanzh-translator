import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/lang.dart';
import 'package:hanzh_translator/engines/translation_engine.dart';
import 'package:hanzh_translator/records/export.dart';
import 'package:hanzh_translator/records/pipeline.dart';
import 'package:hanzh_translator/records/record_model.dart';
import 'package:hanzh_translator/records/record_store_io.dart';

RecordSession _sample() => RecordSession(
  id: 'r1',
  title: '공급사 회의',
  kind: RecordKind.meeting,
  createdAt: DateTime(2026, 12, 5, 14, 30),
  duration: 75,
  place: '상하이',
  attendees: '김 과장, 王经理',
  summary: '## 결정사항\n- 단가 **5% 인하**\n\n| 할 일 | 담당자 | 기한 |\n|---|---|---|\n| 견적서 | 王经理 | 12/10 |',
  segments: [
    Segment(start: 0.5, end: 3.0, lang: Lang.ko, text: '오늘 단가 이야기를 하겠습니다.'),
    Segment(start: 3.5, end: 7.2, lang: Lang.zh, text: '我们可以降价百分之五。', translation: '5% 인하할 수 있습니다.'),
    Segment(start: 8.0, end: 61.0, lang: Lang.en, text: 'Delivery by Friday.', translation: '금요일까지 납품합니다.'),
  ],
);

void main() {
  test('WAV 가 아닌 녹음 파일: 머리글로 알아보고, 디코더가 없는 기기에서는 알기 쉬운 오류', () async {
    expect(RecordStore.isWav(Uint8List.fromList('RIFF\x00\x00\x00\x00WAVE'.codeUnits)), isTrue);
    final m4a = Uint8List.fromList([0, 0, 0, 0x20, ...'ftypM4A '.codeUnits, 0, 0, 0, 0]);
    expect(RecordStore.isWav(m4a), isFalse);
    final dir = await Directory.systemTemp.createTemp('rec');
    final store = RecordStore(root: dir.path);
    final hasDecoder = Platform.isWindows || Platform.isAndroid;
    await expectLater(
      store.importAudio('y', m4a, name: '회의.m4a'),
      throwsA(predicate((e) => '$e'.contains(hasDecoder ? '이 녹음 파일을 열 수 없습니다' : 'WAV 파일만'))),
    );
    dir.deleteSync(recursive: true);
  });

  test('Windows 내장 디코더: 44.1kHz 스테레오 → 16kHz 모노 16bit WAV', () async {
    const rate = 44100, secs = 2;
    final pcm = BytesBuilder();
    final h = ByteData(44);
    void str(int o, String v) {
      for (var i = 0; i < 4; i++) {
        h.setUint8(o + i, v.codeUnitAt(i));
      }
    }

    str(0, 'RIFF');
    h.setUint32(4, 36 + rate * secs * 4, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    h.setUint32(16, 16, Endian.little);
    h.setUint16(20, 1, Endian.little);
    h.setUint16(22, 2, Endian.little);
    h.setUint32(24, rate, Endian.little);
    h.setUint32(28, rate * 4, Endian.little);
    h.setUint16(32, 4, Endian.little);
    h.setUint16(34, 16, Endian.little);
    str(36, 'data');
    h.setUint32(40, rate * secs * 4, Endian.little);
    pcm.add(h.buffer.asUint8List());
    final body = ByteData(rate * secs * 4);
    for (var i = 0; i < rate * secs; i++) {
      final v = (sin(2 * pi * 440 * i / rate) * 12000).round();
      body.setInt16(i * 4, v, Endian.little);
      body.setInt16(i * 4 + 2, v, Endian.little);
    }
    pcm.add(body.buffer.asUint8List());
    final Uint8List out;
    try {
      out = await RecordStore.decodeToWav(pcm.toBytes(), '회의 녹음.wav');
    } catch (e) {
      // GitHub 의 Windows Server 빌드 PC 에는 미디어 기능(Media Foundation)이 빠져 있을 수 있다.
      if (Platform.environment['GITHUB_ACTIONS'] == 'true' && '$e'.contains('형식을 지원하지 않습니다')) {
        markTestSkipped('빌드 PC 에 미디어 기능 없음: $e');
        return;
      }
      rethrow;
    }
    final (s, r) = RecordStore.parseWav(out);
    expect(r, 16000);
    expect(s.length, closeTo(16000 * secs, 1600));
    expect(s.map((x) => x.abs()).reduce(max), greaterThan(0.2));
  }, skip: Platform.isWindows ? false : 'Windows 전용');

  test('화자 구분 결과를 문장에 붙이고 등장 순서로 번호를 매긴다', () {
    final r = _sample();
    r.applySpeakerTurns([(0.0, 3.2, 5), (3.2, 7.5, 2), (7.5, 70.0, 5)]);
    expect(r.segments.map((s) => s.speaker).toList(), [0, 1, 0]);
    expect(r.speakerName(1), '화자 2');
  });

  test('JSON 저장 · 복원', () {
    final r = _sample()..speakerNames[0] = '김 과장';
    final back = RecordSession.fromJsonString(r.toJsonString());
    expect(back.title, r.title);
    expect(back.segments[1].translation, '5% 인하할 수 있습니다.');
    expect(back.speakerNames[0], '김 과장');
    expect(back.createdAt, r.createdAt);
  });

  test('txt · srt 내보내기', () async {
    final r = _sample();
    final txt = utf8.decode(await exportRecord(r, ExportFormat.txt, ExportView.bilingual));
    expect(txt, contains('공급사 회의'));
    expect(txt, contains('我们可以降价百分之五。'));
    expect(txt, contains('5% 인하할 수 있습니다.'));
    final srt = utf8.decode(await exportRecord(r, ExportFormat.srt, ExportView.korean));
    expect(srt, contains('00:00:03,500 --> 00:00:07,200'));
    expect(srt, contains('5% 인하할 수 있습니다.'));
    expect(srt, isNot(contains('我们')));
  });

  test('docx 내보내기: 열 수 있는 zip + 정리본 표', () async {
    final bytes = await exportRecord(_sample(), ExportFormat.docx, ExportView.bilingual);
    final zip = ZipDecoder().decodeBytes(bytes);
    final doc = utf8.decode(zip.findFile('word/document.xml')!.content as List<int>);
    expect(doc, contains('결정사항'));
    expect(doc, contains('견적서'));
    expect(doc, contains('我们可以降价百分之五。'));
    expect(zip.findFile('[Content_Types].xml'), isNotNull);
  });

  test('WAV 가져오기: 44.1kHz 스테레오 → 16kHz 모노로 저장', () async {
    final dir = await Directory.systemTemp.createTemp('rec');
    addTearDown(() => dir.delete(recursive: true));
    const rate = 44100, secs = 1;
    final frames = rate * secs;
    final data = ByteData(44 + frames * 4);
    void str(int o, String s) => s.codeUnits.asMap().forEach((i, c) => data.setUint8(o + i, c));
    str(0, 'RIFF');
    data.setUint32(4, 36 + frames * 4, Endian.little);
    str(8, 'WAVE');
    str(12, 'fmt ');
    data.setUint32(16, 16, Endian.little);
    data.setUint16(20, 1, Endian.little);
    data.setUint16(22, 2, Endian.little);
    data.setUint32(24, rate, Endian.little);
    data.setUint32(28, rate * 4, Endian.little);
    data.setUint16(32, 4, Endian.little);
    data.setUint16(34, 16, Endian.little);
    str(36, 'data');
    data.setUint32(40, frames * 4, Endian.little);
    for (var i = 0; i < frames; i++) {
      data.setInt16(44 + i * 4, 8000, Endian.little);
      data.setInt16(46 + i * 4, 8000, Endian.little);
    }
    final store = RecordStore(root: dir.path);
    final s = await store.importAudio('x', data.buffer.asUint8List());
    expect(s.length, closeTo(16000, 2));
    expect(s[100], closeTo(8000 / 32768, 1e-3));
    final (back, r) = await store.readWav((await store.audioPath('x'))!);
    expect(r, 16000);
    expect(back.length, s.length);
  });

  test('번역: 한국어는 건너뛰고 외국어만 한국어로', () async {
    final r = _sample();
    for (final s in r.segments) {
      s.translation = '';
    }
    final calls = <String>[];
    await translateSegments(Translator(_Echo(calls)), r);
    expect(calls, hasLength(2));
    expect(calls[0], contains('我们可以降价百分之五。'));
    expect(calls[1], contains('Delivery by Friday.'));
    expect(r.segments[0].translation, '');
    expect(r.segments[1].translation, '번역문');
  });
}

class _Echo implements TranslationEngine {
  _Echo(this.calls);
  final List<String> calls;

  @override
  String get name => 'echo';

  @override
  Future<String?> healthCheck() async => null;

  @override
  Future<String> complete(String prompt) async {
    calls.add(prompt);
    return '번역문';
  }
}
