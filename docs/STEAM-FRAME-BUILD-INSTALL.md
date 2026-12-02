# Steam Frame build and install

This guide builds the standalone Steam Frame target: a Linux ARM64 package. The build host can be Linux, macOS, or Windows running a Linux shell under WSL2; it does not need to be ARM64. A Windows or desktop VR executable is a different target and is not the Frame package.

## Build host

The build host needs Bash, Git, Python 3, Perl's `shasum` command, and Docker with Buildx. The wrapper checks the ROM and the public VR dependency preparation script checks patch hashes with `shasum`. On Windows, use Docker Desktop with WSL2 integration, clone and build inside the Linux distribution's filesystem, and run these commands from Bash. See Microsoft's [install WSL](https://learn.microsoft.com/windows/wsl/install) instructions and Docker's [WSL2 integration](https://docs.docker.com/desktop/features/wsl/use-wsl/) and [multi-platform builds with emulation](https://docs.docker.com/build/building/multi-platform/) guides. `docker buildx inspect --bootstrap` should list `linux/arm64` under supported platforms. ARM64 emulation can make this compiler and game-code build slow.

On an ARM64 Linux Docker host, the default Docker platform is already the target. On x86-64 Linux, macOS, or WSL2, set `DOCKER_PLATFORM=linux/arm64`; the wrapper builds and loads the target image with Buildx, then runs the build inside that ARM64 image.

## Build on Frame Desktop

The script also supports building natively on the Frame's ARM64 Linux host if Docker and an ARM64-capable Buildx builder are already available in your writable home-directory environment. From that checkout, leave `DOCKER_PLATFORM` unset and run:

```sh
export DK64_ROM="$HOME/game-data/owned-us-rom.z64"
DK64_VR=1 JOBS=4 tools/docker/build-linux.sh all
```

This repository does not set up Docker or add packages to SteamOS; if Docker is unavailable, build on an external Linux, macOS, or WSL2 host instead.

## Build the Frame package

Clone the Frame branch with its submodules and set `DK64_ROM` to your own supported US 1.0 `.z64` image. The script checks its SHA-1 before generating game code.

```sh
git clone --recurse-submodules --branch steam-frame https://github.com/astromaddie/dk64-vr.git
cd dk64-vr
export DK64_ROM="$HOME/game-data/owned-us-rom.z64"
DOCKER_PLATFORM=linux/arm64 DK64_VR=1 JOBS=4 tools/docker/build-linux.sh all
```

On an ARM64 Linux Docker host, omit the `DOCKER_PLATFORM` assignment. The package is written to `build-linux-aarch64-vr/package/DK64Recompiled/`; it contains the ARM64 game, assets, runtime libraries and `LAUNCH-STEAM-FRAME.sh`, but not your ROM. Do not use `BUILDING.md`'s generic desktop build output as a Frame package.

## Install on the Frame

Wrap the package into the same install zip a release uses, then copy the zip's folder to the Frame (or run it with `--frame` from the build host):

```sh
tools/frame-release/make-release.sh build-linux-aarch64-vr/package/DK64Recompiled dist 0.1.1
unzip dist/DK64VR-v0.1.1-SteamFrame-install.zip -d dist
dist/DK64VR-v0.1.1-SteamFrame/install-dk64vr.sh --frame steamos@<frame-name>.local --rom "/path on the Frame/DK64.z64"
```

The installer puts the game in `~/Games/DK64VR`, adds "DK64 VR" to the Steam library as an ordinary VR entry (Steam Linux Runtime ARM64, 72 Hz and 2160 per eye in SteamVR's per-app settings) and restarts Steam once. Start it from the library so Steam supplies SteamVR and controller input. `--uninstall` removes the entry and the install folder.

The ROM is your own US 1.0 `.z64`, SHA-1 `cf806ff2603640a748fca5026ded28802f1f4a50`. `--rom` checks it and copies it to `~/.local/share/DK64Recompiled/DK64.z64`, or copy it there yourself:

```sh
sha1sum "$HOME/game-data/owned-us-rom.z64"
mkdir -p "$HOME/.local/share/DK64Recompiled"
cp "$HOME/game-data/owned-us-rom.z64" "$HOME/.local/share/DK64Recompiled/DK64.z64"
```

Saves, settings and mods stay in that folder too. A single `.z64`, `.n64` or `.v64` file there is also picked up under the right name, and a byte-swapped `.n64`/`.v64` copy is converted on the first Load ROM.

The Frame has no desktop file dialog, so the Frame build doesn't open one. Load ROM checks `DK64.z64` in the data folder instead. A good ROM turns the button into Start Game. A missing, unreadable or wrong file gets a prompt in the launcher with the exact path, the dump it wants and what it found, and OK takes you back to the launcher. Fix the file and press Load ROM again; there's no need to restart. A wrong file stays on disk so the prompt can describe it. Desktop builds keep the normal file dialog unless they're started with `RECOMP_STEAM_FRAME=1`.

The devkit route (`tools/steam_frame/deploy.sh`, which uploads to `~/devkit-game/DK64VR` and runs `LAUNCH-STEAM-FRAME.sh`) still works for development.
