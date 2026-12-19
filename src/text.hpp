#pragma once
#include <string>
#include <string_view>
#include <stdexcept>

namespace esr {
// EdgeEsr emits compact UTF-8 JSON with one flat "w" field per token under ws.
// Only read complete string values. Do not commit any raw metadata as text.
inline std::wstring words(std::wstring_view json) {
    std::wstring out;
    auto fail = [] { throw std::runtime_error("识别结果格式异常"); };
    size_t i = 0;
    while ((i = json.find(L"\"w\"", i)) != json.npos) {
        i = json.find_first_not_of(L" \t\r\n", i + 3);
        if (i == json.npos || json[i] != ':') continue; // e.g. a spoken letter "w"
        i = json.find_first_not_of(L" \t\r\n", i + 1);
        if (i == json.npos || json[i++] != '"') fail();
        while (i < json.size() && json[i] != '"') {
            wchar_t c = json[i++];
            if (c == '\\') {
                if (i >= json.size()) fail();
                c = json[i++];
                if (c == 'u') {
                    unsigned v = 0;
                    for (int n = 0; n < 4; ++n) {
                        if (i >= json.size()) fail();
                        wchar_t h = json[i++];
                        if (h >= 'A' && h <= 'F') h += 'a' - 'A';
                        if (h >= '0' && h <= '9')
                            v = v * 16 + (h - '0');
                        else if (h >= 'a' && h <= 'f')
                            v = v * 16 + (h - 'a' + 10);
                        else
                            fail();
                    }
                    c = wchar_t(v);
                } else if (c != '"' && c != '\\' && c != '/')
                    c = ' ';
            }
            if (c >= 32 && c != 127) out.push_back(c);
        }
        if (i == json.size()) fail();
        ++i;
    }
    return out;
}
} // namespace esr
