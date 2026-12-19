#pragma once
#include <windows.h>
#include "wav.hpp"
#include <vector>
struct ReplayMic {
    HANDLE event=CreateEventW(nullptr,TRUE,TRUE,nullptr);
    std::vector<char> data;
    void start(){
        wchar_t path[MAX_PATH]{};GetModuleFileNameW(nullptr,path,MAX_PATH);
        wcscpy(wcsrchr(path,L'\\')+1,L"input.wav");
        auto f=_wfopen(path,L"rb");if(!f)throw std::runtime_error("missing fixture");
        streamWav(f,[&](const void* v,unsigned n){auto p=static_cast<const char*>(v);data.insert(data.end(),p,p+n);});
        fclose(f);
    }
    HANDLE ready(){return event;}
    template<class Sink>void drain(Sink&& sink){
        ResetEvent(event);
        for(size_t i=0;i<data.size();i+=1280)sink(data.data()+i,(std::min)(size_t(1280),data.size()-i));
        data.clear();
        HANDLE e=OpenEventW(EVENT_MODIFY_STATE,FALSE,L"Local\\ImeSoloFixtureEnd");
        SetEvent(e);CloseHandle(e);
    }
    template<class Sink>void finish(Sink&& sink){if(!data.empty())drain(sink);}
    ~ReplayMic(){CloseHandle(event);}
};
