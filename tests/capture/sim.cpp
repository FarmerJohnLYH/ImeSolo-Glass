#include "capture.hpp"
#include <chrono>
#include <cstring>
#include <future>
void clean() {
    assert(q.empty() && !active && !openCount && !preparedCount && !eventCount);
}
void closed() {
    assert(q.empty() && !active && !openCount && !preparedCount);
}

void stopCases() {
    Microphone m;
    // End can beat the worker's wake-up or arrive during driver setup.
    callno = 0;
    assert(!m.start([] { return true; }));
    assert(!callno);
    assert(!m.start([] { return preparedCount != 0; }));
    assert(callno == 401); // open + 200 prepare/enqueue pairs, no start
    closed();

    // Model is still loading. No consumer has touched any PCM.
    m.start();
    feed(12);
    feed(13);
    m.cut();
    closed();
    m.cut();
    std::vector<unsigned> observed;
    auto collect = [&](const void* data, unsigned bytes) {
        assert(bytes == 1280 || bytes == 142);
        observed.push_back(*static_cast<const unsigned char*>(data));
    };
    m.drain(collect);
    assert(observed.empty());
    m.finish(collect);
    m.finish(collect);
    assert((observed == std::vector<unsigned>{12, 13, 100}));

    // Stop while the engine owns the front block. Cover a wrapped ring,
    // including the case where there is no free buffer for a partial tail.
    for (unsigned pending : {1u, 6u, 199u, 200u}) {
        observed.clear();
        m.start();
        for (unsigned i = 0; i < 198; ++i) feed(i);
        m.drain([](const void*, unsigned) {});
        for (unsigned i = 0; i < pending; ++i) feed(i);
        m.drain([&](const void* pcm, unsigned bytes) {
            assert(observed.empty());
            auto stop = std::async(std::launch::async, [&] { m.cut(); });
            assert(stop.wait_for(std::chrono::seconds(2)) == std::future_status::ready);
            stop.get();
            closed();  // must not need a return from the model to close
            collect(pcm, bytes);
        });
        assert(observed.size() == 1);
        m.finish(collect);
        assert(observed.size() == pending + (pending < 200));
        for (unsigned i = 0; i < pending; ++i) assert(observed[i] == i);
        if (pending < 200) assert(observed.back() == 100);
    }
    // Esc/exit can drop a frozen tail without ever calling finish().
    m.start();
    feed(99);
    m.cut();
    closed();
    m.start();
    feed(42);
    observed.clear();
    m.finish(collect);
    assert((observed == std::vector<unsigned>{42, 100}));

    // waveInStop failure must still force reset + close before reporting it.
    m.start();
    failat = callno + 1;
    m.cut();
    closed();
    try { m.finish(collect); assert(false); }
    catch (const std::runtime_error& e) { assert(strstr(e.what(), "WinMM")); }
    failat = -1;
}
int main() {
    for (int i = 1; i <= 404; i++) {
        failat = i;
        callno = 0;
        auto sink = [](const void*, unsigned) {};
        try {
            Microphone m;
            m.start();
            feed(1);
            m.drain(sink);
            m.finish(sink);
            assert(false);
        } catch (const std::runtime_error& e) {
            assert(strstr(e.what(), "WinMM"));
        }
        clean();
    }
    failat = -1;
    for (int i = 0; i < 2; i++) {
        auto err = [](const void*, unsigned) { throw 42; };
        try {
            Microphone m;
            m.start();
            feed(1);
            if (i)
                m.drain(err);
            else
                m.finish(err);
            assert(false);
        } catch (int n) {
            assert(n == 42);
        }
        clean();
    }
    {
        Microphone m;
        for (int t = 0; t < 2; t++) {
            m.start();
            int index = 0, total = 0;
            auto supply = [&](const void* data, unsigned bytes) {
                auto val = *static_cast<const char*>(data);
                assert(val == index++ && bytes == (val == 100 ? 142 : 1280));
                total += bytes;
            };
            for (int k = 0; k < 100; k++) {
                feed(k);
                if (k % 22 == 0) {
                    assert(WaitForSingleObject(m.ready(), 0) == WAIT_OBJECT_0);
                    m.drain(supply);
                    assert(WaitForSingleObject(m.ready(), 0) == WAIT_TIMEOUT);
                }
            }
            m.finish(supply);
            m.finish(supply);
            assert(index == 101 && total == 128142 && q.empty() && !active && !openCount);
        }
        m.start();
    }
    clean();
    stopCases();
    clean();
    puts("404 simulated failures, exceptions, ring wrap, coalesced events, tail, restart, cancel OK");
    puts("Stop before start, during setup/load/feed, full ring, discard, forced reset OK");
}
