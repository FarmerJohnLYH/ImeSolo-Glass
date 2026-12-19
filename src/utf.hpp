#pragma once
#include <windows.h>
#include <string>
#include <stdexcept>
inline std::wstring wide(const char* s) {
    const auto n = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, s, -1, nullptr, 0);
    if (!n) throw std::runtime_error("无效的 UTF-8 文本");
    std::wstring out(n, 0);
    MultiByteToWideChar(CP_UTF8, 0, s, -1, out.data(), n);
    out.pop_back();
    return out;
}
inline std::string utf8(const std::wstring& s) {
    int n = WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), nullptr, 0, nullptr, nullptr);
    std::string out(n, 0);
    WideCharToMultiByte(CP_UTF8, 0, s.data(), int(s.size()), out.data(), n, nullptr, nullptr);
    return out;
}
