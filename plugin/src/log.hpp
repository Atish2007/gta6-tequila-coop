// Logging primitives for the co-op plugin. No game headers, no allocations.
// The sink is supplied by main.cpp (wired to the core's api->log); every other
// module only sees coop::log::Fn, which keeps them unit-testable off-game.
#pragma once
#include <cstdint>

namespace coop::log {

using Fn = void (*)(void* user, const char* line);

// Rate limiter for conditions that would otherwise log every tick. One instance
// per condition. Allow() is O(1) and allocation-free; the suppressed count lets
// the caller report "… repeated N times" once the window opens again.
class RateLimiter {
public:
    explicit RateLimiter(std::uint64_t intervalMs = 5000) : interval_(intervalMs) {}

    bool Allow(std::uint64_t nowMs) {
        if (!started_ || nowMs - last_ >= interval_) {
            started_ = true;
            last_ = nowMs;
            suppressed_ = 0;
            return true;
        }
        ++suppressed_;
        return false;
    }

    std::uint32_t Suppressed() const { return suppressed_; }
    void Reset() { started_ = false; last_ = 0; suppressed_ = 0; }

private:
    std::uint64_t interval_;
    std::uint64_t last_ = 0;
    std::uint32_t suppressed_ = 0;
    bool started_ = false;
};

}  // namespace coop::log
