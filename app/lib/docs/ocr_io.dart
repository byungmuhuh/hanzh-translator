import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'package:google_mlkit_text_recognition/google_mlkit_text_recognition.dart' as mlkit;

import 'layout.dart';

/// 문자 인식(OCR).
/// - Windows: Windows 10/11 내장 OCR (Windows.Media.Ocr) 을 PowerShell 로 호출한다.
///   언어별 OCR 은 Windows 설정 → 시간 및 언어 → 언어에서 해당 언어를 추가해야 쓸 수 있다.
/// - Android·iOS: 앱에 들어 있는 ML Kit 문자 인식(한글·중국어·라틴) 모델. 인터넷·Google Play 서비스 없이 동작.
class OcrEngine {
  bool get available => Platform.isWindows || Platform.isAndroid || Platform.isIOS;

  String get unavailableReason => available ? '' : '이미지 문자 인식은 Windows·Android 에서 됩니다.';

  /// [langs] 를 차례로 시도해 그 언어 글자가 가장 많이 읽힌 결과를 쓴다. 예: ['zh-Hans-CN', 'ko', 'en-US']
  /// [strict] 이면 [langs] 중 이 PC 에 없는 OCR 언어가 있을 때 바로 알려 준다 (원문 언어를 직접 고른 경우).
  Future<List<TextLine>> recognize(
    Uint8List image, {
    List<String> langs = const ['zh-Hans-CN', 'ko', 'en-US'],
    bool strict = false,
  }) async {
    if (!available) throw UnsupportedError(unavailableReason);
    if (!Platform.isWindows) return _recognizeMlKit(image, langs);
    final dir = await Directory.systemTemp.createTemp('hanzh_ocr');
    try {
      final img = File('${dir.path}\\in.png')..writeAsBytesSync(image);
      final ps = File('${dir.path}\\ocr.ps1')..writeAsStringSync(_script);
      final r = await Process.run('powershell.exe', [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-File',
        ps.path,
        '-Path',
        img.path,
        '-Langs',
        langs.join(','),
      ], stdoutEncoding: utf8);
      final out = (r.stdout as String).trim();
      if (r.exitCode != 0 || out.isEmpty) {
        throw Exception('문자 인식 실패: ${r.stderr}'.trim());
      }
      final j = jsonDecode(out) as Map<String, dynamic>;
      if (j['error'] != null) throw Exception(j['error']);
      final results = (j['results'] as List).cast<Map<String, dynamic>>();
      if (results.isEmpty) {
        throw Exception(
          '사용할 수 있는 OCR 언어가 없습니다. Windows 설정 → 언어에서 중국어(간체)·한국어를 추가하세요. '
          '설치된 OCR 언어: ${j['available']}',
        );
      }
      final got = {for (final r in results) r['lang'] as String};
      final missing = langs.where((l) => !got.contains(l)).toList();
      if (strict && missing.isNotEmpty) throw Exception(_missingMessage(missing, j['available']));
      // 그 언어 엔진이 '자기 글자'를 가장 많이 읽은 결과를 고른다.
      // (중국어 엔진은 한글 이미지도 엉뚱한 한자로 읽어 내므로 글자 수만 세면 안 된다)
      List<TextLine> best = [];
      var bestScore = -1;
      for (final res in results) {
        final lines = [
          for (final l in (res['lines'] as List).cast<Map<String, dynamic>>())
            TextLine(
              normalizeOcrText(l['t'] as String),
              Rect.fromLTWH(
                (l['x'] as num).toDouble(),
                (l['y'] as num).toDouble(),
                (l['w'] as num).toDouble(),
                (l['h'] as num).toDouble(),
              ),
            ),
        ];
        final score = lines.fold<int>(0, (s, l) => s + ocrScriptScore(res['lang'] as String, l.text));
        if (score > bestScore) {
          bestScore = score;
          best = lines;
        }
      }
      if (bestScore <= 0 && missing.isNotEmpty) throw Exception(_missingMessage(missing, j['available']));
      return best;
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
}

/// ML Kit: 언어마다 인식기를 돌려 그 언어 글자가 가장 많이 읽힌 결과를 쓴다 (Windows 와 같은 방식).
Future<List<TextLine>> _recognizeMlKit(Uint8List image, List<String> langs) async {
  final dir = await Directory.systemTemp.createTemp('hanzh_ocr');
  try {
    final file = File('${dir.path}/in.png')..writeAsBytesSync(image);
    final input = mlkit.InputImage.fromFilePath(file.path);
    List<TextLine> best = [];
    var bestScore = -1;
    for (final tag in {...langs}) {
      final script = switch (tag) {
        'ko' => mlkit.TextRecognitionScript.korean,
        'zh-Hans-CN' => mlkit.TextRecognitionScript.chinese,
        _ => mlkit.TextRecognitionScript.latin,
      };
      final rec = mlkit.TextRecognizer(script: script);
      try {
        final res = await rec.processImage(input);
        final lines = [
          for (final b in res.blocks)
            for (final l in b.lines)
              if (l.text.trim().isNotEmpty) TextLine(normalizeOcrText(l.text), l.boundingBox),
        ];
        final score = lines.fold<int>(0, (s, l) => s + ocrScriptScore(tag, l.text));
        if (score > bestScore) {
          bestScore = score;
          best = lines;
        }
      } finally {
        await rec.close();
      }
    }
    return best;
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  }
}

String _missingMessage(List<String> missing, Object? available) {
  String name(String t) => switch (t) {
    'ko' => '한국어',
    'zh-Hans-CN' => '중국어(간체)',
    _ => '영어',
  };
  return '이 PC 에 ${missing.map(name).join('·')} 문자 인식(OCR)이 설치되어 있지 않습니다. '
      'Windows 설정 → 시간 및 언어 → 언어 및 지역 → 언어 추가에서 ${missing.map(name).join('·')}를 추가하세요 '
      '(표시 언어로 바꿀 필요는 없음). 설치된 OCR 언어: $available';
}

/// OCR 결과 점수: 엔진 언어의 글자만 센다. 한글·한자는 영문자보다 정보가 많아 2배.
int ocrScriptScore(String tag, String text) {
  final n = switch (tag) {
    'ko' => RegExp(r'[가-힣]').allMatches(text).length * 2,
    'zh-Hans-CN' => RegExp(r'[一-鿿]').allMatches(text).length * 2,
    _ => RegExp(r'[A-Za-z]').allMatches(text).length,
  };
  return n;
}

const _script = r'''
param([string]$Path, [string]$Langs)
$ErrorActionPreference = 'Stop'
[Console]::OutputEncoding = [Text.Encoding]::UTF8
try {
  Add-Type -AssemblyName System.Runtime.WindowsRuntime
  $null = [Windows.Storage.StorageFile, Windows.Storage, ContentType = WindowsRuntime]
  $null = [Windows.Media.Ocr.OcrEngine, Windows.Foundation, ContentType = WindowsRuntime]
  $null = [Windows.Graphics.Imaging.BitmapDecoder, Windows.Graphics, ContentType = WindowsRuntime]
  $null = [Windows.Globalization.Language, Windows.Globalization, ContentType = WindowsRuntime]
  $asTaskG = ([System.WindowsRuntimeSystemExtensions].GetMethods() | Where-Object {
      $_.Name -eq 'AsTask' -and $_.GetParameters().Count -eq 1 -and $_.GetParameters()[0].ParameterType.Name -eq 'IAsyncOperation`1' })[0]
  function Await($op, $type) {
    $t = $asTaskG.MakeGenericMethod($type).Invoke($null, @($op))
    $t.Wait(-1) | Out-Null
    $t.Result
  }
  $file = Await ([Windows.Storage.StorageFile]::GetFileFromPathAsync($Path)) ([Windows.Storage.StorageFile])
  $stream = Await ($file.OpenAsync([Windows.Storage.FileAccessMode]::Read)) ([Windows.Storage.Streams.IRandomAccessStream])
  $decoder = Await ([Windows.Graphics.Imaging.BitmapDecoder]::CreateAsync($stream)) ([Windows.Graphics.Imaging.BitmapDecoder])
  $bitmap = Await ($decoder.GetSoftwareBitmapAsync()) ([Windows.Graphics.Imaging.SoftwareBitmap])
  $available = @([Windows.Media.Ocr.OcrEngine]::AvailableRecognizerLanguages | ForEach-Object { $_.LanguageTag })
  $results = @()
  foreach ($tag in ($Langs -split ',')) {
    $engine = [Windows.Media.Ocr.OcrEngine]::TryCreateFromLanguage((New-Object Windows.Globalization.Language $tag))
    if ($null -eq $engine) { continue }
    $res = Await ($engine.RecognizeAsync($bitmap)) ([Windows.Media.Ocr.OcrResult])
    $lines = @()
    foreach ($line in $res.Lines) {
      $x1 = [double]::MaxValue; $y1 = [double]::MaxValue; $x2 = 0; $y2 = 0
      foreach ($w in $line.Words) {
        $r = $w.BoundingRect
        if ($r.X -lt $x1) { $x1 = $r.X }; if ($r.Y -lt $y1) { $y1 = $r.Y }
        if ($r.X + $r.Width -gt $x2) { $x2 = $r.X + $r.Width }; if ($r.Y + $r.Height -gt $y2) { $y2 = $r.Y + $r.Height }
      }
      $lines += @{ t = $line.Text; x = $x1; y = $y1; w = ($x2 - $x1); h = ($y2 - $y1) }
    }
    $results += @{ lang = $tag; lines = $lines }
  }
  $stream.Dispose()
  @{ available = ($available -join ','); results = $results } | ConvertTo-Json -Depth 6 -Compress
} catch {
  @{ error = $_.Exception.Message } | ConvertTo-Json -Compress
}
''';
