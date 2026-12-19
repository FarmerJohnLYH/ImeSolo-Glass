#pragma once
#include <windows.h>
#include <objbase.h>
#include <mmdeviceapi.h>
#include <audiopolicy.h>
#include <wrl/client.h>
#include <string_view>

// A synchronous, read-only snapshot. Pass the absolute directory returned by
// ifly::folder(). Use an existing worker, not the UI/paint or audio callback.
// No stream is opened and no audio samples, device names or IDs are retrieved.
namespace native_mic {
struct Snapshot {
    DWORD pid = 0;
    HRESULT status = S_OK; // non-S_OK: incomplete observation, not proof of idle
    bool known() const noexcept { return status == S_OK; }
    bool active() const noexcept { return known() && pid != 0; }
};

namespace detail {
using Microsoft::WRL::ComPtr;
struct Apartment {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
    ~Apartment() { if (SUCCEEDED(hr)) CoUninitialize(); }
};
inline HRESULT win_error() noexcept {
    const DWORD code = GetLastError();
    return code ? HRESULT_FROM_WIN32(code) : E_FAIL;
}
inline Snapshot owner(DWORD pid, DWORD desktopSession, std::wstring_view home) noexcept {
    if (!pid) return {};
    DWORD session = 0;
    if (!ProcessIdToSessionId(pid, &session)) return {0,win_error()};
    if (session != desktopSession) return {};
    HANDLE process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (!process) return {0,win_error()};
    wchar_t path[MAX_PATH + 32];
    DWORD size = ARRAYSIZE(path);
    const HRESULT hr = QueryFullProcessImageNameW(process,0,path,&size) ? S_OK : win_error();
    CloseHandle(process);
    if (FAILED(hr)) return {0,hr};
    const int n = static_cast<int>(home.size());
    if (size <= home.size() || CompareStringOrdinal(path,n,home.data(),n,TRUE) != CSTR_EQUAL)
        return {};
    const wchar_t* name = path + n;
    if (CompareStringOrdinal(name,-1,L"iFlyVoice.exe",-1,TRUE) != CSTR_EQUAL &&
        CompareStringOrdinal(name,-1,L"iFlyInput.exe",-1,TRUE) != CSTR_EQUAL) return {};
    return {pid,S_OK};
}
inline Snapshot check(IAudioSessionEnumerator* sessions, int index, DWORD desktopSession,
                      std::wstring_view home) noexcept {
    ComPtr<IAudioSessionControl> control;
    HRESULT hr = sessions->GetSession(index,control.GetAddressOf());
    if (FAILED(hr)) return {0,hr};
    AudioSessionState state{};
    hr = control->GetState(&state);
    if (FAILED(hr)) return {0,hr};
    if (state != AudioSessionStateActive) return {};
    ComPtr<IAudioSessionControl2> control2;
    hr = control.As(&control2);
    if (FAILED(hr)) return {0,hr};
    DWORD pid = 0;
    hr = control2->GetProcessId(&pid);
    // A shared/multi-process session can return a first creator's PID. Never
    // attribute its current activity to that process without a unique owner.
    if (hr != S_OK) return {0,hr};
    return owner(pid,desktopSession,home);
}
inline Snapshot endpoint(IMMDeviceCollection* devices, UINT index, DWORD desktopSession,
                         std::wstring_view home) noexcept {
    ComPtr<IMMDevice> device;
    HRESULT hr = devices->Item(index,device.GetAddressOf());
    if (FAILED(hr)) return {0,hr};
    ComPtr<IAudioSessionManager2> manager;
    hr = device->Activate(__uuidof(IAudioSessionManager2),CLSCTX_ALL,nullptr,
                          reinterpret_cast<void**>(manager.GetAddressOf()));
    if (FAILED(hr)) return {0,hr};
    ComPtr<IAudioSessionEnumerator> sessions;
    hr = manager->GetSessionEnumerator(sessions.GetAddressOf());
    if (FAILED(hr)) return {0,hr};
    int count = 0;
    hr = sessions->GetCount(&count);
    if (FAILED(hr)) return {0,hr};
    Snapshot result;
    for (int i=0; i<count; ++i) {
        auto item = check(sessions.Get(),i,desktopSession,home);
        if (item.active()) return item;
        if (!item.known()) result = item;
    }
    return result;
}
} // namespace detail

inline Snapshot observe(std::wstring_view home) noexcept {
    if (home.size()<3 || home.size()>MAX_PATH || home[1]!=L':' || home[2]!=L'\\' ||
        home.back()!=L'\\') return {0,E_INVALIDARG};
    DWORD desktopSession = 0;
    if (!ProcessIdToSessionId(GetCurrentProcessId(),&desktopSession))
        return {0,detail::win_error()};
    detail::Apartment apartment;
    // Existing STA belongs to the caller. Snapshot enumeration needs no callbacks.
    if (FAILED(apartment.hr) && apartment.hr!=RPC_E_CHANGED_MODE) return {0,apartment.hr};
    detail::ComPtr<IMMDeviceEnumerator> enumerator;
    HRESULT hr = CoCreateInstance(__uuidof(MMDeviceEnumerator),nullptr,CLSCTX_INPROC_SERVER,
                                  IID_PPV_ARGS(enumerator.GetAddressOf()));
    if (FAILED(hr)) return {0,hr};
    detail::ComPtr<IMMDeviceCollection> devices;
    hr = enumerator->EnumAudioEndpoints(eCapture,DEVICE_STATE_ACTIVE,devices.GetAddressOf());
    if (FAILED(hr)) return {0,hr};
    UINT count = 0;
    hr = devices->GetCount(&count);
    if (FAILED(hr)) return {0,hr};
    Snapshot result;
    for (UINT i=0; i<count; ++i) {
        auto item = detail::endpoint(devices.Get(),i,desktopSession,home);
        if (item.active()) return item;
        if (!item.known()) result = item;
    }
    return result;
}
} // namespace native_mic
