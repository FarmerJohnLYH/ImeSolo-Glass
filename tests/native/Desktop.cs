using System;
using System.Diagnostics;
using System.Text;
using System.Threading;
using System.Runtime.InteropServices;
using System.IO;
using System.Collections.Generic;

// Native Windows only. The editor and ImeSolo are independent processes. No
// editor automation extensions, direct text injection of the transcript or
// program-specific capture hooks are used.
public sealed class DictationDesktop : IDisposable {
    [StructLayout(LayoutKind.Sequential)] struct Point { public int X,Y; }
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int left,top,right,bottom; }
    [StructLayout(LayoutKind.Sequential)] struct GUI {
        public int size, flags;
        public IntPtr active, focus, capture, menu, move, caret;
        public int l,t,r,b;
    }
    [StructLayout(LayoutKind.Sequential)] struct MSG {
        public IntPtr win;
        public uint id;
        public UIntPtr wp;
        public IntPtr lp;
        public uint time;
        public Point pt;
        public uint extra;
    }
    [StructLayout(LayoutKind.Sequential,Pack=2)] struct Format {
        public ushort format,channels;
        public uint rate,bytes;
        public ushort align,bits,extra;
    }
    [StructLayout(LayoutKind.Sequential)] struct WaveHeader {
        public IntPtr data;
        public uint size,recorded;
        public UIntPtr user;
        public uint flags,loops;
        public IntPtr next;
        public UIntPtr reserved;
    }
    delegate void EventProc(IntPtr hook,uint kind,IntPtr window,int obj,int child,uint thread,uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint min,uint max,IntPtr module,EventProc callback,uint pid,uint thread,uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr h);
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref GUI info);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out Point pt);
    [DllImport("user32.dll")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint x,uint y,uint data,UIntPtr extra);
    [DllImport("imm32.dll")] static extern IntPtr ImmGetDefaultIMEWnd(IntPtr w);
    [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW",ExactSpelling=true)]
    static extern IntPtr QueryIme(IntPtr w,uint msg,IntPtr wp,IntPtr lp,uint flags,uint timeout,out UIntPtr result);
    [DllImport("user32.dll")] public static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern int GetWindowText(IntPtr w,StringBuilder s,int n);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out Rect r);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr w);
    [DllImport("user32.dll")] static extern IntPtr SetThreadDpiAwarenessContext(IntPtr context);
    [DllImport("user32.dll",ExactSpelling=true)] static extern int GetWindowLongW(IntPtr w,int index);
    [DllImport("user32.dll",CharSet=CharSet.Unicode,ExactSpelling=true)] static extern IntPtr GetPropW(IntPtr w,string key);
    [DllImport("user32.dll")] static extern bool ShowWindowAsync(IntPtr w,int mode);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int index);
    [DllImport("user32.dll")] static extern IntPtr GetDC(IntPtr w);
    [DllImport("user32.dll")] static extern int ReleaseDC(IntPtr w,IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern IntPtr CreateCompatibleBitmap(IntPtr dc,int width,int height);
    [DllImport("gdi32.dll")] static extern IntPtr SelectObject(IntPtr dc,IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("gdi32.dll")] static extern bool DeleteDC(IntPtr dc);
    [DllImport("gdi32.dll")] static extern bool BitBlt(IntPtr dest,int x,int y,int width,int height,IntPtr src,int sx,int sy,uint operation);
    [DllImport("user32.dll")] static extern void keybd_event(byte vk,byte scan,uint flags,UIntPtr extra);
    [DllImport("user32.dll")] static extern bool PeekMessageW(out MSG m,IntPtr w,uint first,uint last,uint mode);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref MSG m);
    [DllImport("winmm.dll")] static extern uint waveInOpen(out IntPtr h,uint id,ref Format f,IntPtr cb,IntPtr state,uint opts);
    [DllImport("winmm.dll")] static extern uint waveInClose(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveInGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveInGetID(IntPtr h,out uint id);
    [DllImport("winmm.dll")] static extern uint waveInGetDevCapsW(UIntPtr id,[Out] byte[] caps,uint len);
    [DllImport("winmm.dll")] static extern uint waveOutGetNumDevs();
    [DllImport("winmm.dll")] static extern uint waveOutGetDevCapsW(UIntPtr id,[Out] byte[] caps,uint len);
    [DllImport("winmm.dll")] static extern uint waveOutOpen(out IntPtr h,uint id,ref Format f,IntPtr cb,IntPtr state,uint opts);
    [DllImport("winmm.dll")] static extern uint waveOutPrepareHeader(IntPtr h,IntPtr header,uint size);
    [DllImport("winmm.dll")] static extern uint waveOutWrite(IntPtr h,IntPtr header,uint size);
    [DllImport("winmm.dll")] static extern uint waveOutReset(IntPtr h);
    [DllImport("winmm.dll")] static extern uint waveOutUnprepareHeader(IntPtr h,IntPtr header,uint size);
    [DllImport("winmm.dll")] static extern uint waveOutClose(IntPtr h);

    public string input,output,phase="setup",failure;
    public long audioMs,firstWriteMs=-1,stopMs=-1;
    public bool startOverlay,stopOverlay;
    public int samples,foregroundEvents,focusEvents,overlaySamples;
    public bool beforeStop,exact,caret,started,stopped;
    public List<string> trace = new List<string>();
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32.dll")] static extern int GetWindowRgnBox(IntPtr w,out Rect rc);
    public bool checkOrb,orbRecording,orbBusy,orbReset;
    public bool requestedEnglish,clickedEnglish,languageVerified;
    public int initialImeOpen,initialOrbLang,dictationImeOpen;
    public sealed class OrbFrame {
        public string stage;
        public int state,x,y,width,height,dpi;
        public bool visible,noActivate,onTop;
        public int barRegion;
        public int imeOpen,orbLang,pointerX,pointerY;
        public bool languageMatches,hudVisible,pointerStable,foregroundStable,focusStable;
    }
    public List<OrbFrame> orbFrames=new List<OrbFrame>();
    [DllImport("user32.dll", EntryPoint="PostMessageW")] static extern bool RequestClose(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    public void CloseTestApp(int pid){
        if(tray!=IntPtr.Zero&&Owner(tray)==pid) RequestClose(tray,0x10,IntPtr.Zero,IntPtr.Zero);
    }
    IntPtr orb;
    int lastOrbState;
    int OrbState(){return GetPropW(orb,"ImeSolo.OrbState").ToInt32();}
    int OrbLang(){return GetPropW(orb,"ImeSolo.OrbLang").ToInt32();}
    // 3.0.1756 reports 2 for Chinese, 1 for English. Preserve unknown values,
    // including 0. A missing IME (-1) and a timeout (-2) are not English.
    int ImeOpen(){
        var w=ImmGetDefaultIMEWnd(frame);
        if(w==IntPtr.Zero)return -1;
        UIntPtr result;
        if(QueryIme(w,0x0283,(IntPtr)5,IntPtr.Zero,3,80,out result)==IntPtr.Zero){
            trace.Add("IME read timeout, retrying original window");
            if(GetForegroundWindow()!=frame||ImmGetDefaultIMEWnd(frame)!=w||
               QueryIme(w,0x0283,(IntPtr)5,IntPtr.Zero,3,220,out result)==IntPtr.Zero)return -2;
        }
        return unchecked((int)result.ToUInt64());
    }
    static bool MatchesLanguage(int mode,int label){
        return (mode==2&&label==1)||(mode==1&&label==2);
    }
    void PrepareOrb(){
        requestedEnglish=Environment.GetEnvironmentVariable("ORB_ENGLISH")=="1";
        initialImeOpen=ImeOpen();initialOrbLang=OrbLang();
        for(int i=0;i<12&&!MatchesLanguage(initialImeOpen,initialOrbLang);i++){
            Thread.Sleep(50);initialImeOpen=ImeOpen();initialOrbLang=OrbLang();
        }
        trace.Add("before positioning IME="+initialImeOpen+" orbLang="+initialOrbLang);
        if(requestedEnglish&&initialImeOpen==2){
            Rect rect;
            Check(IsWindowVisible(orb)&&OrbState()==1,"cannot switch language on hidden/busy orb");
            Check(GetWindowRect(orb,out rect),"orb bounds unavailable for language switch");
            var p=new Point{X=(rect.left+rect.right)/2,Y=(rect.top+rect.bottom)/2};
            try {
                Check(SetCursorPos(p.X,p.Y),"cannot move to orb");
                Thread.Sleep(75);
                Point actual;
                Check(GetForegroundWindow()==frame&&GetCursorPos(out actual)&&actual.X==p.X&&actual.Y==p.Y&&
                      WindowFromPoint(actual)==orb&&Owner(orb)==Owner(tray),"unsafe language switch target");
                mouse_event(2,0,0,0,UIntPtr.Zero);
                try{Thread.Sleep(35);}finally{mouse_event(4,0,0,0,UIntPtr.Zero);}
                clickedEnglish=true;
                // Separate a deliberate, stationary click from the existing
                // rapid move-away test. Verify both without a second click.
                if(Environment.GetEnvironmentVariable("ORB_STILL")=="1")Thread.Sleep(300);
            } finally {Check(SetCursorPos(mouse.X,mouse.Y),"cannot restore cursor after orb click");}
            for(int i=0;i<30;i++){
                Thread.Sleep(60);
                if(ImeOpen()==1&&OrbLang()==2)break;
            }
            Thread.Sleep(150);
        }
        Point now;
        var info=new GUI{size=Marshal.SizeOf(typeof(GUI))};
        Check(GetForegroundWindow()==frame&&Caption(frame).Contains(title)&&GetGUIThreadInfo(0,ref info)&&
              info.focus==focus&&GetCursorPos(out now)&&now.X==mouse.X&&now.Y==mouse.Y,
              "orb setup changed foreground, keyboard focus or pointer");
        dictationImeOpen=ImeOpen();
        trace.Add("positioning IME="+dictationImeOpen+" orbLang="+OrbLang()+" clicked="+clickedEnglish);
    }
    void CheckOrbFrame(string stage){
        Check(orb!=IntPtr.Zero&&Owner(orb)==Owner(tray),"unexpected ImeSolo.Orb owner");
        // Probe physical pixels, including when the PowerShell host is DPI-virtualized.
        Rect bounds;
        var old=SetThreadDpiAwarenessContext(new IntPtr(-4));
        try {Check(GetWindowRect(orb,out bounds),"cannot read orb bounds");}
        finally {if(old!=IntPtr.Zero)SetThreadDpiAwarenessContext(old);}
        var sample=new OrbFrame {
            stage=stage,state=OrbState(),visible=IsWindowVisible(orb),
            imeOpen=ImeOpen(),orbLang=OrbLang(),hudVisible=IsWindowVisible(tray),
            noActivate=(GetWindowLongW(orb,-20)&0x08000000)!=0,
            x=bounds.left,y=bounds.top,width=bounds.right-bounds.left,height=bounds.bottom-bounds.top,
            dpi=(int)GetDpiForWindow(orb)
        };
        Point now;
        var gui=new GUI{size=Marshal.SizeOf(typeof(GUI))};
        sample.languageMatches=MatchesLanguage(sample.imeOpen,sample.orbLang);
        sample.pointerStable=GetCursorPos(out now)&&now.X==mouse.X&&now.Y==mouse.Y;
        sample.pointerX=now.X;sample.pointerY=now.Y;
        sample.foregroundStable=GetForegroundWindow()==frame&&Caption(frame).Contains(title);
        sample.focusStable=GetGUIThreadInfo(0,ref gui)&&gui.focus==focus&&gui.menu==IntPtr.Zero;
        var point=new Point{X=sample.x+sample.width/2,Y=sample.y+sample.height/2};
        sample.onTop=WindowFromPoint(point)==orb;
        Rect region;
        sample.barRegion=GetWindowRgnBox(FindWindow("BaseGui","StatusView"),out region);
        orbFrames.Add(sample);
        Check(sample.foregroundStable&&sample.focusStable&&sample.pointerStable,stage+" focus or pointer changed");
        Check(sample.onTop&&sample.barRegion==1,stage+" orb covered or original bar visible. Region "+sample.barRegion);
        int expectedSize=(24*sample.dpi+48)/96;
        Check(sample.visible&&sample.noActivate,stage+" orb hidden or allows activation");
        Check(sample.dpi>0&&sample.width==expectedSize&&sample.height==expectedSize,stage+" unexpected orb size");
        if(stage=="04-stop")return; // busy may last less than one frame
        int expected=stage=="02-start"||stage=="03-partial"?2:1;
        Check(sample.state==expected,stage+" expected orb state "+expected+" got "+sample.state);
        if(stage=="03-partial")orbRecording=true;
        if(stage=="05-final")orbReset=true;
    }
    void VerifyOrbStages(){
        // Check the evidence after the run so an unavailable language reading
        // cannot hide the independent dictation, caret and focus results.
        Check(!requestedEnglish||dictationImeOpen==1,"English not established before positioning");
        foreach(var stage in new[]{"01-position","02-start","03-partial","04-stop","05-final","06-caret"}){
            var s=orbFrames.Find(item=>item.stage==stage);
            Check(s!=null,"missing orb measurement "+stage);
            Check(s.languageMatches&&s.imeOpen==dictationImeOpen,
                  stage+" unexpected IME="+s.imeOpen+" orbLang="+s.orbLang+" initial="+dictationImeOpen);
            if(stage!="04-stop")Check(s.hudVisible==(stage=="02-start"||stage=="03-partial"),stage+" unexpected HUD visibility");
        }
        Check(startOverlay&&stopOverlay,"missing HUD while starting or stopping");
        languageVerified=true;
    }
    // Only the throwaway hosted desktop is eligible. Include layered windows
    // in the screen copy, then encode after the focus-sensitive section.
    readonly bool review = Environment.GetEnvironmentVariable("RUNNER_ENVIRONMENT")=="github-hosted";
    readonly Dictionary<string,IntPtr> shots=new Dictionary<string,IntPtr>();
    public Dictionary<string,IntPtr> ReviewFrames(){return shots;}
    public void PrepareReview(string exe,string tag){
        if(review&&ForegroundIs(exe,tag))ShowWindowAsync(GetForegroundWindow(),3);
    }
    void Capture(string stage){
        if(checkOrb&&!shots.ContainsKey(stage))CheckOrbFrame(stage);
        if(!review||shots.ContainsKey(stage)||GetForegroundWindow()!=frame||!Caption(frame).Contains(title))return;
        int width=GetSystemMetrics(0),height=GetSystemMetrics(1);
        IntPtr screen=GetDC(IntPtr.Zero);
        if(screen==IntPtr.Zero)return;
        IntPtr dc=CreateCompatibleDC(screen);
        IntPtr bmp=CreateCompatibleBitmap(screen,width,height);
        if(dc!=IntPtr.Zero&&bmp!=IntPtr.Zero){
            var prev=SelectObject(dc,bmp);
            bool copied=BitBlt(dc,0,0,width,height,screen,0,0,0x40CC0020); // SRCCOPY | CAPTUREBLT
            SelectObject(dc,prev);
            if(copied){
                shots.Add(stage,bmp);bmp=IntPtr.Zero;
                trace.Add(clock.ElapsedMilliseconds+" screenshot "+stage);
            }
        }
        if(bmp!=IntPtr.Zero)DeleteObject(bmp);
        if(dc!=IntPtr.Zero)DeleteDC(dc);
        ReleaseDC(IntPtr.Zero,screen);
    }
    Stopwatch clock = new Stopwatch();
    IntPtr frame,focus,tray,outputHandle,header;
    Point mouse;
    string doc,title;
    EventProc callback;
    List<IntPtr> hooks = new List<IntPtr>();
    GCHandle pin;
    bool prepared;
    uint hdrSize=(uint)Marshal.SizeOf(typeof(WaveHeader));
    static string Caption(IntPtr w) {var b=new StringBuilder(1024);GetWindowText(w,b,1024);return b.ToString();}
    static int Owner(IntPtr w){int id;GetWindowThreadProcessId(w,out id);return id;}
    public static bool ForegroundIs(string exe,string caption) {
        var w=GetForegroundWindow();
        if(w==IntPtr.Zero || !Caption(w).Contains(caption))return false;
        return String.Equals(Process.GetProcessById(Owner(w)).MainModule.FileName,Path.GetFullPath(exe),StringComparison.OrdinalIgnoreCase);
    }
    static void MM(uint code,string where){if(code!=0)throw new Exception(where+" MMRESULT "+code);}
    static void Check(bool ok,string what){if(!ok)throw new Exception(what);}
    public void OpenAudio() {
        var format=new Format {format=1,channels=1,rate=16000,bytes=32000,align=2,bits=16};
        IntPtr mic;
        foreach(uint dev in new uint[]{UInt32.MaxValue,0}){
            foreach(uint rate in new uint[]{16000,44100,48000}){
                var ff=new Format {format=1,channels=2,rate=rate,bytes=rate*4,align=4,bits=16};
                uint code=waveInOpen(out mic,dev,ref ff,IntPtr.Zero,IntPtr.Zero,0);
                trace.Add("device "+dev+" "+rate+" stereo capture="+code);
                if(code==0)waveInClose(mic);
            }
        }
        MM(waveInOpen(out mic,UInt32.MaxValue,ref format,IntPtr.Zero,IntPtr.Zero,0),"waveInOpen WAVE_MAPPER");
        try {
            uint id;MM(waveInGetID(mic,out id),"waveInGetID");
            trace.Add("waveIn mapper ID="+id+"; capture device count="+waveInGetNumDevs());
            if(waveInGetNumDevs()==1)id=0;
            var caps=new byte[80];
            MM(waveInGetDevCapsW((UIntPtr)id,caps,80),"waveInGetDevCaps");
            input=Encoding.Unicode.GetString(caps,8,64).Split('\0')[0];
            Check(input.StartsWith("CABLE Output",StringComparison.OrdinalIgnoreCase),"Default capture is not VB-CABLE: "+input);
        }finally{waveInClose(mic);}
        for(uint i=0;i<waveOutGetNumDevs();i++){
            var caps=new byte[84];
            if(waveOutGetDevCapsW((UIntPtr)i,caps,84)!=0)continue;
            var name=Encoding.Unicode.GetString(caps,8,64).Split('\0')[0];
            if(!name.StartsWith("CABLE Input",StringComparison.OrdinalIgnoreCase))continue;
            output=name;
            MM(waveOutOpen(out outputHandle,i,ref format,IntPtr.Zero,IntPtr.Zero,0),"waveOutOpen VB-CABLE");
            return;
        }
        throw new Exception("VB-CABLE playback not found");
    }
    static byte[] Pcm(string wav,int repeats) {
        using(var f=new BinaryReader(File.OpenRead(wav))){
            Check(f.ReadUInt32()==0x46464952,"RIFF required");f.ReadUInt32();
            Check(f.ReadUInt32()==0x45564157,"WAV required");
            bool fmt=false;
            while(f.BaseStream.Position+8<=f.BaseStream.Length){
                uint id=f.ReadUInt32(); int size=f.ReadInt32();
                long next=f.BaseStream.Position+size+(size&1);
                Check(size>=0 && next<=f.BaseStream.Length,"invalid WAV chunk");
                if(id==0x20746d66){
                    fmt=size>=16 && f.ReadUInt16()==1 && f.ReadUInt16()==1 && f.ReadUInt32()==16000 &&
                        f.ReadUInt32()==32000 && f.ReadUInt16()==2 && f.ReadUInt16()==16;
                } else if (id==0x61746164) {
                    Check(fmt && size>0 && size%2==0 && size<=32000*60,"expected <=60 s mono 16 kHz PCM16");
                    var source=f.ReadBytes(size);
                    int stride=size+32000;
                    // Establish a silent carrier before the first PCM sample on a cold virtual cable.
                    const int lead=16000; // 500 ms of 16-bit mono 16 kHz silence
                    byte[] data=new byte[lead+stride*repeats-32000+8000];
                    for(int r=0;r<repeats;r++)Buffer.BlockCopy(source,0,data,lead+r*stride,size);
                    return data;
                }
                f.BaseStream.Position=next;
            }
        }
        throw new Exception("missing WAV data");
    }
    void Fail(string detail){if(failure==null)failure=phase+" "+detail+" at "+clock.ElapsedMilliseconds+" ms";}
    void Event(IntPtr hook,uint kind,IntPtr w,int obj,int child,uint thread,uint time){
        if(kind==3){
            foregroundEvents++;
            if(w!=frame){
                string name="unknown";
                try{ name=System.Diagnostics.Process.GetProcessById(Owner(w)).ProcessName; }catch{}
                trace.Add(clock.ElapsedMilliseconds+" unexpected foreground "+w+" process="+name);
                Fail("foreground event "+w+" process="+name);
            }
        }else if(kind==4 && w==frame)Fail("menu opened");
        else if(kind==0x8005){
            focusEvents++;
            // A virtual accessibility item can change within a still-focused renderer.
            if(w!=IntPtr.Zero && w!=frame && w!=focus && Owner(w)==Owner(tray))Fail("focus event on ImeSolo");
        }
    }
    void Observe(){
        MSG msg;
        while(PeekMessageW(out msg,IntPtr.Zero,0,0,1))DispatchMessageW(ref msg);
        Point now; var info=new GUI{size=Marshal.SizeOf(typeof(GUI))};
        samples++;
        if(GetForegroundWindow()!=frame || !Caption(frame).Contains(title))Fail("foreground/document changed");
        if(!GetGUIThreadInfo(0,ref info)||info.focus!=focus||info.menu!=IntPtr.Zero||(info.flags&0x1c)!=0)Fail("keyboard focus/menu changed");
        if(!GetCursorPos(out now)||now.X!=mouse.X||now.Y!=mouse.Y)Fail("pointer moved");
        if(IsWindowVisible(tray)){overlaySamples++; if(phase=="start"||phase=="play")startOverlay=true; if(phase=="stop")stopOverlay=true;}
        if(checkOrb){
            if(stress&&clock.ElapsedMilliseconds>=modePoll){
                modePoll=clock.ElapsedMilliseconds+35;
                int mode=ImeOpen(),label=OrbLang();
                if(mode!=observedIme||label!=observedLabel){
                    trace.Add(clock.ElapsedMilliseconds+" mode="+mode+" label="+label);
                    observedIme=mode;observedLabel=label;
                }
            }
            int state=OrbState();
            if(state!=lastOrbState){
                var suffix=stress?" startMode="+GetPropW(orb,"ImeSolo.StartMode").ToInt32()+
                    " corrections="+GetPropW(orb,"ImeSolo.ModeCorrections").ToInt32():"";
                trace.Add(clock.ElapsedMilliseconds+" orb="+state+" "+phase+suffix);
                lastOrbState=state;
            }
            if(state==3&&(phase=="stop"||phase=="final"))orbBusy=true;
        }
        if(failure!=null)throw new Exception(failure);
    }
    void Delay(int ms) {
        long end=clock.ElapsedMilliseconds+ms;
        do{Observe();Thread.Sleep(5);}while(clock.ElapsedMilliseconds<end);
        Observe();
    }
    // Emit the real hardware scan code too. In particular Shift and Escape
    // must not both look like a scan code of zero to the input method.
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint key,uint how);
    static readonly bool zeroScan=Environment.GetEnvironmentVariable("IME_TEST_ZERO_SCAN")=="1";
    static void PhysicalKey(byte k,bool release){
        if(zeroScan){keybd_event(k,0,release?2u:0u,UIntPtr.Zero);return;}
        uint scan=MapVirtualKeyW(k,4);
        Check(scan!=0,"no scan code for "+k);
        uint flags=release?2u:0u;
        if((scan&0xff00)==0xe000)flags|=1;
        keybd_event(k,(byte)(scan&255),flags,UIntPtr.Zero);
    }
    static void Down(byte k){PhysicalKey(k,false);}
    static void Up(byte k){PhysicalKey(k,true);}
    void Chord(byte modifier,byte key,int hold){
        Observe();
        try {
            if(modifier!=0)Down(modifier);Down(key);
            if((review||checkOrb)&&phase=="stop"&&hold>=60){
                var end=clock.ElapsedMilliseconds+hold;
                Delay(55);
                if(checkOrb||IsWindowVisible(tray))Capture("04-stop");
                Delay((int)Math.Max(0L,end-clock.ElapsedMilliseconds));
            }else Delay(hold);
        }
        finally {Up(key);if(modifier!=0)Up(modifier);}
        Observe();
    }
    string Text(){
        try{return File.ReadAllText(doc).TrimEnd('\n','\r');}
        catch(IOException){return "";}
    }
    public long startReadyMs=-1;
    void StartAndObserve(){
        // The first start on a cold runner may be slower than one second.
        // Send exactly one real chord. Observe() continues through Delay()
        // so any focus, document or pointer change during startup fails.
        Stage("start");
        long at=clock.ElapsedMilliseconds;
        Chord(0xa4,0x71,120);
        while(checkOrb&&(OrbState()!=2||!IsWindowVisible(tray))){
            Check(clock.ElapsedMilliseconds-at<5000,"Alt+F2 did not show the recording HUD and orb. Orb="+OrbState());
            Delay(15);
        }
        startReadyMs=clock.ElapsedMilliseconds-at;
        trace.Add(clock.ElapsedMilliseconds+" recording HUD and orb ready");
        Delay((int)Math.Max(250L,1070L-startReadyMs));
        started=true;
    }
    int observedIme=-99,observedLabel=-99;
    long modePoll;
    public int cancelCycles,passThrough,forcedModeChanges;
    public bool stress,rapid;
    void StressOverlay(){
        // The provider's virtual desktop is 1024 x 768 with 40 px taskbar.
        // Arrange the pointer deliberately over the center of the non-activating
        // layer. No pointer movement or foreground activation allowed afterwards.
        for(int i=0;i<10;i++){
            Stage("cycle "+(i+1));
            Chord(0xa4,0x71,100);
            Delay(i==0?1400:450);
            Rect r;
            Check(OrbState()==2&&IsWindowVisible(tray)&&GetWindowRect(tray,out r),"missing HUD during cycle");
            Check(GetWindowRect(tray,out r)&&r.left<=mouse.X&&mouse.X<r.right&&r.top<=mouse.Y&&mouse.Y<r.bottom,"pointer is outside the HUD");
            var under=WindowFromPoint(mouse);
            Check(under!=IntPtr.Zero&&Owner(under)==Owner(frame),"HUD intercepted hit testing");
            passThrough++;
            if(i==4&&!rapid){
                // Deliberately toggle the stock mode by tapping Shift in the test document.
                Chord(0,0x10,70);Delay(330);
                var during=ImeOpen();
                trace.Add("test Shift during capture IME="+during);
                if(during>0&&during!=dictationImeOpen)forcedModeChanges++;
            }
            Chord(0,0x1b,85);
            for(int t=0;t<50&&OrbState()!=1;t++)Delay(60);
            Delay(400);
            Check(!IsWindowVisible(tray)&&OrbState()==1,"cancel did not clear HUD");
            trace.Add(clock.ElapsedMilliseconds+" mode-retries="+GetPropW(orb,"ImeSolo.ModeRetries").ToInt32());
            int current=ImeOpen(),shown=OrbLang();
            trace.Add(clock.ElapsedMilliseconds+" cancel-check "+(i+1)+" mode="+current+" label="+shown+
                " corrections="+GetPropW(orb,"ImeSolo.ModeCorrections").ToInt32());
            if(current!=dictationImeOpen||!MatchesLanguage(dictationImeOpen,shown)){
                Delay(1200); // Retain late transitions as diagnostics. This round still fails.
                var details="IME not restored after cancel: current="+current+" label="+shown+" late="+ImeOpen()+" label="+OrbLang();
                // Already failed. Type only into this still-focused disposable
                // file to distinguish a stale state value from a real language change.
                if(GetForegroundWindow()==frame&&Caption(frame).Contains(title)&&Text()=="AB"){
                    foreach(byte key in new byte[]{78,73,72,65,79,32}){Chord(0,key,42);Delay(55);}
                    Delay(800);
                    trace.Add(clock.ElapsedMilliseconds+" diagnostic NIHAO: "+Text());
                }
                Check(false,details);
            }
            Check(Text()=="AB","cancel altered the test document");
            cancelCycles++;
        }
    }
    void Stage(string s){phase=s;trace.Add(clock.ElapsedMilliseconds+" "+s);}
    public void Run(string filename,string wav,int repeats,string expected,int imePid) {
        doc=filename;title=Path.GetFileName(filename);
        tray=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        Check(tray!=IntPtr.Zero&&Owner(tray)==imePid,"ImeSolo tray not registered");
        if(checkOrb){
            orb=FindWindow("ImeSolo.Orb",null);
            Check(orb!=IntPtr.Zero&&Owner(orb)==imePid,"ImeSolo.Orb not registered in test process");
        }
        var data=Pcm(wav,repeats);
        audioMs=data.Length/32;
        pin=GCHandle.Alloc(data,GCHandleType.Pinned);
        var h=new WaveHeader{data=pin.AddrOfPinnedObject(),size=(uint)data.Length};
        header=Marshal.AllocHGlobal((int)hdrSize);
        Marshal.StructureToPtr(h,header,false);
        MM(waveOutPrepareHeader(outputHandle,header,hdrSize),"waveOutPrepareHeader");prepared=true;
        frame=GetForegroundWindow();
        Check(Caption(frame).Contains(title)&&GetCursorPos(out mouse),"initial foreground");
        var info=new GUI{size=Marshal.SizeOf(typeof(GUI))};
        Check(GetGUIThreadInfo(0,ref info)&&info.focus!=IntPtr.Zero,"initial keyboard focus");
        focus=info.focus;
        if(checkOrb)PrepareOrb();
        stress=checkOrb&&review&&Environment.GetEnvironmentVariable("STRESS_HUD")=="1";
        rapid=stress&&Environment.GetEnvironmentVariable("RAPID_ONLY")=="1";
        if(stress){
            Check(SetCursorPos(GetSystemMetrics(0)/2,GetSystemMetrics(1)-91),"cannot position pointer");
            Thread.Sleep(150);
            Check(GetCursorPos(out mouse),"cannot read test pointer");
        }
        callback=Event;
        hooks.Add(SetWinEventHook(3,4,IntPtr.Zero,callback,0,0,0));
        hooks.Add(SetWinEventHook(0x8005,0x8005,IntPtr.Zero,callback,0,0,0));
        Check(!hooks.Contains(IntPtr.Zero),"SetWinEventHook failed");
        trace.Add(zeroScan ? "keys: virtual only" : "keys: VK and hardware scan code");
        clock.Start();
        Stage("position");Chord(0x11,0x24,25);Chord(0,0x27,25);Delay(250);
        if(stress)StressOverlay();
        Capture("01-position");
        StartAndObserve();
        if(checkOrb||IsWindowVisible(tray))Capture("02-start");
        Stage("play");long at=clock.ElapsedMilliseconds;
        MM(waveOutWrite(outputHandle,header,hdrSize),"waveOutWrite");
        string seen="AB";
        for(;;){
            Delay(15);
            var now=Text();
            long elapsed=clock.ElapsedMilliseconds-at;
            if(now.Length>2 && now!=seen){
                trace.Add(clock.ElapsedMilliseconds+" autoSave "+now);
                if(firstWriteMs<0)firstWriteMs=elapsed;
                seen=now;
                var middle=now.Substring(1,now.Length-2);
                if(now.StartsWith("A")&&now.EndsWith("B")&&expected.StartsWith(middle,StringComparison.Ordinal)&&
                    middle.Length<expected.Length && elapsed<audioMs){
                    beforeStop=true;
                    if(checkOrb||IsWindowVisible(tray)){Delay(155);Capture("03-partial");}
                }
            }
            if((((WaveHeader)Marshal.PtrToStructure(header,typeof(WaveHeader))).flags&1)!=0)break;
            Check(elapsed<audioMs+5000,"VB-CABLE playback stalled");
        }
        Delay(200);
        Stage("stop");stopMs=clock.ElapsedMilliseconds-at;
        Chord(0xa4,0x71,120);Delay(500);stopped=true;
        Stage("final");
        var full="A"+expected+"B";
        for(int i=0;i<200 && Text()!=full;i++)Delay(40);
        Delay(300);Chord(0x11,0x53,30);Delay(400);
        trace.Add(clock.ElapsedMilliseconds+" saved "+Text());
        exact=Text()==full;
        Check(exact,"final document mismatch");
        if(checkOrb)for(int i=0;i<40&&OrbState()!=1;i++)Delay(50);
        Capture("05-final");
        Stage("marker");
        Chord(0,0x37,25);Delay(120);Chord(0x11,0x53,25);Delay(500);
        // A document containing at least the surrounding AB cannot be empty.
        // Npp sometimes has an exclusive write lock while saving. Retry only
        // unavailable reads, never type the marker again or accept a mismatch.
        var marker=Text();
        for(int i=0;marker.Length==0&&i<40;i++){
            if(i==0)trace.Add(clock.ElapsedMilliseconds+" marker document temporarily unavailable");
            Delay(40);
            marker=Text();
        }
        trace.Add(clock.ElapsedMilliseconds+" marker "+marker);
        caret=marker=="A"+expected+"7B";
        Check(caret,"caret not after inserted text");
        Capture("06-caret");
        if(stress||Environment.GetEnvironmentVariable("CHECK_FINAL_LANGUAGE")=="1"){
            Check(GetForegroundWindow()==frame&&Caption(frame).Contains(title),"wrong target before language probe");
            foreach(byte key in new byte[]{78,73,72,65,79,32}){Chord(0,key,45);Delay(60);}
            Delay(850);
            // Autosave may replace the file while the probe opens it. Wait only
            // for a complete read, never accept a different committed string.
            string committed=Text();
            for(int i=0;i<40&&(committed.Length==0||committed==marker);i++){
                Delay(40);
                committed=Text();
            }
            trace.Add(clock.ElapsedMilliseconds+" typed NIHAO: "+committed);
            Check(committed=="A"+expected+"7"+(dictationImeOpen==2?"你好":"nihao ")+"B","actual input language after dictation");
            Check(MatchesLanguage(dictationImeOpen,OrbLang())&&ImeOpen()==dictationImeOpen,"mode drift after typing");
        }
        Check(beforeStop,"no partial prefix seen on disk during live audio");
        Check(overlaySamples>0,"dictation overlay missing");
        if(checkOrb){
            Check(orbRecording&&orbReset,"missing orb recording or idle reset during live test");
            VerifyOrbStages();
            if(review)foreach(var stage in new[]{"01-position","02-start","03-partial","05-final"})
                Check(shots.ContainsKey(stage),"missing orb screenshot "+stage);
        }
        Stage("pass");
    }
    public void Dispose(){
        foreach(var bmp in shots.Values)DeleteObject(bmp);
        shots.Clear();
        foreach(var hook in hooks)if(hook!=IntPtr.Zero)UnhookWinEvent(hook);
        if(outputHandle!=IntPtr.Zero){
            waveOutReset(outputHandle);
            if(prepared)waveOutUnprepareHeader(outputHandle,header,hdrSize);
            waveOutClose(outputHandle);
        }
        if(header!=IntPtr.Zero)Marshal.FreeHGlobal(header);
        if(pin.IsAllocated)pin.Free();
    }
}
