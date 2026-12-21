#pragma once
#include "runtime.hpp"
#include "input.hpp"
#include "window_clip.hpp"
#include <tlhelp32.h>
#include <vector>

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
    HANDLE process{},job{};
    // A second instance can forward its command to an existing server. Do
    // not adopt or stop an independent session, even if its panel is hidden.
    static bool existingVoice(){
        DWORD session;
        if(!ProcessIdToSessionId(GetCurrentProcessId(),&session))return true;
        HANDLE list=CreateToolhelp32Snapshot(TH32CS_SNAPPROCESS,0);
        if(list==INVALID_HANDLE_VALUE)return true;
        PROCESSENTRY32W item{};item.dwSize=sizeof item;
        bool found=false;
        for(BOOL ok=Process32FirstW(list,&item);ok;ok=Process32NextW(list,&item)){
            DWORD owner;
            if(!_wcsicmp(item.szExeFile,L"iFlyVoice.exe") &&
               ProcessIdToSessionId(item.th32ProcessID,&owner)&&owner==session){found=true;break;}
        }
        CloseHandle(list);
        return found;
    }
    // The kernel attaches the private job at process creation. No interval
    // exists in which a crashing shell can leave a recorder outside the job.
    bool launch(const wchar_t* file,wchar_t* cmd,const wchar_t* dir){
        SIZE_T bytes=0;
        InitializeProcThreadAttributeList(nullptr,1,0,&bytes);
        if(!bytes)return false;
        std::vector<BYTE> storage(bytes);
        job=CreateJobObjectW(nullptr,nullptr);
        if(!job)return false;
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
        limits.BasicLimitInformation.LimitFlags=JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if(!SetInformationJobObject(job,JobObjectExtendedLimitInformation,&limits,sizeof limits))return false;
        STARTUPINFOEXW si{};
        si.StartupInfo.cb=sizeof si;
        si.StartupInfo.dwFlags=STARTF_USESHOWWINDOW;
        si.StartupInfo.wShowWindow=SW_SHOWNOACTIVATE;
        si.lpAttributeList=reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
        if(!InitializeProcThreadAttributeList(si.lpAttributeList,1,0,&bytes))return false;
        PROCESS_INFORMATION pi{};
        BOOL ok=UpdateProcThreadAttribute(si.lpAttributeList,0,PROC_THREAD_ATTRIBUTE_JOB_LIST,
                    &job,sizeof job,nullptr,nullptr) &&
                CreateProcessW(file,cmd,nullptr,nullptr,FALSE,CREATE_NO_WINDOW|EXTENDED_STARTUPINFO_PRESENT,
                               nullptr,dir,&si.StartupInfo,&pi);
        DeleteProcThreadAttributeList(si.lpAttributeList);
        if(!ok)return false;
        CloseHandle(pi.hThread);
        process=pi.hProcess;pid=pi.dwProcessId;
        return true;
    }
    bool exited()const{
        if(WaitForSingleObject(process,0)!=WAIT_OBJECT_0)return false;
        JOBOBJECT_BASIC_ACCOUNTING_INFORMATION info{};
        return QueryInformationJobObject(job,JobObjectBasicAccountingInformation,&info,sizeof info,nullptr)
            &&info.ActiveProcesses==0;
    }
    void abortSession(){
        if(!TerminateJobObject(job,ERROR_CANCELLED))
            TerminateProcess(process,ERROR_CANCELLED); // only our own child handle
    }
    HWND panel{};
    WindowClip frame,art;
    HWINEVENTHOOK hook{};
    static inline NativeVoice* current{};
    ULONGLONG started=0,stopping=0;
    bool visible=false,failedStart=false;
    HWND foreground{},closing{};
    void requestClose(){
        if(!stopping||!owned(panel)||closing==panel)return;
        // iFlyVoice rewrites the last phrase synchronously on WM_CLOSE.
        // An Alt still held at this point can open the editor's menu and
        // consume that final word. Never synthesize modifier releases.
        if(Target::modified() && GetTickCount64()-stopping<180)return;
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
        if(job)CloseHandle(job);
        job=process=nullptr;panel=closing=nullptr;pid=0;stopping=started=0;
        visible=failedStart=false;
    }
public:
    static constexpr UINT_PTR timer=41;
    bool active()const{return process!=nullptr;}
    bool finishing()const{return stopping!=0;}
    const wchar_t* begin(HWND host,const Target& target){
        auto dir=ifly::folder(),file=dir+L"iFlyVoice.exe";
        if(dir.empty())return L"请先安装讯飞输入法，或切回本地离线";
        try{esr::verify(file.c_str(),"7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d");}
        catch(...){return L"请检查原版语音组件，当前适配 3.0.1756";}
        if(active()||existingVoice())return L"请先结束正在运行的讯飞原版语音";
        auto cmd=L"\""+file+L"\" source=2";
        Target now;
        if(!now.accepts()||now.pid!=target.pid||now.window!=target.window||
            now.info.hwndFocus!=target.info.hwndFocus)return L"输入位置已改变，请重新开始";
        foreground=target.window;
        if(!SetTimer(host,timer,30,nullptr))return L"无法启动语音状态监测";
        if(!launch(file.c_str(),cmd.data(),dir.c_str())){
            KillTimer(host,timer);clear();
            return L"无法安全启动原版语音，请使用本地离线";
        }
        started=GetTickCount64();current=this;
        hook=SetWinEventHook(EVENT_OBJECT_CREATE,EVENT_OBJECT_SHOW,nullptr,onShow,pid,0,WINEVENT_OUTOFCONTEXT);
        return nullptr;
    }
    void stop(){
        if(!active()||stopping)return;
        stopping=GetTickCount64();
        // Stopping during bootstrap must not wait for a microphone to open.
        if(!owned(panel))abortSession();
        else requestClose();
    }
    const wchar_t* tick(HWND host){
        if(!process)return nullptr;
        auto now=GetTickCount64();
        if(exited()){
            bool failed=failedStart||(!panel&&!stopping);clear();
            return failed?L"原版语音未启动，请检查讯飞设置":nullptr;
        }
        if(!owned(panel))observe(FindWindowW(L"BaseGui",L"语音悬浮窗"));
        else if(IsWindowVisible(panel))observe(panel);
        const bool shown=owned(panel)&&IsWindowVisible(panel)&&!IsIconic(panel);
        if(shown){
            visible=true;
            if(GetForegroundWindow()!=foreground)stop();
        }else if(visible||WaitForSingleObject(process,0)==WAIT_OBJECT_0){
            stop();
        }else if(!stopping&&now-started>=9000){
            failedStart=true;
            stop();
        }
        // Panel visibility and delivery of WM_CLOSE are not acknowledgements.
        // Keep the listening indicator until every process in this job exits.
        if(stopping){
            requestClose();
            if(now>=stopping+950)abortSession();
        }
        SetTimer(host,timer,stopping||now-started<1300?30:100,nullptr);
        return nullptr;
    }
    void close(){
        if(!process)return;
        // Exit, external hide, and emergency cancellation cannot wait for
        // the vendor UI or accept any more text from this session.
        if(!exited()){
            abortSession();
            WaitForSingleObject(process,600);
        }
        clear();
    }
    ~NativeVoice(){close();}
};
