#define IMESOLO_TEST
#include "hotkeys.hpp"
#include "hud.hpp"
#include "delivery.hpp"
#include <cstdio>
#include <cassert>
#include <cstring>
// Host EDIT the way desktop apps do. A top-level EDIT receives window
// management messages intended for its parent and can enter the system menu
// when Alt is released. Track any menu loop and fail instead of hanging.
static bool enteredMenu=false;
static LRESULT CALLBACK document(HWND w,UINT msg,WPARAM a,LPARAM b){
    if(msg==WM_ENTERMENULOOP){
        enteredMenu=true;
        puts("FAIL unexpected menu loop");
        EndMenu();
        return 0;
    }
    return DefWindowProcW(w,msg,a,b);
}
static void pump(int ms){
    auto until=GetTickCount64()+ms; MSG msg{};
    do {
        while(PeekMessageW(&msg,nullptr,0,0,PM_REMOVE)){
            TranslateMessage(&msg);DispatchMessageW(&msg);
        }
        Sleep(10);
    }while(GetTickCount64()<until);
}
static void click(HWND w,int x,int y){
    SendMessageW(w,WM_LBUTTONDOWN,MK_LBUTTON,MAKELPARAM(x,y));
    SendMessageW(w,WM_LBUTTONUP,0,MAKELPARAM(x,y));
}
static void chord(BYTE v){
    for(auto k:{BYTE(VK_CONTROL),BYTE(VK_SHIFT),v})keybd_event(k,0,0,0);
    for(auto k:{v,BYTE(VK_SHIFT),BYTE(VK_CONTROL)})keybd_event(k,0,KEYEVENTF_KEYUP,0);
    pump(150);
}
struct KeyProbe {
    int failed=0;
    void check(bool ok,const char* step){
        printf("%s %s\n",ok?"OK":"FAIL",step);if(!ok)++failed;
    }
    void snapshot(glass::Surface& s, const char* file){
        auto f=fopen(file,"wb");
        if(f&&s.pixels){fprintf(f,"%d %d\n",s.w,s.h);fwrite(s.pixels,4,s.w*s.h,f);fclose(f);}
    }
    int run(){
        glass::Startup startup;
        HWND parent=CreateWindowExW(WS_EX_LAYERED|WS_EX_NOACTIVATE|WS_EX_TOOLWINDOW,L"STATIC",L"Hud",WS_POPUP,
           0,0,1,1,nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
        if(!parent)return 10;
        DeleteFileW(Hotkeys::settingsFile().c_str());
        Hotkeys keys;
        keys.start(parent);
        check(keys.current==VK_F9&&keys.active,"default F9");
        bool free=RegisterHotKey(parent,88,0,VK_F8);
        check(free,"F8 remains free");if(free)UnregisterHotKey(parent,88);
        SetCursorPos(1160,740);
        keys.show();pump(250);
        if(!IsWindow(keys.editor)){puts("NO EDITOR");return 11;}
        check(IsWindowVisible(keys.editor),"visible");
        auto press=[&](int x,int y){click(keys.editor,int(x*keys.scale),int(y*keys.scale));};
        auto panelAction=[&](int x,int y,int expect){
            press(x,y);
            MSG msg{};
            bool sent=PeekMessageW(&msg,parent,Hotkeys::setting,Hotkeys::setting,PM_REMOVE)!=FALSE;
            if(expect<0?sent:(!sent||msg.wParam!=WPARAM(expect))){
                printf("FAIL settings event at %d,%d expected %d\n",x,y,expect);
                ++failed;
            }
        };
        static_assert(Hotkeys::count==7 && Hotkeys::height==449);
        keys.panelState(true,true,true);
        snapshot(keys.surface,"idle.raw");
        panelAction(220,158,-1);
        panelAction(320,158,Hotkeys::toggleVoice);
        keys.panelState(true,true,true,true);
        panelAction(320,158,-1);
        panelAction(220,158,Hotkeys::toggleVoice);
        snapshot(keys.surface,"native.raw");
        panelAction(335,225,Hotkeys::toggleHud);
        panelAction(335,291,Hotkeys::openOriginal);
        panelAction(335,350,Hotkeys::toggleRoute);
        keys.panelState(false,false,false);
        panelAction(320,158,-1);
        panelAction(335,291,-1); // unavailable without the original client
        panelAction(335,350,-1);
        snapshot(keys.surface,"standalone.raw");
        keys.panelState(true,false,true,true);
        panelAction(220,158,Hotkeys::toggleVoice); // allow recovery after uninstall
        panelAction(320,158,-1);
        keys.panelState(true,true,false);
        snapshot(keys.surface,"enhanced.raw");
        keys.panelState(true,true,true);
        printf("PANEL events verified, cumulative failures=%d\n",failed);
        bool occupied=RegisterHotKey(parent,99,MOD_CONTROL|MOD_SHIFT,'Y');
        check(occupied,"reserve Ctrl Shift Y");
        press(285,106);
        check(keys.capture==0,"click capture");
        chord('Y');
        check(keys.current==VK_F9&&keys.bad,"conflict protects F9");
        snapshot(keys.surface,"conflict.raw");
        UnregisterHotKey(parent,99);
        press(285,106);
        chord('W');
        WORD k=MAKEWORD('W',MOD_CONTROL|MOD_SHIFT);
        check(keys.current==k&&keys.label()==L"Ctrl + Shift + W","capture Ctrl Shift W");
        snapshot(keys.surface,"saved.raw");
        press(340,408);
        check(keys.testing&&keys.dispatch(k,MAKELPARAM(HIBYTE(k),LOBYTE(k)))==0&&keys.hit==1,"test without mic");
        press(360,42);pump(100);check(!keys.editing(),"close button");keys.stop();
        Hotkeys restored;
        check(restored.start(parent)&&restored.current==k,"ini reload");
        restored.stop();DeleteFileW(Hotkeys::settingsFile().c_str());
        puts("START document delivery");
        WNDCLASSW wc{};
        wc.lpfnWndProc=document;
        wc.hInstance=GetModuleHandleW(nullptr);
        wc.lpszClassName=L"ImeSolo.TestDocument";
        if(!RegisterClassW(&wc))return 12;
        HWND frame=CreateWindowExW(0,wc.lpszClassName,L"Test document",WS_OVERLAPPEDWINDOW|WS_VISIBLE,
            20,20,550,260,nullptr,nullptr,wc.hInstance,nullptr);
        HWND e=CreateWindowExW(0,L"EDIT",L"",WS_CHILD|WS_VISIBLE|ES_MULTILINE|ES_AUTOVSCROLL,
            0,0,520,200,frame,nullptr,wc.hInstance,nullptr);
        if(!frame||!e)return 13;
        SetForegroundWindow(frame);SetFocus(e);pump(150);
        Hud h;h.hwnd=parent;h.listen(L"F9");h.meter(8);snapshot(h.surface,"hud.raw");
        check(GetForegroundWindow()==frame&&GetFocus()==e,"HUD leaves focus");
        Delivery d;d.begin();d.live.target.native=false;
        // Use the actual dictation chord. A bare Alt release asks Windows
        // to enter menu mode, which is a different user action.
        if(!RegisterHotKey(frame,43,MOD_ALT,VK_F2))return 14;
        keybd_event(VK_LMENU,0,0,0);
        keybd_event(VK_F2,0,0,0);pump(80);
        d.offer(L"今天");d.offer(L"今天开会");
        check((GetAsyncKeyState(VK_MENU)&0x8000)&&d.waiting&&GetWindowTextLengthW(e)==0,"defer while Alt held");
        keybd_event(VK_F2,0,KEYEVENTF_KEYUP,0);
        keybd_event(VK_LMENU,0,KEYEVENTF_KEYUP,0);pump(80);
        UnregisterHotKey(frame,43);
        d.retry();pump(100);d.retry();pump(80);
        wchar_t value[100]{};
        GetWindowTextW(e,value,100);
        check(!d.waiting&&std::wstring(value)==L"今天开会","release Alt delivers once");
        SetFocus(nullptr);pump(50);
        d.offer(L"今天开会。");
        check(d.waiting&&GetWindowTextLengthW(e)==4,"focus loss keeps pending");
        SetFocus(e);pump(50);d.retry();pump(100);
        GetWindowTextW(e,value,100);
        check(!d.waiting&&std::wstring(value)==L"今天开会。","focus back delivers suffix");
        SetWindowTextW(e,L"");
        Live<Caret> live;live.active=true;
        check(live.apply(L"现在")&&live.apply(L"现在去开会")&&live.apply(L"现在去开会。"),"inline append");
        check(live.apply(L"现在去开会！"),"inline correct");
        check(live.apply(std::wstring(12000,L'中'))&&GetWindowTextLengthW(e)==12000,"12000 char Edit");
        printf("LENGTH %d\n",GetWindowTextLengthW(e));
        SendMessageW(e,EM_SETLIMITTEXT,100000,0);
        std::wstring large(66000,L'中');
        for(size_t i=98;i<large.size();i+=100)large.replace(i,2,L"\r\n");
        check(live.apply(large)&&live.apply(large+L"好")&&live.apply(large+L"。"),"66001 char correction");
        SendMessageW(e,EM_SETSEL,0,0);
        check(!live.apply(L"撤回")&&GetWindowTextLengthW(e)==66001,"protect moved caret");
        DestroyWindow(frame);DestroyWindow(parent);
        if(enteredMenu)++failed;
        printf("failures=%d\n",failed);
        return failed;
    }
};
int wmain(){setvbuf(stdout,nullptr,_IONBF,0);SetErrorMode(SEM_FAILCRITICALERRORS|SEM_NOGPFAULTERRORBOX);
    return KeyProbe{}.run();}
