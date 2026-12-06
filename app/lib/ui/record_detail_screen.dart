import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import '../core/settings.dart';
import '../records/export.dart';
import '../records/pipeline.dart';
import '../records/record_model.dart';
import '../records/summarizer.dart';
import 'home.dart';

/// 기록 한 건: 녹취록(듣기 · 고치기 · 화자 이름) / AI 정리 / 내보내기.
class RecordDetailScreen extends StatefulWidget {
  const RecordDetailScreen({super.key, required this.record});
  final RecordSession record;

  @override
  State<RecordDetailScreen> createState() => _RecordDetailScreenState();
}

class _RecordDetailScreenState extends State<RecordDetailScreen> {
  RecordSession get r => widget.record;
  late AppState _app;
  AudioPlayer? _player;
  String? _audio;
  Duration _pos = Duration.zero;
  Duration _len = Duration.zero;
  bool _playing = false;
  final _subs = <StreamSubscription<Object?>>[];
  bool _inited = false;
  String? _busy;
  bool _cancel = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _app = AppScope.of(context);
    if (!_inited) {
      _inited = true;
      _initAudio();
    }
  }

  Future<void> _initAudio() async {
    if (!r.hasAudio) return;
    final path = await _app.records.audioPath(r.id);
    if (path == null || !mounted) return;
    try {
      final p = AudioPlayer();
      _subs
        ..add(p.onPositionChanged.listen((d) => mounted ? setState(() => _pos = d) : null))
        ..add(p.onDurationChanged.listen((d) => mounted ? setState(() => _len = d) : null))
        ..add(
          p.onPlayerStateChanged.listen((s) => mounted ? setState(() => _playing = s == PlayerState.playing) : null),
        );
      await p.setSource(DeviceFileSource(path));
      setState(() {
        _player = p;
        _audio = path;
      });
    } catch (_) {
      // 재생을 못 해도 녹취록은 볼 수 있다.
    }
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    _player?.dispose();
    super.dispose();
  }

  void _snack(String m) {
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));
  }

  Future<void> _save() async {
    await _app.records.save(r);
    _app.recordsChanged.value++;
    if (mounted) setState(() {});
  }

  Future<String?> _ask(String title, String initial, {int lines = 1, String? hint}) async {
    final c = TextEditingController(text: initial);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 520,
          child: TextField(
            controller: c,
            autofocus: true,
            minLines: lines,
            maxLines: lines == 1 ? 1 : lines + 6,
            decoration: InputDecoration(border: const OutlineInputBorder(), hintText: hint),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('확인')),
        ],
      ),
    );
    c.dispose();
    return v;
  }

  Future<void> _seek(double sec) async {
    final p = _player;
    if (p == null) return;
    await p.seek(Duration(milliseconds: (sec * 1000).round()));
    await p.resume();
  }

  // ───────── 정보 · 화자 ─────────

  Future<void> _editInfo() async {
    final title = TextEditingController(text: r.title);
    final place = TextEditingController(text: r.place);
    final att = TextEditingController(text: r.attendees);
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('기록 정보'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: title,
                decoration: const InputDecoration(labelText: '제목'),
              ),
              TextField(
                controller: place,
                decoration: const InputDecoration(labelText: '장소'),
              ),
              TextField(
                controller: att,
                decoration: const InputDecoration(labelText: '참석자 (쉼표로 구분)'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('저장')),
        ],
      ),
    );
    if (ok == true) {
      r.title = title.text.trim().isEmpty ? r.title : title.text.trim();
      r.place = place.text.trim();
      r.attendees = att.text.trim();
      await _save();
    }
    title.dispose();
    place.dispose();
    att.dispose();
  }

  Future<void> _renameSpeaker(int s) async {
    final v = await _ask('화자 이름 (${r.speakerName(s)})', r.speakerNames[s] ?? '', hint: '예: 왕 부장');
    if (v == null) return;
    if (v.trim().isEmpty) {
      r.speakerNames.remove(s);
    } else {
      r.speakerNames[s] = v.trim();
    }
    await _save();
  }

  // ───────── 문장 고치기 ─────────

  Future<void> _segmentMenu(Segment s) async {
    final speakers = {for (final x in r.segments) x.speaker}..remove(-1);
    final act = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
        child: Wrap(
          children: [
            if (_player != null)
              ListTile(
                leading: const Icon(Icons.play_arrow),
                title: const Text('여기부터 듣기'),
                onTap: () => Navigator.pop(c, 'play'),
              ),
            ListTile(
              leading: const Icon(Icons.edit),
              title: const Text('원문 고치기'),
              onTap: () => Navigator.pop(c, 'text'),
            ),
            if (s.lang != Lang.ko) ...[
              ListTile(
                leading: const Icon(Icons.edit_note),
                title: const Text('번역 고치기'),
                onTap: () => Navigator.pop(c, 'tr'),
              ),
              ListTile(
                leading: const Icon(Icons.refresh),
                title: const Text('다시 번역'),
                onTap: () => Navigator.pop(c, 'retr'),
              ),
            ],
            ListTile(
              leading: const Icon(Icons.language),
              title: const Text('언어 바꾸기'),
              onTap: () => Navigator.pop(c, 'lang'),
            ),
            if (speakers.isNotEmpty)
              ListTile(
                leading: const Icon(Icons.person),
                title: const Text('화자 바꾸기'),
                onTap: () => Navigator.pop(c, 'spk'),
              ),
            ListTile(leading: const Icon(Icons.copy), title: const Text('복사'), onTap: () => Navigator.pop(c, 'copy')),
            ListTile(
              leading: const Icon(Icons.delete_outline),
              title: const Text('이 문장 지우기'),
              onTap: () => Navigator.pop(c, 'del'),
            ),
          ],
        ),
      ),
    );
    if (!mounted || act == null) return;
    switch (act) {
      case 'play':
        await _seek(s.start);
      case 'text':
        final v = await _ask('원문 고치기', s.text, lines: 3);
        if (v == null || v.trim().isEmpty) return;
        s.text = v.trim();
        await _save();
        if (s.lang != Lang.ko) await _retranslate(s);
      case 'tr':
        final v = await _ask('번역 고치기', s.translation, lines: 3);
        if (v == null) return;
        s.translation = v.trim();
        await _save();
      case 'retr':
        await _retranslate(s);
      case 'lang':
        final l = await showDialog<Lang>(
          context: context,
          builder: (c) => SimpleDialog(
            title: const Text('이 문장의 언어'),
            children: [
              for (final l in Lang.values)
                SimpleDialogOption(onPressed: () => Navigator.pop(c, l), child: Text(l.koName)),
            ],
          ),
        );
        if (l == null || l == s.lang) return;
        s.lang = l;
        s.translation = '';
        await _save();
        if (l != Lang.ko) await _retranslate(s);
      case 'spk':
        final all = [...speakers, speakers.isEmpty ? 0 : (speakers.reduce((a, b) => a > b ? a : b) + 1)]..sort();
        if (!mounted) return;
        final p = await showDialog<int>(
          context: context,
          builder: (c) => SimpleDialog(
            title: const Text('누가 한 말인가요?'),
            children: [
              for (final x in all)
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(c, x),
                  child: Text(speakers.contains(x) ? r.speakerName(x) : '새 화자 (${r.speakerName(x)})'),
                ),
            ],
          ),
        );
        if (p == null) return;
        s.speaker = p;
        await _save();
      case 'copy':
        await Clipboard.setData(ClipboardData(text: s.translation.isEmpty ? s.text : '${s.text}\n${s.translation}'));
        _snack('복사했습니다');
      case 'del':
        r.segments.remove(s);
        await _save();
    }
  }

  Future<void> _retranslate(Segment s) async {
    setState(() => _busy = '번역 중…');
    try {
      await translateOne(_app.docTranslator, r, s);
      await _save();
    } catch (e) {
      _snack('번역 실패: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _translateAll() async {
    setState(() {
      _busy = '번역 준비 중…';
      _cancel = false;
    });
    try {
      await translateSegments(
        _app.docTranslator,
        r,
        onlyMissing: false,
        cancelled: () => _cancel,
        onProgress: (d, t) {
          if (mounted) setState(() => _busy = '한국어로 번역 중… $d / $t');
        },
      );
      await _save();
    } catch (e) {
      _snack('번역 실패: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  // ───────── AI 정리 ─────────

  Future<void> _summarize() async {
    final llm = _app.summaryLlm;
    if (!llm.supported) {
      _snack('이 기기에서는 AI 정리를 쓸 수 없습니다.');
      return;
    }
    if (await llm.findModel() == null) {
      _snack('정리 모델(Qwen3)이 없습니다. 설정 → AI 정리 모델에서 먼저 받으세요.');
      return;
    }
    if (!mounted) return;
    final t = await showDialog<SummaryTemplate>(
      context: context,
      builder: (c) => SimpleDialog(
        title: const Text('어떤 양식으로 정리할까요?'),
        children: [
          for (final t in SummaryTemplate.values)
            SimpleDialogOption(onPressed: () => Navigator.pop(c, t), child: Text(t.label)),
        ],
      ),
    );
    if (t == null) return;
    var custom = '';
    if (t == SummaryTemplate.custom) {
      final v = await _ask('정리 지시', '', lines: 3, hint: '예: 가격 · 납기 관련 내용만 표로 정리해줘');
      if (v == null || v.trim().isEmpty) return;
      custom = v.trim();
    }
    if (r.segments.any((s) => s.lang != Lang.ko && s.translation.isEmpty)) {
      await _translateAll();
    }
    setState(() => _busy = '정리 모델 준비 중…');
    try {
      final out = await Summarizer(llm).summarize(
        r,
        t,
        custom: custom,
        onStatus: (s) {
          if (mounted) setState(() => _busy = s);
        },
      );
      r.summary = out;
      await _save();
    } catch (e) {
      _snack('정리 실패: ${'$e'.replaceFirst('Exception: ', '')}');
    } finally {
      // 번역 엔진과 메모리를 나눠 쓰므로 정리가 끝나면 내린다.
      await llm.stop();
      if (mounted) setState(() => _busy = null);
    }
  }

  // ───────── 내보내기 · 지우기 ─────────

  Future<void> _export() async {
    var format = ExportFormat.docx;
    var view = r.segments.every((s) => s.lang == Lang.ko) ? ExportView.original : ExportView.bilingual;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: const Text('내보내기'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('형식'),
              Wrap(
                spacing: 6,
                children: [
                  for (final f in ExportFormat.values)
                    ChoiceChip(
                      label: Text(f.label),
                      selected: format == f,
                      showCheckmark: false,
                      onSelected: (_) => set(() => format = f),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              const Text('녹취록 내용'),
              Wrap(
                spacing: 6,
                children: [
                  for (final v in ExportView.values)
                    ChoiceChip(
                      label: Text(v.label),
                      selected: view == v,
                      showCheckmark: false,
                      onSelected: (_) => set(() => view = v),
                    ),
                ],
              ),
            ],
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('저장')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    setState(() => _busy = '문서 만드는 중…');
    try {
      final bytes = await exportRecord(r, format, view);
      final name = '${r.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')}.${format.ext}';
      final uri = await FilePicker.saveFile(fileName: name, bytes: bytes);
      if (uri != null) _snack('저장했습니다: ${uri.scheme == 'file' ? uri.toFilePath() : name}');
    } catch (e) {
      _snack('내보내기 실패: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _delete() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('이 기록을 지울까요?'),
        content: const Text('녹음 파일과 녹취록, 정리본이 모두 지워집니다.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('지우기')),
        ],
      ),
    );
    if (ok != true) return;
    await _player?.stop();
    await _app.records.delete(r.id);
    _app.recordsChanged.value++;
    if (mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final speakers = {for (final s in r.segments) s.speaker}..remove(-1);
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          actions: [
            IconButton(tooltip: '정보 수정', icon: const Icon(Icons.edit), onPressed: _busy == null ? _editInfo : null),
            IconButton(
              tooltip: '내보내기 (Word · PDF)',
              icon: const Icon(Icons.ios_share),
              onPressed: _busy == null ? _export : null,
            ),
            PopupMenuButton<String>(
              onSelected: (v) => switch (v) {
                'tr' => _translateAll(),
                'del' => _delete(),
                _ => null,
              },
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'tr', child: Text('전체 다시 번역')),
                PopupMenuItem(value: 'del', child: Text('기록 지우기')),
              ],
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: '녹취록'),
              Tab(text: 'AI 정리'),
            ],
          ),
        ),
        body: Column(
          children: [
            if (_busy != null)
              Container(
                color: cs.secondaryContainer,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                child: Row(
                  children: [
                    const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 10),
                    Expanded(child: Text(_busy!)),
                    if (_busy!.contains('번역 중')) TextButton(onPressed: () => _cancel = true, child: const Text('그만')),
                  ],
                ),
              ),
            if (_audio != null) _playerBar(cs),
            if (speakers.isNotEmpty)
              SizedBox(
                height: 48,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  children: [
                    for (final s in speakers.toList()..sort())
                      Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ActionChip(
                          avatar: CircleAvatar(backgroundColor: _speakerColor(s), radius: 8),
                          label: Text(r.speakerName(s)),
                          tooltip: '이름 바꾸기',
                          onPressed: () => _renameSpeaker(s),
                        ),
                      ),
                  ],
                ),
              ),
            Expanded(child: TabBarView(children: [_transcript(cs), _summaryTab()])),
          ],
        ),
      ),
    );
  }

  static const _palette = [
    Color(0xFF1E88E5),
    Color(0xFFE53935),
    Color(0xFF43A047),
    Color(0xFFFB8C00),
    Color(0xFF8E24AA),
    Color(0xFF00897B),
    Color(0xFF6D4C41),
    Color(0xFF3949AB),
  ];
  static Color _speakerColor(int s) => _palette[s % _palette.length];

  Widget _playerBar(ColorScheme cs) {
    final max = _len.inMilliseconds > 0 ? _len.inMilliseconds.toDouble() : 1.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(
        children: [
          IconButton(
            icon: Icon(_playing ? Icons.pause : Icons.play_arrow),
            onPressed: () => _playing ? _player?.pause() : _player?.resume(),
          ),
          Text(fmtTime(_pos.inMilliseconds / 1000)),
          Expanded(
            child: Slider(
              value: _pos.inMilliseconds.clamp(0, max).toDouble(),
              max: max,
              onChanged: (v) => _player?.seek(Duration(milliseconds: v.round())),
            ),
          ),
          Text(fmtTime(_len.inMilliseconds / 1000)),
        ],
      ),
    );
  }

  Widget _transcript(ColorScheme cs) {
    if (r.segments.isEmpty) {
      return const Center(child: Text('받아쓴 문장이 없습니다.'));
    }
    final now = _pos.inMilliseconds / 1000;
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(8, 4, 8, 24),
      itemCount: r.segments.length,
      itemBuilder: (_, i) {
        final s = r.segments[i];
        final active = _playing && now >= s.start && now < s.end + 0.3;
        return InkWell(
          onTap: _player == null ? () => _segmentMenu(s) : () => _seek(s.start),
          onLongPress: () => _segmentMenu(s),
          child: Container(
            color: active ? cs.primaryContainer.withValues(alpha: 0.5) : null,
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 56, child: Text(fmtTime(s.start), style: Theme.of(context).textTheme.labelSmall)),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [if (s.speaker >= 0) r.speakerName(s.speaker), s.lang.koName].join(' · '),
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: s.speaker >= 0 ? _speakerColor(s.speaker) : cs.onSurfaceVariant,
                        ),
                      ),
                      Text(s.text, style: const TextStyle(fontSize: 16)),
                      if (s.lang != Lang.ko && s.translation.isNotEmpty && r.kind != RecordKind.conversation ||
                          r.kind == RecordKind.conversation && s.translation.isNotEmpty)
                        Text(
                          s.translation,
                          style: TextStyle(fontSize: 16, color: cs.primary, fontWeight: FontWeight.w600),
                        ),
                    ],
                  ),
                ),
                IconButton(
                  visualDensity: VisualDensity.compact,
                  icon: const Icon(Icons.more_vert, size: 18),
                  onPressed: () => _segmentMenu(s),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _summaryTab() {
    final info = [
      '${r.kind.label} · ${fmtTime(r.duration)} · ${r.segments.length}문장',
      if (r.place.isNotEmpty) '장소: ${r.place}',
      if (r.attendees.isNotEmpty) '참석자: ${r.attendees}',
    ];
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(info.join('\n'), style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: _busy == null && r.segments.isNotEmpty ? _summarize : null,
              icon: const Icon(Icons.auto_awesome),
              label: Text(r.summary.isEmpty ? 'AI 정리 만들기' : '다시 정리'),
            ),
            if (r.summary.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () async {
                  final v = await _ask('정리본 고치기', r.summary, lines: 12);
                  if (v == null) return;
                  r.summary = v;
                  await _save();
                },
                icon: const Icon(Icons.edit),
                label: const Text('고치기'),
              ),
            if (r.summary.isNotEmpty)
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: r.summary));
                  _snack('복사했습니다');
                },
                icon: const Icon(Icons.copy),
                label: const Text('복사'),
              ),
          ],
        ),
        const SizedBox(height: 16),
        if (r.summary.isEmpty)
          Text(
            '기기 안의 AI(Qwen3)가 녹취록을 읽고 ${r.kind == RecordKind.lecture ? '수업 노트(핵심 개념 · 용어 · 복습 질문)' : '회의록(안건 · 결정사항 · 할 일)'}를 만듭니다.\n'
            '처음에는 설정에서 정리 모델을 받아야 합니다. 1시간 녹음은 PC 에서 수 분, 휴대폰에서는 더 걸립니다.',
            style: TextStyle(color: Theme.of(context).hintColor),
          )
        else
          _MarkdownView(r.summary),
      ],
    );
  }
}

/// 정리본에 나오는 간단한 마크다운(제목 · 목록 · 표 · 굵게)만 보기 좋게 그린다.
class _MarkdownView extends StatelessWidget {
  const _MarkdownView(this.md);
  final String md;

  @override
  Widget build(BuildContext context) {
    final tt = Theme.of(context).textTheme;
    final out = <Widget>[];
    final table = <List<String>>[];

    void flushTable() {
      if (table.isEmpty) return;
      final cols = table.map((r) => r.length).reduce((a, b) => a > b ? a : b);
      out.add(
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Table(
              border: TableBorder.all(color: Theme.of(context).dividerColor),
              defaultColumnWidth: const IntrinsicColumnWidth(),
              children: [
                for (var i = 0; i < table.length; i++)
                  TableRow(
                    decoration: i == 0
                        ? BoxDecoration(color: Theme.of(context).colorScheme.surfaceContainerHighest)
                        : null,
                    children: [
                      for (var c = 0; c < cols; c++)
                        Padding(
                          padding: const EdgeInsets.all(6),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 260),
                            child: Text(
                              c < table[i].length ? table[i][c] : '',
                              style: i == 0 ? const TextStyle(fontWeight: FontWeight.bold) : null,
                            ),
                          ),
                        ),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
      table.clear();
    }

    Widget rich(String s, TextStyle? style) {
      final spans = <TextSpan>[];
      final parts = s.split('**');
      for (var i = 0; i < parts.length; i++) {
        spans.add(
          TextSpan(
            text: parts[i],
            style: i.isOdd ? const TextStyle(fontWeight: FontWeight.bold) : null,
          ),
        );
      }
      return SelectableText.rich(TextSpan(style: style, children: spans));
    }

    for (final raw in md.split('\n')) {
      final line = raw.trimRight();
      final t = line.trim();
      if (t.startsWith('|')) {
        final cells = t
            .substring(1, t.endsWith('|') ? t.length - 1 : t.length)
            .split('|')
            .map((c) => c.trim())
            .toList();
        if (cells.every((c) => RegExp(r'^:?-{2,}:?$').hasMatch(c))) continue;
        table.add(cells);
        continue;
      }
      flushTable();
      if (t.isEmpty) {
        out.add(const SizedBox(height: 6));
      } else if (t.startsWith('#')) {
        final level = RegExp(r'^#+').firstMatch(t)!.group(0)!.length;
        out.add(
          Padding(
            padding: const EdgeInsets.only(top: 8, bottom: 2),
            child: rich(t.replaceFirst(RegExp(r'^#+\s*'), ''), level <= 2 ? tt.titleMedium : tt.titleSmall),
          ),
        );
      } else if (RegExp(r'^[-*]\s+').hasMatch(t)) {
        final indent = (line.length - line.trimLeft().length) ~/ 2;
        out.add(
          Padding(
            padding: EdgeInsets.only(left: 8.0 + indent * 16, bottom: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('•  '),
                Expanded(child: rich(t.replaceFirst(RegExp(r'^[-*]\s+'), ''), tt.bodyMedium)),
              ],
            ),
          ),
        );
      } else {
        out.add(Padding(padding: const EdgeInsets.only(bottom: 2), child: rich(t, tt.bodyMedium)));
      }
    }
    flushTable();
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: out);
  }
}
