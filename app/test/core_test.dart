import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:hanzh_translator/core/glossary.dart';
import 'package:hanzh_translator/core/lang.dart';
import 'package:hanzh_translator/core/number_check.dart';
import 'package:hanzh_translator/core/prompt.dart';
import 'package:hanzh_translator/engines/translation_engine.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('언어 감지', () {
    test('한국어·중국어·영어', () {
      expect(detectLang('내일 회의는 몇 시예요?'), Lang.ko);
      expect(detectLang('明天的会议几点开始？'), Lang.zh);
      expect(detectLang('What time is the meeting?'), Lang.en);
    });
    test('한자가 섞인 한국어와 영어가 섞인 중국어', () {
      expect(detectLang('品質 검사 결과를 보내주세요'), Lang.ko);
      expect(detectLang('这个 PPT 明天发给你'), Lang.zh);
    });
    test('통역 방향', () {
      expect(interpretTarget(Lang.ko, mine: Lang.ko, partner: Lang.zh), Lang.zh);
      expect(interpretTarget(Lang.zh, mine: Lang.ko, partner: Lang.zh), Lang.ko);
      expect(interpretTarget(Lang.en, mine: Lang.ko, partner: Lang.zh), Lang.ko);
    });
  });

  group('Hy-MT3 프롬프트', () {
    test('중국어가 끼면 중국어 템플릿', () {
      final p = HyMtPrompt.build(text: '안녕하세요', from: Lang.ko, to: Lang.zh);
      expect(p, '将以下文本翻译为中文，注意只需要输出翻译后的结果，不要额外解释：\n\n안녕하세요');
    });
    test('한↔영은 영어 템플릿', () {
      final p = HyMtPrompt.build(text: 'hi', from: Lang.en, to: Lang.ko);
      expect(p, startsWith('Translate the following text into Korean.'));
      expect(p, endsWith('\n\nhi'));
    });
    test('단어장 접두어', () {
      final p = HyMtPrompt.build(
        text: '품질검사 일정',
        from: Lang.ko,
        to: Lang.zh,
        glossary: [(source: '품질검사', target: '质检')],
      );
      expect(p, startsWith('参考下面的翻译：\n품질검사 翻译成 质检\n\n将以下文本翻译为中文'));
    });
  });

  group('단어장', () {
    final entries = [
      GlossaryEntry(id: '1', source: '품질검사', sourceLang: Lang.ko, target: '质检', targetLang: Lang.zh),
      GlossaryEntry(id: '2', source: '검사', sourceLang: Lang.ko, target: '检查', targetLang: Lang.zh),
      GlossaryEntry(id: '3', source: '납기', sourceLang: Lang.ko, target: 'lead time', targetLang: Lang.en),
    ];
    test('원문에 있는 항목만, 긴 것부터', () {
      final m = GlossaryApplier(entries).matches('품질검사 결과', Lang.ko, Lang.zh);
      expect(m.map((e) => e.source), ['품질검사', '검사']);
    });
    test('반대 방향도 적용', () {
      final m = GlossaryApplier(entries).matches('质检报告', Lang.zh, Lang.ko);
      expect(m.single, (source: '质检', target: '품질검사'));
    });
    test('빠진 번역어 찾기', () {
      expect(GlossaryApplier.missingTerms('检验结果', [(source: '품질검사', target: '质检')]), ['质检']);
    });
    test('JSON 저장·불러오기', () {
      final back = GlossaryEntry.decodeAll(GlossaryEntry.encodeAll(entries));
      expect(back.length, 3);
      expect(back[2].targetLang, Lang.en);
    });
  });

  group('숫자 검증', () {
    test('통과', () => expect(NumberChecker.missing('가격은 1,500원, 수량 20개', '价格1500韩元，数量20个'), isEmpty));
    test('누락 발견', () => expect(NumberChecker.missing('3월 15일', '3月5日'), ['15']));
    test('한자 숫자 인정', () {
      expect(NumberChecker.missing('납기를 2주 앞당길 수 있습니까?', '交货期能提前两周吗？'), isEmpty);
      expect(NumberChecker.parseChinese('三十五万'), 350000);
      expect(NumberChecker.parseChinese('两千零五'), 2005);
      expect(NumberChecker.parseChinese('十八'), 18);
      expect(NumberChecker.missing('35만 위안', '三十五万元'), isEmpty);
    });
  });

  group('번역 파이프라인', () {
    test('llama-server 요청 형식과 응답 처리', () async {
      late Map<String, dynamic> sent;
      final client = MockClient((req) async {
        expect(req.url.path, '/v1/chat/completions');
        sent = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'choices': [
                {
                  'message': {'content': '明天的质检5点开始'},
                },
              ],
            }),
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final t = Translator(
        LlamaServerEngine(baseUrl: 'http://127.0.0.1:8080/', client: client),
        glossary: [GlossaryEntry(id: '1', source: '품질검사', sourceLang: Lang.ko, target: '质检', targetLang: Lang.zh)],
      );
      final r = await t.translate('내일 품질검사는 5시에 시작', to: Lang.zh);
      expect(r.from, Lang.ko);
      expect(r.output, '明天的质检5点开始');
      expect(r.hasWarning, isFalse);
      expect(sent['temperature'], 0.7);
      expect(sent['top_k'], 20);
      final msgs = sent['messages'] as List;
      expect(msgs.length, 1, reason: 'Hy-MT3 는 시스템 프롬프트를 쓰지 않는다');
      expect(msgs.first['content'], contains('품질검사 翻译成 质检'));
    });

    test('모의 엔진', () async {
      final t = Translator(MockEngine());
      expect((await t.translate('你好', to: Lang.ko)).output, '안녕하세요');
      expect((await t.translate('같은 언어', to: Lang.ko)).output, '같은 언어');
    });
  });
}
