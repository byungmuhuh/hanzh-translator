<#
  작업을 시작할 때 실행: GitHub에서 최신 코드를 받고, 바뀐 패키지를 받고, 환경을 확인한다.
  실행: .\tools\update.ps1
#>
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
Set-Location $RepoRoot

Write-Host '==> 최신 코드 받기 (git pull)' -ForegroundColor Cyan
& git pull --ff-only
if ($LASTEXITCODE -ne 0) {
  Write-Host '이 PC에 커밋하지 않은 변경이 있거나 충돌이 있습니다. "git status"로 확인하세요.' -ForegroundColor Red
  exit 1
}

$V = Get-Content (Join-Path $PSScriptRoot 'setup\versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$flutterBat = Join-Path $V.installRoot 'flutter\bin\flutter.bat'

Write-Host '==> 앱 패키지 받기 (flutter pub get)' -ForegroundColor Cyan
Push-Location (Join-Path $RepoRoot 'app')
& $flutterBat pub get
Pop-Location

Write-Host '==> 환경 확인' -ForegroundColor Cyan
& (Join-Path $PSScriptRoot 'setup\check-env.ps1')
if ($LASTEXITCODE -ne 0) {
  Write-Host 'versions.json 이 바뀌었을 수 있습니다. 관리자 PowerShell에서 .\tools\setup\setup-windows.ps1 을 실행하세요.' -ForegroundColor Yellow
}
