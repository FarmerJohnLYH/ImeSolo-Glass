# Child probe, invoked by vendor.ps1 only after NIHAO succeeds on its own blank document.
$ErrorActionPreference = 'Stop'
if ($env:GITHUB_ACTIONS -ne 'true' -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
    $env:RUNNER_OS -ne 'Windows' -or !$env:RUNNER_TEMP -or $InspectInstalled -or
    !$state.registered -or !$state.setupPid -or !$state.typed -or !$vendorHome -or
    $state.session -ne (Get-Process -Id $PID).SessionId -or !$note -or $note.HasExited -or
    $note.ProcessName -ne 'notepad' -or [VendorProbe]::ReadNote($note.Id) -ne '你好') {
    throw 'Fresh hosted vendor probe and its test Notepad required'
}
$exe=Join-Path $pwd 'pack\ImeSolo\ImeSolo.exe'
if (Get-Process -Name ImeSolo -ErrorAction SilentlyContinue) { throw 'Existing ImeSolo left untouched' }
Add-Type @'
using System;
using System.Runtime.InteropServices;
using System.Threading;
public static class OrbProbe {
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int x,y,r,b; }
    public class Box { public int x,y,width,height; public string hwnd; }
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32.dll")] static extern bool GetWindowRect(IntPtr w,out Rect r);
    [DllImport("user32.dll")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32.dll")] static extern int GetWindowRgn(IntPtr w,IntPtr rgn);
    [DllImport("gdi32.dll")] static extern IntPtr CreateRectRgn(int x,int y,int right,int bottom);
    [DllImport("gdi32.dll")] static extern bool DeleteObject(IntPtr obj);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)] static extern IntPtr GetProp(IntPtr w,string name);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("imm32.dll")] static extern IntPtr ImmGetDefaultIMEWnd(IntPtr w);
    [DllImport("user32.dll")] static extern IntPtr SendMessageTimeoutW(IntPtr w,uint msg,IntPtr wp,IntPtr lp,uint flags,int ms,out UIntPtr result);
    public static void ProbeControl(int cmd,int value) {
        var w=ImmGetDefaultIMEWnd(GetForegroundWindow());
        UIntPtr answer;
        if(w!=IntPtr.Zero) SendMessageTimeoutW(w,0x283,(IntPtr)cmd,(IntPtr)value,2,100,out answer);
    }
    public static string ImeMode() {
        var w=ImmGetDefaultIMEWnd(GetForegroundWindow());
        UIntPtr a,b;
        if(w==IntPtr.Zero || SendMessageTimeoutW(w,0x283,(IntPtr)1,IntPtr.Zero,2,100,out a)==IntPtr.Zero ||
           SendMessageTimeoutW(w,0x283,(IntPtr)5,IntPtr.Zero,2,100,out b)==IntPtr.Zero)return "unknown";
        return "mode="+a+" open="+b;
    }
    [DllImport("user32.dll")] public static extern bool ShowWindow(IntPtr w,int mode);
    [DllImport("user32.dll")] public static extern bool SetCursorPos(int x,int y);
    [DllImport("user32.dll")] static extern IntPtr WindowFromPoint(long p);
    [DllImport("user32.dll")] static extern IntPtr GetAncestor(IntPtr w,uint flags);
    [DllImport("user32.dll")] static extern void mouse_event(uint flags,uint dx,uint dy,uint data,UIntPtr extra);
    [DllImport("user32.dll")] static extern bool PostMessage(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    static IntPtr Owned(int id,string cls) {
        int pid; var h=FindWindow(cls,null);
        return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out pid)!=0 && pid==id ? h : IntPtr.Zero;
    }
    // -2 = missing / owner changed, -1 = hidden, 0 = default rectangle,
    // 1 = NULLREGION, 2/3 = non-empty. Treat missing separately from hidden.
    public static int Region(string hwnd) {
        var h=new IntPtr(Convert.ToInt64(hwnd,16));
        return RegionOf(h,0);
    }
    static int RegionOf(IntPtr h,int owner) {
        int pid;
        if(GetWindowThreadProcessId(h,out pid)==0 || (owner!=0 && pid!=owner))return -2;
        if(!IsWindowVisible(h))return -1;
        var rgn=CreateRectRgn(0,0,0,0);
        if(rgn==IntPtr.Zero)throw new Exception("CreateRectRgn failed");
        try{
            int kind=GetWindowRgn(h,rgn);
            return IsWindowVisible(h)?kind:-1;
        } finally{DeleteObject(rgn);}
    }
    public class Sample {
        public long ms; public int bar,face,foreground; public bool orb,exposed,invalid;
        public string centerHit;
    }
    static Thread sampler;
    static volatile bool sampling;
    static readonly System.Collections.Generic.List<Sample> samples=new System.Collections.Generic.List<Sample>();
    static string sampleError;
    public static void BeginSettings(string barId,string faceId,int pid,int appId) {
        var bar=new IntPtr(Convert.ToInt64(barId,16));
        var face=String.IsNullOrEmpty(faceId)?IntPtr.Zero:new IntPtr(Convert.ToInt64(faceId,16));
        Rect r;
        if(!GetWindowRect(bar,out r))throw new Exception("Missing native status rectangle");
        long center=((long)((r.y+r.b)/2)<<32)|(uint)((r.x+r.r)/2);
        var clock=System.Diagnostics.Stopwatch.StartNew();
        samples.Clear();sampleError=null;sampling=true;
        sampler=new Thread(()=>{
            try {
                do {
                    var s=new Sample{ms=clock.ElapsedMilliseconds,bar=RegionOf(bar,pid),
                        face=face==IntPtr.Zero?-3:RegionOf(face,pid),orb=Orb(appId)!=null};
                    GetWindowThreadProcessId(GetForegroundWindow(),out s.foreground);
                    var hit=GetAncestor(WindowFromPoint(center),2);
                    s.centerHit=hit.ToInt64().ToString("x");
                    s.invalid=s.bar==-2||s.face==-2;
                    s.exposed=s.bar==0||s.bar>1||s.face==0||s.face>1||hit==bar||(face!=IntPtr.Zero && hit==face);
                    samples.Add(s);
                    Thread.Sleep(10);
                } while(sampling);
            }catch(Exception e){sampleError=e.Message;}
        });
        sampler.IsBackground=true;sampler.Start();
    }
    public static Sample[] EndSettings() {
        sampling=false;sampler.Join();
        if(sampleError!=null)throw new Exception(sampleError);
        return samples.ToArray();
    }
    // Keep published state separate from the actual IME mode and typed text.
    public static long Prop(int id,string name) {
        var h=Owned(id,"ImeSolo.Orb");
        return h==IntPtr.Zero ? 0 : GetProp(h,name).ToInt64();
    }
    public static Box Orb(int id) {
        var h=Owned(id,"ImeSolo.Orb"); Rect r;
        if(h==IntPtr.Zero || !IsWindowVisible(h) || !GetWindowRect(h,out r))return null;
        return new Box{x=r.x,y=r.y,width=r.r-r.x,height=r.b-r.y,hwnd=h.ToInt64().ToString("x")};
    }
    public static bool Close(int id) {
        var h=Owned(id,"ImeSolo.LocalEvaluation.Tray");
        return h!=IntPtr.Zero && PostMessage(h,0x10,IntPtr.Zero,IntPtr.Zero);
    }
    public static bool CloseSettings(string hwnd,int id) {
        var h=new IntPtr(Convert.ToInt64(hwnd,16)); int pid;
        return GetWindowThreadProcessId(h,out pid)!=0 && pid==id && PostMessage(h,0x10,IntPtr.Zero,IntPtr.Zero);
    }
    [StructLayout(LayoutKind.Sequential)] struct Point { public int x,y; }
    [StructLayout(LayoutKind.Sequential)] struct Gui {
        public int size,flags; public IntPtr active,focus,capture,menu,move,caret; public Rect rc;
    }
    [DllImport("user32.dll")] static extern bool GetCursorPos(out Point p);
    [DllImport("user32.dll")] static extern bool GetGUIThreadInfo(uint id,ref Gui gui);
    static IntPtr Focus(){
        var gui=new Gui{size=Marshal.SizeOf(typeof(Gui))};
        return GetGUIThreadInfo(0,ref gui)?gui.focus:IntPtr.Zero;
    }
    static Point start;
    static volatile bool tracking;
    public static volatile bool moved;
    public static string Pointer(){
        Point pt;return GetCursorPos(out pt)?pt.x+","+pt.y:"unknown";
    }
    public static void Track(bool on){
        tracking=false;
        if(on){
            if(!GetCursorPos(out start))throw new Exception("No cursor position");
            moved=false;tracking=true;
        }
    }
    static Thread thread;
    static volatile bool running;
    public static volatile bool lost;
    public static void Watch() {
        var w=GetForegroundWindow(); running=true; lost=false;
        var focus=Focus();
        if(focus==IntPtr.Zero)throw new Exception("Missing editor focus");
        thread=new Thread(()=>{while(running){
            if(GetForegroundWindow()!=w || Focus()!=focus)lost=true;
            Point p;
            if(tracking && (!GetCursorPos(out p)||p.x!=start.x||p.y!=start.y))moved=true;
            Thread.Sleep(10);
        }});
        thread.IsBackground=true;thread.Start();
    }
    public static void Stop(){running=false; if(thread!=null)thread.Join();}
    public static void Click(string hwnd,int x,int y,bool right) {
        if(!SetCursorPos(x,y))throw new Exception("SetCursorPos failed");
        Thread.Sleep(70);
        var hit=GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2);
        if(hit==IntPtr.Zero || hit.ToInt64().ToString("x")!=hwnd || lost)
            throw new Exception("Unexpected hit "+hit.ToInt64().ToString("x")+" expected "+hwnd+" lost="+lost);
        mouse_event(right?8u:2u,0,0,0,UIntPtr.Zero);Thread.Sleep(35);
        mouse_event(right?16u:4u,0,0,0,UIntPtr.Zero);
    }
}
'@
$report=[ordered]@{exeSHA256=(Get-FileHash $exe).Hash;pass=$false;geometry=$false;english=$false;chinese=$false;settings=$false;dictations=@();focus=$false;frames=@()}
$app=$null
function Get-Bar {
    [VendorProbe]::Windows() | Where-Object {
        $_.visible -and $_.process -eq 'iFlyInput' -and $_.title -eq 'StatusView' -and
        [OrbProbe]::Region($_.hwnd) -in 0,2,3
    } | Select-Object -First 1
}
function Save-OrbFrame([string]$Label) {
    $wins=@([VendorProbe]::Windows() | Where-Object visible)
    $decoration=$wins | Where-Object { $_.pid -eq $report.original.pid -and !$_.title -and $_.cls -eq 'BaseGui' -and $_.width -eq $report.original.width -and $_.height -eq $report.original.height -and $_.x -eq $report.original.x -and $_.y -eq $report.original.y } | Select-Object -First 1
    $frame=[ordered]@{
        mode=[OrbProbe]::ImeMode();pointer=[OrbProbe]::Pointer()
        decorationRegion=if($decoration){[OrbProbe]::Region($decoration.hwnd)}else{-1}
        label=$Label;foreground=[VendorProbe]::ForegroundPid();orb=[OrbProbe]::Orb($app.Id);windows=$wins
        barRegion=[OrbProbe]::Region($report.original.hwnd)
        'ImeSolo.OrbLang'=[OrbProbe]::Prop($app.Id,'ImeSolo.OrbLang')   # 1 Chinese, 2 English, 3 unknown
        'ImeSolo.OrbState'=[OrbProbe]::Prop($app.Id,'ImeSolo.OrbState') # 1 idle, 2 dictating, 3 transcribing
    }
    $report.frames+=@($frame)
    Write-Host "ORB $Label $([OrbProbe]::ImeMode()) region=$($frame.barRegion) lang=$($frame['ImeSolo.OrbLang']) state=$($frame['ImeSolo.OrbState'])"
    $b=[Windows.Forms.Screen]::PrimaryScreen.Bounds
    $bmp=[Drawing.Bitmap]::new($b.Width,$b.Height)
    try {
        $g=[Drawing.Graphics]::FromImage($bmp)
        try {$g.CopyFromScreen($b.X,$b.Y,0,0,$bmp.Size,[Drawing.CopyPixelOperation]::SourceCopy)} finally {$g.Dispose()}
        $bmp.Save((Join-Path $folder "orb-$Label.png"),[Drawing.Imaging.ImageFormat]::Png)
        $w=[Math]::Min(480,$b.Width);$h=[Math]::Min(180,$b.Height)
        $area=[Drawing.Rectangle]::new(($b.Width-$w),($b.Height-$h),$w,$h)
        $crop=$bmp.Clone($area,$bmp.PixelFormat)
        try {$crop.Save((Join-Path $folder "orb-$Label-tray.png"),[Drawing.Imaging.ImageFormat]::Png)} finally {$crop.Dispose()}
    } finally {$bmp.Dispose()}
}
function Wait-Orb {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do {
        $ball=[OrbProbe]::Orb($app.Id)
        $bar=Get-Bar
        if($ball -and !$bar){return $ball}
        if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
        Start-Sleep -Milliseconds 90
    } while($timer.ElapsedMilliseconds -lt 10000)
    throw "No folded orb"
}
function Invoke-OrbClick([bool]$Right) {
    $ball=Wait-Orb
    if($ball.width -ne 24 -or $ball.height -ne 24){throw 'Expected 24x24 orb'}
    [OrbProbe]::Click($ball.hwnd,($ball.x+12),($ball.y+12),$Right)
    Start-Sleep -Milliseconds 280
}
function Test-OrbTyping([string]$Label,[switch]$Toggle) {
    $before=[VendorProbe]::ReadNote($note.Id)
    if($Toggle){Invoke-OrbClick $false; $null=[OrbProbe]::SetCursorPos(260,200)}
    foreach($k in 'NIHAO'.ToCharArray()){[VendorProbe]::Key($note.Id,[byte]$k)}
    Start-Sleep -Milliseconds 300
    [VendorProbe]::Key($note.Id,32)
    Start-Sleep -Milliseconds 350
    $after=[VendorProbe]::ReadNote($note.Id)
    Save-OrbFrame $Label
    Write-Host "ORB $Label before=[$before] after=[$after]"
    if(!$after.StartsWith($before)){return '(prefix changed)'}
    return $after.Substring($before.Length)
}
function Test-Dictation([string]$Locale,[bool]$Cancel) {
    $end=if($Cancel){'esc'}else{'f9'}
    $name="$Locale-$end"
    $lang=if($Locale -eq 'zh'){1}else{2}
    $expected=if($Locale -eq 'zh'){'你好'}else{'nihao '}
    $row=[ordered]@{name=$name;pass=$false;before=[OrbProbe]::ImeMode();textBefore=[VendorProbe]::ReadNote($note.Id)
        pointerBefore=[OrbProbe]::Pointer();langBefore=[OrbProbe]::Prop($app.Id,'ImeSolo.OrbLang')}
    $report.dictations+=@($row)
    [OrbProbe]::Track($true)
    try {
        [VendorProbe]::Key($note.Id,120) # F9
        $timer=[Diagnostics.Stopwatch]::StartNew()
        Start-Sleep -Milliseconds 550
        Save-OrbFrame "$name-live"
        $mid=$report.frames[-1]
        $row.live=$mid['ImeSolo.OrbState'];$row.during=$mid.mode
        $row.liveVisible=[bool]$mid.orb
        if($Cancel){
            # Deliberately change languages during capture. Merely restoring
            # a status flag will fail the independent NIHAO typing check.
            [VendorProbe]::Key($note.Id,16)
            Start-Sleep -Milliseconds 270
            $row.flipped=[OrbProbe]::ImeMode()
            if($row.flipped -eq $row.before -or $row.flipped -eq 'unknown'){throw 'Shift did not change the language'}
        }
        $delay=1110-$timer.ElapsedMilliseconds
        if($delay -gt 0){Start-Sleep -Milliseconds $delay}
        $row.holdMs=$timer.ElapsedMilliseconds+90
        $key=if($Cancel){27}else{120}
        [VendorProbe]::Key($note.Id,$key)
        $timer.Restart()
        do {
            Start-Sleep -Milliseconds 100
            $icon=[OrbProbe]::Prop($app.Id,'ImeSolo.OrbState')
        }while(($icon -ne 1 -or $timer.ElapsedMilliseconds -lt 650) -and $timer.ElapsedMilliseconds -lt 8000)
        Save-OrbFrame "$name-idle"
        $idle=$report.frames[-1]
        $row.after=$idle.mode;$row.idle=$idle['ImeSolo.OrbState'];$row.langAfter=$idle['ImeSolo.OrbLang']
        $row.textAfter=[VendorProbe]::ReadNote($note.Id)
        $row.pointerAfter=[OrbProbe]::Pointer()
        $row.pointerStable=![OrbProbe]::moved -and $row.pointerBefore -eq $row.pointerAfter
        $row.focus=![OrbProbe]::lost -and [VendorProbe]::ForegroundPid() -eq $note.Id
    } finally { [OrbProbe]::Track($false) }
    # Check the language with genuine keystrokes after each stop, independently of the icon.
    $row.typed=Test-OrbTyping "$name-typed"
    $row.modeStable=$row.before -ne 'unknown' -and $row.before -eq $row.after
    $row.pass=$row.modeStable -and $row.langBefore -eq $lang -and $row.langAfter -eq $lang -and
        $row.pointerStable -and $row.focus -and $row.liveVisible -and $row.live -eq 2 -and $row.idle -eq 1 -and
        $row.textBefore -ceq $row.textAfter -and $row.typed -ceq $expected
    Write-Host ('ORB dictation '+($row|ConvertTo-Json -Compress))
}
function Test-InputSettings {
    if(Get-Process iFlyIMEConfig -ErrorAction SilentlyContinue){throw 'Existing configuration left untouched'}
    $cfg=Join-Path $vendorHome 'iFlyIMEConfig.exe'
    $ball=Wait-Orb
    # Independent sampling includes the click, launch, CIM query and rendering delay.
    [OrbProbe]::BeginSettings($report.original.hwnd,$report.face.hwnd,$report.original.pid,$app.Id)
    try {
        [OrbProbe]::Click($ball.hwnd,($ball.x+12),($ball.y+12),$true)
        $timer=[Diagnostics.Stopwatch]::StartNew()
        $window=$null
        do {
            $window=[VendorProbe]::Windows() | Where-Object { $_.visible -and $_.process -eq 'iFlyIMEConfig' -and
                $_.width -ge 920 -and $_.height -gt 0 -and [Math]::Abs($_.width/$_.height-940/580) -lt 0.06 } | Select-Object -First 1
            if($window){break}
            Start-Sleep -Milliseconds 70
        } while($timer.ElapsedMilliseconds -lt 8500)
        if(!$window){throw 'Input settings not shown'}
        $proc=Get-Process -Id $window.pid
        if($proc.Path -ne $cfg -or $proc.SessionId -ne $state.session){throw 'Unexpected settings owner'}
        try {
            $cmd=(Get-CimInstance Win32_Process -Filter "ProcessId=$($window.pid)" -Property CommandLine).CommandLine
            if($cmd -notmatch '(?:^|\s)--select\s+1\s*$'){throw 'Unexpected settings argument; no capture'}
            $report.settingsArgs='--select 1'
            Start-Sleep -Milliseconds 950
            if([VendorProbe]::ForegroundPid() -ne $window.pid){throw 'Settings not foreground'}
            $report.settingsBar=[OrbProbe]::Region($report.original.hwnd)
            $report.settingsFace=if($report.face){[OrbProbe]::Region($report.face.hwnd)}else{-1}
            $report.settingsOrb=[OrbProbe]::Orb($app.Id)
            $bmp=[Drawing.Bitmap]::new($window.width,$window.height)
            try {
                $g=[Drawing.Graphics]::FromImage($bmp)
                try {$g.CopyFromScreen($window.x,$window.y,0,0,$bmp.Size)} finally {$g.Dispose()}
                $bmp.Save((Join-Path $folder 'orb-04-input.png'),[Drawing.Imaging.ImageFormat]::Png)
            } finally {$bmp.Dispose()}
            $report.settingsCaptured=$true
        } finally {
            $null=[OrbProbe]::CloseSettings($window.hwnd,$window.pid)
            Start-Sleep -Milliseconds 600
            $report.settingsClosed=!([VendorProbe]::Windows() | Where-Object { $_.visible -and $_.hwnd -eq $window.hwnd })
        }
    } finally {
        $report.settingsSamples=@([OrbProbe]::EndSettings())
        $report.settingsRegionKey='-3 not installed, -2 missing or wrong owner, -1 hidden, 0 visible rectangle, 1 empty, 2/3 visible region'
        $report.settingsHiddenCount=@($report.settingsSamples | Where-Object { $_.bar -eq -1 -or $_.face -eq -1 }).Count
        $report.settingsExposedCount=@($report.settingsSamples | Where-Object exposed).Count
        $report.settingsInvalidCount=@($report.settingsSamples | Where-Object invalid).Count
        $report.settingsOrbHiddenCount=@($report.settingsSamples | Where-Object {!$_.orb}).Count
        $report.settingsFolded=$report.settingsOrbHiddenCount -eq 0 -and $report.settingsSamples.Count -gt 0 -and $report.settingsInvalidCount -eq 0 -and
            $report.settingsExposedCount -eq 0 -and $report.settingsBar -eq 1 -and
            (!$report.face -or $report.settingsFace -eq 1) -and [bool]$report.settingsOrb
        $report.settings=$report.settingsFolded -and $report.settingsCaptured
        Write-Host "ORB settings samples=$($report.settingsSamples.Count) hidden=$($report.settingsHiddenCount) exposed=$($report.settingsExposedCount) invalid=$($report.settingsInvalidCount) orb=$([bool]$report.settingsOrb)"
    }
}
try {
    $null=[OrbProbe]::ShowWindow([VendorProbe]::GetForegroundWindow(),3)
    $report.original=Get-Bar
    if(!$report.original){throw 'Missing original iFlyInput StatusView'}
    $report.face=[VendorProbe]::Windows() | Where-Object {
        $_.visible -and $_.pid -eq $report.original.pid -and !$_.title -and $_.cls -eq 'BaseGui' -and
        $_.width -eq $report.original.width -and $_.height -eq $report.original.height -and
        $_.x -eq $report.original.x -and $_.y -eq $report.original.y } | Select-Object -First 1
    if([VendorProbe]::ForegroundPid() -ne $note.Id){throw 'Notepad lost foreground'}
    [OrbProbe]::Watch()
    $app=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -ArgumentList '--background' -PassThru
    $report.ball=Wait-Orb
    $report.geometry=$report.ball.width -eq 24 -and $report.ball.height -eq 24
    Start-Sleep -Milliseconds 300
    Save-OrbFrame '01-zh'
    $report.labels=$report.frames[-1]['ImeSolo.OrbLang'] -eq 1
    $report.englishText=Test-OrbTyping '02-en' -Toggle
    $report.english=$report.englishText -ceq 'nihao '
    $report.labels=$report.labels -and $report.frames[-1]['ImeSolo.OrbLang'] -eq 2
    Test-Dictation 'en' $false
    Test-Dictation 'en' $true
    $report.chineseText=Test-OrbTyping '03-zh' -Toggle
    $report.chinese=$report.chineseText -ceq '你好'
    $report.labels=$report.labels -and $report.frames[-1]['ImeSolo.OrbLang'] -eq 1
    Test-Dictation 'zh' $false
    Test-Dictation 'zh' $true
    [OrbProbe]::Stop()
    $report.focus=![OrbProbe]::lost -and [VendorProbe]::ForegroundPid() -eq $note.Id
    $report.dictationPass=$report.dictations.Count -eq 4 -and @($report.dictations | Where-Object {!$_.pass}).Count -eq 0
    if($env:PROBE_IME -eq '1'){
        $report.controls=@()
        foreach($cmd in 6,2){
            foreach($val in 0,1,2,0,1){
                [OrbProbe]::ProbeControl($cmd,$val)
                Start-Sleep -Milliseconds 350
                if([VendorProbe]::ForegroundPid() -ne $note.Id){throw 'Probe foreground lost'}
                $line="control=$cmd value=$val $([OrbProbe]::ImeMode())"
                $report.controls+=$line
                Write-Host "IME $line"
            }
        }
    }
    $report.testingSettings=$true
    Test-InputSettings
} catch {
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    Write-Warning "ORB $($report.error) at $($report.line)"
    if($app -and !$report.testingSettings -and [VendorProbe]::ForegroundPid() -eq $note.Id){try { Save-OrbFrame 'failure' } catch {Write-Warning $_.Exception.Message}}
} finally {
    [OrbProbe]::Stop()
    if($app -and !$app.HasExited){
        $report.closeRequested=[OrbProbe]::Close($app.Id)
        $report.exited=$app.WaitForExit(3500)
        $report.restored=([OrbProbe]::Region($report.original.hwnd) -in 0,2,3) -and
            (!$report.face -or [OrbProbe]::Region($report.face.hwnd) -in 0,2,3)
    }
    $report.folded=@($report.frames | Where-Object { !$_.orb -or $_.barRegion -ne 1 -or $_.decorationRegion -notin -1,1 }).Count -eq 0
    $report.corePass=$report.geometry -and $report.english -and $report.chinese -and $report.focus -and $report.labels -and $report.folded
    $report.pass=[bool]($report.corePass -and $report.dictationPass -and $report.settings -and $report.settingsClosed -and $report.restored -and $report.exited)
    [IO.File]::WriteAllText((Join-Path $folder 'orb.json'),($report | ConvertTo-Json -Depth 8))
    Write-Host "ORB pass=$($report.pass) geometry=$($report.geometry) en=$($report.english) zh=$($report.chinese) focus=$($report.focus) dictation=$($report.dictationPass) settings=$($report.settings) closed=$($report.settingsClosed) folded=$($report.folded) restored=$($report.restored) exited=$($report.exited)"
}
