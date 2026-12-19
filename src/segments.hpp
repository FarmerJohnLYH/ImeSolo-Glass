#pragma once
#include <cstdint>

// PCM16 mono 16 kHz. All decisions are on read-only samples. The decoder
// receives every original byte exactly once, including the quiet tail.
struct Segments {
    unsigned bytes=0,quiet=0;
    bool push(const void* data,unsigned count){
        bytes+=count;
        if(bytes<2*32000)return false;
        auto p=static_cast<const int16_t*>(data);
        unsigned long long power=0;
        for(unsigned i=0;i<count/2;i+=4)power+=int(p[i])*int(p[i]);
        quiet=power<=96ull*96*((count+7)/8)?quiet+count:0;
        if(quiet<520*32 && bytes<14*32000)return false;
        bytes=quiet=0;
        return true;
    }
};
