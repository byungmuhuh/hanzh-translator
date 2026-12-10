import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../records/pipeline.dart';
import '../records/record_model.dart';
import '../speech/speech_types.dart';
import 'home.dart';
import 'record_detail_screen.dart';
import 'recording_screen.dart';

/// 회의 기록 · 수업 정리 · 저장한 통역 대화 목록.
/// 가져올 수 있는 녹음 파일 형식 (WAV 외에는 기기 내장 디코더로 푼다).
const audioExts = ['wav', 'mp3', 'm4a', 'aac', 'mp4', 'flac', 'wma', 'ogg', 'opus', 'amr', '3gp'];

class RecordsScreen extends StatefulWidget {
  const RecordsScreen({super.key});

  @override
  State<RecordsScreen> createState() => _RecordsScreenState();
}

class _RecordsScreenState extends State<RecordsScreen> {
  List<RecordSession>? _items;
  ValueNotifier<int>? _changed;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final app = AppScope.of(context);
    if (_changed != app.recordsChanged) {
      _changed?.removeListener(_load);
      _changed = app.recordsChanged..addListener(_load);
      _load();
    }
  }

  @override
  void dispose() {
    _changed?.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    List<RecordSession> list;
    try {
      list = await AppScope.of(context).records.list();
    } catch (_) {
      list = [];
    }
    if (mounted) setState(() => _items = list);
  }

  Future<void> _new(RecordKind kind) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecordingScreen(kind: kind)));
  }

  Future<void> _open(RecordSession r) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => RecordDetailScreen(record: r)));
  }

  /// 녹음 파일(WAV·mp3·m4a 등)을 가져와 받아쓰기 → 화자 구분 → 번역.
  Future<void> _import() async {
    final app = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    if (!await app.speech.installed(SttModelId.senseVoice)) {
      messenger.showSnackBar(const SnackBar(content: Text('음성 인식 모델이 없습니다. 설정 → 음성 인식에서 먼저 받으세요.')));
      return;
    }
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: audioExts);
    if (files.isEmpty || !mounted) return;
    final f = files.first;
    final kind = await showDialog<RecordKind>(
      context: context,
      builder: (c) => SimpleDialog(
        title: Text('${f.name} 를 어떤 기록으로?'),
        children: [
          for (final k in [RecordKind.meeting, RecordKind.lecture])
            SimpleDialogOption(onPressed: () => Navigator.pop(c, k), child: Text(k.label)),
        ],
      ),
    );
    if (kind == null || !mounted) return;

    final status = ValueNotifier<(String, double?)>(('파일 읽는 중…', null));
    var cancelled = false;
    final nav = Navigator.of(context);
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (c) => PopScope(
        canPop: false,
        child: AlertDialog(
          title: const Text('녹음 파일 처리 중'),
          content: ValueListenableBuilder(
            valueListenable: status,
            builder: (_, s, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(s.$1),
                const SizedBox(height: 12),
                LinearProgressIndicator(value: s.$2),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                cancelled = true;
                status.value = ('멈추는 중…', null);
              },
              child: const Text('그만'),
            ),
          ],
        ),
      ),
    );
    final now = DateTime.now();
    final r = RecordSession(
      id: 'r${now.millisecondsSinceEpoch}',
      title: f.name.replaceAll(RegExp(r'\.[A-Za-z0-9]+$'), ''),
      kind: kind,
      createdAt: now,
      hasAudio: true,
    );
    try {
      final samples = await app.records.importAudio(r.id, await f.readAsBytes(), name: f.name);
      r.duration = samples.length / 16000;
      status.value = ('받아쓰는 중…', 0);
      final segs = await app.speech.transcribe(
        samples,
        onProgress: (d, t) => status.value = ('받아쓰는 중… $d / $t 문장', t == 0 ? null : d / t),
      );
      r.segments.addAll([for (final s in segs) Segment(start: s.start, end: s.end, lang: s.lang, text: s.text)]);
      if (!cancelled && kind == RecordKind.meeting) {
        status.value = ('화자 구분 중…', null);
        await diarizeInto(app.speech, r, samples);
      }
      await app.records.save(r);
      if (!cancelled) {
        await translateSegments(
          app.docTranslator,
          r,
          cancelled: () => cancelled,
          onProgress: (d, t) => status.value = ('한국어로 번역 중… $d / $t', t == 0 ? null : d / t),
        );
      }
      await app.records.save(r);
      app.recordsChanged.value++;
      nav.pop();
      if (mounted) await _open(r);
    } catch (e) {
      nav.pop();
      if (r.segments.isNotEmpty) {
        await app.records.save(r);
        app.recordsChanged.value++;
      } else {
        await app.records.delete(r.id);
      }
      messenger.showSnackBar(SnackBar(content: Text('처리 실패: ${'$e'.replaceFirst('Exception: ', '')}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final items = _items;
    final supported = app.records.supported && app.speech.supported;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: Text('회의 기록 · 수업 정리', style: Theme.of(context).textTheme.titleLarge),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: supported ? () => _new(RecordKind.meeting) : null,
                icon: const Icon(Icons.groups),
                label: const Text('회의 녹음'),
              ),
              FilledButton.tonalIcon(
                onPressed: supported ? () => _new(RecordKind.lecture) : null,
                icon: const Icon(Icons.school),
                label: const Text('수업 녹음'),
              ),
              OutlinedButton.icon(
                onPressed: supported ? _import : null,
                icon: const Icon(Icons.upload_file),
                label: const Text('녹음 파일 가져오기'),
              ),
            ],
          ),
        ),
        if (!supported) const Padding(padding: EdgeInsets.all(16), child: Text('이 기기에서는 녹음 · 음성 인식을 쓸 수 없습니다.')),
        const SizedBox(height: 8),
        const Divider(height: 1),
        Expanded(
          child: items == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
              ? Padding(
                  padding: const EdgeInsets.all(24),
                  child: Center(
                    child: Text(
                      '아직 기록이 없습니다.\n녹음하면 받아쓰기 · 한국어 번역 · AI 정리까지 이어서 할 수 있습니다.',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: Theme.of(context).hintColor),
                    ),
                  ),
                )
              : ListView.separated(
                  itemCount: items.length,
                  separatorBuilder: (_, _) => const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final r = items[i];
                    final d = r.createdAt;
                    return ListTile(
                      leading: Icon(switch (r.kind) {
                        RecordKind.meeting => Icons.groups,
                        RecordKind.lecture => Icons.school,
                        RecordKind.conversation => Icons.record_voice_over,
                      }),
                      title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(
                        '${r.kind.label} · ${d.year}.${d.month}.${d.day} ${d.hour}:${d.minute.toString().padLeft(2, '0')}'
                        ' · ${fmtTime(r.duration)} · ${r.segments.length}문장${r.summary.isEmpty ? '' : ' · 정리됨'}',
                      ),
                      onTap: () => _open(r),
                    );
                  },
                ),
        ),
      ],
    );
  }
}
