#pragma once
#include <windows.h>
#include <string>
#include <vector>
namespace ifly {
using W=std::wstring;
inline W folder(){
    // Locate the actual 32-bit vendor control panel, not a name from PATH.
    wchar_t buf[MAX_PATH]{};DWORD size=sizeof buf;
    std::vector<W> roots;
    if(RegGetValueW(HKEY_LOCAL_MACHINE,L"SOFTWARE\\iFly Info Tek\\iFlyIME",L"Install_Dir_Ver2",
        RRF_SUBKEY_WOW6432KEY|RRF_RT_REG_SZ,nullptr,buf,&size)==ERROR_SUCCESS&&buf[0])roots.push_back(buf);
    DWORD n=ExpandEnvironmentStringsW(L"%ProgramFiles%\\iFlytek\\iFlyIME",buf,MAX_PATH);
    if(n&&n<=MAX_PATH)roots.push_back(buf);
    for(auto path:roots){
        if(path.size()<3||path[1]!=L':'||path[2]!=L'\\')continue;
        if(path.back()!=L'\\')path+=L'\\';
        for(auto sub:{L"",L"3.0.1756\\"}){
            auto dir=path+sub;
            if(GetFileAttributesW((dir+L"iFlyIMEConfig.exe").c_str())!=INVALID_FILE_ATTRIBUTES&&
               GetFileAttributesW((dir+L"iFlyTsfIme.dll").c_str())!=INVALID_FILE_ATTRIBUTES)return dir;
        }
    }
    return {};
}
enum Action{account=301,correct,lexicon,keys,speech,voiceWords,voicePhrase};
inline const wchar_t* args(int action){
    switch(action){
        case account:return L"--select 0";
        case correct:return L"--select 1";
        case lexicon:return L"--select 2";
        case keys:return L"--select 3";
        case speech:return L"--select 5";
        case voiceWords:return L"--select 5 --scroll 1 --tab 0";
        case voicePhrase:return L"--select 5 --scroll 1 --tab 1";
        default:return nullptr;
    }
}
inline void add(HMENU menu,UINT flags){
    if(folder().empty())return;
    auto group=CreatePopupMenu();
    AppendMenuW(group,0,account,L"账号与词库同步");
    AppendMenuW(group,0,lexicon,L"拼音词库与个性短语");
    AppendMenuW(group,0,correct,L"拼音与智能纠错");
    AppendMenuW(group,0,keys,L"原版按键");
    AppendMenuW(group,MF_SEPARATOR,0,nullptr);
    AppendMenuW(group,0,speech,L"语音设置");
    AppendMenuW(group,0,voiceWords,L"个人语音词库");
    AppendMenuW(group,0,voicePhrase,L"语音个性短语");
    AppendMenuW(menu,flags|MF_POPUP,UINT_PTR(group),L"讯飞输入法");
}
}
