// Exercise the real Worker loop, including its thread, using simulated WinMM
// and a recognizer that can stop making progress at deterministic boundaries.
#define IMESOLO_WORKER_TEST
#include "capture.hpp"
#include <future>

using namespace std::chrono_literals;
using HWND = void*;
using UINT = unsigned;
using ULONGLONG = uint64_t;
constexpr UINT WM_APP = 0x8000;
void PostMessageW(HWND, UINT, UINT, UINT) {}
ULONGLONG GetTickCount64() { return 100; }
std::wstring wide(const char*) { return L"mock error"; }

enum class Phase { beforeStart, load, feed };
struct Scenario {
    Phase phase;
    std::promise<void> paused, resume;
    bool triggered = false;
    void pause(Phase here) {
        if (here != phase || triggered) return;
        triggered = true;
        paused.set_value();
        assert(resume.get_future().wait_for(5s) == std::future_status::ready);
    }
} *scenario;

struct MockEngine {
    std::wstring result;
    void begin() { result.clear(); }
    void feed(const void* data, unsigned bytes) {
        scenario->pause(Phase::feed);
        assert(bytes == 1280 || bytes == 142);
        result.push_back(*static_cast<const unsigned char*>(data));
    }
    unsigned revision() const { return result.size(); }
    std::wstring preview() const { return result; }
    std::wstring stable() const { return result; }
    std::wstring finish() { return result; }
    void cancel() { result.clear(); }
};
struct SessionCache {
    MockEngine engine;
    MockEngine* model = &engine;
    unsigned timeout() {
        scenario->pause(Phase::beforeStart);
        return 60000;
    }
    MockEngine* acquire() {
        feed('A');
        feed('B');
        scenario->pause(Phase::load);
        return model;
    }
    void release() {}
};
#include "worker.hpp"

void check(Phase phase, bool discard) {
    Scenario test{phase, {}, {}};
    scenario = &test;
    callno = 0;
    {
        Worker worker;
        worker.begin(nullptr, true);
        assert(test.paused.get_future().wait_for(2s) == std::future_status::ready);
        assert(active == (phase != Phase::beforeStart));
        worker.end(discard);
        // The recognizer is still blocked at this point. Only Worker::end can
        // have returned the microphone. A signal-only implementation leaks it.
        assert(!active && !openCount && !preparedCount && q.empty());
        test.resume.set_value();
        const auto deadline = std::chrono::steady_clock::now() + 2s;
        for (;;) {
            auto [msg, text] = worker.take();
            if (msg == Worker::done) {
                if (discard || phase == Phase::beforeStart) assert(text.empty());
                else assert(text == L"ABd"); // stop returns partial block 100 ('d')
                break;
            }
            assert(msg == 0 || (phase == Phase::feed && msg == Worker::started));
            assert(std::chrono::steady_clock::now() < deadline);
            std::this_thread::sleep_for(1ms);
        }
        if (phase == Phase::beforeStart) assert(!callno);
    }
    assert(!eventCount && !active && !openCount && !preparedCount && q.empty());
}
int main() {
    for (auto phase : {Phase::beforeStart, Phase::load, Phase::feed})
        for (bool discard : {false, true}) check(phase, discard);
    puts("Worker stop/discard before start and while model load/feed blocked: OK");
}
