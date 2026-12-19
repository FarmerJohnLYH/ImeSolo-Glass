#pragma once
#include <windows.h>
#include <algorithm>
#include <climits>
#include <string>
#include <string_view>
#include <utility>

// One non-activating, double-buffered surface for the entire dictation session.
class Hud {
    struct Palette {
        COLORREF background, edge, accent, primary, muted;
    };
    Palette colors{};
    bool capsule=false;
    int amplitude=0;
    int compactWidth=214;
    std::wstring label, hint, line;
    RECT bounds{};
    bool timed = false;
    HDC buffer{};
    HBITMAP bitmap{};
    HFONT small{}, large{};
    int bufferDpi = 0;
    SIZE size{};

    static Palette theme() {
        HIGHCONTRASTW hc{};
        hc.cbSize = sizeof hc;
        if (SystemParametersInfoW(SPI_GETHIGHCONTRAST, sizeof hc, &hc, 0) &&
            (hc.dwFlags & HCF_HIGHCONTRASTON)) {
            const auto fg = GetSysColor(COLOR_WINDOWTEXT);
            return {GetSysColor(COLOR_WINDOW), fg, fg, fg, fg};
        }
        DWORD light = 1, bytes = sizeof light;
        RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                     L"AppsUseLightTheme", RRF_RT_REG_DWORD, nullptr, &light, &bytes);
        if (light)
            return {RGB(252, 253, 254), RGB(194, 202, 211), RGB(0, 114, 101), RGB(24, 35, 45), RGB(80, 94, 108)};
        return {RGB(28, 32, 40), RGB(75, 83, 94), RGB(99, 227, 199), RGB(249, 250, 252), RGB(185, 196, 208)};
    }

    bool coversInput(RECT bar) const {
        GUITHREADINFO gui{};
        gui.cbSize = sizeof gui;
        if (!GetGUIThreadInfo(0, &gui)) return false;
        RECT input = gui.rcCaret, overlap;
        if (gui.hwndCaret) {
            MapWindowPoints(gui.hwndCaret, nullptr, reinterpret_cast<POINT*>(&input), 2);
            InflateRect(&input, px(14), px(12));
        } else if (!gui.hwndFocus || !GetWindowRect(gui.hwndFocus, &input) ||
                   input.bottom - input.top > px(200)) {
            return false;
        }
        return IntersectRect(&overlap, &input, &bar);
    }

    void position(bool visible) {
        const auto target = GetForegroundWindow();
        MONITORINFO monitor{};
        monitor.cbSize = sizeof monitor;
        if (!GetMonitorInfoW(MonitorFromWindow(target, MONITOR_DEFAULTTOPRIMARY), &monitor)) return;
        const auto& r = monitor.rcWork;
        // A per-monitor aware popup gets the destination DPI only once it moves there.
        for (int attempt = 0; attempt < 2; ++attempt) {
            dpi = int(GetDpiForWindow(hwnd));
            if (dpi <= 0) dpi = 96;
            int w = (std::min)(px(capsule?compactWidth:372), int(r.right - r.left) - px(12));
            int h = px(capsule?48:66);
            if (w <= 0 || h <= 0) return;
            int x = (r.left + r.right - w) / 2, y = r.bottom - px(24) - h;
            if (coversInput({x, y, x + w, y + h})) y = r.top + px(24);
            RECT next{x, y, x + w, y + h};
            if (visible && EqualRect(&bounds, &next)) break;
            if (w != bounds.right - bounds.left || h != bounds.bottom - bounds.top) {
                auto region = CreateRoundRectRgn(0, 0, w + 1, h + 1, px(capsule?48:24), px(capsule?48:24));
                if (region && !SetWindowRgn(hwnd, region, FALSE)) DeleteObject(region);
            }
            if (!SetWindowPos(hwnd, HWND_TOPMOST, x, y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW)) break;
            bounds = next;
            if (int(GetDpiForWindow(hwnd)) == dpi) break;
            visible = true;
        }
    }

    void release() {
        if (buffer) DeleteDC(buffer);
        if (bitmap) DeleteObject(bitmap);
        if (small) DeleteObject(small);
        if (large) DeleteObject(large);
        buffer = nullptr;
        bitmap = nullptr;
        small = large = nullptr;
    }

    HDC canvas(HDC dest, int w, int h) {
        if (buffer && size.cx == w && size.cy == h && bufferDpi == dpi) return buffer;
        release();
        buffer = CreateCompatibleDC(dest);
        bitmap = CreateCompatibleBitmap(dest, w, h);
        if (!buffer || !bitmap || !SelectObject(buffer, bitmap)) {
            release();
            return dest;
        }
        size = {w, h};
        bufferDpi = dpi;
        auto font = [&](int height) {
            return CreateFontW(-px(height), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                               OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH,
                               L"Microsoft YaHei UI");
        };
        small = font(12);
        large = font(18);
        return buffer;
    }

    // Only the newest glyphs can fit. Measure a bounded suffix with the actual font,
    // keeping the final character on screen even after a correction or DPI change.
    static void drawTail(HDC dc, RECT area, std::wstring_view text) {
        constexpr int limit = 256;
        constexpr UINT style = DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER;
        const bool trimmed = text.size() > limit;
        if (trimmed) {
            text.remove_prefix(text.size() - limit);
            if (IS_LOW_SURROGATE(text.front())) text.remove_prefix(1);
        }
        if (text.empty() || area.right <= area.left) return;
        const int width = area.right - area.left;
        int fit{}, advances[limit]{};
        SIZE extent{}, dots{};
        if (GetTextExtentExPointW(dc, text.data(), int(text.size()), INT_MAX, &fit, advances, &extent)) {
            if (!trimmed && extent.cx <= width) {
                DrawTextW(dc, text.data(), int(text.size()), &area, DT_LEFT | style);
                return;
            }
            GetTextExtentPoint32W(dc, L"…", 1, &dots);
            if (width > dots.cx * 2) {
                DrawTextW(dc, L"…", 1, &area, DT_LEFT | style);
                area.left += dots.cx;
            }
            size_t i = 0;
            const int drop = extent.cx - (area.right - area.left);
            if (drop > 0) {
                while (i < text.size() && advances[i] < drop) ++i;
                ++i;
            }
            if (i < text.size() && IS_LOW_SURROGATE(text[i])) ++i;
            if (i < text.size()) text.remove_prefix(i);
        }
        DrawTextW(dc, text.data(), int(text.size()), &area, DT_RIGHT | style);
    }

  public:
    HWND hwnd{};
    int dpi = 96;
    int px(int x) const { return MulDiv(x, dpi, 96); }

    Hud() = default;
    Hud(const Hud&) = delete;
    Hud& operator=(const Hud&) = delete;
    ~Hud() { release(); }

    void listen(const std::wstring& hotkey, bool finishing=false) {
        KillTimer(hwnd,1);
        timed=false;
        capsule=true;
        amplitude=0;
        label=finishing ? L"转写中" : L"听写中";
        hint=finishing ? L"···" : hotkey;
        compactWidth=211+int((std::max)(size_t(3),hint.size())-3)*8;
        SetLayeredWindowAttributes(hwnd,0,239,LWA_ALPHA);
        position(IsWindowVisible(hwnd));
        InvalidateRect(hwnd,nullptr,FALSE);
    }
    void meter(int next){
        if(!capsule || next==amplitude || !IsWindowVisible(hwnd)) return;
        amplitude=next;
        RECT wave{px(12),px(5),px(58),px(43)};
        InvalidateRect(hwnd,&wave,FALSE);
    }
    void glass(HDC dc, RECT r) {
        const int w=r.right,h=r.bottom;
        // The translucent surface only changes when an audio block changes the level.
        auto stripe=[&](int a,int b,int c,int d,COLORREF col){
            RECT rect{a,b,c,d};
            SetDCBrushColor(dc,col);
            FillRect(dc,&rect,(HBRUSH)GetStockObject(DC_BRUSH));
        };
        for(int y=0;y<h;y++){
            int v=y*100/h;
            stripe(0,y,w,y+1,RGB(252-34*v/100,255-11*v/100,255-9*v/100));
        }
        SelectObject(dc,GetStockObject(NULL_BRUSH));
        SetDCPenColor(dc,RGB(169,209,213));
        RoundRect(dc,0,0,w,h,h,h);
        SetDCPenColor(dc,RGB(255,255,255));
        RoundRect(dc,1,1,w-1,h-1,h-2,h-2);
        stripe(px(62),px(13),px(63),h-px(13),RGB(180,216,216));
        SelectObject(dc,GetStockObject(DC_BRUSH));
        SelectObject(dc,GetStockObject(NULL_PEN));
        const int pattern[]={4,8,12,7,5};
        for(int i=0;i<5;i++){
            int radius=px(2+pattern[i]*(amplitude+2)/12);
            int x=px(18+i*7);
            SetDCBrushColor(dc,RGB(6,164+i*7,139+i*3));
            RoundRect(dc,x,h/2-radius,x+px(4)+1,h/2+radius+1,px(4),px(4));
        }
        SetBkMode(dc,TRANSPARENT);
        SetTextColor(dc,RGB(13,64,68));
        SelectObject(dc,large);
        RECT name{px(64),0,px(149),h};
        constexpr UINT align=DT_CENTER|DT_VCENTER|DT_SINGLELINE|DT_NOPREFIX;
        DrawTextW(dc,label.c_str(),-1,&name,align);
        RECT key{px(151),px(10),w-px(14),h-px(10)};
        SetDCBrushColor(dc,RGB(249,254,255));
        SelectObject(dc,GetStockObject(DC_PEN));
        SetDCPenColor(dc,RGB(195,222,227));
        RoundRect(dc,key.left,key.top,key.right,key.bottom,px(16),px(16));
        SelectObject(dc,small);
        DrawTextW(dc,hint.c_str(),-1,&key,align);
    }
    void show(std::wstring title, std::wstring help, std::wstring body, int ms = 0) {
        capsule=false;
        SetLayeredWindowAttributes(hwnd,0,250,LWA_ALPHA);
        const bool visible = IsWindowVisible(hwnd);
        colors = theme();
        if (timed && !ms) KillTimer(hwnd, 1);
        timed = ms > 0;
        if (timed) SetTimer(hwnd, 1, ms, nullptr);
        if (visible && title == label && help == hint && body == line) return;
        label = std::move(title);
        hint = std::move(help);
        line = std::move(body);
        position(visible);
        InvalidateRect(hwnd, nullptr, FALSE);
        UpdateWindow(hwnd);
    }

    void paint() {
        PAINTSTRUCT ps{};
        HDC dest = BeginPaint(hwnd, &ps);
        RECT r{};
        GetClientRect(hwnd, &r);
        if (dest && r.right > 0 && r.bottom > 0) {
            HDC dc = canvas(dest, r.right, r.bottom);
            const int saved = SaveDC(dc);
            SelectObject(dc, GetStockObject(DC_BRUSH));
            SelectObject(dc, GetStockObject(DC_PEN));
            if (capsule) glass(dc,r);
            else {
            SetDCBrushColor(dc, colors.edge);
            FillRect(dc, &r, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
            SetDCBrushColor(dc, colors.background);
            SetDCPenColor(dc, colors.edge);
            RoundRect(dc, 0, 0, r.right, r.bottom, px(capsule?48:24), px(capsule?48:24));
            SetDCBrushColor(dc, colors.accent);
            SetDCPenColor(dc, colors.accent);
            Ellipse(dc, px(15), px(14), px(22), px(21));
            SetBkMode(dc, TRANSPARENT);
            SelectObject(dc, small);
            constexpr UINT style = DT_SINGLELINE | DT_NOPREFIX | DT_VCENTER | DT_END_ELLIPSIS;
            RECT top{px(29), px(6), r.right - px(15), px(29)};
            SIZE title{};
            GetTextExtentPoint32W(dc, label.data(), int(label.size()), &title);
            SetTextColor(dc, colors.accent);
            DrawTextW(dc, label.c_str(), -1, &top, DT_LEFT | style);
            top.left += title.cx + px(12);
            if (top.right > top.left) {
                SetTextColor(dc, colors.muted);
                DrawTextW(dc, hint.c_str(), -1, &top, DT_RIGHT | style);
            }
            SelectObject(dc, large);
            SetTextColor(dc, colors.primary);
            drawTail(dc, {px(14), px(28), r.right - px(14), r.bottom - px(7)}, line);
            }
            if (buffer) BitBlt(dest, 0, 0, r.right, r.bottom, dc, 0, 0, SRCCOPY);
            if (saved) RestoreDC(dc, saved);
        }
        EndPaint(hwnd, &ps);
    }
};
