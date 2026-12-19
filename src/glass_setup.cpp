// One-shot appearance tool for the unmodified, installed iFlyIME 3.0.1756.
// Only the resource archive is touched. Never enumerate user profiles.
#include <windows.h>
#include <shlobj.h>
#include <wincrypt.h>
#include <objbase.h>
#include <string>
#include <vector>
#include <cstring>
#include <stdexcept>
using W=std::wstring;
using S=std::string;
static constexpr auto original=L"db5403759566a793e72d661e38dd22bf976928179561d50fe8c4cb73d306af07";
static void require(bool ok,int code){ if(!ok)throw code; }
static W hashFile(const W& p){
    auto flags=GetFileAttributesW(p.c_str());
    require(flags!=INVALID_FILE_ATTRIBUTES && !(flags&(FILE_ATTRIBUTE_REPARSE_POINT|FILE_ATTRIBUTE_DIRECTORY)),11);
    HANDLE f=CreateFileW(p.c_str(),GENERIC_READ,FILE_SHARE_READ|FILE_SHARE_DELETE,nullptr,OPEN_EXISTING,FILE_ATTRIBUTE_NORMAL,nullptr);
    require(f!=INVALID_HANDLE_VALUE,12);
    DWORD n=GetFileSize(f,nullptr);
    if(n<1024 || n>10*1024*1024){CloseHandle(f);throw 13;}
    std::vector<BYTE> b(n);
    DWORD r=0;bool ok=ReadFile(f,b.data(),n,&r,nullptr) && r==n;CloseHandle(f);
    BYTE d[32]{}; DWORD l=sizeof d;
    require(ok&&CryptHashCertificate2(L"SHA256",0,nullptr,b.data(),n,d,&l),14);
    W out;
    for(auto c:d){out+=L"0123456789abcdef"[c>>4]; out+=L"0123456789abcdef"[c&15];}
    return out;
}
template<class T> struct Com{
    T* p=nullptr;
    Com()=default;
    Com(const Com&)=delete;
    ~Com(){if(p)p->Release();}
    T* operator->(){return p;}
};
static constexpr DWORD mode=STGM_READWRITE|STGM_SHARE_EXCLUSIVE;
static void write(IStream* stream,const void* bytes,ULONG n){
    ULARGE_INTEGER size{};size.QuadPart=n;ULONG done=0;
    require(SUCCEEDED(stream->Seek({},STREAM_SEEK_SET,nullptr))&&SUCCEEDED(stream->SetSize(size)),31);
    require(SUCCEEDED(stream->Write(bytes,n,&done)) && done==n && SUCCEEDED(stream->Commit(STGC_DEFAULT)),32);
}
static void replace(S& s,const S& from,const S& to){
    auto start=s.find(from);require(start!=S::npos&&s.find(from,start+from.size())==S::npos,34);
    s.replace(start,from.size(),to);
}
static void layout(IStorage* storage,bool button){
    Com<IStream> stream;
    require(SUCCEEDED(storage->OpenStream(button?L"Style.xml":L"StatusWnd.xml",nullptr,mode,0,&stream.p)),35);
    STATSTG info{};require(SUCCEEDED(stream->Stat(&info,STATFLAG_NONAME))&&info.cbSize.QuadPart<1024*1024,36);
    S s(info.cbSize.LowPart,'\0');ULONG n=0;
    require(SUCCEEDED(stream->Read(s.data(),s.size(),&n))&&n==s.size(),37);
    if(button){
        auto start=s.find("<Config name=\"statusButton\"");
        auto end=s.find("</Config>",start);require(start!=S::npos&&end!=S::npos,38);
        auto block=s.substr(start,end-start);
        replace(block,"name=\"size\" value=\"27,27\"","name=\"size\" value=\"23,23\"");
        replace(block,"name=\"fixImgSize\" value=\"22,22\"","name=\"fixImgSize\" value=\"19,19\"");
        replace(block,"name=\"textureOffset\" value=\"0,1\"","name=\"textureOffset\" value=\"0,0\"");
        s.replace(start,end-start,block);
    }else{
        replace(s,"146,29","121,25");replace(s,"146, 29","121, 25");
        replace(s,"size=\"27,27\"","size=\"23,23\"");replace(s,"5,0,0,0","2,0,0,0");
        replace(s,"alphaWin=\"false\"","alphaWin=\"true\"");
        replace(s,"3,3,10,10","11,11,16,16");
        replace(s,"DRAWMODE_NORMAL","DRAWMODE_STRETCH");
    }
    write(stream.p,s.data(),s.size());
}
static void style(const W& file){
    Com<IStorage> root;require(SUCCEEDED(StgOpenStorage(file.c_str(),nullptr,mode,nullptr,0,&root.p)),20);
    struct Asset {const wchar_t *group,*file;int id;};
    static const Asset art[]={
#include "art.inc"
    };
    layout(root.p,true);
    for(auto name:{L"CanidateFrame",L"StatusFrame",L"Voice"}){
        Com<IStorage> group;
        require(SUCCEEDED(root->OpenStorage(name,nullptr,mode,nullptr,0,&group.p)),21);
        if(!wcscmp(name,L"StatusFrame"))layout(group.p,false);
        for(auto& a:art){
            if(wcscmp(name,a.group))continue;
            auto res=FindResourceW(nullptr,MAKEINTRESOURCEW(a.id),RT_RCDATA);require(res,22);
            auto bytes=LockResource(LoadResource(nullptr,res));auto n=SizeofResource(nullptr,res);
            require(bytes&&n>20,23);
            Com<IStream> stream;
            require(SUCCEEDED(group->OpenStream(a.file,nullptr,mode,0,&stream.p)),a.id);
            // Preserve the installed watermark at the top right of both candidate bitmaps.
            if(wcsstr(a.file,L".bmp")){
                std::vector<BYTE> old(n),blended((BYTE*)bytes,(BYTE*)bytes+n); ULONG read=0;
                require(SUCCEEDED(stream->Read(old.data(),n,&read))&&read==n&&n>54&&
                        !memcmp(old.data(),blended.data(),54),40);
                int scale=wcsstr(a.file,L"@2x")?2:1;
                int stride=(57*3*scale+3)&~3,rows=62*scale;
                require(n==DWORD(54+stride*rows),41);
                for(int y=scale;y<27*scale;y++)for(int x=26*scale;x<56*scale;x++){
                    int off=54+(rows-1-y)*stride+x*3;
                    for(int k=0;k<3;k++)blended[off+k]=BYTE((int(blended[off+k])*old[off+k]+127)/255);
                }
                write(stream.p,blended.data(),n);
            }else write(stream.p,bytes,n);
        }
        require(SUCCEEDED(group->Commit(STGC_DEFAULT)),24);
    }
    require(SUCCEEDED(root->Commit(STGC_DEFAULT)),25);
}
static void run(const W& cmd){
    wchar_t dir[MAX_PATH]{};
    require(SUCCEEDED(SHGetFolderPathW(nullptr,CSIDL_PROGRAM_FILESX86,nullptr,SHGFP_TYPE_CURRENT,dir)),10);
    W root=dir;
    for(auto sub:{L"\\iFlytek",L"\\iFlyIME",L"\\3.0.1756",L"\\resource"}){
        root+=sub;DWORD a=GetFileAttributesW(root.c_str());
        require(a!=INVALID_FILE_ATTRIBUTES && (a&FILE_ATTRIBUTE_DIRECTORY)&&!(a&FILE_ATTRIBUTE_REPARSE_POINT),10);
    }
    const auto file=root+L"\\default.dat",prefix=file+L".ImeSolo.";
    auto live=hashFile(file);
    const bool restore=live!=original;
    auto backup=prefix+live+L".bak";
    if(restore)require(GetFileAttributesW(backup.c_str())!=INVALID_FILE_ATTRIBUTES && hashFile(backup)==original,15);
    if(!cmd.empty()){if(restore!=(cmd==L"--restore"))return;}
    else if(MessageBoxW(nullptr,restore?L"恢复讯飞原版外观？\n\n会先核对备份。账号、词库及按键设置保持不变。":
       L"应用小型玻璃栏和浅色候选框？\n\n将备份并替换讯飞 3.0.1756 的界面资源 default.dat。再次运行可还原。账号、词库及程序文件保持不变。",
       L"ImeSolo Glass",MB_YESNO|MB_ICONQUESTION|MB_DEFBUTTON2)!=IDYES)return;
    W temp=prefix+std::to_wstring(GetCurrentProcessId())+L".tmp";
    require(CopyFileW((restore?backup:file).c_str(),temp.c_str(),TRUE),16);
    try{
        require(hashFile(temp)==original,17);
        if(!restore){
            style(temp);
            auto changed=hashFile(temp);require(changed!=original,18);
            backup=prefix+changed+L".bak";
            if(!CopyFileW(file.c_str(),backup.c_str(),TRUE))require(GetLastError()==ERROR_FILE_EXISTS,19);
            require(hashFile(backup)==original,19);
        }
        require(hashFile(file)==live,26);
        require(MoveFileExW(temp.c_str(),file.c_str(),MOVEFILE_REPLACE_EXISTING|MOVEFILE_WRITE_THROUGH),27);
        if(restore)DeleteFileW(backup.c_str());
    }catch(...){DeleteFileW(temp.c_str());throw;}
    if(cmd.empty())MessageBoxW(nullptr,restore?L"已恢复。下次登录 Windows 后生效。":L"已应用。下次登录 Windows 后生效。再次打开 Glass 可还原。",L"ImeSolo Glass",MB_OK);
}
int WINAPI wWinMain(HINSTANCE,HINSTANCE,PWSTR args,int){
    W cmd=args;
    if(!cmd.empty()&&cmd!=L"--apply"&&cmd!=L"--restore")return 2;
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_SYSTEM32);
    if(FAILED(CoInitializeEx(nullptr,COINIT_APARTMENTTHREADED)))return 3;
    int status=0;
    try{run(cmd);}catch(int code){status=code;}catch(...){status=99;}
    CoUninitialize();
    if(status&&cmd.empty()){
        W msg=status==10?L"未找到默认目录中的讯飞输入法 3.0.1756。":
           status==15?L"版本、资源或备份不匹配。已保留现有外观。":
           L"无法更改外观。请切换至其他输入法、关闭讯飞设置后重试。";
        MessageBoxW(nullptr,(msg+L"\n错误码 "+std::to_wstring(status)).c_str(),L"ImeSolo Glass",MB_OK|MB_ICONWARNING);
    }
    return status;
}
