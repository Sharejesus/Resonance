; Inno Setup script: packs the Flutter Windows build plus the frozen backend.
; Built by packaging/windows/build_installer.ps1.
#ifndef AppVersion
  #define AppVersion "1.0.0"
#endif
#ifndef SourceDir
  #define SourceDir "..\..\build\windows-pkg\app"
#endif

[Setup]
AppId={{7C4DFF52-6E0B-4F3A-9C1E-5245534F4E41}
AppName=Resonance
AppVersion={#AppVersion}
AppPublisher=Resonance
DefaultDirName={autopf}\Resonance
DefaultGroupName=Resonance
DisableProgramGroupPage=yes
OutputDir=..\..\dist
OutputBaseFilename=Resonance-{#AppVersion}-windows-x64-setup
Compression=lzma2
SolidCompression=yes
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
UninstallDisplayIcon={app}\resonance.exe
PrivilegesRequiredOverridesAllowed=commandline dialog

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: recursesubdirs ignoreversion

[Icons]
Name: "{autoprograms}\Resonance"; Filename: "{app}\resonance.exe"
Name: "{autodesktop}\Resonance"; Filename: "{app}\resonance.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Run]
Filename: "{app}\resonance.exe"; Description: "Launch Resonance"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/F /IM resonance-backend.exe"; Flags: runhidden; RunOnceId: "StopBackend"
