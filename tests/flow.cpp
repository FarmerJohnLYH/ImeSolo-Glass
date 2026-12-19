#include "engine.hpp"
#include "wav.hpp"
#include "live.hpp"
#include <cstdio>
// Trace exactly what would be sent to a verified, appendable text range.
struct Trace {
    unsigned ms=0;
    bool patch(const std::wstring& old, size_t n, const std::wstring& delta){
        std::printf("audio_ms=%u remove=%u append=%s\n",ms,unsigned(old.size()-n),utf8(delta).c_str());
        std::fflush(stdout);
        return true;
    }
};
int wmain(int argc,wchar_t** argv){
    if(argc<2)return 1;
    FILE* file=_wfopen(argv[1],L"rb");if(!file)return 2;
    esr::Engine decoder;
    decoder.load();decoder.begin();
    Live<Trace> live;live.active=true;
    unsigned bytes=0;auto start=GetTickCount64();unsigned scale=argc>2?10:1;
    streamWav(file,[&](const void* pcm,unsigned n){
        bytes+=n;
        live.target.ms=bytes/32;
        auto due=start+scale*live.target.ms;auto now=GetTickCount64();
        if(now<due) Sleep(DWORD(due-now));
        decoder.feed(pcm,n);
        auto t=decoder.preview();
        if(!t.empty())live.apply(t);
    });
    fclose(file);
    puts("INPUT_END");
    bool partial=!live.shown.empty();
    auto t=decoder.finish();
    live.apply(t);
    printf("output=%s\n",utf8(live.shown).c_str());
    return partial && live.shown==t && !t.empty()?0:3;
}
