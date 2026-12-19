#pragma once
#include "abi.hpp"
#include "ifly.hpp"
#include <wincrypt.h>
#include <string>
#include <stdexcept>
#include <cwchar>

namespace esr {
// The C++ vtables and native controls are version-specific. Check before use.
inline void verify(const wchar_t* path, const char* expected) {
    HANDLE file = CreateFileW(path, GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                              FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file == INVALID_HANDLE_VALUE) throw std::runtime_error("缺少识别组件，请完整解压到同一目录");
    const DWORD size = GetFileSize(file, nullptr);
    HANDLE mapping = size && size < 10 * 1024 * 1024
                         ? CreateFileMappingW(file, nullptr, PAGE_READONLY, 0, 0, nullptr)
                         : nullptr;
    auto data = mapping ? static_cast<const BYTE*>(MapViewOfFile(mapping, FILE_MAP_READ, 0, 0, 0)) : nullptr;
    BYTE digest[32]{};
    DWORD length = sizeof digest;
    bool ok = data && CryptHashCertificate2(L"SHA256", 0, nullptr, data, size, digest, &length);
    if (data) UnmapViewOfFile(data);
    if (mapping) CloseHandle(mapping);
    CloseHandle(file);
    for (auto b : digest) {
        const char* hex = "0123456789abcdef";
        if (hex[b >> 4] != *expected++ || hex[b & 15] != *expected++) {
            ok = false;
            break;
        }
    }
    if (!ok) throw std::runtime_error("组件校验失败，请使用原版 3.0.1756 资源");
}

// Keep modules resident until process exit. The SDK accepts ANSI paths, so pass
// relative ASCII filenames after switching to our own directory, even on a Chinese desktop.
inline std::wstring directory() {
    wchar_t path[MAX_PATH];
    const auto len = GetModuleFileNameW(nullptr, path, MAX_PATH);
    if (!len || len >= MAX_PATH) throw std::runtime_error("请解压到较短的路径");
    std::wstring folder(path, len);
    folder.resize(folder.find_last_of(L"\\/") + 1);
    auto portable=folder+L"runtime\\";
    if(GetFileAttributesW((portable+L"esr\\EdgeEsr.dll").c_str())!=INVALID_FILE_ATTRIBUTES)return portable;
    auto native=ifly::folder();
    if(native.empty())throw std::runtime_error("请安装讯飞输入法或保留 runtime 文件夹");
    return native;
}

inline HMODULE loadRuntime() {
    const auto folder = directory();
    if (!SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32) || !SetCurrentDirectoryW(folder.c_str()))
        throw std::runtime_error("无法设置组件目录");
    auto load = [&](const wchar_t* name, const char* hash) {
        const auto file = folder + name;
        verify(file.c_str(), hash);
        auto dll = LoadLibraryExW(file.c_str(), nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        if (!dll) throw std::runtime_error("加载组件失败，Windows 错误 " + std::to_string(GetLastError()));
        return dll;
    };
    load(L"vcruntime140.dll", "0778c7e17016895bb6962a9774acc5568afa1a50ba309b7d9726c89dad70bdbf");
    load(L"msvcp140.dll", "4d275ac2dd18c9cf31480c8ec9f90694cd0e242b5315459ed00e4f779aa4eb76");
    load(L"esr\\EdgeMlp.dll", "71782e1a109a0f60a8eaaba5f8fd1179b92e6df1fef0dff16b2451365461e127");
    return load(L"esr\\EdgeEsr.dll", "413aed5891e5e0aa57a1ffcb6e73e9ed1b1d94603d095442c650ebf58542c05d");
}
} // namespace esr
