#!/usr/bin/env bash
# Resonance installer.
#   Linux (Debian/Ubuntu, x86-64): downloads the prebuilt .deb from releases/ and installs it.
#   macOS / Windows (Git Bash):     clones the repo, builds the app locally, and installs it.
#
#   curl -fsSL https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.sh | bash
set -euo pipefail

REPO="Sharejesus/Resonance"
BRANCH="main"
RAW="https://raw.githubusercontent.com/$REPO/$BRANCH"
SRC_DIR="${RESONANCE_SRC:-$HOME/.resonance-src}"

say()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required. $2"; }
TMP_DIR=""

fetch_source() {
    need git "Install Git first."
    if [ -d "$SRC_DIR/.git" ]; then
        say "Updating source in $SRC_DIR"
        git -C "$SRC_DIR" fetch --depth 1 origin "$BRANCH"
        git -C "$SRC_DIR" reset --hard FETCH_HEAD
    else
        say "Downloading source to $SRC_DIR"
        git clone --depth 1 --branch "$BRANCH" "https://github.com/$REPO.git" "$SRC_DIR"
    fi
}

check_build_tools() {
    need flutter "Install Flutter: https://docs.flutter.dev/get-started/install"
    # Windows may have a "python3" Store stub that only opens the Store, so test each candidate.
    PY=""
    for candidate in python3 python; do
        if "$candidate" -c 'import sys; sys.exit(sys.version_info < (3, 11))' >/dev/null 2>&1; then
            PY="$candidate"
            break
        fi
    done
    [ -n "$PY" ] || die "Python 3.11 or newer is required: https://www.python.org/downloads/"
    export PYTHON="$PY"
}

install_linux() {
    [ "$(uname -m)" = "x86_64" ] || die "The prebuilt package is x86-64 only. Build from source: packaging/linux/build_deb.sh"
    need apt-get "This installer supports Debian/Ubuntu. On other distros, build from source with packaging/linux/build_deb.sh."
    need curl "Install curl: sudo apt-get install curl"
    local deb
    TMP_DIR="$(mktemp -d)"
    trap 'rm -rf "$TMP_DIR"' EXIT
    deb="$(curl -fsSL "https://api.github.com/repos/$REPO/contents/releases?ref=$BRANCH" \
        | grep -o '"name": *"resonance_[^"]*_amd64\.deb"' | sed 's/.*"\(resonance_[^"]*\)"/\1/' | sort -V | tail -1)"
    [ -n "$deb" ] || die "Couldn't find a .deb in releases/."
    say "Downloading $deb"
    curl -fL --progress-bar -o "$TMP_DIR/$deb" "$RAW/releases/$deb"
    say "Installing (needs sudo)"
    sudo apt-get install -y "$TMP_DIR/$deb"
    say "Done. Start Resonance from your app menu or run: resonance"
}

install_macos() {
    xcode-select -p >/dev/null 2>&1 || die "Xcode is required. Install it from the App Store, then run: sudo xcode-select --switch /Applications/Xcode.app"
    need pod "Install CocoaPods: brew install cocoapods"
    check_build_tools
    fetch_source
    say "Building Resonance (this takes several minutes)"
    (cd "$SRC_DIR/frontend" && flutter pub get)
    "$SRC_DIR/packaging/macos/build_dmg.sh"
    local app="$SRC_DIR/build/macos-pkg/dmg/Resonance.app"
    [ -d "$app" ] || die "Build finished but Resonance.app was not found."
    say "Installing to /Applications"
    rm -rf /Applications/Resonance.app
    cp -R "$app" /Applications/
    # Built locally, so there's no quarantine flag; clear it anyway in case of a copied tree.
    xattr -dr com.apple.quarantine /Applications/Resonance.app 2>/dev/null || true
    say "Done. Open Resonance from Applications or Launchpad."
}

install_windows() {
    need powershell.exe "PowerShell is required."
    check_build_tools
    local iscc="/c/Program Files (x86)/Inno Setup 6/ISCC.exe"
    command -v iscc >/dev/null 2>&1 || [ -f "$iscc" ] || \
        die "Inno Setup 6 is required: https://jrsoftware.org/isdl.php (or: winget install JRSoftware.InnoSetup)"
    # flutter doctor marks a missing/broken item with [X], [!] or a cross; anything else is OK.
    local vs
    vs="$(flutter doctor 2>/dev/null | grep -E '^\[.+\] Visual Studio' | head -1 || true)"
    if [ -z "$vs" ] || printf '%s' "$vs" | grep -qE '^\[(X|!|✗)\]'; then
        die "Visual Studio with the 'Desktop development with C++' workload is required (run 'flutter doctor')."
    fi
    fetch_source
    say "Building Resonance (this takes several minutes)"
    (cd "$SRC_DIR/frontend" && flutter pub get)
    powershell.exe -NoProfile -ExecutionPolicy Bypass -File "$(cygpath -w "$SRC_DIR/packaging/windows/build_installer.ps1")"
    local setup
    setup="$(ls -t "$SRC_DIR"/dist/Resonance-*-windows-x64-setup.exe 2>/dev/null | head -1)"
    [ -n "$setup" ] || die "Build finished but the installer was not found."
    say "Installing"
    "$setup" //SILENT //CURRENTUSER //SUPPRESSMSGBOXES
    say "Done. Start Resonance from the Start menu."
}

case "$(uname -s)" in
    Linux*)                  install_linux ;;
    Darwin*)                 install_macos ;;
    MINGW*|MSYS*|CYGWIN*)    install_windows ;;
    *) die "Unsupported system: $(uname -s)" ;;
esac
