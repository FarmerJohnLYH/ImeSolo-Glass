#pragma once
#include <algorithm>
#include "glass.hpp"
#include "ifly.hpp"
#include "local_icons.hpp"
#include "native_mic.hpp"
#include <atomic>
#include <imm.h>
#include <shellapi.h>

// A single click target attached to the vendor's actual floating language bar.
// The native window retains its position, messages, button order and settings.
class StatusOrb {
    using State=status::State;
    HWND button{},bar{};
    DWORD pid{};
    HWND controller{};
    bool over=false,english=false;
    // Keep the snapshot separate from the live icon and from the tray state.
    struct Session {
        HWND window{},focus{},toolbar{};
        DWORD thread{},process{};
        int mode{};
        bool confirm=false,watchInput=false;
        DWORD injectedAt=0;
        bool same(HWND target)const{
            if(!mode||!focus||!window||toolbar!=target||window!=GetForegroundWindow())return false;
            GUITHREADINFO g{};g.cbSize=sizeof g;DWORD id=0;
            return GetWindowThreadProcessId(window,&id)==thread&&id==process&&
                GetGUIThreadInfo(thread,&g)&&g.hwndFocus==focus&&!g.hwndMenuOwner;
        }
    } before, pending;
    ULONGLONG settingsUntil=0,restoreUntil=0,settleUntil=0;
    State state=State::Idle,local=State::Idle;
    int corrections=0,retries=0;
    HWND settingsWindow{},voice{};
    DWORD voicePid{};
    PTP_WORK audioCheck{};
    std::atomic<bool> querying{false};
    std::atomic<DWORD> activeMic{0};
    static void CALLBACK queryMic(PTP_CALLBACK_INSTANCE,void* context,PTP_WORK){
        auto self=static_cast<StatusOrb*>(context);
        try{
            auto found=native_mic::observe(ifly::folder());
            self->activeMic=found.active()?found.pid:0;
        }catch(...){self->activeMic=0;}
        self->querying=false;
    }
    bool nativeSpeech(){
        // Only accept a visible stock speech panel owned by the installed binary.
        DWORD p=0;
        if(!voice||!GetWindowThreadProcessId(voice,&p)||p!=voicePid){
            auto w=FindWindowW(L"BaseGui",L"语音悬浮窗");
            if(!w||!vendor(w,L"iFlyVoice.exe")){voice=nullptr;return false;}
            voice=w;GetWindowThreadProcessId(voice,&voicePid);
        }
        if(!IsWindowVisible(voice)||IsIconic(voice)){activeMic=0;return false;}
        if(!audioCheck)audioCheck=CreateThreadpoolWork(queryMic,this,nullptr);
        if(audioCheck&&!querying.exchange(true))SubmitThreadpoolWork(audioCheck);
        return activeMic==voicePid||activeMic==pid;
    }
    glass::Surface layer;
    POINT pos{};float scale=1;
    int last=0,level=0;
    static bool vendor(HWND w,const wchar_t* exe){
        DWORD p=0;GetWindowThreadProcessId(w,&p);
        HANDLE process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,p);
        if(!process)return false;
        wchar_t name[MAX_PATH];DWORD len=MAX_PATH;
        bool ok=QueryFullProcessImageNameW(process,0,name,&len)!=0;
        CloseHandle(process);
        if(!ok)return false;
        auto home=ifly::folder();
        return !home.empty()&&!_wcsicmp(name,(home+exe).c_str());
    }
    bool ok()const{
        DWORD p=0;
        return bar&&GetWindowThreadProcessId(bar,&p)&&p==pid;
    }
    struct Clip {
        HWND window{};
        DWORD owner{};
        HRGN saved{};
        void release(){
            if(!window)return;
            DWORD p=0;
            if(!GetWindowThreadProcessId(window,&p)||p!=owner||!SetWindowRgn(window,saved,TRUE)){
                if(saved)DeleteObject(saved);
            }
            window=nullptr;saved=nullptr;
        }
        bool apply(HWND w,DWORD expected){
            if(w!=window)release();
            if(!w)return true;
            RECT box{};
            if(window&&GetWindowRgnBox(w,&box)==NULLREGION)return true;
            DWORD p=0;
            if(!GetWindowThreadProcessId(w,&p)||p!=expected)return false;
            HRGN prior=CreateRectRgn(0,0,1,1);
            if(!prior)return false;
            if(GetWindowRgn(w,prior)<=NULLREGION){DeleteObject(prior);prior=nullptr;}
            HRGN empty=CreateRectRgn(0,0,0,0);
            if(!empty||!SetWindowRgn(w,empty,TRUE)){
                if(empty)DeleteObject(empty);
                if(prior)DeleteObject(prior);
                return false;
            }
            if(saved)DeleteObject(saved);
            saved=prior;window=w;owner=expected;return true;
        }
    } mainClip,artClip;
    // The transparent skin uses a separate untitled top-level surface exactly
    // covering StatusView. Leave candidates, tooltips and other processes alone.
    HWND artwork(const RECT& target){
        auto matches=[&](HWND w){
            RECT r{};DWORD p=0;
            return w&&w!=bar&&GetWindowThreadProcessId(w,&p)&&p==pid&&
                (w==artClip.window||IsWindowVisible(w))&&GetWindowRect(w,&r)&&EqualRect(&r,&target)&&
                !GetWindowTextLengthW(w);
        };
        if(matches(artClip.window))return artClip.window;
        HWND w=nullptr;
        while((w=FindWindowExW(nullptr,w,L"BaseGui",nullptr)))if(matches(w))return w;
        return nullptr;
    }
    bool fold(const RECT& r){
        if(mainClip.apply(bar,pid)&&artClip.apply(artwork(r),pid))return true;
        restore();return false;
    }
    void restore(){
        artClip.release();mainClip.release();
    }
    void hide(){
        if(IsWindowVisible(button))SetWindowPos(button,nullptr,0,0,0,0,
            SWP_HIDEWINDOW|SWP_NOMOVE|SWP_NOSIZE|SWP_NOZORDER|SWP_NOACTIVATE);
        last=0;over=false;
    }
    bool stockMicrophone(){
        if(!ok()||!IsWindowVisible(bar))return false;
        RECT rc{};if(!GetClientRect(bar,&rc)||!rc.bottom)return false;
        int h=rc.bottom;
        // Address only the verified vendor toolbar. Do not move the mouse or
        // inject Shift into the foreground application to change its IME.
        LPARAM pt=MAKELPARAM(MulDiv(h,34,10),h/2);
        PostMessageW(bar,WM_MOUSEMOVE,0,pt);
        bool sent=PostMessageW(bar,WM_LBUTTONDOWN,MK_LBUTTON,pt)!=FALSE;
        bool up=PostMessageW(bar,WM_LBUTTONUP,0,pt)!=FALSE;
        PostMessageW(bar,WM_MOUSELEAVE,0,0);
        return sent&&up;
    }
    void snapshot(){
        KillTimer(button,2);restoreUntil=settleUntil=0;pending={};before={};
        before.window=GetForegroundWindow();
        before.thread=GetWindowThreadProcessId(before.window,&before.process);
        GUITHREADINFO g{};g.cbSize=sizeof g;
        if(before.thread&&GetGUIThreadInfo(before.thread,&g))before.focus=g.hwndFocus;
        before.toolbar=bar;
        before.mode=readMode(before.window);
    }
    void toggle(){
        if(state!=State::Idle||!ok())return;
        snapshot();
        if(!before.same(bar)){before={};return;}
        // Route a deliberate click through the same verified input context.
        // Do not activate an external toolbar or assume the click succeeded.
        pending=before;
        pending.mode=3-before.mode;
        restoreUntil=GetTickCount64()+700;
        restoreLanguage();
    }
    int readMode(HWND fg)const{
        if(!fg||fg==bar||fg==button||fg==controller)return 0;
        HWND im=ImmGetDefaultIMEWnd(fg);if(!im)return 0;
        DWORD_PTR open=0;
        // 3.0.1756 reports 2 for Chinese, 1 for English. The conversion-mode
        // flag alone is identical in both modes. Never toggle on a timeout.
        if(SendMessageTimeoutW(im,WM_IME_CONTROL,5,0,SMTO_ABORTIFHUNG|SMTO_BLOCK,25,&open)
            &&(open==1||open==2))return int(open);
        return 0;
    }
    void scheduleModeCheck(DWORD ms){
        settleUntil=GetTickCount64()+ms;
        SetTimer(button,2,ms,nullptr);
    }
    void restoreLanguage(){
        if(!restoreUntil)return;
        auto now=GetTickCount64();
        if(now>=restoreUntil||!pending.same(bar)){
            pending={};restoreUntil=0;return;
        }
        // The TSF state may still match at key-down and then change when
        // Escape/Alt is released. Sample the settled state in the timer.
        if(now<settleUntil)return;
        KillTimer(button,2);
        // The input context can ignore a mode change while processing Esc.
        // Never retry across a real keystroke, a pointer move or a change
        // of target. Both key events are always submitted as one batch.
        LASTINPUTINFO input{sizeof input,0};
        if(pending.watchInput&&(!GetLastInputInfo(&input)||input.dwTime!=pending.injectedAt)){
            pending={};restoreUntil=0;return;
        }
        for(int key=1;key<255;++key)if(GetAsyncKeyState(key)&0x8000)return;
        int current=readMode(pending.window);
        if(!current)return;
        if(pending.watchInput&&(!GetLastInputInfo(&input)||input.dwTime!=pending.injectedAt)){
            pending={};restoreUntil=0;return;
        }
        if(current!=pending.mode&&pending.same(bar)){
            if(pending.confirm)SetPropW(button,L"ImeSolo.ModeRetries",HANDLE(INT_PTR(++retries)));
            else SetPropW(button,L"ImeSolo.ModeCorrections",HANDLE(INT_PTR(++corrections)));
            // A toolbar click activates iFlyInput. IMC_SETOPENSTATUS changes
            // the reported flag without changing how iFlyIME handles typing.
            // Chromium can defer the modifier transition until the next
            // actual key, resetting the language on Esc or the first packet.
            // Finish that sequence now with the existing non-text Alt mask.
            // Native controls expect a standard standalone Shift scan pair.
            wchar_t cls[64]{};
            if(!GetClassNameW(pending.window,cls,64))return;
            bool chromium=_wcsnicmp(cls,L"Chrome_WidgetWin_",17)==0;
            INPUT keys[4]{};
            for(auto& k:keys)k.type=INPUT_KEYBOARD;
            keys[0].ki.wScan=keys[1].ki.wScan=MapVirtualKeyW(VK_LSHIFT,MAPVK_VK_TO_VSC);
            if(chromium){
                keys[0].ki.wVk=keys[1].ki.wVk=VK_SHIFT;
                keys[2].ki.wVk=keys[3].ki.wVk=0xe8;
            }else keys[0].ki.dwFlags=keys[1].ki.dwFlags=KEYEVENTF_SCANCODE;
            keys[1].ki.dwFlags|=KEYEVENTF_KEYUP;
            keys[3].ki.dwFlags=KEYEVENTF_KEYUP;
            UINT count=chromium?4:2;
            UINT sent=SendInput(count,keys,sizeof(INPUT));
            if(sent%2)SendInput(1,&keys[sent],sizeof(INPUT));
            if(sent==count&&!pending.confirm&&GetLastInputInfo(&input)){
                pending.confirm=pending.watchInput=true;
                pending.injectedAt=input.dwTime;
                scheduleModeCheck(110);
                return;
            }
        }
        pending={};restoreUntil=0;
    }
    void language(State next){
        if(state==State::Idle&&next!=State::Idle){
            snapshot();
            if(before.mode)english=before.mode==1;
            SetPropW(button,L"ImeSolo.StartMode",HANDLE(INT_PTR(before.mode)));
        }else if(state!=State::Idle&&next==State::Idle){
            if(before.same(bar)){
                pending=before;
                english=before.mode==1;
                auto now=GetTickCount64();
                restoreUntil=now+850;
                scheduleModeCheck(192);
            }else{
                pending=before={};restoreUntil=0;
            }
        }
        state=next;
        // SendInput is queued. Rereading immediately can return the pre-Shift
        // flag and flash the wrong glyph until the next WM_TIMER.
        if(restoreUntil)restoreLanguage();
        else if(state==State::Idle){
            int mode=readMode(GetForegroundWindow());
            if(mode)english=mode==1;
        }
    }
    void paint(glass::Canvas& c){
        const bool live=state==State::Recording, busy=state==State::Transcribing;
        const bool tint=glass::transparency();
        const auto ink=0xff102b3b;
        c.fade(.45f,.45f,23.1f,23.1f,11.55f,live?0xff18b69e:tint?0xf8ffffff:0xffffffff,
            live?0xff006c63:over?0xffb3f3eb:tint?0xe1d2ebf3:0xffddf3fa,73);
        c.box(.5f,.5f,23,23,11.5f,0,0x9e6f9fae,.9f);
        c.box(1.23f,1.23f,21.54f,21.54f,10.75f,0,live?0x55ffffff:0xd0ffffff,.9f);
        if(live){
            int heights[]={3,6,9,5,3};
            for(int i=0;i<5;i++){
                float x=6.1f+i*2.95f;
                float a=heights[i]*(.43f+level*.026f);
                c.line(x,12-a,x,12+a,0xffffffff,1.95f);
            }
        }else if(busy){
            for(int i=0;i<3;i++)c.box(5.5f+i*5.2f,10.6f,2.8f,2.8f,1.4f,0xff006e63);
        }else if(!english){
            c.box(6.5f,8,11,6.7f,.5f,0,ink,1.55f);
            c.line(12,5.6f,12,18.4f,ink,1.58f);
        }else c.text(L"英",0,-.6f,24,24,13.6f,ink,true,1);
    }
    void redraw(){
        int v=state==State::Recording?2:state==State::Transcribing?3:1;
        int id=v*1000+(over?100:0)+(english?50:0)+level;
        if(id==last)return;
        if(!layer.draw(button,pos,24,24,scale,[&](auto& c){paint(c);})){restore();hide();return;}
        last=id;
        SetPropW(button,L"ImeSolo.OrbLang",HANDLE(INT_PTR(english?2:1)));
        SetPropW(button,L"ImeSolo.OrbState",HANDLE(INT_PTR(v)));
    }
    void tick(){
        if(!button)return;
        if(!ok()){
            restore();bar=FindWindowW(L"BaseGui",L"StatusView");
            if(!bar||!vendor(bar,L"iFlyInput.exe")){bar=nullptr;hide();return;}
            GetWindowThreadProcessId(bar,&pid);
            before={};state=State::Idle;
        }
        // Keep the compact surface visible while the settings page is
        // foreground and while the input context is being recreated on close.
        // Only track a settings window opened through this button.
        if(settingsUntil){
            HWND fg=GetForegroundWindow();
            auto now=GetTickCount64();
            if(fg&&((fg==settingsWindow&&IsWindow(fg))||
                (fg!=settingsWindow&&vendor(fg,L"iFlyIMEConfig.exe")))){
                settingsWindow=fg;
                settingsUntil=now+1500;
            }else if(now>=settingsUntil){
                settingsUntil=0;settingsWindow=nullptr;
            }
        }
        RECT r{};
        if(!IsWindowVisible(bar)||!GetWindowRect(bar,&r)||r.right<=r.left||r.bottom<=r.top){
            // The stock app hides and shows both windows when opening its
            // settings. Keep their regions empty across that transition.
            if(settingsUntil&&state==State::Idle)return;
            before={};state=State::Idle;hide();return;
        }
        language(local!=State::Idle?local:nativeSpeech()?State::Recording:State::Idle);
        auto dpi=GetDpiForWindow(bar);
        if(!dpi)dpi=96;
        int size=MulDiv(24,dpi,96);
        RECT w=glass::work(bar);
        POINT dest{std::clamp(r.right-size,w.left,w.right-size),
                   std::clamp(r.bottom-size,w.top,w.bottom-size)};
        if(dest.x!=pos.x||dest.y!=pos.y||scale!=dpi/96.f){
            pos=dest;scale=dpi/96.f;last=0;
        }
        if(!fold(r)){hide();return;}
        redraw();
        if(last&&(!IsWindowVisible(button)||WindowFromPoint({pos.x+size/2,pos.y+size/2})==bar)){
            if(!SetWindowPos(button,HWND_TOPMOST,pos.x,pos.y,size,size,SWP_SHOWWINDOW|SWP_NOACTIVATE)){
                restore();hide();
            }
        }
    }
    static LRESULT CALLBACK proc(HWND w,UINT m,WPARAM wp,LPARAM lp){
        auto self=reinterpret_cast<StatusOrb*>(GetWindowLongPtrW(w,GWLP_USERDATA));
        if(m==WM_NCCREATE){
            self=static_cast<StatusOrb*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            SetWindowLongPtrW(w,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(self));
        }
        if(self)try{
            switch(m){
            case WM_MOUSEACTIVATE:return MA_NOACTIVATE;
            case WM_TIMER:
                if(wp==2)KillTimer(w,2);
                self->tick();return 0;
            case WM_LBUTTONUP:self->toggle();return 0;
            case WM_RBUTTONUP:
                if(self->state==State::Idle){
                    self->settingsUntil=GetTickCount64()+2500;
                    PostMessageW(self->controller,openSettings,0,0);
                }
                return 0;
            case WM_MOUSEMOVE:
                if(!self->over){
                    TRACKMOUSEEVENT tm{sizeof tm,TME_LEAVE,w,0};
                    TrackMouseEvent(&tm);self->over=true;self->redraw();
                }
                return 0;
            case WM_MOUSELEAVE:
                self->over=false;if(IsWindowVisible(w))self->redraw();
                return 0;
            case WM_ENDSESSION:if(wp)self->restore();return 0;
            case WM_DESTROY:
                KillTimer(w,1);KillTimer(w,2);self->restore();
                RemovePropW(w,L"ImeSolo.ModeRetries");RemovePropW(w,L"ImeSolo.StartMode");RemovePropW(w,L"ImeSolo.ModeCorrections");
                RemovePropW(w,L"ImeSolo.OrbLang");RemovePropW(w,L"ImeSolo.OrbState");
                self->button=nullptr;return 0;
            }
        }catch(...){self->restore();self->hide();return 0;}
        return DefWindowProcW(w,m,wp,lp);
    }
public:
    static constexpr UINT openSettings=WM_APP+132;
    bool stockVoice(){return state==State::Idle&&stockMicrophone();}
    void start(HWND host){
        controller=host;
        WNDCLASSW c{}; c.lpfnWndProc=proc;c.hInstance=GetModuleHandleW(nullptr);
        c.hCursor=LoadCursorW(nullptr,IDC_HAND);c.lpszClassName=L"ImeSolo.Orb";
        if(!RegisterClassW(&c))return;
        button=CreateWindowExW(WS_EX_LAYERED|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW|WS_EX_TOPMOST,
                 c.lpszClassName,L"ImeSolo",WS_POPUP,0,0,1,1,nullptr,nullptr,c.hInstance,this);
        if(button&&SetTimer(button,1,200,nullptr))tick();
    }
    // Electron can defer an IME change until the next Unicode packet.
    // Skip this unless the process has switched modes before and the
    // original target is still active with the expected mode.
    bool watchWrite() const{
        return button && corrections && state==State::Recording && !restoreUntil &&
            before.same(bar) && readMode(before.window)==before.mode;
    }
    void afterWrite(){
        LASTINPUTINFO input{sizeof input,0};
        if(!GetLastInputInfo(&input)||!before.same(bar))return;
        pending=before;
        pending.injectedAt=input.dwTime;
        pending.watchInput=true;
        restoreUntil=GetTickCount64()+275;
        scheduleModeCheck(55);
    }
    void setState(State next){
        if(local==next)return;
        local=next;level=0;tick();
    }
    void meter(int value){
        if(!button||!IsWindowVisible(button)||state!=State::Recording)return;
        level=std::clamp(value,0,10);redraw();
    }
    void close(){
        if(button)DestroyWindow(button);
        if(audioCheck){
            WaitForThreadpoolWorkCallbacks(audioCheck,TRUE);
            CloseThreadpoolWork(audioCheck);audioCheck=nullptr;
        }
    }
    ~StatusOrb(){close();}
};
