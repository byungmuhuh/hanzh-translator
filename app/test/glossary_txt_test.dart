import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/glossary.dart';
import 'package:hanzh_translator/core/glossary_txt.dart';
import 'package:hanzh_translator/core/lang.dart';

void main() {
  test('여러 나누기 기호 · 세 언어 · 메모 · 주석', () {
    final p = GlossaryTxt.parse(
      '# 설명 줄\n'
      '품질검사 = 质检\n'
      '납기 = 交货期 = delivery date\n'
      '검수\t验收\n'
      '견적서, 报价单\n'
      '质量部 -> 품질부\n'
      '샘플 = 样品  # 무료 샘플\n'
      '그냥 한 단어\n'
      '고객 = 고객님\n',
      src: 'a.txt',
    );
    String? find(String s, Lang to) =>
        p.entries.where((e) => e.source == s && e.targetLang == to).map((e) => e.target).firstOrNull;
    expect(find('품질검사', Lang.zh), '质检');
    expect(find('납기', Lang.zh), '交货期');
    expect(find('납기', Lang.en), 'delivery date');
    expect(find('交货期', Lang.en), 'delivery date');
    expect(find('검수', Lang.zh), '验收');
    expect(find('견적서', Lang.zh), '报价单');
    expect(find('품질부', Lang.zh), '质量部'); // 한국어가 원문 자리로
    expect(p.entries.firstWhere((e) => e.source == '샘플').note, '무료 샘플');
    expect(p.entries.every((e) => e.src == 'a.txt'), isTrue);
    expect(p.skipped, hasLength(2));
  });

  test('머리줄로 칸 언어 지정 (엑셀 CSV)', () {
    final p = GlossaryTxt.parse('中文,한국어\n"LOT","로트"\n批次,배치\n');
    expect(p.entries.map((e) => '${e.source}>${e.target}:${e.sourceLang.name}${e.targetLang.name}'), [
      '로트>LOT:kozh',
      '배치>批次:kozh',
    ]);
  });

  test('인코딩: UTF-8 BOM · UTF-16 · 깨진 파일', () {
    const t = '품질검사 = 质检';
    expect(GlossaryTxt.decode(Uint8List.fromList([0xEF, 0xBB, 0xBF, ...utf8.encode(t)])), t);
    final u16 = <int>[0xFF, 0xFE];
    for (final c in t.codeUnits) {
      u16.addAll([c & 0xFF, c >> 8]);
    }
    expect(GlossaryTxt.decode(Uint8List.fromList(u16)), t);
    // CP949 로 저장된 "품질" 같은 바이트
    expect(GlossaryTxt.looksMisencoded(GlossaryTxt.decode(Uint8List.fromList([0xC7, 0xB0, 0xC1, 0xFA]))), isTrue);
  });

  test('저장한 TXT 를 다시 읽으면 같은 단어장', () {
    final list = GlossaryTxt.parse('품질검사 = 质检\n납기 = 交货期  # 메모\n').entries;
    final back = GlossaryTxt.parse(GlossaryTxt.decode(GlossaryTxt.encode(list))).entries;
    expect(back.map((e) => '${e.source}=${e.target}#${e.note}'), list.map((e) => '${e.source}=${e.target}#${e.note}'));
    expect(GlossaryTxt.parse(GlossaryTxt.decode(GlossaryTxt.sample())).entries.length, greaterThan(5));
  });

  test('합치기: 같은 단어는 새 번역, 같은 파일은 통째로 교체, 직접 입력은 유지', () {
    final manual = GlossaryEntry(id: 'm', source: '검수', sourceLang: Lang.ko, target: '检收', targetLang: Lang.zh);
    final v1 = GlossaryTxt.parse('품질검사 = 质检\n불량 = 不良\n', src: 'w.txt').entries;
    var list = GlossaryTxt.merge([manual], v1);
    expect(list, hasLength(3));
    final v2 = GlossaryTxt.parse('품질검사 = 质量检验\n', src: 'w.txt').entries;
    list = GlossaryTxt.merge(list, v2, replaceSrc: 'w.txt');
    expect(list.map((e) => e.target), unorderedEquals(['检收', '质量检验']));
    // 불러온 단어가 실제 번역 프롬프트에 쓰인다
    expect(GlossaryApplier(list).matches('품질검사 결과', Lang.ko, Lang.zh).single.target, '质量检验');
    expect(GlossaryApplier(list).matches('质量检验报告', Lang.zh, Lang.ko).single.target, '품질검사');
  });
}
