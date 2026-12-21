#include "glass.hpp"
#include "worker.hpp"
#include "wav.hpp"
#include <cstdio>
#include <io.h>
#include "hud.hpp"
#include "input.hpp"
#include "hotkeys.hpp"
#include "local_icons.hpp"
#include "orb.hpp"
#include "delivery.hpp"
#include "update.hpp"
#include "voice.hpp"
#include <shellapi.h>

namespace {
constexpr UINT trayMessage = WM_APP + 1;
constexpr UINT openPanel = WM_APP + 133;
constexpr wchar_t className[] = L"ImeSolo.LocalEvaluation.Tray";
enum { local = 2, discard, copyLast, shortcuts, checkUpdate, exitApp, stockVoice = 10, toggleOriginal, shortcutTest, selectVoice, restartElevated, stopOnly };

class App {
    update::Manager updates;
    bool showHud=true,preferNative=false;
    NativeVoice voice;
    void selectNative(){
        const auto& ini=keys.settingsPath();
        bool next=!preferNative;
        if(next&&ifly::folder().empty()){notify(L"请先安装讯飞输入法");return;}
        if(ini.empty()||!WritePrivateProfileStringW(L"Voice",L"Native",next?L"1":L"0",ini.c_str())||
            (GetPrivateProfileIntW(L"Voice",L"Native",!next,ini.c_str())!=0)!=next)
            notify(L"无法保存听写引擎，请检查目录权限");
        else preferNative=next;
    }
    void syncPanel(){
        keys.panelState(showHud,!ifly::folder().empty(),originalSettings(),preferNative);
    }
    void toggleHud(){
        const auto& path=keys.settingsPath();
        const bool value=!showHud;
        if(path.empty()||!WritePrivateProfileStringW(L"Interface",L"ShowHud",value?L"1":L"0",path.c_str())||
            (GetPrivateProfileIntW(L"Interface",L"ShowHud",!value,path.c_str())!=0)!=value){
            notify(L"无法保存浮窗设置，请检查目录权限");
            return;
        }
        showHud=value;
    }
    Hotkeys keys;
    status::Icons icons;
    StatusOrb orb;
    status::State current = status::State::Idle;
    std::wstring caption;
    Hud hud;
    NOTIFYICONDATAW tray{};
    UINT restartTaskbar = RegisterWindowMessageW(L"TaskbarCreated");
    Worker worker;
    bool recording = false, finishing = false, escape = false;
    bool useHud=true,aborted=false;
    static constexpr UINT_PTR guardId=43;
    // Keep Esc registered through the release that ended this recording.
    // Unregistering on worker completion can split a press across two clients.
    static constexpr UINT_PTR trayRetry=42;
    static constexpr UINT releaseEscId=6;
    void releaseEsc(){
        if(escape&&!recording&&(GetAsyncKeyState(VK_ESCAPE)&0x8000)){
            if(SetTimer(hud.hwnd,releaseEscId,24,nullptr))return;
        }
        KillTimer(hud.hwnd,releaseEscId);
        if(escape&&!recording){
            UnregisterHotKey(hud.hwnd,discard);
            escape=false;
        }
    }
    Delivery stream;
    ULONGLONG deadline=0;
    static constexpr UINT retryId=5;
    void resetPending(){
        KillTimer(hud.hwnd,retryId);
        stream.clear();
        deadline=0;
    }
    void deliver(std::wstring text,bool final=false){
        auto sent=stream.live.shown.size();
        bool check=!final&&!stream.live.target.native&&text.size()>sent&&orb.watchWrite();
        stream.offer(std::move(text));
        if(check&&stream.live.shown.size()>sent)orb.afterWrite();
        if(!stream.waiting){resetPending();return;}
        if(final)deadline=GetTickCount64()+4000;
        if(!SetTimer(hud.hwnd,retryId,60,nullptr))resetPending();
    }
    std::wstring last;

    void refresh(bool force = false) {
        using S = status::State;
        S next = !recording||aborted ? S::Idle :
            finishing&&!voice.active() ? S::Transcribing : S::Recording;
        orb.setState(next);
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
    void idle(){
        KillTimer(hud.hwnd,guardId);
        KillTimer(hud.hwnd,NativeVoice::timer);
        resetPending();
        recording=finishing=aborted=false;
        releaseEsc();
    }
    // An unexpected hide revokes permission to listen AND to deliver text.
    // Keep new starts gated until the old decoder acknowledges cancellation.
    void interrupt(){
        if(!recording||aborted)return;
        aborted=finishing=true;
        KillTimer(hud.hwnd,guardId);
        if(voice.active()){
            voice.close();
            idle();
        }else{
            worker.end(true);
            if(deadline)idle();
            else resetPending();
        }
        refresh();
    }
    void shutdown(){
        worker.end(true);
        voice.close();
        idle();
    }
    void notify(const std::wstring& s) { if(recording&&!aborted)return; hud.show(L"ImeSolo", L"", s, 4200); }
    // Preserve 1.6.0's right-click behaviour on first use and upgrade.
    bool originalSettings() const {
        const auto& ini=keys.settingsPath();
        return ini.empty()||GetPrivateProfileIntW(L"Interface",L"RightClickOriginal",1,ini.c_str())!=0;
    }
    void toggleSettings(){
        const auto& ini=keys.settingsPath();
        bool next=!originalSettings();
        if(ini.empty()||!WritePrivateProfileStringW(L"Interface",L"RightClickOriginal",
                next?L"1":L"0",ini.c_str())||originalSettings()!=next)
            notify(L"无法保存右键设置，请检查目录权限");
        else notify(next?L"右击圆钮打开讯飞原版设置":L"右击圆钮打开增强设置");
    }
    const wchar_t* launchSettings(const wchar_t* arg){
        auto dir=ifly::folder(),file=dir+L"iFlyIMEConfig.exe";
        if(dir.empty())return L"未找到讯飞输入法";
        try{esr::verify(file.c_str(),"e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc");}
        catch(...){return L"请检查讯飞输入法版本，当前适配 3.0.1756";}
        auto cmd=L"\""+file+L"\" "+arg;
        STARTUPINFOW si{};si.cb=sizeof si;PROCESS_INFORMATION pi{};
        if(!CreateProcessW(file.c_str(),cmd.data(),nullptr,nullptr,FALSE,0,nullptr,dir.c_str(),&si,&pi))
            return L"无法打开讯飞设置";
        orb.openingSettings();
        CloseHandle(pi.hThread);CloseHandle(pi.hProcess);
        return nullptr;
    }
    void restartAsAdministrator(){
        // User-invoked only. The existing instance stays alive if UAC is cancelled.
        wchar_t path[MAX_PATH]{};
        DWORD n=GetModuleFileNameW(nullptr,path,MAX_PATH);
        if(!n||n>=MAX_PATH){notify(L"无法获取程序路径");return;}
        SHELLEXECUTEINFOW launch{};
        launch.cbSize=sizeof launch;launch.hwnd=hud.hwnd;
        launch.lpVerb=L"runas";launch.lpFile=path;
        launch.lpParameters=L"--restart-elevated";
        launch.nShow=SW_SHOWNORMAL;
        if(ShellExecuteExW(&launch))DestroyWindow(hud.hwnd);
        else if(GetLastError()!=ERROR_CANCELLED)notify(L"未能重新启动，原程序继续运行");
    }
    void menu() {
        auto m = CreatePopupMenu();
        auto flags = recording ? MF_GRAYED : MF_ENABLED;
        AppendMenuW(m, MF_GRAYED, 0, caption.c_str());
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        if(recording)AppendMenuW(m, finishing?MF_GRAYED:MF_ENABLED,stopOnly,(L"结束听写\t"+keys.label()).c_str());
        if(!voice.active())AppendMenuW(m, recording ? MF_ENABLED : MF_GRAYED, discard, L"取消离线听写\tEsc");
        AppendMenuW(m, last.empty() ? MF_GRAYED : MF_ENABLED, copyLast, L"复制上次离线结果");
        AppendMenuW(m, MF_SEPARATOR, 0, nullptr);
        bool installed=!ifly::folder().empty();
        AppendMenuW(m,flags,shortcuts,L"增强设置…");
        AppendMenuW(m,installed?flags:MF_GRAYED,ifly::correct,L"讯飞原版设置…");
        AppendMenuW(m,(installed?flags:MF_GRAYED)|(installed&&originalSettings()?MF_CHECKED:0),
                    toggleOriginal,L"右击圆钮直接打开原版设置");
        AppendMenuW(m,flags,shortcutTest,L"测试快捷键");
        AppendMenuW(m,MF_SEPARATOR,0,nullptr);
        if(installed||preferNative)AppendMenuW(m,flags|(preferNative?MF_CHECKED:0),
            selectVoice,L"快捷键使用讯飞原版语音（可能联网）");
        if(installed)AppendMenuW(m,flags,stockVoice,L"讯飞原版语音输入");
        ifly::add(m,flags);
        AppendMenuW(m, flags|(updates.busy||updates.ready?MF_GRAYED:0),checkUpdate,
                    updates.ready?L"已更新，重启生效":updates.busy?L"正在检查更新…":L"检查更新");
        if(GetPropW(hud.hwnd,L"ImeSolo.PermissionBlocked"))
            AppendMenuW(m,flags,restartElevated,L"以管理员身份重新启动…");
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
        if(id==toggleOriginal){
            if(!recording)toggleSettings();
            return;
        }
        if(id==restartElevated){
            if(!recording&&GetPropW(hud.hwnd,L"ImeSolo.PermissionBlocked"))restartAsAdministrator();
            return;
        }
        if(id==selectVoice){if(!recording)selectNative();return;}
        if(auto arg=ifly::args(id)){
            if(recording)return;
            if(auto error=launchSettings(arg)){
                // A temporary launch failure must not overwrite the saved route.
                if(id==ifly::correct)command(shortcuts);
                notify(error);
            }
            return;
        }
        if(id==checkUpdate){updates.start(hud.hwnd,true);return;}
        if (id == exitApp) {
            SendMessageW(hud.hwnd,WM_CLOSE,0,0);
            return;
        }
        if (id == copyLast && !last.empty()) {
            bool copied = copyText(hud.hwnd, last);
            if (!recording) notify(copied ? L"已复制上次离线结果" : L"剪贴板正忙，请重试");
            return;
        }
        if (recording) {
            if(aborted)return;
            if (id==discard && deadline) { idle();hide();return; }
            if (id == discard || ((id == local||id==stopOnly) && !finishing)) {
                finishing = true;
                resetPending();
                if(voice.active()){
                    // Native speech owns its own recorder. Its job must exit
                    // before we remove the listening indication.
                    voice.stop();
                }else{
                    worker.end(id == discard);
                    KillTimer(hud.hwnd,guardId);
                    if(useHud&&!hud.listen(L"",true))interrupt();
                }
                refresh();
            }
            return;
        }
        if (id == shortcuts||id==shortcutTest) {
            hide();
            syncPanel();
            if (!(id==shortcutTest?keys.showTest():keys.show())) notify(L"无法打开增强设置");
        } else if (id == local || id == stockVoice) {
            resetPending();
            Target target;
            RemovePropW(hud.hwnd,L"ImeSolo.PermissionBlocked");
            auto access=privilege::access(target.pid);
            if(target.pid && access!=privilege::Access::ok){
                SetPropW(hud.hwnd,L"ImeSolo.PermissionBlocked",HANDLE(UINT_PTR(target.pid)));
                hud.show(access==privilege::Access::higher?L"应用权限不同":L"无法确认应用权限",
                         L"",L"请正常启动目标应用，或右击托盘以管理员身份重启",7200);
                return;
            }
            if(!target.accepts()){notify(L"请先把光标放到可输入文字的位置");return;}
            const bool useOriginal=preferNative||id==stockVoice;
            // The compact orb is the indicator when the user disabled the
            // larger HUD. Fall back to a visible HUD if the orb is absent.
            if(!showHud){hide();orb.setState(status::State::Recording);}
            useHud=showHud||!orb.indicating();
            if((useHud&&!hud.listen(keys.label()))||!SetTimer(hud.hwnd,guardId,80,nullptr)){
                orb.setState(status::State::Idle);
                notify(L"无法显示听写状态，未打开麦克风");
                return;
            }
            if(useOriginal){
                if(auto error=voice.begin(hud.hwnd,target)){idle();refresh();notify(error);return;}
            }else{
                stream.begin();
                worker.begin(hud.hwnd,stream.live.target.native);
            }
            recording = true;
            KillTimer(hud.hwnd,releaseEscId);
            if(!escape)escape = RegisterHotKey(hud.hwnd, discard, MOD_NOREPEAT, VK_ESCAPE);
        }
    }
    void result(UINT msg, std::wstring s) {
        if(!recording||voice.active())return;
        if (msg == Worker::started || msg == Worker::draft) {
            if (!finishing&&msg == Worker::draft && !worker.cancel && !s.empty()) deliver(std::move(s));
            return;
        }
        resetPending();
        if(aborted){idle();return;}
        if(worker.cancel){
            if(stream.live.target.native)stream.live.apply(L"");
            idle();hide();return;
        }
        if (msg == Worker::error) {
            idle();
            last=worker.recovery.empty()?stream.live.shown:worker.recovery;
            notify(last.empty()?s:L"听写中断，右键托盘可复制已识别文字");
            return;
        }
        if (s.empty()) {
            idle();
            if(useHud)hide();
            return;
        }
        last = std::move(s);
        deliver(last,true);
        // A modifier may still be down. Retries are part of the visible
        // finalization stage and cannot outlive it.
        if(!stream.waiting){idle();hide();}
    }
  public:
        LRESULT dispatch(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        if (msg == restartTaskbar && restartTaskbar) {
            if(Shell_NotifyIconW(NIM_ADD, &tray))KillTimer(w,trayRetry);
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
        case openPanel:
            // A second launch must never steal the caret, even while the
            // recognizer is draining the last phrase.
            if(!recording)command(shortcuts);
            return 1;
        case StatusOrb::openSettings:
            if(!recording)command(originalSettings()?int(ifly::correct):shortcuts);
            return 0;
        case Hotkeys::setting:
            if(!keys.editing()||recording)return 0;
            switch(wp){
                case Hotkeys::toggleVoice:selectNative();break;
                case Hotkeys::toggleHud:toggleHud();break;
                case Hotkeys::toggleRoute:toggleSettings();break;
                case Hotkeys::openOriginal:
                    keys.closePanel();
                    command(ifly::correct);
                    return 0;
                default:return 0;
            }
            syncPanel();
            return 0;
        case Hotkeys::changed: refresh(true); return 0;
        case Worker::level:
            if (recording && !finishing) {if(useHud)hud.meter(int(wp));orb.meter(int(wp));}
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
            if(!Shell_NotifyIconW(NIM_ADD,&tray)){
                // The shell can start late or run at another integrity level.
                // Keep the registered shortcut usable and retry without activating a window.
                SetTimer(w,trayRetry,5000,nullptr);
            }
            orb.start(w);
            if (!keys.start(w)) {
                hud.show(L"快捷键冲突",keys.label(),L"单击托盘图标重新设置",6000);
            }
            preferNative=!keys.settingsPath().empty()&&GetPrivateProfileIntW(
                L"Voice",L"Native",0,keys.settingsPath().c_str())==1;
            showHud=keys.settingsPath().empty()||GetPrivateProfileIntW(
                L"Interface",L"ShowHud",1,keys.settingsPath().c_str())!=0;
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
            if(wp==trayRetry){
                if(Shell_NotifyIconW(NIM_ADD,&tray)||Shell_NotifyIconW(NIM_MODIFY,&tray))KillTimer(w,trayRetry);
                else SetTimer(w,trayRetry,60000,nullptr);
                return 0;
            }
            if(wp==guardId){
                if(recording&&!aborted&&(useHud?(!IsWindowVisible(w)||IsIconic(w)):!orb.indicating()))
                    interrupt();
                return 0;
            }
            if(wp==NativeVoice::timer){
                if(!voice.active())return 0;
                auto error=voice.tick(w);
                if(voice.finishing())finishing=true;
                if(!voice.active()){
                    idle();hide();refresh();
                    if(error)notify(error);
                }
                return 0;
            }
            if(wp==releaseEscId){releaseEsc();return 0;}
            if(wp==update::timer){
                if(!recording&&!keys.editing()){
                    SetTimer(w,update::timer,24*60*60*1000,nullptr);
                    updates.start(w,false);
                }
                return 0;
            }
            if(wp==retryId){
                if(!recording||aborted||!stream.waiting){resetPending();return 0;}
                const bool final=deadline!=0;
                if(worker.cancel||(deadline&&GetTickCount64()>=deadline))resetPending();
                else {
                    stream.retry();
                    if(!stream.waiting)resetPending();
                }
                if(final&&!stream.waiting){idle();hide();refresh();}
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
        case WM_WINDOWPOSCHANGING:{
            auto& flags=reinterpret_cast<WINDOWPOS*>(lp)->flags;
            flags|=SWP_NOACTIVATE;
            if(useHud&&(flags&SWP_HIDEWINDOW))interrupt();
            return 0;
        }
        case WM_SHOWWINDOW:
            if(!wp&&useHud)interrupt();
            break;
        case WM_SIZE:
            if(wp==SIZE_MINIMIZED&&useHud)interrupt();
            break;
        case WM_MOUSEACTIVATE: return MA_NOACTIVATE;
        case WM_NCHITTEST:
            return HTTRANSPARENT;
        case WM_CLOSE:
            shutdown();DestroyWindow(w);return 0;
        case WM_ENDSESSION:
            if(wp)shutdown();
            return 0;
        case WM_DESTROY:
            shutdown();
            orb.close();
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
            if(self->recording)self->interrupt();
            else self->shutdown();
            self->notify(wide(e.what()));
            return 0;
        }
    }
};
// The mutex can appear before the first instance finishes creating its
// controller. Only pass foreground permission to this copy of ImeSolo.
bool reopenPanel(){
    HWND owner=nullptr;
    for(int i=0;i<60&&!owner;++i){
        owner=FindWindowW(className,L"ImeSolo");
        if(!owner)Sleep(25);
    }
    DWORD pid=0;
    if(!owner||!GetWindowThreadProcessId(owner,&pid))return false;
    HANDLE app=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if(!app)return false;
    wchar_t here[MAX_PATH],running[MAX_PATH];
    DWORD n=GetModuleFileNameW(nullptr,here,MAX_PATH),size=MAX_PATH;
    bool same=n&&n<MAX_PATH&&QueryFullProcessImageNameW(app,0,running,&size)&&
        CompareStringOrdinal(here,n,running,size,TRUE)==CSTR_EQUAL;
    CloseHandle(app);
    if(!same)return false;
    AllowSetForegroundWindow(pid);
    DWORD_PTR acknowledged=0;
    return SendMessageTimeoutW(owner,openPanel,0,0,SMTO_ABORTIFHUNG|SMTO_BLOCK,
                               2000,&acknowledged)&&acknowledged==1;
}
// File test mode uses the same in-process decoder as the tray. No microphone,
 // application launch, clipboard, shell interaction, or transcript history.
int decodeFile(const wchar_t* path) {
    SetErrorMode(SEM_FAILCRITICALERRORS | SEM_NOGPFAULTERRORBOX);
    try {
        std::unique_ptr<FILE, decltype(&fclose)> wav(_wfopen(path,L"rb"), fclose);
        if (!wav) return 2;
        // Save an independent output handle before redirecting both the CRT
        // and Win32. The vendor runtime logs during load and process teardown.
        HANDLE output=nullptr;
        if(!DuplicateHandle(GetCurrentProcess(),GetStdHandle(STD_OUTPUT_HANDLE),
           GetCurrentProcess(),&output,0,FALSE,DUPLICATE_SAME_ACCESS))return 3;
        struct Close{HANDLE file;~Close(){CloseHandle(file);}} close{output};
        if(_fileno(stdout)>=0&&_fileno(stderr)>=0&&_dup2(_fileno(stderr),_fileno(stdout)))return 3;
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
    const bool elevatedRestart=args&&argc==2&&!wcscmp(args[1],L"--restart-elevated")&&
        privilege::integrity(GetCurrentProcess())>=SECURITY_MANDATORY_HIGH_RID;
    const bool background=args&&argc==2&&!wcscmp(args[1],L"--background");
    if (args && argc>1 && !elevatedRestart && !background) {
        const int status=argc==3 && !wcscmp(args[1],L"--transcribe") ? decodeFile(args[2]) : 2;
        LocalFree(args);
        return status;
    }
    if (args) LocalFree(args);
    SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    HANDLE lock = CreateMutexW(nullptr, FALSE, L"Local\\ImeSolo-3.0.1756");
    for(int i=0;elevatedRestart&&lock&&GetLastError()==ERROR_ALREADY_EXISTS&&i<100;++i){
        CloseHandle(lock);Sleep(50);
        lock=CreateMutexW(nullptr,FALSE,L"Local\\ImeSolo-3.0.1756");
    }
    if (!lock || GetLastError() == ERROR_ALREADY_EXISTS) {
        if(lock)CloseHandle(lock);
        if(background&&lock)return 0;
        if(!elevatedRestart&&!background&&reopenPanel())return 0;
        MessageBoxW(nullptr,L"无法打开设置。请单击托盘中的 ImeSolo 图标。若要更换版本，请先退出原来的程序。",L"ImeSolo",MB_ICONWARNING);
        return 1;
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
    HWND controller=RegisterClassW(&wc) ?
        CreateWindowExW(WS_EX_TRANSPARENT | WS_EX_LAYERED | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW | WS_EX_TOPMOST, className, L"ImeSolo", WS_POPUP|WS_DISABLED,
                         0, 0, 1, 1, nullptr, nullptr, instance, &app) : nullptr;
    if (!controller) {
        MessageBoxW(nullptr, L"无法创建托盘图标。", L"ImeSolo", MB_ICONERROR);
        return 1;
    }
    if(!background&&!elevatedRestart)PostMessageW(controller,openPanel,0,0);
    MSG msg;
    while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
        TranslateMessage(&msg);
        DispatchMessageW(&msg);
    }
    CloseHandle(lock);
    return 0;
}
