#pragma once
#include "glass.hpp"
class Hud {
#ifdef IMESOLO_TEST
    friend struct KeyProbe;
#endif
    glass::Surface surface;
    bool compact=false,clear=true;
    int level=0,w=0,h=0;
    float scale=1;
    std::wstring label,hint,line;
    POINT origin{};
    void position(){
        HWND target=GetForegroundWindow();
        auto work=glass::work(target);
        // Query the popup on the destination monitor, not the target app's DPI mode.
        if(MonitorFromWindow(hwnd,MONITOR_DEFAULTTONEAREST)!=MonitorFromWindow(target,MONITOR_DEFAULTTONEAREST))
            SetWindowPos(hwnd,nullptr,work.left+2,work.top+2,0,0,SWP_NOSIZE|SWP_NOACTIVATE|SWP_NOZORDER);
        scale=GetDpiForWindow(hwnd)/96.f;if(scale<1)scale=1;
        int W=int(w*scale),H=int(h*scale);
        origin={(work.left+work.right-W)/2,work.bottom-H-LONG(24*scale)};
        GUITHREADINFO gui{};gui.cbSize=sizeof gui;
        if(GetGUIThreadInfo(0,&gui) && gui.hwndCaret){
            RECT r=gui.rcCaret;
            MapWindowPoints(gui.hwndCaret,nullptr,reinterpret_cast<POINT*>(&r),2);
            InflateRect(&r,12,10);
            RECT bar{origin.x,origin.y,origin.x+W,origin.y+H},overlap{};
            if(IntersectRect(&overlap,&bar,&r))origin.y=work.top+LONG(24*scale);
        }
    }
    bool render(){
        using namespace glass;
        return surface.draw(hwnd,origin,w,h,scale,[&](Canvas& c){
            if(!compact){
                c.box(3,4,w-6,h-5,19,0x20153845);
                c.fade(3,2,w-6,h-6,19,0xfffbfefe,0xffe9f6f5);
                c.box(3,2,w-6,h-6,19,0,0xffffffff);
                c.text(label,18,7,162,24,13,teal,true);
                c.text(hint,160,7,w-179,24,12,muted,false,2);
                c.text(line,18,31,w-36,27,14,ink);
                return;
            }
            // Transparent empty pixels; no screen capture or background blur loop.
            bool busy=label==L"转写中";
            const float width=w-12;
            if(clear)for(int i=1;i<=4;i++)c.box(6-i,8-i,width+2*i,40+2*i,22+i,0,0x0c143340);
            c.fade(6,6,width,40,20,clear?0xbaffffff:0xffffffff,clear?0x82d3f2f0:0xffedf6f6);
            c.box(6,6,width,40,20,0,0xcdffffff,1.15f);
            c.box(7,7,width-2,38,19,0,0x2c72989e,.8f);
            c.wave(33,26,.74f,0xff007a68,busy?3:level);
            c.line(57,18,57,34,0x55749092,1);
            c.text(label,62,5,74,42,15,0xff092d34,true,1);
            if(busy){
                for(int i=0;i<3;i++)c.box(143+7*i,24,4,4,2,teal);
            }else{
                c.box(139,13,w-159,26,9,0x79ffffff,0xbaffffff);
                c.text(hint,139,12,w-159,28,13,ink,true,1);
            }
        });
    }
    bool display(){
        clear=glass::transparency();
        position();
        return render()&&SetWindowPos(hwnd,HWND_TOPMOST,0,0,0,0,SWP_NOMOVE|SWP_NOSIZE|SWP_NOACTIVATE|SWP_SHOWWINDOW)&&IsWindowVisible(hwnd)&&!IsIconic(hwnd);
    }
  public:
    HWND hwnd{};
    bool listen(const std::wstring& key,bool finishing=false){
        KillTimer(hwnd,1);compact=true;level=0;
        label=finishing?L"转写中":L"听写中";hint=key;
        w=finishing?180:199+int((std::max)(size_t(2),key.size())-2)*9;
        h=54;return display();
    }
    void meter(int next){
        if(!compact||!IsWindowVisible(hwnd)||level==next)return;
        level=next;render();
    }
    void show(std::wstring title,std::wstring help,std::wstring body,int ms){
        KillTimer(hwnd,1);compact=false;
        label=std::move(title);hint=std::move(help);line=std::move(body);
        w=402;h=72;display();if(ms)SetTimer(hwnd,1,ms,nullptr);
    }
    void paint(){ValidateRect(hwnd,nullptr);}
};
