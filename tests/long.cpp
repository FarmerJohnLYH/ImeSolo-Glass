#include "capture.hpp"
#include "segments.hpp"
#include "live.hpp"
#include <cstring>
#include <iostream>
struct Editor{
    size_t size=0;
    bool patch(const std::wstring& before,size_t keep,const std::wstring& tail){
        assert(before.size()==size);
        size=keep+tail.size();
        return true;
    }
};
int main(){
    Microphone mic;
    mic.start();
    Live<Editor> out;
    out.active=true;
    Segments s;
    unsigned long long n=0;
    unsigned blocks=0,segments=0;
    constexpr int frames=60*60*25;
    std::wstring text;
    auto consume=[&](const void* p,unsigned count){
        if(count==142){n+=count;return;}
        assert(count==1280);
        auto value=static_cast<const unsigned char*>(p)[0];
        assert(value==blocks%256);
        short pcm[640];
        std::fill(pcm,pcm+640,short(blocks%800<500?700:0));
        if(s.push(pcm,count))++segments;
        n+=count;
        if(++blocks%25==0){
            text+=L"今天开会。";
            assert(out.apply(text));
        }
    };
    for(int i=0;i<frames;++i){
        feed(i%256);
        if(i%150==149)mic.drain(consume);
    }
    mic.finish(consume);
    assert(n==3600ull*32000+142&&blocks==frames);
    assert(segments>=250 && out.target.size==18000 && out.shown==text);
    std::cout<<blocks<<" frames / "<<n<<" bytes / "<<segments<<" turns / "<<out.target.size<<" chars OK\n";
}
