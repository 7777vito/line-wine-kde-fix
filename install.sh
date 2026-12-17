#!/usr/bin/env bash

# Install the LINE emoji and window shadow fixes (see README.md section 4):
#   1. Black-and-white OpenMoji font named "Segoe UI Emoji" in the bottle
#   2. line_strip_fixer.exe in the bottle's C:\ and its Bottles program entry
#   3. KWin window rule that hides LINE's shadow windows from Alt+Tab/taskbar
#   4. KWin script that stops the shadow windows turning LINE's icon orange
#
# Safe to run again.
# Environment overrides:
#   BOTTLE_NAME=Line          bottle to install into
#   OPENMOJI_ZIP=<path>       use a downloaded openmoji-font.zip instead of downloading
#   FORCE_FONT=1              rebuild the emoji font even if it is already installed

# Exit immediately if a command exits with a non-zero status
set -e
trap 'fail "Script aborted at line $LINENO"' ERR

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"

# Log helpers (colors only when writing to a terminal)
if [[ -t 1 ]]; then BLUE=$'\033[0;34m' GREEN=$'\033[0;32m' YELLOW=$'\033[1;33m' NC=$'\033[0m'
else BLUE='' GREEN='' YELLOW='' NC=''; fi
if [[ -t 2 ]]; then RED=$'\033[0;31m' NC_ERR=$'\033[0m'; else RED='' NC_ERR=''; fi
info() { printf '[%s INFO %s] %s\n' "$BLUE" "$NC" "$*"; }
ok()   { printf '[%s  OK  %s] %s\n' "$GREEN" "$NC" "$*"; }
note() { printf '[%s NOTE %s] %s\n' "$YELLOW" "$NC" "$*"; }
fail() { printf '[%s FAIL %s] %s\n' "$RED" "$NC_ERR" "$*" >&2; }

BOTTLE_NAME="${BOTTLE_NAME:-Line}"
BOTTLE_DIR="$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles/$BOTTLE_NAME"
OPENMOJI_VERSION="17.0.0"
OPENMOJI_URL="https://github.com/hfg-gmuend/openmoji/releases/download/$OPENMOJI_VERSION/openmoji-font.zip"
FONT_REG_KEY='HKEY_LOCAL_MACHINE\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
KWIN_SCRIPT_ID="line-shadow-attention"

bottles_cli() {
    flatpak run --command=bottles-cli com.usebottles.bottles "$@"
}

if [ ! -d "$BOTTLE_DIR/drive_c/windows" ]; then
    fail "Bottle '$BOTTLE_NAME' not found at $BOTTLE_DIR."
    exit 1
fi

WORK_DIR="$(mktemp -d)"
trap 'rm -rf "$WORK_DIR"' EXIT

# Install missing build tools
missing=()
command -v x86_64-w64-mingw32-gcc >/dev/null || missing+=(mingw-w64)
command -v curl >/dev/null || missing+=(curl)
command -v unzip >/dev/null || missing+=(unzip)
python3 -c 'import ensurepip, venv' 2>/dev/null || missing+=(python3-venv)
if [ ${#missing[@]} -gt 0 ]; then
    info "Installing missing packages: ${missing[*]}..."
    sudo apt-get update
    sudo apt-get install -y "${missing[@]}"
fi

# 1. Emoji font
FONT_DST="$BOTTLE_DIR/drive_c/windows/Fonts/seguiemj.ttf"
if [ -f "$FONT_DST" ] && [ "${FORCE_FONT:-0}" != 1 ]; then
    note "Emoji font already installed, skipping (set FORCE_FONT=1 to rebuild)."
else
    info "Building the Segoe UI Emoji font from OpenMoji $OPENMOJI_VERSION..."
    zip_path="${OPENMOJI_ZIP:-$WORK_DIR/openmoji-font.zip}"
    if [ -z "${OPENMOJI_ZIP:-}" ]; then
        curl -fL --progress-bar -o "$zip_path" "$OPENMOJI_URL"
    fi
    unzip -q -j "$zip_path" \
        "OpenMoji-color-glyf_colr_0/OpenMoji-color-glyf_colr_0.ttf" \
        "OpenMoji-black-glyf/OpenMoji-black-glyf.ttf" -d "$WORK_DIR/font"
    python3 -m venv "$WORK_DIR/venv"
    "$WORK_DIR/venv/bin/pip" install -q fonttools
    "$WORK_DIR/venv/bin/python" -I "$SCRIPT_DIR/make_seguiemj.py" \
        "$WORK_DIR/font/OpenMoji-color-glyf_colr_0.ttf" \
        "$WORK_DIR/font/OpenMoji-black-glyf.ttf" \
        "$WORK_DIR/seguiemj.ttf"
    # Copy then rename, so a running Wine never sees a half-written file
    cp "$WORK_DIR/seguiemj.ttf" "$FONT_DST.new"
    mv -f "$FONT_DST.new" "$FONT_DST"
    ok "Installed $FONT_DST"
fi
info "Registering the emoji font in the bottle's registry..."
bottles_cli reg add -b "$BOTTLE_NAME" -k "$FONT_REG_KEY" \
    -v "Segoe UI Emoji (TrueType)" -d "seguiemj.ttf" -t REG_SZ >/dev/null

# 2. line_strip_fixer.exe
info "Building line_strip_fixer.exe..."
FIXER_DST="$BOTTLE_DIR/drive_c/line_strip_fixer.exe"
x86_64-w64-mingw32-gcc "$SCRIPT_DIR/line_strip_fixer.c" \
    -o "$WORK_DIR/line_strip_fixer.exe" -mwindows -luser32
cp "$WORK_DIR/line_strip_fixer.exe" "$FIXER_DST.new"
mv -f "$FIXER_DST.new" "$FIXER_DST"
ok "Installed $FIXER_DST"
if grep -q '^ *name: line_strip_fixer$' "$BOTTLE_DIR/bottle.yml"; then
    note "Bottles program entry 'line_strip_fixer' already exists, skipping."
else
    info "Adding 'line_strip_fixer' to the bottle's programs..."
    bottles_cli add -b "$BOTTLE_NAME" -n line_strip_fixer -p "$FIXER_DST" >/dev/null
    ok "Added program entry (restart Bottles if it is open to see it)."
fi

# 3. KWin window rule
info "Setting up the KWin rule for LINE's shadow windows..."
"$SCRIPT_DIR/line-shadow-rule.sh"

# 4. KWin script
info "Installing the KWin script '$KWIN_SCRIPT_ID'..."
KWIN_SCRIPT_DST="$HOME/.local/share/kwin/scripts/$KWIN_SCRIPT_ID"
mkdir -p "$(dirname "$KWIN_SCRIPT_DST")"
rm -rf "$KWIN_SCRIPT_DST"
cp -r "$SCRIPT_DIR/$KWIN_SCRIPT_ID" "$KWIN_SCRIPT_DST"
kwriteconfig6 --file kwinrc --group Plugins --key "${KWIN_SCRIPT_ID}Enabled" true
# Unload first so KWin picks up a changed script on reconfigure
qdbus6 org.kde.KWin /Scripting org.kde.kwin.Scripting.unloadScript "$KWIN_SCRIPT_ID" >/dev/null || true
qdbus6 org.kde.KWin /KWin reconfigure >/dev/null

ok "LINE emoji and window shadow fixes installed. Fully restart LINE (stop the bottle's processes) to apply them."
