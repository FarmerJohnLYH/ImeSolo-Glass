#include "../src/live.hpp"
#include <cassert>
#include <iostream>
struct Checked {
    bool valid=true;
    std::wstring typed;
    int count=0;
    bool patch(const std::wstring& before,size_t n,const std::wstring& add){
        if(!valid || typed!=before) return false;
        ++count;
        typed.replace(n,typed.size()-n,add);
        return true;
    }
};
int main(){
    Live<Checked> a;
    a.active=true;
    for(auto s:{L"立",L"立法",L"立法",L"立法机观",L"立法机关",L"立法机关采纳了第二种意见。"}){
        assert(a.apply(s));assert(a.target.typed==s);
    }
    assert(a.target.count==5);
    assert(a.apply(L""));assert(a.target.typed.empty());
    assert(a.apply(L"普通话"));a.target.valid=false;
    assert(!a.apply(L"普通话测试"));a.target.valid=true;assert(!a.apply(L"新内容"));
    assert(a.target.typed==L"普通话");
    Live<Checked> b;b.active=true;
    assert(b.apply(L"用户"));b.target.typed=L"用户编辑";
    assert(!b.apply(L"用戶"));assert(b.target.typed==L"用户编辑");
    std::cout<<"live delta, repeated draft, correction, cancel, focus, edit: OK\n";
}
