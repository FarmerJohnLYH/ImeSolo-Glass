#pragma once
#include <cassert>
#include <cstdint>
#include <cstdio>
#include <vector>
using HANDLE = void*;
using DWORD_PTR = uintptr_t;
constexpr bool TRUE = true, FALSE = false;
int eventCount = 0;
bool signaled = false;
HANDLE CreateEventW(void*, bool manual, bool state, void*) {
    assert(manual && !state);
    ++eventCount;
    signaled = false;
    return &signaled;
}
void CloseHandle(HANDLE ev) {
    assert(ev == &signaled);
    --eventCount;
}
void ResetEvent(HANDLE ev) {
    assert(ev == &signaled);
    signaled = false;
}
