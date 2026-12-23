#ifndef AppVersion
#define AppVersion "0.1.0"
#endif

#define AppName "Local Coding Agent"
#define ProjectRoot ".."

[Setup]
AppId={{B6D1A08E-88FA-4B99-89A0-2B0402BAA7CF}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=timbea6-creator
DefaultDirName={localappdata}\Programs\Local Coding Agent
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=lowest
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir={#ProjectRoot}\build\installer
OutputBaseFilename=Local-Coding-Agent-Windows-{#AppVersion}-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
UninstallDisplayIcon={app}\android_windows_coding_agent.exe

[Files]
Source: "{#ProjectRoot}\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\android_windows_coding_agent.exe"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\android_windows_coding_agent.exe"; Tasks: desktopicon

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Additional icons:"

[Run]
Filename: "{app}\android_windows_coding_agent.exe"; Description: "Launch {#AppName}"; Flags: nowait postinstall skipifsilent
