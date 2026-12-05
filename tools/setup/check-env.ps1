<#
  이 PC의 개발 환경이 versions.json 과 같은지 확인한다.
  마지막 줄의 "환경 지문"이 집과 사무실 PC에서 같으면 두 환경이 일치하는 것이다.

  실행: .\tools\setup\check-env.ps1
#>
$ErrorActionPreference = 'Continue'
$V = Get-Content (Join-Path $PSScriptRoot 'versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$Root = $V.installRoot
$rows = New-Object System.Collections.ArrayList
$bad = 0

function Check($item, $expected, $actual) {
  $ok = ($expected -eq $actual)
  if (-not $ok) { $script:bad++ }
  [void]$script:rows.Add([pscustomobject]@{
      '항목' = $item; '기준' = $expected; '이 PC' = $actual; '결과' = $(if ($ok) { '일치' } else { '불일치' })
    })
}

function Run($exe, $argList) {
  try { return (& $exe @argList 2>&1 | Out-String).Trim() } catch { return '' }
}

# Flutter / Dart
$flutterBat = Join-Path $Root 'flutter\bin\flutter.bat'
$fv = $null
if (Test-Path $flutterBat) { try { $fv = (Run $flutterBat @('--version', '--machine')) | ConvertFrom-Json } catch { } }
Check 'Flutter' $V.flutter $(if ($fv) { $fv.frameworkVersion } else { '없음' })
Check 'Dart' $V.dart $(if ($fv) { ($fv.dartSdkVersion -split ' ')[0] } else { '없음' })

# JDK
$javaExe = if ($env:JAVA_HOME) { Join-Path $env:JAVA_HOME 'bin\java.exe' } else { 'java' }
$jv = Run $javaExe @('-version')
$jMajor = if ($jv -match 'version "(\d+)') { $Matches[1] } else { '없음' }
Check 'JDK' $V.jdk $jMajor

# Python
$pv = Run 'py' @("-$($V.python)", '--version')
$pMinor = if ($pv -match 'Python (\d+\.\d+)') { $Matches[1] } else { '없음' }
Check 'Python' $V.python $pMinor

# Android SDK
$sdkmanager = Join-Path $Root 'android-sdk\cmdline-tools\latest\bin\sdkmanager.bat'
if (Test-Path $sdkmanager) {
  $installed = Run $sdkmanager @("--sdk_root=$(Join-Path $Root 'android-sdk')", '--list_installed')
  foreach ($p in $V.androidPackages) {
    $has = $installed -match [regex]::Escape($p)
    Check "Android $p" '설치됨' $(if ($has) { '설치됨' } else { '없음' })
  }
} else {
  Check 'Android SDK' '설치됨' '없음'
}

# llama.cpp
$tagFile = Join-Path $Root 'llama.cpp\TAG.txt'
$lt = if (Test-Path $tagFile) { (Get-Content $tagFile -Raw).Trim() } else { '없음' }
$lexp = if ($V.llamaCppTag) { $V.llamaCppTag } else { '(아직 고정 안 됨)' }
Check 'llama.cpp' $lexp $lt

# VS Code 확장
$code = @("$env:ProgramFiles\Microsoft VS Code\bin\code.cmd", "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
$exts = if ($code) { (Run $code @('--list-extensions')).ToLower() } else { '' }
foreach ($e in $V.vscodeExtensions) {
  Check "VS Code $e" '설치됨' $(if ($exts -match [regex]::Escape($e.ToLower())) { '설치됨' } else { '없음' })
}

# 미러 / Git 설정
foreach ($p in $V.chinaMirrors.PSObject.Properties) {
  $val = [Environment]::GetEnvironmentVariable($p.Name, 'User')
  Check "미러 $($p.Name)" $p.Value $(if ($val) { $val } else { '(설정 안 됨)' })
}
Check 'git core.autocrlf' 'false' (Run 'git' @('config', '--global', 'core.autocrlf'))
Check 'git core.longpaths' 'true' (Run 'git' @('config', '--global', 'core.longpaths'))

$rows | Format-Table -AutoSize | Out-String -Width 200 | Write-Host

# 환경 지문: 실제 설치된 값들로 만든 짧은 해시. 두 PC에서 같으면 환경이 같다.
$fp = ($rows | ForEach-Object { "$($_.'항목')=$($_.'이 PC')" }) -join '|'
$sha = [Security.Cryptography.SHA256]::Create()
$hash = ($sha.ComputeHash([Text.Encoding]::UTF8.GetBytes($fp)) | ForEach-Object { $_.ToString('x2') }) -join ''
if ($bad -eq 0) {
  Write-Host '모든 항목이 versions.json 과 일치합니다.' -ForegroundColor Green
} else {
  Write-Host "$bad 개 항목이 다릅니다. tools\setup\setup-windows.ps1 을 다시 실행하세요." -ForegroundColor Yellow
}
Write-Host ("환경 지문: " + $hash.Substring(0, 12)) -ForegroundColor Cyan
if ($bad -ne 0) { exit 1 }
