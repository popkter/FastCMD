#define MyAppName "FastCmd"
#define MyAppDisplayName "FastCmd"
#define MyAppExeName "FastCmd.exe"
#define MyAppUserModelId "FastCmd.Desktop"
#define MyAppPublisher "FastCmd"
#ifndef Edition
#define Edition "Bundled"
#endif
#ifndef OutputName
#define OutputName "FastCmd-windows-x64-Setup"
#endif
#ifndef MyAppVersion
#define MyAppVersion "0.0.0"
#endif
#ifndef MyAppVersionInfoVersion
#define MyAppVersionInfoVersion "0.0.0.0"
#endif

[Setup]
AppId={{2D39A497-EC7D-4A4E-A09F-5CC3768725B4}
AppName={#MyAppDisplayName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
#if VER >= 0x06070000
; PrivilegesRequired=lowest installs per-user; inheriting RedirectionGuard into
; postinstall FastCmd.exe blocks user-created NTFS junctions such as Scoop shims.
RedirectionGuard=no
#endif
OutputDir=..\dist
OutputBaseFilename={#OutputName}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
SetupIconFile=..\resources\icons\app-icon.ico
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\{#MyAppExeName}
; Restart Manager requests a graceful shutdown first and can close legacy
; tray applications that ignore the request, after installer confirmation.
CloseApplications=force
RestartApplications=no
SetupLogging=yes
UsePreviousAppDir=yes
ChangesEnvironment=no
VersionInfoVersion={#MyAppVersionInfoVersion}
VersionInfoCompany={#MyAppPublisher}
VersionInfoDescription={#MyAppDisplayName} 安装程序
VersionInfoProductName={#MyAppDisplayName}

[Tasks]
Name: "desktopicon"; Description: "创建桌面快捷方式"; GroupDescription: "附加任务："; Flags: unchecked

[Files]
Source: "..\dist\FastCmd-Stage\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\build\edition-{#Edition}.json"; DestDir: "{app}"; DestName: "edition.json"; Flags: ignoreversion
#if Edition == "Bundled"
Source: "..\build\plugin-seeds\python\*"; DestDir: "{code:PluginDataDirectory}\plugins\python\seed\runtime"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "..\build\plugin-seeds\python-package.json"; DestDir: "{code:PluginDataDirectory}\plugins\python\seed"; DestName: "package.json"; Flags: ignoreversion uninsneveruninstall
Source: "..\build\plugin-seeds\scrcpy\*"; DestDir: "{code:PluginDataDirectory}\plugins\android\seed\runtime"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "..\build\plugin-seeds\android-package.json"; DestDir: "{code:PluginDataDirectory}\plugins\android\seed"; DestName: "package.json"; Flags: ignoreversion uninsneveruninstall
Source: "..\build\plugin-seeds\powershell\*"; DestDir: "{code:PluginDataDirectory}\plugins\powershell\seed\runtime"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "..\build\plugin-seeds\powershell-package.json"; DestDir: "{code:PluginDataDirectory}\plugins\powershell\seed"; DestName: "package.json"; Flags: ignoreversion uninsneveruninstall
Source: "..\build\plugin-seeds\ffmpeg\*"; DestDir: "{code:PluginDataDirectory}\plugins\ffmpeg\seed\runtime"; Flags: ignoreversion recursesubdirs createallsubdirs uninsneveruninstall
Source: "..\build\plugin-seeds\ffmpeg-package.json"; DestDir: "{code:PluginDataDirectory}\plugins\ffmpeg\seed"; DestName: "package.json"; Flags: ignoreversion uninsneveruninstall
#endif

[InstallDelete]
; Remove only the former application-private bundled media runtime on upgrade.
; Active user-managed runtimes live in PluginDataDirectory and are preserved.
Type: filesandordirs; Name: "{app}\resources\ffmpeg"
Type: filesandordirs; Name: "{app}\runtime\ffmpeg"
Type: files; Name: "{group}\泡泡工具箱.lnk"
Type: files; Name: "{userprograms}\泡泡工具箱\泡泡工具箱.lnk"
Type: files; Name: "{autodesktop}\泡泡工具箱.lnk"
#if Edition == "Bundled"
; Avoid mixing files from different versions of an unconsumed seed.
Type: filesandordirs; Name: "{code:PluginDataDirectory}\plugins\python\seed"
Type: filesandordirs; Name: "{code:PluginDataDirectory}\plugins\android\seed"
Type: filesandordirs; Name: "{code:PluginDataDirectory}\plugins\powershell\seed"
Type: filesandordirs; Name: "{code:PluginDataDirectory}\plugins\ffmpeg\seed"
#endif

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; AppUserModelID: "{#MyAppUserModelId}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; AppUserModelID: "{#MyAppUserModelId}"; Tasks: desktopicon

[Registry]
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#MyAppUserModelId}"; ValueType: string; ValueName: "DisplayName"; ValueData: "{#MyAppDisplayName}"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\AppUserModelId\{#MyAppUserModelId}"; ValueType: string; ValueName: "IconUri"; ValueData: "{app}\resources\icons\app-icon.ico"
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\FastCmdTerminal"; ValueType: string; ValueName: ""; ValueData: "在此打开 FastCmd 终端"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\Background\shell\FastCmdTerminal\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" --terminal --cwd ""%V"""
Root: HKCU; Subkey: "Software\Classes\Directory\shell\FastCmdTerminal"; ValueType: string; ValueName: ""; ValueData: "在此打开 FastCmd 终端"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\Directory\shell\FastCmdTerminal\command"; ValueType: string; ValueName: ""; ValueData: """{app}\{#MyAppExeName}"" --terminal --cwd ""%1"""

[Run]
Filename: "{app}\{#MyAppExeName}"; Description: "启动 {#MyAppName}"; Flags: nowait postinstall skipifsilent

[Code]
function PluginDataDirectory(Param: String): String;
begin
  Result := GetEnv('FASTCMD_DATA_DIR');
  if Result = '' then Result := GetEnv('POPTOOLS_DATA_DIR');
  if Result = '' then Result := ExpandConstant('{localappdata}\FastCmd');
end;
