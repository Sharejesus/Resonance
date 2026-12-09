# Resonance installer for PowerShell.
#   Windows: clones the repo, builds the installer locally, and installs it for the current user.
#   macOS / Linux (pwsh): hands off to install.sh.
#
#   irm https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.ps1 | iex
#
# Written to run through `iex`, so it never calls `exit` (that would close the window);
# failures throw instead.

function Install-Resonance {
    # Not "Stop": in Windows PowerShell 5.1 that turns any stderr from a native command
    # (git progress, flutter warnings) into a fatal error. Failures are checked explicitly.
    $ErrorActionPreference = "Continue"
    $Repo = "Sharejesus/Resonance"
    $Branch = "main"
    $SrcDir = if ($env:RESONANCE_SRC) { $env:RESONANCE_SRC } else { Join-Path $HOME ".resonance-src" }

    function Say($msg) { Write-Host "==> $msg" -ForegroundColor Magenta }
    function Need($cmd, $hint) {
        if (-not (Get-Command $cmd -ErrorAction SilentlyContinue)) { throw "$cmd is required. $hint" }
    }
    function Run($what) {
        # Run a native command (script block) and fail on a non-zero exit code.
        & $what
        if ($LASTEXITCODE) { throw "Command failed (exit code $LASTEXITCODE): $what" }
    }

    # PowerShell 7 on macOS/Linux: the bash installer already handles those.
    if ($PSVersionTable.PSEdition -eq "Core" -and -not $IsWindows) {
        Say "Not on Windows: running install.sh with bash"
        Run { bash -c "curl -fsSL https://raw.githubusercontent.com/$Repo/$Branch/install.sh | bash" }
        return
    }

    # --- Check the build tools -------------------------------------------------------------
    Need git "Install Git for Windows: https://git-scm.com/download/win (or: winget install Git.Git)"
    $Bash = Join-Path $env:ProgramFiles "Git\bin\bash.exe"
    if (-not (Test-Path $Bash)) { throw "Git Bash was not found at $Bash. Install Git for Windows: https://git-scm.com/download/win" }
    Need flutter "Install Flutter: https://docs.flutter.dev/get-started/install/windows"

    # Windows may have "python"/"python3" Store stubs that only open the Store, so test each one.
    $Py = $null
    foreach ($candidate in "python", "python3") {
        if (Get-Command $candidate -ErrorAction SilentlyContinue) {
            & $candidate -c "import sys; sys.exit(sys.version_info < (3, 11))" 2>$null | Out-Null
            if ($LASTEXITCODE -eq 0) { $Py = $candidate; break }
        }
    }
    if (-not $Py) { throw "Python 3.11 or newer is required: https://www.python.org/downloads/ (or: winget install Python.Python.3.13)" }
    $env:PYTHON = $Py

    $Iscc = (Get-Command iscc -ErrorAction SilentlyContinue).Source
    if (-not $Iscc) { $Iscc = Join-Path ${env:ProgramFiles(x86)} "Inno Setup 6\ISCC.exe" }
    if (-not (Test-Path $Iscc)) { throw "Inno Setup 6 is required: https://jrsoftware.org/isdl.php (or: winget install JRSoftware.InnoSetup)" }

    # flutter doctor marks a missing/broken item with [X], [!] or a cross; anything else is OK.
    $vs = flutter doctor 2>$null | Where-Object { $_ -match '^\[.\] Visual Studio' } | Select-Object -First 1
    if (-not $vs -or $vs -match '^\[(X|!|\u2717)\]') {
        throw "Visual Studio with the 'Desktop development with C++' workload is required (run 'flutter doctor')."
    }

    # --- Get the source -------------------------------------------------------------------
    if (Test-Path (Join-Path $SrcDir ".git")) {
        Say "Updating source in $SrcDir"
        Run { git -C $SrcDir fetch --depth 1 origin $Branch }
        Run { git -C $SrcDir reset --hard FETCH_HEAD }
    } else {
        Say "Downloading source to $SrcDir"
        Run { git clone --depth 1 --branch $Branch "https://github.com/$Repo.git" $SrcDir }
    }

    # --- Build and install ----------------------------------------------------------------
    Say "Building Resonance (this takes several minutes)"
    Push-Location (Join-Path $SrcDir "frontend") -ErrorAction Stop
    try { Run { flutter pub get } } finally { Pop-Location }
    $Build = Join-Path $SrcDir "packaging\windows\build_installer.ps1"
    Run { powershell.exe -NoProfile -ExecutionPolicy Bypass -File $Build }

    $Setup = Get-ChildItem (Join-Path $SrcDir "dist") -Filter "Resonance-*-windows-x64-setup.exe" -ErrorAction SilentlyContinue |
        Sort-Object LastWriteTime -Descending | Select-Object -First 1
    if (-not $Setup) { throw "Build finished but the installer was not found." }

    Say "Installing"
    $p = Start-Process -FilePath $Setup.FullName -ArgumentList "/SILENT", "/CURRENTUSER", "/SUPPRESSMSGBOXES" -Wait -PassThru -ErrorAction Stop
    if ($p.ExitCode) { throw "The installer failed (exit code $($p.ExitCode))." }
    Say "Done. Start Resonance from the Start menu."
}

try {
    Install-Resonance
} catch {
    Write-Host "Error: $($_.Exception.Message)" -ForegroundColor Red
}
