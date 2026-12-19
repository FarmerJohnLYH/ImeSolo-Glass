#pragma once
#include <string>

// Edits must be confined to an already verified span.
template<class Sink> struct Live {
    Sink target;
    std::wstring shown;
    bool active=false;
    bool apply(const std::wstring& next) {
        if (!active) return false;
        if (next==shown) return true;
        size_t n=0;
        while (n<shown.size() && n<next.size() && shown[n]==next[n]) ++n;
        if (n && n<shown.size() && shown[n-1]>=0xd800 && shown[n-1]<=0xdbff) --n;
        if (next.size()>8192 || !target.patch(shown,n,next.substr(n))) return active=false;
        shown=next;
        return true;
    }
};
