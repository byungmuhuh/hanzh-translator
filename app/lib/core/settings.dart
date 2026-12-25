import 'package:flutter/foundation.dart';

import 'package:shared_preferences/shared_preferences.dart';

import '../engines/local_llama.dart';
import '../engines/speech.dart';
import '../engines/translation_engine.dart';
import '../records/record_store.dart';
import '../speech/mic.dart';
import '../speech/speech_service.dart';
import 'file_io.dart';
import 'glossary.dart';
import 'glossary_txt.dart';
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
  local('기기 내장'),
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

  /// 내장 번역 엔진 — 통역용 (빠른 모델 권장).
  final LocalLlama local;

  /// 내장 번역 엔진 — 번역용 (텍스트 · 문서 · 이미지 · 기록, 고품질 모델 권장).
  /// 통역과 같은 모델을 고르면 엔진 하나를 같이 쓴다.
  late final LocalLlama docLocal = LocalLlama(port: local.port + 2, model: local.model);

  LocalLlama get _docRunner => docLocal.model.id == local.model.id ? local : docLocal;

  /// 모델 받기·지우기용 (실행하지 않음).
  final _handles = <String, LocalLlama>{};
  LocalLlama modelHandle(GgufModel m) => _handles[m.id] ??= LocalLlama(port: 0, model: m);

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

  /// 통역용 번역기.
  late final Translator translator = Translator(_buildEngine(), glossary: glossary);

  /// 번역용 번역기 (텍스트 · 문서 · 이미지 · 기록).
  late final Translator docTranslator = Translator(_buildEngine(doc: true), glossary: glossary);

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
    docLocal.model = GgufModel.byId(_prefs.getString('mtModelDoc') ?? _prefs.getString('mtModel'));
    LocalLlama.useGpu = _prefs.getBool('useGpu') ?? true;
    serverUrl = _prefs.getString('serverUrl') ?? serverUrl;
    partnerLocked = _prefs.getBool('partnerLocked') ?? false;
    speech.koWhisper = _prefs.getBool('koWhisper') ?? true;
    try {
      glossary = GlossaryEntry.decodeAll(_prefs.getString('glossary') ?? '');
    } catch (_) {
      glossary = [];
    }
  }

  TranslationEngine _buildEngine({bool doc = false}) => switch (engineKind) {
    EngineKind.local => LocalEngine(doc ? _docRunner : local, beforeStart: _makeRoom),
    EngineKind.llamaServer => LlamaServerEngine(baseUrl: serverUrl),
    EngineKind.mock => MockEngine(),
  };

  /// 휴대폰은 메모리가 적어 번역 엔진을 하나만 띄운다 (다른 쪽을 내림).
  Future<void> _makeRoom(LocalLlama starting) async {
    if (defaultTargetPlatform != TargetPlatform.android) return;
    for (final other in [local, docLocal]) {
      if (!identical(other, starting) && other.running) await other.stop();
    }
  }

  /// 처음 쓸 때 기다리지 않도록 모델을 미리 올린다 (Windows 만: 휴대폰은 메모리가 적다).
  Future<void> preload({bool doc = false}) async {
    if (defaultTargetPlatform != TargetPlatform.windows || engineKind != EngineKind.local) return;
    final runner = doc ? _docRunner : local;
    try {
      if (runner.supported && await runner.findModel() != null) await runner.start();
    } catch (_) {} // 문제는 번역할 때 알려 준다
  }

  bool get useGpu => LocalLlama.useGpu;

  /// 켜져 있던 엔진은 끄고, 다음부터 새 설정으로 올린다.
  Future<void> setUseGpu(bool on) async {
    LocalLlama.useGpu = on;
    await _prefs.setBool('useGpu', on);
    await local.stop();
    await docLocal.stop();
    notifyListeners();
    await preload();
  }

  /// 앱을 닫을 때 띄운 엔진을 모두 끈다.
  Future<void> stopEngines() async {
    await local.stop();
    await docLocal.stop();
    await summaryLlm.stop();
  }

  Future<void> update({
    Lang? partnerLang,
    OutputMode? toMeOutput,
    OutputMode? toPartnerOutput,
    EngineKind? engineKind,
    String? serverUrl,
    bool? partnerLocked,
    bool? koWhisper,
    GgufModel? mtModel,
    GgufModel? mtModelDoc,
  }) async {
    if (mtModel != null) {
      await local.switchModel(mtModel);
      await _prefs.setString('mtModel', mtModel.id);
    }
    if (mtModelDoc != null) {
      await docLocal.switchModel(mtModelDoc);
      await _prefs.setString('mtModelDoc', mtModelDoc.id);
    }
    // 통역과 같은 모델이면 번역 쪽 엔진은 따로 띄우지 않는다.
    if (identical(_docRunner, local)) await docLocal.stop();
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
    docTranslator.engine = _buildEngine(doc: true);
    notifyListeners();
  }

  /// 연결해 둔 단어장 TXT 파일 (Windows). 파일이 바뀌면 다시 읽는다.
  String? get glossaryFile => _prefs.getString('glossaryFile');

  Future<void> linkGlossaryFile(String? path, {DateTime? modified}) async {
    if (path == null) {
      await _prefs.remove('glossaryFile');
      await _prefs.remove('glossaryFileTime');
    } else {
      await _prefs.setString('glossaryFile', path);
      if (modified != null) await _prefs.setString('glossaryFileTime', modified.toIso8601String());
    }
    notifyListeners();
  }

  /// 연결된 파일이 바뀌었으면 다시 읽어 그 파일 항목만 바꾼다. 읽었으면 항목 수, 아니면 null.
  Future<int?> reloadGlossaryFile({bool force = false}) async {
    final path = glossaryFile;
    if (path == null) return null;
    final got = await readFileWithTime(path);
    if (got == null) return null;
    final (bytes, time) = got;
    if (!force && _prefs.getString('glossaryFileTime') == time.toIso8601String()) return null;
    final name = path.split(RegExp(r'[\\/]')).last;
    final parsed = GlossaryTxt.parse(GlossaryTxt.decode(bytes), src: name);
    await saveGlossary(GlossaryTxt.merge(glossary, parsed.entries, replaceSrc: name));
    await _prefs.setString('glossaryFileTime', time.toIso8601String());
    return parsed.entries.length;
  }

  Future<void> saveGlossary(List<GlossaryEntry> list) async {
    glossary = list;
    translator.glossary = list;
    docTranslator.glossary = list;
    await _prefs.setString('glossary', GlossaryEntry.encodeAll(list));
    notifyListeners();
  }
}
