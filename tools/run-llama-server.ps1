<#
  models\ 의 Hy-MT3 GGUF 로 llama-server 를 띄운다. 앱 설정 → 번역 엔진 → "Hy-MT3 · llama-server" 를 고르면 이 서버를 쓴다.
  실행 예:
    .\tools\run-llama-server.ps1                 # 가장 작은 모델 자동 선택, 이 PC 에서만 접속
    .\tools\run-llama-server.ps1 -Model 7B       # 파일 이름에 7B 가 들어간 모델
    .\tools\run-llama-server.ps1 -Lan            # 같은 와이파이의 폰에서도 접속 (방화벽 허용 필요)
#>
param(
  [string]$Model = '',
  [int]$Port = 8080,
  [switch]$Lan
)
$ErrorActionPreference = 'Stop'
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$V = Get-Content (Join-Path $PSScriptRoot 'setup\versions.json') -Raw -Encoding UTF8 | ConvertFrom-Json
$server = Join-Path $V.installRoot 'llama.cpp\llama-server.exe'
if (-not (Test-Path $server)) {
  $found = Get-ChildItem (Join-Path $V.installRoot 'llama.cpp') -Recurse -Filter 'llama-server.exe' -ErrorAction SilentlyContinue | Select-Object -First 1
  if ($found) { $server = $found.FullName } else { throw 'llama-server.exe 가 없습니다. tools\setup\setup-windows.ps1 을 먼저 실행하세요.' }
}
$models = Get-ChildItem (Join-Path $RepoRoot 'models') -Filter '*.gguf' -ErrorAction SilentlyContinue |
  Where-Object { $_.Name -like "*$Model*" } | Sort-Object Length
if (-not $models) { throw 'models\ 에 GGUF 가 없습니다. .\tools\download-models.ps1 을 먼저 실행하세요.' }
$m = $models[0].FullName
$hostAddr = if ($Lan) { '0.0.0.0' } else { '127.0.0.1' }
Write-Host "모델: $m" -ForegroundColor Cyan
Write-Host "주소: http://${hostAddr}:$Port   (끄려면 Ctrl+C)" -ForegroundColor Cyan
& $server -m $m --host $hostAddr --port $Port -c 8192 --jinja
