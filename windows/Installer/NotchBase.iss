; Source paths, version and output folder come from Build.ps1.
#define ProgId "NotchBase.SharedCard"
#define AppMutexName "Local\NotchBase.Desktop.2"

[Setup]
AppId=dev.notchbase.desktop
AppName=NotchBase
AppVersion={#ProductVersion}
AppPublisher=xijuangu
AppPublisherURL=https://github.com/xijuangu/NotchBase
AppSupportURL=https://github.com/xijuangu/NotchBase/issues
AppUpdatesURL=https://github.com/xijuangu/NotchBase/releases
VersionInfoVersion={#ProductVersion}.0
DefaultDirName={localappdata}\Programs\NotchBase
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.22000
SetupIconFile=..\NotchBase\Assets\NotchBase.ico
UninstallDisplayIcon={app}\NotchBase.exe
OutputBaseFilename=NotchBase-v{#ProductVersion}-Windows-x64-Setup
WizardStyle=modern
DisableDirPage=yes
DisableProgramGroupPage=yes
UsePreviousAppDir=no
ChangesAssociations=yes
AppMutex={#AppMutexName}
SetupMutex=Local\NotchBase.Installer
CloseApplications=no
RestartApplications=no
Compression=lzma2
SolidCompression=yes

[Files]
Source: "{#Payload}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\NotchBase"; Filename: "{app}\NotchBase.exe"

[Registry]
; Register as a candidate. Windows remembers the user's choice.
Root: HKCU; Subkey: "Software\Classes\{#ProgId}"; ValueType: string; ValueData: "NotchBase 共享卡片"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\DefaultIcon"; ValueType: string; ValueData: """{app}\NotchBase.exe"",0"
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\shell\open\command"; ValueType: string; ValueData: """{app}\NotchBase.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.notchmodule"; Flags: uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\Classes\.notchmodule\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "NotchBase"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe\SupportedTypes"; ValueType: string; ValueName: ".notchmodule"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe\shell\open\command"; ValueType: string; ValueData: """{app}\NotchBase.exe"" ""%1"""
Root: HKCU; Subkey: "Software\NotchBase"; Flags: uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\NotchBase\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "NotchBase"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\NotchBase\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "预览、导入和管理 NotchBase 共享卡片"
Root: HKCU; Subkey: "Software\NotchBase\Capabilities\FileAssociations"; ValueType: string; ValueName: ".notchmodule"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "NotchBase"; ValueData: "Software\NotchBase\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\NotchBase.exe"; Description: "打开 NotchBase"; Flags: nowait postinstall skipifsilent

[Messages]
SetupAppTitle=安装
SetupWindowTitle=安装 %1
UninstallAppTitle=卸载
UninstallAppFullTitle=卸载 %1
SetupAppRunningError=%1 正在运行。请保存正在编辑的内容，从托盘退出 %1 后点「确定」继续安装。
UninstallAppRunningError=%1 正在运行。请保存正在编辑的内容，从托盘退出 %1 后点「确定」继续卸载。
ExitSetupTitle=退出安装
ExitSetupMessage=安装还未完成。现在退出吗？
ButtonInstall=安装
ButtonOK=确定
ButtonCancel=取消
ButtonYes=是
ButtonNo=否
ButtonFinish=完成
ButtonNext=下一步
ButtonBack=上一步
WizardReady=安装 NotchBase
ReadyLabel1=安装到当前 Windows 账户。升级会保留你的模块、布局和暂存列表。
ReadyLabel2a=点击「安装」继续。
ReadyLabel2b=点击「安装」继续。
ReadyMemoDir=安装位置
WizardPreparing=准备安装
PreparingDesc=正在检查安装环境…
WizardInstalling=正在安装
InstallingLabel=正在为当前账户安装 [name]。
StatusCreateDirs=正在准备目录…
StatusExtractFiles=正在复制文件…
StatusCreateIcons=正在创建开始菜单入口…
StatusCreateRegistryEntries=正在注册共享卡片…
StatusSavingUninstall=正在保存卸载信息…
StatusRunProgram=正在完成安装…
FinishedHeadingLabel=NotchBase 已安装
FinishedLabel=将鼠标移到屏幕顶部中央，稍作停留即可展开面板。也可以从系统托盘打开设置。
FinishedLabelNoIcons=将鼠标移到屏幕顶部中央，稍作停留即可展开面板。
ClickFinish=点击「完成」关闭安装窗口。
ConfirmUninstall=确认卸载 %1 吗？
UninstallStatusLabel=正在卸载 %1。
StatusUninstalling=正在卸载 %1…
UninstalledAll=%1 已卸载。

[Code]
const
  RunKey = 'Software\Microsoft\Windows\CurrentVersion\Run';

function FileAttributes(Path: String): Cardinal;
  external 'GetFileAttributesW@kernel32.dll stdcall';

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if CheckForMutexes('{#AppMutexName}') then
    Result := '请先从系统托盘退出 NotchBase，再继续安装。';
end;

procedure RemoveProfile;
var
  Folder: String;
begin
  Folder := ExpandConstant('{localappdata}\NotchBase');
  { Preserve unrelated files and skip junctions, including redirects of the profile folder. }
  if not DirExists(Folder) then exit;
  if (FileAttributes(Folder) and $400) <> 0 then exit;
  DeleteFile(Folder + '\settings.json');
  DeleteFile(Folder + '\file-shelf.json');
  DeleteFile(Folder + '\text-shelf.json');
  RemoveDir(Folder);
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Command: String;
  Purge: Boolean;
begin
  if CurUninstallStep <> usPostUninstall then exit;
  if RegQueryStringValue(HKCU, RunKey, 'NotchBase', Command) and
     (CompareText(Command, ExpandConstant('"{app}\NotchBase.exe" --startup')) = 0) then
    RegDeleteValue(HKCU, RunKey, 'NotchBase');

  if not DirExists(ExpandConstant('{localappdata}\NotchBase')) then exit;
  if UninstallSilent then
    Purge := ExpandConstant('{param:CLEANPROFILE|0}') = '1'
  else
    Purge := MsgBox('同时清除本机设置、已安装的共享卡片和两份暂存列表吗？' + #13#10 +
      '选择「否」可在重新安装后继续使用。原文件会保留。', mbConfirmation,
      MB_YESNO or MB_DEFBUTTON2) = IDYES;
  if Purge then RemoveProfile;
end;
