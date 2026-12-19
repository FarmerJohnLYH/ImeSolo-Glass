#pragma once
#include "input.hpp"
#include "live.hpp"

struct Caret : Target {
    HWND edit=info.hwndFocus;
    bool native=false;
    int start=-1;
    bool msg(UINT id, WPARAM a, LPARAM b, DWORD_PTR& out) const {
        return SendMessageTimeoutW(edit,id,a,b,SMTO_ABORTIFHUNG|SMTO_BLOCK,40,&out)!=0;
    }
    int pos() const {
        DWORD_PTR val{};
        if (!msg(EM_GETSEL,0,0,val) || LOWORD(val)!=HIWORD(val) || LOWORD(val)==65535) return -1;
        return LOWORD(val);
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
        int end=start+int(old.size());
        if (start<0 || start+keep+tail.size()>=65535 || pos()!=end) return false;
        DWORD_PTR out{};
        if (keep<old.size()) {
            if (!msg(WM_GETTEXTLENGTH,0,0,out) || out>65535 || out<DWORD_PTR(end)) return false;
            std::wstring buf(out+1,0);
            if (!msg(WM_GETTEXT,buf.size(),LPARAM(buf.data()),out) || out<DWORD_PTR(end) ||
                buf.compare(start,old.size(),old)!=0 || !same() || pos()!=end) return false;
            if (!msg(EM_SETSEL,start+keep,end,out)) return false;
            if (!msg(EM_GETSEL,0,0,out) || LOWORD(out)!=start+keep || HIWORD(out)!=end) return false;
        }
        if (!same() || !msg(EM_REPLACESEL,TRUE,LPARAM(tail.c_str()),out)) return false;
        return pos()==int(start+keep+tail.size());
    }
};
