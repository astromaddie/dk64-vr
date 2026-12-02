#include "frame_rom.h"

#include <array>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <string>
#include <system_error>
#include <vector>

#include "recompui/recompui.h"
#include "xxHash/xxh3.h"

namespace fs = std::filesystem;

namespace {
    // What players can check with sha1sum. The runtime itself accepts the XXH3-64 in the
    // game entry; both describe the same unmodified US 1.0 cartridge dump.
    constexpr const char *dump_label = "US 1.0 (NTSC-U)";
    constexpr const char *expected_sha1 = "cf806ff2603640a748fca5026ded28802f1f4a50";

    enum class State {
        Good,
        Missing,
        NotAFile,
        Unreadable,
        Empty,
        Wrong,
        ConvertFailed,
    };

    struct Report {
        State state = State::Missing;
        fs::path path;
        std::string link_target;
        bool converted = false;
        uintmax_t size = 0;
        std::string sha1;
        std::string cause;
        std::string error;
    };

    // A small SHA-1, used only to describe a wrong file in the same terms as sha1sum.
    std::string sha1_hex(const std::vector<uint8_t> &data) {
        uint32_t h[5] = { 0x67452301, 0xEFCDAB89, 0x98BADCFE, 0x10325476, 0xC3D2E1F0 };
        auto rol = [](uint32_t v, int s) { return (v << s) | (v >> (32 - s)); };
        auto block = [&](const uint8_t *p) {
            uint32_t w[80];
            for (int i = 0; i < 16; i++) {
                w[i] = (uint32_t(p[i * 4]) << 24) | (uint32_t(p[i * 4 + 1]) << 16) | (uint32_t(p[i * 4 + 2]) << 8) | p[i * 4 + 3];
            }
            for (int i = 16; i < 80; i++) {
                w[i] = rol(w[i - 3] ^ w[i - 8] ^ w[i - 14] ^ w[i - 16], 1);
            }
            uint32_t a = h[0], b = h[1], c = h[2], d = h[3], e = h[4];
            for (int i = 0; i < 80; i++) {
                uint32_t f, k;
                if (i < 20) { f = (b & c) | (~b & d); k = 0x5A827999; }
                else if (i < 40) { f = b ^ c ^ d; k = 0x6ED9EBA1; }
                else if (i < 60) { f = (b & c) | (b & d) | (c & d); k = 0x8F1BBCDC; }
                else { f = b ^ c ^ d; k = 0xCA62C1D6; }
                uint32_t t = rol(a, 5) + f + e + k + w[i];
                e = d; d = c; c = rol(b, 30); b = a; a = t;
            }
            h[0] += a; h[1] += b; h[2] += c; h[3] += d; h[4] += e;
        };

        size_t full = data.size() / 64 * 64;
        for (size_t i = 0; i < full; i += 64) {
            block(data.data() + i);
        }
        uint8_t tail[128] = {};
        size_t rest = data.size() - full;
        if (rest) {
            std::memcpy(tail, data.data() + full, rest);
        }
        tail[rest] = 0x80;
        size_t tail_len = rest + 1 + 8 <= 64 ? 64 : 128;
        uint64_t bits = uint64_t(data.size()) * 8;
        for (int i = 0; i < 8; i++) {
            tail[tail_len - 1 - i] = uint8_t(bits >> (i * 8));
        }
        for (size_t i = 0; i < tail_len; i += 64) {
            block(tail + i);
        }

        char out[41];
        for (int i = 0; i < 5; i++) {
            std::snprintf(out + i * 8, 9, "%08x", h[i]);
        }
        return std::string(out, 40);
    }

    // The N64 header magic in big-endian (.z64), 16-bit swapped (.v64) and 32-bit swapped
    // (.n64) order. Returns the XOR that maps an index to big-endian order, or -1.
    int byte_order_xor(const std::vector<uint8_t> &data) {
        if (data.size() < 4) {
            return -1;
        }
        const uint8_t magic[4] = { 0x80, 0x37, 0x12, 0x40 };
        for (int x : { 0, 1, 3 }) {
            bool match = true;
            for (int i = 0; i < 4; i++) {
                match = match && data[i ^ x] == magic[i];
            }
            if (match) {
                return x;
            }
        }
        return -1;
    }

    std::vector<uint8_t> to_big_endian(std::vector<uint8_t> data, int x) {
        data.resize((data.size() + 3) & ~size_t(3));
        if (x != 0) {
            for (size_t i = 0; i < data.size(); i += 4) {
                uint8_t b[4] = { data[i], data[i + 1], data[i + 2], data[i + 3] };
                for (int j = 0; j < 4; j++) {
                    data[i + (j ^ x)] = b[j];
                }
            }
        }
        return data;
    }

    std::string header_name(const std::vector<uint8_t> &be) {
        std::string name;
        for (size_t i = 0x20; i < 0x34 && i < be.size(); i++) {
            char c = char(be[i]);
            name += (c >= 0x20 && c < 0x7F) ? c : ' ';
        }
        size_t end = name.find_last_not_of(' ');
        return end == std::string::npos ? std::string() : name.substr(0, end + 1);
    }

    std::string likely_cause(const std::vector<uint8_t> &raw, const recomp::GameEntry &entry) {
        int x = byte_order_xor(raw);
        if (x < 0 || raw.size() < 0x40) {
            return "This doesn't look like an N64 ROM.";
        }
        std::vector<uint8_t> be = to_big_endian(raw, x);
        std::string name = header_name(be);
        if (name.rfind(entry.internal_name, 0) != 0) {
            if (name.empty()) {
                return "This is a ROM for another game.";
            }
            return "This is a ROM for another game (" + name + ").";
        }
        switch (be[0x3E]) {
            case 'E':
                return "This is the US " + entry.display_name + ", but not an unmodified 1.0 dump. It may be patched, a later revision or a bad dump.";
            case 'P':
                return "This is the European version of " + entry.display_name + ". The game needs the US one.";
            case 'J':
                return "This is the Japanese version of " + entry.display_name + ". The game needs the US one.";
            case 'U':
                return "This is the Australian version of " + entry.display_name + ". The game needs the US one.";
            default:
                return "This is another version of " + entry.display_name + ". The game needs the US one.";
        }
    }

    std::string with_commas(uintmax_t v) {
        std::string s = std::to_string(v);
        for (int i = int(s.size()) - 3; i > 0; i -= 3) {
            s.insert(size_t(i), ",");
        }
        return s;
    }

    // RmlUi only wraps at spaces, so a long path would run out of the 700 dp prompt. Break it
    // after a slash instead, about 56 characters a line (the prompt fits about 65).
    std::string wrap_path(const std::string &path) {
        constexpr size_t width = 56;
        std::string out;
        size_t line = 0;
        size_t i = 0;
        while (i < path.size()) {
            size_t next = path.find('/', i + 1);
            std::string part = path.substr(i, next == std::string::npos ? std::string::npos : next - i);
            if (line > 0 && line + part.size() > width) {
                out += '\n';
                line = 0;
            }
            while (part.size() > width) {
                out += part.substr(0, width) + '\n';
                part.erase(0, width);
            }
            out += part;
            line += part.size();
            i += next == std::string::npos ? path.size() : next - i;
        }
        return out;
    }

    bool write_converted(const fs::path &path, const std::vector<uint8_t> &data, std::string &error) {
        // Written beside the target and renamed over it, so a DK64.z64 link to the player's
        // own .v64/.n64 file is replaced by the converted copy instead of overwriting their file.
        fs::path tmp = path;
        tmp += ".converting";
        {
            std::ofstream out{ tmp, std::ios::binary | std::ios::trunc };
            if (out.good()) {
                out.write(reinterpret_cast<const char *>(data.data()), std::streamsize(data.size()));
                out.flush();
            }
            if (!out.good()) {
                error = std::strerror(errno);
                std::error_code ec;
                fs::remove(tmp, ec);
                return false;
            }
        }
        std::error_code ec;
        fs::rename(tmp, path, ec);
        if (ec) {
            error = ec.message();
            fs::remove(tmp, ec);
            return false;
        }
        return true;
    }

    Report probe(const recomp::GameEntry &entry) {
        Report r;
        std::error_code ec;
        r.path = fs::absolute(recomp::get_config_path() / entry.stored_filename(), ec).lexically_normal();
        if (ec) {
            r.path = recomp::get_config_path() / entry.stored_filename();
        }

        if (fs::is_symlink(fs::symlink_status(r.path, ec))) {
            r.link_target = fs::read_symlink(r.path, ec).string();
        }
        fs::file_status st = fs::status(r.path, ec);
        if (!fs::exists(st)) {
            r.state = State::Missing;
            return r;
        }
        if (!fs::is_regular_file(st)) {
            r.state = State::NotAFile;
            return r;
        }

        std::vector<uint8_t> raw;
        {
            std::ifstream in{ r.path, std::ios::binary };
            if (!in.good()) {
                r.state = State::Unreadable;
                r.error = std::strerror(errno);
                return r;
            }
            in.seekg(0, std::ios::end);
            std::streamoff len = in.tellg();
            in.seekg(0, std::ios::beg);
            if (len < 0 || !in.good()) {
                r.state = State::Unreadable;
                r.error = "it couldn't be read";
                return r;
            }
            raw.resize(size_t(len));
            in.read(reinterpret_cast<char *>(raw.data()), len);
            if (in.gcount() != len) {
                r.state = State::Unreadable;
                r.error = "it couldn't be read to the end";
                return r;
            }
        }
        r.size = raw.size();
        if (raw.empty()) {
            r.state = State::Empty;
            return r;
        }

        if (XXH3_64bits(raw.data(), raw.size()) == entry.rom_hash) {
            r.state = State::Good;
            return r;
        }

        // The right game in .v64/.n64 byte order: convert it the way the desktop import does.
        int x = byte_order_xor(raw);
        if (x > 0) {
            std::vector<uint8_t> be = to_big_endian(raw, x);
            if (XXH3_64bits(be.data(), be.size()) == entry.rom_hash) {
                if (!write_converted(r.path, be, r.error)) {
                    r.state = State::ConvertFailed;
                    return r;
                }
                r.state = State::Good;
                r.converted = true;
                return r;
            }
        }

        r.state = State::Wrong;
        r.sha1 = sha1_hex(raw);
        r.cause = likely_cause(raw, entry);
        return r;
    }

    const char *state_name(State s) {
        switch (s) {
            case State::Good: return "good";
            case State::Missing: return "missing";
            case State::NotAFile: return "not a regular file";
            case State::Unreadable: return "unreadable";
            case State::Empty: return "empty";
            case State::Wrong: return "wrong hash";
            case State::ConvertFailed: return "conversion failed";
        }
        return "?";
    }

    Report probe_logged(const recomp::GameEntry &entry, const char *why) {
        auto start = std::chrono::steady_clock::now();
        Report r = probe(entry);
        double ms = std::chrono::duration<double, std::milli>(std::chrono::steady_clock::now() - start).count();
        std::fprintf(stderr, "[rom] %s: %s is %s%s (%.1f ms)\n", why, r.path.string().c_str(), state_name(r.state),
            r.converted ? ", converted from swapped byte order" : "", ms);
        return r;
    }

    void show_prompt(const Report &r, const recomp::GameEntry &entry) {
        const std::string game = entry.display_name + " " + dump_label;
        const std::string path = wrap_path(r.path.string());
        const std::string retry = "Then press Load ROM again.";
        const std::string expected = "Its SHA-1 should be:\n" + std::string(expected_sha1);
        std::string header;
        std::string body;

        switch (r.state) {
            case State::Good:
                return;
            case State::Missing:
                header = "ROM Not Found";
                body = "This needs your own " + game + " ROM.\n\nCopy it to:\n" + path + "\n\n" + expected;
                if (!r.link_target.empty()) {
                    body += "\n\nRight now that name is a link to " + r.link_target + ", which doesn't exist.";
                }
                body += "\n\n" + retry;
                break;
            case State::NotAFile:
                header = "Can't Read the ROM";
                body = "There's something at:\n" + path + "\nbut it isn't a file. Put your " + game + " ROM there as a file.\n\n" +
                    expected + "\n\n" + retry;
                break;
            case State::Unreadable:
                header = "Can't Read the ROM";
                body = "There's a ROM at:\n" + path + "\nbut it can't be read (" + r.error + "). Check the file and its permissions.\n\n" +
                    retry;
                break;
            case State::ConvertFailed:
                header = "Can't Read the ROM";
                body = "The ROM at:\n" + path + "\nis the right game in swapped byte order, but the converted copy couldn't be written (" +
                    r.error + "). Check the folder is writable.\n\n" + retry;
                break;
            case State::Empty:
                header = "Wrong ROM";
                body = "The file at:\n" + path + "\nis empty. The copy may not have finished.\n\nCopy your " + game + " ROM there.\n\n" +
                    expected + "\n\n" + retry;
                break;
            case State::Wrong:
                header = "Wrong ROM";
                body = "The file at:\n" + path + "\nisn't the " + game + " ROM. " + r.cause + "\n\nFound " + with_commas(r.size) +
                    " bytes with SHA-1:\n" + r.sha1 + "\n\n" + expected + "\n\nReplace the file, then press Load ROM again.";
                break;
        }

        recompui::open_info_prompt(header, body, "OK", {}, recompui::ButtonStyle::Tertiary);
    }
}

namespace dk64::frame_rom {
    bool is_frame_mode() {
#ifdef RECOMP_STEAM_FRAME
        return true;
#else
        const char *env = std::getenv("RECOMP_STEAM_FRAME");
        return env != nullptr && std::strcmp(env, "1") == 0;
#endif
    }

    void apply_startup_policy() {
        if (is_frame_mode()) {
            recomp::set_preserve_invalid_stored_roms(true);
        }
    }

    void install(recompui::GameOptionsMenu *menu, const recomp::GameEntry &entry) {
        if (!is_frame_mode()) {
            return;
        }
        std::fprintf(stderr, "[rom] Steam Frame mode: Load ROM checks the stored ROM instead of opening a file dialog\n");

        menu->set_rom_selection_override([entry](std::function<void(bool)> done) {
            Report r = probe_logged(entry, "Load ROM");
            if (r.state == State::Good && recomp::rescan_stored_rom(entry.game_id)) {
                done(true);
                return;
            }
            show_prompt(r, entry);
            done(false);
        });

        menu->set_start_game_preflight([entry]() {
            Report r = probe_logged(entry, "Start Game");
            if (r.state == State::Good && recomp::rescan_stored_rom(entry.game_id)) {
                return true;
            }
            recomp::rescan_stored_rom(entry.game_id);
            show_prompt(r, entry);
            return false;
        });
    }
}
