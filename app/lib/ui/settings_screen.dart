import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
import '../engines/local_llama.dart';
import '../speech/speech_types.dart';
import 'home.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final _url = TextEditingController();
  bool _urlLoaded = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_urlLoaded) {
      _url.text = AppScope.of(context).serverUrl;
      _urlLoaded = true;
    }
  }

  String? _health;
  bool _checking = false;

  @override
  void dispose() {
    _url.dispose();
    super.dispose();
  }

  Future<void> _check() async {
    final app = AppScope.of(context);
    setState(() => _checking = true);
    final err = await app.translator.engine.healthCheck();
    if (!mounted) return;
    setState(() {
      _checking = false;
      _health = err ?? '연결됨: ${app.translator.engine.name}';
    });
  }

  Widget _outputPicker(String title, String subtitle, OutputMode value, ValueChanged<OutputMode> onChanged) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        SegmentedButton<OutputMode>(
          showSelectedIcon: false,
          segments: [for (final m in OutputMode.values) ButtonSegment(value: m, label: Text(m.label))],
          selected: {value},
          onSelectionChanged: (s) => onChanged(s.first),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    return ListView(
      padding: const EdgeInsets.symmetric(vertical: 8),
      children: [
        const _Section('통역 출력'),
        _outputPicker('상대 말 → 한국어', '상대의 말을 나에게 어떻게 전할지', app.toMeOutput, (m) => app.update(toMeOutput: m)),
        _outputPicker('내 말 → 상대 언어', '내 말을 상대에게 어떻게 전할지', app.toPartnerOutput, (m) => app.update(toPartnerOutput: m)),
        const Divider(),
        const _Section('번역 엔진'),
        if (app.local.supported) ...[
          _ModelPicker(
            title: '통역에 쓸 모델',
            subtitle: '통역 탭 · 녹음 중 실시간 번역. 빨라야 하므로 1.8B 권장',
            value: app.local.model,
            onChanged: (m) => app.update(mtModel: m, engineKind: EngineKind.local),
          ),
          _ModelPicker(
            title: '번역에 쓸 모델',
            subtitle: '텍스트 · 문서 · 이미지 번역, 기록 번역. 품질이 중요하므로 7B 권장 (PC)',
            value: app.docLocal.model,
            onChanged: (m) => app.update(mtModelDoc: m, engineKind: EngineKind.local),
          ),
          if (defaultTargetPlatform == TargetPlatform.windows)
            FutureBuilder<String>(
              future: app.local.gpuName(),
              builder: (context, gpu) => SwitchListTile(
                title: const Text('GPU 사용'),
                subtitle: Text(switch (gpu.data) {
                  null => '그래픽 장치 확인 중',
                  '' => '쓸 수 있는 그래픽 장치가 없어 CPU 로 번역합니다',
                  final name => '$name · 번역이 이상하거나 더 느리면 끄세요',
                }),
                value: app.useGpu,
                onChanged: app.setUseGpu,
              ),
            ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Text('모델 받기 (고른 모델은 받아 두어야 씁니다)', style: Theme.of(context).textTheme.titleSmall),
          ),
          for (final m in GgufModel.translation) _LocalModelCard(key: ValueKey('card-${m.id}'), model: m),
        ],
        Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              OutlinedButton.icon(
                onPressed: _checking
                    ? null
                    : () async {
                        if (app.engineKind == EngineKind.llamaServer && _url.text.trim() != app.serverUrl) {
                          await app.update(serverUrl: _url.text.trim());
                        }
                        await _check();
                      },
                icon: const Icon(Icons.network_check),
                label: const Text('연결 확인'),
              ),
              const SizedBox(width: 12),
              if (_health != null) Expanded(child: Text(_health!)),
            ],
          ),
        ),
        ExpansionTile(
          title: const Text('개발자 옵션'),
          subtitle: const Text('보통은 필요 없음 (모의 엔진 · 외부 llama-server)'),
          initiallyExpanded: !app.local.supported || app.engineKind != EngineKind.local,
          children: [
            RadioGroup<EngineKind>(
              groupValue: app.engineKind,
              onChanged: (k) => app.update(engineKind: k),
              child: Column(
                children: [
                  for (final k in EngineKind.values)
                    if (k != EngineKind.local || app.local.supported)
                      RadioListTile<EngineKind>(value: k, title: Text(k.label)),
                ],
              ),
            ),
            if (app.engineKind == EngineKind.llamaServer)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: _url,
                      decoration: const InputDecoration(labelText: 'llama-server 주소', border: OutlineInputBorder()),
                      onSubmitted: (v) => app.update(serverUrl: v.trim()),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      '개발 PC: tools\\run-llama-server.ps1 실행 후 http://127.0.0.1:8080\n'
                      '안드로이드 에뮬레이터에서는 http://10.0.2.2:8080',
                    ),
                  ],
                ),
              ),
          ],
        ),
        const Divider(),
        const _Section('음성 인식'),
        if (!app.speech.supported)
          const ListTile(title: Text('이 기기에서는 음성 인식을 쓸 수 없습니다.'))
        else ...[
          for (final id in SttModelId.values) _SttModelCard(id),
          SwitchListTile(
            title: const Text('한국어는 Whisper 로 다시 인식'),
            subtitle: const Text('띄어쓰기 · 받아쓰기가 더 정확해집니다 (한국어 정밀 인식 모델이 있을 때). 조금 느려집니다.'),
            value: app.speech.koWhisper,
            onChanged: (v) => app.update(koWhisper: v),
          ),
        ],
        const Divider(),
        const _Section('AI 정리 (회의록 · 수업 노트)'),
        if (app.summaryLlm.supported)
          const _LocalModelCard(summary: true)
        else
          const ListTile(title: Text('이 기기에서는 AI 정리를 쓸 수 없습니다.')),
        const Divider(),
        const _Section('정보'),
        const ListTile(
          title: Text('한중 통번역 0.4.7'),
          subtitle: Text(
            '번역: Tencent Hy-MT3 · 음성 인식: SenseVoice / Whisper · 화자 구분: pyannote + 3D-Speaker · '
            '정리: Qwen3 · 모두 기기 안에서 처리',
          ),
        ),
      ],
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
    child: Text(
      title,
      style: TextStyle(color: Theme.of(context).colorScheme.primary, fontWeight: FontWeight.bold),
    ),
  );
}

/// 내장 엔진: 모델 받기 · 상태 · 폴더 열기.
class _LocalModelCard extends StatefulWidget {
  const _LocalModelCard({super.key, this.summary = false, this.model});

  /// 번역 모델 카드일 때 어떤 모델인지.
  final GgufModel? model;

  /// true 면 정리(Qwen3) 모델, 아니면 번역(Hy-MT3) 모델.
  final bool summary;

  @override
  State<_LocalModelCard> createState() => _LocalModelCardState();
}

class _LocalModelCardState extends State<_LocalModelCard> {
  String? _model;
  bool _loaded = false;
  bool _downloading = false;
  int _got = 0;
  int? _total;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_loaded) {
      _loaded = true;
      _refresh();
    }
  }

  Future<void> _refresh() async {
    final m = await _llm(context).findModel();
    if (mounted) setState(() => _model = m);
  }

  Future<void> _download() async {
    final local = _llm(context);
    setState(() {
      _downloading = true;
      _error = null;
      _got = 0;
      _total = null;
    });
    try {
      await local.download(
        onProgress: (g, t) {
          if (mounted) {
            setState(() {
              _got = g;
              _total = t;
            });
          }
        },
      );
    } catch (e) {
      _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() => _downloading = false);
    await _refresh();
  }

  LocalLlama _llm(BuildContext context) {
    final app = AppScope.of(context);
    return widget.summary ? app.summaryLlm : app.modelHandle(widget.model ?? app.local.model);
  }

  @override
  Widget build(BuildContext context) {
    final local = _llm(context);
    String mb(int b) => (b / 1048576).toStringAsFixed(0);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (!widget.summary) ...[
              Text(local.model.label, style: const TextStyle(fontWeight: FontWeight.w600)),
              Text(local.model.note, style: Theme.of(context).textTheme.bodySmall),
              const SizedBox(height: 4),
            ],
            Text(
              _model == null
                  ? (widget.summary
                        ? 'AI 정리 모델(Qwen3 1.7B)이 아직 없습니다 (약 1.1GB, 처음 한 번만 받음)'
                        : '아직 받지 않았습니다 (처음 한 번만 받음)')
                  : '받아 둠: ${_model!.split(RegExp(r'[\\/]')).last}',
            ),
            if (_downloading) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(value: _total == null ? null : _got / _total!),
              Text('${mb(_got)} / ${_total == null ? '?' : mb(_total!)} MB'),
            ],
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_model == null && !_downloading)
                  FilledButton.icon(onPressed: _download, icon: const Icon(Icons.download), label: const Text('모델 받기')),
                if (_downloading) OutlinedButton(onPressed: local.cancelDownload, child: const Text('취소')),
                if (local.canOpenModelDir)
                  OutlinedButton.icon(
                    onPressed: () async {
                      await local.openModelDir();
                      await _refresh();
                    },
                    icon: const Icon(Icons.folder_open),
                    label: const Text('모델 폴더 열기'),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              '중국에서 VPN 없이도 hf-mirror · ModelScope 로 받습니다.'
              '${local.canOpenModelDir ? ' 직접 받은 .gguf 파일을 모델 폴더에 넣어도 됩니다.' : ' 와이파이에서 받으세요.'}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// 음성 인식 모델 하나: 받기 · 진행 · 지우기.
class _SttModelCard extends StatefulWidget {
  const _SttModelCard(this.id);
  final SttModelId id;

  @override
  State<_SttModelCard> createState() => _SttModelCardState();
}

class _SttModelCardState extends State<_SttModelCard> {
  bool? _installed;
  bool _downloading = false;
  String _label = '';
  int _got = 0;
  int? _total;
  String? _error;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_installed == null) _refresh();
  }

  Future<void> _refresh() async {
    final ok = await AppScope.of(context).speech.installed(widget.id);
    if (mounted) setState(() => _installed = ok);
  }

  Future<void> _download() async {
    final speech = AppScope.of(context).speech;
    setState(() {
      _downloading = true;
      _error = null;
      _got = 0;
      _total = null;
    });
    try {
      await speech.download(
        widget.id,
        onProgress: (label, g, t) {
          if (mounted) {
            setState(() {
              _label = label;
              _got = g;
              _total = t;
            });
          }
        },
      );
      await speech.stop(); // 새 모델로 다시 불러오게
    } catch (e) {
      _error = '$e'.replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() => _downloading = false);
    await _refresh();
  }

  Future<void> _remove() async {
    await AppScope.of(context).speech.remove(widget.id);
    await _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final speech = AppScope.of(context).speech;
    final id = widget.id;
    String mb(int b) => (b / 1048576).toStringAsFixed(0);
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  _installed == true ? Icons.check_circle : Icons.download_for_offline_outlined,
                  color: _installed == true ? Colors.green : null,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(id.title, style: const TextStyle(fontWeight: FontWeight.w600)),
                ),
                if (_installed == false && !_downloading)
                  TextButton(onPressed: _download, child: Text('받기 (${id.size})')),
                if (_downloading) TextButton(onPressed: speech.cancelDownload, child: const Text('취소')),
                if (_installed == true && !_downloading)
                  IconButton(tooltip: '지우기', icon: const Icon(Icons.delete_outline), onPressed: _remove),
              ],
            ),
            Text(switch (id) {
              SttModelId.senseVoice => '필수. 한국어 · 중국어 · 영어를 알아듣고 어떤 언어인지 판별합니다.',
              SttModelId.whisperKo => '선택. 한국어 받아쓰기 품질을 높입니다.',
              SttModelId.diarization => '선택. 회의 녹음에서 누가 말했는지 나눕니다.',
            }, style: Theme.of(context).textTheme.bodySmall),
            if (_downloading) ...[
              const SizedBox(height: 6),
              LinearProgressIndicator(value: _total == null || _total == 0 ? null : _got / _total!),
              Text(
                '$_label  ${mb(_got)} / ${_total == null ? '?' : mb(_total!)} MB',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (_error != null) Text(_error!, style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ],
        ),
      ),
    );
  }
}

/// 통역용 / 번역용 모델 고르기.
class _ModelPicker extends StatelessWidget {
  const _ModelPicker({required this.title, required this.subtitle, required this.value, required this.onChanged});
  final String title;
  final String subtitle;
  final GgufModel value;
  final ValueChanged<GgufModel> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleSmall),
        Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        Wrap(
          spacing: 8,
          children: [
            for (final m in GgufModel.translation)
              ChoiceChip(
                label: Text(m.label),
                selected: value.id == m.id,
                showCheckmark: false,
                onSelected: (_) => onChanged(m),
              ),
          ],
        ),
      ],
    ),
  );
}
