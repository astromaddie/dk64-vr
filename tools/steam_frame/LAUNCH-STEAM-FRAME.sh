#!/usr/bin/env bash
# The devkit title DK64Recompiled runs this (deploy.sh registers it). Steam starts it, which is
# also what gives the game its controllers; a binary started from SSH sees none. Logs go to
# run-stdout.txt beside this script.
#
# The ROM is not part of the package. The game keeps its own copy of the ROM, its saves
# (saves/), mods (mods/), settings and controller bindings in one folder, and this script points
# that folder at $XDG_DATA_HOME/DK64Recompiled (default ~/.local/share/DK64Recompiled) through
# APP_FOLDER_PATH. Without the variable the game would use ~/.config/DK64Recompiled.
#
# Put the user's own US ROM in that folder as DK64.z64 (any other single .z64, .n64 or .v64 file
# there is linked to that name); it is checked against the game's hash. RECOMP_STEAM_FRAME=1
# makes Load ROM check that file and say what's wrong in the launcher, instead of opening a
# desktop file dialog the Frame doesn't have. A byte-swapped .n64/.v64 is converted in place.
set -euo pipefail

here="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
# The game finds assets/ and recompcontrollerdb.txt relative to its working directory.
cd "$here"

# The Frame runs gamescope with Xwayland on :0.
export SDL_VIDEODRIVER="${SDL_VIDEODRIVER:-x11}"
export DISPLAY="${DISPLAY:-:0}"

export RECOMP_STEAM_FRAME=1

data="${XDG_DATA_HOME:-$HOME/.local/share}/DK64Recompiled"
# An install made with install-dk64vr.sh --data keeps its data folder's path beside the launcher.
[[ ! -f "$here/data-folder.txt" ]] || data="$(< "$here/data-folder.txt")"
export APP_FOLDER_PATH="${APP_FOLDER_PATH:-$data}"
mkdir -p "$APP_FOLDER_PATH"

# -L as well: a link whose target is gone isn't -e, and ln would fail on it.
canonical="$APP_FOLDER_PATH/DK64.z64"
if [[ ! -e "$canonical" ]]; then
	shopt -s nullglob nocaseglob
	roms=()
	for rom in "$APP_FOLDER_PATH"/*.z64 "$APP_FOLDER_PATH"/*.n64 "$APP_FOLDER_PATH"/*.v64; do
		[[ "$rom" -ef "$canonical" || ! -f "$rom" ]] || roms+=("$rom")
	done
	shopt -u nullglob nocaseglob
	if ((${#roms[@]} == 1)); then
		[[ ! -L "$canonical" ]] || rm -f "$canonical"
		ln -s "${roms[0]}" "$canonical"
	fi
fi

# One-shot diagnostics for an unattended run (standard.md section 8): a Steam launch has fixed
# arguments, so they come from $APP_FOLDER_PATH/vr-diag, which is read and deleted here, so a
# normal launch never inherits them. Lines are DK64_VR_<KEY>=<value>, RT64_VR_<NAME>=<value> or
# driver variables (TU_*, FD_*, MESA_*, VK_*, FDM_DEBUG, DISABLE_VULKAN_FDM_INJECTION_LAYER),
# all exported, or ARGS=<extra
# game arguments>, e.g. ARGS=--game dk64 to skip the launcher.
diag="$APP_FOLDER_PATH/vr-diag"
diag_lines=()
extra_args=()
if [[ -f "$diag" ]]; then
	while IFS= read -r line || [[ -n "$line" ]]; do
		case "$line" in
			DK64_VR_*=* | RT64_VR_*=* | TU_*=* | FD_*=* | MESA_*=* | VK_*=* | FDM_DEBUG=* | DISABLE_VULKAN_FDM_INJECTION_LAYER=*) export "${line?}"; diag_lines+=("$line") ;;
			ARGS=*) read -r -a extra_args <<< "${line#ARGS=}"; diag_lines+=("$line") ;;
		esac
	done < "$diag"
	rm -f "$diag"
fi

log="${DK64_LOG:-run-stdout.txt}"
{
	echo "[launch] $(date -Is) $here/DK64Recompiled $*"
	echo "[launch] data dir $APP_FOLDER_PATH"
	[[ -e "$APP_FOLDER_PATH/DK64.z64" ]] || echo "[launch] no DK64.z64 in $APP_FOLDER_PATH: Load ROM will say where to put it"
	if ((${#diag_lines[@]})); then
		echo "[vr] diag: ${diag_lines[*]}"
	else
		echo "[vr] diag: no vr-diag file"
	fi
} > "$log"

exec ./DK64Recompiled "$@" ${extra_args[@]+"${extra_args[@]}"} >> "$log" 2>&1
