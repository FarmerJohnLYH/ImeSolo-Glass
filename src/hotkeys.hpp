#pragma once
#include "settings_panel.hpp"
#include <iterator>
#include <windowsx.h>
#include <string>

// A successful registration is retained, not released and re-acquired after
// the check. Existing bindings remain live until the ini write succeeds.
class Hotkeys {
public:
    static constexpr UINT setting=WM_APP+69;
    enum Action : int {toggleHud=3,openOriginal,toggleRoute,toggleVoice};
private:
    using Str=std::wstring;
    static constexpr UINT candidate=WM_APP+68,closeOnBlur=WM_APP+70;
    static constexpr int primary=0,test=1,closeButton=2;
    static constexpr int width=404,height=449,count=toggleVoice+1;
    static constexpr int voiceLeft=178,voiceWidth=94;
    bool hudOn=true,hasOriginal=false,direct=true,nativeVoice=false;
    WORD current=VK_F9;
    bool active=false,testing=false,bad=false;
    HWND owner{},editor{};
    Str path,message;
    float scale=1;
    bool clear=true;
    glass::Surface surface;
    int capture=-1,hot=-1,down=-1,focus=-1,hit=-1;
    WORD armed=0;
    HHOOK captureHook{};
    static inline Hotkeys* recording=nullptr;
    static inline constexpr RECT zones[count]{
        {23,73,381,131},{274,388,378,428},{339,21,381,62},
        {23,197,381,252},{23,264,381,318},{23,318,381,383},
        {voiceLeft,137,voiceLeft+2*voiceWidth,180}
    };
    bool enabled(int id)const{
        if(id==test)return active;
        if(id==toggleVoice)return hasOriginal||nativeVoice;
        return (id!=toggleRoute&&id!=openOriginal)||hasOriginal;
    }
    static std::wstring settingsFile(){
        wchar_t exe[MAX_PATH]{};
        auto n=GetModuleFileNameW(nullptr,exe,MAX_PATH);
        if(!n||n>=MAX_PATH)return {};
        Str dir(exe,n);dir.resize(dir.find_last_of(L"\\/")+1);
#ifdef IMESOLO_TEST
        return dir+L"ImeSolo-window-test.ini";
#else
        return dir+L"ImeSolo.ini";
#endif
    }
    static bool modifier(int v){
        return v==VK_SHIFT||v==VK_CONTROL||v==VK_MENU||v==VK_LWIN||v==VK_RWIN||
          (v>=VK_LSHIFT&&v<=VK_RMENU);
    }
    static bool allowed(WORD k){
        int v=LOBYTE(k);
        return v>=8&&v<255&&v!=VK_F12&&v!=VK_PACKET&&v!=VK_PROCESSKEY&&!modifier(v)&&
            !(HIBYTE(k)&~15)&&k!=VK_ESCAPE;
    }
    static BYTE held(){
        BYTE m=0;
        if(GetAsyncKeyState(VK_CONTROL)&0x8000)m|=MOD_CONTROL;
        if(GetAsyncKeyState(VK_SHIFT)&0x8000)m|=MOD_SHIFT;
        if(GetAsyncKeyState(VK_MENU)&0x8000)m|=MOD_ALT;
        if((GetAsyncKeyState(VK_LWIN)|GetAsyncKeyState(VK_RWIN))&0x8000)m|=MOD_WIN;
        return m;
    }
    static Str name(WORD k){
        Str s;
        if(HIBYTE(k)&MOD_CONTROL)s+=L"Ctrl + ";
        if(HIBYTE(k)&MOD_SHIFT)s+=L"Shift + ";
        if(HIBYTE(k)&MOD_ALT)s+=L"Alt + ";
        if(HIBYTE(k)&MOD_WIN)s+=L"Win + ";
        int v=LOBYTE(k);
        if(!v)return s.empty()?L"请按键":s.substr(0,s.size()-3);
        if(v>=VK_F1&&v<=VK_F24)return s+L"F"+std::to_wstring(v-VK_F1+1);
        if((v>='A'&&v<='Z')||(v>='0'&&v<='9'))return s+wchar_t(v);
        if(v>=VK_NUMPAD0&&v<=VK_NUMPAD9)return s+L"Num "+std::to_wstring(v-VK_NUMPAD0);
        switch(v){
            case VK_ESCAPE:return s+L"Esc";
            case VK_SPACE:return s+L"Space";
            case VK_RETURN:return s+L"Enter";
            case VK_DELETE:return s+L"Delete";
            case VK_INSERT:return s+L"Insert";
            case VK_BACK:return s+L"Backspace";
            case VK_PRIOR:return s+L"Page Up";
            case VK_NEXT:return s+L"Page Down";
            case VK_LEFT:return s+L"←";
            case VK_RIGHT:return s+L"→";
            case VK_UP:return s+L"↑";
            case VK_DOWN:return s+L"↓";
        }
        wchar_t buf[48]{};
        auto scan=MapVirtualKeyW(v,MAPVK_VK_TO_VSC_EX);
        if(GetKeyNameTextW(LONG((scan&255)<<16)|((scan&0xff00)?1<<24:0),buf,48)>0)return s+buf;
        swprintf(buf,48,L"VK %02X",v);
        return s+buf;
    }
    bool bind(WORD k){
        return RegisterHotKey(owner,k,MOD_NOREPEAT|HIBYTE(k),LOBYTE(k))!=0;
    }
    void note(Str s,bool error=false){
        message=std::move(s);bad=error;draw();
    }
    void status(){
        if(!active)note(L"无法全局注册，请重新设置",true);
        else note(L"无冲突 · 点击键帽修改");
    }
    void commit(WORD k){
        bool reuse=active&&current==k;
        if(!reuse&&!bind(k)){
            auto e=GetLastError();
            note(name(k)+(e==ERROR_HOTKEY_ALREADY_REGISTERED?
                L" 已被占用，原键不变":L" 无法全局注册"),true);
            return;
        }
        if(path.empty()||!WritePrivateProfileStringW(L"Keys",L"Shortcut",std::to_wstring(k).c_str(),path.c_str())){
            if(!reuse)UnregisterHotKey(owner,k);
            note(L"无法保存，请检查目录权限",true);
            return;
        }
        if(active&&!reuse)UnregisterHotKey(owner,current);
        active=true;current=k;
        PostMessageW(owner,changed,0,0);
        note(HIBYTE(k)==0&&LOBYTE(k)<VK_F1?L"已生效 · 此单键将用于听写":L"已生效 · 无冲突");
    }
    void disarm(){
        if(captureHook)UnhookWindowsHookEx(captureHook);
        captureHook=nullptr;
        if(recording==this)recording=nullptr;
        if(editor)KillTimer(editor,8);
        capture=-1;armed=0;
    }
    // Installed only while a visible keycap has focus, to catch an occupied
    // chord before another app acts on it. Only the first chord is consumed.
    static LRESULT CALLBACK keyProc(int code,WPARAM wp,LPARAM lp){
        auto p=recording;
        if(code==HC_ACTION&&p&&p->capture>=0&&GetForegroundWindow()==p->editor&&
           (wp==WM_KEYDOWN||wp==WM_SYSKEYDOWN)){
            auto vk=reinterpret_cast<KBDLLHOOKSTRUCT*>(lp)->vkCode;
            if(!modifier(vk)&&vk<255){
                if(!p->armed){
                    p->armed=MAKEWORD(vk,held());
                    PostMessageW(p->editor,candidate,p->armed,0);
                }
                return 1;
            }
        }
        return CallNextHookEx(nullptr,code,wp,lp);
    }
    void accept(WORD k){
        if(capture<0)return;
        disarm();
        if(k==VK_ESCAPE){status();return;}
        if(k==MAKEWORD(VK_F4,MOD_ALT)){DestroyWindow(editor);return;}
        if(LOBYTE(k)==VK_F12){note(L"F12 是系统保留键，请换一个",true);return;}
        if(!allowed(k)){note(L"此按键无法作为全局快捷键",true);return;}
        commit(k);
    }
    void action(int id){
        if(!enabled(id)){draw();return;}
        if(id==closeButton){DestroyWindow(editor);return;}
        disarm();hit=-1;
        if(id==test){
            if(!active){status();return;}
            testing=!testing;
            if(testing)note(L"按下快捷键测试，不会录音");
            else status();
            return;
        }
        testing=false;
        if(id>=toggleHud&&id<count){
            status();
            PostMessageW(owner,setting,id,0);
            return;
        }
        if(id==primary){
            capture=0;recording=this;
            captureHook=SetWindowsHookExW(WH_KEYBOARD_LL,keyProc,GetModuleHandleW(nullptr),0);
            if(!captureHook){disarm();note(L"无法捕获按键，请检查权限",true);return;}
            SetTimer(editor,8,15000,nullptr);
            note(L"按下新快捷键，Esc 取消");
        }
    }
    int at(LPARAM lp)const{
        POINT p{LONG(GET_X_LPARAM(lp)/scale),LONG(GET_Y_LPARAM(lp)/scale)};
        for(int i=0;i<count;i++)if(enabled(i)&&PtInRect(zones+i,p)){
            if(i==toggleVoice && (p.x>=voiceLeft+voiceWidth)==nativeVoice)return -1;
            return i;
        }
        return -1;
    }
    void draw(){
        if(!editor)return;
        RECT r{};GetWindowRect(editor,&r);
        surface.draw(editor,{r.left,r.top},width,height,scale,[&](glass::Canvas& c){paint(c);});
    }
    void paint(glass::Canvas& c){
        namespace ui=settings_ui;
        auto hover=[&](int id){
            if(!enabled(id)||(hot!=id&&focus!=id))return;
            const auto& z=zones[id];
            c.box(z.left+3,z.top+2,z.right-z.left-6,z.bottom-z.top-4,12,
                id==down?0xb3d3efef:0x7affffff,id==focus?ui::accent:0,1.5f);
        };
        ui::shell(c,clear,height);
        hover(closeButton);
        c.line(353,35,366,48,ui::text,1.6f);c.line(353,48,366,35,ui::text,1.6f);

        ui::card(c,73,112,131);
        hover(primary);ui::keyboard(c,103);
        bool editing=capture>=0;
        auto key=editing?name(MAKEWORD(0,held())):name(current);
        if(key.size()>18)key.erase(std::remove(key.begin(),key.end(),L' '),key.end());
        bool longKey=key.size()>20;
        int kw=std::clamp(int(key.size())*9+28,88,longKey?198:153);
        int x=329-kw;
        bool glow=editing||focus==primary||hot==primary;
        c.text(longKey?L"按键":L"听写快捷键",82,80,x-83,46,longKey?13:16,ui::text,true);
        c.box(x-1,89,kw+2,32,10,0x29325376);
        c.fade(x,87,kw,31,9,0xffffffff,glow?0xffd5f7f0:0xffdeebf8,75);
        c.box(x,87,kw,31,9,0,glow?ui::highlight:0xa8ffffff,1.4f);
        c.text(key,x+2,86,kw-4,32,
            key.size()<=8?17:key.size()<=17?15:key.size()<=26?12:10,
            editing?ui::accent:ui::text,true,1);
        ui::pencil(c,103,glow?ui::accent:ui::text);
        ui::chip(c,158);
        c.text(L"听写引擎",82,135,94,25,16,ui::text,true);
        c.text(hasOriginal?L"原版可能联网":L"原版未安装",82,159,94,21,12.5f,ui::muted);
        bool voiceGlow=hot==toggleVoice||focus==toggleVoice;
        c.box(voiceLeft,140,2*voiceWidth,36,11,0x163d6372,voiceGlow?ui::accent:0x78ffffff,1.3f);
        int selected=voiceLeft+(nativeVoice?voiceWidth:0);
        c.fade(selected+2,142,voiceWidth-4,32,9,0xffffffff,0xffe6f9f6);
        c.text(L"本地离线",voiceLeft,140,voiceWidth,36,14,nativeVoice?ui::muted:ui::accent,!nativeVoice,1);
        c.text(L"讯飞原版",voiceLeft+voiceWidth,140,voiceWidth,36,14,
            !hasOriginal?ui::disabled:nativeVoice?ui::accent:ui::muted,nativeVoice,1);

        ui::card(c,197,55);
        hover(toggleHud);
        ui::windowIcon(c,225);
        c.text(L"听写浮窗",82,202,148,46,16,ui::text,true);
        ui::toggle(c,225,hudOn,true,down==toggleHud);

        ui::card(c,264,119,318);
        hover(openOriginal);hover(toggleRoute);
        auto native=hasOriginal?ui::text:ui::disabled;
        ui::gear(c,291,native);
        c.text(L"原版设置",82,268,181,46,16,native,true);
        ui::external(c,291,native);
        c.text(L"右键直接打开原版设置",42,324,260,27,15.5f,native,true);
        c.text(hasOriginal?L"从托盘菜单返回增强设置":L"未检测到讯飞输入法",42,349,270,26,13.5f,ui::muted);
        ui::toggle(c,350,hasOriginal&&direct,hasOriginal,down==toggleRoute);

        hover(test);
        auto color=bad?0xffac3c30:ui::accent;
        if(bad){
            c.box(33,401,15,15,7.5f,0,color,1.4f);
            c.line(40.5f,404,40.5f,409,color);
            c.box(39.5f,411,2,2,1,color);
        }else if(editing||testing){
            c.box(33,401,15,15,7.5f,0x4a09ac99);
            c.box(37,405,7,7,3.5f,color);
        }else{
            c.box(33,401,15,15,7.5f,color);
            c.check(40,408,0xffffffff);
        }
        c.text(message,55,389,219,38,message.size()>18?11:12.5f,bad?color:ui::muted);
        c.text(testing?L"结束测试":L"测试快捷键",274,389,104,38,14,active?ui::accent:ui::disabled,true,1);
    }
    LRESULT window(HWND w,UINT msg,WPARAM wp,LPARAM lp){
        switch(msg){
        case WM_ERASEBKGND:return 1;
        case WM_PAINT:ValidateRect(w,nullptr);return 0;
        case WM_MOUSEMOVE:{
            TRACKMOUSEEVENT m{sizeof m,TME_LEAVE,w,0};TrackMouseEvent(&m);
            int id=at(lp);
            if(id!=hot){hot=id;draw();}
            SetCursor(LoadCursorW(nullptr,hot<0?IDC_ARROW:IDC_HAND));
            return 0;
        }
        case WM_MOUSELEAVE:if(hot>=0){hot=-1;draw();}return 0;
        case WM_LBUTTONDOWN:{
            down=at(lp);focus=-1;
            if(down<0){
                if(capture>=0){disarm();status();}
                else draw();
            }else{SetCapture(w);draw();}
            return 0;
        }
        case WM_LBUTTONUP:{
            int id=down;down=-1;ReleaseCapture();
            if(id>=0&&at(lp)==id)action(id);else draw();
            return 0;
        }
        case WM_CAPTURECHANGED:down=-1;return 0;
        case WM_ACTIVATE:
            if(LOWORD(wp)==WA_INACTIVE){disarm();PostMessageW(w,closeOnBlur,0,0);}
            break;
        case closeOnBlur:
            // A launch request may already have brought the same panel back.
            if(GetForegroundWindow()!=w)DestroyWindow(w);
            return 0;
        case WM_KEYUP:case WM_SYSKEYUP:
            if(capture>=0){draw();return 0;}break;
        case WM_KEYDOWN:case WM_SYSKEYDOWN:
            if(capture>=0){
                if(modifier(int(wp)))draw();
                else if(!armed)accept(MAKEWORD(wp,held()));
                return 0;
            }
            if(lp&(1L<<30))return 0;
            if(wp==VK_ESCAPE){DestroyWindow(w);return 0;}
            if(wp==VK_TAB){
                static constexpr int order[]{primary,toggleVoice,toggleHud,openOriginal,toggleRoute,test,closeButton};
                static_assert(std::size(order)==count);
                int step=(held()&MOD_SHIFT)?-1:1;
                int pos=0;
                while(pos<count&&order[pos]!=focus)++pos;
                if(pos==count)pos=step>0?-1:0;
                do{pos=(pos+step+count)%count;}while(!enabled(order[pos]));
                focus=order[pos];
                draw();return 0;
            }
            if((wp==VK_RETURN||wp==VK_SPACE)&&focus>=0){action(focus);return 0;}
            break;
        case candidate:
            if(capture>=0&&armed==wp&&w==GetForegroundWindow())accept(WORD(wp));
            return 0;
        case WM_DPICHANGED:{
            auto r=reinterpret_cast<RECT*>(lp);scale=HIWORD(wp)/96.f;
            SetWindowPos(w,nullptr,r->left,r->top,0,0,SWP_NOZORDER|SWP_NOSIZE|SWP_NOACTIVATE);
            draw();return 0;
        }
        case WM_TIMER:if(wp==8){disarm();status();}return 0;
        case WM_CLOSE:DestroyWindow(w);return 0;
        case WM_DESTROY:
            disarm();editor=nullptr;testing=false;surface.clear();
            PostMessageW(owner,changed,0,0);
            return 0;
        }
        return DefWindowProcW(w,msg,wp,lp);
    }
    static LRESULT CALLBACK proc(HWND w,UINT msg,WPARAM wp,LPARAM lp){
        auto self=reinterpret_cast<Hotkeys*>(GetWindowLongPtrW(w,GWLP_USERDATA));
        if(msg==WM_NCCREATE){
            self=reinterpret_cast<Hotkeys*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            SetWindowLongPtrW(w,GWLP_USERDATA,LONG_PTR(self));
        }
        return self?self->window(w,msg,wp,lp):DefWindowProcW(w,msg,wp,lp);
    }
public:
    static constexpr UINT changed=WM_APP+65;
    bool start(HWND w){
        owner=w;path=settingsFile();
        DWORD d=0,n=sizeof d;
        if(!path.empty())d=GetPrivateProfileIntW(L"Keys",L"Pair",0,path.c_str());
        if(!d)RegGetValueW(HKEY_CURRENT_USER,L"Software\\ImeSolo\\LocalEvaluation",L"Hotkeys",
                           RRF_RT_REG_DWORD,nullptr,&d,&n);
        WORD saved=path.empty()?0:WORD(GetPrivateProfileIntW(L"Keys",L"Shortcut",0,path.c_str()));
        if(allowed(saved))current=saved;
        else if(allowed(HIWORD(d)))current=HIWORD(d);
        active=bind(current);
        return active;
    }
    bool editing()const{return editor!=nullptr;}
    void closePanel(){if(editor)DestroyWindow(editor);}
    void panelState(bool hud,bool installed,bool route,bool native=false){
        if(hudOn==hud&&hasOriginal==installed&&direct==route&&nativeVoice==native)return;
        hudOn=hud;hasOriginal=installed;direct=route;nativeVoice=native;
        draw();
    }
    bool showTest(){
        if(!show())return false;
        if(active&&!testing)action(test);
        return true;
    }
    const Str& settingsPath()const{return path;}
    Str label()const{return name(current);}
    bool show(){
        if(editor){
            if(IsIconic(editor))ShowWindow(editor,SW_RESTORE);
            else if(!IsWindowVisible(editor))ShowWindow(editor,SW_SHOW);
            SetForegroundWindow(editor);
            return true;
        }
        WNDCLASSW wc{};
        wc.hInstance=GetModuleHandleW(nullptr);
        wc.lpszClassName=L"ImeSolo.Keys";
        wc.hCursor=LoadCursorW(nullptr,IDC_ARROW);
        wc.lpfnWndProc=proc;
        RegisterClassW(&wc);
        POINT anchor{};GetCursorPos(&anchor);
        MONITORINFO m{};m.cbSize=sizeof m;
        GetMonitorInfoW(MonitorFromPoint(anchor,MONITOR_DEFAULTTONEAREST),&m);
        auto work=m.rcWork;
        int cx=anchor.x,cy=anchor.y;
        editor=CreateWindowExW(WS_EX_TOPMOST|WS_EX_TOOLWINDOW|WS_EX_LAYERED,wc.lpszClassName,L"ImeSolo · 快捷键",
          WS_POPUP|WS_SYSMENU,cx,cy,1,1,nullptr,nullptr,wc.hInstance,this);
        if(!editor)return false;
        scale=(std::max)(1.f,GetDpiForWindow(editor)/96.f);
        scale=(std::min)(scale,(work.bottom-work.top)/float(height));
        scale=(std::min)(scale,(work.right-work.left)/float(width));
        clear=glass::transparency();hot=down=focus=hit=-1;testing=false;
        int W=int(width*scale),H=int(height*scale);
        int left=work.left+(work.right-work.left-W)/2;
        int top=work.top+(work.bottom-work.top-H)/2;
        SetWindowPos(editor,HWND_TOPMOST,left,top,0,0,SWP_NOSIZE|SWP_NOACTIVATE);
        status();ShowWindow(editor,SW_SHOW);SetForegroundWindow(editor);SetFocus(editor);
        return true;
    }
    int dispatch(WPARAM wp,LPARAM lp){
        if(wp==3&&HIWORD(lp)==VK_ESCAPE)return editor?0:3;
        WORD k=MAKEWORD(HIWORD(lp),LOWORD(lp)&15);
        if(active&&current==k&&wp==k){
            if(!editor)return 2;
            // Windows can display a panel without granting it activation.
            // In that case a shortcut in a document still belongs to it.
            if(!testing&&capture<0&&GetForegroundWindow()!=editor){
                closePanel();
                return 2;
            }
            if(capture>=0)accept(k);
            else{
                hit=1;
                note(L"已收到 "+name(k));
            }
            return 0;
        }
        return 0;
    }
    void stop(){
        if(editor)DestroyWindow(editor);
        if(active){UnregisterHotKey(owner,current);active=false;}
    }
#ifdef IMESOLO_TEST
    friend struct KeyProbe;
#endif
};
