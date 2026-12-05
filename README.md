# 한중 통번역 앱 (hanzh-translator)

한국어·중국어·영어 통번역 앱. 번역·음성 인식이 모두 기기 안에서 처리되어 API 키가 필요 없습니다.
기획서: [docs/AI_통번역앱_최종기획서.pdf](docs/AI_통번역앱_최종기획서.pdf)

| 기능 | 엔진 | 상태 |
|---|---|---|
| 번역 (한↔중 최우선) | Tencent Hy-MT3 (llama.cpp) | 앱 연결 완료, PC에서 llama-server 로 시험 |
| 커스텀 단어장 | Hy-MT3 프롬프트 + 반영 여부 검사 | 완료 |
| 숫자 검증 | 원문·번역문 숫자 비교 | 완료 |
| 실시간 통역 / 문장 통역 화면 | 폰 위아래, 태블릿·Windows 좌우 | 화면 완료, 지금은 글자 입력 |
| 음성 인식 | SenseVoice(중) / Whisper(한) · sherpa-onnx | 다음 단계 |
| 음성 출력 | 지금은 OS 기본 음성 → CosyVoice 2 | 기본 음성 동작 |
| 문서 번역 Word(.docx)·PPT(.pptx) | 문단 글자만 교체, 서식·표·그림 유지 | 완료 |
| 문서 번역 PDF | 글자 위치 읽기(없으면 OCR) → 같은 자리에 번역문 → PDF | 완료 |
| 이미지 번역 | Windows 내장 OCR → 같은 자리에 번역문 → PNG (폰은 PaddleOCR 예정) | Windows 완료 |
| 회의 기록·수업 정리 | | 다음 단계 |

## 그냥 써 보기: 설치 파일 (Windows · Android)

[Releases](https://github.com/byungmuhuh/hanzh-translator/releases/latest) 에서 받습니다.

**Android**: `HanzhTranslator-x.y.z-android-arm64.apk` 를 폰에서 열어 설치합니다 ("출처를 알 수 없는 앱" 허용 필요).
앱 → 설정 → 번역 엔진 "Hy-MT3 · 기기 내장" → 모델 받기 (와이파이 권장, 약 1.1GB).
번역은 폰 안에서 처리됩니다. 이미지 문자 인식은 아직 Windows 에서만 됩니다.

**Windows**:

1. [Releases](https://github.com/byungmuhuh/hanzh-translator/releases/latest) 에서 `HanzhTranslator-Setup-x.y.z.exe` 를 받아 실행합니다
   (관리자 권한 필요 없음. "Windows의 PC 보호" 창이 뜨면 **추가 정보 → 실행**).
2. 앱 → **설정 → 번역 엔진 "Hy-MT3 · 기기 내장"** → **모델 받기** (처음 한 번, 약 1.1GB).
   중국에서 VPN 이 없어도 hf-mirror · ModelScope 로 받습니다.
3. 통역·번역 화면에서 사용합니다. 첫 번역은 엔진이 켜지느라 10~30초 걸립니다.

설치 파일은 main 에 push 할 때마다 GitHub Actions 가 새로 만듭니다 (`.github/workflows/build-installers.yml`).
앱 버전(`app/pubspec.yaml` 의 version)을 올리면 새 Release 가 생기고, 같은 버전이면 설치 파일만 교체됩니다.

## 폴더

```
app/            Flutter 앱 (Android · iOS · Windows · 웹)
  lib/core/       언어 감지, Hy-MT3 프롬프트, 단어장, 숫자 검증, 설정
  lib/engines/    번역 엔진(llama-server · 모의), 음성
  lib/docs/       문서·이미지 번역 (docx·pptx·PDF·OCR)
  lib/ui/         화면
poc/            번역 품질 평가 (Hy-MT3 vs 도우바오)
tools/          설치·업데이트·모델 스크립트
installer/      Windows 설치 프로그램 (Inno Setup)
models/         모델 파일 (GitHub에 안 올라감)
docs/           기획서
```

## 처음 한 번: PC 준비 (집·사무실 둘 다 똑같이)

1. **Git 설치**가 안 되어 있으면 먼저: PowerShell 에서 `winget install --id Git.Git -e`
2. **코드 받기** (일반 PowerShell):
   ```powershell
   mkdir C:\work; cd C:\work
   git clone https://github.com/<내 계정>/hanzh-translator.git
   cd hanzh-translator
   ```
3. **개발 도구 설치** — 시작 메뉴에서 PowerShell 을 **관리자 권한으로 실행**한 뒤:
   ```powershell
   cd C:\work\hanzh-translator
   Set-ExecutionPolicy -Scope Process Bypass -Force
   .\tools\setup\setup-windows.ps1
   ```
   Flutter, JDK, Android SDK, Python, VS Code, llama.cpp 를 `tools\setup\versions.json` 에 적힌 버전 그대로 설치합니다.
   중국 미러(flutter-io.cn, 칭화대 pip)를 자동으로 씁니다. 30분~1시간 걸립니다. 끝나면 **PowerShell 을 새로 엽니다.**
4. **환경 확인**:
   ```powershell
   .\tools\setup\check-env.ps1
   ```
   마지막 줄의 **환경 지문**(12자리)이 집과 사무실에서 같으면 두 PC 환경이 같은 것입니다.
5. **번역 모델 받기** (약 1~2GB, VPN 켜고):
   ```powershell
   .\tools\download-models.ps1
   ```

> 첫 PC에서 setup 을 실행하면 llama.cpp 버전이 versions.json 에 기록됩니다. 그 PC에서 바로 커밋·push 하고,
> 두 번째 PC는 pull 한 뒤 setup 을 실행해야 같은 버전이 설치됩니다.

## 매일 하는 일

**작업 시작할 때** (어느 PC든):
```powershell
cd C:\work\hanzh-translator
.\tools\update.ps1        # 최신 코드 받기 + 패키지 + 환경 확인
```

**앱 실행**:
```powershell
cd app
flutter run -d windows    # Windows 앱으로 실행
flutter run               # USB 로 연결한 안드로이드 폰에서 실행
```
VS Code 에서는 폴더를 열고 F5 (실행 구성: "앱 (Windows)").

**진짜 번역 엔진(Hy-MT3)으로 시험** — 다른 PowerShell 창에서:
```powershell
.\tools\run-llama-server.ps1
```
앱 → 설정 → 번역 엔진 → "Hy-MT3 · llama-server" → 연결 확인.
폰에서 PC 의 서버를 쓰려면 `.\tools\run-llama-server.ps1 -Lan` 으로 띄우고, 앱 설정의 주소를 `http://<PC IP>:8080` 으로 바꿉니다.

**번역 품질 평가**:
```powershell
poc\.venv\Scripts\python poc\eval_mt.py --label 1.8B-Q4
```
`poc\results\` 에 결과 CSV 와 블라인드 평가표(xlsx)가 생깁니다. `poc\testsets\ko_zh_sample.csv` 의 doubao 열에
도우바오 번역을 붙여 넣으면 함께 비교됩니다. 실제로 쓰는 문장을 테스트셋에 계속 추가하세요.

**작업 끝낼 때** (직접 고친 것이 있으면):
```powershell
git add -A
git commit -m "무엇을 했는지"
git push
```
다른 PC에서는 다음 작업 시작 때 `update.ps1` 이 이 변경을 받아옵니다.

## 버전을 바꾸고 싶을 때

`tools\setup\versions.json` 만 고쳐서 커밋 → 두 PC 모두 pull 후 `setup-windows.ps1` 실행.
직접 `flutter upgrade` 같은 명령으로 올리면 두 PC 가 어긋나므로 하지 않습니다.

## 웹으로 빌드할 때

중국에서는 구글 CDN(gstatic)이 막혀 있으므로 반드시 `flutter build web --no-web-resources-cdn` 으로 빌드합니다.
