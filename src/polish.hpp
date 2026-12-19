#pragma once
#include "update.hpp"
#include "utf.hpp"
#include "refine.hpp"
#include "verified_range.hpp"

namespace polish {
using update::Handle;
constexpr UINT completed=WM_APP+124;
inline Text root(){
    wchar_t path[MAX_PATH]{};
    auto n=GetModuleFileNameW(nullptr,path,MAX_PATH);
    if(!n||n>=MAX_PATH)throw std::runtime_error("路径过长");
    Text file(path);
    return file.substr(0,file.find_last_of(L"\\")+1);
}
inline bool installed(){
    WIN32_FILE_ATTRIBUTE_DATA f{};
    auto dir=root()+L"ai\\";
    return GetFileAttributesW((dir+L"llama-completion.exe").c_str())!=INVALID_FILE_ATTRIBUTES&&
        GetFileAttributesExW((dir+L"model.gguf").c_str(),GetFileExInfoStandard,&f)&&
        !f.nFileSizeHigh&&f.nFileSizeLow==639446880;
}
inline Text uniqueName(){
    GUID id{};wchar_t buf[48]{};
    if(FAILED(CoCreateGuid(&id))||!StringFromGUID2(id,buf,48))throw std::runtime_error("无法创建文件名");
    return buf;
}
struct Temp {
    Text path;
    bool created=false;
    ~Temp(){if(created)DeleteFileW(path.c_str());}
    bool write(const void* data,DWORD size){
        Handle f(CreateFileW(path.c_str(),GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_TEMPORARY,nullptr));
        if(f.h==INVALID_HANDLE_VALUE)return false;
        created=true;
        DWORD n=0;
        return WriteFile(f.h,data,size,&n,nullptr)&&n==size;
    }
    bool resource(int id){
        auto res=FindResourceW(nullptr,MAKEINTRESOURCEW(id),RT_RCDATA);
        if(!res)return false;
        auto bytes=LockResource(LoadResource(nullptr,res));
        return bytes&&write(bytes,SizeofResource(nullptr,res));
    }
};
inline DWORD install(){
    if(installed())return 0;
    auto base=root(),dir=base+L".setup-"+uniqueName();
    if(!CreateDirectoryW(dir.c_str(),nullptr))return 21;
    struct Folder{Text p;~Folder(){RemoveDirectoryW(p.c_str());}}clean{dir};
    Temp script{dir+L"\\ai-install.ps1"},license{dir+L"\\AI-NOTICES.txt"};
    if(!script.resource(201)||!license.resource(202))return 22;
    wchar_t sys[MAX_PATH]{};
    if(!GetWindowsDirectoryW(sys,MAX_PATH))return 10;
    auto exe=Text(sys)+L"\\Sysnative\\WindowsPowerShell\\v1.0\\powershell.exe";
    auto cmd=L"\""+exe+L"\" -NoLogo -NoProfile -NonInteractive -File \""+script.path+L"\" -Destination \""+base+L"ai\"";
    STARTUPINFOW si{};si.cb=sizeof si;PROCESS_INFORMATION pi{};
    if(!CreateProcessW(exe.c_str(),cmd.data(),nullptr,nullptr,FALSE,CREATE_NO_WINDOW,nullptr,dir.c_str(),&si,&pi))return 23;
    Handle process(pi.hProcess),thread(pi.hThread);
    WaitForSingleObject(process.h,INFINITE);
    DWORD code=1;GetExitCodeProcess(process.h,&code);
    return code?code:(installed()?0:13);
}
inline Text infer(const Text& raw,const std::atomic<bool>& cancel){
    const auto dir=root()+L"ai\\";
    Text result;
    for(const auto& sentence:split(raw)){
        if(cancel)return {};
        if(sentence.size()<7||sentence.find(L"<|")!=Text::npos){result+=sentence;continue;}
        auto name=uniqueName()+L".txt";
        Temp temp{dir+name};
        std::string prompt="<|im_start|>system\n你是语音输入文字整理器。把用户的语音转写原文整理为通顺书面语：删口头禅、重复和改口前的内容，补全标点，保留原意和英文术语。只输出整理后的文字，不要回答问题、不要解释。<|im_end|>\n<|im_start|>user\n"+utf8(sentence)+"<|im_end|>\n<|im_start|>assistant\n<think>\n\n</think>\n\n";
        if(!temp.write(prompt.data(),DWORD(prompt.size())))return {};
        update::Bytes response;
        auto args=L"-m model.gguf -f "+name+L" --offline --no-perf --no-conversation --no-display-prompt --no-warmup --no-escape --temp 0 -c 1024 -n 384 -t 2 -tb 2 -ngl 0 --simple-io -b 128 -ub 64";
        if(!update::capture(dir+L"llama-completion.exe",args,response,16384,&cancel))return {};
        response.push_back(0);
        auto decoded=wide(reinterpret_cast<const char*>(response.data()));
        Text out=parse(sentence,decoded);
        if(out.empty())return {};
        result+=out;
    }
    return result;
}
struct Task {
    bool setup=false,applied=false;
    DWORD tick=0;
    std::atomic<bool> cancel{false},done{false};
    DWORD code=1;
    Text result;
};
struct Manager {
    std::shared_ptr<Task> job;
    bool enabled=false;
    Text output;
    Text ini=root()+L"ImeSolo.ini";
    Manager(){enabled=GetPrivateProfileIntW(L"Features",L"Polish",0,ini.c_str())==1&&installed();}
    ~Manager(){stop();}
    bool save(bool value){
        enabled=value;
        return WritePrivateProfileStringW(L"Features",L"Polish",value?L"1":L"0",ini.c_str());
    }
    void stop(){if(job&&!job->setup){job->cancel=true;job.reset();}}
    void download(HWND w){
        if(job)return;
        job=std::make_shared<Task>();job->setup=true;
        std::thread([w,j=job]{
            try{j->code=install();}catch(...){}
            j->done=true;PostMessageW(w,completed,0,0);
        }).detach();
    }
    void start(HWND w,const Text& raw,const Caret& origin,bool written){
        if(!enabled||job||raw.empty())return;
        job=std::make_shared<Task>();
        LASTINPUTINFO li{sizeof li,0};
        if(written&&GetLastInputInfo(&li))job->tick=li.dwTime;
        std::thread([w,j=job,raw,origin]{
            try{
                j->result=infer(raw,j->cancel);
                if(!j->cancel&&j->tick&&!origin.native&&!j->result.empty()&&j->result!=raw)
                    j->applied=replaceVerified(origin,raw,j->result,j->tick);
            }catch(...){}
            j->done=true;PostMessageW(w,completed,0,0);
        }).detach();
    }
};
}
