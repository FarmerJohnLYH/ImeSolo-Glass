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
    public static string ImeMode() {
        var w=ImmGetDefaultIMEWnd(GetForegroundWindow());
        UIntPtr a,b;
        SendMessageTimeoutW(w,0x283,(IntPtr)1,IntPtr.Zero,2,100,out a);
        SendMessageTimeoutW(w,0x283,(IntPtr)5,IntPtr.Zero,2,100,out b);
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
    // -1 = hidden, 0 = default rectangular window, 1 = NULLREGION, 2/3 = non-empty.
    public static int Region(string hwnd) {
        var h=new IntPtr(Convert.ToInt64(hwnd,16));
        if(!IsWindowVisible(h))return -1;
        var rgn=CreateRectRgn(0,0,0,0);
        if(rgn==IntPtr.Zero)throw new Exception("CreateRectRgn failed");
        try{return GetWindowRgn(h,rgn);} finally{DeleteObject(rgn);}
    }
    // Query even when the orb is hidden while the native bar is expanded.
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
    static Thread thread;
    static volatile bool running;
    public static volatile bool lost;
    public static void Watch() {
        var w=GetForegroundWindow(); running=true; lost=false;
        thread=new Thread(()=>{while(running){if(GetForegroundWindow()!=w)lost=true;Thread.Sleep(10);}});
        thread.IsBackground=true;thread.Start();
    }
    public static void Stop(){running=false; if(thread!=null)thread.Join();}
    public static void Click(string hwnd,int x,int y,bool right,string alternate=null) {
        if(!SetCursorPos(x,y))throw new Exception("SetCursorPos failed");
        Thread.Sleep(70);
        var hit=GetAncestor(WindowFromPoint(((long)y<<32)|(uint)x),2);
        if(hit==IntPtr.Zero || (hit.ToInt64().ToString("x")!=hwnd && hit.ToInt64().ToString("x")!=alternate) || lost)
            throw new Exception("Unexpected hit "+hit.ToInt64().ToString("x")+" expected "+hwnd+" lost="+lost);
        mouse_event(right?8u:2u,0,0,0,UIntPtr.Zero);Thread.Sleep(35);
        mouse_event(right?16u:4u,0,0,0,UIntPtr.Zero);
    }
}
'@
$report=[ordered]@{pass=$false;geometry=$false;english=$false;chinese=$false;expanded=$false;hoverHeld=$false;retreated=$false;focus=$false;frames=@()}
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
function Wait-Orb([bool]$Expanded) {
    $timer=[Diagnostics.Stopwatch]::StartNew()
    do {
        $ball=[OrbProbe]::Orb($app.Id)
        $bar=Get-Bar
        if($Expanded -and $bar){return $bar}
        if(!$Expanded -and $ball -and !$bar){return $ball}
        if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
        Start-Sleep -Milliseconds 90
    } while($timer.ElapsedMilliseconds -lt 10000)
    throw "Timeout waiting for expanded=$Expanded"
}
function Invoke-OrbClick([bool]$Right) {
    $ball=Wait-Orb $false
    if($ball.width -ne 24 -or $ball.height -ne 24){throw 'Expected 24x24 orb'}
    [OrbProbe]::Click($ball.hwnd,($ball.x+12),($ball.y+12),$Right)
    Start-Sleep -Milliseconds 280
}
function Test-OrbTyping([string]$Label) {
    $before=[VendorProbe]::ReadNote($note.Id)
    Invoke-OrbClick $false
    $null=[OrbProbe]::SetCursorPos(260,200)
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
try {
    $null=[OrbProbe]::ShowWindow([VendorProbe]::GetForegroundWindow(),3)
    $report.original=Get-Bar
    if(!$report.original){throw 'Missing original iFlyInput StatusView'}
    if([VendorProbe]::ForegroundPid() -ne $note.Id){throw 'Notepad lost foreground'}
    [OrbProbe]::Watch()
    $app=Start-Process -FilePath $exe -WorkingDirectory (Split-Path $exe) -PassThru
    $report.ball=Wait-Orb $false
    $report.geometry=$report.ball.width -eq 24 -and $report.ball.height -eq 24
    Start-Sleep -Milliseconds 300
    Save-OrbFrame '01-zh'
    $report.englishText=Test-OrbTyping '02-en'
    $report.english=$report.englishText -eq 'nihao '
    $report.chineseText=Test-OrbTyping '03-zh'
    $report.chinese=$report.chineseText -eq '你好'
    $report.labels=($report.frames[0]['ImeSolo.OrbLang'] -eq 1 -and $report.frames[1]['ImeSolo.OrbLang'] -eq 2 -and $report.frames[2]['ImeSolo.OrbLang'] -eq 1)
    Invoke-OrbClick $true
    $report.bar=Wait-Orb $true
    $report.expanded=$report.bar.pid -eq $report.original.pid
    $bar=$report.bar
    if(![OrbProbe]::SetCursorPos(($bar.x+[Math]::Floor($bar.width/2)),($bar.y+[Math]::Floor($bar.height/2)))){throw 'Cannot hover over StatusView'}
    $hover=[Diagnostics.Stopwatch]::StartNew()
    do {
        if([OrbProbe]::Region($bar.hwnd) -notin 0,2,3){throw 'StatusView closed while hovered'}
        Start-Sleep -Milliseconds 50
    } while($hover.ElapsedMilliseconds -lt 1700)
    $report.hoverMs=$hover.ElapsedMilliseconds
    $report.hoverHeld=(Get-Bar).hwnd -eq $bar.hwnd
    Save-OrbFrame '04-expanded'
    if(![OrbProbe]::SetCursorPos(260,200)){throw 'Cannot move away from StatusView'}
    $timer=[Diagnostics.Stopwatch]::StartNew()
    while([OrbProbe]::Region($bar.hwnd) -in 0,2,3 -and $timer.ElapsedMilliseconds -lt 5000){Start-Sleep -Milliseconds 30}
    $report.retreatMs=$timer.ElapsedMilliseconds
    $null=Wait-Orb $false
    $report.retreated=[OrbProbe]::Region($bar.hwnd) -eq 1 -and $report.retreatMs -ge 1000 -and $report.retreatMs -le 2000
    Save-OrbFrame '05-retreated'
    [OrbProbe]::Stop()
    $report.focus=![OrbProbe]::lost -and [VendorProbe]::ForegroundPid() -eq $note.Id
    $report.pass=$report.labels -and $report.geometry -and $report.english -and $report.chinese -and $report.expanded -and $report.hoverHeld -and $report.retreated -and $report.focus
    # Observe only. No subsequent input is sent to any vendor prompt or modal.
    if($report.focus) {
        Invoke-OrbClick $true
        $bar=Wait-Orb $true
        $visible=@([VendorProbe]::Windows() | Where-Object visible)
        if($bar.pid -eq $report.original.pid -and [VendorProbe]::ForegroundPid() -eq $note.Id -and
           ("$($bar.width)x$($bar.height)" -in '144x25','171x29') -and
           !($visible | Where-Object { $_.title -match '许可|隐私|同意|授权|协议|登录|License|Privacy|Consent' })) {
            $face=$visible | Where-Object { $_.pid -eq $bar.pid -and !$_.title -and $_.cls -eq 'BaseGui' -and $_.width -eq $bar.width -and $_.height -eq $bar.height -and $_.x -eq $bar.x -and $_.y -eq $bar.y } | Select-Object -First 1
            $target=if($face){$face.hwnd}else{$bar.hwnd}
            [OrbProbe]::Click($target,($bar.x+[Math]::Round(0.58*$bar.width)),($bar.y+[Math]::Floor($bar.height/2)),$false,$bar.hwnd)
            $null=[OrbProbe]::SetCursorPos(260,200)
            Start-Sleep -Milliseconds 350
            Save-OrbFrame '06-mic'
            Start-Sleep -Milliseconds 2800
            Save-OrbFrame '07-mic'
            $report.voice=@($report.frames[-2].windows+$report.frames[-1].windows | Where-Object { $_.hwnd -notin $visible.hwnd } | Sort-Object hwnd -Unique)
            $speech=$report.frames[-1].windows | Where-Object { $_.process -eq 'iFlyVoice' -and $_.title -eq '语音悬浮窗' -and $_.width -eq 238 -and $_.height -eq 118 } | Select-Object -First 1
            if($speech -and [VendorProbe]::ForegroundPid() -eq $note.Id){
                $report.nativeLive=($report.frames[-1]['ImeSolo.OrbState'] -eq 2)
                [VendorProbe]::Click(($speech.x+118),($speech.y+50))
                Start-Sleep -Milliseconds 1750
                Save-OrbFrame '08-stopped'
                $report.nativeIdle=($report.frames[-1]['ImeSolo.OrbState'] -eq 1)
                $report.nativeFocus=([VendorProbe]::ForegroundPid() -eq $note.Id)
            }
            Write-Host ('ORB new windows after microphone click '+(ConvertTo-Json -InputObject $report.voice -Compress))
        } else { $report.micSkipped='Unexpected geometry, foreground or vendor prompt' }
    }
} catch {
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    Write-Warning "ORB $($report.error) at $($report.line)"
    if($app){try { Save-OrbFrame 'failure' } catch {Write-Warning $_.Exception.Message}}
} finally {
    [OrbProbe]::Stop()
    if($app -and !$app.HasExited){
        $report.closeRequested=[OrbProbe]::Close($app.Id)
        $report.exited=$app.WaitForExit(3500)
        $report.restored=([OrbProbe]::Region($report.original.hwnd) -in 0,2,3)
    }
    $report.visible=@($report.frames | Where-Object { $_.orb -and $_.decorationRegion -notin -1,1 }).Count -eq 0
    $report.corePass=$report.pass -and $report.visible
    $report.pass=[bool]($report.corePass -and $report.nativeLive -and $report.nativeIdle -and $report.nativeFocus -and $report.restored -and $report.exited)
    [IO.File]::WriteAllText((Join-Path $folder 'orb.json'),($report | ConvertTo-Json -Depth 8))
    Write-Host "ORB pass=$($report.pass) geometry=$($report.geometry) en=$($report.english) zh=$($report.chinese) expanded=$($report.expanded) hover=$($report.hoverHeld) retreated=$($report.retreated) retreatMs=$($report.retreatMs) focus=$($report.focus) exited=$($report.exited)"
}
