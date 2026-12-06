import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../engines/local_llama.dart';
import '../engines/speech.dart';
import '../engines/translation_engine.dart';
import '../records/record_store.dart';
import '../speech/mic.dart';
import '../speech/speech_service.dart';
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
  local('Hy-MT3 · 기기 내장'),
  mock('모의 엔진 (테스트용)'),
  llamaServer('Hy-MT3 · llama-server');

  const EngineKind(this.label);
  final String label;
}

/// 앱 전체 상태: 설정 + 단어장 + 번역기. SharedPreferences 에 저장한다.
class AppState extends ChangeNotifier {
  AppState(this._prefs, {LocalLlama? local, SpeechService? speech, RecordStore? records})
    : local = local ?? LocalLlama(),
      speech = speech ?? SpeechService(),
      records = records ?? RecordStore() {
    _load();
  }

  final SharedPreferences _prefs;

  /// 내장 번역 엔진 (Windows 설치본).
  final LocalLlama local;

  /// 정리(요약)용 모델. 번역 엔진과 따로 띄운다.
  late final LocalLlama summaryLlm = LocalLlama(port: local.port + 1, model: GgufModel.qwen3);

  /// 음성 인식 (SenseVoice + Whisper + 화자 구분).
  final SpeechService speech;

  /// 회의기록 · 수업정리 · 대화 기록 저장소.
  final RecordStore records;

  /// 기록이 추가·삭제되면 올라간다 (기록 목록 새로고침용).
  final recordsChanged = ValueNotifier<int>(0);

  /// 음성 출력 (앱 전체에서 하나).
  final speaker = Speaker();

  /// 마이크 (앱 전체에서 하나).
  final mic = Mic();

  /// 상대 언어를 고정할지 (false 면 들린 외국어로 자동 전환).
  bool partnerLocked = false;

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
    // 0.4.3: 모의 엔진·llama-server 는 개발용으로 숨겼으므로, 내장 엔진을 쓸 수 있으면 한 번 되돌린다.
    if (local.supported && engineKind != EngineKind.local && _prefs.getBool('engineReset043') != true) {
      engineKind = EngineKind.local;
      _prefs.setString('engineKind', engineKind.name);
    }
    _prefs.setBool('engineReset043', true);
    local.model = GgufModel.byId(_prefs.getString('mtModel'));
    serverUrl = _prefs.getString('serverUrl') ?? serverUrl;
    partnerLocked = _prefs.getBool('partnerLocked') ?? false;
    speech.koWhisper = _prefs.getBool('koWhisper') ?? true;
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
    bool? partnerLocked,
    bool? koWhisper,
    GgufModel? mtModel,
  }) async {
    if (mtModel != null) {
      await local.switchModel(mtModel);
      await _prefs.setString('mtModel', mtModel.id);
    }
    if (partnerLocked != null) {
      this.partnerLocked = partnerLocked;
      await _prefs.setBool('partnerLocked', partnerLocked);
    }
    if (koWhisper != null && koWhisper != speech.koWhisper) {
      speech.koWhisper = koWhisper;
      await _prefs.setBool('koWhisper', koWhisper);
      await speech.stop(); // 다음에 쓸 때 새 설정으로 다시 불러온다.
    }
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
