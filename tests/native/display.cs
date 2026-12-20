// Disposable runner only. No registry persistence, no driver installation.
using System;
using System.Collections.Generic;
using System.Runtime.InteropServices;

public static class DisplayProbe {
    [StructLayout(LayoutKind.Sequential)]
    public struct Rect { public int left,top,right,bottom; }
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
    public struct Monitor {
        public int size;
        public Rect screen,work;
        public uint primary;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst=32)] public string device;
    }
    [StructLayout(LayoutKind.Explicit,Size=220)]
    struct Mode {
        [FieldOffset(68)] public ushort size;
        [FieldOffset(72)] public uint fields;
        [FieldOffset(168)] public uint bits;
        [FieldOffset(172)] public uint width;
        [FieldOffset(176)] public uint height;
    }
    // Windows' internal scale packets. Only use advertised relative steps.
    // A driver that cannot report limits is an unavailable test, never a pass.
    [StructLayout(LayoutKind.Sequential)]
    struct Header { public int kind,size; public uint low,high,source; }
    [StructLayout(LayoutKind.Sequential)]
    struct GetScale { public Header h; public int min,cur,max; }
    [StructLayout(LayoutKind.Sequential)]
    struct SetScale { public Header h; public int relative; }
    [StructLayout(LayoutKind.Sequential,CharSet=CharSet.Unicode)]
    struct Name { public Header h; [MarshalAs(UnmanagedType.ByValTStr,SizeConst=32)] public string value; }
    [StructLayout(LayoutKind.Explicit,Size=72)]
    struct Path {
        [FieldOffset(0)] public uint low;
        [FieldOffset(4)] public uint high;
        [FieldOffset(8)] public uint source;
    }
    [StructLayout(LayoutKind.Explicit,Size=64)] struct ModeInfo { [FieldOffset(0)] public int type; }
    delegate bool EnumProc(IntPtr handle,IntPtr dc,IntPtr rect,IntPtr data);
    [DllImport("user32.dll")] static extern bool EnumDisplayMonitors(IntPtr dc,IntPtr clip,EnumProc callback,IntPtr data);
    [DllImport("user32.dll")] static extern bool GetMonitorInfoW(IntPtr h,ref Monitor m);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern bool EnumDisplaySettingsW(string name,int index,ref Mode mode);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int ChangeDisplaySettingsExW(string name,ref Mode mode,IntPtr hwnd,uint flags,IntPtr data);
    [DllImport("user32.dll")] static extern int GetDisplayConfigBufferSizes(uint flags,out uint paths,out uint modes);
    [DllImport("user32.dll")] static extern int QueryDisplayConfig(uint flags,ref uint paths,[Out] Path[] p,ref uint modes,[Out] ModeInfo[] m,IntPtr topology);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref Name n);
    [DllImport("user32.dll")] static extern int DisplayConfigGetDeviceInfo(ref GetScale req);
    [DllImport("user32.dll")] static extern int DisplayConfigSetDeviceInfo(ref SetScale req);
    [DllImport("user32.dll")] public static extern IntPtr SetThreadDpiAwarenessContext(IntPtr ctx);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern bool ShowWindow(IntPtr h,int command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr h,IntPtr after,int x,int y,int w,int height,uint flags);
    public static Monitor[] Screens(){
        var result=new List<Monitor>();
        if(!EnumDisplayMonitors(IntPtr.Zero,IntPtr.Zero,(h,dc,r,x)=>{
            Monitor m=new Monitor { size=Marshal.SizeOf(typeof(Monitor)) };
            if(!GetMonitorInfoW(h,ref m))return false;
            result.Add(m);return true;
        },IntPtr.Zero)||result.Count==0)throw new Exception("Cannot enumerate displays");
        result.Sort((a,b)=>b.primary.CompareTo(a.primary));
        return result.ToArray();
    }
    public static void MoveForeground(int index){
        var rc=Screens()[index].work;
        var w=GetForegroundWindow();
        ShowWindow(w,9);
        if(!SetWindowPos(w,IntPtr.Zero,rc.left+16,rc.top+16,rc.right-rc.left-32,rc.bottom-rc.top-32,0x14))
            throw new Exception("Editor positioning failed");
    }
    static Mode original;
    static string device;
    static bool resolutionChanged;
    static GetScale prior;
    static bool scaleChanged;
    public static string Enlarge(){
        device=Screens()[0].device;
        original=new Mode{size=220};
        if(!EnumDisplaySettingsW(device,-1,ref original))return "Mode unavailable";
        if(original.width>=1920 && original.height>=1080)return "Already large";
        Mode best=original;
        for(int i=0;i<4096;i++){
            Mode m=new Mode{size=220};
            if(!EnumDisplaySettingsW(device,i,ref m))break;
            if(m.width>2560||m.height>1600||m.bits!=original.bits||
               m.width<original.width||m.height<original.height||m.width*m.height<=best.width*best.height)continue;
            m.fields=0x180000; // width + height
            if(ChangeDisplaySettingsExW(device,ref m,IntPtr.Zero,2,IntPtr.Zero)==0)best=m;
        }
        if(best.width==original.width&&best.height==original.height)return "No larger mode";
        int rc=ChangeDisplaySettingsExW(device,ref best,IntPtr.Zero,0,IntPtr.Zero);
        resolutionChanged=rc==0;
        return "Mode "+best.width+"x"+best.height+" rc="+rc;
    }
    static GetScale QueryScale(){
        uint n,m;
        int rc=GetDisplayConfigBufferSizes(2,out n,out m);
        if(rc!=0||n==0||n>128||m>1024)throw new Exception("Display config unavailable: "+rc);
        var inputs=new Path[n];
        rc=QueryDisplayConfig(2,ref n,inputs,ref m,new ModeInfo[m],IntPtr.Zero);
        if(rc!=0)throw new Exception("Display topology unavailable: "+rc);
        for(int i=0;i<n;i++){
            var p=inputs[i];
            var name=new Name { h=new Header {kind=1,size=84,low=p.low,high=p.high,source=p.source} };
            if(DisplayConfigGetDeviceInfo(ref name)!=0||name.value!=device)continue;
            var g=new GetScale{h=name.h};g.h.kind=-3;g.h.size=32;
            rc=DisplayConfigGetDeviceInfo(ref g);
            if(rc!=0||g.min>g.cur||g.max<g.cur||g.min< -12||g.max>12)throw new Exception("Scale unavailable: "+rc);
            return g;
        }
        throw new Exception("No matching display path");
    }
    static int Request(GetScale g,int step){
        var q=new SetScale{h=g.h,relative=step};q.h.kind=-4;q.h.size=24;
        return DisplayConfigSetDeviceInfo(ref q);
    }
    public static string Increase(){
        prior=QueryScale();
        int step=Math.Min(prior.min+2,prior.max);
        string limits="min="+prior.min+" cur="+prior.cur+" max="+prior.max;
        if(step<=prior.cur)return limits+" no larger step";
        int rc=Request(prior,step);
        scaleChanged=rc==0;
        return limits+" requested="+step+" rc="+rc;
    }
    public static bool Restore(){
        bool ok=true;
        try{
            if(scaleChanged){
                ok=Request(prior,prior.cur)==0;
                System.Threading.Thread.Sleep(1300);
                ok=ok&&QueryScale().cur==prior.cur;
            }
        } finally {
            if(resolutionChanged){
                original.fields=0x180000;
                if(ChangeDisplaySettingsExW(device,ref original,IntPtr.Zero,0,IntPtr.Zero)!=0)ok=false;
            }
        }
        return ok;
    }
}
