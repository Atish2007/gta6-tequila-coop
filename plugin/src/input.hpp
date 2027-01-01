// Host<->plugin input bridge (reader side). The HOST owns the 96-byte shared
// page and the isolation: it publishes every physical pad raw and applies the
// route we write here, so only the selected device reaches player 1.
// Contract (verified against the host module gameinput/coop_input.rs):
//   address 0x5A52434F0000, magic 0x504F4F43 ("COOP"), version 1,
//   u32 magic, version, route, sequence, connected; Pad pads[4]; u32 cameraRoute,
//   passengerCombat. Pad = u64 buttonsAndSticks + u32 look. Sequence is a seqlock:
//   odd = a write is in flight. Routes: 0 legacy, 1 keyboard, 2 muted, 3..6 pad 1..4.
#pragma once
#include <cstdint>

namespace coop::input {

// Button bits as the HOST packs them: Tequila's PadState layout, NOT XInput.
// Source of truth: recompdev/tequila v0.8.2, crates/larp-hle/src/modules/gameinput.rs
//   MENU 0x1, VIEW 0x2, A 0x4, B 0x8, X 0x10, Y 0x20, UP 0x40, DOWN 0x80,
//   LEFT 0x100, RIGHT 0x200, LEFT_SHOULDER 0x400, RIGHT_SHOULDER 0x800,
//   LEFT_STICK 0x1000 (L3), RIGHT_STICK 0x2000 (R3), L2 0x4000, R2 0x8000.
namespace btn {
inline constexpr std::uint16_t Menu = 0x0001, View = 0x0002;
inline constexpr std::uint16_t A = 0x0004, B = 0x0008, X = 0x0010, Y = 0x0020;
inline constexpr std::uint16_t Up = 0x0040, Down = 0x0080, Left = 0x0100, Right = 0x0200;
inline constexpr std::uint16_t LeftShoulder = 0x0400, RightShoulder = 0x0800;
inline constexpr std::uint16_t LeftStick = 0x1000, RightStick = 0x2000;
inline constexpr std::uint16_t L2 = 0x4000, R2 = 0x8000;
}  // namespace btn

struct Pad {
    std::uint16_t buttons = 0;
    float lx = 0.0f, ly = 0.0f;  // left stick, -1..1, deadzoned
    float rx = 0.0f, ry = 0.0f;  // right stick (look)
    float lt = 0.0f, rt = 0.0f;  // triggers 0..1
    bool connected = false;
    bool Down(std::uint16_t mask) const { return (buttons & mask) != 0; }
};

struct Snapshot {
    bool valid = false;          // the host page was found and read coherently
    std::uint32_t connected = 0; // bitmask of live pads
    Pad pads[4];
};

// True once the host page is mapped (host must run with TEQUILA_COOP=1).
bool Available();
// Bitmask of live pads (bit k = Controller k+1). 0 when the page is absent.
std::uint32_t ConnectedMask();
// Reads a coherent snapshot; false when the page is absent or never settled.
bool Read(Snapshot& out);
// Route codes: 0 legacy, 1 keyboard, 2 muted, 3..6 = controller 1..4.
void SetRoute(int code);
void SetCameraRoute(int code);
void SetPassengerCombat(bool on);

}  // namespace coop::input
