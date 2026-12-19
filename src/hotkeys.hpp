#pragma once
#include "glass.hpp"
#include <array>
#include <windowsx.h>
#include <string>

// A successful registration is retained, not released and re-acquired after
// the check. Existing bindings remain live until the ini write succeeds.
class Hotkeys {
    using Str=std::wstring;
    static constexpr UINT candidate=WM_APP+68;
    static constexpr int primary=0,test=1;
    static constexpr int width=404,height=168;
    WORD current=VK_F9;
    bool active=false,testing=false,bad=false;
    int tailX=width/2;
    bool above=true;
    HWND owner{},editor{};
    Str path,message;
    float scale=1;
    bool clear=true;
    glass::Surface surface;
    int capture=-1,hot=-1,down=-1,focus=-1,hit=-1;
    WORD armed=0;
    HHOOK captureHook{};
    static inline Hotkeys* recording=nullptr;
    inline static constexpr RECT zones[]{{18,19,386,95},{301,96,392,143}};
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
        else note(L"无冲突");
    }
    void commit(WORD k){
        bool reuse=active&&current==k;
        if(!reuse&&!bind(k)){
            auto e=GetLastError();
            note(name(k)+(e==ERROR_HOTKEY_ALREADY_REGISTERED?
                L" 已被占用":L" 无法全局注册"),true);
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
        if(LOBYTE(k)==VK_F12){note(L"F12 是 Windows 调试保留键，请换一个组合",true);return;}
        if(!allowed(k)){note(L"此按键无法作为全局快捷键",true);return;}
        commit(k);
    }
    void action(int id){
        disarm();hit=-1;
        if(id==test){
            if(!active){status();return;}
            testing=!testing;
            if(testing)note(L"按下快捷键测试，不会录音");
            else status();
            return;
        }
        testing=false;
        if(id==primary){
            capture=0;recording=this;
            captureHook=SetWindowsHookExW(WH_KEYBOARD_LL,keyProc,GetModuleHandleW(nullptr),0);
            if(!captureHook){disarm();note(L"无法捕获按键，请检查权限",true);return;}
            SetTimer(editor,8,15000,nullptr);
            note(L"直接按新组合键，Esc 取消");
        }
    }
    int at(LPARAM lp)const{
        POINT p{LONG(GET_X_LPARAM(lp)/scale),LONG(GET_Y_LPARAM(lp)/scale)-(above?0:10)};
        for(int i=0;i<2;i++)if(PtInRect(zones+i,p))return i;
        return -1;
    }
    void draw(){
        if(!editor)return;
        RECT r{};GetWindowRect(editor,&r);
        surface.draw(editor,{r.left,r.top},width,height,scale,[&](glass::Canvas& c){paint(c);});
    }
    void paint(glass::Canvas& c){
        using namespace glass;
        const int offset=above?0:10;
        c.g.TranslateTransform(0,float(offset));
        for(int j=1;j<=6;++j)c.box(10-j,13-j,384+2*j,133+2*j,26+j,0,0x10163c48);
        c.fade(9,8,386,137,27,clear?0xf3ffffff:0xffffffff,clear?0xd3d7eff1:0xffd7eff1,73);
        c.box(9,8,386,137,27,0,0xfffdffff,1.4f);
        c.box(11,10,382,133,25,0,0x50b0d0d6,.8f);
        float y=above?144.f:9.f,x=float(tailX),tip=above?155.f:-2.f;
        PointF points[]={{x-12,y},{x,tip},{x+12,y}};
        SolidBrush fill(Color(above?0xffdfeff2:0xfff8fefe));
        c.g.FillPolygon(&fill,points,3);
        c.line(x-12,y,x,tip,0xfaffffff);c.line(x,tip,x+12,y,0xfaffffff);
        c.wave(45,54,.85f,0xff009982);
        c.text(L"听写快捷键",70,24,132,33,18,ink,true);
        c.text(capture>=0?L"等待输入…":L"点击右侧修改",70,54,125,24,13,muted);
        const bool editing=capture>=0;
        auto key=editing?name(MAKEWORD(0,held())):name(current);
        float kw=(std::min)(185.f,(std::max)(105.f,float(key.size())*8.f+46));
        float kx=372-kw;
        c.box(kx,32,kw,50,15,0x241a4450);
        c.fade(kx,29,kw,50,15,0xffffffff,editing||hot==primary?0xffd0f6ec:0xffe4eff2);
        c.box(kx,29,kw,50,15,0,editing||focus==primary||hot==primary?0xff009684:0xffb9d4da,1.3f);
        c.text(key,kx+3,28,kw-32,51,key.size()<=4?21:key.size()<=17?15:key.size()<=24?12:10,editing?teal:ink,true,1);
        c.line(345,59,356,48,muted,2);
        c.line(348,62,359,51,muted,2);
        c.line(356,48,359,51,muted,2);
        c.line(345,59,344,63,muted,2);
        c.line(344,63,348,62,muted,2);
        c.line(353,51,356,54,muted,1);
        c.line(31,94,373,94,0x50a1bec6,1);
        auto accent=bad?0xffab3828:teal;
        bool wait=editing||(testing&&hit<0);
        c.box(34,109,21,21,11,bad?0xffc14834:wait?0xff68868c:0xff009c7c);
        if(wait||bad)c.text(bad?L"!":L"…",34,108,21,22,13,0xffffffff,true,1);
        else c.check(44,119,0xffffffff);
        c.text(message,62,99,237,41,message.size()>17?12:14,accent);
        if(hot==test||focus==test)c.box(302,102,78,34,17,0xb0ffffff,focus==test?teal:0);
        c.text(testing?L"结束测试":L"测试",299,99,82,41,14,active?teal:muted,true,1);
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
        case WM_MOUSELEAVE:hot=-1;draw();return 0;
        case WM_LBUTTONDOWN:{
            down=at(lp);focus=-1;
            if(down<0){
                if(capture>=0){disarm();status();}
                else DestroyWindow(w);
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
            if(LOWORD(wp)==WA_INACTIVE){disarm();PostMessageW(w,WM_CLOSE,0,0);}
            break;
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
                focus=focus<0?0:1-focus;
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
    Str label()const{return name(current);}
    bool show(){
        if(editor){SetForegroundWindow(editor);return true;}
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
        int left=std::clamp(cx-W/2,int(work.left),int(work.right)-W);
        above=(cy-work.top>=H);
        int top=std::clamp(above?cy-H:cy,int(work.top),int(work.bottom)-H);
        tailX=std::clamp(int((cx-left)/scale),51,width-51);
        SetWindowPos(editor,HWND_TOPMOST,left,top,0,0,SWP_NOSIZE|SWP_NOACTIVATE);
        status();ShowWindow(editor,SW_SHOW);SetForegroundWindow(editor);SetFocus(editor);
        return true;
    }
    int dispatch(WPARAM wp,LPARAM lp){
        if(wp==3&&HIWORD(lp)==VK_ESCAPE)return editor?0:3;
        WORD k=MAKEWORD(HIWORD(lp),LOWORD(lp)&15);
        if(active&&current==k&&wp==k){
            if(!editor)return 2;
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
