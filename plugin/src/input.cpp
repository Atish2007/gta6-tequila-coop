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
    // Retry until found: a plugin tick can run before the host maps the page, and
    // caching a nullptr forever would disable input for the whole session.
    static Page* page = nullptr;
    if (!page) page = FindPage();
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

std::uint32_t ConnectedMask() {
    Page* page = Cached();
    return page ? page->connected.load(std::memory_order_relaxed) : 0u;
}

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
