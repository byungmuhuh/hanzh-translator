import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/glossary.dart';
import '../core/glossary_txt.dart';
import '../core/lang.dart';
import 'home.dart';

/// 커스텀 단어장: 자주 쓰는 단어·문장과 번역어(뜻)를 등록하면 통역·번역 때 우선 반영한다.
class GlossaryScreen extends StatefulWidget {
  const GlossaryScreen({super.key});

  @override
  State<GlossaryScreen> createState() => _GlossaryScreenState();
}

class _GlossaryScreenState extends State<GlossaryScreen> {
  String _query = '';
  bool _dragging = false;

  static bool get _canLink => !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m)));

  // ───────── TXT 불러오기 · 저장 ─────────

  Future<void> _pickTxt() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['txt', 'csv', 'tsv']);
    if (files.isEmpty) return;
    final f = files.first;
    await _importBytes(f.name, await f.readAsBytes(), f.path);
  }

  Future<void> _onDrop(DropDoneDetails d) async {
    setState(() => _dragging = false);
    for (final f in d.files) {
      final ext = f.name.split('.').last.toLowerCase();
      if (!['txt', 'csv', 'tsv'].contains(ext)) {
        _snack('단어장은 .txt / .csv 파일만 됩니다: ${f.name}');
        continue;
      }
      await _importBytes(f.name, await f.readAsBytes(), f.path);
    }
  }

  Future<void> _importBytes(String name, Uint8List bytes, String? path) async {
    final app = AppScope.of(context);
    final text = GlossaryTxt.decode(bytes);
    if (GlossaryTxt.looksMisencoded(text)) {
      await _info(
        '글자가 깨져서 읽을 수 없습니다',
        '파일을 UTF-8 로 저장해 주세요.\n'
            '• 메모장: 파일 → 다른 이름으로 저장 → 인코딩 "UTF-8"\n'
            '• 엑셀: 다른 이름으로 저장 → "CSV UTF-8(쉼표로 분리)"',
      );
      return;
    }
    final parsed = GlossaryTxt.parse(text, src: name);
    if (!mounted) return;
    if (parsed.entries.isEmpty) {
      await _info(
        '단어를 찾지 못했습니다',
        '한 줄에 하나씩 "원문 = 번역" 형식으로 적어 주세요. 예) 품질검사 = 质检\n\n${parsed.skipped.take(8).join('\n')}',
      );
      return;
    }
    var replaceAll = false;
    var link = _canLink && path != null;
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => StatefulBuilder(
        builder: (c, set) => AlertDialog(
          title: Text('$name 에서 ${parsed.entries.length}개를 읽었습니다'),
          content: SizedBox(
            width: 520,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final e in parsed.entries.take(5))
                  Text('${e.source} → ${e.target}', maxLines: 1, overflow: TextOverflow.ellipsis),
                if (parsed.entries.length > 5) Text('… 외 ${parsed.entries.length - 5}개'),
                if (parsed.skipped.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    '읽지 못한 줄 ${parsed.skipped.length}개:\n${parsed.skipped.take(4).join('\n')}',
                    style: TextStyle(color: Theme.of(c).colorScheme.error, fontSize: 12),
                  ),
                ],
                const SizedBox(height: 8),
                RadioGroup<bool>(
                  groupValue: replaceAll,
                  onChanged: (v) => set(() => replaceAll = v ?? false),
                  child: const Column(
                    children: [
                      RadioListTile(value: false, title: Text('지금 단어장에 합치기 (같은 단어는 새 번역으로)')),
                      RadioListTile(value: true, title: Text('지금 단어장을 지우고 이 파일로 바꾸기')),
                    ],
                  ),
                ),
                if (_canLink && path != null)
                  CheckboxListTile(
                    value: link,
                    onChanged: (v) => set(() => link = v ?? false),
                    title: const Text('이 파일을 연결해 두기'),
                    subtitle: const Text('파일을 고치면 앱을 켤 때 자동으로 다시 읽습니다 (공유 폴더에 두면 여러 PC 가 같은 단어장)'),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('취소')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('가져오기')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    final merged = replaceAll ? parsed.entries : GlossaryTxt.merge(app.glossary, parsed.entries, replaceSrc: name);
    await app.saveGlossary(merged);
    if (link && path != null) {
      await app.linkGlossaryFile(path);
      await app.reloadGlossaryFile(force: true); // 수정 시각 기록
    }
    _snack('단어장에 ${parsed.entries.length}개를 넣었습니다. 지금 모두 ${merged.length}개.');
  }

  Future<void> _info(String title, String body) => showDialog<void>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: SingleChildScrollView(child: Text(body)),
      actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('확인'))],
    ),
  );

  Future<void> _saveTxt({bool sample = false}) async {
    final app = AppScope.of(context);
    final bytes = sample ? GlossaryTxt.sample() : GlossaryTxt.encode(app.glossary);
    final uri = await FilePicker.saveFile(fileName: sample ? '단어장_예시.txt' : '단어장.txt', bytes: bytes);
    if (uri != null && mounted) _snack('저장했습니다: ${uri.scheme == 'file' ? uri.toFilePath() : uri}');
  }

  Future<void> _reloadLinked() async {
    final n = await AppScope.of(context).reloadGlossaryFile(force: true);
    if (mounted) _snack(n == null ? '연결된 파일을 찾을 수 없습니다.' : '다시 읽었습니다: $n개');
  }

  Future<void> _edit([GlossaryEntry? e]) async {
    final app = AppScope.of(context);
    final result = await showDialog<GlossaryEntry>(
      context: context,
      builder: (_) => _EntryDialog(entry: e),
    );
    if (result == null) return;
    final list = [...app.glossary];
    final i = list.indexWhere((x) => x.id == result.id);
    if (i >= 0) {
      list[i] = result;
    } else {
      list.add(result);
    }
    await app.saveGlossary(list);
  }

  Future<void> _delete(GlossaryEntry e) async {
    final app = AppScope.of(context);
    await app.saveGlossary(app.glossary.where((x) => x.id != e.id).toList());
  }

  @override
  Widget build(BuildContext context) {
    final app = AppScope.of(context);
    final q = _query.toLowerCase();
    final list = app.glossary
        .where((e) => q.isEmpty || '${e.source} ${e.target} ${e.note}'.toLowerCase().contains(q))
        .toList();
    final cs = Theme.of(context).colorScheme;
    final linked = app.glossaryFile;
    final scaffold = Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('추가'),
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilledButton.tonalIcon(
                  onPressed: _pickTxt,
                  icon: const Icon(Icons.file_open),
                  label: const Text('TXT 단어장 불러오기'),
                ),
                OutlinedButton.icon(
                  onPressed: app.glossary.isEmpty ? null : _saveTxt,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('TXT 로 저장'),
                ),
                TextButton.icon(
                  onPressed: () => _saveTxt(sample: true),
                  icon: const Icon(Icons.description_outlined),
                  label: const Text('예시 파일 받기'),
                ),
                Text('${app.glossary.length}개', style: Theme.of(context).textTheme.bodySmall),
              ],
            ),
          ),
          if (linked != null)
            Card(
              margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
              child: ListTile(
                dense: true,
                leading: const Icon(Icons.link),
                title: Text('연결된 파일: ${linked.split(RegExp(r'[\\/]')).last}'),
                subtitle: Text('$linked\n파일을 고치면 앱을 켤 때 자동으로 다시 읽습니다.'),
                isThreeLine: true,
                trailing: Wrap(
                  children: [
                    IconButton(tooltip: '지금 다시 읽기', icon: const Icon(Icons.refresh), onPressed: _reloadLinked),
                    IconButton(
                      tooltip: '연결 끊기 (단어는 남음)',
                      icon: const Icon(Icons.link_off),
                      onPressed: () => app.linkGlossaryFile(null),
                    ),
                  ],
                ),
              ),
            ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: TextField(
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: '단어장 검색',
                border: OutlineInputBorder(),
                isDense: true,
              ),
              onChanged: (v) => setState(() => _query = v),
            ),
          ),
          Expanded(
            child: list.isEmpty
                ? const Center(
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        '등록된 단어가 없습니다.\n\n'
                        '메모장에 한 줄에 하나씩 "원문 = 번역" 으로 적은 TXT 파일을 '
                        '이 화면에 끌어다 놓거나 "TXT 단어장 불러오기"로 넣으세요.\n\n'
                        '예)\n품질검사 = 质检\n납기 = 交货期 = delivery date',
                        textAlign: TextAlign.center,
                      ),
                    ),
                  )
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final e = list[i];
                      return ListTile(
                        title: Text('${e.source}  →  ${e.target}'),
                        subtitle: Text(
                          '${e.sourceLang.koName} → ${e.targetLang.koName}${e.note.isEmpty ? '' : ' · ${e.note}'}'
                          '${e.src.isEmpty ? '' : ' · 📄 ${e.src}'}',
                        ),
                        onTap: () => _edit(e),
                        trailing: IconButton(icon: const Icon(Icons.delete_outline), onPressed: () => _delete(e)),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _onDrop,
      child: Stack(
        children: [
          scaffold,
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cs.primary, width: 3),
                  ),
                  child: Text(
                    '여기에 놓으면 단어장으로 읽습니다 (.txt / .csv)',
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _EntryDialog extends StatefulWidget {
  const _EntryDialog({this.entry});
  final GlossaryEntry? entry;

  @override
  State<_EntryDialog> createState() => _EntryDialogState();
}

class _EntryDialogState extends State<_EntryDialog> {
  late final _src = TextEditingController(text: widget.entry?.source);
  late final _tgt = TextEditingController(text: widget.entry?.target);
  late final _note = TextEditingController(text: widget.entry?.note);
  late Lang _srcLang = widget.entry?.sourceLang ?? Lang.ko;
  late Lang _tgtLang = widget.entry?.targetLang ?? Lang.zh;

  @override
  void dispose() {
    _src.dispose();
    _tgt.dispose();
    _note.dispose();
    super.dispose();
  }

  Widget _langPicker(Lang value, ValueChanged<Lang> onChanged) => DropdownButton<Lang>(
    value: value,
    items: [for (final l in Lang.values) DropdownMenuItem(value: l, child: Text(l.koName))],
    onChanged: (l) => setState(() => onChanged(l ?? value)),
  );

  @override
  Widget build(BuildContext context) {
    final valid = _src.text.trim().isNotEmpty && _tgt.text.trim().isNotEmpty && _srcLang != _tgtLang;
    return AlertDialog(
      title: Text(widget.entry == null ? '단어 추가' : '단어 수정'),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                _langPicker(_srcLang, (l) => _srcLang = l),
                const Icon(Icons.arrow_forward),
                _langPicker(_tgtLang, (l) => _tgtLang = l),
              ],
            ),
            TextField(
              controller: _src,
              decoration: const InputDecoration(labelText: '단어 / 문장'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _tgt,
              decoration: const InputDecoration(labelText: '번역어'),
              onChanged: (_) => setState(() {}),
            ),
            TextField(
              controller: _note,
              decoration: const InputDecoration(labelText: '뜻 · 메모 (선택)'),
            ),
            const SizedBox(height: 8),
            Text('양방향으로 적용됩니다.', style: Theme.of(context).textTheme.bodySmall),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: valid
              ? () => Navigator.pop(
                  context,
                  GlossaryEntry(
                    id: widget.entry?.id ?? DateTime.now().microsecondsSinceEpoch.toString(),
                    source: _src.text.trim(),
                    sourceLang: _srcLang,
                    target: _tgt.text.trim(),
                    targetLang: _tgtLang,
                    note: _note.text.trim(),
                  ),
                )
              : null,
          child: const Text('저장'),
        ),
      ],
    );
  }
}
