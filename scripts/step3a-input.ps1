# step3a-input.ps1 -- STEP 3a: per-player input + independent clone movement.
# Adds plugin/src/input.{hpp,cpp} (reader side of the host's 96-byte shared page,
# contract verified against gameinput/coop_input.rs), drives each live clone from
# its own pad with the prior art's proven on-foot task path, and lets you pick
# player 1's device. The HOST keeps P1 isolated to the route we write.
#
#   Ctrl+1  P1 = keyboard        Ctrl+2..5  P1 = controller 1..4
#   Ctrl+6  P1 = host default    Ctrl+7/8/9/0  add / remove / reunite / status
#   Clone: left stick walks, L3 sprints, LB slow-walks, A jumps.
#
# Safety: every anchor is exact and unique; each file's CURRENT hash is verified
# before editing and the RESULT hash after; originals are backed up. Clone tasks
# are gated on FSM ACTIVE, so a transition issues nothing.
$ErrorActionPreference = 'Stop'
$Project = 'C:\Arshia\GTA VI Co-oP'
$stamp   = Get-Date -Format 'yyyyMMdd-HHmmss'
$bk      = Join-Path $Project "backup\step3a-$stamp"
New-Item -ItemType Directory -Force -Path $bk | Out-Null

function Sha([string]$s) {
    [BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash([Text.Encoding]::UTF8.GetBytes($s))).Replace('-','').ToLowerInvariant()
}
function Patch-File([string]$rel, [string]$curSha, [object[]]$edits, [string]$newSha) {
    $path = Join-Path $Project $rel
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { throw "missing: $path" }
    $raw = [IO.File]::ReadAllText($path)
    $eol = if ($raw.Contains("`r`n")) { "`r`n" } else { "`n" }
    $norm = $raw -replace "`r`n", "`n"
    if ((Sha $norm) -ne $curSha) { throw "$rel is not the expected revision - stopping" }
    foreach ($e in $edits) {
        $a = ($e[0] -replace "`r`n","`n"); $n = ($e[1] -replace "`r`n","`n")
        $cnt = ([regex]::Matches($norm, [regex]::Escape($a))).Count
        if ($cnt -ne 1) { throw "anchor found $cnt time(s) in $rel - stopping (expected 1)" }
        $norm = $norm.Replace($a, $n)
    }
    if ((Sha $norm) -ne $newSha) { throw "result hash mismatch for $rel" }
    Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force
    [IO.File]::WriteAllText($path, ($norm -replace "`n",$eol), (New-Object Text.UTF8Encoding($false)))
    Write-Host "[OK] $rel  sha256=$newSha"
}
function New-File([string]$rel, [string]$content, [string]$sha) {
    $path = Join-Path $Project $rel
    $norm = $content -replace "`r`n","`n"
    if ((Sha $norm) -ne $sha) { throw "content hash mismatch for $rel" }
    $parent = Split-Path $path -Parent
    if (-not (Test-Path -LiteralPath $parent -PathType Container)) { New-Item -ItemType Directory -Force -Path $parent | Out-Null }
    if (Test-Path -LiteralPath $path -PathType Leaf) { Copy-Item -LiteralPath $path -Destination (Join-Path $bk (Split-Path $path -Leaf)) -Force }
    [IO.File]::WriteAllText($path, $norm, (New-Object Text.UTF8Encoding($false)))
    Write-Host "[OK] $rel  sha256=$sha (new)"
}

$in_h = @'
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

// XInput button bits (the host packs PadState::buttons, which uses these).
namespace btn {
inline constexpr std::uint16_t DpadUp = 0x0001, DpadDown = 0x0002, DpadLeft = 0x0004, DpadRight = 0x0008;
inline constexpr std::uint16_t Start = 0x0010, Back = 0x0020, LeftThumb = 0x0040, RightThumb = 0x0080;
inline constexpr std::uint16_t LeftShoulder = 0x0100, RightShoulder = 0x0200;
inline constexpr std::uint16_t A = 0x1000, B = 0x2000, X = 0x4000, Y = 0x8000;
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
// Reads a coherent snapshot; false when the page is absent or never settled.
bool Read(Snapshot& out);
// Route codes: 0 legacy, 1 keyboard, 2 muted, 3..6 = controller 1..4.
void SetRoute(int code);
void SetCameraRoute(int code);
void SetPassengerCombat(bool on);

}  // namespace coop::input

'@

$in_c = @'
#include "input.hpp"

#include <windows.h>

#include <atomic>
#include <cmath>
#include <cstddef>

namespace coop::input {
namespace {

struct PagePad {
    std::atomic<std::uint64_t> buttonsAndSticks;
    std::atomic<std::uint32_t> look;
};

struct Page {
    std::atomic<std::uint32_t> magic, version, route, sequence, connected;
    PagePad pads[4];
    std::atomic<std::uint32_t> cameraRoute, passengerCombat;
};

static_assert(sizeof(Page) == 96, "host page layout");
static_assert(offsetof(Page, pads) == 24, "host pads offset");
static_assert(offsetof(Page, cameraRoute) == 88, "host cameraRoute offset");
static_assert(offsetof(Page, passengerCombat) == 92, "host passengerCombat offset");
static_assert(std::atomic<std::uint32_t>::is_always_lock_free, "lock-free u32");
static_assert(std::atomic<std::uint64_t>::is_always_lock_free, "lock-free u64");

constexpr std::uintptr_t kAddress = 0x5A52434F0000ull;
constexpr std::uint32_t kMagic = 0x504F4F43u;

Page* FindPage() {
    auto* page = reinterpret_cast<Page*>(kAddress);
    MEMORY_BASIC_INFORMATION info{};
    if (!VirtualQuery(page, &info, sizeof(info))) return nullptr;
    if (info.BaseAddress != page || info.State != MEM_COMMIT || info.Protect != PAGE_READWRITE ||
        info.RegionSize < sizeof(Page))
        return nullptr;
    if (page->magic.load(std::memory_order_acquire) != kMagic) return nullptr;
    if (page->version.load(std::memory_order_relaxed) != 1u) return nullptr;
    return page;
}

Page* Cached() {
    static Page* page = FindPage();  // the host maps it before any plugin loads
    return page;
}

float Stick(std::uint16_t raw) {
    const float v = static_cast<float>(static_cast<std::int16_t>(raw)) / 32767.0f;
    return v < -1.0f ? -1.0f : (v > 1.0f ? 1.0f : v);
}

// Radial deadzone: keeps a resting stick from drifting a clone.
void Deadzone(float& x, float& y) {
    const float mag = std::hypot(x, y);
    constexpr float kDead = 0.18f;
    if (mag <= kDead) { x = 0.0f; y = 0.0f; return; }
    const float scaled = (mag - kDead) / (1.0f - kDead);
    const float k = (scaled > 1.0f ? 1.0f : scaled) / mag;
    x *= k;
    y *= k;
}

}  // namespace

bool Available() { return Cached() != nullptr; }

bool Read(Snapshot& out) {
    out = Snapshot{};
    Page* page = Cached();
    if (!page) return false;
    for (int attempt = 0; attempt < 3; ++attempt) {
        const std::uint32_t seq = page->sequence.load(std::memory_order_acquire);
        if (seq & 1u) continue;  // a host write is in flight
        Snapshot next;
        next.valid = true;
        next.connected = page->connected.load(std::memory_order_relaxed);
        for (int i = 0; i < 4; ++i) {
            const std::uint64_t bs = page->pads[i].buttonsAndSticks.load(std::memory_order_relaxed);
            const std::uint32_t look = page->pads[i].look.load(std::memory_order_relaxed);
            Pad& p = next.pads[i];
            p.connected = (next.connected & (1u << i)) != 0;
            p.buttons = static_cast<std::uint16_t>(bs & 0xFFFFu);
            p.lt = static_cast<float>((bs >> 16) & 0xFFu) / 255.0f;
            p.rt = static_cast<float>((bs >> 24) & 0xFFu) / 255.0f;
            p.lx = Stick(static_cast<std::uint16_t>((bs >> 32) & 0xFFFFu));
            p.ly = Stick(static_cast<std::uint16_t>((bs >> 48) & 0xFFFFu));
            p.rx = Stick(static_cast<std::uint16_t>(look & 0xFFFFu));
            p.ry = Stick(static_cast<std::uint16_t>((look >> 16) & 0xFFFFu));
            Deadzone(p.lx, p.ly);
            Deadzone(p.rx, p.ry);
            if (!p.connected) p = Pad{};
        }
        if (page->sequence.load(std::memory_order_acquire) == seq) {
            out = next;
            return true;
        }
    }
    return false;  // never settled: caller keeps the previous behaviour
}

void SetRoute(int code) {
    if (Page* page = Cached()) page->route.store(static_cast<std::uint32_t>(code), std::memory_order_release);
}

void SetCameraRoute(int code) {
    if (Page* page = Cached()) page->cameraRoute.store(static_cast<std::uint32_t>(code), std::memory_order_release);
}

void SetPassengerCombat(bool on) {
    if (Page* page = Cached()) page->passengerCombat.store(on ? 1u : 0u, std::memory_order_release);
}

}  // namespace coop::input

'@

$pa0 = @'
#include "players.hpp"
'@

$pn0 = @'
#include "players.hpp"
#include "input.hpp"
'@

$pa1 = @'
    Removal removals[3];
'@

$pn1 = @'
    Removal removals[3];
    struct Control {
        int pad = -1;
        bool wasMoving = false;
        bool prevJump = false;
        float lastHdg = -10.0f;
        float lastPace = 0.0f;
        float smoothedPace = 0.0f;
        std::uint64_t lastTaskMs = 0;
    };
    Control ctrl[3];
    int p1Route = 0;
    int loggedPads[3] = {-2, -2, -2};
    std::uint64_t lastAiLockMs = 0;
    bool bridgeWarned = false;
'@

$pa2 = @'
std::uint64_t NowMs() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}
'@

$pn2 = @'
std::uint64_t NowMs() {
    return static_cast<std::uint64_t>(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
}

float Clampf(float v, float lo, float hi) { return v < lo ? lo : (v > hi ? hi : v); }

float WrapRad(float r) {
    constexpr float kTwoPi = 6.28318530718f;
    r = std::fmod(r, kTwoPi);
    if (r < 0.0f) r += kTwoPi;
    return r;
}

float AngleDiff(float a, float b) {
    constexpr float kPi = 3.14159265359f, kTwoPi = 6.28318530718f;
    return std::fabs(std::fmod(a - b + kPi * 3.0f, kTwoPi) - kPi);
}
'@

$pa3 = @'
void GameWorld::CameraOn() { Log("coop: shared camera requested (step 4 wires the pose)"); }
'@

$pn3 = @'
void GameWorld::SetP1Route(int code) {
    if (code < 0) code = 0;
    if (code > 6) code = 6;
    if (code == 2) code = 0;  // a muted P1 is not reachable from the shortcuts
    p_->p1Route = code;
    coop::input::SetRoute(code);
    char line[112];
    std::snprintf(line, sizeof(line), "coop: P1 route=%d (0 legacy, 1 keyboard, 3..6 controller 1..4)", code);
    Log(line);
}

int GameWorld::P1Route() const { return p_->p1Route; }

int GameWorld::ClonePad(int cloneIndex) const {
    if (cloneIndex < 0 || cloneIndex > 2) return -1;
    return p_->ctrl[cloneIndex].pad;
}

// Per-player control. Reads the host's raw pads and drives each live clone with
// its own device; the HOST keeps player 1 isolated to the route we selected.
// Movement mirrors the prior art's proven on-foot path: a short navmesh target
// (4.5 m), desired heading + move-blend ratio, and a refresh threshold so we do
// not re-issue a task every tick. No world writes at all unless allowMutate.
void GameWorld::TickControl(bool allowMutate, double dt) {
    coop::input::Snapshot snap;
    if (!coop::input::Read(snap)) {
        if (!p_->bridgeWarned) {
            p_->bridgeWarned = true;
            Log("coop: host input bridge unavailable (host must run with TEQUILA_COOP=1)");
        }
        return;
    }
    if (dt <= 0.0) dt = 0.016;
    if (dt > 0.1) dt = 0.1;
    const std::uint64_t now = NowMs();

    // Reserve P1's device, then give every clone the lowest free connected pad.
    const int p1Pad = p_->p1Route >= 3 ? p_->p1Route - 3 : -1;
    bool used[4] = {false, false, false, false};
    if (p1Pad >= 0 && p1Pad < 4) used[p1Pad] = true;
    for (int i = 0; i < 3; ++i) {
        Impl::Control& c = p_->ctrl[i];
        if (!Valid(p_->live[i])) { c.pad = -1; c.wasMoving = false; continue; }
        if (c.pad >= 0 && c.pad < 4 && snap.pads[c.pad].connected && !used[c.pad]) {
            used[c.pad] = true;
        } else {
            c.pad = -1;
            c.wasMoving = false;
            for (int k = 0; k < 4; ++k) {
                if (!used[k] && snap.pads[k].connected) { c.pad = k; used[k] = true; break; }
            }
        }
        if (p_->loggedPads[i] != c.pad) {
            p_->loggedPads[i] = c.pad;
            char line[96];
            std::snprintf(line, sizeof(line), "coop: P%d device = controller %d (connected mask %u)",
                          i + 2, c.pad + 1, static_cast<unsigned>(snap.connected));
            Log(line);
        }
    }
    if (!allowMutate) return;

    const Ref player = A::PLAYER_PED_ID();
    if (!Dispatched() || !Valid(player)) return;
    const Vec3 ppos = A::GET_ENTITY_COORDS(player, true);
    if (!Dispatched() || !Finite(ppos)) return;

    // Camera-relative 2D basis. GTA headings run clockwise from +Y, so a camera
    // yaw of z degrees gives forward (-sin z, cos z). The sign convention is
    // CHECKED, not assumed: the camera looks at the player, so if our forward
    // points away from (player - camera) we flip it.
    float fx = 0.0f, fy = 1.0f;
    bool haveBasis = false;
    if (shvi::native_exists("GET_GAMEPLAY_CAM_ROT")) {
        const Vec3 rot = A::GET_GAMEPLAY_CAM_ROT(2);
        if (Dispatched() && Finite(rot)) {
            const float yaw = rot.z * 0.01745329252f;
            fx = -std::sin(yaw);
            fy = std::cos(yaw);
            haveBasis = true;
            if (shvi::native_exists("GET_GAMEPLAY_CAM_COORD")) {
                const Vec3 cp = A::GET_GAMEPLAY_CAM_COORD();
                if (Dispatched() && Finite(cp)) {
                    const float vx = ppos.x - cp.x, vy = ppos.y - cp.y;
                    if (std::hypot(vx, vy) > 0.5f && (fx * vx + fy * vy) < 0.0f) { fx = -fx; fy = -fy; }
                }
            }
        }
    }
    if (!haveBasis) {
        const Vec3 f = A::GET_ENTITY_FORWARD_VECTOR(player);
        if (Dispatched() && Finite(f)) {
            const float len = std::hypot(f.x, f.y);
            if (len > 0.001f) { fx = f.x / len; fy = f.y / len; haveBasis = true; }
        }
    }
    if (!haveBasis) return;
    const float rx = fy, ry = -fx;

    // Keep the city's ambient AI from reclaiming our clones (prior art: every 1 s).
    if (now - p_->lastAiLockMs >= 1000) {
        p_->lastAiLockMs = now;
        for (int i = 0; i < 3; ++i) {
            if (!Valid(p_->live[i])) continue;
            if (shvi::native_exists("SET_BLOCKING_OF_NON_TEMPORARY_EVENTS"))
                A::SET_BLOCKING_OF_NON_TEMPORARY_EVENTS(p_->live[i], true);
            if (shvi::native_exists("SET_PED_KEEP_TASK")) A::SET_PED_KEEP_TASK(p_->live[i], true);
        }
    }

    for (int i = 0; i < 3; ++i) {
        Impl::Control& c = p_->ctrl[i];
        const Ref actor = p_->live[i];
        if (!Valid(actor) || c.pad < 0) continue;
        if (shvi::native_exists("DOES_ENTITY_EXIST") && !A::DOES_ENTITY_EXIST(actor)) continue;
        // Vehicles are a later step: never fight the driver's own tasks.
        if (shvi::native_exists("IS_PED_IN_ANY_VEHICLE") && A::IS_PED_IN_ANY_VEHICLE(actor, false, false, false)) continue;
        const coop::input::Pad& pad = snap.pads[c.pad];
        const bool jump = pad.Down(coop::input::btn::A);
        if (jump && !c.prevJump && shvi::native_exists("TASK_JUMP")) A::TASK_JUMP(actor, true);
        c.prevJump = jump;

        const float mag = std::hypot(pad.lx, pad.ly);
        if (mag > 0.05f) {
            const Vec3 cpos = A::GET_ENTITY_COORDS(actor, true);
            if (!Dispatched() || !Finite(cpos)) continue;
            float dx = fx * pad.ly + rx * pad.lx;
            float dy = fy * pad.ly + ry * pad.lx;
            const float len = std::hypot(dx, dy);
            if (len < 0.001f) continue;
            dx /= len;
            dy /= len;
            const float heading = WrapRad(std::atan2(-dx, dy));
            const bool sprint = pad.Down(coop::input::btn::LeftThumb);
            const bool walk = pad.Down(coop::input::btn::LeftShoulder);
            const float target = sprint ? 3.0f : (walk ? 1.0f : Clampf(0.25f + Clampf(mag, 0.0f, 1.0f) * 1.75f, 0.25f, 2.0f));
            const float alpha = 1.0f - std::exp(-(target > c.smoothedPace ? 12.0f : 16.0f) * static_cast<float>(dt));
            c.smoothedPace = c.wasMoving ? c.smoothedPace + (target - c.smoothedPace) * alpha : target;
            const float turn = c.lastHdg >= 0.0f ? AngleDiff(heading, c.lastHdg) : 3.2f;
            const std::uint64_t elapsed = now - c.lastTaskMs;
            const bool refresh = !c.wasMoving || c.lastHdg < 0.0f || turn > 0.22f ||
                                 (elapsed >= 35 && (turn > 0.10f || std::fabs(target - c.lastPace) > 0.25f)) ||
                                 elapsed >= 340;
            if (refresh) {
                const Vec3 dest{cpos.x + dx * 4.5f, cpos.y + dy * 4.5f, cpos.z, 0.0f};
                const bool reverse = c.wasMoving && c.lastHdg >= 0.0f && turn > 1.2f;
                if (reverse && shvi::native_exists("TASK_GO_STRAIGHT_TO_COORD")) {
                    A::TASK_GO_STRAIGHT_TO_COORD(actor, dest.x, dest.y, dest.z, target, 0, -1, 0, heading, 0.5f, 0);
                } else if (shvi::native_exists("TASK_GO_TO_COORD_ANY_MEANS")) {
                    A::TASK_GO_TO_COORD_ANY_MEANS(actor, dest, target, Ref{}, false, 0, 0.0f);
                }
                c.lastTaskMs = now;
                c.lastHdg = heading;
                c.lastPace = target;
            }
            if (shvi::native_exists("SET_PED_DESIRED_HEADING")) A::SET_PED_DESIRED_HEADING(actor, heading);
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO"))
                A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, c.smoothedPace);
            c.wasMoving = true;
        } else if (c.wasMoving) {
            c.wasMoving = false;
            c.lastHdg = -10.0f;
            c.smoothedPace = 0.0f;
            if (shvi::native_exists("SET_PED_DESIRED_MOVE_BLEND_RATIO")) A::SET_PED_DESIRED_MOVE_BLEND_RATIO(actor, 0.0f);
            if (shvi::native_exists("TASK_STAND_STILL")) A::TASK_STAND_STILL(actor, -1);
            else if (shvi::native_exists("CLEAR_PED_TASKS")) A::CLEAR_PED_TASKS(actor, false, false);
        }
    }
}

void GameWorld::CameraOn() { Log("coop: shared camera requested (step 4 wires the pose)"); }
'@

$pa4 = @'
void GameWorld::InputLegacy() { Log("coop: input route reset to legacy (step 3 wires the bridge)"); }
'@

$pn4 = @'
void GameWorld::InputLegacy() {
    p_->p1Route = 0;
    coop::input::SetRoute(0);
    coop::input::SetCameraRoute(0);
    coop::input::SetPassengerCombat(false);
    for (int i = 0; i < 3; ++i) {
        p_->ctrl[i].pad = -1;
        p_->ctrl[i].wasMoving = false;
        p_->loggedPads[i] = -2;
    }
    Log("coop: input routes reset to legacy");
}
'@

$pa5 = @'
    if (!Dispatched() || !Finite(pos)) return Vec3{NAN, NAN, NAN};
'@

$pn5 = @'
    if (!Dispatched() || !Finite(pos)) return Vec3{NAN, NAN, NAN, 0.0f};
'@

$ha = @'
    void TickCleanup(bool allowMutate);
'@

$hn = @'
    void TickCleanup(bool allowMutate);

    // Per-player control: drive each live clone from its own pad. allowMutate
    // must be false unless the FSM is ACTIVE, so a transition issues no tasks.
    void TickControl(bool allowMutate, double dt);
    void SetP1Route(int code);            // 0 legacy, 1 keyboard, 3..6 controller 1..4
    int P1Route() const;
    int ClonePad(int cloneIndex) const;   // -1 = no device assigned
'@

$ma0 = @'
std::atomic<int> g_add{0}, g_remove{0}, g_reunite{0}, g_status{0};
'@

$mn0 = @'
std::atomic<int> g_add{0}, g_remove{0}, g_reunite{0}, g_status{0};
std::atomic<int> g_route{-1};  // -1 = no pending P1 device change
'@

$ma1 = @'
        case 0x30: g_status.fetch_add(1); break;   // Ctrl+0  log status
'@

$mn1 = @'
        case 0x30: g_status.fetch_add(1); break;   // Ctrl+0  log status
        case 0x31: g_route.store(1); break;        // Ctrl+1  P1 = keyboard
        case 0x32: g_route.store(3); break;        // Ctrl+2  P1 = controller 1
        case 0x33: g_route.store(4); break;        // Ctrl+3  P1 = controller 2
        case 0x34: g_route.store(5); break;        // Ctrl+4  P1 = controller 3
        case 0x35: g_route.store(6); break;        // Ctrl+5  P1 = controller 4
        case 0x36: g_route.store(0); break;        // Ctrl+6  P1 = host default
'@

$ma2 = @'
        Sink(nullptr, line);
    }
}
'@

$mn2 = @'
        Sink(nullptr, line);
        char in[160];
        std::snprintf(in, sizeof(in), "coop input: P1 route=%d  P2 pad=%d  P3 pad=%d  P4 pad=%d",
                      g_world->P1Route(), g_world->ClonePad(0), g_world->ClonePad(1), g_world->ClonePad(2));
        Sink(nullptr, in);
    }
    const int route = g_route.exchange(-1);
    if (route >= 0) g_world->SetP1Route(route);
}
'@

$ma3 = @'
    double accUs = 0.0, peakUs = 0.0;
'@

$mn3 = @'
    double accUs = 0.0, peakUs = 0.0;
    auto prev = std::chrono::steady_clock::now();
'@

$ma4 = @'
        g_world->TickCleanup(st == coop::State::Active || st == coop::State::Idle);
'@

$mn4 = @'
        g_world->TickCleanup(st == coop::State::Active || st == coop::State::Idle);
        const double dt = std::chrono::duration<double>(t0 - prev).count();
        prev = t0;
        g_world->TickControl(st == coop::State::Active, dt);
'@

$ma5 = @'
        accUs += us;
'@

$mn5 = @'
        accUs += static_cast<double>(us);
'@

$ca = @'
add_library(gta6_coop MODULE src/main.cpp src/players.cpp)
'@

$cn = @'
add_library(gta6_coop MODULE src/main.cpp src/players.cpp src/input.cpp)
'@


New-File 'plugin\src\input.hpp' $in_h '85860f7586bf608cea5cb90c6b183eb7c603f4f24908884d95b0d8218810456d'
New-File 'plugin\src\input.cpp' $in_c '8d1903fc18cab6b79ae18dd4f8a7f4154e50e4708dadc678905691fe6c07dae9'
Patch-File 'plugin\src\players.cpp' '65cad642b8e6fc8699402b863cc5c87c4219c6a26add8da16bef50774c0d6665' @( @($pa0,$pn0), @($pa1,$pn1), @($pa2,$pn2), @($pa3,$pn3), @($pa4,$pn4), @($pa5,$pn5) ) '4c580c614fbb3ca0ae53fe70348263a359f0b15947f7592b883c58a1e835ef47'
Patch-File 'plugin\src\players.hpp' 'f199510bb5dcb0c2a7061a1dff6f18bd908a307d9b556ecb3663e35146248d01' @( ,@($ha,$hn) ) '0e3cc205e488862b3ab76c2ad81ab50aa8ea4355b5fc1c41369980f8c548ebc2'
Patch-File 'plugin\src\main.cpp'    '31d834e3258b54a3206ca074d916251fd2607832491993bc592b362157ce93d2' @( @($ma0,$mn0), @($ma1,$mn1), @($ma2,$mn2), @($ma3,$mn3), @($ma4,$mn4), @($ma5,$mn5) ) '749ce6a742915ce1c944262cc8ef9cf3c4333103dd923e20b83b7629b77a7287'
Patch-File 'plugin\CMakeLists.txt'   'a8ec81319e4eabf52aad4aa7502b02b1334363b81deeda21af1addbf01f163d7' @( ,@($ca,$cn) ) '63e72f3087d6a6a1e1085bd4c89aea7f1db4559395140fa744d96b3a3e559a41'

Add-Content -LiteralPath (Join-Path $Project 'docs\KNOWN-ISSUES.md') -Encoding UTF8 -Value @"

## STEP 3a - per-player input (scope and limits)
Clones are driven from their own pad through the host bridge; P1 is isolated by
the HOST to the route we write (Ctrl+1 keyboard, Ctrl+2..5 controller 1..4,
Ctrl+6 host default). On-foot only: a clone in a vehicle is skipped (vehicle
control is a later step). Movement uses the prior art's task path (4.5 m navmesh
target, desired heading + move blend, refresh thresholds 0.22 rad / 35 ms / 340 ms).
The camera basis sign is CHECKED against (player - camera), not assumed.
All clone tasks are gated on FSM ACTIVE, so transitions issue nothing.
"@
Write-Host ''
Write-Host "Backups: $bk"
Write-Host 'NEXT: powershell -NoProfile -ExecutionPolicy Bypass -File "C:\Arshia\GTA VI Co-oP\scripts\build-plugin.ps1"'
