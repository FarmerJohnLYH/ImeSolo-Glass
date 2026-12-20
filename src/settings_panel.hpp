#pragma once
#include "glass.hpp"

// All measurements are in DIPs. The panel only draws to the layered surface
// when its contents change. There is no blur pass, animation or idle timer.
namespace settings_ui {
using glass::Canvas;
using glass::Ink;
constexpr Ink text=0xff152337, muted=0xff50657d, accent=0xff007568;
constexpr Ink highlight=0xff08aa97, divider=0x387693b3, disabled=0xff687d92;

inline void shell(Canvas& c,bool translucent){
    for(int i=1;i<=9;++i)c.box(11-i,12-i,382+2*i,480+2*i,23+i,0,0x10153557);
    c.fade(11,9,382,482,23,translucent?0xeaf3faff:0xfff3faff,
          translucent?0xe0bdd8fb:0xffc8e2fa,42);
    c.fade(11,9,382,482,23,0x0042cad3,0x5881ede6,130);
    c.fade(11,9,382,482,23,0x45ffffff,0x00ffffff,90);
    c.box(11,9,382,482,23,0,0xebffffff,1.3f);
    c.box(13,11,378,478,21,0,0x55ffffff);
    c.wave(51,41,1.f,highlight);
    c.text(L"增强设置",78,16,91,49,20,text,true);
    c.line(177,32,177,50,0x72728ca6,1);
    c.text(L"ImeSolo",190,17,110,48,16,muted);
}

inline void card(Canvas& c,int y,int h,int line){
    c.box(23,y+2,358,h,17,0x0d48689c);
    c.fade(23,y,358,h,17,0xadffffff,0x76f4f9ff,22);
    c.box(23,y,358,h,17,0,0xc2ffffff,1.1f);
    c.line(42,line,362,line,divider,1);
}

inline void toggle(Canvas& c,int y,bool on,bool enabled,bool pressed){
    const int x=315;
    c.fade(x,y-13,50,26,13, !enabled?0xffc5d1df:on?0xff00b3a0:0xff9db1c5,
                             !enabled?0xffd3dee9:on?0xff00998c:0xffb3c7d9,85);
    c.box(x,y-13,50,26,13,0,0x38ffffff);
    int left=x+(on?25:3),w=22;
    if(pressed){if(on)left-=3;w+=3;}
    c.box(left-1,y-10,w+2,23,11,0x2343657d);
    c.fade(left,y-11,w,22,11,0xffffffff,enabled?0xfff4f7ff:0xffeef4f9);
}
inline void keyboard(Canvas& c,int y){
    c.box(43,y-7,23,14,3,0,text,1.6f);
    for(int j=0;j<4;++j)c.box(46+j*5,y-3,2,2,1,text);
    c.line(51,y+3,58,y+3,text,1.5f);
}
inline void chip(Canvas& c,int y){
    c.box(46,y-8,16,16,2.5f,0,text,1.6f);
    for(int i=-4;i<=4;i+=4){
        c.line(54+i,y-11,54+i,y-8,text);
        c.line(54+i,y+8,54+i,y+11,text);
        c.line(43,y+i,46,y+i,text);
        c.line(62,y+i,65,y+i,text);
    }
}
inline void windowIcon(Canvas& c,int y){
    c.box(43,y-9,23,18,4,0,text,1.6f);
    for(int i=-1;i<=1;++i)c.box(53+i*6,y-5,2.5f,2.5f,1.25f,text);
}
inline void sparkle(Canvas& c,float x,float y,float r){
    using namespace Gdiplus;
    GraphicsPath p;
    float d=r*.8f;
    p.AddBezier(x-r,y,x-r+d,y,x,y-r+d,x,y-r);
    p.AddBezier(x,y-r,x,y-r+d,x+r-d,y,x+r,y);
    p.AddBezier(x+r,y,x+r-d,y,x,y+r-d,x,y+r);
    p.AddBezier(x,y+r,x,y+r-d,x-r+d,y,x-r,y);
    Pen pen(Color(text),1.5f);
    pen.SetLineJoin(LineJoinRound);
    c.g.DrawPath(&pen,&p);
}
inline void sparkles(Canvas& c,int y){
    sparkle(c,49,y-2,5.6f);sparkle(c,58,y-8,3);sparkle(c,60,y+4,6.6f);
    c.box(51,y+7,2,2,1,text);
}
inline void gear(Canvas& c,int y,Ink color){
    using namespace Gdiplus;
    PointF outer[32];
    for(int i=0;i<32;i++){
        float a=(i+.5f)*3.14159265f/16.f;
        float r=(i%4==0||i%4==3)?11.f:8.5f;
        outer[i]={54+r*std::cos(a),y+r*std::sin(a)};
    }
    Pen p(Color(color),1.6f);
    p.SetLineJoin(LineJoinRound);c.g.DrawPolygon(&p,outer,32);
    c.box(50,y-4,8,8,4,0,color,1.6f);
}
inline void external(Canvas& c,int y,Ink color){
    c.line(357,y-8,364,y-8,color);c.line(364,y-8,364,y-1,color);
    c.line(355,y+1,364,y-8,color);
    c.line(353,y-7,348,y-7,color);c.line(348,y-7,348,y+8,color);
    c.line(348,y+8,363,y+8,color);c.line(363,y+8,363,y+3,color);
}
inline void pencil(Canvas& c,int y,Ink color){
    c.line(346,y+8,347,y+4,color);c.line(346,y+8,350,y+7,color);
    c.line(347,y+4,359,y-8,color);c.line(350,y+7,362,y-5,color);
    c.line(359,y-8,362,y-5,color);c.line(356,y-5,359,y-2,color);
}
}
