#pragma once
#include "runtime.hpp"
#include "input.hpp"
#include "window_clip.hpp"

// Query the two process tokens without changing privileges or sending test keys.
namespace privilege {
inline DWORD integrity(HANDLE process){
    HANDLE token{};
    if(!OpenProcessToken(process,TOKEN_QUERY,&token))return 0;
    alignas(TOKEN_MANDATORY_LABEL) BYTE buffer[sizeof(TOKEN_MANDATORY_LABEL)+SECURITY_MAX_SID_SIZE]{};
    DWORD size=0,level=0;
    if(GetTokenInformation(token,TokenIntegrityLevel,buffer,sizeof buffer,&size)){
        PSID sid=reinterpret_cast<TOKEN_MANDATORY_LABEL*>(buffer)->Label.Sid;
        if(IsValidSid(sid)&&*GetSidSubAuthorityCount(sid))
            level=*GetSidSubAuthority(sid,*GetSidSubAuthorityCount(sid)-1);
    }
    CloseHandle(token);
    return level;
}
enum class Access { ok, higher, unknown };
inline Access access(DWORD pid){
    if(!pid)return Access::unknown;
    static const DWORD own=integrity(GetCurrentProcess());
    HANDLE process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if(!process)return Access::unknown;
    DWORD target=integrity(process);
    CloseHandle(process);
    if(!own||!target)return Access::unknown;
    return target>own?Access::higher:Access::ok;
}
}

// Wrap a speech session we launched. Never alter unrelated windows, steal
// keyboard focus or write any of the recognized text from this process.
class NativeVoice {
    DWORD pid{};
    HANDLE process{};
    HWND panel{};
    WindowClip frame,art;
    HWINEVENTHOOK hook{};
    static inline NativeVoice* current{};
    ULONGLONG started=0,stopping=0,hidden=0;
    HWND foreground{},closing{};
    void requestClose(bool force=false){
        if(!stopping||!owned(panel)||closing==panel)return;
        // iFlyVoice rewrites the last phrase synchronously on WM_CLOSE.
        // An Alt still held at this point can open the editor's menu and
        // consume that final word. Never synthesize modifier releases.
        if(!force && Target::modified() && GetTickCount64()-stopping<750)return;
        if(PostMessageW(panel,WM_CLOSE,0,0))closing=panel;
    }
    static void CALLBACK onShow(HWINEVENTHOOK h,DWORD,HWND w,LONG id,LONG,DWORD,DWORD){
        if(current&&current->hook==h&&id==OBJID_WINDOW&&w)current->observe(w);
    }
    bool owned(HWND w)const{
        DWORD p=0;
        return w&&pid&&GetWindowThreadProcessId(w,&p)&&p==pid;
    }
    void observe(HWND w){
        if(!owned(w)||GetAncestor(w,GA_ROOT)!=w)return;
        wchar_t cls[64]{},title[80]{};
        GetClassNameW(w,cls,64);GetWindowTextW(w,title,80);
        if(wcscmp(cls,L"BaseGui"))return;
        // The vendor briefly creates two BaseGui bootstrap windows before
        // the real voice panel appears. Only affect this verified child.
        if(!panel && !stopping && GetTickCount64()-started<1500){
            auto style=GetWindowLongPtrW(w,GWL_EXSTYLE);
            if(!(style&WS_EX_NOACTIVATE))
                SetWindowLongPtrW(w,GWL_EXSTYLE,style|WS_EX_NOACTIVATE);
        }
        if(!wcscmp(title,L"语音悬浮窗")){
            if(panel!=w){
                art.release();frame.release();panel=w;
                requestClose();
            }
            frame.apply(panel,pid);
        }
        if(!owned(panel))return;
        RECT r{},other{};
        if(!GetWindowRect(panel,&r)||IsRectEmpty(&r))return;
        // iFlyVoice draws into a separate surface with exactly the frame's bounds.
        auto matches=[&](HWND candidate){
            return candidate!=panel&&owned(candidate)&&GetWindowRect(candidate,&other)&&EqualRect(&r,&other);
        };
        if(matches(art.window)){art.apply(art.window,pid);return;}
        HWND child=nullptr;
        while((child=FindWindowExW(nullptr,child,L"BaseGui",nullptr))){
            if(matches(child)){art.apply(child,pid);break;}
        }
    }
    void clear(){
        if(current==this)current=nullptr;
        if(hook)UnhookWinEvent(hook);
        hook=nullptr;
        art.release();frame.release();
        if(process)CloseHandle(process);
        process=nullptr;panel=closing=nullptr;pid=0;hidden=stopping=started=0;
    }
public:
    static constexpr UINT_PTR timer=41;
    bool active()const{return process!=nullptr;}
    bool finishing()const{return stopping!=0;}
    const wchar_t* begin(HWND host,const Target& target,StatusOrb& orb){
        auto dir=ifly::folder(),file=dir+L"iFlyVoice.exe";
        if(dir.empty())return L"请先安装讯飞输入法，或切回本地离线";
        try{esr::verify(file.c_str(),"7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d");}
        catch(...){return L"请检查原版语音组件，当前适配 3.0.1756";}
        HWND prior=FindWindowW(L"BaseGui",L"语音悬浮窗");
        if(prior&&IsWindowVisible(prior))return L"请先结束正在进行的原版语音";

        Target now;
        if(!now.accepts()||now.pid!=target.pid||now.window!=target.window||
            now.info.hwndFocus!=target.info.hwndFocus)return L"输入位置已改变，请重新开始";
        foreground=target.window;
        if(!SetTimer(host,timer,30,nullptr))return L"无法启动语音状态监测";
        if(!orb.stockMicrophone()){KillTimer(host,timer);return L"请先切换讯飞输入法";}
        auto until=GetTickCount64()+3000;
        while(GetTickCount64()<until){
            HWND w=FindWindowW(L"BaseGui",L"语音悬浮窗");
            DWORD id=0;
            if(w && GetWindowThreadProcessId(w,&id)&&id){
                HANDLE ph=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION|SYNCHRONIZE,FALSE,id);
                wchar_t path[MAX_PATH]{}; DWORD length=MAX_PATH;
                if(ph&&QueryFullProcessImageNameW(ph,0,path,&length)&&!_wcsicmp(path,file.c_str())){
                    process=ph;pid=id;break;
                }
                if(ph)CloseHandle(ph);
            }
            Sleep(10);
        }
        if(!process){KillTimer(host,timer);return L"未检测到讯飞语音";}
        started=GetTickCount64();current=this;
        hook=SetWinEventHook(EVENT_OBJECT_CREATE,EVENT_OBJECT_SHOW,nullptr,onShow,pid,0,WINEVENT_OUTOFCONTEXT);
        return nullptr;
    }
    void stop(){
        if(!active()||stopping)return;
        stopping=GetTickCount64();
        requestClose();
    }
    const wchar_t* tick(HWND host){
        if(!process)return nullptr;
        auto now=GetTickCount64();
        if(WaitForSingleObject(process,0)!=WAIT_TIMEOUT){
            bool seen=panel!=nullptr;clear();
            return seen?nullptr:L"原版语音未启动，请检查讯飞设置";
        }
        if(!owned(panel))observe(FindWindowW(L"BaseGui",L"语音悬浮窗"));
        else if(IsWindowVisible(panel))observe(panel);
        if(owned(panel)&&IsWindowVisible(panel)){
            hidden=0;
            if(now-started>1300)SetTimer(host,timer,130,nullptr);
            if(GetForegroundWindow()!=foreground)stop();
        }else if(panel&&now-started>850){
            if(!hidden)hidden=now;
            if(now-hidden>=700){clear();return nullptr;}
        }
        requestClose();
        if((stopping&&now>stopping+3200)||(!panel&&now-started>9000)){
            clear();return L"请在讯飞原版窗口检查语音状态";
        }
        return nullptr;
    }
    void close(){stop();requestClose(true);clear();}
    ~NativeVoice(){close();}
};
