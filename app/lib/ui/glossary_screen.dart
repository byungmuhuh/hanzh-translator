import 'package:material_ui/material_ui.dart';

import '../core/glossary.dart';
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
    return Scaffold(
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _edit(),
        icon: const Icon(Icons.add),
        label: const Text('추가'),
      ),
      body: Column(
        children: [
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
                ? const Center(child: Text('등록된 단어가 없습니다.\n예) 품질검사 → 质检', textAlign: TextAlign.center))
                : ListView.separated(
                    itemCount: list.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, i) {
                      final e = list[i];
                      return ListTile(
                        title: Text('${e.source}  →  ${e.target}'),
                        subtitle: Text(
                          '${e.sourceLang.koName} → ${e.targetLang.koName}${e.note.isEmpty ? '' : ' · ${e.note}'}',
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
