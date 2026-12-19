#include "wav.hpp"
#include "text.hpp"
#include <cassert>
#include <cstdint>
#include <string>
#include <vector>

int main() {
    using esr::words;
    assert(words(LR"({"ws":[{"w":"你"},{"w":"好"},{"w":"\u3002"}]})") == L"你好。");
    auto escaped = words(LR"({"w":"w","w":"\"","w":"\\","w":" AI"})");
    assert(escaped == L"w\"\\ AI");
    assert(words(LR"({"ws":[]})").empty());
    assert(words(LR"({"w":"Hi\r\nword"})") == L"Hi  word");
    bool bad = false;
    try {
        words(L"{\"w\":\"bad");
    } catch (...) {
        bad = true;
    }
    assert(bad);
    // Odd JUNK chunk, 18-byte fmt, then a partial PCM frame.
    const unsigned char fixture[] = {'R', 'I', 'F', 'F', 52,  0,   0,   0,   'W', 'A', 'V', 'E', 'J', 'U', 'N',
                                     'K', 1,   0,   0,   0,   1,   0,   'f', 'm', 't', ' ', 18,  0,   0,   0,
                                     1,   0,   1,   0,   128, 62,  0,   0,   0,   125, 0,   0,   2,   0,   16,
                                     0,   0,   0,   'd', 'a', 't', 'a', 4,   0,   0,   0,   9,   0,   10,  0};
    auto test = [&](std::vector<unsigned char> data) {
        FILE* f = tmpfile();
        assert(f);
        assert(fwrite(data.data(), 1, data.size(), f) == data.size());
        rewind(f);
        int count = 0;
        try {
            streamWav(f, [&](const short* p, unsigned n) {
                assert(n == 4 && p[0] == 9 && p[1] == 10);
                ++count;
            });
        } catch (const std::runtime_error&) {
            fclose(f);
            return false;
        }
        fclose(f);
        return count == 1;
    };
    std::vector<unsigned char> bytes(fixture, fixture + sizeof fixture);
    assert(test(bytes));
    for (int off : {0, 4, 8, 12 + 4, 30, 32, 34, 44 - 2, 52}) {
        auto b = bytes;
        b[off] = 255;
        assert(!test(b));
    }
    for (size_t n = 0; n < bytes.size(); ++n) assert(!test({bytes.begin(), bytes.begin() + n}));
    puts("Text, escapes, WAV format, padding and truncation OK");
}
