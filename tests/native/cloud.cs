// Offline companion for cloud.ps1. No traffic interception or raw recordings.
// WinMM sees only the isolated virtual cable. Only the new test Edit is read.
using System;
using System.Runtime.InteropServices;
using System.IO;
using System.Diagnostics;
using System.Threading;
using System.Text;
using System.Collections.Generic;
using System.Net.NetworkInformation;

public sealed class CloudProbe {
    [StructLayout(LayoutKind.Sequential,Pack=2)]
    struct Format {public ushort fmt,channels; public uint rate,bytes; public ushort align,bits,extra;}
    [StructLayout(LayoutKind.Sequential)]
    struct Header {public IntPtr data;public uint bytes,recorded;public UIntPtr user;public uint flags,loops;public IntPtr next,reserved;}
    [DllImport("winmm.dll")] static extern uint waveInGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveOutGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveInGetDevCapsW(UIntPtr id,[Out]byte[] caps,uint len);
    [DllImport("winmm.dll")] static extern uint waveOutGetDevCapsW(UIntPtr id,[Out]byte[] caps,uint len);
    [DllImport("winmm.dll")] static extern uint waveInOpen(out IntPtr h,uint i,ref Format f,IntPtr cb,IntPtr s,uint flags);
    [DllImport("winmm.dll")] static extern uint waveInPrepareHeader(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveInAddBuffer(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveInStart(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveInReset(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveInUnprepareHeader(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveInClose(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveOutOpen(out IntPtr h,uint i,ref Format f,IntPtr cb,IntPtr s,uint flags);
    [DllImport("winmm.dll")] static extern uint waveOutPrepareHeader(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveOutWrite(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveOutReset(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveOutUnprepareHeader(IntPtr h,IntPtr p,uint n);
    [DllImport("winmm.dll")] static extern uint waveOutClose(IntPtr h);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr hw,out int pid);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr parent,IntPtr after,string cls,string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr hw);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern IntPtr SendMessageTimeout(IntPtr win,uint msg,UIntPtr wp,StringBuilder text,uint flags,uint timeout,out UIntPtr result);
    [DllImport("iphlpapi.dll")] static extern uint GetExtendedTcpTable([Out]byte[] bytes,ref int size,bool sort,int family,int cls,uint reserved);
    static void Require(bool ok,string msg){if(!ok)throw new InvalidOperationException(msg);}
    static void MM(uint rc){Require(rc==0,"WinMM error "+rc);}
    public string input,output,text="",error;
    public int processId,networkSamples,moduleSamples,connectedSamples,activeSamples,popupSamples;
    public int firstTextMs=-1,recordedSamples,sourceSamples;
    public bool speechLogic,played,focusStable=true,networkStable=true;
    public double cosine;
    public List<string> localModules=new List<string>();
    // The attestation is made against only two known, hash-checked WAVs.
    static short[] ReadWave(string path){
        using(var r=new BinaryReader(File.OpenRead(path))){
            Require(r.ReadUInt32()==0x46464952 && r.ReadUInt32()>36 && r.ReadUInt32()==0x45564157,"Not WAV");
            bool fmt=false;
            while(r.BaseStream.Position+8<=r.BaseStream.Length){
                uint id=r.ReadUInt32();int n=r.ReadInt32();
                Require(n>=0&&n<=r.BaseStream.Length-r.BaseStream.Position,"Bad chunk");
                long next=r.BaseStream.Position+n+(n&1);
                if(id==0x20746d66){
                    fmt=n>=16&&r.ReadUInt16()==1&&r.ReadUInt16()==1&&r.ReadUInt32()==16000&&
                        r.ReadUInt32()==32000&&r.ReadUInt16()==2&&r.ReadUInt16()==16;
                }else if(id==0x61746164){
                    Require(fmt&&n>=32000&&n<=32000*20&&(n%2)==0,"Expected mono PCM16 at 16 kHz");
                    var pcm=new short[n/2];
                    Buffer.BlockCopy(r.ReadBytes(n),0,pcm,0,n);return pcm;
                }
                r.BaseStream.Position=next;
            }
        }
        throw new InvalidDataException("Missing data chunk");
    }
    public void CableOnly(){
        Require(waveInGetNumDevs()==1&&waveOutGetNumDevs()>=1&&waveOutGetNumDevs()<=2,"Cable-only desktop required");
        byte[] caps=new byte[84];
        MM(waveInGetDevCapsW(UIntPtr.Zero,caps,80));
        input=Encoding.Unicode.GetString(caps,8,64).Split('\0')[0];
        Require(input.StartsWith("CABLE Output")&&input.Contains("VB-Audio"),"Unexpected input");
        for(uint i=0;i<waveOutGetNumDevs();i++){
            MM(waveOutGetDevCapsW((UIntPtr)i,caps,84));
            output=Encoding.Unicode.GetString(caps,8,64).Split('\0')[0];
            Require(output.StartsWith("CABLE In")&&output.Contains("VB-Audio"),"Unexpected output");
        }
    }
    static double[] Envelope(short[] a){
        var frame=new double[a.Length/160];
        for(int i=0;i<frame.Length;i++){
            double e=0;
            for(int j=0;j<160;j++){double v=a[i*160+j];e+=v*v;}
            frame[i]=Math.Sqrt(e/160);
        }
        return frame;
    }
    public static double Compare(short[] a,short[] b){
        var x=Envelope(a);var y=Envelope(b);double best=0;
        for(int lag=0;lag<240&&lag+x.Length<=y.Length;lag++){
            double xx=0,xy=0,yy=0;
            for(int i=0;i<x.Length;i++){
                xx+=x[i]*x[i];xy+=x[i]*y[i+lag];yy+=y[i+lag]*y[i+lag];
            }
            best=Math.Max(best,xy/Math.Max(1,Math.Sqrt(xx*yy)));
        }
        return Math.Round(best,5);
    }
    public static IntPtr Panel(){return FindWindow("BaseGui","语音悬浮窗");}
    static int Owner(IntPtr hw){int pid;GetWindowThreadProcessId(hw,out pid);return pid;}
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(long point);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr h, uint flags);
    [DllImport("user32.dll")] static extern bool SetForegroundWindow(IntPtr window);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr window,int command);
    [DllImport("user32.dll")] static extern bool SetWindowPos(IntPtr w,IntPtr after,int x,int y,int cx,int cy,uint flags);
    public static void MinimizeFixture(string id,int pid){
        var handle=new IntPtr(Convert.ToInt64(id,16));
        if(Owner(handle)==pid && IsWindowVisible(handle))ShowWindowAsync(handle,6);
    }
    public static void RaiseForSetup(IntPtr handle,int pid){
        if(handle==IntPtr.Zero || Owner(handle)!=pid || !IsWindowVisible(handle))return;
        SetWindowPos(handle,IntPtr.Zero,0,0,0,0,0x0043);
        SetForegroundWindow(handle);
    }
    public static void RestoreSettings(string id,int pid){
        var handle=new IntPtr(Convert.ToInt64(id,16));
        RaiseForSetup(handle,pid);
    }
    public static bool Owned(int pid,int x,int y){
        return Owner(GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2))==pid;
    }
    [StructLayout(LayoutKind.Sequential)] struct Gui {
        public int cbSize,flags;
        public IntPtr active,focus,capture,menu,move,caret;
        public int left,top,right,bottom;
    }
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint thread,ref Gui info);
    bool Focused(){
        int pid;
        var gui=new Gui{cbSize=Marshal.SizeOf<Gui>()};
        return GetForegroundWindow()==note && GetGUIThreadInfo(GetWindowThreadProcessId(note,out pid),ref gui) && gui.focus==edit;
    }
    private Action onCapture;
    public int preBlockConnections, postBlockConnections, blockMs;
    public bool exactProcess, blockedAtCapture;
    public void SetControl(Action action){onCapture=action;}
    public int warmMic,postMic;
    public int startupFocusInterruptions,focusSamples,connectedDuringSpeech,activeAndConnected;
    bool preparing=true;
    public string[] texts {get{return updates.ToArray();}}
    private List<string> updates=new List<string>();
    IntPtr note,edit;
    public void Attach(IntPtr frame,int editorPid){
        note=frame;edit=FindWindowEx(frame,IntPtr.Zero,"Edit",null);
        Require(edit!=IntPtr.Zero&&Owner(note)==editorPid&&Owner(edit)==editorPid,"Need classic test Notepad");
        Require(Read()==""&&Focused(),"Need empty, focused document");
    }
    string Read(){
        UIntPtr n;var s=new StringBuilder(512);
        Require(SendMessageTimeout(edit,13,(UIntPtr)512,s,3,200,out n)!=IntPtr.Zero,"No editor response");
        return s.ToString();
    }
    readonly byte[] tcp=new byte[524288];
    bool Established(int family){
        int n=tcp.Length;
        Require(GetExtendedTcpTable(tcp,ref n,false,family,5,0)==0,"TCP table unavailable");
        int count=BitConverter.ToInt32(tcp,0);
        for(int i=0;i<count;i++){
            int p=4+i*(family==2?24:56);
            if(family==2){
                if(BitConverter.ToInt32(tcp,p+20)==processId&&BitConverter.ToInt32(tcp,p)==5&&tcp[p+12]!=127&&tcp[p+12]!=0)return true;
            }else if(BitConverter.ToInt32(tcp,p+52)==processId&&BitConverter.ToInt32(tcp,p+48)==5){
                byte[] raw=new byte[16];Array.Copy(tcp,p+24,raw,0,16);
                var address=new System.Net.IPAddress(raw);
                if(!System.Net.IPAddress.IsLoopback(address)&&!address.Equals(System.Net.IPAddress.IPv6Any)&&
                   (!address.IsIPv4MappedToIPv6||!System.Net.IPAddress.IsLoopback(address.MapToIPv4())))return true;
            }
        }
        return false;
    }
    bool connectedNow;
    void Observe(string home,Process voice,bool online,Stopwatch clock){
        Require(!voice.HasExited,"Official client exited early");
        focusSamples++;if(!Focused()){
            if(preparing && GetForegroundWindow()==note)startupFocusInterruptions++;
            else{focusStable=false;throw new InvalidOperationException("Editor lost focus");}
        }
        IntPtr panel=Panel();
        if(panel!=IntPtr.Zero&&Owner(panel)==processId&&IsWindowVisible(panel))popupSamples++;
        connectedNow=Established(2)||Established(23);if(connectedNow)connectedSamples++;
        networkSamples++;
        if(NetworkInterface.GetIsNetworkAvailable()!=online)networkStable=false;
        voice.Refresh();
        foreach(ProcessModule m in voice.Modules){
            string name=m.ModuleName.ToLowerInvariant();
            if(name=="iflyspeechlogic.dll"&&string.Equals(m.FileName,Path.Combine(home,"iFlySpeechLogic.dll"),StringComparison.OrdinalIgnoreCase))speechLogic=true;
            if(name=="edgeesr.dll"||name=="edgemlp.dll"||name=="msc.dll"||name.Contains("offline")||
                m.FileName.IndexOf(@"\esr\",StringComparison.OrdinalIgnoreCase)>=0||m.FileName.IndexOf(@"\msc\",StringComparison.OrdinalIgnoreCase)>=0){
                if(!localModules.Contains(name))localModules.Add(name);
            }
        }
        moduleSamples++;
        var current=Read();if(current!=text)updates.Add(current);text=current;if(text.Length>0&&firstTextMs<0)firstTextMs=(int)clock.ElapsedMilliseconds;
    }
    public void Play(string wav,string home,Process voice,bool online){
        CableOnly();
        var src=ReadWave(wav);sourceSamples=src.Length;processId=voice.Id;
        var ready=Stopwatch.StartNew();
        string actual=null;
        while(ready.ElapsedMilliseconds<4200&&!voice.HasExited){
            voice.Refresh();
            try{actual=voice.MainModule?.FileName;}catch(System.ComponentModel.Win32Exception){}
            if(string.Equals(actual,Path.Combine(home,"iFlyVoice.exe"),StringComparison.OrdinalIgnoreCase))break;
            Thread.Sleep(20);
        }
        Require(!voice.HasExited&&string.Equals(actual,Path.Combine(home,"iFlyVoice.exe"),StringComparison.OrdinalIgnoreCase),"Unexpected client");
        exactProcess=true;
        var fmt=new Format{fmt=1,channels=1,rate=16000,bytes=32000,align=2,bits=16};
        var data=new short[src.Length+20000];
        Array.Copy(src,0,data,8000,src.Length);
        var mic=new short[data.Length+32000];
        var audio=GCHandle.Alloc(data,GCHandleType.Pinned);var record=GCHandle.Alloc(mic,GCHandleType.Pinned);
        uint len=(uint)Marshal.SizeOf<Header>();
        IntPtr ih=IntPtr.Zero,oh=IntPtr.Zero,ip=Marshal.AllocHGlobal((int)len),op=Marshal.AllocHGlobal((int)len);
        bool preparedIn=false,preparedOut=false;
        try{
            Marshal.StructureToPtr(new Header{data=audio.AddrOfPinnedObject(),bytes=(uint)data.Length*2},op,false);
            Marshal.StructureToPtr(new Header{data=record.AddrOfPinnedObject(),bytes=(uint)mic.Length*2},ip,false);
            MM(waveInOpen(out ih,0,ref fmt,IntPtr.Zero,IntPtr.Zero,0));
            MM(waveOutOpen(out oh,0,ref fmt,IntPtr.Zero,IntPtr.Zero,0));
            MM(waveInPrepareHeader(ih,ip,len));preparedIn=true;
            MM(waveOutPrepareHeader(oh,op,len));preparedOut=true;
            var timer=Stopwatch.StartNew();
            int stable=0;
            while(timer.ElapsedMilliseconds<6500){
                Observe(home,voice,online,timer);
                stable=Focused()?stable+1:0;
                if(MicActive(processId))warmMic++;
                if(stable<4){Thread.Sleep(45);continue;}
                if(onCapture!=null && popupSamples>0 && speechLogic && warmMic>0 &&
                   connectedNow && MicActive(processId) && timer.ElapsedMilliseconds>=450){
                    preBlockConnections=connectedSamples;
                    var delay=Stopwatch.StartNew();
                    onCapture();
                    blockMs=(int)delay.ElapsedMilliseconds;
                    blockedAtCapture=true;
                    break;
                }
                if(onCapture==null&&popupSamples>0&&speechLogic&&timer.ElapsedMilliseconds>=1400)break;
                Thread.Sleep(45);
            }
            Require(popupSamples>0&&speechLogic,"No official voice panel or speech module");
            preparing=false;
            Require(Focused()&&stable>=4,"Document did not stabilize before speech");
            Require(onCapture==null || blockedAtCapture,"Could not arm the control on a live, connected voice microphone");
            Require(text.Length==0&&updates.Count==0,"Unexpected text before playback");
            MM(waveInAddBuffer(ih,ip,len));MM(waveInStart(ih));
            MM(waveOutWrite(oh,op,len));timer.Restart();
            int duration=data.Length/16;
            while(timer.ElapsedMilliseconds<duration+5500){
                Observe(home,voice,online,timer);
                if(blockedAtCapture&&connectedNow)postBlockConnections++;
                if(timer.ElapsedMilliseconds<=500&&MicActive(processId))warmMic++;
                if(timer.ElapsedMilliseconds>=duration-750&&MicActive(processId))postMic++;
                if(timer.ElapsedMilliseconds>500&&timer.ElapsedMilliseconds<duration-750){
                    if(connectedNow)connectedDuringSpeech++;
                    if(MicActive(processId)){activeSamples++;if(connectedNow)activeAndConnected++;}
                }
                Thread.Sleep(45);
            }
            played=(Marshal.PtrToStructure<Header>(op).flags&1)!=0;
            MM(waveInReset(ih));recordedSamples=(int)Marshal.PtrToStructure<Header>(ip).recorded/2;
            Array.Resize(ref mic,recordedSamples);cosine=Compare(src,mic);
        }finally{
            if(oh!=IntPtr.Zero){waveOutReset(oh);if(preparedOut)waveOutUnprepareHeader(oh,op,len);waveOutClose(oh);}
            if(ih!=IntPtr.Zero){waveInReset(ih);if(preparedIn)waveInUnprepareHeader(ih,ip,len);waveInClose(ih);}
            audio.Free();record.Free();Marshal.FreeHGlobal(ip);Marshal.FreeHGlobal(op);
        }
    }
    // WASAPI only: the ID must denote one PID, not the first participant
    // in a shared session. The loopback recorder is a different process.
    [ComImport,Guid("A95664D2-9614-4F35-A746-DE8DB63617E6"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface Devices {
        void Enum();
        [PreserveSig]int Default(int flow,int role,out Device endpoint);
    }
    [ComImport,Guid("D666063F-1587-4E43-81F1-B948E807363F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface Device {
        [PreserveSig]int Activate(ref Guid iid,uint context,IntPtr param,[MarshalAs(UnmanagedType.IUnknown)]out object value);
    }
    [ComImport,Guid("77AA99A0-1BD6-484F-8BC7-2C654C9A9B6F"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface Manager {
        void GetSessionControl();void SimpleVolume();
        [PreserveSig]int Enumerate(out Sessions sessions);
    }
    [ComImport,Guid("E2F5BB11-0570-40CA-ACDD-3AA01277DEE8"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface Sessions {
        [PreserveSig]int Count(out int count);
        [PreserveSig]int Session(int i,[MarshalAs(UnmanagedType.IUnknown)] out object session);
    }
    [ComImport,Guid("BFB7FF88-7239-4FC9-8FA2-07C950BE9C6D"),InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    interface Control {
        [PreserveSig]int State(out int state);
        void Name();void SetName();void Icon();void SetIcon();void Group();void SetGroup();void Register();void Unregister();
        void SessionId();void InstanceId();
        [PreserveSig]int Pid(out int pid);
    }
    static void Release(object v){if(v!=null)Marshal.ReleaseComObject(v);}
    public int micReadErrors;
    bool MicActive(int owner){
        Devices all=null;Device device=null;object manager=null;Sessions sessions=null;
        try{
            all=(Devices)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"),true));
            var guid=typeof(Manager).GUID;int n;
            if(all.Default(1,0,out device)!=0||device.Activate(ref guid,23,IntPtr.Zero,out manager)!=0||
               ((Manager)manager).Enumerate(out sessions)!=0||sessions.Count(out n)!=0)throw new Exception("WASAPI");
            for(int i=0;i<n;i++){
                object item=null;
                try{
                    if(sessions.Session(i,out item)!=0)continue;
                    int state,source;var ctrl=(Control)item;
                    if(ctrl.State(out state)==0&&state==1&&ctrl.Pid(out source)==0&&source==owner)return true;
                }finally{Release(item);}
            }
        }catch{micReadErrors++;}
        finally{Release(sessions);Release(manager);Release(device);Release(all);}
        return false;
    }
}
