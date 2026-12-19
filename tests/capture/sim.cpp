#include "capture.hpp"
#include <cstring>
void clean() {
    assert(q.empty() && !active && !openCount && !preparedCount && !eventCount);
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
                    assert(signaled);
                    m.drain(supply);
                    assert(!signaled);
                }
            }
            m.finish(supply);
            m.finish(supply);
            assert(index == 101 && total == 128142 && q.empty() && !active && !openCount);
        }
        m.start();
    }
    clean();
    puts("404 simulated failures, exceptions, ring wrap, coalesced events, tail, restart, cancel OK");
}
