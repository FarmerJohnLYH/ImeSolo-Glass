#pragma once
#include <algorithm>
#include "glass.hpp"
#include "ifly.hpp"
#include "local_icons.hpp"
#include "native_mic.hpp"
#include <atomic>
#include <imm.h>
#ifndef IMC_GETCONVERSIONMODE
#define IMC_GETCONVERSIONMODE 0x0001
#endif
#include <shellapi.h>

// A single click target attached to the vendor's actual floating language bar.
// The native window retains its position, messages, button order and settings.
class StatusOrb {
    using State=status::State;
    HWND button{},bar{};
    DWORD pid{};
    bool expanded=false,over=false,english=false;
    ULONGLONG dismiss=0;
    State state=State::Idle,local=State::Idle;
    HWND voice{};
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
                IsWindowVisible(w)&&GetWindowRect(w,&r)&&EqualRect(&r,&target)&&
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
    void expand(){
        if(!ok()||!IsWindowVisible(bar)||state!=State::Idle)return;
        hide();restore();expanded=true;dismiss=GetTickCount64()+1200;
    }
    void toggle(){
        if(!ok()||!IsWindowVisible(bar)||state!=State::Idle)return;
        RECT rc{};if(!GetClientRect(bar,&rc))return;
        int h=rc.bottom;
        // StatusWnd.xml uses the first tool after the vendor logo for 中/英.
        LPARAM pt=MAKELPARAM(MulDiv(h,16,10),h/2);
        PostMessageW(bar,WM_MOUSEMOVE,0,pt);
        PostMessageW(bar,WM_LBUTTONDOWN,MK_LBUTTON,pt);
        PostMessageW(bar,WM_LBUTTONUP,0,pt);
        PostMessageW(bar,WM_MOUSELEAVE,0,0);
        english=!english;
        redraw();
    }
    void language(){
        HWND fg=GetForegroundWindow();if(!fg||fg==bar||fg==button)return;
        HWND im=ImmGetDefaultIMEWnd(fg);if(!im)return;
        DWORD_PTR open=0,mode=0;
        constexpr WPARAM getOpen=0x0005; // IMC_GETOPENSTATUS
        if(SendMessageTimeoutW(im,WM_IME_CONTROL,getOpen,0,SMTO_ABORTIFHUNG|SMTO_BLOCK,25,&open)&&open<=2){
            // iFly 3.0.1756 returns 2 for 中 and 1 for 英 on its TSF profile.
            english=open!=2;return;
        }
        if(SendMessageTimeoutW(im,WM_IME_CONTROL,IMC_GETCONVERSIONMODE,0,
                              SMTO_ABORTIFHUNG|SMTO_BLOCK,25,&mode)&&mode!=DWORD_PTR(-1)){
            english=(mode&IME_CMODE_NATIVE)==0;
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
            expanded=false;
        }
        RECT r{};
        if(!IsWindowVisible(bar)||!GetWindowRect(bar,&r)||r.right<=r.left||r.bottom<=r.top){
            expanded=false;hide();restore();return;
        }
        state=local!=State::Idle?local:nativeSpeech()?State::Recording:State::Idle;
        if(expanded){
            if(state==State::Idle){
                POINT p{};GetCursorPos(&p);
                auto now=GetTickCount64();
                if(PtInRect(&r,p))dismiss=now+1200;
                if(now<dismiss)return;
            }
            expanded=false;
        }
        if(state==State::Idle)language();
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
            case WM_TIMER:self->tick();return 0;
            case WM_LBUTTONUP:self->toggle();return 0;
            case WM_RBUTTONUP:self->expand();return 0;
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
                KillTimer(w,1);self->restore();
                RemovePropW(w,L"ImeSolo.OrbLang");RemovePropW(w,L"ImeSolo.OrbState");
                self->button=nullptr;return 0;
            }
        }catch(...){self->restore();self->hide();return 0;}
        return DefWindowProcW(w,m,wp,lp);
    }
public:
    void start(){
        WNDCLASSW c{}; c.lpfnWndProc=proc;c.hInstance=GetModuleHandleW(nullptr);
        c.hCursor=LoadCursorW(nullptr,IDC_HAND);c.lpszClassName=L"ImeSolo.Orb";
        if(!RegisterClassW(&c))return;
        button=CreateWindowExW(WS_EX_LAYERED|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW|WS_EX_TOPMOST,
                 c.lpszClassName,L"ImeSolo",WS_POPUP,0,0,1,1,nullptr,nullptr,c.hInstance,this);
        if(button&&SetTimer(button,1,200,nullptr))tick();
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
