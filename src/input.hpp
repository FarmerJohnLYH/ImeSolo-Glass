#pragma once
#include <windows.h>
#include <string>
#include <vector>
#include <algorithm>

// Snapshot the native target on start. Refuse to type after a focus change.
struct Target {
    HWND window = GetForegroundWindow();
    DWORD pid = 0;
    DWORD thread = GetWindowThreadProcessId(window, &pid);
    GUITHREADINFO info{};

    Target() {
        info.cbSize = sizeof info;
        if (!thread || !GetGUIThreadInfo(thread, &info)) window = nullptr;
    }
    bool accepts() const {
        if (!window || !info.hwndFocus || info.hwndMenuOwner || info.hwndMoveSize) return false;
        wchar_t cls[64]{};
        GetClassNameW(info.hwndFocus, cls, 64);
        return (_wcsicmp(cls, L"Edit") && _wcsnicmp(cls, L"RichEdit", 8)) ||
               !(GetWindowLongPtrW(info.hwndFocus, GWL_STYLE) & ES_PASSWORD);
    }
    static bool modified(){
        for(int vk:{VK_MENU,VK_CONTROL,VK_SHIFT,VK_LWIN,VK_RWIN})
            if(GetAsyncKeyState(vk)&0x8000)return true;
        return false;
    }
    bool type(const std::wstring& value,bool* partial=nullptr) const {
        if (value.empty())return false;
        if (value.size()>256){
            for(size_t offset=0;offset<value.size();){
                size_t n=(std::min)(size_t(256),value.size()-offset);
                if(offset+n<value.size()&&IS_HIGH_SURROGATE(value[offset+n-1]))--n;
                if(!type(value.substr(offset,n)))return false;
                offset+=n;
            }
            return true;
        }
        std::vector<INPUT> events;
        events.reserve(value.size() * 2);
        for (auto ch : value) {
            if (ch < 32 || ch == 127) continue;
            INPUT e{};
            e.type = INPUT_KEYBOARD;
            e.ki.wScan = ch;
            e.ki.dwFlags = KEYEVENTF_UNICODE;
            events.push_back(e);
            e.ki.dwFlags |= KEYEVENTF_KEYUP;
            events.push_back(e);
        }
        Target now;
        if (events.empty() || !now.accepts() || now.window != window || now.pid != pid ||
            now.thread != thread || now.info.hwndFocus != info.hwndFocus)
            return false;
        if(modified())return false;
        auto sent=SendInput(UINT(events.size()),events.data(),sizeof(INPUT));
        if(partial)*partial=sent&&sent!=events.size();
        return sent==events.size();
    }
};

inline bool copyText(HWND owner, const std::wstring& text) {
    const auto bytes = (text.size() + 1) * sizeof(wchar_t);
    auto mem = GlobalAlloc(GMEM_MOVEABLE, bytes);
    if (!mem) return false;
    if (auto ptr = GlobalLock(mem)) {
        memcpy(ptr, text.c_str(), bytes);
        GlobalUnlock(mem);
        if (OpenClipboard(owner)) {
            bool ok = EmptyClipboard() && SetClipboardData(CF_UNICODETEXT, mem);
            CloseClipboard();
            if (ok) return true;
        }
    }
    GlobalFree(mem);
    return false;
}
