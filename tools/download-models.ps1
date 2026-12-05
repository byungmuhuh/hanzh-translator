<#
  번역 모델(Hy-MT3 GGUF)을 models\ 폴더로 받는다. 모델 파일은 커서 GitHub에 올리지 않으므로
  집·사무실 PC에서 각각 한 번씩 실행한다. 같은 파일을 받았는지는 마지막에 나오는 SHA256 으로 확인한다.

  실행 예:
    .\tools\download-models.ps1                  # 1.8B, Q4_K_M (폰 기준 모델)
    .\tools\download-models.ps1 -Size 7B         # 7B (PC 2-pass 용)
    .\tools\download-models.ps1 -Quant Q8_0      # 다른 양자화
  받는 순서: huggingface.co (VPN) → hf-mirror.com → modelscope.cn
#>
param(
  [ValidateSet('1.8B', '7B', '30B-A3B')][string]$Size = '1.8B',
  [string]$Quant = 'Q4_K_M'
)
$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ModelDir = Join-Path $RepoRoot 'models'
New-Item -ItemType Directory -Force -Path $ModelDir | Out-Null

$repo = "Hy-MT3-$Size-GGUF"
$sources = @(
  @{ Name = 'huggingface.co'; List = "https://huggingface.co/api/models/tencent/$repo"; File = "https://huggingface.co/tencent/$repo/resolve/main/{0}" },
  @{ Name = 'hf-mirror.com'; List = "https://hf-mirror.com/api/models/tencent/$repo"; File = "https://hf-mirror.com/tencent/$repo/resolve/main/{0}" },
  @{ Name = 'modelscope.cn'; List = "https://modelscope.cn/api/v1/models/Tencent-Hunyuan/$repo/repo/files?Revision=master"; File = "https://modelscope.cn/models/Tencent-Hunyuan/$repo/resolve/master/{0}" }
)

function Get-FileNames($src) {
  $r = Invoke-RestMethod -Uri $src.List -TimeoutSec 30
  if ($r.siblings) { return @($r.siblings | ForEach-Object { $_.rfilename }) }
  if ($r.Data -and $r.Data.Files) { return @($r.Data.Files | ForEach-Object { $_.Path }) }
  return @()
}

foreach ($src in $sources) {
  try {
    Write-Host "==> $($src.Name) 에서 파일 목록 확인" -ForegroundColor Cyan
    $names = Get-FileNames $src
    $pick = $names | Where-Object { $_ -like '*.gguf' -and $_ -match [regex]::Escape($Quant) } | Select-Object -First 1
    if (-not $pick) {
      Write-Host "  $Quant 파일이 없습니다. 있는 파일: $(($names | Where-Object { $_ -like '*.gguf' }) -join ', ')" -ForegroundColor Yellow
      continue
    }
    $dest = Join-Path $ModelDir (Split-Path $pick -Leaf)
    if (Test-Path $dest) {
      Write-Host "  이미 있음: $dest"
    } else {
      $url = $src.File -f $pick
      Write-Host "  받는 중: $url"
      & curl.exe -L --fail --retry 3 -C - -o "$dest.part" $url
      if ($LASTEXITCODE -ne 0) { throw "curl 실패 ($LASTEXITCODE)" }
      Move-Item -Force "$dest.part" $dest
    }
    $hash = (Get-FileHash $dest -Algorithm SHA256).Hash.ToLower()
    Write-Host "완료: $dest" -ForegroundColor Green
    Write-Host "SHA256: $hash  (두 PC에서 같아야 함)" -ForegroundColor Cyan
    exit 0
  } catch {
    Write-Host "  $($src.Name) 실패: $($_.Exception.Message)" -ForegroundColor Yellow
  }
}
Write-Host '모든 경로에서 받지 못했습니다. VPN 연결을 확인하세요.' -ForegroundColor Red
exit 1
