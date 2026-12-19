; Inno Setup script. Built by scripts/package.py:
;   iscc /DAppVersion=1.2.3 /DSourceDir=<app dir> /DOutputDir=<dist> /DIconFile=<.ico> windows.iss
#ifndef AppVersion
  #define AppVersion "0.0.0"
#endif

[Setup]
AppId={{6C1B7F52-3D7E-4B7C-9A40-2A5E0B6B7A11}
AppName=Zapret 2 Universal
AppVersion={#AppVersion}
AppPublisher=EzyLabsHQ
AppPublisherURL=https://github.com/EzyLabsHQ/Zapret2Universal
DefaultDirName={autopf}\Zapret2Universal
DefaultGroupName=Zapret 2 Universal
UninstallDisplayIcon={app}\Zapret2Universal.exe
SetupIconFile={#IconFile}
OutputDir={#OutputDir}
OutputBaseFilename=Zapret2Universal-Setup-windows-x86_64
Compression=lzma2/max
SolidCompression=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
WizardStyle=modern
CloseApplications=yes
RestartApplications=no
DisableProgramGroupPage=yes

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs createallsubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Zapret 2 Universal"; Filename: "{app}\Zapret2Universal.exe"
Name: "{autodesktop}\Zapret 2 Universal"; Filename: "{app}\Zapret2Universal.exe"; Tasks: desktopicon

[Run]
; interactive install: offer to start; silent self-update (/RELAUNCH=1): start again automatically
Filename: "{app}\Zapret2Universal.exe"; Description: "{cm:LaunchProgram,Zapret 2 Universal}"; Flags: nowait postinstall skipifsilent
Filename: "{app}\Zapret2Universal.exe"; Flags: nowait; Check: Relaunch

[Code]
function Relaunch: Boolean;
begin
  Result := ExpandConstant('{param:RELAUNCH|0}') = '1';
end;
