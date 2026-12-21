#pragma once
#include <windows.h>

// Save the initial region and restore it only to the same process.
struct WindowClip {
    HWND window{};
    DWORD owner{};
    HRGN saved{};
    void release(){
        if(!window)return;
        DWORD p=0;
        if(!GetWindowThreadProcessId(window,&p)||p!=owner||!SetWindowRgn(window,saved,TRUE)){
            if(saved)DeleteObject(saved);
        }
        window=nullptr;saved=nullptr;
    }
    bool apply(HWND w,DWORD expected){
        if(w!=window)release();
        if(!w)return true;
        RECT box{};
        if(window&&GetWindowRgnBox(w,&box)==NULLREGION)return true;
        DWORD p=0;
        if(!GetWindowThreadProcessId(w,&p)||p!=expected)return false;
        HRGN prior=CreateRectRgn(0,0,1,1);
        if(!prior)return false;
        if(GetWindowRgn(w,prior)<=NULLREGION){DeleteObject(prior);prior=nullptr;}
        HRGN empty=CreateRectRgn(0,0,0,0);
        if(!empty||!SetWindowRgn(w,empty,TRUE)){
            if(empty)DeleteObject(empty);
            if(prior)DeleteObject(prior);
            return false;
        }
        if(saved)DeleteObject(saved);
        saved=prior;window=w;owner=expected;return true;
    }
};
