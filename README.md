# 한중 통번역 앱 (hanzh-translator)

한국어·중국어·영어 통번역 앱. 번역·음성 인식이 모두 기기 안에서 처리되어 API 키가 필요 없습니다.
기획서: [docs/AI_통번역앱_최종기획서.pdf](docs/AI_통번역앱_최종기획서.pdf)

| 기능 | 엔진 | 상태 |
|---|---|---|
| 번역 (한↔중 최우선) | Tencent Hy-MT3 1.8B(빠름) / 7B(고품질, PC 권장) · Qwen3.5 4B · llama.cpp 내장 · 모델 미리 불러오기 · GPU(Vulkan) 사용 (Windows 에서는 7B·Qwen 파일을 PDF 번역기와 `%LOCALAPPDATA%\AIModels` 에서 같이 씀) | 완료 |
| 커스텀 단어장 | TXT·CSV 불러오기(끌어다 놓기)·저장, Windows 는 파일 연결로 자동 다시 읽기, Hy-MT3 프롬프트 + 반영 여부 검사 | 완료 |
| 숫자 검증 | 원문·번역문 숫자 비교 | 완료 |
| 실시간 통역 | 마이크 → 언어 자동 판별 → 번역 → 음성 출력, 상대 언어 자동 전환 | 완료 |
| 문장 통역 | 폰 위아래·PC 좌우 분할, 각자 마이크 눌러 말하기, 되번역 확인 | 완료 |
| 음성 인식 | SenseVoice(한중영+언어 판별) + Whisper small(한국어 재인식) · Silero VAD · sherpa-onnx | 완료 |
| 음성 출력 | 지금은 OS 기본 음성 → CosyVoice 2 | 기본 음성 동작 |
| 문서 번역 Word(.docx)·PPT(.pptx) | 문단 글자만 교체, 서식·표·그림 유지 | 완료 |
| 문서 번역 PDF | 글자 위치 읽기(없으면 OCR) → 같은 자리에 번역문 → PDF | 완료 |
| 이미지 번역 | 문자 인식(Windows 내장 OCR · Android 는 앱 내장 ML Kit 한중영) → 같은 자리에 번역문 → PNG | 완료 |
| 문서·이미지 번역 방향 | 중·영 → 한, 한 → 중·영 모두. 파일 언어를 보고 방향 자동 선택, 목표 언어 글꼴 지정 | 완료 |
| 회의 기록·수업 정리 | 녹음+실시간 받아쓰기·번역, 화자 구분(pyannote+3D-Speaker), Qwen3 AI 정리, Word·PDF·TXT·SRT, 녹음 파일 가져오기(WAV·mp3·m4a·aac·flac 등) | 완료 |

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

### 음성 인식 · 회의 기록 쓰는 법

1. 앱 → **설정 → 음성 인식** 에서 모델을 받습니다.
   - 음성 인식 (SenseVoice, 약 160MB) — **필수**
   - 한국어 정밀 인식 (Whisper small, 약 400MB) — 한국어 띄어쓰기·받아쓰기 품질이 좋아짐
   - 화자 구분 (약 30MB) — 회의에서 누가 말했는지 나눔
2. 회의록·수업 노트 AI 정리를 쓰려면 **설정 → AI 정리** 에서 정리 모델(Qwen3, 약 1.1GB)도 받습니다.
3. **통역 탭**
   - 실시간 통역: "실시간 통역 시작" → 그냥 말하면 언어를 알아듣고 통역합니다. 들린 외국어로 상대 언어가 자동으로 바뀝니다 (자물쇠로 고정 가능).
     앱이 음성으로 말하는 동안에는 마이크 소리를 버려서 자기 목소리를 다시 통역하지 않습니다.
   - 문장 통역: 각자 자기 칸의 마이크를 누르고 말한 뒤 다시 누르면 번역됩니다.
   - 말풍선: 다시 듣기 · 되번역 확인 · 복사. 💾 버튼으로 대화를 기록 탭에 저장합니다.
4. **기록 탭**: 회의 녹음 / 수업 녹음 / WAV 파일 가져오기 → 받아쓰기 + 한국어 번역 → (회의) 화자 구분 →
   상세 화면에서 문장 고치기·화자 이름·다시 듣기 → **AI 정리** → **내보내기**(Word · PDF · TXT · SRT, 한국어만/원문+한국어/원문만).

주의: 녹음 중에는 앱 화면을 켜 둔 채로 두세요 (화면이 꺼지지 않게 해 둠). 다른 앱으로 넘어가면 녹음이 멈출 수 있습니다.
가져오기는 지금은 WAV 만 됩니다 (mp3·m4a 는 PC 에서 WAV 로 바꿔서).

### 안드로이드 서명 키 (한 번만)

키가 없으면 CI 가 임시 키로 서명해서, 새 버전을 깔 때마다 기존 앱을 지워야 합니다. Windows PC 에서 한 번:

```powershell
powershell -ExecutionPolicy Bypass -File tools\make-android-key.ps1
```

키를 `%USERPROFILE%\hanzh-keys` 에 만들고 (저장소에는 안 올라감), GitHub → Settings → Secrets 화면을 열어
`ANDROID_KEYSTORE_B64`, `ANDROID_KEYSTORE_PASSWORD` 두 값을 차례로 클립보드에 넣어 줍니다. 붙여넣고 저장만 하면 됩니다.
그 폴더는 꼭 따로 백업하세요.

설치 파일은 main 에 push 할 때마다 GitHub Actions 가 새로 만듭니다 (`.github/workflows/build-installers.yml`).
앱 버전(`app/pubspec.yaml` 의 version)을 올리면 새 Release 가 생기고, 같은 버전이면 설치 파일만 교체됩니다.

## 폴더

```
app/            Flutter 앱 (Android · iOS · Windows · 웹)
  lib/core/       언어 감지, Hy-MT3 프롬프트, 단어장, 숫자 검증, 설정
  lib/engines/    번역 엔진(llama-server · 모의), 음성 출력
  lib/speech/     음성 인식(sherpa-onnx 작업 스레드), 마이크, 모델 받기
  lib/records/    회의 기록 저장·내보내기(docx·pdf·txt·srt)·AI 정리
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
