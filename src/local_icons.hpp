#pragma once
#include <windows.h>
namespace status {
enum class State { Idle, Recording, Transcribing, Unknown };

inline const wchar_t* label(State state) noexcept {
    switch (state) {
    case State::Idle:
        return L"就绪";
    case State::Recording:
        return L"听写中";
    case State::Transcribing:
        return L"转写中";
    default:
        return L"状态未知";
    }
}

class Icons {
    HICON images[4]{};

  public:
    Icons() noexcept {
        const auto module = GetModuleHandleW(nullptr);
        for (unsigned i = 0; i < 4; ++i)
            images[i] = static_cast<HICON>(LoadImageW(module, MAKEINTRESOURCEW(101 + i), IMAGE_ICON,
                                                      GetSystemMetrics(SM_CXSMICON),
                                                      GetSystemMetrics(SM_CYSMICON), LR_DEFAULTCOLOR));
    }
    Icons(const Icons&) = delete;
    Icons& operator=(const Icons&) = delete;
    ~Icons() {
        for (auto icon : images)
            if (icon) DestroyIcon(icon);
    }
    HICON get(State state) const noexcept { return images[static_cast<unsigned>(state)]; }
};

}
