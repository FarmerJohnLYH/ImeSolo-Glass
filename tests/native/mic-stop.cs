// Combined with cloud.cs on a disposable VB-CABLE desktop. The observer
// enumerates capture sessions without ever opening a recording stream.
public sealed partial class MicStopProbe {
    [DllImport("user32.dll")] static extern void keybd_event(byte key,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint key,uint mode);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    [DllImport("user32.dll")] static extern bool IsWindow(IntPtr w);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr w);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out Rect rect);
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int l,t,r,b; }
    IntPtr hud;
    string Display(){
        if(!IsWindowVisible(hud))return "hidden";
        Require(GetWindowRect(hud,out Rect r),"Missing HUD bounds");
        int dpi=(int)GetDpiForWindow(hud);
        if(Math.Abs((r.b-r.t)*96-54*dpi)>96)return "message";
        return (r.r-r.l)*96>190*dpi?"listening":"finishing";
    }
    int app;
    bool native;
    readonly Stopwatch watch=Stopwatch.StartNew();
    public class Sample {
        public long ms;
        public string phase,doc,display;
        public bool hud,panel,focus;
        public int capturePid;
    }
    public class Result {
        public string action;
        public long startMs,stopMs,hiddenMs=-1,lastMicMs=-1,replayMs=-1;
        public string before,atStop,whenHidden,after;
        public bool observedCapture,observedHud,observedText,pass;
        public int hiddenCaptureSamples,lateChanges,reactivations,unfocusedSamples,outsideListening;
        public long quietMs=-1;
        public bool external,closing,relaunchKeptFocus;
        public List<Sample> samples=new List<Sample>();
    }
    public List<Result> cases=new List<Result>();
    Result test;
    string phase;
    public void Setup(IntPtr frame,int editorId,int appId,bool original){
        note=frame;edit=FindWindowEx(frame,IntPtr.Zero,"Edit",null);
        app=appId;native=original;
        hud=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        Require(hud!=IntPtr.Zero&&Owner(hud)==app,"Missing ImeSolo HUD");
        Require(edit!=IntPtr.Zero&&Owner(note)==editorId&&Owner(edit)==editorId&&Focused()&&(cases.Count!=0||Read()==""),
            "Need focused, empty, classic Notepad fixture");
    }
    // No other recorder is allowed on the fixture. Any unidentified active
    // session or enumeration failure invalidates an assertion that it is quiet.
    int Capture(){
        Devices all=null;Device device=null;object manager=null;Sessions sessions=null;
        try{
            all=(Devices)Activator.CreateInstance(Type.GetTypeFromCLSID(new Guid("BCDE0395-E52F-467C-8E3D-C4579291692E"),true));
            var guid=typeof(Manager).GUID;
            Require(all.Default(1,0,out device)==0&&device.Activate(ref guid,23,IntPtr.Zero,out manager)==0&&
                ((Manager)manager).Enumerate(out sessions)==0,"Cannot access capture endpoint");
            Require(sessions.Count(out int count)==0,"No session count");
            int active=0;
            for(int i=0;i<count;i++){
                object item=null;
                try{
                    Require(sessions.Session(i,out item)==0,"No session");
                    var ctl=(Control)item;
                    Require(ctl.State(out int state)==0,"Unknown capture state");
                    if(state!=1)continue;
                    Require(ctl.Pid(out int pid)==0&&pid>0,"Ambiguous capture PID");
                    Require(active==0||active==pid,"Multiple recorders");
                    active=pid;
                }finally{Release(item);}
            }
            return active;
        }finally{Release(sessions);Release(manager);Release(device);Release(all);}
    }
    Sample Observe(){
        Require(test.closing||IsWindow(hud)&&Owner(hud)==app,"Application shut down unexpectedly");
        var display=Display();
        int mic=Capture();
        if(display=="hidden")display=Display();
        var s=new Sample{ms=watch.ElapsedMilliseconds,phase=phase,doc=Read(),capturePid=mic,
            focus=Focused(),display=display,hud=display!="hidden",panel=IsWindowVisible(Panel())};
        test.samples.Add(s);
        if(s.display=="listening")test.observedHud=true;
        if(!s.focus){focusStable=false;test.unfocusedSamples++;}
        if(mic!=0){
            test.lastMicMs=s.ms;
            if(!s.hud)test.hiddenCaptureSamples++;
            if(s.display!="listening")test.outsideListening++;
            if(!test.observedCapture&&s.display=="listening"&&phase!="stop"&&phase!="replay"){
                if(native){
                    using(var p=Process.GetProcessById(mic))
                        Require(p.ProcessName=="iFlyVoice"||p.ProcessName=="iFlyInput","Unexpected native recorder");
                }else Require(mic==app,"Unexpected offline recorder");
                test.observedCapture=true;
            }
        }
        if(phase=="stop"&&test.hiddenMs<0&&!s.hud){
            test.hiddenMs=s.ms;test.whenHidden=s.doc;
        }
        if(test.hiddenMs>=0){
            if(s.doc!=test.whenHidden)test.lateChanges++;
            if(mic==0&&!s.panel&&test.quietMs<0)test.quietMs=s.ms;
            if(test.quietMs>=0&&(s.hud||mic!=0||s.panel))test.reactivations++;
        }
        return s;
    }
    Sample Wait(int ms){
        var until=watch.ElapsedMilliseconds+ms;
        do{Observe();Thread.Sleep(25);}while(watch.ElapsedMilliseconds<until);
        return Observe();
    }
    static void Key(byte k,bool up){
        keybd_event(k,(byte)MapVirtualKeyW(k,4),up?2u:0u,UIntPtr.Zero);
    }
    void Shortcut(bool esc){
        Require(Focused(),"Editor lost focus before shortcut");
        byte k=esc?(byte)0x1b:(byte)0x71;
        try{if(!esc)Key(0xa4,false);Key(k,false);Wait(65);}
        finally{Key(k,true);if(!esc)Key(0xa4,true);}
        Wait(45);
    }
    void Play(short[] data){
        CableOnly();
        var fmt=new Format{fmt=1,channels=1,rate=16000,bytes=32000,align=2,bits=16};
        uint len=(uint)Marshal.SizeOf<Header>();
        IntPtr outputHandle=IntPtr.Zero,buffer=Marshal.AllocHGlobal((int)len);
        var pin=GCHandle.Alloc(data,GCHandleType.Pinned);
        bool prepared=false;
        try{
            Marshal.StructureToPtr(new Header{data=pin.AddrOfPinnedObject(),bytes=(uint)data.Length*2},buffer,false);
            MM(waveOutOpen(out outputHandle,0,ref fmt,IntPtr.Zero,IntPtr.Zero,0));
            MM(waveOutPrepareHeader(outputHandle,buffer,len));prepared=true;
            MM(waveOutWrite(outputHandle,buffer,len));
            long start=watch.ElapsedMilliseconds;
            while((Marshal.PtrToStructure<Header>(buffer).flags&1)==0){
                Require(watch.ElapsedMilliseconds-start<data.Length/16+3000,"Playback timeout");
                Wait(25);
            }
            Require(watch.ElapsedMilliseconds-start>=data.Length/16-250,"Incomplete playback");
        }finally{
            if(outputHandle!=IntPtr.Zero){
                waveOutReset(outputHandle);
                if(prepared)waveOutUnprepareHeader(outputHandle,buffer,len);
                waveOutClose(outputHandle);
            }
            pin.Free();Marshal.FreeHGlobal(buffer);
        }
    }
    public void Run(string action,string wav){
        test=new Result{action=action,external=action=="hide"||action=="kill",closing=action=="exit"||action=="kill"};
        cases.Add(test);
        var src=ReadWave(wav);
        var data=new short[8000+src.Length+4000];
        Array.Copy(src,0,data,8000,src.Length);
        phase="idle";
        var first=Observe();
        Require(!first.hud&&!first.panel&&first.capturePid==0,"Previous session still active");
        test.before=first.doc;
        phase="start";test.startMs=watch.ElapsedMilliseconds;
        Shortcut(false);
        bool quick=action=="rapid";
        while(!test.observedHud||(!quick&&!test.observedCapture)){
            Require(watch.ElapsedMilliseconds-test.startMs<10000,"Recording failed to start");
            Wait(25);
        }
        if(action=="Alt+F2"){
            phase="speech";
            Wait(600);Play(data);Wait(1100);
            // Simulate a second launch without moving the caret or giving
            // focus to Explorer. Only the original instance may remain.
            using(var shell=Process.GetProcessById(app))
            using(var second=Process.Start(new ProcessStartInfo(shell.MainModule.FileName){UseShellExecute=false})){
                long launched=watch.ElapsedMilliseconds;
                do{
                    var sample=Observe();
                    Require(sample.focus&&sample.display=="listening"&&sample.capturePid>0&&
                        FindWindow("ImeSolo.Keys",null)==IntPtr.Zero,"Second launch disrupted dictation");
                    Require(watch.ElapsedMilliseconds-launched<4500,"Second launch hung");
                    Thread.Sleep(15);
                }while(!second.HasExited);
                Require(second.ExitCode==0,"Second launch failed");
                test.relaunchKeptFocus=true;
            }
        }
        if(!quick&&action!="Alt+F2")Wait(350);
        long settle=watch.ElapsedMilliseconds;
        while(!Focused()&&watch.ElapsedMilliseconds-settle<1500)Wait(30);
        var current=Observe();
        Require(current.display=="listening"&&current.focus,"Listening indicator or editor focus missing before stop");
        Require(quick||current.capturePid>0,"Capture ended before stop request");
        test.atStop=current.doc;
        phase="stop";test.stopMs=watch.ElapsedMilliseconds;
        switch(action){
            case "hide": Require(ShowWindowAsync(hud,0),"Cannot hide HUD");break;
            case "exit": Require(PostMessageW(hud,16,IntPtr.Zero,IntPtr.Zero),"Cannot close HUD");break;
            case "kill":
                using(var shell=Process.GetProcessById(app)){
                    Require(Owner(hud)==app&&shell.ProcessName=="ImeSolo","Wrong test shell");
                    shell.Kill();
                }
                break;
            default: Shortcut(action=="Esc");break;
        }
        while(test.hiddenMs<0&&watch.ElapsedMilliseconds-test.stopMs<8000)Wait(25);
        phase="replay";test.replayMs=watch.ElapsedMilliseconds;
        // Fresh playback after the very first hidden sample. No second
        // shortcut or editor reset can mask a delayed/restarted recording.
        Play(test.external?data:src);
        var last=Wait(2600);
        test.after=last.doc;
        test.observedText=test.whenHidden!=null&&test.whenHidden.StartsWith(test.before,StringComparison.Ordinal)&&
            test.whenHidden.Substring(test.before.Length).Contains("第二种意见");
        test.pass=test.observedHud&&(quick||test.observedCapture)&&
            (action!="Alt+F2"||test.observedText)&&test.hiddenMs>=0&&test.quietMs>=0&&
            (test.external ? test.quietMs-test.hiddenMs<=750 : test.outsideListening==0&&test.hiddenCaptureSamples==0)&&
            test.lateChanges==0&&test.reactivations==0&&test.lastMicMs-test.stopMs<3000&&
            last.focus&&(native||test.unfocusedSamples==0)&&!last.hud&&!last.panel&&last.capturePid==0;
        Require(test.pass,"Stop regression: "+action);
    }
    public void Close(){
        if(hud!=IntPtr.Zero&&Owner(hud)==app)PostMessageW(hud,16,IntPtr.Zero,IntPtr.Zero);
    }
}
