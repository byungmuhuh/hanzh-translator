import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Rect;

import 'layout.dart';

/// Windows 10/11 내장 OCR (Windows.Media.Ocr) 을 Windows PowerShell 로 호출한다.
/// 언어별 OCR 은 Windows 설정 → 시간 및 언어 → 언어에서 해당 언어를 추가해야 쓸 수 있다.
class OcrEngine {
  bool get available => Platform.isWindows;

  String get unavailableReason =>
      Platform.isWindows ? '' : '이미지 문자 인식은 지금은 Windows 에서만 됩니다 (폰은 다음 단계에서 PaddleOCR 로 추가).';

  /// [langs] 를 차례로 시도해 가장 많이 읽힌 결과를 쓴다. 예: ['zh-Hans-CN', 'ko', 'en-US']
  Future<List<TextLine>> recognize(Uint8List image, {List<String> langs = const ['zh-Hans-CN', 'ko', 'en-US']}) async {
    if (!available) throw UnsupportedError(unavailableReason);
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
      // 글자 수가 가장 많은 언어 결과 선택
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
        final score = lines.fold<int>(0, (s, l) => s + l.text.replaceAll(' ', '').length);
        if (score > bestScore) {
          bestScore = score;
          best = lines;
        }
      }
      return best;
    } finally {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    }
  }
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
