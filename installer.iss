#define AppName "RMRP Assistant"
#ifndef AppVersion
  #define AppVersion "2.3.0"
#endif
#define AppExe "RMRPAssistant.exe"

[Setup]
AppId={{B7C1E5A2-4D1F-4C8E-9A57-3F2D8E6A1C42}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher=RMRP Assistant
VersionInfoVersion={#AppVersion}
VersionInfoDescription=Установщик {#AppName}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
OutputDir=installer_output
OutputBaseFilename=RMRPAssistant_Setup
SetupIconFile=app.ico
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
Compression=lzma2/ultra
SolidCompression=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
WizardImageFile=installer_assets\wizard_100.bmp,installer_assets\wizard_150.bmp,installer_assets\wizard_200.bmp
WizardSmallImageFile=installer_assets\wizard_small_100.bmp,installer_assets\wizard_small_150.bmp,installer_assets\wizard_small_200.bmp
DisableProgramGroupPage=yes
DisableDirPage=auto
DisableReadyPage=no
ShowLanguageDialog=no
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Messages]
WelcomeLabel1=Добро пожаловать в {#AppName}
WelcomeLabel2=Помощник по правилам RMRP, сервер «Патрики».%n%nОпиши ситуацию и получи короткий ответ: что делать, какое правило и какой штраф.%n%nПрограмма справочная: она не трогает игру и не нажимает клавиши за тебя.%n%nУстановка займёт меньше минуты.
FinishedHeadingLabel=Готово
FinishedLabel={#AppName} установлен.%n%nДальше: открой «Настройки», вставь API-ключ и загрузи правила кнопкой «Загрузить правила RMRP».

[InstallDelete]
; Чистим следы прежнего названия при обновлении поверх старой версии
Type: files; Name: "{app}\RMPAssistant.exe"
Type: files; Name: "{autodesktop}\RMP Assistant.lnk"
Type: files; Name: "{autoprograms}\RMP Assistant.lnk"
Type: files; Name: "{userstartup}\RMP Assistant.lnk"
; Сборка onedir: убираем библиотеки прежней версии, чтобы они не смешивались с новыми
Type: filesandordirs; Name: "{app}\_internal"

[Tasks]
Name: "desktopicon"; Description: "Создать ярлык на рабочем столе"; Flags: checkedonce
Name: "autostart"; Description: "Запускать вместе с Windows"; Flags: unchecked

[Files]
Source: "dist\RMRPAssistant\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon
Name: "{userstartup}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: autostart

[Run]
Filename: "{app}\{#AppExe}"; Description: "Запустить {#AppName}"; Flags: nowait postinstall skipifsilent
; После обновления из программы (параметр /relaunch=1) запускаем её снова
Filename: "{app}\{#AppExe}"; Flags: nowait runasoriginaluser; Check: RelaunchRequested

[Code]
function RelaunchRequested: Boolean;
begin
  Result := ExpandConstant('{param:relaunch|0}') = '1';
end;

// При удалении спрашиваем, убирать ли базу правил и настройки (папка в %APPDATA%).
procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  DataDir: String;
begin
  if CurUninstallStep = usPostUninstall then
  begin
    DataDir := ExpandConstant('{userappdata}\RMPAssistant');
    if DirExists(DataDir) and (not UninstallSilent) then
      if MsgBox('Удалить также базу правил и настройки?' + #13#10 + DataDir + #13#10#13#10 +
                'API-ключ хранится в диспетчере учётных данных Windows. Его можно стереть кнопкой «Удалить все данные» в настройках программы.',
                mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES then
        DelTree(DataDir, True, True, True);
  end;
end;
