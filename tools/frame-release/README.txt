DK64 VR for the Steam Frame
===========================

DK64: Rekongpiled (the Donkey Kong 64 recompilation) in VR on the Steam Frame, as a native
Linux ARM64 program with an OpenXR renderer. Source: https://github.com/astromaddie/dk64-vr
(branch steam-frame).

You need your own Donkey Kong 64 ROM: the US 1.0 (NTSC-U) cartridge dump as a .z64, SHA-1
cf806ff2603640a748fca5026ded28802f1f4a50. No ROM is in this download.

Install, on the Frame (a terminal in Desktop Mode, or SSH):

    ./install-dk64vr.sh --rom /path/to/your/DK64.z64

or from a computer that can SSH to the Frame:

    ./install-dk64vr.sh --frame steamos@<frame-name>.local --rom "/path on the Frame/DK64.z64"

The ROM file is read on the Frame and copied to ~/.local/share/DK64Recompiled/DK64.z64.
Without --rom, copy it there yourself. If it's missing or wrong, Load ROM in the game tells
you which file it wants and where, and you can fix it and press Load ROM again.

It adds "DK64 VR" to your Steam library as a normal VR entry. Steam restarts once. Start it
from the library. Your ROM, saves and settings stay in ~/.local/share/DK64Recompiled, so
running a newer installer to update keeps them. The previous version's files are kept in
the install folder under previous/.

./install-dk64vr.sh --uninstall removes the entry and the install folder (~/Games/DK64VR).
Your ROM, saves and settings stay.

The log of the last run is run-stdout.txt in the install folder.
