#pragma once

// Steam Frame ROM handling. The Frame has no desktop file portal and no native message
// boxes, so in Frame mode Load ROM checks the stored ROM where the game keeps it and explains
// what's wrong in an in-launcher prompt instead of opening a file dialog.

#include "librecomp/game.hpp"

namespace recompui {
    class GameOptionsMenu;
}

namespace dk64::frame_rom {
    // True when built with RECOMP_STEAM_FRAME or started with RECOMP_STEAM_FRAME=1.
    bool is_frame_mode();
    // Call before recomp::start: keeps a wrong stored ROM on disk so Load ROM can describe it.
    void apply_startup_policy();
    // Installs the Load ROM override and the Start Game check on the launcher's menu.
    void install(recompui::GameOptionsMenu *menu, const recomp::GameEntry &entry);
}
