// Used only by levels.ps1 on an empty GitHub-hosted Windows desktop.
// The only token we restrict is the test harness's own. No account changes.
using System;
using System.ComponentModel;
using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Security.Principal;
using System.Text;
using System.Threading;

public static class LevelCheck {
    [StructLayout(LayoutKind.Sequential)] struct Group { public IntPtr sid; public uint attr; }
    [StructLayout(LayoutKind.Sequential)] struct Startup {
        public int cb; public IntPtr reserved,desktop,title;
        public int x,y,width,height,cols,rows,fill,flags;
        public short show,reservedLength;
        public IntPtr reservedBytes,input,output,error;
    }
    [StructLayout(LayoutKind.Sequential)] struct Child { public IntPtr process,thread; public int pid,tid; }
    [DllImport("kernel32.dll")] static extern bool CloseHandle(IntPtr handle);
    [DllImport("kernel32.dll")] static extern bool GetExitCodeProcess(IntPtr h,out uint code);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr window);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr window,out Rect r);
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int left,top,right,bottom; }
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool OpenProcessToken(IntPtr proc,int access,out IntPtr token);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool GetTokenInformation(IntPtr token,int cls,IntPtr data,int size,out int used);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool SetTokenInformation(IntPtr token,int cls,ref Group label,int size);
    [DllImport("advapi32.dll", SetLastError=true)] static extern bool CreateRestrictedToken(IntPtr original, uint flags, int disabledCount,IntPtr disabled,
        int removeCount,IntPtr remove,int restrictCount,IntPtr restrict,out IntPtr result);
    [DllImport("advapi32.dll", CharSet=CharSet.Unicode, SetLastError=true)] static extern bool CreateProcessAsUserW(
        IntPtr token,string file,StringBuilder command,IntPtr pa,IntPtr ta,bool inherit,int flags,IntPtr env,string wd,ref Startup si,out Child child);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr GetPropW(IntPtr win,string name);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint key,uint map);

    static void Require(bool ok,string operation) {
        if(!ok)throw new Win32Exception(Marshal.GetLastWin32Error(),operation+" failed, Win32="+Marshal.GetLastWin32Error());
    }
    public static int ForegroundPid(){
        int pid;GetWindowThreadProcessId(GetForegroundWindow(),out pid);return pid;
    }
    public static int ShellPid(){
        var bar=FindWindow("Shell_TrayWnd",null);
        int pid=0;if(bar!=IntPtr.Zero)GetWindowThreadProcessId(bar,out pid);
        return pid;
    }
    public static int TrayPid() {
        var owner=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        int pid=0;if(owner!=IntPtr.Zero)GetWindowThreadProcessId(owner,out pid);
        return pid;
    }
    public static int Integrity(int pid){
        using(var process=Process.GetProcessById(pid)){
            IntPtr token;Require(OpenProcessToken(process.Handle,8,out token),"Query token");
            var buf=Marshal.AllocHGlobal(256);
            try{
                int n;
                Require(GetTokenInformation(token,25,buf,256,out n),"Read integrity label");
                var sid=new SecurityIdentifier(Marshal.ReadIntPtr(buf));
                var s=sid.Value.Split('-');
                return int.Parse(s[s.Length-1]);
            }finally{Marshal.FreeHGlobal(buf);CloseHandle(token);}
        }
    }
    static byte[] Bytes(string value){
        var sid=new SecurityIdentifier(value);
        var data=new byte[sid.BinaryLength];sid.GetBinaryForm(data,0);return data;
    }
    public static Process Medium(string app,string args){
        if(Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")!="github-hosted" ||
           !Path.IsPathFullyQualified(app) || (Path.GetFileName(app)!="Kiro.exe" && Path.GetFileName(app)!="ImeSolo.exe"))
            throw new InvalidOperationException("Expected an isolated application fixture");
        IntPtr source=IntPtr.Zero,childToken=IntPtr.Zero;
        IntPtr desktop=Marshal.StringToHGlobalUni(@"winsta0\default");
        var label=Bytes("S-1-16-8192");
        var medium=GCHandle.Alloc(label,GCHandleType.Pinned);
        try{
            using(var myself=Process.GetCurrentProcess()) {
                // Query, duplicate, assign primary and adjust default on the new token.
                Require(OpenProcessToken(myself.Handle,0x8B,out source),"Own token");
            }
            // Isolate the integrity boundary. Retain the runner’s group ACLs and logon desktop.
            Require(CreateRestrictedToken(source,1,0,IntPtr.Zero,0,IntPtr.Zero,0,IntPtr.Zero,out childToken),"Restrict own token");
            var target=new Group{sid=medium.AddrOfPinnedObject(),attr=0x20};
            Require(SetTokenInformation(childToken,25,ref target,Marshal.SizeOf<Group>()+label.Length),"Set medium integrity");
            var si=new Startup{cb=Marshal.SizeOf<Startup>(),desktop=desktop};
            var command=new StringBuilder("\""+app+"\" "+args);
            Child info;
            Require(CreateProcessAsUserW(childToken,app,command,IntPtr.Zero,IntPtr.Zero,false,0,IntPtr.Zero,Path.GetDirectoryName(app),ref si,out info),"Start medium fixture");
            try{
                var result=Process.GetProcessById(info.pid);
                _=result.Handle; // retain a handle to read the exit code if startup fails
                return result;
            }
            catch {
                if(GetExitCodeProcess(info.process,out uint code)&&code!=259)
                    throw new InvalidOperationException("Child exited during startup, code=0x"+code.ToString("X8"));
                throw;
            }
            finally{CloseHandle(info.thread);CloseHandle(info.process);}
        }finally{
            medium.Free();Marshal.FreeHGlobal(desktop);
            if(childToken!=IntPtr.Zero)CloseHandle(childToken);
            if(source!=IntPtr.Zero)CloseHandle(source);
        }
    }
    static void Key(byte key,bool release){keybd_event(key,(byte)MapVirtualKeyW(key,0),release?2u:0u,UIntPtr.Zero);}
    public static bool NoticeVisible(int ime,int editor,IntPtr original){
        var owner=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        return owner!=IntPtr.Zero && TrayPid()==ime && GetForegroundWindow()==original &&
               ForegroundPid()==editor && GetPropW(owner,"ImeSolo.PermissionBlocked").ToInt64()==editor &&
               IsWindowVisible(owner) && GetWindowRect(owner,out Rect rect) &&
               rect.right-rect.left>1 && rect.bottom-rect.top>1;
    }
    public static bool Denied(int ime,int editor,IntPtr original){
        var owner=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        if(original!=GetForegroundWindow()||TrayPid()!=ime||ForegroundPid()!=editor||GetPropW(owner,"ImeSolo.PermissionBlocked")!=IntPtr.Zero)
            throw new Exception("Unexpected starting focus or stale refusal");
        try{Key(0xA4,false);Key(0x71,false);Thread.Sleep(115);}
        finally{Key(0x71,true);Key(0xA4,true);}
        for(int i=0;i<100;i++){
            if(GetForegroundWindow()!=original||ForegroundPid()!=editor)throw new Exception("Foreground moved");
            if(GetPropW(owner,"ImeSolo.PermissionBlocked").ToInt64()==editor)return true;
            Thread.Sleep(25);
        }
        return false;
    }
}
