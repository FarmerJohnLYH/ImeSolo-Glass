// Compiled together with cloud.cs by voice-shell.ps1 on a disposable desktop.
// Only the test document is read. No speech DLL loads or application hooks.
public sealed partial class VoiceShellProbe {
    [StructLayout(LayoutKind.Sequential)] struct Rect {public int x,y,r,b;}
    [StructLayout(LayoutKind.Sequential)] struct Pt {public int x,y;}
    [StructLayout(LayoutKind.Sequential)] struct Msg {
        public IntPtr hwnd;public uint id;public UIntPtr wp;public IntPtr lp;
        public uint time;public Pt point;public uint reserved;
    }
    delegate void WinEvent(IntPtr hook,uint id,IntPtr w,int obj,int child,uint thread,uint time);
    [DllImport("user32.dll")] static extern IntPtr SetWinEventHook(uint first,uint last,IntPtr module,WinEvent cb,uint pid,uint tid,uint flags);
    [DllImport("user32.dll")] static extern bool UnhookWinEvent(IntPtr hook);
    [DllImport("user32.dll")] static extern bool PeekMessageW(out Msg msg,IntPtr w,uint first,uint last,uint flags);
    [DllImport("user32.dll")] static extern IntPtr DispatchMessageW(ref Msg msg);
    [DllImport("user32.dll")] static extern int GetWindowRgnBox(IntPtr w,out Rect box);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out Rect box);
    [DllImport("user32.dll")] static extern bool GetCursorPos(out Pt point);
    [DllImport("user32.dll")] static extern int GetWindowLongW(IntPtr w,int index);
    [DllImport("user32.dll")] static extern uint GetDpiForWindow(IntPtr w);
    [DllImport("user32.dll")] static extern uint MapVirtualKeyW(uint k,uint how);
    [DllImport("user32.dll")] static extern void keybd_event(byte k,byte sc,uint flags,UIntPtr extra);
    [DllImport("user32.dll",EntryPoint="SendMessageTimeoutW",ExactSpelling=true)]
    static extern IntPtr Query(IntPtr w,uint msg,IntPtr wp,IntPtr lp,uint flags,uint timeout,out UIntPtr value);
    [DllImport("user32.dll")] static extern bool PostMessageW(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    readonly Stopwatch clock=new Stopwatch();
    IntPtr tray,fgHook,focusHook;
    Pt mouse;
    WinEvent callback;
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern int GetClassNameW(IntPtr w,System.Text.StringBuilder name,int size);
    int shellId;
    string voicePath,previous;
    long poll;
    public string phase="start";
    public List<string> trace=new List<string>();
    public long audioStart=-1,audioEnd=-1,stopAt=-1,firstPanel=-1,firstMasked=-1,firstHud=-1;
    public int samples,unmasked,unmaskedDuringAudio,masked,hudSamples,maskedWithHud,hudWhilePlaying;
    public int focusLost,foregroundLost,menuOpened,pointerMoved,readTimeouts;
    public bool panelVisible,hudVisible,mic,caretExact,partialPrefix;
    public string beforeStop,expected="A立法机关采纳了第二种意见。立法机关采纳了第二种意见。B";
    public long firstPrefixMs=-1,firstBothMasked=-1;
    public string firstPrefix;
    public int playSamples,bothMaskedDuringAudio,artSeen,artUnmasked,artUnmaskedDuringAudio,missingPairDuringAudio;
    public static int Region(string hex){
        return GetWindowRgnBox(new IntPtr(Convert.ToInt64(hex,16)),out Rect ignored);
    }
    // The untitled art surface is a separate visible BaseGui in the same process.
    // Check every matching surface and fail closed for missing or ambiguous pairs.
    int ArtRegion(IntPtr panel,int owner,Rect win){
        int matches=0,region=-1;
        IntPtr w=IntPtr.Zero;
        while((w=FindWindowEx(IntPtr.Zero,w,"BaseGui",null))!=IntPtr.Zero){
            if(w==panel||Owner(w)!=owner||!IsWindowVisible(w))continue;
            if(!GetWindowRect(w,out Rect other)||other.x!=win.x||other.y!=win.y||other.r!=win.r||other.b!=win.b)continue;
            matches++;
            region=GetWindowRgnBox(w,out Rect box);
            artSeen++;
            if(region!=1){artUnmasked++;if(phase=="play")artUnmaskedDuringAudio++;}
        }
        return matches==1 ? region : matches==0 ? -1 : -2;
    }
    public void Open(IntPtr frame,int editorId,int appId,string exe) {
        note=frame;edit=FindWindowEx(frame,IntPtr.Zero,"Edit",null);
        Require(edit!=IntPtr.Zero&&Owner(note)==editorId&&Owner(edit)==editorId&&Focused(),"Expected focused classic test editor");
        shellId=appId;voicePath=exe;
        tray=FindWindow("ImeSolo.LocalEvaluation.Tray",null);
        Require(tray!=IntPtr.Zero&&Owner(tray)==appId,"ImeSolo window missing");
        Require(Read()=="AB","Expected test markers");
        Press(0x24);Press(0x27);Thread.Sleep(150);
        Require(At(1)&&Read()=="AB"&&Focused()&&GetCursorPos(out mouse),"Expected A|B");
        callback=(hook,id,w,obj,child,tid,time)=>{
            if(id==3&&w!=note)foregroundLost++;
            else if(id==4&&w==note)menuOpened++;
            else if(id==0x8005&&w!=IntPtr.Zero&&w!=edit&&w!=note&&
                    (Owner(w)==shellId||Owner(w)==processId))focusLost++;
            else return;
            var cls=new System.Text.StringBuilder(96); GetClassNameW(w,cls,96);
            Log("event="+id+" owner="+Owner(w)+" cls="+cls+" handle="+w+" exstyle="+GetWindowLongW(w,-20).ToString("X")+" t="+time);
        };
        fgHook=SetWinEventHook(3,4,IntPtr.Zero,callback,0,0,0);
        focusHook=SetWinEventHook(0x8005,0x8005,IntPtr.Zero,callback,0,0,0);
        Require(fgHook!=IntPtr.Zero&&focusHook!=IntPtr.Zero,"Cannot monitor focus");
        clock.Start();Step(100);
    }
    void Log(string value){if(trace.Count<240)trace.Add(clock.ElapsedMilliseconds+" "+phase+" "+value);}
    static void Key(byte k,bool up){uint scan=MapVirtualKeyW(k,4);keybd_event(k,(byte)scan,((scan&0xff00)==0xe000?1u:0u)|(up?2u:0u),UIntPtr.Zero);}
    static void Press(byte k){Key(k,false);Key(k,true);Thread.Sleep(60);}
    bool At(int i){
        UIntPtr pos;
        return Query(edit,0xb0,IntPtr.Zero,IntPtr.Zero,3,150,out pos)!=IntPtr.Zero&&pos.ToUInt64()==(ulong)i*65537;
    }
    public void Toggle(bool stop){
        Sample();
        Require(Focused(),"Will not send a shortcut while editor is unfocused");
        if(stop){
            beforeStop=text;
            if(!panelVisible){Log("window already gone, skipped second shortcut");return;}
            stopAt=clock.ElapsedMilliseconds;phase="stop";
        }
        Log("Alt+F2");
        try{Key(0xa4,false);Key(0x71,false);Step(95);}
        finally{Key(0x71,true);Key(0xa4,true);}
        Step(35);
    }
    void Sample(){
        Msg m;while(PeekMessageW(out m,IntPtr.Zero,0,0,1))DispatchMessageW(ref m);
        long now=clock.ElapsedMilliseconds;
        samples++;Pt current;
        var g=new Gui{cbSize=Marshal.SizeOf<Gui>()};
        if(!GetGUIThreadInfo(0,ref g)||g.focus!=edit||g.menu!=IntPtr.Zero||(g.flags&0x1c)!=0)focusLost++;
        if(GetForegroundWindow()!=note)foregroundLost++;
        if(!GetCursorPos(out current)||mouse.x!=current.x||mouse.y!=current.y)pointerMoved++;
        var panel=Panel();int owner=panel==IntPtr.Zero?0:Owner(panel);
        if(owner!=0&&owner!=processId){
            using(var p=Process.GetProcessById(owner)){
                Require(string.Equals(p.MainModule.FileName,voicePath,StringComparison.OrdinalIgnoreCase),"Unexpected voice owner");
                processId=owner;exactProcess=true;
            }
        }
        panelVisible=owner>0&&IsWindowVisible(panel);
        Rect win,box,hud;
        int region=GetWindowRgnBox(panel,out box);
        GetWindowRect(panel,out win);GetWindowRect(tray,out hud);
        hudVisible=IsWindowVisible(tray)&&Owner(tray)==shellId;
        bool compact=hudVisible&&(GetWindowLongW(tray,-20)&0x08000000)!=0&&
            Math.Abs((hud.b-hud.y)*96-54*GetDpiForWindow(tray))<96;
        int art=panelVisible?ArtRegion(panel,owner,win):-1;
        if(panelVisible&&region==1&&art==1&&firstBothMasked<0)firstBothMasked=now;
        if(phase=="play"){
            playSamples++;
            if(!panelVisible||art<0)missingPairDuringAudio++;
            if(panelVisible&&region==1&&art==1)bothMaskedDuringAudio++;
        }
        if(panelVisible){
            if(firstPanel<0)firstPanel=now;
            if(region==1){
                if(firstMasked<0)firstMasked=now;
                masked++;if(compact)maskedWithHud++;
            }else{unmasked++;if(phase=="play")unmaskedDuringAudio++;}
        }
        if(compact){if(firstHud<0)firstHud=now;hudSamples++;if(phase=="play")hudWhilePlaying++;}
        if(now>=poll){
            poll=now+80;
            mic=processId!=0&&MicActive(processId);
            if(mic&&phase=="play")activeSamples++;
            if(mic&&phase=="start")warmMic++;
            string currentText=null;
            try{currentText=Read();}catch(InvalidOperationException){readTimeouts++;}
            if(currentText!=null&&currentText!=text){
                text=currentText;updates.Add(text);Log("text="+text);
                if(text!="AB"&&firstTextMs<0)firstTextMs=(int)now;
                if(phase=="play"&&text.Length>2&&text.Length<expected.Length&&text.EndsWith("B")&&
                    expected.StartsWith(text.Substring(0,text.Length-1),StringComparison.Ordinal)){
                    if(!partialPrefix){firstPrefix=text;firstPrefixMs=now-audioStart;}
                    partialPrefix=true;
                }
            }
        }
        string status="pid="+owner+" panel="+panelVisible+" x="+win.x+" y="+win.y+" size="+(win.r-win.x)+"x"+(win.b-win.y)+
          " region="+region+" art="+art+" HUD="+hudVisible+" size="+(hud.r-hud.x)+"x"+(hud.b-hud.y)+" mic="+mic+" focus="+g.focus+" fg="+GetForegroundWindow();
        if(status!=previous){Log(status);previous=status;}
    }
    public void Step(int ms){
        long end=clock.ElapsedMilliseconds+ms;
        do{Sample();Thread.Sleep(10);}while(clock.ElapsedMilliseconds<end);
        Sample();
    }
    public void PlayFixture(string wav,Action shot){
        Require(Focused()&&text=="AB","Unexpected document before audio");
        CableOnly();
        var src=ReadWave(wav);sourceSamples=src.Length*2;
        // Prime the virtual cable with 500 ms of silence on its first playback.
        const int lead=8000,gap=16000,tail=4000;
        var data=new short[lead+src.Length*2+gap+tail];
        Array.Copy(src,0,data,lead,src.Length);
        Array.Copy(src,0,data,lead+src.Length+gap,src.Length);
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
            phase="play";audioStart=clock.ElapsedMilliseconds;
            Step(1600);shot();
            while((Marshal.PtrToStructure<Header>(buffer).flags&1)==0){
                Require(clock.ElapsedMilliseconds-audioStart<data.Length/16+2800,"Wave playback timeout");
                Step(25);
            }
            played=true;audioEnd=clock.ElapsedMilliseconds;phase="tail";
        }finally{
            if(outputHandle!=IntPtr.Zero){
                waveOutReset(outputHandle);
                if(prepared)waveOutUnprepareHeader(outputHandle,buffer,len);
                waveOutClose(outputHandle);
            }
            pin.Free();Marshal.FreeHGlobal(buffer);
        }
    }
    public void Finish(){Step(160);text=Read();caretExact=At(expected.Length-1);focusStable=focusLost+foregroundLost+menuOpened+pointerMoved==0;}
    public void Close(){
        focusStable=focusLost+foregroundLost+menuOpened+pointerMoved==0;
        if(fgHook!=IntPtr.Zero)UnhookWinEvent(fgHook);
        if(focusHook!=IntPtr.Zero)UnhookWinEvent(focusHook);
        if(tray!=IntPtr.Zero&&Owner(tray)==shellId)PostMessageW(tray,16,IntPtr.Zero,IntPtr.Zero);
    }
}
