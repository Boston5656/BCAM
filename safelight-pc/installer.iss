; OSMK • SAFELIGHT for Windows — one Setup.exe, no admin rights needed
#define AppVer GetEnv("SAFELIGHT_VER")
[Setup]
AppId={{6E1F3C2A-0B5D-4E8A-9C71-0D5A5AFE1167}
AppName=OSMK Safelight
AppVersion={#AppVer}
AppPublisher=OSUMIKA
DefaultDirName={localappdata}\Programs\OSMK Safelight
DefaultGroupName=OSMK
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
OutputDir=..\dist
OutputBaseFilename=OSMK-Safelight-Setup
SetupIconFile=osmk.ico
UninstallDisplayIcon={app}\Safelight.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Tasks]
Name: "desktopicon"; Description: "Desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "..\out\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\OSMK Safelight"; Filename: "{app}\Safelight.exe"
Name: "{autodesktop}\OSMK Safelight"; Filename: "{app}\Safelight.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\Safelight.exe"; Description: "Open Safelight now"; Flags: nowait postinstall skipifsilent
