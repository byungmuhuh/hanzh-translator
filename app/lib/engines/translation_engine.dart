import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import '../core/glossary.dart';
import '../core/lang.dart';
import '../core/number_check.dart';
import '../core/prompt.dart';
import 'local_llama.dart';

/// 번역 결과와 검증 정보.
class TranslationResult {
  TranslationResult({
    required this.text,
    required this.from,
    required this.to,
    required this.output,
    this.missingTerms = const [],
    this.missingNumbers = const [],
    this.elapsed = Duration.zero,
  });

  final String text;
  final Lang from;
  final Lang to;
  final String output;
  final List<String> missingTerms;
  final List<String> missingNumbers;
  final Duration elapsed;

  bool get hasWarning => missingTerms.isNotEmpty || missingNumbers.isNotEmpty;
}

/// 번역 엔진 공통 인터페이스. Hy-MT3(llama.cpp), 모의 엔진, 이후 온디바이스
/// 엔진(llama.cpp FFI)이 모두 이 인터페이스를 구현한다.
abstract class TranslationEngine {
  String get name;

  /// 엔진이 응답하는지 확인한다. 실패하면 이유를 돌려준다.
  Future<String?> healthCheck();

  /// 프롬프트를 보내고 번역문만 받는다.
  Future<String> complete(String prompt);
}

/// 단어장 적용 → 프롬프트 생성 → 엔진 호출 → 검증까지 하는 번역 파이프라인.
class Translator {
  Translator(this.engine, {this.glossary = const []});

  TranslationEngine engine;
  List<GlossaryEntry> glossary;

  Future<TranslationResult> translate(String text, {Lang? from, required Lang to, String context = ''}) async {
    final src = from ?? detectLang(text);
    if (text.trim().isEmpty || src == to) {
      return TranslationResult(text: text, from: src, to: to, output: text);
    }
    final sw = Stopwatch()..start();
    final terms = GlossaryApplier(glossary).matches(text, src, to);
    final prompt = HyMtPrompt.build(text: text, from: src, to: to, glossary: terms, context: context);
    final out = (await engine.complete(prompt)).trim();
    sw.stop();
    return TranslationResult(
      text: text,
      from: src,
      to: to,
      output: out,
      missingTerms: GlossaryApplier.missingTerms(out, terms),
      missingNumbers: NumberChecker.missing(text, out),
      elapsed: sw.elapsed,
    );
  }
}

/// llama.cpp 의 llama-server(OpenAI 호환 API)로 Hy-MT3 를 호출한다.
/// 개발 PC 에서 `llama-server -m Hy-MT3-1.8B-Q4_K_M.gguf --port 8080` 으로 띄운다.
class LlamaServerEngine implements TranslationEngine {
  LlamaServerEngine({required this.baseUrl, http.Client? client, this.timeout = const Duration(seconds: 60)})
    : _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;
  final Duration timeout;

  /// Hy-MT3 권장 생성 파라미터.
  static const Map<String, Object> params = {
    'temperature': 0.7,
    'top_p': 0.6,
    'top_k': 20,
    'repeat_penalty': 1.05,
    'max_tokens': 4096,
  };

  Uri _u(String path) => Uri.parse(baseUrl.replaceAll(RegExp(r'/+$'), '') + path);

  @override
  String get name => 'Hy-MT3 (llama-server $baseUrl)';

  @override
  Future<String?> healthCheck() async {
    try {
      final r = await _client.get(_u('/health')).timeout(const Duration(seconds: 5));
      if (r.statusCode == 200) return null;
      return 'llama-server 응답 코드 ${r.statusCode} (모델 로딩 중일 수 있음)';
    } catch (e) {
      return 'llama-server 에 연결할 수 없음: $e';
    }
  }

  @override
  Future<String> complete(String prompt) => chat(prompt, params);

  /// 일반 대화 요청 (요약 등 번역 외 용도는 파라미터를 따로 준다).
  Future<String> chat(String prompt, Map<String, Object> genParams) async {
    final body = jsonEncode({
      'messages': [
        {'role': 'user', 'content': prompt},
      ],
      'stream': false,
      ...genParams,
    });
    final http.Response r;
    try {
      r = await _client
          .post(_u('/v1/chat/completions'), headers: {'Content-Type': 'application/json'}, body: body)
          .timeout(timeout);
    } on TimeoutException {
      throw Exception('번역 엔진 응답이 너무 늦습니다 (${timeout.inSeconds}초). 글을 나눠서 번역하거나 빠른 모델을 쓰세요.');
    } on http.ClientException {
      throw Exception(
        '$baseUrl 에 llama-server 가 켜져 있지 않습니다. '
        '보통은 설정 → 번역 엔진에서 "기기 내장"을 쓰세요 (llama-server 는 개발용).',
      );
    }
    if (r.statusCode != 200) {
      throw Exception('llama-server 오류 ${r.statusCode}: ${utf8.decode(r.bodyBytes)}');
    }
    final j = jsonDecode(utf8.decode(r.bodyBytes)) as Map<String, dynamic>;
    final content = (j['choices'] as List).first['message']['content'] as String;
    // 혹시 사고 과정 태그가 붙으면 제거한다.
    return content.replaceAll(RegExp(r'<think>[\s\S]*?</think>'), '').trim();
  }
}

/// 이 PC 에 내장된 llama-server 를 필요할 때 켜서 쓰는 엔진.
class LocalEngine implements TranslationEngine {
  LocalEngine(this.local, {this.beforeStart})
    : _http = LlamaServerEngine(baseUrl: 'http://127.0.0.1:${local.port}', timeout: const Duration(minutes: 5));

  final LocalLlama local;
  final LlamaServerEngine _http;

  /// 엔진을 켜기 전에 부른다 (폰에서 다른 엔진을 내려 메모리 확보).
  final Future<void> Function(LocalLlama)? beforeStart;

  Future<void> _start() async {
    if (!local.running) await beforeStart?.call(local);
    await local.start();
  }

  @override
  String get name => '${local.model.label} (기기 내장)';

  @override
  Future<String?> healthCheck() async {
    try {
      await _start();
      return null;
    } catch (e) {
      return '$e'.replaceFirst('Exception: ', '');
    }
  }

  @override
  Future<String> complete(String prompt) async {
    await _start();
    final params = {
      ...LlamaServerEngine.params,
      if (local.model.noThinking) ...{
        'temperature': 0.2,
        'chat_template_kwargs': {'enable_thinking': false},
      },
    };
    try {
      return await _http.chat(prompt, params);
    } catch (_) {
      if (local.device.isEmpty) rethrow;
      await local.fallBackToCpu();
      await _start();
      return _http.chat(prompt, params);
    }
  }
}

/// 모델 없이 화면·흐름을 시험하는 모의 엔진. 간단한 사전 + 표시용 접두어.
class MockEngine implements TranslationEngine {
  static const _dict = {
    '안녕하세요': {'zh': '你好', 'en': 'Hello'},
    '감사합니다': {'zh': '谢谢', 'en': 'Thank you'},
    '你好': {'ko': '안녕하세요', 'en': 'Hello'},
    '谢谢': {'ko': '감사합니다', 'en': 'Thank you'},
    'hello': {'ko': '안녕하세요', 'zh': '你好'},
    'thank you': {'ko': '감사합니다', 'zh': '谢谢'},
  };

  @override
  String get name => '모의 엔진 (모델 없음)';

  @override
  Future<String?> healthCheck() async => null;

  @override
  Future<String> complete(String prompt) async {
    await Future<void>.delayed(const Duration(milliseconds: 150));
    final text = prompt.split('\n\n').last.trim();
    final to = _targetOf(prompt);
    final hit = _dict[text.toLowerCase()]?[to.name];
    if (hit != null) return hit;
    // 단어장 항목은 그대로 반영해 단어장 기능을 시험할 수 있게 한다.
    var out = text;
    for (final m in RegExp(r'^(.+) 翻译成 (.+)$', multiLine: true).allMatches(prompt)) {
      out = out.replaceAll(m.group(1)!, m.group(2)!);
    }
    return '[${to.koName}] $out';
  }

  Lang _targetOf(String prompt) {
    for (final l in Lang.values) {
      if (prompt.contains('翻译为${l.zhName}') || prompt.contains('into ${l.enName}')) return l;
    }
    return Lang.ko;
  }
}
