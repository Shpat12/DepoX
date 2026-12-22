; Instaluesi i Windows: iscc /DVersion=1.0.0 app\packaging\windows.iss
[Setup]
AppId={{6B0B0E39-6C1B-4D0C-9C58-0D6C6F4B7A21}
AppName=MarketetOS
AppVersion={#Version}
AppPublisher=MarketetOS
DefaultDirName={autopf}\MarketetOS
DefaultGroupName=MarketetOS
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\build\installers
OutputBaseFilename=MarketetOS-{#Version}-windows
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\marketetos.exe
Compression=lzma2
SolidCompression=yes
CloseApplications=yes

[Files]
Source: "..\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Tasks]
Name: desktopicon; Description: "Ikona në desktop"

[Icons]
Name: "{autoprograms}\MarketetOS"; Filename: "{app}\marketetos.exe"
Name: "{autodesktop}\MarketetOS"; Filename: "{app}\marketetos.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\marketetos.exe"; Description: "Hap MarketetOS"; Flags: nowait postinstall skipifsilent
