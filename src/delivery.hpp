#pragma once
#include "caret.hpp"

// Keep only the newest cumulative result. A held modifier or a transient
// focus change must not discard any of its not-yet-delivered suffix.
struct Delivery {
    Live<Caret> live;
    std::wstring pending,unconfirmed;
    bool waiting=false;
    void begin(){
        unconfirmed.clear();
        live=Live<Caret>{};
        live.active=live.target.accepts();
        clear();
    }
    void clear(){pending.clear();waiting=false;}
    void offer(std::wstring text){
        pending=std::move(text);
        waiting=true;
        retry();
    }
    void retry(){
        if(!waiting)return;
        auto& t=live.target;
        auto& shown=live.shown;
        if(t.verifyLater){
            if(!t.committed(unconfirmed))return;
            t.verifyLater=false;
            live.active=true;
            shown=std::move(unconfirmed);
        }
        if(!live.active||pending==shown){clear();return;}
        if(!t.same()||Target::modified())return;
        if(t.native){
            // Do not replay EM_REPLACESEL if a timed-out edit may have succeeded.
            if(t.start<0&&shown.empty()&&!(GetWindowLongPtrW(t.edit,GWL_STYLE)&ES_READONLY))
                t.start=t.pos();
            if(t.start<0||t.pos()!=int(t.start+shown.size()))return;
            if(!live.apply(pending)&&t.verifyLater){unconfirmed=pending;return;}
        }else{
            // Generic editors consume only committed, append-only text.
            if(pending.compare(0,shown.size(),shown)!=0){clear();return;}
            while(shown.size()<pending.size()){
                size_t pos=shown.size();
                size_t n=(std::min)(size_t(256),pending.size()-pos);
                if(pos+n<pending.size()&&IS_HIGH_SURROGATE(pending[pos+n-1]))--n;
                bool partial=false;
                if(!t.type(pending.substr(pos,n),&partial)){
                    if(partial){live.active=false;clear();}
                    return;
                }
                shown.append(pending,pos,n);
            }
        }
        clear();
    }
};
