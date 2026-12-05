import 'package:material_ui/material_ui.dart';

import '../core/settings.dart';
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
        RadioGroup<EngineKind>(
          groupValue: app.engineKind,
          onChanged: (k) => app.update(engineKind: k),
          child: Column(
            children: [for (final k in EngineKind.values) RadioListTile<EngineKind>(value: k, title: Text(k.label))],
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
        const Divider(),
        const _Section('정보'),
        const ListTile(
          title: Text('한중 통번역 0.1.0 (MVP)'),
          subtitle: Text('번역: Tencent Hy-MT3 · 음성 인식: SenseVoice / Whisper (예정) · 모두 기기 안에서 처리'),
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
