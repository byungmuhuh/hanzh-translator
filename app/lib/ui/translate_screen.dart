import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import '../engines/translation_engine.dart';
import 'document_view.dart';
import 'home.dart';
import 'speak_button.dart';

/// 번역: 텍스트 / 문서·이미지 (Google 번역 방식).
class TranslateScreen extends StatefulWidget {
  const TranslateScreen({super.key});

  @override
  State<TranslateScreen> createState() => _TranslateScreenState();
}

/// 파일 탐색기·바탕화면에서 파일을 끌어다 놓으면 '문서 · 이미지' 탭으로 넘겨 바로 연다.
class _TranslateScreenState extends State<TranslateScreen> with SingleTickerProviderStateMixin {
  late final _tabs = TabController(length: 2, vsync: this);
  final _incoming = ValueNotifier<DroppedFile?>(null);
  bool _dragging = false;

  @override
  void dispose() {
    _tabs.dispose();
    _incoming.dispose();
    super.dispose();
  }

  void _onDrop(DropDoneDetails d) {
    setState(() => _dragging = false);
    if (d.files.isEmpty) return;
    final ok = d.files.where((f) => documentExts.contains(f.name.split('.').last.toLowerCase())).toList();
    final f = ok.isNotEmpty ? ok.first : d.files.first;
    if (d.files.length > 1) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('한 번에 파일 하나씩 번역합니다: ${f.name}')));
    }
    _tabs.animateTo(1);
    _incoming.value = DroppedFile(f.name, f.readAsBytes);
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return DropTarget(
      onDragEntered: (_) => setState(() => _dragging = true),
      onDragExited: (_) => setState(() => _dragging = false),
      onDragDone: _onDrop,
      child: Stack(
        children: [
          Column(
            children: [
              TabBar(
                controller: _tabs,
                tabs: const [
                  Tab(icon: Icon(Icons.text_fields), text: '텍스트'),
                  Tab(icon: Icon(Icons.description), text: '문서 · 이미지'),
                ],
              ),
              Expanded(
                child: TabBarView(
                  controller: _tabs,
                  children: [
                    const TextTranslateView(),
                    DocumentTranslateView(incoming: _incoming),
                  ],
                ),
              ),
            ],
          ),
          if (_dragging)
            Positioned.fill(
              child: IgnorePointer(
                child: Container(
                  margin: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: cs.primaryContainer.withValues(alpha: 0.85),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: cs.primary, width: 3),
                  ),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.file_download, size: 56, color: cs.onPrimaryContainer),
                      const SizedBox(height: 8),
                      Text(
                        '여기에 놓으면 번역할 파일로 엽니다',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: cs.onPrimaryContainer),
                      ),
                      Text('Word · PowerPoint · PDF · 이미지', style: TextStyle(color: cs.onPrimaryContainer)),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class TextTranslateView extends StatefulWidget {
  const TextTranslateView({super.key});

  @override
  State<TextTranslateView> createState() => _TextTranslateViewState();
}

class _TextTranslateViewState extends State<TextTranslateView> {
  final _input = TextEditingController();
  Lang? _from; // null = 자동 감지
  Lang _to = Lang.zh;
  TranslationResult? _result;
  bool _busy = false;
  String? _error;

  Future<void> _run() async {
    final text = _input.text;
    if (text.trim().isEmpty) return;
    final app = AppScope.of(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final r = await app.docTranslator.translate(text, from: _from, to: _to);
      setState(() => _result = r);
    } catch (e) {
      setState(() => _error = '$e');
    } finally {
      setState(() => _busy = false);
    }
  }

  void _swap() {
    final detected = _from ?? (_input.text.isEmpty ? Lang.ko : detectLang(_input.text));
    setState(() {
      _from = _to;
      _to = detected;
      if (_result != null) _input.text = _result!.output;
      _result = null;
    });
  }

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = isWideLayout(context);
    final source = TextField(
      controller: _input,
      maxLines: null,
      expands: true,
      textAlignVertical: TextAlignVertical.top,
      decoration: const InputDecoration(hintText: '번역할 내용을 입력하세요', border: OutlineInputBorder()),
    );
    final target = _OutputBox(result: _result, error: _error, busy: _busy);
    return Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        children: [
          Row(
            children: [
              DropdownButton<Lang?>(
                value: _from,
                items: [
                  const DropdownMenuItem(value: null, child: Text('언어 감지')),
                  for (final l in Lang.values) DropdownMenuItem(value: l, child: Text(l.koName)),
                ],
                onChanged: (l) => setState(() => _from = l),
              ),
              IconButton(icon: const Icon(Icons.swap_horiz), onPressed: _swap, tooltip: '방향 바꾸기'),
              DropdownButton<Lang>(
                value: _to,
                items: [for (final l in Lang.values) DropdownMenuItem(value: l, child: Text(l.koName))],
                onChanged: (l) => setState(() => _to = l ?? _to),
              ),
              const Spacer(),
              FilledButton.icon(
                onPressed: _busy ? null : _run,
                icon: const Icon(Icons.translate),
                label: const Text('번역'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: wide
                ? Row(
                    children: [
                      Expanded(child: source),
                      const SizedBox(width: 12),
                      Expanded(child: target),
                    ],
                  )
                : Column(
                    children: [
                      Expanded(child: source),
                      const SizedBox(height: 12),
                      Expanded(child: target),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

class _OutputBox extends StatelessWidget {
  const _OutputBox({required this.result, required this.error, required this.busy});
  final TranslationResult? result;
  final String? error;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final r = result;
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(color: cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(4)),
      padding: const EdgeInsets.all(12),
      child: busy
          ? const Center(child: CircularProgressIndicator())
          : error != null
          ? Text(error!, style: TextStyle(color: cs.error))
          : r == null
          ? Text('번역 결과', style: TextStyle(color: Theme.of(context).hintColor))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: SingleChildScrollView(child: SelectableText(r.output, style: const TextStyle(fontSize: 18))),
                ),
                if (r.missingNumbers.isNotEmpty)
                  Text('⚠ 숫자 확인 필요: ${r.missingNumbers.join(', ')}', style: TextStyle(color: cs.error)),
                if (r.missingTerms.isNotEmpty)
                  Text('⚠ 단어장 미반영: ${r.missingTerms.join(', ')}', style: TextStyle(color: cs.error)),
                Row(
                  children: [
                    Text(
                      '${r.from.koName} → ${r.to.koName} · ${r.elapsed.inMilliseconds}ms',
                      style: Theme.of(context).textTheme.labelSmall,
                    ),
                    const Spacer(),
                    SpeakButton(text: r.output, lang: r.to),
                    IconButton(
                      icon: const Icon(Icons.copy),
                      tooltip: '복사',
                      onPressed: () => Clipboard.setData(ClipboardData(text: r.output)),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}
