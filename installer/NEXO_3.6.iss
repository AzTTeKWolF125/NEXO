#ifndef PayloadDir
  #error PayloadDir is required. Use tooling/package_windows_3_6.ps1.
#endif
#ifndef InstallerOutputDir
  #error InstallerOutputDir is required.
#endif
#ifndef AppIcon
  #error AppIcon is required.
#endif

[Setup]
AppId={{96CE7CBF-2643-42ED-999E-A629DCFC700A}
AppName=NEXO
AppVersion=3.6
AppVerName=NEXO 3.6
AppPublisher=NEXO
VersionInfoVersion=3.6.0.3600
DefaultDirName={localappdata}\Programs\NEXO
DefaultGroupName=NEXO
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#InstallerOutputDir}
OutputBaseFilename=NEXO_Setup_3.6
SetupIconFile={#AppIcon}
UninstallDisplayIcon={app}\nexo.exe
Compression=lzma2
SolidCompression=yes
DiskSpanning=no
WizardStyle=modern
DisableProgramGroupPage=yes
CloseApplications=yes
RestartApplications=no
SetupLogging=yes

[Languages]
Name: "spanish"; MessagesFile: "compiler:Languages\Spanish.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "startmenuicon"; Description: "Crear un acceso en el menú Inicio"; GroupDescription: "Accesos directos:"
Name: "desktopicon"; Description: "Crear un acceso directo en el escritorio"; GroupDescription: "Accesos directos:"; Flags: unchecked

[Files]
Source: "{#PayloadDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\NEXO"; Filename: "{app}\nexo.exe"; WorkingDir: "{app}"; Tasks: startmenuicon
Name: "{autodesktop}\NEXO"; Filename: "{app}\nexo.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\nexo.exe"; Description: "Abrir NEXO"; Flags: nowait postinstall skipifsilent unchecked

; No AppData/registry user-data cleanup, startup entry or system redistributable.
; Inno removes only installed payload files on uninstall; accounts, preferences,
; histories and downloads outside {app} remain in their existing user directories.
