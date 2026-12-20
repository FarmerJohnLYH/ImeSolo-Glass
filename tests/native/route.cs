using System;
using System.Threading;
using System.Text;
using System.Runtime.InteropServices;

// Real context menu: post Shell's callback only. Never inject command IDs.
public static class RouteUI {
    struct R { public int x,y,r,b; }
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string name);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out int pid);
    [DllImport("user32")] static extern bool GetWindowRect(IntPtr h,out R rc);
    [DllImport("user32")] static extern bool GetMenuItemRect(IntPtr h,IntPtr m,int i,out R rc);
    [DllImport("user32")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
    [DllImport("user32")] static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32")] static extern bool PostMessage(IntPtr h,int msg,IntPtr w,IntPtr l);
    [DllImport("user32")] static extern IntPtr SendMessageTimeout(IntPtr h,int msg,IntPtr w,IntPtr l,uint flags,uint ms,out IntPtr result);
    [DllImport("user32")] static extern int GetMenuItemCount(IntPtr m);
    [DllImport("user32")] static extern uint GetMenuItemID(IntPtr m,int index);
    [DllImport("user32")] static extern uint GetMenuState(IntPtr m,uint index,uint flags);
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern int GetMenuString(IntPtr m,uint i,StringBuilder s,int size,uint flags);
    [DllImport("user32")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32")] static extern IntPtr WindowFromPoint(long xy);
    [DllImport("user32")] static extern IntPtr GetAncestor(IntPtr hwnd,int flag);
    [DllImport("user32")] static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr u);
    static int pid;
    static IntPtr tray;
    static IntPtr Own(string cls,bool visible=true){
        IntPtr h=FindWindow(cls,null);
        int p;
        return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out p)!=0 && p==pid &&
            (!visible || IsWindowVisible(h)) ? h : IntPtr.Zero;
    }
    static IntPtr Await(string cls,bool visible=true){
        for(int i=0;i<100;i++){
            IntPtr w=Own(cls,visible); if(w!=IntPtr.Zero)return w;
            Thread.Sleep(70);
        }
        throw new Exception("Missing "+cls);
    }
    static void Click(IntPtr win,int x,int y,bool right) {
        if(!SetCursorPos(x,y))throw new Exception("SetCursorPos failed");
        Thread.Sleep(130);
        if(GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2)!=win)throw new Exception("Click target obscured");
        mouse_event(right?8u:2u,0,0,0,UIntPtr.Zero); Thread.Sleep(55);
        mouse_event(right?16u:4u,0,0,0,UIntPtr.Zero); Thread.Sleep(420);
    }
    public static void Start(int id){
        pid=id; tray=Await("ImeSolo.LocalEvaluation.Tray",false);
        Await("ImeSolo.Orb"); Thread.Sleep(480);
    }
    public static void Close(long window,int expected){
        IntPtr w=new IntPtr(window); int p;
        if(GetWindowThreadProcessId(w,out p)==0 || p!=expected ||
           !PostMessage(w,16,IntPtr.Zero,IntPtr.Zero))throw new Exception("Wrong close target");
        for(int i=0;i<45 && IsWindowVisible(w);i++)Thread.Sleep(90);
        if(IsWindowVisible(w))throw new Exception("Window did not close");
        Thread.Sleep(420);
    }
    public static void Stop(){Close(tray.ToInt64(),pid);}
    public static long Editor(){
        IntPtr h=Await("ImeSolo.Keys");
        Thread.Sleep(330);
        if(GetForegroundWindow()!=h)throw new Exception("Keyboard editor is not foreground");
        return h.ToInt64();
    }
    public static bool Enhanced(){return Own("ImeSolo.Keys")!=IntPtr.Zero;}
    public static void Document(long hwnd){
        IntPtr h=new IntPtr(hwnd); R r;
        if(!GetWindowRect(h,out r))throw new Exception("Notepad missing");
        Click(h,r.x+160,r.y+166,false);
        if(GetForegroundWindow()!=h)throw new Exception("Document not foreground");
    }
    public static void Orb(){
        IntPtr h=Await("ImeSolo.Orb"); R r;
        if(!GetWindowRect(h,out r)||r.r-r.x!=24||r.b-r.y!=24)throw new Exception("Unexpected orb dimensions");
        Click(h,r.x+12,r.y+12,true);
    }
    static IntPtr popup,menu;
    public static bool Open(){
        AllowSetForegroundWindow(pid);
        SetCursorPos(290,190);
        if(!PostMessage(tray,0x8001,(IntPtr)1,(IntPtr)0x205))throw new Exception("Shell event failed");
        popup=Await("#32768");
        Thread.Sleep(320);
        if(SendMessageTimeout(popup,0x1e1,IntPtr.Zero,IntPtr.Zero,2,1000,out menu)==IntPtr.Zero ||
           menu==IntPtr.Zero)throw new Exception("Missing HMENU");
        int index=Item(11);
        Item(5); Item(302);
        return (GetMenuState(menu,(uint)index,0x400)&8)!=0;
    }
    static int Item(uint id){
        for(int i=0;i<GetMenuItemCount(menu);i++) if(GetMenuItemID(menu,i)==id){
            uint state=GetMenuState(menu,(uint)i,0x400);
            if((state&3)!=0)throw new Exception("Disabled item "+id);
            return i;
        }
        throw new Exception("Missing item "+id);
    }
    public static string Select(uint id){
        int i=Item(id);
        var title=new StringBuilder(180);
        if(GetMenuString(menu,(uint)i,title,title.Capacity,0x400)==0)throw new Exception("Menu label missing");
        R r;
        if(!GetMenuItemRect(IntPtr.Zero,menu,i,out r))throw new Exception("No item rectangle");
        Click(popup,(r.r+r.x)/2,(r.b+r.y)/2,false);
        return title.ToString();
    }
}
