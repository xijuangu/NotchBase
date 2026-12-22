; Source paths, version and output folder come from Build.ps1.
#define ProgId "NotchBase.SharedCard"
#define PluginId "NotchBase.NativePlugin"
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
; Register both formats. Supply a first handler only when no other application has claimed it.
Root: HKCU; Subkey: "Software\Classes\{#ProgId}"; ValueType: string; ValueData: "NotchBase 共享卡片"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\DefaultIcon"; ValueType: string; ValueData: """{app}\NotchBase.exe"",0"
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\shell\open\command"; ValueType: string; ValueData: """{app}\NotchBase.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.notchmodule"; ValueType: string; ValueData: "{#ProgId}"; Flags: createvalueifdoesntexist uninsdeletekeyifempty; Check: NoModuleHandler('.notchmodule')
Root: HKCU; Subkey: "Software\Classes\.notchmodule\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\Classes\{#PluginId}"; ValueType: string; ValueData: "NotchBase 原生模块"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#PluginId}\DefaultIcon"; ValueType: string; ValueData: """{app}\NotchBase.exe"",0"
Root: HKCU; Subkey: "Software\Classes\{#PluginId}\shell\open\command"; ValueType: string; ValueData: """{app}\NotchBase.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Classes\.notchplugin"; ValueType: string; ValueData: "{#PluginId}"; Flags: createvalueifdoesntexist uninsdeletekeyifempty; Check: NoModuleHandler('.notchplugin')
Root: HKCU; Subkey: "Software\Classes\.notchplugin\OpenWithProgids"; ValueType: string; ValueName: "{#PluginId}"; ValueData: ""; Flags: uninsdeletevalue uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe"; ValueType: string; ValueName: "FriendlyAppName"; ValueData: "NotchBase"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe\SupportedTypes"; ValueType: string; ValueName: ".notchmodule"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe\SupportedTypes"; ValueType: string; ValueName: ".notchplugin"; ValueData: ""
Root: HKCU; Subkey: "Software\Classes\Applications\NotchBase.exe\shell\open\command"; ValueType: string; ValueData: """{app}\NotchBase.exe"" ""%1"""
Root: HKCU; Subkey: "Software\NotchBase"; Flags: uninsdeletekeyifempty
Root: HKCU; Subkey: "Software\NotchBase\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "NotchBase"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\NotchBase\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "预览、安装和管理共享卡片与原生模块"
Root: HKCU; Subkey: "Software\NotchBase\Capabilities\FileAssociations"; ValueType: string; ValueName: ".notchmodule"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\NotchBase\Capabilities\FileAssociations"; ValueType: string; ValueName: ".notchplugin"; ValueData: "{#PluginId}"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "NotchBase"; ValueData: "Software\NotchBase\Capabilities"; Flags: uninsdeletevalue

[Run]
Filename: "{app}\NotchBase.exe"; Description: "打开 NotchBase"; Flags: nowait postinstall skipifsilent

[Messages]
SetupAppTitle=安装
SetupWindowTitle=安装 %1
UninstallAppTitle=卸载
UninstallAppFullTitle=卸载 %1
SetupAppRunningError=%1 正在运行。请保存更改，右键点击任务栏通知区域的 %1 图标并退出，再点击「确定」继续安装。
UninstallAppRunningError=%1 正在运行。请保存更改，右键点击任务栏通知区域的 %1 图标并退出，再点击「确定」继续卸载。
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
ReadyLabel1=仅为当前 Windows 用户安装。升级会保留布局、模块设置和本机记录。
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
StatusCreateRegistryEntries=正在注册模块文件…
StatusSavingUninstall=正在保存卸载信息…
StatusRunProgram=正在完成安装…
FinishedHeadingLabel=NotchBase 已安装
FinishedLabel=首次使用时，点击屏幕顶部的灵动岛展开面板。也可点击任务栏通知区域的 NotchBase 图标。
FinishedLabelNoIcons=点击屏幕顶部的灵动岛或任务栏通知区域的 NotchBase 图标展开面板。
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

function NoModuleHandler(Extension: String): Boolean;
var
  Handler: String;
begin
  Result := not RegQueryStringValue(HKCR, Extension, '', Handler);
end;

procedure RemoveHandler(Extension, ProgId: String);
var
  Path, Handler: String;
begin
  Path := 'Software\Classes\' + Extension;
  if RegQueryStringValue(HKCU, Path, '', Handler) and (Handler = ProgId) then
    RegDeleteValue(HKCU, Path, '');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
begin
  Result := '';
  if CheckForMutexes('{#AppMutexName}') then
    Result := '请右键点击任务栏通知区域的 NotchBase 图标，选择「退出 NotchBase」后继续安装。';
end;

function OwnTransaction(Name, Base: String): Boolean;
var
  I, Start: Integer;
begin
  Result := False;
  Start := Length(Base) + 2;
  if Length(Name) <> Length(Base) + 37 then exit;
  if Copy(Name, 1, Start - 1) <> Base + '.' then exit;
  if Copy(Name, Start + 32, 4) <> '.tmp' then exit;
  for I := Start to Start + 31 do
    if Pos(Copy(Name, I, 1), '0123456789abcdefABCDEF') = 0 then exit;
  Result := True;
end;

function OwnProfileRecord(Name: String): Boolean;
begin
  Result := (Name = 'settings.json') or (Name = 'settings.recovered.json') or
    (Name = 'file-shelf.json') or (Name = 'text-shelf.json') or
    OwnTransaction(Name, 'settings.json') or OwnTransaction(Name, 'file-shelf.json') or
    OwnTransaction(Name, 'text-shelf.json');
end;

function OwnPlugin(Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  if Length(Name) <> 64 + Length('.notchplugin') then exit;
  if Copy(Name, 65, Length('.notchplugin')) <> '.notchplugin' then exit;
  for I := 1 to 64 do
    if Pos(Copy(Name, I, 1), '0123456789abcdef') = 0 then exit;
  Result := True;
end;

{ Match the private package store. Avoid following junctions or sweeping other files. }
function RemovePlugins(Folder: String): Boolean;
var
  Item: TFindRec;
begin
  Result := True;
  if not DirExists(Folder) then exit;
  if (FileAttributes(Folder) and $400) <> 0 then begin
    Result := False;
    exit;
  end;
  if FindFirst(Folder + '\*.notchplugin', Item) then begin
    try
      repeat
        if ((Item.Attributes and $410) = 0) and OwnPlugin(Item.Name) then
          if not DeleteFile(Folder + '\' + Item.Name) then Result := False;
      until not FindNext(Item);
    finally
      FindClose(Item);
    end;
  end;
  RemoveDir(Folder);
end;

function RemoveProfile: Boolean;
var
  Folder, Guard: String;
  Attrs: Cardinal;
  Lease: TFileStream;
  Item: TFindRec;
begin
  Result := False;
  Folder := ExpandConstant('{localappdata}\NotchBase');
  { Preserve unrelated files and skip junctions, including redirects of the profile folder. }
  if not DirExists(Folder) then exit;
  if (FileAttributes(Folder) and $400) <> 0 then exit;
  Guard := Folder + '\profile.lock';
  Attrs := FileAttributes(Guard);
  if (Attrs <> $FFFFFFFF) and ((Attrs and $410) <> 0) then exit;
  if not FileExists(Guard) then
    if not SaveStringToFile(Guard, '', True) then exit;
  if (FileAttributes(Guard) and $400) <> 0 then exit;
  try
    { Same exclusive file as StateStore.Update, including across desktop sessions. }
    Lease := TFileStream.Create(Guard, $12); { fmOpenReadWrite or fmShareExclusive }
  except
    exit;
  end;
  try
    if Lease.Size <> 0 then exit;
    Result := RemovePlugins(Folder + '\Plugins');
    if FindFirst(Folder + '\*', Item) then begin
      try
        repeat
          if ((Item.Attributes and $410) = 0) and OwnProfileRecord(Item.Name) then
            if not DeleteFile(Folder + '\' + Item.Name) then Result := False;
        until not FindNext(Item);
      finally
        FindClose(Item);
      end;
    end;
  finally
    Lease.Free;
  end;
  DeleteFile(Guard);
  RemoveDir(Folder);
end;

function OwnStartupCommand(Command: String): Boolean;
var
  Executable, Expected: String;
  Prefix: String;
begin
  Result := False;
  Command := Trim(Command);
  if Length(Command) <= 10 then exit;
  if CompareText(Copy(Command, Length(Command) - 9, 10), ' --startup') <> 0 then exit;
  Executable := Trim(Copy(Command, 1, Length(Command) - 10));
  if Length(Executable) <= 1 then exit;
  if (Executable[1] = '"') and
     (Executable[Length(Executable)] = '"') then
    Executable := Copy(Executable, 2, Length(Executable) - 2);
  StringChangeEx(Executable, '/', '\', True);
  Prefix := '%LOCALAPPDATA%\';
  if CompareText(Copy(Executable, 1, Length(Prefix)), Prefix) = 0 then
    Executable := AddBackslash(ExpandConstant('{localappdata}')) +
      Copy(Executable, Length(Prefix) + 1, Length(Executable));
  Prefix := '%USERPROFILE%\';
  if CompareText(Copy(Executable, 1, Length(Prefix)), Prefix) = 0 then
    Executable := AddBackslash(GetEnv('USERPROFILE')) +
      Copy(Executable, Length(Prefix) + 1, Length(Executable));
  Expected := ExpandConstant('{app}\NotchBase.exe');
  Result := CompareText(Executable, Expected) = 0;
end;

procedure RemoveStartup(View: String);
var
  Command: String;
  Found, Deleted: Boolean;
begin
  if View = 'HKCU64' then
    Found := RegQueryStringValue(HKCU64, RunKey, 'NotchBase', Command)
  else
    Found := RegQueryStringValue(HKCU32, RunKey, 'NotchBase', Command);
  if not Found then
    Log('NotchBase Run ' + View + ': absent')
  else if not OwnStartupCommand(Command) then
    Log('NotchBase Run ' + View + ': kept different command')
  else begin
    if View = 'HKCU64' then
      Deleted := RegDeleteValue(HKCU64, RunKey, 'NotchBase')
    else
      Deleted := RegDeleteValue(HKCU32, RunKey, 'NotchBase');
    if Deleted then
      Log('NotchBase Run ' + View + ': removed this installation')
    else
      Log('NotchBase Run ' + View + ': delete failed');
  end;
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
var
  Purge: Boolean;
  Folder, Question: String;
begin
  { This step follows the confirmation and AppMutex check, while the install path still exists. }
  if CurUninstallStep = usUninstall then begin
    RemoveHandler('.notchmodule', '{#ProgId}');
    RemoveHandler('.notchplugin', '{#PluginId}');
    RemoveStartup('HKCU64');
    RemoveStartup('HKCU32');
  end;
  if CurUninstallStep <> usPostUninstall then exit;
  Log('NotchBase profile: post-uninstall');
  Folder := ExpandConstant('{localappdata}\NotchBase');
  if not DirExists(Folder) then exit;
  if UninstallSilent then
    Purge := ExpandConstant('{param:CLEANPROFILE|0}') = '1'
  else begin
    Question := '同时清除本机设置和已安装的模块吗？';
    if FileExists(Folder + '\file-shelf.json') or FileExists(Folder + '\text-shelf.json') then
      Question := '同时清除本机设置、已安装的模块和旧版暂存记录吗？' + #13#10 + '原文件会保留。';
    Purge := MsgBox(Question + #13#10 + '选择「否」可保留这些数据，供重装后使用。',
      mbConfirmation, MB_YESNO or MB_DEFBUTTON2) = IDYES;
  end;
  if Purge then begin
    if RemoveProfile then
      Log('NotchBase profile: cleanup complete')
    else begin
      Log('NotchBase profile: cleanup incomplete');
      if not UninstallSilent then
        MsgBox('部分本机记录仍在使用或需要访问权限。请关闭其他会话中的 NotchBase，再检查此目录。' + #13#10 +
          Folder, mbInformation, MB_OK);
    end;
  end else
    Log('NotchBase profile: retained');
end;
