#!/usr/bin/env bash
# Resonance installer.
#   Linux (Debian/Ubuntu, x86-64): downloads the prebuilt .deb from releases/ and installs it.
#
#   curl -fsSL https://raw.githubusercontent.com/Sharejesus/Resonance/main/install.sh | bash
set -euo pipefail

REPO="Sharejesus/Resonance"
BRANCH="main"
RAW="https://raw.githubusercontent.com/$REPO/$BRANCH"

say()  { printf '\033[1;35m==>\033[0m %s\n' "$*"; }
die()  { printf '\033[1;31mError:\033[0m %s\n' "$*" >&2; exit 1; }
need() { command -v "$1" >/dev/null 2>&1 || die "$1 is required. $2"; }
TMP_DIR=""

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

case "$(uname -s)" in
    Linux*) install_linux ;;
    *) die "Resonance only supports Linux (found $(uname -s))." ;;
esac
