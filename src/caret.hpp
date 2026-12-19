#pragma once
#include "input.hpp"
#include "live.hpp"

struct Caret : Target {
    HWND edit=info.hwndFocus;
    bool native=false;
    bool verifyLater=false;
    bool committed(const std::wstring& text)const{
        auto after=int(start+text.size());DWORD_PTR n=0;
        if(!same()||pos()!=after||!msg(WM_GETTEXTLENGTH,0,0,n)||n<DWORD_PTR(after)||n>8*1024*1024)return false;
        std::wstring buf(n+1,0);
        return msg(WM_GETTEXT,buf.size(),LPARAM(buf.data()),n)&&n>=DWORD_PTR(after)&&
              buf.compare(start,text.size(),text)==0&&same()&&pos()==after;
    }
    int start=-1;
    bool msg(UINT id, WPARAM a, LPARAM b, DWORD_PTR& out) const {
        return SendMessageTimeoutW(edit,id,a,b,SMTO_ABORTIFHUNG|SMTO_BLOCK,id==EM_REPLACESEL?1000:150,&out)!=0;
    }
    bool selection(DWORD& a,DWORD& b) const {
        DWORD_PTR ignored{};
        a=b=MAXDWORD;
        return msg(EM_GETSEL,WPARAM(&a),LPARAM(&b),ignored)&&a<=b&&b<=INT_MAX;
    }
    int pos() const {
        DWORD a,b;
        return selection(a,b)&&a==b?int(a):-1;
    }
    bool same() const {
        Target t;
        return t.accepts() && t.window==window && t.info.hwndFocus==edit && t.thread==thread && t.pid==pid;
    }
    Caret() {
        wchar_t name[64]{};
        GetClassNameW(edit,name,64);
        native=!_wcsicmp(name,L"Edit") && IsWindowUnicode(edit);
        if (native && accepts() && !(GetWindowLongPtrW(edit,GWL_STYLE)&ES_READONLY)) start=pos();
    }
    bool patch(const std::wstring& old,size_t keep,const std::wstring& tail) {
        if (!same()) return false;
        // Unknown controls have no verifiable draft range. Never send Backspace.
        if (!native) return keep==old.size() && type(tail);
        if(start<0||old.size()>size_t(INT_MAX-start)||keep>old.size()||
           tail.size()>size_t(INT_MAX-start)-keep)return false;
        int end=start+int(old.size());
        if (pos()!=end) return false;
        DWORD_PTR out{};
        if (keep<old.size()) {
            if (!msg(WM_GETTEXTLENGTH,0,0,out) || out>8*1024*1024 || out<DWORD_PTR(end)) return false;
            std::wstring buf(out+1,0);
            if (!msg(WM_GETTEXT,buf.size(),LPARAM(buf.data()),out) || out<DWORD_PTR(end) ||
                buf.compare(start,old.size(),old)!=0 || !same() || pos()!=end) return false;
            if (!msg(EM_SETSEL,start+keep,end,out)) return false;
            DWORD a,b;
            if (!selection(a,b) || a!=start+keep || b!=DWORD(end)) return false;
        }
        if (!same()) return false;
        // Cold font loading can block a classic Edit beyond the send timeout.
        // Do not resend the edit. Delivery rechecks the exact range on its timer.
        verifyLater=!msg(EM_REPLACESEL,TRUE,LPARAM(tail.c_str()),out) ||
                    pos()!=int(start+keep+tail.size());
        return !verifyLater;
    }
};
