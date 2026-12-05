; Windows 설치 프로그램 (Inno Setup 6). GitHub Actions 가 빌드한다.
; 관리자 권한 없이 사용자 폴더에 설치된다.
#ifndef AppVersion
  #define AppVersion "0.1.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\app\build\windows\x64\runner\Release"
#endif

[Setup]
AppId={{6C1F0E5A-4C2B-4E52-9D1A-8E3B7A1D2F40}
AppName=Hanzh Translator
AppVerName=Hanzh Translator {#AppVersion}
AppVersion={#AppVersion}
AppPublisher=hanzh
DefaultDirName={localappdata}\Programs\HanzhTranslator
DefaultGroupName=Hanzh Translator
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=HanzhTranslator-Setup-{#AppVersion}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\hanzh_translator.exe
CloseApplications=yes

[Languages]
#ifdef KOREAN
Name: "korean"; MessagesFile: "compiler:Languages\Korean.isl"
#endif
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\한중 통번역"; Filename: "{app}\hanzh_translator.exe"
Name: "{group}\{cm:UninstallProgram,Hanzh Translator}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\한중 통번역"; Filename: "{app}\hanzh_translator.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\hanzh_translator.exe"; Description: "{cm:LaunchProgram,한중 통번역}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{cmd}"; Parameters: "/C taskkill /F /IM llama-server.exe"; Flags: runhidden; RunOnceId: "KillLlama"
