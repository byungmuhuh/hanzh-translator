import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engines/local_llama.dart';
import '../engines/translation_engine.dart';
import 'glossary.dart';
import 'lang.dart';

/// 출력 방식: 글자, 음성, 둘 다.
enum OutputMode {
  text('글자'),
  voice('음성'),
  both('글자+음성');

  const OutputMode(this.label);
  final String label;

  bool get speaks => this != text;
}

enum EngineKind {
  local('Hy-MT3 · 이 PC에 내장'),
  mock('모의 엔진 (테스트용)'),
  llamaServer('Hy-MT3 · llama-server');

  const EngineKind(this.label);
  final String label;
}

/// 앱 전체 상태: 설정 + 단어장 + 번역기. SharedPreferences 에 저장한다.
class AppState extends ChangeNotifier {
  AppState(this._prefs, {LocalLlama? local}) : local = local ?? LocalLlama() {
    _load();
  }

  final SharedPreferences _prefs;

  /// 내장 번역 엔진 (Windows 설치본).
  final LocalLlama local;

  Lang myLang = Lang.ko;
  Lang partnerLang = Lang.zh;

  /// 상대 말 → 나(한국어) 방향 출력.
  OutputMode toMeOutput = OutputMode.text;

  /// 내 말 → 상대 방향 출력.
  OutputMode toPartnerOutput = OutputMode.both;

  EngineKind engineKind = EngineKind.mock;
  String serverUrl = 'http://127.0.0.1:8080';
  List<GlossaryEntry> glossary = [];

  late final Translator translator = Translator(_buildEngine(), glossary: glossary);

  void _load() {
    partnerLang = Lang.fromCode(_prefs.getString('partnerLang')) ?? Lang.zh;
    toMeOutput = OutputMode.values.asNameMap()[_prefs.getString('toMeOutput')] ?? OutputMode.text;
    toPartnerOutput = OutputMode.values.asNameMap()[_prefs.getString('toPartnerOutput')] ?? OutputMode.both;
    engineKind =
        EngineKind.values.asNameMap()[_prefs.getString('engineKind')] ??
        (local.supported ? EngineKind.local : EngineKind.mock);
    if (engineKind == EngineKind.local && !local.supported) engineKind = EngineKind.mock;
    serverUrl = _prefs.getString('serverUrl') ?? serverUrl;
    try {
      glossary = GlossaryEntry.decodeAll(_prefs.getString('glossary') ?? '');
    } catch (_) {
      glossary = [];
    }
  }

  TranslationEngine _buildEngine() => switch (engineKind) {
    EngineKind.local => LocalEngine(local),
    EngineKind.llamaServer => LlamaServerEngine(baseUrl: serverUrl),
    EngineKind.mock => MockEngine(),
  };

  Future<void> update({
    Lang? partnerLang,
    OutputMode? toMeOutput,
    OutputMode? toPartnerOutput,
    EngineKind? engineKind,
    String? serverUrl,
  }) async {
    if (partnerLang != null) {
      this.partnerLang = partnerLang;
      await _prefs.setString('partnerLang', partnerLang.name);
    }
    if (toMeOutput != null) {
      this.toMeOutput = toMeOutput;
      await _prefs.setString('toMeOutput', toMeOutput.name);
    }
    if (toPartnerOutput != null) {
      this.toPartnerOutput = toPartnerOutput;
      await _prefs.setString('toPartnerOutput', toPartnerOutput.name);
    }
    if (engineKind != null) {
      this.engineKind = engineKind;
      await _prefs.setString('engineKind', engineKind.name);
    }
    if (serverUrl != null) {
      this.serverUrl = serverUrl;
      await _prefs.setString('serverUrl', serverUrl);
    }
    translator.engine = _buildEngine();
    notifyListeners();
  }

  Future<void> saveGlossary(List<GlossaryEntry> list) async {
    glossary = list;
    translator.glossary = list;
    await _prefs.setString('glossary', GlossaryEntry.encodeAll(list));
    notifyListeners();
  }
}
