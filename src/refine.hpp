#pragma once
#include <string>
#include <vector>
#include <algorithm>
namespace polish {
using Text=std::wstring;
inline Text terms(const Text& t){
    Text r;
    for(auto c:t){
        if((c>=L'a'&&c<=L'z')||(c>=L'A'&&c<=L'Z')||(c>=L'0'&&c<=L'9')||
            c==L'%'||c==L'不'||c==L'没'||c==L'无'||c==L'否'||c==L'别')r+=c;
    }
    return r;
}
inline bool safe(const Text& raw,const Text& out){
    return !out.empty()&&out.size()*2>=raw.size()&&out.size()<=raw.size()*13/10+3&&
        out.find_first_of(L"\n\r<>")==Text::npos&&terms(raw)==terms(out);
}
inline std::vector<Text> split(const Text& s){
    std::vector<Text> parts;
    for(size_t pos=0;pos<s.size();){
        size_t end=(std::min)(s.size(),pos+200);
        if(end<s.size()){
            auto b=s.find_last_of(L"。！？；，",end-1);
            if(b!=Text::npos&&b>=pos+50)end=b+1;
            if(s[end-1]>=0xd800&&s[end-1]<=0xdbff)--end;
        }
        parts.push_back(s.substr(pos,end-pos));pos=end;
    }
    return parts;
}
inline Text parse(const Text& src,Text out){
    // Windows llama-completion emits ANSI color codes even when redirected.
    for(size_t pos=0;(pos=out.find(L"\x1b[",pos))!=Text::npos;){
        auto end=out.find_first_not_of(L"0123456789;",pos+2);
        if(end==Text::npos||out[end]!=L'm'||end-pos>24)return {};
        out.erase(pos,end-pos+1);
    }
    if(out.find(L'\x1b')!=Text::npos)return {};
    auto first=out.find_first_not_of(L" \t\r\n");
    if(first==Text::npos)return {};
    out=out.substr(first,out.find_last_not_of(L" \t\r\n")-first+1);
    const Text marker=L"[end of text]";
    if(out.size()<=marker.size()||out.compare(out.size()-marker.size(),marker.size(),marker))return {};
    out.resize(out.size()-marker.size());
    out.resize(out.find_last_not_of(L" \t\r\n")+1);
    return safe(src,out)?out:src;
}
}
