<#
  안드로이드 앱 서명 키 만들기 + GitHub 에 등록 안내 (한 번만 하면 됨)

  왜 필요한가: 안드로이드는 같은 키로 서명된 APK 만 "업데이트" 로 설치합니다.
  키가 없으면 CI 가 매번 다른 임시 키로 서명해서, 새 버전을 깔 때 기존 앱을 지워야 합니다.

  실행: PowerShell 에서
    powershell -ExecutionPolicy Bypass -File tools\make-android-key.ps1

  하는 일:
    1) %USERPROFILE%\hanzh-keys\hanzh-release.jks 와 비밀번호 파일을 만든다 (저장소 밖, 깃허브에 올라가지 않음)
    2) GitHub 저장소의 Secrets 등록 화면을 열고, 넣을 값을 하나씩 클립보드에 복사해 준다
  키 파일과 비밀번호는 잃어버리면 다시 만들 수 없으니 USB 등에 따로 보관하세요.
#>
$ErrorActionPreference = 'Stop'
$repo = 'byungmuhuh/hanzh-translator'
$dir = Join-Path $env:USERPROFILE 'hanzh-keys'
$jks = Join-Path $dir 'hanzh-release.jks'
$pwFile = Join-Path $dir 'hanzh-release-password.txt'

function Find-Keytool {
  $c = @()
  if ($env:JAVA_HOME) { $c += Join-Path $env:JAVA_HOME 'bin\keytool.exe' }
  $c += Get-ChildItem 'C:\Program Files\Microsoft' -Directory -Filter 'jdk-*' -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'bin\keytool.exe' }
  $c += Get-ChildItem 'C:\Program Files\Java', 'C:\Program Files\Eclipse Adoptium' -Directory -ErrorAction SilentlyContinue |
    ForEach-Object { Join-Path $_.FullName 'bin\keytool.exe' }
  $c += 'C:\Program Files\Android\Android Studio\jbr\bin\keytool.exe'
  $onPath = Get-Command keytool.exe -ErrorAction SilentlyContinue
  if ($onPath) { $c += $onPath.Source }
  foreach ($p in $c) { if ($p -and (Test-Path $p)) { return $p } }
  return $null
}

New-Item -ItemType Directory -Force -Path $dir | Out-Null

if (Test-Path $jks) {
  Write-Host "이미 키가 있습니다: $jks  (새로 만들지 않고 이 키를 씁니다)" -ForegroundColor Yellow
  if (-not (Test-Path $pwFile)) { throw "비밀번호 파일이 없습니다: $pwFile" }
  $pw = (Get-Content $pwFile -Raw).Trim()
} else {
  $kt = Find-Keytool
  if (-not $kt) {
    Write-Host 'keytool(JDK) 을 찾지 못했습니다. 아래 명령으로 JDK 를 설치한 뒤 다시 실행하세요:' -ForegroundColor Red
    Write-Host '  winget install --id Microsoft.OpenJDK.17 -e'
    exit 1
  }
  $chars = [char[]]'ABCDEFGHJKLMNPQRSTUVWXYZabcdefghijkmnopqrstuvwxyz23456789'
  $rng = [System.Security.Cryptography.RandomNumberGenerator]::Create()
  $bytes = New-Object byte[] 24
  $rng.GetBytes($bytes)
  $pw = -join ($bytes | ForEach-Object { $chars[$_ % $chars.Length] })
  & $kt -genkeypair -v -keystore $jks -storetype PKCS12 -alias hanzh -keyalg RSA -keysize 2048 -validity 10000 `
    -storepass $pw -keypass $pw -dname 'CN=Hanzh Translator, O=Personal, C=KR' | Out-Null
  if ($LASTEXITCODE -ne 0 -or -not (Test-Path $jks)) { throw 'keytool 로 키를 만들지 못했습니다.' }
  Set-Content -Path $pwFile -Value $pw -Encoding ASCII
  Write-Host "키를 만들었습니다: $jks" -ForegroundColor Green
}

$b64 = [Convert]::ToBase64String([IO.File]::ReadAllBytes($jks))
$url = "https://github.com/$repo/settings/secrets/actions/new"

Write-Host ''
Write-Host '이제 GitHub 에 비밀 값 2개를 등록합니다. (브라우저에서 GitHub 에 로그인되어 있어야 함)' -ForegroundColor Cyan
Write-Host ''
Write-Host '[1/2] Name 칸에  ANDROID_KEYSTORE_B64  를 쓰고, Secret 칸에 붙여넣기(Ctrl+V) → Add secret'
Set-Clipboard -Value $b64
Start-Process $url
Read-Host '   키 값을 클립보드에 복사했습니다. 등록을 마쳤으면 Enter'

Write-Host '[2/2] 다시 New repository secret → Name 칸에  ANDROID_KEYSTORE_PASSWORD  → Secret 칸에 붙여넣기 → Add secret'
Set-Clipboard -Value $pw
Start-Process $url
Read-Host '   비밀번호를 클립보드에 복사했습니다. 등록을 마쳤으면 Enter'

Set-Clipboard -Value ' '
Write-Host ''
Write-Host '끝났습니다. 다음 빌드부터 APK 가 이 키로 서명됩니다.' -ForegroundColor Green
Write-Host '처음 한 번은 휴대폰에 깔린 기존 앱(디버그 키)을 지우고 새 APK 를 설치하세요. 그 뒤로는 덮어쓰기 업데이트가 됩니다.'
Write-Host "키 백업 필수: $dir 폴더를 USB 등에 따로 보관하세요."
