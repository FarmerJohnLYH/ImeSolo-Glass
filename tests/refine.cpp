#include "refine.hpp"
#include <cassert>
#include <iostream>
int main(){
    using namespace polish;
    assert(parse(L"那个今天我们开会。",L"\x1b[33m\x1b[0m今天我们开会。 [end of text]\r\n")==L"今天我们开会。");
    assert(parse(L"原文",L"\x1b[2J改动 [end of text]").empty());
    assert(parse(L"那个今天我们开会。",L"今天我们开会。 [end of text]\r\n")==L"今天我们开会。");
    assert(!safe(L"不允许删除。",L"允许删除。"));
    assert(!safe(L"采样率16kHz",L"采样率48kHz"));
    assert(!safe(L"看一下SGLang的PR",L"看一下这个PR"));
    assert(safe(L"采样率16kHz",L"采样率 16 kHz"));
    assert(parse(L"原文",L"截断").empty());
    Text test(1000,L'中'),joined;test.insert(189,L"。");
    for(auto& part:split(test)){assert(part.size()<=200);joined+=part;}
    assert(test==joined);
    std::cout<<"Polish: preserve qualifiers, numbers, terms, split and incomplete output OK\n";
}
