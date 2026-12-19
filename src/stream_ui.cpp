#include "glass.hpp"
#include "worker.hpp"
#include "wav.hpp"
#include <cstdio>
#include "hud.hpp"
#include "input.hpp"
#include "hotkeys.hpp"
#include "local_icons.hpp"
#include "delivery.hpp"
#include "update.hpp"
#include <shellapi.h>

namespace {
constexpr UINT trayMessage = WM_APP + 1;
constexpr wchar_t className[] = L"ImeSolo.LocalEvaluation.Tray";
enum { local = 2, discard, copyLast, shortcuts, checkUpdate, exitApp };

class App {
    update::Manager updates;
    Hotkeys keys;
    status::Icons icons;
    status::State current = status::State::Idle;
    std::wstring caption;
    Hud hud;
    NOTIFYICONDATAW tray{};
    UINT restartTaskbar = RegisterWindowMessageW(L"TaskbarCreated");
    Worker worker;
    bool trayOnly=false;
    bool recording = false, finishing = false, escape = false;
    Delivery stream;
    ULONGLONG deadline=0;
    static constexpr UINT retryId=5;
    void resetPending(){
        KillTimer(hud.hwnd,retryId);
        stream.clear();
        deadline=0;
    }
    void deliver(std::wstring text,bool final=false){
        stream.offer(std::move(text));
        if(!stream.waiting){resetPending();return;}
        if(final)deadline=GetTickCount64()+4000;
        SetTimer(hud.hwnd,retryId,60,nullptr);
    }
    std::wstring last;

    void refresh(bool force = false) {
        using S = status::State;
        S next = !recording ? S::Idle : finishing ? S::Transcribing : S::Recording;
        std::wstring name = status::label(next);
        if (force || next != current || caption != name) {
            current = next;
            caption = name;
            auto tip = L"ImeSolo · " + caption + L"\n" + keys.label() + L" 听写 · 单击设置";
            lstrcpynW(tray.szTip, tip.c_str(), 128);
            tray.hIcon = icons.get(current);
            Shell_NotifyIconW(NIM_MODIFY, &tray);
        }

    }
    void hide(){
        if(IsWindowVisible(hud.hwnd))SetWindowPos(hud.hwnd,nullptr,0,0,0,0,
            SWP_HIDEWINDOW|SWP_NOACTIVATE|SWP_NOZORDER|SWP_NOMOVE|SWP_NOSIZE);
    }
    static bool chromium(HWND w){
        wchar_t cls[96]{};
        GetClassNameW(w,cls,96);
        return !_wcsnicmp(cls,L"Chrome_WidgetWin",16)||!_wcsnicmp(cls,L"Chrome_RenderWidgetHostHWND",27);
    }
    void notify(const std::wstring& s) { hud.show(L"ImeSolo", L"", s, 4200); }
    void menu() {
        auto m = CreatePopupMenu();
        auto flags = recording ? MF_GRAYED : MF_ENABLED;
        AppendMenuW(m, MF_GRAYED, 0, caption.c_str());
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        if(recording)AppendMenuW(m, finishing?MF_GRAYED:MF_ENABLED,local,(L"结束听写\\t"+keys.label()).c_str());
        AppendMenuW(m, recording ? MF_ENABLED : MF_GRAYED, discard, L"取消离线听写\tEsc");
        AppendMenuW(m, last.empty() ? MF_GRAYED : MF_ENABLED, copyLast, L"复制上次离线结果");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        AppendMenuW(m, flags, shortcuts, L"快捷键设置与测试…");
        AppendMenuW(m, flags|(updates.busy||updates.ready?MF_GRAYED:0),checkUpdate,
                    updates.ready?L"已更新，重启生效":updates.busy?L"正在检查更新…":L"检查更新");
        AppendMenuW(m, 0, exitApp, L"退出 ImeSolo");
        POINT pt;
        GetCursorPos(&pt);
        auto before = GetForegroundWindow();
        SetForegroundWindow(hud.hwnd);
        auto id = TrackPopupMenu(m, TPM_RETURNCMD | TPM_RIGHTBUTTON, pt.x, pt.y, 0, hud.hwnd, nullptr);
        DestroyMenu(m);
        PostMessageW(hud.hwnd, WM_NULL, 0, 0);
        if (GetForegroundWindow() == hud.hwnd && before) SetForegroundWindow(before);
        if (id) command(id);
    }
    void command(int id) {
        if(id==checkUpdate){updates.start(hud.hwnd,true);return;}
        if (id == exitApp) {
            DestroyWindow(hud.hwnd);
            return;
        }
        if (id == copyLast && !last.empty()) {
            bool copied = copyText(hud.hwnd, last);
            if (!recording) notify(copied ? L"已复制上次离线结果" : L"剪贴板正忙，请重试");
            return;
        }
        if (recording) {
            if (id == discard || (id == local && !finishing)) {
                finishing = true;
                worker.end(id == discard);
                hide();
                refresh();
            }
            return;
        }
        if (id == shortcuts) {
            hide();
            if (!keys.show()) notify(L"无法打开快捷键设置");
        } else if (id == local) {
            resetPending();
            stream.begin();
            trayOnly=chromium(stream.live.target.window)||chromium(stream.live.target.edit);
            if(trayOnly)hide();
            worker.begin(hud.hwnd,stream.live.target.native);
            recording = true;
            escape = RegisterHotKey(hud.hwnd, discard, MOD_NOREPEAT, VK_ESCAPE);
            if(!trayOnly)hud.listen(keys.label());
        }
    }
    void result(UINT msg, std::wstring s) {
        if (msg == Worker::started || msg == Worker::draft) {
            if (msg == Worker::draft && !worker.cancel && !s.empty()) deliver(std::move(s));
            return;
        }
        resetPending();
        if(worker.cancel && stream.live.target.native)stream.live.apply(L"");
        recording = finishing = false;
        if (escape) UnregisterHotKey(hud.hwnd, discard);
        escape = false;
        if (msg == Worker::error) {
            last=worker.recovery.empty()?stream.live.shown:worker.recovery;
            notify(last.empty()?s:L"听写中断，右键托盘可复制已识别文字");
            return;
        }
        if (worker.cancel) {
            hide();
            return;
        }
        if (s.empty()) {
            notify(L"没有识别到语音");
            return;
        }
        last = std::move(s);
        deliver(last,true);
        hide();
    }
  public:
        LRESULT dispatch(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        if (msg == restartTaskbar && restartTaskbar) {
            Shell_NotifyIconW(NIM_ADD, &tray);
            return 0;
        }
        if (msg == Worker::started) {
            auto [kind, s] = worker.take();
            if (kind) {
                result(kind, std::move(s));
                refresh();
            }
            return 0;
        }
        switch (msg) {
        case Hotkeys::changed: refresh(true); return 0;
        case Worker::level:
            if (recording && !finishing && !trayOnly) hud.meter(int(wp));
            return 0;
        case update::finished:{
            if(!updates.pending||wp>update::Locked||updates.pending->result!=int(wp))return 0;
            auto result=update::Result(wp);
            if(result==update::Ready&&updates.pending){
                const auto& d=*updates.pending;
                result=update::install(d.exe,d.data,d.hash);
            }
            updates.pending.reset();updates.busy=false;
            updates.ready=result==update::Ready;
            if(!recording&&updates.manual){
                const wchar_t* msgList[]={L"已是最新版本",L"已更新，下次启动生效",L"请安装 GitHub CLI 并登录",L"请检查网络及私有仓库权限",L"更新包不匹配，保留当前版本",L"无法更新，请检查目录权限"};
                if(wp<=update::Locked)notify(msgList[result]);
            }
            updates.manual=false;return 0;
        }
        case WM_CREATE:
            SetTimer(w,update::timer,12000,nullptr);
            hud.hwnd = w;
            tray.cbSize = sizeof tray;
            tray.uID = 1;
            tray.hWnd = w;
            tray.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
            tray.hIcon = icons.get(current);
            tray.uCallbackMessage = trayMessage;
            lstrcpyW(tray.szTip, L"ImeSolo");
            if (!Shell_NotifyIconW(NIM_ADD, &tray)) return -1;
            if (!keys.start(w)) {
                hud.show(L"快捷键冲突",keys.label(),L"单击托盘图标重新设置",6000);
            }
            refresh(true);
            return 0;
        case WM_HOTKEY: {
            auto id = keys.dispatch(wp, lp);
            if (id && (id != discard || escape)) {
                // An intercepted Alt chord can otherwise look like a bare Alt
                // release to the foreground menu. Never synthesize a mouse click.
                if((LOWORD(lp)&MOD_ALT)&&(GetAsyncKeyState(VK_MENU)&0x8000)){
                    INPUT mask[2]{};
                    for(auto& k:mask){k.type=INPUT_KEYBOARD;k.ki.wVk=0xe8;}
                    mask[1].ki.dwFlags=KEYEVENTF_KEYUP;
                    SendInput(2,mask,sizeof(INPUT));
                }
                command(id);
                refresh();
            }
            return 0;
        }
        case trayMessage:
            if (keys.editing()) {keys.show();return 0;}
            if (lp == WM_RBUTTONUP) {
                refresh();
                menu();
                if (IsWindow(w)) refresh(true);
            } else if (lp == WM_LBUTTONUP && !recording)
                command(shortcuts);
            return 0;
        case WM_TIMER:
            if(wp==update::timer){
                if(!recording&&!keys.editing()){
                    SetTimer(w,update::timer,24*60*60*1000,nullptr);
                    updates.start(w,false);
                }
                return 0;
            }
            if(wp==retryId){
                if(worker.cancel||(deadline&&GetTickCount64()>=deadline))resetPending();
                else {
                    stream.retry();
                    if(!stream.waiting)resetPending();
                }
                return 0;
            }
            if (wp == 1) {
                KillTimer(w, 1);
                if(!recording) hide();
            }
            return 0;
        case WM_PAINT:
            hud.paint();
            return 0;
        case WM_ERASEBKGND:
            return 1;
        case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
        case WM_NCHITTEST:
            return HTTRANSPARENT;
        case WM_DESTROY:
            worker.end(true);
            if (escape) UnregisterHotKey(w, discard);
            keys.stop();
            Shell_NotifyIconW(NIM_DELETE, &tray);
            PostQuitMessage(0);
            return 0;
        }
        return DefWindowProcW(w, msg, wp, lp);
    }
    static LRESULT CALLBACK proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        auto self = reinterpret_cast<App*>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (msg == WM_NCCREATE) {
            self = static_cast<App*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
        }
        if (!self) return DefWindowProcW(w, msg, wp, lp);
        try {
            return self->dispatch(w, msg, wp, lp);
        } catch (const std::exception& e) {
            self->notify(wide(e.what()));
            return 0;
        }
    }
};
// File test mode uses the same in-process decoder as the tray. No microphone,
 // application launch, clipboard, shell interaction, or transcript history.
int decodeFile(const wchar_t* path) {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    try {
        std::unique_ptr<FILE, decltype(&fclose)> wav(_wfopen(path,L"rb"), fclose);
        if (!wav) return 2;
        auto output=GetStdHandle(STD_OUTPUT_HANDLE);
        if (!output || output==INVALID_HANDLE_VALUE) return 3;
        SetStdHandle(STD_OUTPUT_HANDLE,GetStdHandle(STD_ERROR_HANDLE));
        esr::Engine decoder;
        decoder.load();
        decoder.begin();
        streamWav(wav.get(),[&](const void* data,unsigned n){decoder.feed(data,n);});
        auto result=decoder.finish();
        if (result.empty()) return 4;
        const auto line=utf8(result)+"\r\n";
        DWORD written=0;
        return WriteFile(output,line.data(),DWORD(line.size()),&written,nullptr) && written==line.size()?0:5;
    } catch(const std::exception& error) {
        fprintf(stderr,"%s\n",error.what());
        return 1;
    }
}
} // namespace
int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, LPWSTR, int) {
    int argc=0;
    LPWSTR* args=CommandLineToArgvW(GetCommandLineW(),&argc);
    if (args && argc>1 && !wcscmp(args[1],L"--transcribe")) {
        int status=argc==3?decodeFile(args[2]):2;
        LocalFree(args);
        return status;
    }
    if (args) LocalFree(args);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HANDLE lock = CreateMutexW(nullptr, FALSE, L"Local\\ImeSolo-3.0.1756");
    if (!lock || GetLastError() == ERROR_ALREADY_EXISTS) {
        MessageBoxW(nullptr, L"ImeSolo 已在运行。若是旧版，请先右击托盘图标退出，再启动离线版。", L"ImeSolo", MB_OK);
        return 0;
    }
    glass::Startup graphics;
    if(!graphics.token)return 2;
    App app;
    WNDCLASSW wc{};
    wc.lpfnWndProc = App::proc;
    wc.hInstance = instance;
    wc.lpszClassName = className;
    wc.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(101));
    wc.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    if (!RegisterClassW(&wc) ||
        !CreateWindowExW(WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST, className, L"ImeSolo", WS_POPUP,
                         0, 0, 1, 1, nullptr, nullptr, instance, &app)) {
        MessageBoxW(nullptr, L"无法创建托盘图标。", L"ImeSolo", MB_ICONERROR);
        return 1;
    }
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    CloseHandle(lock);
    return 0;
}
