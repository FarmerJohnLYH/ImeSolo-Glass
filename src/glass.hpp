#pragma once
#include <windows.h>
#include <objidl.h>
#include <gdiplus.h>
#include <string>
#include <algorithm>
#include <cmath>
#include <cwchar>

namespace glass {
using namespace Gdiplus;
using Str=std::wstring;
struct Startup {
    ULONG_PTR token{};
    Startup(){GdiplusStartupInput opts;GdiplusStartup(&token,&opts,nullptr);}
    ~Startup(){if(token)GdiplusShutdown(token);}
};
inline bool transparency(){
    HIGHCONTRASTW hc{};
    hc.cbSize=sizeof hc;
    if(SystemParametersInfoW(SPI_GETHIGHCONTRAST,sizeof hc,&hc,0)&&(hc.dwFlags&HCF_HIGHCONTRASTON))return false;
    DWORD on=1,n=sizeof on;
    RegGetValueW(HKEY_CURRENT_USER,L"Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize",
                 L"EnableTransparency",RRF_RT_REG_DWORD,nullptr,&on,&n);
    return on!=0;
}
inline const wchar_t* family(){
    static const wchar_t* name=[] {
        for(auto n:{L"Microsoft YaHei UI",L"Microsoft YaHei",L"WenQuanYi Micro Hei",L"SimHei"}){
            FontFamily f(n); if(f.IsAvailable())return n;
        }
        return L"Segoe UI";
    }();
    return name;
}
using Ink=unsigned;
constexpr Ink ink=0xff102d36, muted=0xff4c6670, teal=0xff006c60;
struct Canvas {
    Graphics& g;
    static void rounded(GraphicsPath& p,float x,float y,float w,float h,float r){
        float d=(std::min)(2*r,(std::min)(w,h));
        p.AddArc(x,y,d,d,180,90);p.AddArc(x+w-d,y,d,d,270,90);
        p.AddArc(x+w-d,y+h-d,d,d,0,90);p.AddArc(x,y+h-d,d,d,90,90);p.CloseFigure();
    }
    void box(float x,float y,float w,float h,float r,Ink fill,Ink border=0,float stroke=1){
        GraphicsPath p;rounded(p,x,y,w,h,r);
        if(fill){SolidBrush b{Color(fill)};g.FillPath(&b,&p);}
        if(border){Pen pen(Color(border),stroke);g.DrawPath(&pen,&p);}
    }
    void fade(float x,float y,float w,float h,float r,Ink top,Ink bottom,float deg=90){
        GraphicsPath p;rounded(p,x,y,w,h,r);
        LinearGradientBrush b(RectF(x-1,y-1,w+2,h+2),Color(top),Color(bottom),deg);
        g.FillPath(&b,&p);
    }
    void line(float x,float y,float a,float b,Ink color,float width=1.5f){
        Pen p(Color(color),width);p.SetStartCap(LineCapRound);p.SetEndCap(LineCapRound);g.DrawLine(&p,x,y,a,b);
    }
    void text(const Str& s,float x,float y,float w,float h,float size,Ink color,
              bool bold=false,int align=0){
        if(s.empty())return;
        Font f(family(),size,bold?FontStyleBold:FontStyleRegular,UnitPixel);
        Font fallback(L"Segoe UI",size,FontStyleRegular,UnitPixel);
        SolidBrush b{Color(color)};
        StringFormat fmt;
        fmt.SetFormatFlags(StringFormatFlagsNoWrap);
        fmt.SetTrimming(StringTrimmingEllipsisCharacter);
        fmt.SetAlignment(align==1?StringAlignmentCenter:align==2?StringAlignmentFar:StringAlignmentNear);
        fmt.SetLineAlignment(StringAlignmentCenter);
        g.DrawString(s.c_str(),int(s.size()),f.GetLastStatus()==Ok?&f:&fallback,RectF(x,y,w,h),&fmt,&b);
    }
    void wave(float cx,float cy,float scale,Ink color,int level=8){
        const int peak[]{4,9,14,8,5};
        for(int i=0;i<5;++i){
            float a=scale*(2+peak[i]*(level+1)/11.f);
            line(cx+scale*(i-2)*7,cy-a,cx+scale*(i-2)*7,cy+a,color,scale*4);
        }
    }
    void check(float x,float y,Ink color){
        line(x-4,y,x-1,y+3,color,2);line(x-1,y+3,x+5,y-4,color,2);
    }
};
// A single premultiplied DIB lets the rim, surface and text use different opacity.
struct Surface {
    HDC dc{};
    HBITMAP dib{};
    HGDIOBJ old{};
    void* pixels{};
    int w=0,h=0;
    Surface()=default;
    Surface(const Surface&)=delete;
    ~Surface(){clear();}
    void clear(){
        if(dc&&old)SelectObject(dc,old);
        if(dib)DeleteObject(dib);
        if(dc)DeleteDC(dc);
        old=nullptr;dib=nullptr;dc=nullptr;pixels=nullptr;
    }
    bool resize(int width,int height) {
        if(dc&&w==width&&h==height)return true;
        clear();w=width;h=height;
        BITMAPINFO info{};
        auto& b=info.bmiHeader;
        b.biSize=sizeof b;b.biWidth=w;b.biHeight=-h;b.biPlanes=1;b.biBitCount=32;b.biCompression=BI_RGB;
        dc=CreateCompatibleDC(nullptr);
        dib=CreateDIBSection(dc,&info,DIB_RGB_COLORS,&pixels,nullptr,0);
        if(!dc||!dib||!pixels){clear();return false;}
        old=SelectObject(dc,dib);
        return true;
    }
    template<class Draw> bool draw(HWND hwnd,POINT pt,int width,int height,float scale,Draw paint){
        if(!resize(int(width*scale+.5f),int(height*scale+.5f)))return false;
        {
            Bitmap bmp(w,h,4*w,PixelFormat32bppPARGB,(BYTE*)pixels);
            Graphics g(&bmp);g.Clear(Color(0,0,0,0));
            g.SetSmoothingMode(SmoothingModeAntiAlias);
            g.SetTextRenderingHint(TextRenderingHintAntiAliasGridFit);
            g.ScaleTransform(scale,scale);
            Canvas c{g};paint(c);
        }
        SIZE sz{w,h};POINT origin{};
        BLENDFUNCTION blend{AC_SRC_OVER,0,255,AC_SRC_ALPHA};
        return UpdateLayeredWindow(hwnd,nullptr,&pt,&sz,dc,&origin,0,&blend,ULW_ALPHA)!=FALSE;
    }
};
inline RECT work(HWND target){
    MONITORINFO m{};m.cbSize=sizeof m;
    GetMonitorInfoW(MonitorFromWindow(target,MONITOR_DEFAULTTONEAREST),&m);
    return m.rcWork;
}
}
