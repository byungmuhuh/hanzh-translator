<#
  집·사무실 Windows PC를 똑같은 개발 환경으로 맞추는 설치 스크립트.
  버전은 모두 tools/setup/versions.json 에서 읽는다. 두 PC에서 같은 파일로 실행하면 같은 환경이 된다.

  실행 방법 (관리자 권한 PowerShell):
    Set-ExecutionPolicy -Scope Process Bypass -Force
    .\tools\setup\setup-windows.ps1

  옵션:
    -NoChinaMirror  중국 미러를 쓰지 않는다 (한국 등 중국 밖에서 설치할 때)
    -SkipAndroid    Android SDK 설치를 건너뛴다
    -SkipLlama      llama.cpp(번역 모델 실행기) 설치를 건너뛴다

  여러 번 실행해도 안전하다. 이미 같은 버전이 있으면 건너뛰고, 버전이 다르면 versions.json 버전으로 바꾼다.
#>
param(
  [switch]$NoChinaMirror,
  [switch]$SkipAndroid,
  [switch]$SkipLlama
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12

$RepoRoot = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
$VersionsPath = Join-Path $PSScriptRoot 'versions.json'
$V = Get-Content $VersionsPath -Raw -Encoding UTF8 | ConvertFrom-Json
$Root = $V.installRoot
$FlutterDir = Join-Path $Root 'flutter'
$AndroidSdk = Join-Path $Root 'android-sdk'
$LlamaDir = Join-Path $Root 'llama.cpp'

function Step($msg) { Write-Host ''; Write-Host "==> $msg" -ForegroundColor Cyan }
function Ok($msg) { Write-Host "    [OK] $msg" -ForegroundColor Green }
function Warn($msg) { Write-Host "    [주의] $msg" -ForegroundColor Yellow }

function Test-Admin {
  $id = [Security.Principal.WindowsIdentity]::GetCurrent()
  return (New-Object Security.Principal.WindowsPrincipal $id).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Update-SessionPath {
  $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  $env:Path = "$machine;$user"
}

function Add-UserPath($dir) {
  $user = [Environment]::GetEnvironmentVariable('Path', 'User')
  if (-not $user) { $user = '' }
  $parts = $user.Split(';') | Where-Object { $_ -ne '' }
  if ($parts -notcontains $dir) {
    $new = (@($dir) + $parts) -join ';'
    [Environment]::SetEnvironmentVariable('Path', $new, 'User')
  }
  Update-SessionPath
}

function Set-UserEnv($name, $value) {
  [Environment]::SetEnvironmentVariable($name, $value, 'User')
  Set-Item -Path "Env:$name" -Value $value
}

function Get-File($url, $dest) {
  Write-Host "    내려받는 중: $url"
  Invoke-WebRequest -Uri $url -OutFile $dest -UseBasicParsing
}

function Expand-Zip($zip, $dest) {
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  $tar = Get-Command tar.exe -ErrorAction SilentlyContinue
  if ($tar) { & tar.exe -xf $zip -C $dest } else { Expand-Archive -Path $zip -DestinationPath $dest -Force }
}

if (-not (Test-Admin)) {
  Write-Host '관리자 권한으로 실행해야 합니다. 시작 메뉴에서 PowerShell을 오른쪽 클릭 -> "관리자 권한으로 실행" 후 다시 실행하세요.' -ForegroundColor Red
  exit 1
}

New-Item -ItemType Directory -Force -Path $Root | Out-Null

# 1. 중국 미러 ------------------------------------------------------------
Step '1/9 패키지 서버(미러) 설정'
if ($NoChinaMirror) {
  foreach ($k in $V.chinaMirrors.PSObject.Properties.Name) {
    [Environment]::SetEnvironmentVariable($k, $null, 'User')
    Remove-Item -Path "Env:$k" -ErrorAction SilentlyContinue
  }
  Ok '중국 미러를 쓰지 않음 (기본 서버 사용)'
} else {
  foreach ($p in $V.chinaMirrors.PSObject.Properties) { Set-UserEnv $p.Name $p.Value }
  Ok '중국 미러 사용 (VPN이 끊겨도 설치·패키지 내려받기가 됨)'
}

# 2. winget 프로그램 --------------------------------------------------------
Step '2/9 기본 프로그램 설치 (winget)'
if (-not (Get-Command winget -ErrorAction SilentlyContinue)) {
  Write-Host 'winget이 없습니다. Microsoft Store에서 "앱 설치 관리자(App Installer)"를 설치한 뒤 다시 실행하세요.' -ForegroundColor Red
  exit 1
}
foreach ($pkg in $V.wingetPackages) {
  & winget list --id $pkg.id -e --accept-source-agreements | Out-Null
  if ($LASTEXITCODE -eq 0) { Ok "$($pkg.name) 이미 설치됨"; continue }
  Write-Host "    설치 중: $($pkg.name)"
  $wingetArgs = @('install', '--id', $pkg.id, '-e', '--silent', '--accept-package-agreements', '--accept-source-agreements')
  if ($pkg.override) { $wingetArgs += @('--override', $pkg.override) }
  & winget @wingetArgs
  if ($LASTEXITCODE -ne 0) { Warn "$($pkg.name) 설치 결과 코드 $LASTEXITCODE. 나중에 check-env.ps1로 확인하세요." } else { Ok "$($pkg.name) 설치 완료" }
}
Update-SessionPath

# 3. Git 설정 ----------------------------------------------------------------
Step '3/9 Git 설정'
& git config --global core.autocrlf false
& git config --global core.longpaths true
if (-not (& git config --global user.name)) {
  $name = Read-Host '    커밋에 표시할 이름 (예: Hong Gildong)'
  & git config --global user.name $name
}
if (-not (& git config --global user.email)) {
  $mail = Read-Host '    GitHub 계정 이메일'
  & git config --global user.email $mail
}
Ok '줄바꿈 자동 변환 끔(저장소 .gitattributes 기준), 긴 경로 허용'

# 4. Windows 개발자 모드 (Flutter 플러그인 빌드에 필요) ---------------------
Step '4/9 Windows 개발자 모드'
$devKey = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\AppModelUnlock'
New-Item -Path $devKey -Force | Out-Null
Set-ItemProperty -Path $devKey -Name 'AllowDevelopmentWithoutDevLicense' -Value 1 -Type DWord
Ok '개발자 모드 켬'

# 5. JDK ---------------------------------------------------------------------
Step '5/9 JDK 경로'
$jdk = Get-ChildItem 'C:\Program Files\Microsoft' -Directory -Filter "jdk-$($V.jdk).*" -ErrorAction SilentlyContinue |
  Sort-Object Name -Descending | Select-Object -First 1
if ($jdk) {
  Set-UserEnv 'JAVA_HOME' $jdk.FullName
  Ok "JAVA_HOME = $($jdk.FullName)"
} else {
  Warn "JDK $($V.jdk) 폴더를 찾지 못했습니다. winget 설치가 끝났는지 확인하세요."
}

# 6. Flutter -----------------------------------------------------------------
Step "6/9 Flutter $($V.flutter)"
$current = $null
$flutterBat = Join-Path $FlutterDir 'bin\flutter.bat'
if (Test-Path $flutterBat) {
  try { $current = ((& $flutterBat --version --machine) | ConvertFrom-Json).frameworkVersion } catch { $current = $null }
}
if ($current -eq $V.flutter) {
  Ok "이미 Flutter $current"
} else {
  if ($current) { Warn "현재 Flutter $current -> $($V.flutter)로 바꿉니다"; Remove-Item -Recurse -Force $FlutterDir }
  $base = $env:FLUTTER_STORAGE_BASE_URL
  if (-not $base) { $base = 'https://storage.googleapis.com' }
  $zip = Join-Path $env:TEMP "flutter_$($V.flutter).zip"
  Get-File "$base/flutter_infra_release/releases/stable/windows/flutter_windows_$($V.flutter)-stable.zip" $zip
  Expand-Zip $zip $Root
  Remove-Item $zip -Force
  & git config --global --add safe.directory ($FlutterDir -replace '\\', '/')
  Ok "Flutter $($V.flutter) 설치"
}
Add-UserPath (Join-Path $FlutterDir 'bin')
& $flutterBat config --no-analytics | Out-Null
& $flutterBat config --enable-windows-desktop | Out-Null
if ($jdk) { & $flutterBat config --jdk-dir $jdk.FullName | Out-Null }

# 7. Android SDK -------------------------------------------------------------
Step '7/9 Android SDK'
if ($SkipAndroid) {
  Warn '건너뜀 (-SkipAndroid)'
} else {
  $sdkmanager = Join-Path $AndroidSdk 'cmdline-tools\latest\bin\sdkmanager.bat'
  if (-not (Test-Path $sdkmanager)) {
    $zip = Join-Path $env:TEMP 'android-cmdline-tools.zip'
    Get-File "https://dl.google.com/android/repository/commandlinetools-win-$($V.androidCmdlineTools)_latest.zip" $zip
    $tmp = Join-Path $env:TEMP 'android-cmdline-tools'
    if (Test-Path $tmp) { Remove-Item -Recurse -Force $tmp }
    Expand-Zip $zip $tmp
    $dest = Join-Path $AndroidSdk 'cmdline-tools\latest'
    New-Item -ItemType Directory -Force -Path (Split-Path $dest) | Out-Null
    if (Test-Path $dest) { Remove-Item -Recurse -Force $dest }
    Move-Item (Join-Path $tmp 'cmdline-tools') $dest
    Remove-Item $zip -Force
  }
  Set-UserEnv 'ANDROID_HOME' $AndroidSdk
  Add-UserPath (Join-Path $AndroidSdk 'platform-tools')
  $yes = ("y`n" * 30)
  $yes | & $sdkmanager --sdk_root=$AndroidSdk --licenses | Out-Null
  & $sdkmanager --sdk_root=$AndroidSdk @($V.androidPackages)
  & $flutterBat config --android-sdk $AndroidSdk | Out-Null
  $yes | & $flutterBat doctor --android-licenses | Out-Null
  Ok ("Android 패키지: " + ($V.androidPackages -join ', '))
}

# 8. llama.cpp (번역 모델 실행기, CPU 버전) ----------------------------------
Step '8/9 llama.cpp'
if ($SkipLlama) {
  Warn '건너뜀 (-SkipLlama)'
} else {
  # Windows x64 CPU 빌드 zip 고르기 (cuda·vulkan·sycl·hip·arm64 제외)
  function Find-WinCpuAsset($rel) {
    $rel.assets | Where-Object {
      $_.name -match 'win' -and $_.name -match 'x64' -and $_.name -match 'cpu' -and $_.name -like '*.zip' -and
      $_.name -notmatch 'cuda|vulkan|sycl|hip|arm64|cudart'
    } | Select-Object -First 1
  }
  $tag = $V.llamaCppTag
  $rel = $null
  if (-not $tag) {
    $rels = Invoke-RestMethod -Uri 'https://api.github.com/repos/ggml-org/llama.cpp/releases?per_page=30' -UseBasicParsing
    $rel = $rels | Where-Object { Find-WinCpuAsset $_ } | Select-Object -First 1
    if (-not $rel) { throw 'llama.cpp 최근 릴리스에서 Windows CPU용 파일을 찾지 못했습니다.' }
    $tag = $rel.tag_name
    # 처음 설치한 PC가 버전을 정하고 versions.json 에 적는다. 커밋하면 다른 PC도 같은 버전을 받는다.
    $text = Get-Content $VersionsPath -Raw -Encoding UTF8
    $text = $text -replace '"llamaCppTag":\s*""', ('"llamaCppTag": "' + $tag + '"')
    [IO.File]::WriteAllText($VersionsPath, $text, (New-Object Text.UTF8Encoding $false))
    Warn "llama.cpp 버전을 $tag 로 고정했습니다. versions.json 을 커밋·푸시해서 다른 PC와 맞추세요."
  }
  $tagFile = Join-Path $LlamaDir 'TAG.txt'
  if ((Test-Path $tagFile) -and ((Get-Content $tagFile -Raw).Trim() -eq $tag)) {
    Ok "이미 llama.cpp $tag"
  } else {
    if (-not $rel) { $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/ggml-org/llama.cpp/releases/tags/$tag" -UseBasicParsing }
    $asset = Find-WinCpuAsset $rel
    if (-not $asset) { throw "llama.cpp $tag 에 Windows CPU용 파일이 없습니다." }
    $zip = Join-Path $env:TEMP 'llama.zip'
    Get-File $asset.browser_download_url $zip
    if (Test-Path $LlamaDir) { Remove-Item -Recurse -Force $LlamaDir }
    Expand-Zip $zip $LlamaDir
    Remove-Item $zip -Force
    $exe = Get-ChildItem $LlamaDir -Recurse -Filter 'llama-server.exe' | Select-Object -First 1
    if ($exe -and $exe.DirectoryName -ne $LlamaDir) { Copy-Item "$($exe.DirectoryName)\*" $LlamaDir -Recurse -Force }
    Set-Content -Path $tagFile -Value $tag -Encoding ASCII
    Ok "llama.cpp $tag 설치 ($LlamaDir)"
  }
  Add-UserPath $LlamaDir
}

# 9. VS Code 확장, Flutter 패키지, Python 환경 --------------------------------
Step '9/9 VS Code 확장 · 앱 패키지 · PoC용 Python 환경'
$code = @("$env:ProgramFiles\Microsoft VS Code\bin\code.cmd", "$env:LOCALAPPDATA\Programs\Microsoft VS Code\bin\code.cmd") |
  Where-Object { Test-Path $_ } | Select-Object -First 1
if ($code) {
  foreach ($ext in $V.vscodeExtensions) { & $code --install-extension $ext --force | Out-Null }
  Ok ('VS Code 확장: ' + ($V.vscodeExtensions -join ', '))
} else { Warn 'VS Code를 찾지 못해 확장 설치를 건너뜀' }

Push-Location (Join-Path $RepoRoot 'app')
& $flutterBat pub get
Pop-Location
Ok 'Flutter 패키지 내려받기 완료'

$venv = Join-Path $RepoRoot 'poc\.venv'
if (-not (Test-Path $venv)) { & py "-$($V.python)" -m venv $venv }
& (Join-Path $venv 'Scripts\python.exe') -m pip install --upgrade pip | Out-Null
& (Join-Path $venv 'Scripts\python.exe') -m pip install -r (Join-Path $RepoRoot 'poc\requirements.txt')
Ok 'PoC Python 환경 준비 (poc\.venv)'

Write-Host ''
Write-Host '설치가 끝났습니다. 새 PowerShell 창을 열고 아래로 환경을 확인하세요:' -ForegroundColor Cyan
Write-Host '    .\tools\setup\check-env.ps1'
