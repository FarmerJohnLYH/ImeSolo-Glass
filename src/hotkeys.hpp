#pragma once
#include <windows.h>
#include <array>
#include <string>

class Hotkeys {
    // Use the physical combination as its registration ID. A swap or a test
    // can then reuse live bindings without briefly releasing them to other apps.
    using Pair = std::array<WORD, 2>;
    static constexpr Pair defaults{VK_F8, VK_F9};
    static constexpr int dialog = 210, key = 100, status = 104, reset = 121, test = 122, hint = 123;
    static constexpr int mods[] = {MOD_CONTROL, MOD_ALT, MOD_SHIFT};
    static constexpr auto help = L"「检查并测试」会检查占用并验证实际按键。测试期间不会录音。";
    // Use an absolute path because the decoder changes the working directory.
    std::wstring path;
    static std::wstring settingsFile() {
        wchar_t exe[MAX_PATH]{};
        auto count = GetModuleFileNameW(nullptr, exe, MAX_PATH);
        if (!count || count>=MAX_PATH) return {};
        std::wstring folder(exe,count);
        folder.resize(folder.find_last_of(L"\\/")+1);
        return folder+L"ImeSolo.ini";
    }
    HWND owner{}, editor{};
    Pair current = defaults, trial{};
    bool active[2]{}, error{};
    int hits[2]{};

    static bool functionKey(int v) { return v >= VK_F1 && v <= VK_F24 && v != VK_F12; }
    static bool otherKey(int v) { return (v >= 'A' && v <= 'Z') || (v >= '0' && v <= '9') || v == VK_SPACE; }
    static bool valid(WORD k) {
        int v = LOBYTE(k), m = HIBYTE(k);
        return !(m & ~(MOD_CONTROL | MOD_ALT | MOD_SHIFT)) &&
               (functionKey(v) || (otherKey(v) && (m & (MOD_CONTROL | MOD_ALT))));
    }
    static std::wstring name(WORD k) {
        std::wstring s;
        if (HIBYTE(k) & MOD_CONTROL) s += L"Ctrl+";
        if (HIBYTE(k) & MOD_ALT) s += L"Alt+";
        if (HIBYTE(k) & MOD_SHIFT) s += L"Shift+";
        int v = LOBYTE(k);
        if (functionKey(v)) return s + L"F" + std::to_wstring(v - VK_F1 + 1);
        if (v == VK_SPACE) return s + L"空格";
        return s + static_cast<wchar_t>(v);
    }
    bool bind(WORD k) const { return RegisterHotKey(owner, k, MOD_NOREPEAT | HIBYTE(k), LOBYTE(k)) != 0; }
    bool owned(WORD k) const { return (active[0] && current[0] == k) || (active[1] && current[1] == k); }
    void releaseTrial() {
        for (WORD k : trial)
            if (k && !owned(k)) UnregisterHotKey(owner, k);
        trial = {};
    }
    void note(const std::wstring& text, bool failed = false) {
        error = failed;
        SetDlgItemTextW(editor, hint, text.c_str());
    }
    void populate(Pair values) {
        for (int i = 0; i < 2; ++i) {
            int id = key + 10 * i;
            HWND box = GetDlgItem(editor, id);
            SendMessageW(box, CB_RESETCONTENT, 0, 0);
            auto append = [&](WORD v) {
                auto index = SendMessageW(box, CB_ADDSTRING, 0, reinterpret_cast<LPARAM>(name(v).c_str()));
                SendMessageW(box, CB_SETITEMDATA, index, v);
                if (v == LOBYTE(values[i])) SendMessageW(box, CB_SETCURSEL, index, 0);
            };
            for (WORD v = VK_F1; v <= VK_F24; ++v)
                if (functionKey(v)) append(v);
            for (WORD v = VK_SPACE; v <= 'Z'; ++v)
                if (otherKey(v)) append(v);
            for (int m : mods)
                CheckDlgButton(editor, ++id, HIBYTE(values[i]) & m ? BST_CHECKED : BST_UNCHECKED);
        }
    }
    bool prepare() {
        if (trial[0]) return true;
        Pair next{};
        for (int i = 0; i < 2; ++i) {
            int id = key + 10 * i;
            HWND box = GetDlgItem(editor, id);
            auto index = SendMessageW(box, CB_GETCURSEL, 0, 0);
            auto v = SendMessageW(box, CB_GETITEMDATA, index, 0);
            int flags = 0;
            for (int m : mods)
                if (IsDlgButtonChecked(editor, ++id) == BST_CHECKED) flags |= m;
            next[i] = MAKEWORD(v, flags);
            if (!valid(next[i])) {
                note(L"请为字母、数字或空格加上 Ctrl 或 Alt，或直接使用功能键。", true);
                return false;
            }
        }
        if (next[0] == next[1]) {
            note(L"两项都设置为 " + name(next[0]) + L"，请更改其中一项。", true);
            return false;
        }
        for (int i = 0; i < 2; ++i) {
            if (!owned(next[i]) && !bind(next[i])) {
                releaseTrial();
                note(name(next[i]) + L" 已被占用或受系统限制，请尝试其他组合。", true);
                return false;
            }
            trial[i] = next[i];
        }
        return true;
    }
    void setTest(bool on) {
        if (!on) releaseTrial();
        for (int i = 0; i < 2; ++i) {
            hits[i] = 0;
            for (int j = key; j < status; ++j) EnableWindow(GetDlgItem(editor, j + i * 10), !on);
            SetDlgItemTextW(editor, status + i * 10, on ? L"待按键" : L"");
        }
        EnableWindow(GetDlgItem(editor, reset), !on);
        SetDlgItemTextW(editor, test, on ? L"结束测试" : L"检查并测试");
        if (on)
            note(L"无冲突，依次按下 " + name(trial[1]) + L" 和 " + name(trial[0]) + L"。仅测试按键，不会录音。");
        else
            note(help);
    }
    bool save() {
        if (!prepare()) return false;
        DWORD data = MAKELONG(trial[0], trial[1]);
        if (path.empty() || !WritePrivateProfileStringW(L"Keys",L"Pair",
                std::to_wstring(data).c_str(),path.c_str())) {
            setTest(false);
            note(L"无法保存快捷键，请检查解压目录的写入权限。", true);
            return false;
        }
        for (int i = 0; i < 2; ++i)
            if (active[i] && current[i] != trial[0] && current[i] != trial[1])
                UnregisterHotKey(owner, current[i]);
        current = trial;
        trial = {};
        active[0] = active[1] = true;
        return true;
    }
    static INT_PTR CALLBACK proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        auto self = reinterpret_cast<Hotkeys*>(GetWindowLongPtrW(w, DWLP_USER));
        if (msg == WM_INITDIALOG) {
            self = reinterpret_cast<Hotkeys*>(lp);
            SetWindowLongPtrW(w, DWLP_USER, lp);
            self->editor = w;
            self->populate(self->current);
            self->note(help);
            return TRUE;
        }
        if (!self) return FALSE;
        if (msg==WM_DRAWITEM && wp) {
            auto d=reinterpret_cast<DRAWITEMSTRUCT*>(lp);
            if(d->CtlType!=ODT_BUTTON) return FALSE;
            auto dc=d->hDC;
            auto old=SaveDC(dc);
            const bool primary=d->CtlID==IDOK, down=d->itemState&ODS_SELECTED;
            auto r=d->rcItem;
            int h=r.bottom-r.top;
            SelectObject(dc,GetStockObject(DC_BRUSH));
            SelectObject(dc,GetStockObject(DC_PEN));
            SetDCBrushColor(dc,RGB(239,250,250));
            FillRect(dc,&r,(HBRUSH)GetStockObject(DC_BRUSH));
            SetDCPenColor(dc,primary ? RGB(0,140,120) : RGB(179,218,216));
            SetDCBrushColor(dc,primary ? (down ? RGB(0,111,94):RGB(0,137,116)) :
                                         (down ? RGB(215,242,241):RGB(253,255,255)));
            RoundRect(dc,r.left,r.top,r.right,r.bottom,h,h);
            SetBkMode(dc,TRANSPARENT);
            SetTextColor(dc,(d->itemState&ODS_DISABLED)?RGB(131,153,155):
                           primary?RGB(255,255,255):RGB(17,68,71));
            wchar_t text[48]{};
            GetWindowTextW(d->hwndItem,text,48);
            DrawTextW(dc,text,-1,&r,DT_CENTER|DT_SINGLELINE|DT_VCENTER);
            if(d->itemState&ODS_FOCUS){InflateRect(&r,-6,-4);DrawFocusRect(dc,&r);}
            RestoreDC(dc,old);
            return TRUE;
        }
        if(msg==WM_CTLCOLORDLG || msg==WM_CTLCOLORSTATIC || msg==WM_CTLCOLORBTN){
            auto dc=reinterpret_cast<HDC>(wp);
            int id=msg==WM_CTLCOLORDLG ? -1 : GetDlgCtrlID(reinterpret_cast<HWND>(lp));
            bool bad=id==hint && self->error;
            auto bg=id==hint ? (bad?RGB(255,233,231):RGB(218,246,239)):RGB(239,250,250);
            SetDCBrushColor(dc,bg);
            SetBkColor(dc,bg);
            SetTextColor(dc,bad?RGB(164,42,36):id==hint ? RGB(0,106,90):RGB(16,61,65));
            return reinterpret_cast<INT_PTR>(GetStockObject(DC_BRUSH));
        }
        if (msg != WM_COMMAND) return FALSE;
        switch (LOWORD(wp)) {
        case IDOK:
            if (self->save()) EndDialog(w, IDOK);
            break;
        case IDCANCEL:
            EndDialog(w, IDCANCEL);
            break;
        case reset:
            self->populate(defaults);
            self->note(help);
            break;
        case test:
            if (self->trial[0])
                self->setTest(false);
            else if (self->prepare())
                self->setTest(true);
            break;
        default:
            if (self->error && (HIWORD(wp) == CBN_SELCHANGE || HIWORD(wp) == BN_CLICKED)) self->note(help);
            return FALSE;
        }
        return TRUE;
    }

  public:
    Hotkeys() : path(settingsFile()) {}
    bool start(HWND window) {
        owner = window;
        DWORD data{}, size = sizeof data;
        current = defaults;
        if (!path.empty()) data = GetPrivateProfileIntW(L"Keys", L"Pair", 0, path.c_str());
        if (!data) RegGetValueW(HKEY_CURRENT_USER,L"Software\\ImeSolo\\LocalEvaluation",L"Hotkeys",
                                RRF_RT_REG_DWORD,nullptr,&data,&size);
        if (
            valid(LOWORD(data)) && valid(HIWORD(data)) && LOWORD(data) != HIWORD(data))
            current = {LOWORD(data), HIWORD(data)};
        for (int i = 0; i < 2; ++i) active[i] = bind(current[i]);
        return active[0] && active[1];
    }
    bool ready(int id) const { return id >= 1 && id <= 2 && active[id - 1]; }
    std::wstring label(int id) const { return id == 3 ? L"Esc" : name(current.at(id - 1)); }
    bool editing() const { return editor != nullptr; }
    bool show() {
        if (editing()) {
            SetForegroundWindow(editor);
            return false;
        }
        auto result = DialogBoxParamW(GetModuleHandleW(nullptr), MAKEINTRESOURCEW(dialog), owner, proc,
                                      reinterpret_cast<LPARAM>(this));
        releaseTrial();
        editor = nullptr;
        if (result == -1) MessageBoxW(owner, L"无法打开快捷键设置。", L"ImeSolo", MB_ICONERROR);
        return result == IDOK;
    }
    int dispatch(WPARAM wp, LPARAM lp) {
        if (wp == 3 && HIWORD(lp) == VK_ESCAPE && !LOWORD(lp)) return editing() ? 0 : 3;
        WORD k = MAKEWORD(HIWORD(lp), LOWORD(lp));
        if (wp != k || !valid(k)) return 0;
        for (int i = 0; i < 2; ++i) {
            if (!editing() && active[i] && current[i] == k) return i + 1;
            if (editing() && trial[i] == k) {
                auto result = L"通过 × " + std::to_wstring(++hits[i]);
                SetDlgItemTextW(editor, status + 10 * i, result.c_str());
                if (hits[0] && hits[1]) note(L"两组按键均已收到。可继续测试，或保存后开始使用。");
            }
        }
        return 0;
    }
    void stop() {
        releaseTrial();
        for (int i = 0; i < 2; ++i) {
            if (active[i]) UnregisterHotKey(owner, current[i]);
            active[i] = false;
        }
    }
};
