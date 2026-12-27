#ifndef AppVersion
  #error AppVersion is not defined (use scripts\windows\make-installer.ps1)
#endif
#ifndef SourceDir
  #error SourceDir is not defined (use scripts\windows\make-installer.ps1)
#endif
#ifndef OutputDir
  #define OutputDir "."
#endif

#ifdef TestBuild
  #define AppIdGuid "{{8f3b1c52-6d0e-4a7b-9b21-5e4c7a90d3f6}"
  #define AppTitle "gas (installer test)"
  #define OutputBase "gas-" + AppVersion + "-windows-x64-installer-test"
  #define DefaultDir "C:\gas-build\tmp\installer-test\app"
#else
  #define AppIdGuid "{{2dc0d203-1378-4f77-94c4-b82e443744e0}"
  #define AppTitle "gas"
  #define OutputBase "gas-" + AppVersion + "-windows-x64"
  #define DefaultDir "{localappdata}\Programs\gas"
#endif

[Setup]
AppId={#AppIdGuid}
AppName={#AppTitle}
AppVersion={#AppVersion}
AppPublisher=gilador
AppPublisherURL=https://github.com/gilador/gas
AppSupportURL=https://github.com/gilador/gas
AppUpdatesURL=https://github.com/gilador/gas/releases
DefaultDirName={#DefaultDir}
DisableDirPage=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64os
ArchitecturesInstallIn64BitMode=x64os
MinVersion=10.0.17763
SetupIconFile=..\Gas\Assets\gas.ico
UninstallDisplayIcon={app}\Gas.exe
UninstallDisplayName={#AppTitle}
OutputDir={#OutputDir}
OutputBaseFilename={#OutputBase}
Compression=lzma2/ultra64
SolidCompression=yes
CloseApplications=no
RestartApplications=no
AlwaysRestart=no
WizardStyle=modern

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[InstallDelete]
Type: filesandordirs; Name: "{app}\*"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Excludes: "*.pdb"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{userprograms}\{#AppTitle}"; Filename: "{app}\Gas.exe"; WorkingDir: "{app}"

[Run]
; Explorer starts gas because Setup passes RedirectionGuard on to its children, and with it gas cannot follow the links the Codex installer makes.
Filename: "{win}\explorer.exe"; Parameters: """{app}\Gas.exe"""; Description: "Start gas"; Flags: nowait postinstall skipifsilent; Check: StartAfterInstall
Filename: "{win}\explorer.exe"; Parameters: """{app}\Gas.exe"""; Flags: nowait; Check: StartSilently

[Code]
function OpenEventW(Access: Cardinal; Inherit: Boolean; Name: String): THandle; external 'OpenEventW@kernel32.dll stdcall';
function OpenMutexW(Access: Cardinal; Inherit: Boolean; Name: String): THandle; external 'OpenMutexW@kernel32.dll stdcall';
function SetEvent(Handle: THandle): Boolean; external 'SetEvent@kernel32.dll stdcall';
function CloseHandle(Handle: THandle): Boolean; external 'CloseHandle@kernel32.dll stdcall';

function StartAfterInstall: Boolean;
begin
#ifdef TestBuild
  Result := False;
#else
  Result := True;
#endif
end;

function CmdLineParamExists(Name: String): Boolean;
var
  I: Integer;
begin
  Result := False;
  for I := 1 to ParamCount do
    if CompareText(ParamStr(I), Name) = 0 then
    begin
      Result := True;
      Exit;
    end;
end;

function StartSilently: Boolean;
begin
  Result := WizardSilent and StartAfterInstall and not CmdLineParamExists('/NORUN');
end;

#ifndef TestBuild
function GasIsRunning: Boolean;
var
  H: THandle;
begin
  H := OpenMutexW($00100000, False, 'Local\gas.ui.instance');
  Result := H <> 0;
  if Result then
    CloseHandle(H);
end;

procedure StopGas;
var
  H: THandle;
  I, Code: Integer;
  Dir, Script: String;
begin
  if GasIsRunning then
  begin
    H := OpenEventW($0002, False, 'Local\gas.ui.quit');
    if H <> 0 then
    begin
      SetEvent(H);
      CloseHandle(H);
    end;
    for I := 1 to 50 do
    begin
      if not GasIsRunning then
        Break;
      Sleep(200);
    end;
  end;
  Dir := AddBackslash(ExpandConstant('{app}'));
  StringChangeEx(Dir, '''', '''''', True);
  Script := '$d = ''' + Dir + '''; Get-Process -Name Gas, gas-engine -ErrorAction SilentlyContinue | ' +
    'Where-Object { $_.Path -and $_.Path.StartsWith($d, [StringComparison]::OrdinalIgnoreCase) } | ' +
    'ForEach-Object { Stop-Process -Id $_.Id -Force -ErrorAction SilentlyContinue; [void]$_.WaitForExit(5000) }';
  Exec(ExpandConstant('{sys}\WindowsPowerShell\v1.0\powershell.exe'),
    '-NoProfile -NonInteractive -ExecutionPolicy Bypass -Command "' + Script + '"',
    '', SW_HIDE, ewWaitUntilTerminated, Code);
end;

procedure RemoveRunValue;
var
  Value: String;
begin
  if RegQueryStringValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'gas', Value) then
    if Pos(Lowercase(AddBackslash(ExpandConstant('{app}'))), Lowercase(Value)) > 0 then
      RegDeleteValue(HKCU, 'Software\Microsoft\Windows\CurrentVersion\Run', 'gas');
end;
#endif

function FolderHasFiles(Dir: String): Boolean;
var
  Rec: TFindRec;
begin
  Result := False;
  if FindFirst(AddBackslash(Dir) + '*', Rec) then
  begin
    try
      repeat
        if (Rec.Name <> '.') and (Rec.Name <> '..') then
        begin
          Result := True;
          Break;
        end;
      until not FindNext(Rec);
    finally
      FindClose(Rec);
    end;
  end;
end;

function IsGasFolder(Dir: String): Boolean;
begin
  Result := FileExists(AddBackslash(Dir) + 'Gas.exe');
end;

function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Dir: String;
begin
  Result := '';
  Dir := ExpandConstant('{app}');
  if DirExists(Dir) and FolderHasFiles(Dir) and not IsGasFolder(Dir) then
    Result := 'The folder ' + Dir + ' already holds files that are not gas. ' +
      'Setup replaces everything in its install folder, so it stops here and deletes nothing. ' +
      'Choose an empty folder, or one with a previous gas install.';
end;

var
  WipeAppFolder: Boolean;

procedure CurStepChanged(CurStep: TSetupStep);
begin
#ifndef TestBuild
  if CurStep = ssInstall then
    StopGas;
#endif
end;

procedure CurUninstallStepChanged(CurUninstallStep: TUninstallStep);
begin
  if CurUninstallStep = usUninstall then
  begin
    WipeAppFolder := IsGasFolder(ExpandConstant('{app}'));
#ifndef TestBuild
    StopGas;
    RemoveRunValue;
#endif
  end;
  if (CurUninstallStep = usPostUninstall) and WipeAppFolder then
    DelTree(ExpandConstant('{app}'), True, True, True);
end;
