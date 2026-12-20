#pragma once
#include "update.hpp"
#include "refine.hpp"
#include <stdexcept>
#include <objbase.h>
#include <cstring>

// The host is x86, the optional offline inference process is x64. No scripts,
// policy changes, external PATH lookups, credentials or elevated rights.
namespace polish {
using update::Handle;
inline Text root(){
    wchar_t path[MAX_PATH]{};
    auto n=GetModuleFileNameW(nullptr,path,MAX_PATH);
    if(!n||n>=MAX_PATH)throw std::runtime_error("路径过长");
    Text file(path);
    return file.substr(0,file.find_last_of(L"\\")+1);
}
inline Text uniqueName(){
    GUID id{};wchar_t buf[48]{};
    if(FAILED(CoCreateGuid(&id))||!StringFromGUID2(id,buf,48))throw std::runtime_error("无法创建文件名");
    return buf;
}
inline Text message(DWORD code){
    switch(code){
        case 0:return L"AI 润色已就绪";
        case 10:return L"AI 润色需要 64 位 x64 Windows";
        case 11:return L"磁盘空间不足，请腾出 800 MB 后重试";
        case 12:return L"GitHub 组件下载失败，可重试或离线安装";
        case 13:return L"运行组件校验失败，请重新获取压缩包";
        case 14:return L"AI 目录或缓存异常，请检查文件和链接";
        case 15:return L"Hugging Face 模型下载失败，可重试或离线安装";
        case 16:return L"模型校验失败，请重新获取 GGUF 文件";
        case 17:return L"Windows 缺少 curl，请使用离线安装";
        case 18:return L"Windows 缺少 tar，无法解压运行组件";
        case 19:return L"运行组件解压失败，请查看 ImeSolo-AI.log";
        case 20:return L"AI 安装正在进行，请稍后重试";
        case 21:return L"目录不可写或文件被占用，请换到可写目录";
        case 22:return L"组件说明写入失败，请重新解压程序";
        case 23:return L"无法启动系统下载或解压工具，请检查权限";
        case 24:return L"程序路径太长，请移到较短的本地目录";
        case 25:return L"无法切换 AI 目录，已保留旧文件";
        case 26:return L"下载证书验证失败，请检查系统时间和代理";
        case 27:return L"缺少微软 VC++ x64 运行库";
        default:return L"安装未完成，请查看 ImeSolo-AI.log";
    }
}
namespace setup {
struct Asset {
    const char* label;
    const wchar_t *file,*part,*url;
    const char* sha;
    DWORD size,network,integrity;
};
constexpr Asset runtime{
    "runtime",L"llama-b9000-bin-win-cpu-x64.zip",L"runtime.part",
    L"https://github.com/ggml-org/llama.cpp/releases/download/b9000/llama-b9000-bin-win-cpu-x64.zip",
    "8294e287933d3212aa93a32e1ceb800722bede14d9692d405679d4ba77cf05db",15918662,12,13};
constexpr Asset model{
    "model",L"qwen3-0.6b-polish-v8b-q8_0.gguf",L"model.part",
    L"https://huggingface.co/liangyue36/qwen3-0.6b-dictation-polish-GGUF/resolve/1adad3606e0f447ed0fd4a1c665353edca34c372/qwen3-0.6b-polish-v8b-q8_0.gguf",
    "f02d9c62d249bad358d491ec0864509c7dfe5b370c216f18951282e80a3dfc43",639446880,15,16};
constexpr wchar_t cache[]=L".imesolo-ai-cache\\";
constexpr const wchar_t* required[]={
    L"llama-completion.exe",L"llama.dll",L"llama-common.dll",L"ggml.dll",
    L"ggml-base.dll",L"ggml-cpu-x64.dll",L"libomp140.x86_64.dll"};
inline bool regularDir(const Text& name){
    DWORD f=GetFileAttributesW(name.c_str());
    return f!=INVALID_FILE_ATTRIBUTES&&(f&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT))==FILE_ATTRIBUTE_DIRECTORY;
}
inline DWORD length(const Text& name){
    WIN32_FILE_ATTRIBUTE_DATA f{};
    return GetFileAttributesExW(name.c_str(),GetFileExInfoStandard,&f)&&!f.nFileSizeHigh&&
           !(f.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT)) ? f.nFileSizeLow:0;
}
inline bool components(const Text& dir){
    for(auto file:required)if(length(dir+L"\\"+file)<1024)return false;
    return true;
}
// Windows CryptoAPI hashes one block at a time. Never map a 610 MiB file into
// the 32-bit GUI process. The lock excludes writers until extraction/copy ends.
inline bool verified(const Text& path,const Asset& a,Handle& lock){
    if(length(path)!=a.size)return false;
    lock.close();
    lock.h=CreateFileW(path.c_str(),GENERIC_READ,FILE_SHARE_READ,nullptr,OPEN_EXISTING,
                       FILE_FLAG_SEQUENTIAL_SCAN|FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
    if(lock.h==INVALID_HANDLE_VALUE)return false;
    struct Hash{
        HCRYPTPROV ctx=0; HCRYPTHASH val=0;
        ~Hash(){if(val)CryptDestroyHash(val);if(ctx)CryptReleaseContext(ctx,0);}
    } hash;
    if(!CryptAcquireContextW(&hash.ctx,nullptr,nullptr,PROV_RSA_AES,CRYPT_VERIFYCONTEXT)||
       !CryptCreateHash(hash.ctx,CALG_SHA_256,0,0,&hash.val))return false;
    std::vector<BYTE> buffer(256*1024);
    DWORD n=0,total=0;
    do{
        if(!ReadFile(lock.h,buffer.data(),DWORD(buffer.size()),&n,nullptr)||n>a.size-total)return false;
        if(n&&!CryptHashData(hash.val,buffer.data(),n,0))return false;
        total+=n;
    }while(n);
    BYTE bytes[32]{};DWORD count=sizeof bytes;
    if(total!=a.size||!CryptGetHashParam(hash.val,HP_HASHVAL,bytes,&count,0)||count!=32)return false;
    constexpr char h[]="0123456789abcdef";
    for(unsigned i=0;i<count;i++)if(h[bytes[i]>>4]!=a.sha[i*2]||h[bytes[i]&15]!=a.sha[i*2+1])return false;
    return true;
}
inline DWORD storageError(DWORD code){
    if(code==ERROR_HANDLE_DISK_FULL||code==ERROR_DISK_FULL)return 11;
    return code==ERROR_FILENAME_EXCED_RANGE?24:21;
}
inline bool privateFile(HANDLE f){
    BY_HANDLE_FILE_INFORMATION info{};
    return GetFileInformationByHandle(f,&info)&&info.nNumberOfLinks==1&&
           !(info.dwFileAttributes&(FILE_ATTRIBUTE_DIRECTORY|FILE_ATTRIBUTE_REPARSE_POINT));
}
struct Log {
    Handle out;
    explicit Log(const Text& base){
        out.h=CreateFileW((base+L"ImeSolo-AI.log").c_str(),GENERIC_WRITE|FILE_READ_ATTRIBUTES,
            FILE_SHARE_READ,nullptr,OPEN_ALWAYS,FILE_FLAG_OPEN_REPARSE_POINT,nullptr);
        if(out.h==INVALID_HANDLE_VALUE||!privateFile(out.h)||!SetEndOfFile(out.h))out.close();
    }
    void line(std::string msg){
        if(!out.h)return;
        msg+="\r\n";
        DWORD n=0;WriteFile(out.h,msg.data(),DWORD(msg.size()),&n,nullptr);
    }
};
// A stage occupies a separate hundred so one atomic read gives a coherent state.
using Progress=std::atomic<unsigned>;
inline Text describe(unsigned n){
    if(n>=500)return L"正在安装";
    if(n>=400)return L"校验模型";
    if(n>=200)return L"下载模型 "+std::to_wstring(n-200)+L"%";
    if(n>=150)return L"正在解压";
    if(n>=100)return L"下载组件";
    return L"准备安装";
}
inline Text systemFile(const wchar_t* exe){
    wchar_t win[MAX_PATH]{};
    auto len=GetWindowsDirectoryW(win,MAX_PATH);
    if(!len||len>=MAX_PATH)return {};
#ifdef _WIN64
    return Text(win)+L"\\System32\\"+exe;
#else
    return Text(win)+L"\\Sysnative\\"+exe;
#endif
}
struct Child {
    DWORD code=0,os=0,http=0;
};
inline Child run(const Text& exe,const Text& args,const Text& cwd,
                 Progress& status,const Text& part={}){
    Child result;
    SECURITY_ATTRIBUTES sa{sizeof sa,nullptr,TRUE};
    Handle nul(CreateFileW(L"NUL",GENERIC_READ|GENERIC_WRITE,FILE_SHARE_READ|FILE_SHARE_WRITE,
                           &sa,OPEN_EXISTING,0,nullptr));
    Handle read,write;
    if(nul.h==INVALID_HANDLE_VALUE||!CreatePipe(&read.h,&write.h,&sa,0)||
       !SetHandleInformation(read.h,HANDLE_FLAG_INHERIT,0)){result.os=GetLastError();return result;}
    auto cmd=L"\""+exe+L"\" "+args;
    STARTUPINFOW si{};si.cb=sizeof si;si.dwFlags=STARTF_USESTDHANDLES;
    si.hStdInput=si.hStdError=nul.h;
    si.hStdOutput=part.empty()?nul.h:write.h;
    PROCESS_INFORMATION pi{};
    if(!CreateProcessW(exe.c_str(),cmd.data(),nullptr,nullptr,TRUE,CREATE_NO_WINDOW,
                       nullptr,cwd.c_str(),&si,&pi)){result.os=GetLastError();return result;}
    Handle process(pi.hProcess),thread(pi.hThread);write.close();
    while(WaitForSingleObject(process.h,400)==WAIT_TIMEOUT){
        if(status.load()>=200&&!part.empty()){
            unsigned long long bytes=length(part);
            status=200+unsigned((std::min)(99ull,bytes*100/model.size));
        }
    }
    if(!GetExitCodeProcess(process.h,&result.code))result.os=GetLastError();
    if(!part.empty()){
        char digits[3];DWORD n=0;
        if(ReadFile(read.h,digits,3,&n,nullptr)&&n==3){
            for(char c:digits)if(c>='0'&&c<='9')result.http=result.http*10+c-'0';
        }
    }
    return result;
}
inline bool exists(const Text& path){return GetFileAttributesW(path.c_str())!=INVALID_FILE_ATTRIBUTES;}
inline DWORD fetch(const Text& base,const Asset& a,Text& source,Handle& lock,
                   Progress& status,Log& log){
    const bool big=a.size==model.size;
    const std::string name=a.label;
    const auto local=base+a.file;
    if(exists(local)){
        log.line("source=offline asset="+name);
        status=big?400:0;
        if(!verified(local,a,lock))return a.integrity;
        source=local;
        return 0;
    }
    source=base+cache+a.part;
    auto curl=systemFile(L"curl.exe");
    for(int i=0;i<3;++i){
        if(exists(source)){
            Handle check(CreateFileW(source.c_str(),FILE_READ_ATTRIBUTES,FILE_SHARE_READ|FILE_SHARE_WRITE,
                         nullptr,OPEN_EXISTING,FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
            if(check.h==INVALID_HANDLE_VALUE||!privateFile(check.h))return 14;
        }
        auto resume=length(source);
        if(resume==a.size){
            status=big?400:0;
            if(verified(source,a,lock)){
                log.line("source=cache asset="+name);
                return 0;
            }
            lock.close();
        }
        // Only ever reset an installer-owned .part, never external offline files.
        if(resume>=a.size){
            if(!DeleteFileW(source.c_str()))return storageError(GetLastError());
            resume=0;
        }
        if(curl.empty()||!exists(curl))return 17;
        if(i)Sleep(800*i);
        log.line("source=online asset="+name+" resume="+std::to_string(resume));
        status=big?200:100;
        // -q first disables ambient curlrc settings. No shell parses these
        // fixed arguments. Signed redirects are never returned in diagnostics.
        Text args=L"-q --silent --fail --location --proto =https --proto-redir =https "
                  L"--connect-timeout 25 --speed-limit 256 --speed-time 75 --max-time 3600 "
                  L"--user-agent ImeSolo-AI/2.0 --write-out %{http_code} --max-filesize ";
        args+=std::to_wstring(a.size);
        if(resume)args+=L" --continue-at -";
        args+=Text(L" --output ")+a.part+L" "+a.url;
        auto r=run(curl,args,base+cache,status,source);
        log.line("curl="+std::to_string(r.code)+" http="+std::to_string(r.http)+
                 " os="+std::to_string(r.os));
        if(r.os)return 23;
        if(!r.code&&r.http>=200&&r.http<300&&length(source)==a.size){
            status=big?400:0;
            if(verified(source,a,lock))return 0;
            lock.close();DeleteFileW(source.c_str());
            if(!resume)return a.integrity;
            continue;
        }
        if(r.code==23)return storageError(GetLastError());
        if(r.code==60||r.code==77)return 26;
        if(r.code==63)return a.integrity;
        // Some proxies reject Range even when an initial GET worked.
        if(resume&&(r.code==33||r.code==36||r.http==416)){
            if(!DeleteFileW(source.c_str()))return storageError(GetLastError());
        }
        if(r.http==404||r.http==401)break;
    }
    return a.network;
}
// Staging uses a new GUID on the same volume. Never recursively remove the
// user's ai directory, a backup, any reparse point, or a pre-existing tree.
inline void cleanWork(const Text& path){
    if(!regularDir(path))return;
    WIN32_FIND_DATAW item{};
    HANDLE search=FindFirstFileW((path+L"\\*").c_str(),&item);
    if(search!=INVALID_HANDLE_VALUE){
        do{
            if(!wcscmp(item.cFileName,L".")||!wcscmp(item.cFileName,L"..")||
               (item.dwFileAttributes&FILE_ATTRIBUTE_REPARSE_POINT))continue;
            auto f=path+L"\\"+item.cFileName;
            if(item.dwFileAttributes&FILE_ATTRIBUTE_DIRECTORY)cleanWork(f);
            else DeleteFileW(f.c_str());
        }while(FindNextFileW(search,&item));
        FindClose(search);
    }
    RemoveDirectoryW(path.c_str());
}
inline bool allowed(const Text& file){
    for(auto name:required)if(file==name)return true;
    return file.size()>13&&file.compare(0,9,L"ggml-cpu-")==0&&
        file.compare(file.size()-4,4,L".dll")==0&&
        file.find_first_not_of(L"abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789",9)==file.size()-4;
}
inline DWORD unpack(const Text& base,const Text& zip,const Text& work,const Text& next,
                    Progress& progress,Log& log){
    auto tar=systemFile(L"tar.exe");
    if(tar.empty()||!exists(tar))return 18;
    auto tmp=work+L"\\files";
    if(!CreateDirectoryW(tmp.c_str(),nullptr))return storageError(GetLastError());
    progress=150;
    // The pinned archive has flat ASCII names. Relative arguments also work
    // with bsdtar builds which cannot parse a non-ASCII absolute path.
    auto r=run(tar,L"-xf "+zip.substr(base.size())+L" -C "+tmp.substr(base.size()),base,progress);
    log.line("tar="+std::to_string(r.code)+" os="+std::to_string(r.os));
    if(r.os)return 23;
    if(r.code)return 19;
    WIN32_FIND_DATAW item{};
    HANDLE search=FindFirstFileW((tmp+L"\\*").c_str(),&item);
    if(search==INVALID_HANDLE_VALUE)return 19;
    bool ok=true;
    do{
        if((item.dwFileAttributes&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY))||
           !allowed(item.cFileName))continue;
        if(!MoveFileW((tmp+L"\\"+item.cFileName).c_str(),(next+L"\\"+item.cFileName).c_str())){
            ok=false;break;
        }
    }while(FindNextFileW(search,&item));
    FindClose(search);
    if(!ok||!components(next))return 19;
    auto res=FindResourceW(nullptr,MAKEINTRESOURCEW(202),RT_RCDATA);
    if(!res)return 22;
    auto bytes=LockResource(LoadResource(nullptr,res));
    auto size=SizeofResource(nullptr,res);
    Handle f(CreateFileW((next+L"\\AI-NOTICES.txt").c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,
                         FILE_ATTRIBUTE_NORMAL,nullptr));
    DWORD n=0;
    if(!bytes||!size||f.h==INVALID_HANDLE_VALUE||!WriteFile(f.h,bytes,size,&n,nullptr)||n!=size)return 22;
    return 0;
}
inline DWORD prepare(const Text& base,Progress& progress,Log& log){
    SYSTEM_INFO sys{};GetNativeSystemInfo(&sys);
    if(sys.wProcessorArchitecture!=PROCESSOR_ARCHITECTURE_AMD64)return 10;
    if(base.size()+96>=MAX_PATH)return 24;
    const Text dst=base+L"ai",oldModel=dst+L"\\model.gguf";
    if(exists(dst)&&!regularDir(dst))return 14;
    Handle modelLock,zipLock;
    if(length(oldModel)==model.size)progress=400;
    const bool reusable=verified(oldModel,model,modelLock);
    if(!reusable)progress=0;
    if(reusable&&components(dst)){
        log.line("ready=existing");return 0;
    }
    if(!reusable)modelLock.close();
    ULARGE_INTEGER free{};
    const auto partial=(std::min)(length(base+cache+model.part),model.size);
    const auto missing=reusable?0:exists(base+model.file)?model.size:model.size-partial;
    if(GetDiskFreeSpaceExW(base.c_str(),&free,nullptr,nullptr)&&free.QuadPart<missing+115*1024*1024)return 11;

    auto work=base+L".setup-"+uniqueName();
    if(!CreateDirectoryW(work.c_str(),nullptr))return storageError(GetLastError());
    struct Cleanup{Text path;~Cleanup(){cleanWork(path);}} cleanup{work};
    const auto next=work+L"\\ai",nextModel=next+L"\\model.gguf";
    if(!CreateDirectoryW(next.c_str(),nullptr))return storageError(GetLastError());
    Text zip,source;
    DWORD code=fetch(base,runtime,zip,zipLock,progress,log);
    if(code)return code;
    log.line("verified=runtime");
    code=unpack(base,zip,work,next,progress,log);
    zipLock.close();
    if(code)return code;
    if(reusable){
        log.line("source=installed asset=model");
        source=oldModel;
    }else{
        code=fetch(base,model,source,modelLock,progress,log);
        if(code)return code;
    }
    log.line("verified=model");
    progress=500;
    const bool cached=source==base+cache+model.part;
    // Stage a verified model without consuming a second 610 MiB when possible.
    // A supplied offline package stays independent and is never modified.
    if(source==base+model.file||!CreateHardLinkW(nextModel.c_str(),source.c_str(),nullptr)){
        if(!CopyFileW(source.c_str(),nextModel.c_str(),TRUE))return storageError(GetLastError());
    }
    modelLock.close();
    if(length(nextModel)!=model.size||!components(next))return 19;
    Text backup;
    if(exists(dst)){
        backup=base+L"ai.backup-"+uniqueName();
        if(!regularDir(dst)||!MoveFileW(dst.c_str(),backup.c_str()))return 25;
        if(RemoveDirectoryW(backup.c_str()))backup.clear(); // empty directory
        else log.line("backup=1");
    }
    if(!MoveFileW(next.c_str(),dst.c_str())){
        log.line("publish_os="+std::to_string(GetLastError()));
        if(!backup.empty())log.line(MoveFileW(backup.c_str(),dst.c_str())?"rollback=1":"rollback=0");
        return 25;
    }
    if(cached)DeleteFileW(source.c_str());
    if(zip==base+cache+runtime.part)DeleteFileW(zip.c_str());
    return 0;
}
} // namespace setup

inline bool installed(){
    const auto dir=root()+L"ai";
    return setup::regularDir(dir)&&setup::length(dir+L"\\model.gguf")==setup::model.size&&setup::components(dir);
}
inline DWORD install(setup::Progress* feedback=nullptr){
    setup::Progress own{0};
    auto& status=feedback?*feedback:own;
    Text base;
    try{base=root();}catch(...){return 24;}
    auto cache=base+L".imesolo-ai-cache";
    if(!CreateDirectoryW(cache.c_str(),nullptr)&&GetLastError()!=ERROR_ALREADY_EXISTS)return setup::storageError(GetLastError());
    if(!setup::regularDir(cache))return 14;
    Handle lock(CreateFileW((cache+L"\\install.lock").c_str(),GENERIC_READ|GENERIC_WRITE,0,nullptr,
                            OPEN_ALWAYS,FILE_FLAG_OPEN_REPARSE_POINT,nullptr));
    if(lock.h==INVALID_HANDLE_VALUE)return GetLastError()==ERROR_SHARING_VIOLATION?20:21;
    if(!setup::privateFile(lock.h))return 14;
    setup::Log log(base);
    log.line("ImeSolo AI setup 2");
    DWORD rc=1;
    try{rc=setup::prepare(base,status,log);}catch(...){rc=1;}
    if(!rc){
        for(const auto* dll:{L"vcruntime140.dll",L"vcruntime140_1.dll",L"msvcp140.dll"}){
            if(!setup::length(setup::systemFile(dll))&&!setup::length(base+L"ai\\"+dll)){
                log.line("dependency=msvc-x64");
                rc=27;break;
            }
        }
    }
    log.line("exit="+std::to_string(rc));
    return rc;
}
} // namespace polish
