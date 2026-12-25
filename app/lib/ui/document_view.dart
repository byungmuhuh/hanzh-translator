import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../core/lang.dart';
import '../docs/ocr.dart';
import '../docs/ooxml.dart';
import '../docs/overlay.dart';
import '../docs/pdf_translate.dart';

import 'package:pdfrx/pdfrx.dart';

import 'home.dart';
import 'speak_button.dart';

/// 문서·이미지 번역: Word(.docx) · PowerPoint(.pptx) · PDF · 이미지(PNG/JPG/BMP).
/// 번역 결과는 원본과 같은 형식으로 저장한다 (이미지는 PNG).
/// 끌어다 놓은 파일 (파일 탐색기 · 바탕화면에서).
class DroppedFile {
  DroppedFile(this.name, this.read);
  final String name;
  final Future<Uint8List> Function() read;
}

/// 문서·이미지로 받을 수 있는 확장자.
const documentExts = ['docx', 'pptx', 'pdf', 'png', 'jpg', 'jpeg', 'bmp'];

class DocumentTranslateView extends StatefulWidget {
  const DocumentTranslateView({super.key, this.incoming});

  /// 번역 화면 어디에든 파일을 끌어다 놓으면 여기로 들어온다.
  final ValueNotifier<DroppedFile?>? incoming;

  @override
  State<DocumentTranslateView> createState() => _DocumentTranslateViewState();
}

enum _Kind { docx, pptx, pdf, image }

class _DocumentTranslateViewState extends State<DocumentTranslateView> with AutomaticKeepAliveClientMixin {
  static const _exts = documentExts;

  String? _name;
  Uint8List? _bytes;
  _Kind? _kind;
  Lang? _from;
  Lang _to = Lang.ko;
  bool _busy = false;
  String _status = '';
  double? _progress;
  Uint8List? _result;
  List<Uint8List> _previews = [];
  List<(String, String)> _pairs = [];
  String? _error;
  String? _note;
  int _alreadyTarget = 0;

  _Kind? _kindOf(String name) {
    final n = name.toLowerCase();
    if (n.endsWith('.docx')) return _Kind.docx;
    if (n.endsWith('.pptx')) return _Kind.pptx;
    if (n.endsWith('.pdf')) return _Kind.pdf;
    if (RegExp(r'\.(png|jpe?g|bmp)$').hasMatch(n)) return _Kind.image;
    return null;
  }

  @override
  void initState() {
    super.initState();
    widget.incoming?.addListener(_onIncoming);
    // 텍스트 탭에 놓은 경우: 이 탭이 만들어지기 전에 파일이 먼저 도착한다.
    if (widget.incoming?.value != null) WidgetsBinding.instance.addPostFrameCallback((_) => _onIncoming());
  }

  @override
  bool get wantKeepAlive => true; // 탭을 오가도 불러온 파일·번역 결과 유지

  @override
  void dispose() {
    widget.incoming?.removeListener(_onIncoming);
    super.dispose();
  }

  void _onIncoming() {
    final f = widget.incoming?.value;
    if (f == null || _busy || !mounted) return;
    widget.incoming!.value = null;
    _open(f.name, f.read);
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: _exts);
    if (files.isEmpty) return;
    final f = files.first;
    await _open(f.name, f.readAsBytes);
  }

  Future<void> _open(String name, Future<Uint8List> Function() read) async {
    final kind = _kindOf(name);
    if (kind == null) {
      setState(() => _error = '지원하지 않는 형식입니다: $name\n(.doc / .ppt 는 Word·PowerPoint 에서 .docx / .pptx 로 저장한 뒤 넣어 주세요)');
      return;
    }
    final Uint8List bytes;
    try {
      bytes = await read();
    } catch (e) {
      setState(() => _error = '파일을 읽지 못했습니다: $e');
      return;
    }
    if (!mounted) return;
    setState(() {
      _name = name;
      _bytes = bytes;
      _kind = kind;
      _result = null;
      _previews = [];
      _pairs = [];
      _error = null;
      _note = null;
      _status = '';
    });
    AppScope.of(context).preload(doc: true); // 번역을 누르기 전에 모델을 올린다
    await _guessDirection(kind, bytes);
  }

  /// 파일 글자를 조금 읽어 원문 언어를 짐작하고, 이미 목표 언어면 방향을 바꿔 준다.
  Future<void> _guessDirection(_Kind kind, Uint8List bytes) async {
    String sample = '';
    try {
      switch (kind) {
        case _Kind.docx || _Kind.pptx:
          sample = OfficeTranslator.extract(
            bytes,
            kind == _Kind.docx ? OfficeKind.docx : OfficeKind.pptx,
          ).take(80).join('\n');
        case _Kind.pdf:
          final doc = await PdfDocument.openData(bytes);
          try {
            for (final page in doc.pages.take(2)) {
              sample += (await page.loadStructuredText(ensureLoaded: true)).fullText;
            }
          } finally {
            await doc.dispose();
          }
        case _Kind.image:
          return; // 문자 인식 전에는 알 수 없다
      }
    } catch (_) {
      return;
    }
    final src = dominantLang(sample);
    if (src == null || !mounted) return;
    final app = AppScope.of(context);
    if (src == _to) {
      final to = src == Lang.ko ? app.partnerLang : Lang.ko;
      setState(() {
        _to = to;
        _note = '${src.koName} 문서로 보여서 번역할 언어를 ${to.koName}(으)로 바꿨습니다. 다른 언어가 필요하면 위에서 고르세요.';
      });
    } else {
      setState(() => _note = '${src.koName} 문서로 보입니다 → ${_to.koName}(으)로 번역합니다.');
    }
  }

  /// 문단 하나 번역. 이미 목표 언어면 null (그대로 둠).
  Future<String?> _translateBlock(String text) async {
    final app = AppScope.of(context);
    final src = _from ?? detectLang(text);
    if (text.trim().isEmpty) return null;
    if (src == _to) {
      _alreadyTarget++;
      return null;
    }
    // 숫자·기호만 있는 조각은 번역하지 않는다.
    if (!RegExp(r'[A-Za-zㄱ-힣一-鿿]').hasMatch(text)) return null;
    final r = await app.docTranslator.translate(text, from: src, to: _to);
    return r.output;
  }

  Future<void> _run() async {
    final bytes = _bytes, kind = _kind;
    if (bytes == null || kind == null) return;
    setState(() {
      _busy = true;
      _error = null;
      _progress = null;
      _result = null;
      _previews = [];
      _pairs = [];
      _alreadyTarget = 0;
    });
    final ocrLangs = _from == null ? null : [_ocrTag(_from!)];
    final locale = Locale(_to.name, _to.locale.split('-').last);
    try {
      switch (kind) {
        case _Kind.docx || _Kind.pptx:
          final pairs = <(String, String)>[];
          final out = await OfficeTranslator.translate(
            bytes,
            kind == _Kind.docx ? OfficeKind.docx : OfficeKind.pptx,
            (t) async {
              final r = await _translateBlock(t) ?? t;
              if (r != t) pairs.add((t, r));
              return r;
            },
            onProgress: (d, n) => _setProgress('문단 $d / $n', n == 0 ? 1 : d / n),
            target: _to,
          );
          _result = out;
          _pairs = pairs;
        case _Kind.pdf:
          final (out, pages) = await translatePdf(
            bytes,
            _translateBlock,
            onPage: (p, n) => _setProgress('페이지 $p / $n', (p - 1) / n),
            ocrLangs: ocrLangs,
            ocrStrict: ocrLangs != null,
            locale: locale,
          );
          _result = out;
          _previews = pages.map((p) => p.png).toList();
          _pairs = [for (final p in pages) ...p.pairs];
        case _Kind.image:
          final ocr = OcrEngine();
          if (!ocr.available) throw Exception(ocr.unavailableReason);
          _setProgress('문자 인식 중', null);
          final img = await decodeImage(bytes);
          final r = await translateImage(
            img,
            (t) async {
              _setProgress('번역 중', null);
              return _translateBlock(t);
            },
            ocr: ocr,
            ocrLangs: ocrLangs,
            ocrStrict: ocrLangs != null,
            locale: locale,
          );
          img.dispose();
          _result = r.png;
          _previews = [r.png];
          _pairs = r.pairs;
      }
      _status = _pairs.isNotEmpty
          ? '완료: ${_pairs.length}개 문단 번역'
          : _alreadyTarget > 0
          ? '글자가 이미 ${_to.koName}입니다. 위의 "번역할 언어"를 다른 언어로 바꾸고 다시 번역하세요.'
          : '번역할 글자를 찾지 못했습니다.';
    } catch (e) {
      _error = '$e'.replaceFirst('Exception: ', '');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _progress = null;
        });
      }
    }
  }

  void _setProgress(String status, double? p) {
    if (!mounted) return;
    setState(() {
      _status = status;
      _progress = p;
    });
  }

  String get _outName {
    final name = _name ?? 'translated';
    final dot = name.lastIndexOf('.');
    final base = dot > 0 ? name.substring(0, dot) : name;
    final ext = _kind == _Kind.image ? 'png' : (dot > 0 ? name.substring(dot + 1) : 'bin');
    return '${base}_${_to.name}.$ext';
  }

  Future<void> _save() async {
    final r = _result;
    if (r == null) return;
    final uri = await FilePicker.saveFile(fileName: _outName, bytes: r);
    if (uri != null && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('저장했습니다: ${uri.toFilePath()}')));
    }
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final cs = Theme.of(context).colorScheme;
    return ListView(
      padding: const EdgeInsets.all(12),
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.upload_file),
              label: const Text('파일 선택'),
            ),
            FilledButton.icon(
              onPressed: _busy || _bytes == null ? null : _run,
              icon: const Icon(Icons.translate),
              label: const Text('번역'),
            ),
            if (_result != null)
              FilledButton.tonalIcon(onPressed: _save, icon: const Icon(Icons.save_alt), label: const Text('저장')),
          ],
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            const Text('번역할 언어', style: TextStyle(fontWeight: FontWeight.w600)),
            for (final l in Lang.values)
              ChoiceChip(
                label: Text(l.koName),
                selected: _to == l,
                showCheckmark: false,
                onSelected: _busy
                    ? null
                    : (_) => setState(() {
                        _to = l;
                        _note = null;
                      }),
              ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text('원문 언어  '),
                DropdownButton<Lang?>(
                  value: _from,
                  items: [
                    const DropdownMenuItem(value: null, child: Text('자동 감지')),
                    for (final l in Lang.values) DropdownMenuItem(value: l, child: Text(l.koName)),
                  ],
                  onChanged: _busy ? null : (l) => setState(() => _from = l),
                ),
              ],
            ),
          ],
        ),
        Text(
          '중국어·영어 → 한국어는 물론, 한국어 문서·이미지를 중국어·영어로도 번역합니다. 문단마다 언어를 알아서 판별합니다.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
        if (_note != null) Text(_note!, style: TextStyle(color: cs.primary)),
        const SizedBox(height: 8),
        if (_name == null)
          InkWell(
            onTap: _busy ? null : _pick,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              height: 160,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: cs.outline, width: 1.5),
                color: cs.surfaceContainerLow,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.file_download_outlined, size: 40, color: cs.primary),
                  const SizedBox(height: 8),
                  const Text('파일을 여기로 끌어다 놓거나 눌러서 선택하세요', style: TextStyle(fontWeight: FontWeight.w600)),
                  const SizedBox(height: 4),
                  Text(
                    'Word(.docx) · PowerPoint(.pptx) · PDF · 이미지(PNG/JPG/BMP)',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
          )
        else
          Text('파일: $_name  (다른 파일을 끌어다 놓으면 바꿉니다)', style: Theme.of(context).textTheme.bodyMedium),
        if (_busy || _status.isNotEmpty) ...[
          const SizedBox(height: 8),
          if (_busy) LinearProgressIndicator(value: _progress),
          Text(_status),
        ],
        if (_error != null) Text(_error!, style: TextStyle(color: cs.error)),
        for (final p in _previews) ...[
          const SizedBox(height: 12),
          DecoratedBox(
            decoration: BoxDecoration(border: Border.all(color: cs.outlineVariant)),
            child: Image.memory(p, fit: BoxFit.contain),
          ),
        ],
        if (_pairs.isNotEmpty) ...[
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(child: Text('원문 → 번역', style: Theme.of(context).textTheme.titleSmall)),
              SpeakButton(text: _pairs.map((p) => p.$2).join('\n'), lang: _to, label: '번역문 전체 읽기'),
            ],
          ),
          for (final (s, t) in _pairs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(s, style: TextStyle(color: cs.onSurfaceVariant)),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Text(t, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                      SpeakButton(text: t, lang: _to),
                    ],
                  ),
                  const Divider(),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// 글자 수로 가장 많이 쓰인 언어 (한글·한자·영문자). 글자가 너무 적으면 null.
Lang? dominantLang(String text) {
  final ko = RegExp(r'[가-힣]').allMatches(text).length;
  final zh = RegExp(r'[一-鿿]').allMatches(text).length;
  final latin = RegExp(r'[A-Za-z]').allMatches(text).length;
  final en = latin ~/ 4; // 영어는 단어 하나에 글자가 여럿
  if (ko + zh + latin < 10) return null;
  if (ko >= zh && ko >= en) return Lang.ko;
  if (zh >= en) return Lang.zh;
  return Lang.en;
}

String _ocrTag(Lang l) => switch (l) {
  Lang.ko => 'ko',
  Lang.zh => 'zh-Hans-CN',
  Lang.en => 'en-US',
};
