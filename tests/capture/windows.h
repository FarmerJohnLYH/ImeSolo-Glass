#pragma once
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <vector>
#include <atomic>
#include <chrono>
#include <thread>
struct Event {
    bool manual;
    std::atomic<bool> raised;
};
using HANDLE = Event*;
using DWORD_PTR = uintptr_t;
constexpr bool TRUE = true, FALSE = false;
constexpr unsigned WAIT_OBJECT_0 = 0, WAIT_TIMEOUT = 258, WAIT_FAILED = ~0u;
int eventCount = 0;
HANDLE CreateEventW(void*, bool manual, bool state, void*) {
    ++eventCount;
    return new Event{manual, {state}};
}
void CloseHandle(HANDLE ev) {
    delete ev;
    --eventCount;
}
void ResetEvent(HANDLE ev) { ev->raised = false; }
void SetEvent(HANDLE ev) { ev->raised = true; }
unsigned WaitForMultipleObjects(unsigned count, HANDLE* events, bool all, unsigned timeout) {
    assert(!all);
    const auto until = std::chrono::steady_clock::now() + std::chrono::milliseconds(timeout);
    for (;;) {
        for (unsigned i = 0; i < count; ++i) {
            auto e = events[i];
            if (e->manual ? e->raised.load() : e->raised.exchange(false)) return WAIT_OBJECT_0 + i;
        }
        if (!timeout || std::chrono::steady_clock::now() >= until) return WAIT_TIMEOUT;
        std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
}
unsigned WaitForSingleObject(HANDLE event, unsigned timeout) {
    return WaitForMultipleObjects(1, &event, false, timeout);
}
