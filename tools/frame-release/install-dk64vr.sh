#!/usr/bin/env bash
# Installs DK64 VR (DK64: Rekongpiled in VR) on a Valve Steam Frame as an ordinary Steam
# library entry.
#
#   ./install-dk64vr.sh                          on the Frame itself (a terminal or SSH)
#   ./install-dk64vr.sh --frame steamos@frame.local
#                                                from a computer that can SSH to the Frame
#   ./install-dk64vr.sh --uninstall              removes the library entry and the install folder
#                                                (your ROM, saves and settings stay)
#
# Options (before or after --frame):
#   --dir PATH     install folder (default ~/Games/DK64VR)
#   --title NAME   library title (default "DK64 VR")
#   --rom FILE     copy your own ROM to where the game keeps it (read on the Frame; its SHA-1
#                  is checked first)
#   --data PATH    use this data folder instead of ~/.local/share/DK64Recompiled (for a test
#                  install next to the real one)
#
# The game needs your own Donkey Kong 64 ROM, the US 1.0 (NTSC-U) cartridge dump as a .z64
# (SHA-1 cf806ff2603640a748fca5026ded28802f1f4a50). No ROM is in this download. It goes in
#   ~/.local/share/DK64Recompiled/DK64.z64
# The ROM, saves, mods and settings all live in that folder, which installs, updates and
# uninstalls never remove.
set -euo pipefail

here="$(cd "$(dirname "$0")" && pwd)"
name="DK64 VR"
install_dir="$HOME/Games/DK64VR"
steam_root="$HOME/.local/share/Steam"
data_dir="${XDG_DATA_HOME:-$HOME/.local/share}/DK64Recompiled"
custom_data=""
rom=""
uninstall=0
rom_sha1="cf806ff2603640a748fca5026ded28802f1f4a50"

say() { printf '%s\n' "$*"; }
die() { printf 'install-dk64vr: %s\n' "$*" >&2; exit 1; }

# ---- from a computer: run it on the Frame --------------------------------------
if [[ "${1:-}" == "--frame" ]]; then
    target="${2:-}"
    [[ -n "$target" ]] || die "--frame needs the headset's SSH address, like steamos@frame.local"
    shift 2
    tmp="/tmp/dk64vr-install-$$"
    say "Copying the package to $target ..."
    ssh -n "$target" "mkdir -p $tmp"
    scp -q -r "$here"/. "$target:$tmp/"
    args=""
    for a in "$@"; do args+=" $(printf '%q' "$a")"; done
    status=0
    ssh -t "$target" "bash $tmp/install-dk64vr.sh$args" || status=$?
    ssh -n "$target" "rm -rf $tmp"
    exit $status
fi

while [[ $# -gt 0 ]]; do
    case "$1" in
        --dir) install_dir="${2:?--dir needs a path}"; shift 2 ;;
        --title) name="${2:?--title needs a name}"; shift 2 ;;
        --rom) rom="${2:?--rom needs your ROM file}"; shift 2 ;;
        --data) custom_data="${2:?--data needs a folder}"; shift 2 ;;
        --uninstall) uninstall=1; shift ;;
        *) die "unknown option $1" ;;
    esac
done
# a path typed as ~/x or $HOME/x reaches here unexpanded when sent over --frame
for v in install_dir rom custom_data; do
    p="${!v}"; p="${p/#\~/$HOME}"; p="${p/#\$HOME/$HOME}"; printf -v "$v" '%s' "$p"
done
[[ -z "$custom_data" ]] || data_dir="$custom_data"
# an earlier install with --data keeps using that folder
if [[ -z "$custom_data" && -f "$install_dir/data-folder.txt" ]]; then
    data_dir="$(cat "$install_dir/data-folder.txt")"
fi

[[ "$(uname -m)" == "aarch64" && -d "$steam_root" ]] \
    || die "run this on the Steam Frame (or use --frame steamos@<headset> from a computer)"

game_running() { pgrep -f '[r]eaper SteamLaunch' >/dev/null 2>&1; }
helper="$install_dir/steam/steam_shortcut.py"
[[ -f "$helper" ]] || helper="$here/steam/steam_shortcut.py"

# ---- uninstall -----------------------------------------------------------------
if [[ $uninstall -eq 1 ]]; then
    game_running && die "a game is running; quit it first (Steam restarts to drop the entry)"
    appid="$(python3 "$helper" appid "$name" 2>/dev/null || true)"
    python3 "$helper" remove "$name"
    if [[ -n "$appid" ]]; then
        # SteamVR keeps its own copy of its settings and rewrites it while it runs: leave it then
        if ! pgrep -x vrserver >/dev/null 2>&1; then
            python3 - "$appid" <<'PY'
import json, os, sys
app = sys.argv[1]
path = os.path.expanduser("~/.config/openvr/config/steamvr.vrsettings")
try:
    data = json.loads(open(path).read())
    if data.pop("steam.app." + app, None) is not None:
        json.dump(data, open(path, "w"), indent=3)
except (OSError, ValueError):
    pass
PY
        fi
        for f in "$HOME"/.config/openvr/config/openxr/steam.app."$appid"_*_binding.json; do
            [[ -e "$f" ]] && rm -f "$f"
        done
    fi
    rm -rf "$install_dir"
    rmdir "$(dirname "$install_dir")" 2>/dev/null || true
    say "$name is gone from the library. Your ROM, saves and settings are still in $data_dir."
    exit 0
fi

[[ -x "$here/app/DK64Recompiled" ]] || die "no app/DK64Recompiled next to this script"
game_running && die "a game is running; quit it first (Steam restarts once during the install)"
command -v python3 >/dev/null || die "python3 is needed"

# ---- your ROM, checked before anything is changed ------------------------------
if [[ -n "$rom" ]]; then
    [[ -f "$rom" ]] || die "$rom isn't a file"
    have="$(sha1sum "$rom" | cut -d' ' -f1)"
    [[ "$have" == "$rom_sha1" ]] || die "$rom isn't the US 1.0 Donkey Kong 64 .z64 (SHA-1 $have, want $rom_sha1)"
fi

# ---- files ---------------------------------------------------------------------
say "Installing to $install_dir ..."
mkdir -p "$install_dir"
# one rolling backup of the previous program files; the data folder lives elsewhere
program=(DK64Recompiled assets lib recompcontrollerdb.txt start-dk64vr.sh steam README.txt LICENSE
    THIRD-PARTY-NOTICES.txt THIRD-PARTY-LICENSES BUILD-METADATA.json BUILD-INFO.txt)
if [[ -e "$install_dir/DK64Recompiled" ]]; then
    rm -rf "$install_dir/previous"
    mkdir -p "$install_dir/previous"
    for item in "${program[@]}"; do
        [[ -e "$install_dir/$item" ]] && mv "$install_dir/$item" "$install_dir/previous/"
    done
fi
for item in DK64Recompiled assets lib recompcontrollerdb.txt README.txt LICENSE THIRD-PARTY-NOTICES.txt \
    THIRD-PARTY-LICENSES BUILD-METADATA.json BUILD-INFO.txt; do
    [[ -e "$here/app/$item" ]] && cp -R "$here/app/$item" "$install_dir/$item"
done
# the launcher gets its own name: the devkit title runs a file called LAUNCH-STEAM-FRAME.sh, and
# Steam Input can tie an entry to that one by name and stop at a controller layout prompt
cp "$here/app/LAUNCH-STEAM-FRAME.sh" "$install_dir/start-dk64vr.sh"
cp -R "$here/steam" "$install_dir/steam"
chmod +x "$install_dir/DK64Recompiled" "$install_dir/start-dk64vr.sh"
if [[ -n "$custom_data" ]]; then
    printf '%s\n' "$data_dir" > "$install_dir/data-folder.txt"
fi

# ---- your ROM ------------------------------------------------------------------
mkdir -p "$data_dir"
if [[ -n "$rom" ]]; then
    say "Copying your ROM to $data_dir/DK64.z64 ..."
    [[ ! -L "$data_dir/DK64.z64" ]] || rm -f "$data_dir/DK64.z64"
    cp "$rom" "$data_dir/DK64.z64"
elif [[ -e "$data_dir/DK64.z64" ]]; then
    say "Using the ROM already in $data_dir."
else
    say "Next: copy your own Donkey Kong 64 US 1.0 (NTSC-U) .z64 ROM to"
    say "  $data_dir/DK64.z64"
    say "(or run this again with --rom /path/to/your.z64). Load ROM in the game says the same."
fi

# ---- the library entry ---------------------------------------------------------
say "Adding $name to the Steam library (Steam restarts for a moment) ..."
python3 "$install_dir/steam/steam_shortcut.py" add "$name" "$install_dir/start-dk64vr.sh" "$install_dir" \
    --vr --compat SteamLinuxRuntime_4-arm64 --refresh 72 --eye 2160

cat <<EOF

Done. Start "$name" from your Steam library; it opens in VR.
ROM: $data_dir/DK64.z64
Saves and settings: $data_dir
Log of the last run: $install_dir/run-stdout.txt
EOF
