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

; Pajisjet e marketit flasin mes vete (portat 47800-47803). Pa të drejta administratori Windows-i pyet vetë herën e parë.
[Run]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=MarketetOS"; Flags: runhidden; Check: IsAdminInstallMode
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=MarketetOS dir=in action=allow profile=private,domain program=""{app}\marketetos.exe"""; Flags: runhidden; Check: IsAdminInstallMode
Filename: "{app}\marketetos.exe"; Description: "Hap MarketetOS"; Flags: nowait postinstall skipifsilent
; Përditësimi nga vetë programi (/SILENT /UPDATE=1): në fund hapet përsëri, me të drejtat e përdoruesit.
Filename: "{app}\marketetos.exe"; Flags: nowait runasoriginaluser; Check: IsUpdate

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=MarketetOS"; Flags: runhidden; RunOnceId: "firewall"; Check: IsAdminInstallMode

[Code]
function IsUpdate: Boolean;
begin
  Result := WizardSilent and (ExpandConstant('{param:UPDATE|0}') = '1');
end;
