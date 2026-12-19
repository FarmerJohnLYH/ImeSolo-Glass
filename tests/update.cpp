// Run only in an empty test directory with fixture.exe and fixture.txt.
#include "update.hpp"
#include <cstdio>
#include <io.h>
#include <fcntl.h>
#include <cassert>
using namespace update;
int wmain(int argc,wchar_t** argv){
    if(argc>1){
        assert(argc>=7&&W(argv[1])==L"api");
        bool meta=W(argv[4]).find(L"releases/latest")!=W::npos;
        if(meta)assert(W(argv[6]).find(L"\"ImeSolo-3.0.1756.exe\"")!=W::npos);
        else assert(W(argv[4]).find(L"assets/12345")!=W::npos);
        _setmode(_fileno(stdout),_O_BINARY);
        auto f=fopen(meta?"fixture.txt":"fixture.exe","rb");assert(f);
        char buf[8192];while(auto n=fread(buf,1,sizeof buf,f))fwrite(buf,1,n,stdout);
        fclose(f);return 0;
    }
    setvbuf(stdout,nullptr,_IONBF,0);
    wchar_t file[MAX_PATH]{};GetModuleFileNameW(nullptr,file,MAX_PATH);
    W exe=file;
    if(exe.substr(exe.find_last_of(L'\\')+1)!=L"UpdateTest.exe")return 10;
    Download d;
    assert(check(L"",d)==NoClient);
    assert(check(exe,d)==Latest);
    assert(check(exe,d,{9,0,0})==Latest);
    puts("OK no client, equal, downgrade");
    auto result=check(exe,d,{1,4,1});
    printf("check=%d bytes=%u\n",result,unsigned(d.data.size()));
    if(result!=Ready)return 11;
    d.data.back()^=1;assert(install(exe,d.data,d.hash)==Invalid);d.data.back()^=1;
    puts("OK corrupted update refused");
    auto status=install(exe,d.data,d.hash);
    printf("install=%d winerr=%lu\n",status,GetLastError());
    return status==Ready?0:12;
}
