#pragma once
#include "caret.hpp"
#include <objbase.h>
#include <oleauto.h>
#include <uiautomation.h>

// A UIA range must prove both *where* and *what* will be replaced. An
// unrelated selection with identical contents is never a valid target.
namespace ime_verified {
template<class T> struct Ptr {
    T* p=nullptr;
    Ptr()=default;
    Ptr(const Ptr&)=delete;
    ~Ptr(){if(p)p->Release();}
    T* operator->() const{return p;}
};
struct Apartment {
    HRESULT hr=CoInitializeEx(nullptr,COINIT_MULTITHREADED);
    ~Apartment(){if(SUCCEEDED(hr))CoUninitialize();}
};
using Range=IUIAutomationTextRange;
inline bool one(IUIAutomationTextPattern* pattern,Ptr<Range>& r){
    Ptr<IUIAutomationTextRangeArray> all;
    int n=0;
    return pattern->GetSelection(&all.p)==S_OK&&all.p&&
        all->get_Length(&n)==S_OK&&n==1&&all->GetElement(0,&r.p)==S_OK&&r.p;
}
inline bool sameRange(Range* a,Range* b){
    BOOL equal=FALSE;
    return a->Compare(b,&equal)==S_OK&&equal;
}
inline bool exact(Range* r,const std::wstring& raw){
    BSTR s=nullptr;
    auto hr=r->GetText(int(raw.size()+1),&s);
    bool ok=hr==S_OK&&s&&SysStringLen(s)==raw.size()&&
            std::char_traits<wchar_t>::compare(s,raw.data(),raw.size())==0;
    SysFreeString(s);
    return ok;
}
inline bool editable(Range* r){
    // UIA_IsReadOnlyAttributeId is missing in some MinGW header versions.
    constexpr TEXTATTRIBUTEID readOnly=40015;
    VARIANT v{};
    bool ok=r->GetAttributeValue(readOnly,&v)==S_OK&&
            V_VT(&v)==VT_BOOL&&V_BOOL(&v)==VARIANT_FALSE;
    VariantClear(&v);
    return ok;
}
inline bool plain(const std::wstring& text){
    if(text.empty()||text.size()>8192)return false;
    for(size_t i=0;i<text.size();++i){
        auto ch=text[i];
        if(ch<32||ch==127||IS_LOW_SURROGATE(ch))return false;
        if(IS_HIGH_SURROGATE(ch)&&(++i==text.size()||!IS_LOW_SURROGATE(text[i])))return false;
    }
    return true;
}
} // namespace ime_verified

// Invoke on a worker thread. Snapshot lastInputTick after the final dictation
// input has arrived, before starting the asynchronous polish request.
inline bool replaceVerified(const Caret& origin,const std::wstring& raw,
                            const std::wstring& polished,DWORD lastInputTick){
    using namespace ime_verified;
    auto still=[&](){
        LASTINPUTINFO info{sizeof info,0};
        return origin.same()&&!Target::modified()&&GetLastInputInfo(&info)&&
               info.dwTime==lastInputTick;
    };
    if(origin.native||!origin.accepts()||!plain(raw)||!plain(polished)||
       raw==polished||!lastInputTick||!still())return false;
    Apartment apartment;
    if(FAILED(apartment.hr))return false;
    Ptr<IUIAutomation2> uia;
    if(CoCreateInstance(__uuidof(CUIAutomation8),nullptr,CLSCTX_INPROC_SERVER,
                        IID_PPV_ARGS(&uia.p))!=S_OK||!uia.p||
       uia->put_AutoSetFocus(FALSE)!=S_OK||uia->put_ConnectionTimeout(500)!=S_OK||
       uia->put_TransactionTimeout(500)!=S_OK)return false;

    Ptr<IUIAutomationElement> field;
    int pid=0;
    BOOL password=TRUE,enabled=FALSE;
    if(uia->GetFocusedElement(&field.p)!=S_OK||!field.p||
       field->get_CurrentProcessId(&pid)!=S_OK||DWORD(pid)!=origin.pid||
       field->get_CurrentIsPassword(&password)!=S_OK||password||
       field->get_CurrentIsEnabled(&enabled)!=S_OK||!enabled)return false;
    auto focused=[&](){
        Ptr<IUIAutomationElement> current;
        BOOL equal=FALSE,hasFocus=FALSE;
        return still()&&uia->GetFocusedElement(&current.p)==S_OK&&current.p&&
            uia->CompareElements(field.p,current.p,&equal)==S_OK&&equal&&
            current->get_CurrentHasKeyboardFocus(&hasFocus)==S_OK&&hasFocus&&still();
    };
    Ptr<IUIAutomationTextPattern> pattern;
    if(field->GetCurrentPatternAs(UIA_TextPatternId,IID_PPV_ARGS(&pattern.p))!=S_OK||
       !pattern.p||!focused())return false;
    Ptr<Range> caret,span;
    int difference=1,moved=0;
    if(!one(pattern.p,caret)||
       caret->CompareEndpoints(TextPatternRangeEndpoint_Start,caret.p,
            TextPatternRangeEndpoint_End,&difference)!=S_OK||difference!=0||
       caret->Clone(&span.p)!=S_OK||!span.p||
       span->MoveEndpointByUnit(TextPatternRangeEndpoint_Start,TextUnit_Character,
            -int(raw.size()),&moved)!=S_OK||moved!=-int(raw.size())||
       !editable(span.p)||!exact(span.p,raw))return false;

    // Allocate once before selecting. One input batch avoids exposing a
    // half-written string between separate calls, even for longer results.
    std::vector<INPUT> keys(polished.size()*2);
    for(size_t i=0;i<keys.size();++i){
        keys[i].type=INPUT_KEYBOARD;
        keys[i].ki.wScan=polished[i/2];
        keys[i].ki.dwFlags=KEYEVENTF_UNICODE|(i%2?KEYEVENTF_KEYUP:0);
    }
    Ptr<Range> before;
    if(!one(pattern.p,before)||!sameRange(caret.p,before.p)||!exact(span.p,raw)||
       !focused()||span->Select()!=S_OK)return false;
    auto ourSelection=[&](){
        Ptr<Range> selected;
        return one(pattern.p,selected)&&sameRange(span.p,selected.p)&&
            exact(selected.p,raw)&&focused();
    };
    // A renderer can expose the old caret momentarily. Wait only while it
    // still reports the initial zero-length selection. Never alter a new one.
    const auto until=GetTickCount64()+120;
    while(!ourSelection()){
        Ptr<Range> current;
        if(!still()||!one(pattern.p,current))return false;
        if(sameRange(span.p,current.p)&&exact(current.p,raw)&&focused())break;
        if(GetTickCount64()>=until||!sameRange(caret.p,current.p))return false;
        Sleep(10);
    }
    UINT sent=SendInput(UINT(keys.size()),keys.data(),sizeof(INPUT));
    if(!sent&&ourSelection())caret->Select();
    return sent==keys.size();
}
