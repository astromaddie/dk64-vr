#!/usr/bin/env bash
# Wraps the staged Steam Frame package (tools/docker/build-linux.sh package with DK64_VR=1,
# which leaves build-linux-aarch64-vr/package/DK64Recompiled) into the install zip.
#
#   tools/frame-release/make-release.sh PACKAGE_DIR OUT_DIR [VERSION]
#
# Writes OUT_DIR/DK64VR-v<VERSION>-SteamFrame-install.zip and OUT_DIR/SHA256SUMS. The zip has
# the full build (upstream DK64: Rekongpiled ships full builds too), the launcher, the
# libraries the Frame's runtime lacks, the notices, the installer and its Steam helper. It
# never has a ROM: the player brings their own. Refuses anything that looks like a ROM or save.
set -euo pipefail
src="${1:?package dir (build-linux-aarch64-vr/package/DK64Recompiled)}"; out="${2:?output dir}"; ver="${3:-0.1.1}"
here="$(cd "$(dirname "$0")" && pwd)"
repo="$(cd "$here/../.." && pwd)"
src="$(cd "$src" && pwd)"; mkdir -p "$out"; out="$(cd "$out" && pwd)"
[[ -x "$src/DK64Recompiled" && -x "$src/LAUNCH-STEAM-FRAME.sh" ]] || { echo "$src is not a package (no DK64Recompiled / LAUNCH-STEAM-FRAME.sh)" >&2; exit 1; }
file "$src/DK64Recompiled" | grep -q 'ARM aarch64' || { echo "DK64Recompiled is not a Linux ARM64 program" >&2; exit 1; }

work="$(mktemp -d)"; trap 'rm -rf "$work"' EXIT
top="DK64VR-v$ver-SteamFrame"
mkdir -p "$work/$top/app" "$work/$top/steam"
cp -R "$src/." "$work/$top/app/"
rm -f "$work/$top/app"/run-*.txt "$work/$top/app/data-folder.txt"
cp -R "$here/notices/THIRD-PARTY-NOTICES.txt" "$here/notices/THIRD-PARTY-LICENSES" "$work/$top/app/"
cp "$here/README.txt" "$work/$top/README.txt"
cp "$here/README.txt" "$work/$top/app/README.txt"
cp "$here/steam_shortcut.py" "$work/$top/steam/"
cp "$here/install-dk64vr.sh" "$work/$top/"
chmod +x "$work/$top/install-dk64vr.sh" "$work/$top/app/DK64Recompiled" "$work/$top/app/LAUNCH-STEAM-FRAME.sh"
{
    echo "DK64 VR $ver for the Steam Frame"
    echo "source commit:  $(git -C "$repo" rev-parse HEAD)"
    echo "built:          $(date -u +%Y-%m-%dT%H:%MZ)"
    echo "The game code was generated from the owner's US 1.0 ROM (SHA-1 checked by"
    echo "tools/docker/build-linux.sh). No ROM or ROM-derived data file is in this package."
} > "$work/$top/app/BUILD-INFO.txt"

# no ROMs, saves or generated sources
bad="$(find "$work/$top" \( -iname '*.z64' -o -iname '*.n64' -o -iname '*.v64' -o -iname '*.rom' -o -iname '*.sav' \
    -o -iname '*.eep' -o -iname '*.fla' -o -iname '*.sra' -o -iname '*.mpk' -o -iname 'saves' -o -iname '*.c' -o -iname '*.cpp' \))"
[[ -z "$bad" ]] || { echo "ROM, save or source in the package:" >&2; echo "$bad" >&2; exit 1; }

zip="$out/DK64VR-v$ver-SteamFrame-install.zip"
rm -f "$zip"
(cd "$work" && zip -qr -X "$zip" "$top")
(cd "$out" && shasum -a 256 "$(basename "$zip")" > SHA256SUMS)
echo "$zip"
