#pragma once
#include <windows.h>
#include <wincrypt.h>
#include <string>
#include <vector>
#include <array>
#include <charconv>
#include <atomic>
#include <thread>
#include <memory>
#include <algorithm>

namespace update {
using W=std::wstring;
using Bytes=std::vector<unsigned char>;
using Version=std::array<unsigned,3>;
constexpr Version current{1,7,0};
constexpr UINT finished=WM_APP+101;
constexpr UINT_PTR timer=9;
enum Result { Latest, Ready, NoClient, Network, Invalid, Locked };
struct Handle {
    HANDLE h;
    explicit Handle(HANDLE v=nullptr):h(v){}
    Handle(const Handle&)=delete;
    ~Handle(){close();}
    void close(){if(h&&h!=INVALID_HANDLE_VALUE)CloseHandle(h);h=nullptr;}
};
inline W client(){
    // Never search the portable directory or the current working directory.
    for(auto root:{L"%ProgramW6432%",L"%ProgramFiles%",L"%LOCALAPPDATA%\\Programs"}){
        wchar_t path[MAX_PATH]{};
        auto n=ExpandEnvironmentStringsW((W(root)+L"\\GitHub CLI\\gh.exe").c_str(),path,MAX_PATH);
        if(n&&n<=MAX_PATH&&GetFileAttributesW(path)!=INVALID_FILE_ATTRIBUTES)return path;
    }
    return {};
}
inline bool capture(const W& gh,const W& args,Bytes& data,size_t cap,const std::atomic<bool>* cancel=nullptr){
    SECURITY_ATTRIBUTES sa{sizeof sa,nullptr,TRUE};
    Handle rd,wr;
    if(!CreatePipe(&rd.h,&wr.h,&sa,0)||!SetHandleInformation(rd.h,HANDLE_FLAG_INHERIT,0))return false;
    Handle nul(CreateFileW(L"NUL",GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,&sa,OPEN_EXISTING,0,nullptr));
    if(nul.h==INVALID_HANDLE_VALUE)return false;
    STARTUPINFOW si{};si.cb=sizeof si;si.dwFlags=STARTF_USESTDHANDLES;
    si.hStdInput=si.hStdError=nul.h;si.hStdOutput=wr.h;
    PROCESS_INFORMATION pi{};
    auto cmd=L"\""+gh+L"\" "+args;
    auto dir=gh.substr(0,gh.find_last_of(L"\\"));
    if(!CreateProcessW(gh.c_str(),cmd.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,nullptr,dir.c_str(),&si,&pi))return false;
    Handle proc(pi.hProcess),thread(pi.hThread);wr.close();
    auto until=GetTickCount64()+45000;
    data.clear();
    for(;;){
        DWORD n=0;
        if(!PeekNamedPipe(rd.h,nullptr,0,nullptr,&n,nullptr))break;
        if((cancel&&*cancel)||GetTickCount64()>until||data.size()+n>cap){TerminateProcess(proc.h,1);return false;}
        if(!n){Sleep(25);continue;}
        auto pos=data.size();data.resize(pos+n);
        DWORD got=0;
        if(!ReadFile(rd.h,data.data()+pos,n,&got,nullptr))return false;
        data.resize(pos+got);
    }
    DWORD code=1;
    return WaitForSingleObject(proc.h,1000)==WAIT_OBJECT_0&&GetExitCodeProcess(proc.h,&code)&&code==0;
}
inline bool api(const W& gh,const W& args,Bytes& data,size_t cap){
    return capture(gh,L"api --hostname github.com repos/FarmerJohnLYH/ImeSolo-Glass/releases/"+args,data,cap);
}
inline bool digest(const Bytes& b,const std::string& expected){
    BYTE hash[32];DWORD len=32;
    if(!CryptHashCertificate2(L"SHA256",0,nullptr,b.data(),DWORD(b.size()),hash,&len)||len!=32)return false;
    std::string sum="sha256:";
    const char* hex="0123456789abcdef";
    for(auto h:hash){sum+=hex[h>>4];sum+=hex[h&15];}
    return sum==expected;
}
template<class T> inline bool number(const std::string& s,T& v){
    auto end=s.data()+s.size();
    auto r=std::from_chars(s.data(),end,v);
    return r.ec==std::errc{}&&r.ptr==end&&s==std::to_string(v);
}
inline bool version(const std::string& s,Version& v){
    auto a=s.find('.'),b=s.rfind('.');
    return a<b&&!s.empty()&&s[0]=='v'&&number(s.substr(1,a-1),v[0])&&
        number(s.substr(a+1,b-a-1),v[1])&&number(s.substr(b+1),v[2]);
}
inline Result install(const W& exe,const Bytes& data,const std::string& sha){
    if(data.size()<64||data[0]!='M'||data[1]!='Z'||!digest(data,sha))return Invalid;
    const W temp=exe+L".part."+std::to_wstring(GetCurrentProcessId()),old=exe+L".previous";
    Handle out(CreateFileW(temp.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr));
    if(out.h==INVALID_HANDLE_VALUE)return Locked;
    DWORD n=0;
    bool ok=WriteFile(out.h,data.data(),DWORD(data.size()),&n,nullptr)&&n==data.size()&&FlushFileBuffers(out.h);
    out.close();
    if(ok){
        // Rename the loaded image. Windows retains its mapping until this process exits.
        if(MoveFileExW(exe.c_str(),old.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH)){
            if(MoveFileExW(temp.c_str(),exe.c_str(),MOVEFILE_WRITE_THROUGH))return Ready;
            MoveFileExW(old.c_str(),exe.c_str(),MOVEFILE_WRITE_THROUGH);
        }
    }
    DeleteFileW(temp.c_str());return Locked;
}
struct Download { std::atomic<int> result{-1}; Bytes data; std::string hash; W exe; };
inline Result check(const W& gh,Download& download,Version running=current){
    if(gh.empty())return NoClient;
    Bytes buf;
    if(!api(gh,LR"jq(latest --jq ".tag_name, (.assets[] | select(.name==\"ImeSolo-3.0.1756.exe\") | [.id,.size,.digest] | @tsv)")jq",buf,4096))return Network;
    std::string meta(buf.begin(),buf.end());
    std::vector<std::string> fields;
    for(size_t i=0;i<meta.size();){
        auto j=meta.find_first_of("\t\r\n",i);
        if(j!=i)fields.push_back(meta.substr(i,j-i));
        if(j==std::string::npos)break;
        i=j+1;
    }
    Version latest{};
    if(fields.empty()||!version(fields[0],latest))return Invalid;
    if(latest<=running)return Latest;
    unsigned long long id=0;unsigned size=0;
    if(fields.size()!=4||!number(fields[1],id)||!id||!number(fields[2],size)||
        size<64||size>8388608||fields[3].size()!=71)return Invalid;
    auto& sha=fields[3];
    if(!api(gh,L"assets/"+std::to_wstring(id)+L" -H Accept:application/octet-stream",buf,size))return Network;
    if(buf.size()!=size)return Invalid;
    if(!digest(buf,sha))return Invalid;
    download.data=std::move(buf);download.hash=sha;
    return Ready;
}
struct Manager {
    std::shared_ptr<Download> pending;
    bool manual=false,busy=false,ready=false;
    void start(HWND w,bool click){
        manual|=click;
        if(busy||ready)return;
        wchar_t file[MAX_PATH]{};
        pending=std::make_shared<Download>();
        auto n=GetModuleFileNameW(nullptr,file,MAX_PATH);
        auto base=wcsrchr(file,L'\\');
        if(!n||n>=MAX_PATH||!base||_wcsicmp(base+1,L"ImeSolo.exe")){
            pending->result=Locked;PostMessageW(w,finished,Locked,0);return;
        }
        pending->exe=file;
        busy=true;
        std::thread([w,d=pending]{
            Result r=Network;
            try{r=check(client(),*d);}catch(...){}
            d->result=r;PostMessageW(w,finished,r,0);
        }).detach();
    }
};
}
