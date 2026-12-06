#ifndef Version
  #error Version required
#endif
[Setup]
AppId={{B773A652-0F32-4C44-A89F-D0F28A2AFD20}
AppName=OniOnDLP
AppVersion={#Version}
AppPublisher=OniOnDLP
AppPublisherURL=https://github.com/onion7654321/OniOnDLP
DefaultDirName={localappdata}\Programs\OniOnDLP
DefaultGroupName=OniOnDLP
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\release
OutputBaseFilename=OniOnDLP-{#Version}-Windows-x64-Setup
SetupIconFile=..\assets\logo.ico
UninstallDisplayIcon={app}\OniOnDLP.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
CloseApplications=yes
[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked
[Files]
Source: "..\dist\OniOnDLP\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
[Icons]
Name: "{group}\OniOnDLP"; Filename: "{app}\OniOnDLP.exe"
Name: "{autodesktop}\OniOnDLP"; Filename: "{app}\OniOnDLP.exe"; Tasks: desktopicon
[Run]
Filename: "{app}\OniOnDLP.exe"; Description: "Launch OniOnDLP"; Flags: nowait postinstall skipifsilent
