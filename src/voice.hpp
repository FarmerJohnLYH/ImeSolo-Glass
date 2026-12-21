#pragma once
#include "runtime.hpp"
#include "input.hpp"
#include <shellapi.h>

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
inline bool higher(DWORD pid){
    static const DWORD own=integrity(GetCurrentProcess());
    HANDLE process=OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION,FALSE,pid);
    if(!process)return false;
    DWORD target=integrity(process);
    CloseHandle(process);
    return own&&target>own;
}
}

// Wrap a speech session we launched. Never alter unrelated windows, steal
// keyboard focus or write any of the recognized text from this process.
class NativeVoice {
    DWORD pid{};
    HANDLE process{};
    HWND panel{};
    HRGN original{};
    bool clipped=false;
    HWINEVENTHOOK hook{};
    static inline NativeVoice* current{};
    ULONGLONG started=0,stopping=0;
    HWND foreground{};
    static void CALLBACK onShow(HWINEVENTHOOK h,DWORD,HWND w,LONG id,LONG,DWORD,DWORD){
        if(current&&current->hook==h&&id==OBJID_WINDOW&&w)current->attach(w);
    }
    bool owned(HWND w)const{
        DWORD p=0;
        return w&&pid&&GetWindowThreadProcessId(w,&p)&&p==pid;
    }
    void reveal(){
        if(clipped&&owned(panel)&&SetWindowRgn(panel,original,TRUE))original=nullptr;
        if(original)DeleteObject(original);
        original=nullptr;clipped=false;
    }
    void attach(HWND w){
        if(!owned(w))return;
        wchar_t cls[64]{},title[80]{};
        GetClassNameW(w,cls,64);GetWindowTextW(w,title,80);
        if(wcscmp(cls,L"BaseGui")||wcscmp(title,L"语音悬浮窗"))return;
        if(panel!=w){reveal();panel=w;}
        RECT rc{};
        if(clipped&&GetWindowRgnBox(w,&rc)==NULLREGION)return;
        HRGN old=CreateRectRgn(0,0,1,1);
        if(!old)return;
        if(GetWindowRgn(w,old)<=NULLREGION){DeleteObject(old);old=nullptr;}
        HRGN empty=CreateRectRgn(0,0,0,0);
        if(!empty||!SetWindowRgn(w,empty,TRUE)){
            if(old)DeleteObject(old);
            if(empty)DeleteObject(empty);
            return;
        }
        if(original)DeleteObject(original);
        original=old;clipped=true;
        if(stopping)PostMessageW(panel,WM_CLOSE,0,0);
    }
    void clear(){
        if(current==this)current=nullptr;
        if(hook)UnhookWinEvent(hook);
        hook=nullptr;
        reveal();
        if(process)CloseHandle(process);
        process=nullptr;panel=nullptr;pid=0;stopping=started=0;
    }
public:
    static constexpr UINT_PTR timer=41;
    bool active()const{return process!=nullptr;}
    bool finishing()const{return stopping!=0;}
    const wchar_t* begin(HWND host){
        auto dir=ifly::folder(),file=dir+L"iFlyVoice.exe";
        if(dir.empty())return L"请先安装讯飞输入法，或切回本地离线";
        try{esr::verify(file.c_str(),"7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d");}
        catch(...){return L"请检查原版语音组件，当前适配 3.0.1756";}
        HWND prior=FindWindowW(L"BaseGui",L"语音悬浮窗");
        if(prior&&IsWindowVisible(prior))return L"请先结束正在进行的原版语音";
        auto cmd=L"\""+file+L"\" source=2";
        foreground=GetForegroundWindow();
        if(!SetTimer(host,timer,30,nullptr))return L"无法启动语音状态监测";
        STARTUPINFOW si{};si.cb=sizeof si;PROCESS_INFORMATION pi{};
        if(!CreateProcessW(file.c_str(),cmd.data(),nullptr,nullptr,FALSE,0,nullptr,dir.c_str(),&si,&pi)){
            KillTimer(host,timer);
            return L"无法启动讯飞原版语音";
        }
        CloseHandle(pi.hThread);process=pi.hProcess;pid=pi.dwProcessId;
        started=GetTickCount64();current=this;
        hook=SetWinEventHook(EVENT_OBJECT_SHOW,EVENT_OBJECT_SHOW,nullptr,onShow,pid,0,WINEVENT_OUTOFCONTEXT);
        return nullptr;
    }
    void stop(){
        if(!active()||stopping)return;
        stopping=GetTickCount64();
        if(owned(panel))PostMessageW(panel,WM_CLOSE,0,0);
    }
    const wchar_t* tick(HWND host){
        if(!process)return nullptr;
        auto now=GetTickCount64();
        if(WaitForSingleObject(process,0)!=WAIT_TIMEOUT){
            bool seen=panel!=nullptr;clear();
            return seen?nullptr:L"原版语音未启动，请检查讯飞设置";
        }
        if(!owned(panel))attach(FindWindowW(L"BaseGui",L"语音悬浮窗"));
        else if(IsWindowVisible(panel))attach(panel);
        if(owned(panel)&&IsWindowVisible(panel)){
            if(now-started>1000)SetTimer(host,timer,130,nullptr);
            if(GetForegroundWindow()!=foreground)stop();
        }else if(panel&&now-started>850){
            clear();return nullptr;
        }
        if((stopping&&now-stopping>3200)||(!panel&&now-started>9000)){
            clear();return L"请在讯飞原版窗口检查语音状态";
        }
        return nullptr;
    }
    void close(){stop();clear();}
    ~NativeVoice(){close();}
};
