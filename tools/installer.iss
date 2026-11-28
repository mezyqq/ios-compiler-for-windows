; Inno Setup script for ipab. Built by tools\package.ps1:
;   ISCC /DAppVer=1.0.0 /DSrcDir=<staged folder> /DOutDir=<folder> tools\installer.iss
; Per-user install, no admin rights: %LOCALAPPDATA%\Programs\ipab

#ifndef AppVer
  #define AppVer "1.0.0"
#endif
#ifndef SrcDir
  #define SrcDir "..\releases\stage"
#endif
#ifndef OutDir
  #define OutDir "..\releases"
#endif

[Setup]
AppId={{5B7C2E1A-9D44-4F7B-A3E0-1D6A2C9F0B11}
AppName=ipab
AppVersion={#AppVer}
AppVerName=ipab {#AppVer}
AppPublisher=mezyqq
AppPublisherURL=https://github.com/mezyqq/ios-compiler-for-windows
AppSupportURL=https://github.com/mezyqq/ios-compiler-for-windows/issues
DefaultDirName={localappdata}\Programs\ipab
DefaultGroupName=ipab
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
OutputDir={#OutDir}
OutputBaseFilename=ipab-{#AppVer}-setup
SetupIconFile={#SrcDir}\assets\ipab.ico
UninstallDisplayIcon={app}\ipab-gui.exe
LicenseFile={#SrcDir}\LICENSE
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
ChangesEnvironment=yes

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "ru"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "uk"; MessagesFile: "compiler:Languages\Ukrainian.isl"
Name: "pl"; MessagesFile: "compiler:Languages\Polish.isl"
Name: "de"; MessagesFile: "compiler:Languages\German.isl"
Name: "fr"; MessagesFile: "compiler:Languages\French.isl"
Name: "es"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "pt"; MessagesFile: "compiler:Languages\BrazilianPortuguese.isl"

[CustomMessages]
AddPath=Add ipab to PATH (so "ipab" works in any terminal)
RunSetup=Download clang and the iOS SDK now (setup, about 10 minutes)
OpenGui=Open ipab
ru.AddPath=Добавить ipab в PATH (чтобы команда ipab работала в любом терминале)
ru.RunSetup=Скачать clang и iOS SDK сейчас (setup, минут 10)
ru.OpenGui=Открыть ipab
uk.AddPath=Додати ipab у PATH (щоб команда ipab працювала в будь-якому терміналі)
uk.RunSetup=Завантажити clang та iOS SDK зараз (setup, хвилин 10)
uk.OpenGui=Відкрити ipab
pl.AddPath=Dodaj ipab do PATH (polecenie ipab w każdym terminalu)
pl.RunSetup=Pobierz teraz clang i iOS SDK (setup, około 10 minut)
pl.OpenGui=Otwórz ipab

[Tasks]
Name: "path"; Description: "{cm:AddPath}"
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SrcDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Dirs]
; what setup downloads later stays when the app is updated
Name: "{app}\sdks"
Name: "{app}\toolchains"

[Icons]
Name: "{group}\ipab"; Filename: "{app}\ipab-gui.exe"; WorkingDir: "{app}"
Name: "{group}\ipab setup"; Filename: "{app}\setup.cmd"; WorkingDir: "{app}"; IconFilename: "{app}\assets\ipab.ico"
Name: "{group}\{cm:UninstallProgram,ipab}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\ipab"; Filename: "{app}\ipab-gui.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\setup.cmd"; WorkingDir: "{app}"; Description: "{cm:RunSetup}"; Flags: postinstall skipifsilent unchecked
Filename: "{app}\ipab-gui.exe"; WorkingDir: "{app}"; Description: "{cm:OpenGui}"; Flags: postinstall skipifsilent nowait

[UninstallDelete]
Type: filesandordirs; Name: "{app}\toolchains"
Type: filesandordirs; Name: "{app}\cache"
Type: filesandordirs; Name: "{app}\sdks"

[Code]
const EnvKey = 'Environment';

function PathHas(P, Dir: string): Boolean;
begin
  Result := Pos(';' + Lowercase(Dir) + ';', ';' + Lowercase(P) + ';') > 0;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var P, D: string;
begin
  if (CurStep = ssPostInstall) and WizardIsTaskSelected('path') then begin
    D := ExpandConstant('{app}');
    if not RegQueryStringValue(HKCU, EnvKey, 'Path', P) then P := '';
    if not PathHas(P, D) then begin
      if (P <> '') and (Copy(P, Length(P), 1) <> ';') then P := P + ';';
      RegWriteExpandStringValue(HKCU, EnvKey, 'Path', P + D);
    end;
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var P, D: string; i: Integer;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  D := ExpandConstant('{app}');
  if not RegQueryStringValue(HKCU, EnvKey, 'Path', P) then exit;
  P := ';' + P + ';';
  i := Pos(';' + Lowercase(D) + ';', Lowercase(P));
  if i = 0 then exit;
  Delete(P, i, Length(D) + 1);
  P := Copy(P, 2, Length(P) - 2);
  RegWriteExpandStringValue(HKCU, EnvKey, 'Path', P);
end;
