#!/usr/bin/env bash
# SPDX-FileCopyrightText: 2026 fedoratv contributors
# SPDX-License-Identifier: MIT
#
# fedoratv installer: Google TV-style homescreen for KDE Plasma Bigscreen (Fedora, Plasma 6).
#
#   Local:   ./install.sh
#   Remote:  curl -fsSL https://raw.githubusercontent.com/CJNG20u/fedoratv/main/install.sh | bash
#
# Idempotent: safe to run again to update. Everything goes into your home
# directory (XDG paths). Nothing in /usr is changed. The original state is backed up
# to ~/.local/share/fedoratv-backup-<timestamp> on the first install.
# Roll back any time (also from a TTY/SSH):  bash ~/.local/share/fedoratv/uninstall.sh
#
# Non-interactive overrides (optional):
#   FEDORATV_CITY="Berlin" FEDORATV_UNIT=C   weather defaults without prompting
#   FEDORATV_YES=1                            answer "yes" to every prompt
#   FEDORATV_NO_RESTART=1                     never restart plasmashell
#   FEDORATV_REF=main                         git branch/tag for remote installs

set -euo pipefail

REPO_URL="https://github.com/CJNG20u/fedoratv"
REF="${FEDORATV_REF:-main}"
PKGID="org.kde.bigscreen.homescreen"
STOCK="/usr/share/plasma/plasmoids/$PKGID"

DATA="${XDG_DATA_HOME:-$HOME/.local/share}"
CONF="${XDG_CONFIG_HOME:-$HOME/.config}"
CACHE="${XDG_CACHE_HOME:-$HOME/.cache}"
FTV="$DATA/fedoratv"
TARGET="$DATA/plasma/plasmoids/$PKGID"
MARKER="$FTV/installed"

# ---------------------------------------------------------------- helpers
if [ -t 1 ]; then B=$'\e[1m'; G=$'\e[32m'; Y=$'\e[33m'; R=$'\e[31m'; N=$'\e[0m'; else B=; G=; Y=; R=; N=; fi
say()  { printf '%s==>%s %s\n' "$G$B" "$N" "$*"; }
warn() { printf '%s!! %s%s\n' "$Y" "$*" "$N" >&2; }
die()  { printf '%sxx %s%s\n' "$R" "$*" "$N" >&2; exit 1; }

# Prompts read from /dev/tty so they work under `curl | bash`; defaults otherwise.
INTERACTIVE=0
if [ "${FEDORATV_YES:-0}" != 1 ] && { exec 3</dev/tty; } 2>/dev/null; then
    INTERACTIVE=1
fi
ask() {  # ask "Question" "default" -> answer on stdout
    local answer=""
    if [ "$INTERACTIVE" = 1 ]; then
        printf '%s [%s]: ' "$1" "$2" >/dev/tty
        IFS= read -r answer <&3 || answer=""
    fi
    printf '%s' "${answer:-$2}"
}
confirm() {  # confirm "Question" y|n -> exit status
    local def="$2" a
    [ "${FEDORATV_YES:-0}" = 1 ] && return 0
    a=$(ask "$1 (y/n)" "$def")
    case "$a" in [Yy]*) return 0 ;; *) return 1 ;; esac
}
have() { command -v "$1" >/dev/null 2>&1; }

[ "$(id -u)" -eq 0 ] && die "Run this as your normal desktop user, not root (it installs into your home directory)."

# ---------------------------------------------------------------- source files
SRC=""
SELF="${BASH_SOURCE[0]:-}"
if [ -n "$SELF" ] && [ -f "$SELF" ]; then
    SELF_DIR=$(cd "$(dirname "$SELF")" && pwd)
    [ -d "$SELF_DIR/plasma" ] && SRC="$SELF_DIR"
fi
if [ -z "$SRC" ]; then
    TMP=$(mktemp -d)
    trap 'rm -rf "$TMP"' EXIT
    say "Downloading fedoratv ($REF)…"
    if have git; then
        git clone --quiet --depth 1 --branch "$REF" "$REPO_URL.git" "$TMP/fedoratv" \
            || die "Could not clone $REPO_URL"
    else
        curl -fsSL "$REPO_URL/archive/refs/heads/$REF.tar.gz" | tar -xz -C "$TMP" \
            || die "Could not download $REPO_URL"
        mv "$TMP"/fedoratv-* "$TMP/fedoratv"
    fi
    SRC="$TMP/fedoratv"
fi
[ -d "$SRC/plasma/plasmoids/$PKGID" ] || die "Incomplete source tree: $SRC"

check_package_tree() {
    local directory="$1" credential
    [ -d "$directory" ] || return 0
    credential=$(find "$directory/." \( -name music.json -o -name '.music-*' \) -print -quit 2>/dev/null) \
        || die "Could not check the package tree for local Music settings."
    [ -z "$credential" ] || die "Local Music settings were found in a package tree. Move them to your XDG config directory."
}

# Shared by the interactive installer and the per-user updater.
stage_package() {
    local stage="$1"
    [ -d "$STOCK" ] || die "Plasma Bigscreen is not installed (missing $STOCK)."
    check_package_tree "$STOCK"
    check_package_tree "$SRC/plasma/plasmoids/$PKGID"
    check_package_tree "$TARGET"
    cp -a "$STOCK" "$stage"
    cp -a "$SRC/plasma/plasmoids/$PKGID/." "$stage/"
    python3 "$SRC/scripts/prepare-homescreen.py" "$stage" || die "Could not prepare crash-safe homescreen QML."
    printf 'fedoratv\n' > "$stage/contents/ui/gtv/.fedoratv"
    say "Validating QML with qmllint…"
    bash "$SRC/scripts/validate.sh" --syntax-only "$stage" || die "QML validation failed."
}

stage_helpers() {
    local destination="$1" units="$2"
    mkdir -p "$destination/scripts" "$destination/remote" "$units"
    install -m 0755 "$SRC"/scripts/fedoratv-*.py "$SRC/scripts/validate.sh" "$destination/scripts/"
    install -m 0644 "$SRC/scripts/fedoratv-store-catalog.json" "$destination/scripts/"
    install -m 0755 "$SRC/scripts/remote-keytest.sh" "$destination/remote/"
    install -m 0644 "$SRC/config/udev/90-fedoratv-remote.hwdb" "$destination/remote/"
    install -m 0755 "$SRC/uninstall.sh" "$destination/uninstall.sh"
    cp "$SRC/config/plasma-bigscreen-inputhandlerrc" "$destination/plasma-bigscreen-inputhandlerrc.template"
    sed "s#%h/.local/share/fedoratv#$FTV#g" "$SRC/config/systemd/fedoratv-feed.service" > "$units/fedoratv-feed.service"
    cp "$SRC/config/systemd/fedoratv-feed.timer" "$units/fedoratv-feed.timer"
}

if [ "${1:-}" = "--stage-update" ]; then
    [ -d "${2:?Provide an empty staging directory}" ] || die "Missing staging directory."
    stage_package "$2/homescreen"
    stage_helpers "$2/assets" "$2/units"
    exit 0
fi

# ---------------------------------------------------------------- system checks
say "Checking your system…"
OS_ID=""; OS_NAME="unknown"
if [ -r /etc/os-release ]; then
    # shellcheck disable=SC1091
    OS_ID=$(. /etc/os-release && printf '%s' "${ID:-}")
    # shellcheck disable=SC1091
    OS_NAME=$(. /etc/os-release && printf '%s' "${PRETTY_NAME:-$ID}")
fi
[ "$OS_ID" = fedora ] || warn "fedoratv is built and tested on Fedora; detected: $OS_NAME. Continuing anyway."

# Works without a display too (TTY/SSH installs): rpm first, then a headless plasmashell
PLASMA_VER=""
if have rpm; then
    PLASMA_VER=$(rpm -q --qf '%{VERSION}' plasma-workspace 2>/dev/null | grep -oE '^[0-9]+(\.[0-9]+)*' || true)
fi
if [ -z "$PLASMA_VER" ] && have plasmashell; then
    PLASMA_VER=$(QT_QPA_PLATFORM=offscreen plasmashell --version 2>/dev/null | grep -oE '[0-9]+(\.[0-9]+)*' | head -1 || true)
fi
[ -n "$PLASMA_VER" ] || die "KDE Plasma (plasmashell) not found. Install Fedora KDE Plasma Desktop first."
[ "${PLASMA_VER%%.*}" -ge 6 ] || die "KDE Plasma 6 is required (found $PLASMA_VER)."
say "KDE Plasma $PLASMA_VER on $OS_NAME"

# plasma-bigscreen (+ the Wayland session package on Wayland)
need_pkgs=()
if have rpm; then
    rpm -q plasma-bigscreen >/dev/null 2>&1 || need_pkgs+=(plasma-bigscreen)
    if [ "${XDG_SESSION_TYPE:-}" = wayland ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
        rpm -q plasma-bigscreen-wayland >/dev/null 2>&1 || need_pkgs+=(plasma-bigscreen-wayland)
    fi
elif [ ! -d "$STOCK" ]; then
    die "Plasma Bigscreen is not installed (missing $STOCK). Install plasma-bigscreen with your package manager."
fi
# Feed artwork needs Pillow; settings need kwriteconfig6; deep links need gio
have python3 || need_pkgs+=(python3)
python3 -c 'import PIL' 2>/dev/null || need_pkgs+=(python3-pillow)
python3 -I -c 'from PyQt6 import QtWidgets' 2>/dev/null || need_pkgs+=(python3-pyqt6-base)
have kwriteconfig6 || need_pkgs+=(kf6-kconfig)
have gio || need_pkgs+=(glib2)
if ! have qmllint && ! have qmllint6 && [ ! -x /usr/lib64/qt6/bin/qmllint ] && [ ! -x /usr/lib/qt6/bin/qmllint ]; then
    need_pkgs+=(qt6-qtdeclarative-devel)
fi
if [ "${#need_pkgs[@]}" -gt 0 ]; then
    warn "Missing packages: ${need_pkgs[*]}"
    if have dnf && confirm "Install them now with: sudo dnf install ${need_pkgs[*]} ?" y; then
        if [ "$INTERACTIVE" = 1 ]; then
            sudo dnf install -y "${need_pkgs[@]}" </dev/tty || die "dnf install failed."
        else
            sudo dnf install -y "${need_pkgs[@]}" || die "dnf install failed."
        fi
    else
        die "Please run:  sudo dnf install ${need_pkgs[*]}   then run this installer again."
    fi
fi
[ -d "$STOCK" ] || die "Plasma Bigscreen homescreen not found at $STOCK."

# ---------------------------------------------------------------- backup (first install only)
mkdir -p "$FTV"
if [ -f "$MARKER" ]; then
    say "Existing fedoratv install found: updating (your original backup is kept)."
else
    BK="$DATA/fedoratv-backup-$(date +%Y%m%d-%H%M%S)"
    say "Backing up current state to $BK"
    mkdir -p "$BK/config"
    if [ -d "$DATA/plasma" ]; then
        check_package_tree "$DATA/plasma"
        cp -a "$DATA/plasma" "$BK/plasma"
    fi
    for f in fedoratvrc plasma-bigscreen-inputhandlerrc; do
        if [ -e "$CONF/$f" ]; then cp -a "$CONF/$f" "$BK/config/"; fi
    done
    for f in fedoratv-feed.service fedoratv-feed.timer; do
        if [ -e "$CONF/systemd/user/$f" ]; then
            mkdir -p "$BK/systemd"
            cp -a "$CONF/systemd/user/$f" "$BK/systemd/"
        fi
    done
    printf 'backup=%s\n' "$BK" > "$FTV/backup-path"
    if [ ! -e "$CONF/plasma-bigscreen-inputhandlerrc" ]; then
        printf 'inputhandlerrc-created=1\n' >> "$FTV/backup-path"
    fi
fi

# ---------------------------------------------------------------- weather preferences
weather_config="$CONF/fedoratvrc"
cur_city=""; cur_unit=""
if have kreadconfig6; then
    cur_city=$(kreadconfig6 --file "$weather_config" --group Weather --key city 2>/dev/null || true)
    cur_unit=$(kreadconfig6 --file "$weather_config" --group Weather --key unit 2>/dev/null || true)
fi
def_city="${FEDORATV_CITY:-${cur_city:-New York}}"
def_unit="${FEDORATV_UNIT:-${cur_unit:-F}}"
if [ "$INTERACTIVE" = 1 ]; then
    printf '\n%sWeather for the top bar%s (change later from the weather chip)\n' "$B" "$N" >/dev/tty
fi
mkdir -p "$CONF"
if [ ! -e "$weather_config" ] && [ ! -L "$weather_config" ]; then
    cp "$SRC/config/fedoratvrc" "$weather_config"
fi
# An unattended install only changes Weather when an explicit override was given.
# A blank interactive answer keeps the current value, even if it could not be read.
city_input=$(ask "City (blank keeps $def_city)" "${FEDORATV_CITY:-}")
unit_input=$(ask "Temperature unit F or C (blank keeps $def_unit)" "${FEDORATV_UNIT:-}")
city=$(printf '%s' "$city_input" | tr -d '\000-\037\177' | cut -c1-100)
unit=$(printf '%s' "$unit_input" | tr '[:lower:]' '[:upper:]' | cut -c1)
if [ -n "$city" ] && [ "$city" != "$cur_city" ]; then
    kwriteconfig6 --file "$weather_config" --group Weather --key city -- "$city"
    kwriteconfig6 --file "$weather_config" --group Weather --key latitude --delete
    kwriteconfig6 --file "$weather_config" --group Weather --key longitude --delete
fi
if [[ "$unit" = C || "$unit" = F ]] && [ "$unit" != "$cur_unit" ]; then
    kwriteconfig6 --file "$weather_config" --group Weather --key unit -- "$unit"
fi

# ---------------------------------------------------------------- homescreen package
STAGE="$FTV/stage"
rm -rf "$STAGE"
stage_package "$STAGE"

mkdir -p "$(dirname "$TARGET")"
rm -rf "$TARGET"
mv "$STAGE" "$TARGET"
say "Homescreen installed: $TARGET"

# ---------------------------------------------------------------- helpers, units, extras
mkdir -p "$FTV/backdrops" "$CACHE/fedoratv"
stage_helpers "$FTV" "$CONF/systemd/user"
if [ ! -e "$CONF/plasma-bigscreen-inputhandlerrc" ]; then
    cp "$SRC/config/plasma-bigscreen-inputhandlerrc" "$CONF/plasma-bigscreen-inputhandlerrc"
fi

if [ "${FEDORATV_SKIP_SYSTEMD:-0}" != 1 ] && have systemctl; then
    systemctl --user daemon-reload
    systemctl --user enable --now fedoratv-feed.timer >/dev/null
    systemctl --user start --no-block fedoratv-feed.service   # first feed fetch in the background
    say "Feed refresh timer enabled (hourly)."
fi

# Flathub is optional. First-time interactive setup can enable it for this account.
if [ ! -e "$MARKER" ] && [ "$INTERACTIVE" = 1 ] && have flatpak \
   && user_remotes=$(flatpak remotes --user --show-disabled --columns=name) \
   && ! grep -qx flathub <<< "$user_remotes" \
   && confirm "Enable Flathub for your account so the Store can install apps?" n; then
    if flatpak remote-add --user --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo; then
        say "Flathub enabled for your account."
    else
        warn "Flathub setup failed. You can retry from the Store."
    fi
fi

if have git && [ -e "$SRC/.git" ]; then
    REF=$(git -C "$SRC" rev-parse HEAD)
fi
printf 'version=%s\ninstalled=%s\nsource=%s\n' "$REF" "$(date -Iseconds)" "$REPO_URL" > "$MARKER"

# ---------------------------------------------------------------- done
cat <<EOF

${G}${B}fedoratv is installed.${N}
  If anything goes wrong, roll back from a TTY (Ctrl+Alt+F3) or SSH with:
      ${B}bash $FTV/uninstall.sh${N}

EOF
can_ask=0
if [ "$INTERACTIVE" = 1 ] || [ "${FEDORATV_YES:-0}" = 1 ]; then can_ask=1; fi
if [ "${FEDORATV_NO_RESTART:-0}" != 1 ] && [ "$can_ask" = 1 ] \
   && confirm "Restart Plasma (plasma-plasmashell.service) now to load the new homescreen?" y; then
    if XDG_RUNTIME_DIR="${XDG_RUNTIME_DIR:-/run/user/$(id -u)}" systemctl --user restart plasma-plasmashell.service; then
        say "plasmashell restarted."
    else
        warn "Restart failed. Log out and back in instead."
    fi
else
    echo "Restart later with:  systemctl --user restart plasma-plasmashell.service   (or log out and in)"
fi
