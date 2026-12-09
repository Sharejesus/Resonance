# Builds dist\Resonance-<version>-windows-x64-setup.exe (run on Windows with Flutter,
# Visual Studio C++ tools, Python 3.11+, Git Bash and Inno Setup 6).
$ErrorActionPreference = "Stop"
$Root = Resolve-Path "$PSScriptRoot\..\.."
$Version = (Select-String -Path "$Root\frontend\pubspec.yaml" -Pattern '^version:\s*([0-9.]+)').Matches[0].Groups[1].Value
$Work = "$Root\build\windows-pkg"
if (Test-Path $Work) { Remove-Item -Recurse -Force $Work }
New-Item -ItemType Directory -Force -Path $Work, "$Root\dist" | Out-Null

Push-Location "$Root\frontend"; flutter build windows --release; if ($LASTEXITCODE) { exit 1 }; Pop-Location
# Use Git Bash explicitly: a bare `bash` can resolve to WSL on Windows machines.
$Bash = "$env:ProgramFiles\Git\bin\bash.exe"
if (-not $env:PYTHON) { $env:PYTHON = "python" }
& $Bash "$Root/packaging/build_backend.sh" ($Work -replace '\\', '/'); if ($LASTEXITCODE) { exit 1 }

Copy-Item -Recurse "$Root\frontend\build\windows\x64\runner\Release" "$Work\app"
Copy-Item -Recurse "$Work\backend-dist\resonance-backend" "$Work\app\backend"

$Iscc = (Get-Command iscc -ErrorAction SilentlyContinue).Source
if (-not $Iscc) { $Iscc = "${env:ProgramFiles(x86)}\Inno Setup 6\ISCC.exe" }
& $Iscc "/DAppVersion=$Version" "/DSourceDir=$Work\app" "$PSScriptRoot\resonance.iss"; if ($LASTEXITCODE) { exit 1 }
Write-Host "Built dist\Resonance-$Version-windows-x64-setup.exe"
