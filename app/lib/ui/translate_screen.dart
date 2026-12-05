import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import '../engines/translation_engine.dart';
import 'document_view.dart';
import 'home.dart';

/// 번역: 텍스트 / 문서·이미지 (Google 번역 방식).
class TranslateScreen extends StatelessWidget {
  const TranslateScreen({super.key});

  @override
  Widget build(BuildContext context) => const DefaultTabController(
    length: 2,
    child: Column(
      children: [
        TabBar(
          tabs: [
            Tab(icon: Icon(Icons.text_fields), text: '텍스트'),
            Tab(icon: Icon(Icons.description), text: '문서 · 이미지'),
          ],
        ),
        Expanded(child: TabBarView(children: [TextTranslateView(), DocumentTranslateView()])),
      ],
    ),
  );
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
      final r = await app.translator.translate(text, from: _from, to: _to);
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
