# Exercise the shipping UI only on a new disposable Windows runner.
# The two notification-icon callbacks are posted to the real tray owner.
# All in-window input (including global conflicts) goes through Windows.
param([string]$PortableDir = "$pwd\pack\ImeSolo",[switch]$LoadControlsOnly)
$ErrorActionPreference='Stop'
if ($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive) {throw 'Isolated interactive desktop required'}
if (Get-Process ImeSolo -ErrorAction SilentlyContinue) {throw 'An instance is already running'}
$null=New-Item -ItemType Directory -Path "$pwd\observations" -Force
if (!('GlassKeyReview' -as [type])) {
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
using System.Threading;

public static class GlassKeyReview {
    struct Rect { public int x,y,right,bottom; }
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string title);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr h,out int pid);
    [DllImport("user32")] static extern bool GetWindowRect(IntPtr h,out Rect r);
    [DllImport("user32")] static extern bool GetMenuItemRect(IntPtr h,IntPtr menu,uint i,out Rect r);
    [DllImport("user32")] static extern IntPtr GetSubMenu(IntPtr menu,int i);
    [DllImport("user32")] static extern IntPtr SendMessage(IntPtr h,int msg,IntPtr w,IntPtr l);
    [DllImport("user32")] static extern bool PostMessage(IntPtr h,int msg,IntPtr w,IntPtr l);
    [DllImport("user32")] static extern bool SetForegroundWindow(IntPtr h);
    [DllImport("user32")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] static extern bool SetCursorPos(int x,int y);
    [DllImport("user32")] static extern void mouse_event(uint f,uint x,uint y,uint d,UIntPtr u);
    [DllImport("user32")] static extern void keybd_event(byte vk,byte sc,uint f,UIntPtr u);
    [DllImport("user32")] static extern bool RegisterHotKey(IntPtr h,int id,int mod,int key);
    [DllImport("user32")] static extern bool UnregisterHotKey(IntPtr h,int id);
    [DllImport("user32")] public static extern bool AllowSetForegroundWindow(int pid);
    static IntPtr owner;
    static int app;
    static IntPtr Window(string cls) {
        IntPtr h=FindWindow(cls,null);
        int pid;
        return h!=IntPtr.Zero && GetWindowThreadProcessId(h,out pid)!=0 && pid==app ? h : IntPtr.Zero;
    }
    public static void Start(int pid){
        app=pid;
        for(int i=0;i<60;i++) {
            owner=Window("ImeSolo.LocalEvaluation.Tray");
            if(owner!=IntPtr.Zero)return;
            Thread.Sleep(100);
        }
        throw new Exception("Tray window missing");
    }
    [StructLayout(LayoutKind.Sequential)]
    struct Pt { public int x,y; }
    [DllImport("user32")] static extern IntPtr WindowFromPoint(Pt p);
    static IntPtr Editor(){
        IntPtr h=Window("ImeSolo.Keys");
        if(h==IntPtr.Zero)throw new Exception("No keyboard editor");
        // A synthetic notification has no input privileges of its own. On
        // new desktops the session may also still be connecting. Do not click
        // anything until hit testing verifies the new panel owns the point.
        IntPtr under=IntPtr.Zero;
        bool positioned=false;
        for(int pass=0;pass<18 && GetForegroundWindow()!=h;pass++){
            if(pass==0)SetForegroundWindow(h);
            Thread.Sleep(240);
            if(GetForegroundWindow()==h)break;
            if(!GetWindowRect(h,out Rect r))throw new Exception("Panel disappeared");
            var p=new Pt{x=(r.x+r.right)/2,y=r.y+(r.bottom-r.y)*40/504};
            under=WindowFromPoint(p);
            if(under==h && (positioned=SetCursorPos(p.x,p.y))){
                Thread.Sleep(80);
                if(WindowFromPoint(p)!=h)continue;
                mouse_event(2,0,0,0,UIntPtr.Zero); Thread.Sleep(60);
                mouse_event(4,0,0,0,UIntPtr.Zero); Thread.Sleep(250);
            }
        }
        if(GetForegroundWindow()!=h)throw new Exception("Editor not in foreground: panel="+h+" under="+under+" cursor="+positioned+" foreground="+GetForegroundWindow());
        return h;
    }
    public static void Open(bool right){
        IntPtr edit=Window("ImeSolo.Keys");
        if(right && edit!=IntPtr.Zero){
            PostMessage(edit,16,IntPtr.Zero,IntPtr.Zero);
            Thread.Sleep(240);
        }
        AllowSetForegroundWindow(app);
        SetCursorPos(right?310:720,right?280:440);
        if(!PostMessage(owner,0x8001,(IntPtr)1,(IntPtr)(right?0x205:0x202)))throw new Exception("Tray event failed");
        Thread.Sleep(500);
        if(!right)Editor();
    }
    [DllImport("user32")] static extern bool GetMenuItemRect(IntPtr h,IntPtr menu,int i,out Rect r);
    [DllImport("user32")] static extern uint GetMenuItemID(IntPtr menu,int index);
    public static void MenuClick(uint id){
        IntPtr p=Window("#32768");
        if(p==IntPtr.Zero)throw new Exception("No menu");
        IntPtr m=SendMessage(p,0x01E1,IntPtr.Zero,IntPtr.Zero);
        Rect r;
        for(int i=0;i<14;i++) if(GetMenuItemID(m,i)==id && GetMenuItemRect(IntPtr.Zero,m,i,out r)){
            SetCursorPos((r.x+r.right)/2,(r.y+r.bottom)/2);
            Thread.Sleep(120);
            mouse_event(2,0,0,0,UIntPtr.Zero); Thread.Sleep(40);
            mouse_event(4,0,0,0,UIntPtr.Zero); Thread.Sleep(380);
            return;
        }
        throw new Exception("Menu entry missing");
    }
    public static bool Submenu(){
        IntPtr popup=Window("#32768");
        if(popup==IntPtr.Zero)return false;
        IntPtr m=SendMessage(popup,0x01E1,IntPtr.Zero,IntPtr.Zero);
        Rect r;
        for(int i=0;i<12;i++)if(GetSubMenu(m,i)!=IntPtr.Zero && GetMenuItemRect(IntPtr.Zero,m,(uint)i,out r)){
            SetCursorPos((r.x+r.right)/2,(r.y+r.bottom)/2);
            Thread.Sleep(850);
            return true;
        }
        return false;
    }
    public static int[] Position(int x,int y){
        Rect r;
        if(!GetWindowRect(Editor(),out r))throw new Exception("No rectangle");
        return new int[]{r.x+(r.right-r.x)*x/404,r.y+(r.bottom-r.y)*y/504};
    }
    public static void Click(int x,int y){
        Rect r;
        if(!GetWindowRect(Editor(),out r))throw new Exception("No rectangle");
        SetCursorPos(r.x+(r.right-r.x)*x/404,r.y+(r.bottom-r.y)*y/504);
        Thread.Sleep(70);
        mouse_event(2,0,0,0,UIntPtr.Zero);
        Thread.Sleep(55);
        mouse_event(4,0,0,0,UIntPtr.Zero);
        Thread.Sleep(100);
        SetCursorPos(r.right+20,r.bottom-15);
        Thread.Sleep(90);
    }
    static void Key(int vk,bool down){
        keybd_event((byte)vk,0,down?0U:2U,UIntPtr.Zero);
        Thread.Sleep(60);
    }
    public static void Chord(int vk,int mods){
        Editor();
        if((mods&1)!=0)Key(0xA4,true);
        if((mods&2)!=0)Key(0xA2,true);
        if((mods&4)!=0)Key(0xA0,true);
        try { Key(vk,true);Key(vk,false); }
        finally {
            if((mods&4)!=0)Key(0xA0,false);
            if((mods&2)!=0)Key(0xA2,false);
            if((mods&1)!=0)Key(0xA4,false);
        }
    }
    public static bool PanelOpen(){return Window("ImeSolo.Keys")!=IntPtr.Zero;}
    public static bool Conflict(){
        bool reserved=RegisterHotKey(IntPtr.Zero,0x5ac,6,0x59);
        try { Chord(0x59,6); Thread.Sleep(250); }
        finally { if(reserved)UnregisterHotKey(IntPtr.Zero,0x5ac); }
        return reserved;
    }
    public static void Close(){
        if(Window("#32768")!=IntPtr.Zero) {
            Key(27,true);Key(27,false);
            if(Window("#32768")!=IntPtr.Zero){Key(27,true);Key(27,false);}
        }
        if(owner!=IntPtr.Zero)PostMessage(owner,16,IntPtr.Zero,IntPtr.Zero);
    }
}
'@
}
if($LoadControlsOnly){return}
$dir=Join-Path $env:TEMP ('keys-'+[guid]::NewGuid().ToString('N'))
$null=New-Item -ItemType Directory -Path $dir
Copy-Item "$PortableDir\ImeSolo.exe" $dir
if(Test-Path "$PortableDir\runtime"){Copy-Item "$PortableDir\runtime" $dir -Recurse}
function Shot([string]$Name) {
    Start-Sleep -Milliseconds 240
    & "$PSScriptRoot/snapshot.ps1" "hot-$Name"
    if (!(Test-Path "$pwd\observations\hot-$Name.png")){throw "Missing screenshot $Name"}
}
function Check-Binding([int]$Wanted) {
    $text=[IO.File]::ReadAllText("$dir\ImeSolo.ini")
    if($text -notmatch "(?m)^Shortcut=$Wanted\s*$"){throw "Expected shortcut $Wanted"}
}
function Check-Option([string]$Key,[int]$Wanted) {
    $ini=Join-Path $dir 'ImeSolo.ini'
    for ($i=0; $i -lt 15; $i++){
        if ((Test-Path $ini) -and [IO.File]::ReadAllText($ini) -match "(?m)^$Key=$Wanted\s*$"){return}
        Start-Sleep -Milliseconds 80
    }
    throw "Settings panel failed to persist $Key=$Wanted"
}
$app=$null
try {
    try {(New-Object -ComObject Shell.Application).MinimizeAll()} catch {}
    Start-Sleep -Milliseconds 450
    $app=Start-Process "$dir\ImeSolo.exe" -WorkingDirectory $dir -PassThru
    [GlassKeyReview]::Start($app.Id)
    Start-Sleep -Milliseconds 500
    [GlassKeyReview]::Open($false)
    Shot '01-default'
    [GlassKeyReview]::Click(285,106)
    Shot '02-listen'
    [GlassKeyReview]::Chord(0x71,1)
    Shot '03-alt-f2'
    Check-Binding 369
    [GlassKeyReview]::Click(285,106)
    $reserved=[GlassKeyReview]::Conflict()
    Write-Host "KEYS occupied Ctrl Shift Y registered by test=$reserved"
    if(!$reserved){throw "Ctrl+Shift+Y was not reserved by the test"}
    Shot '04-conflict'
    Check-Binding 369
    [GlassKeyReview]::Click(285,106)
    [GlassKeyReview]::Chord(0x7b,0)
    Shot '05-reserved'
    Check-Binding 369
    [GlassKeyReview]::Click(340,461)
    Shot '06-test'
    [GlassKeyReview]::Chord(0x71,1)
    Shot '07-received'
    [GlassKeyReview]::Click(340,461)
    [GlassKeyReview]::Click(285,106)
    [GlassKeyReview]::Chord(0x57,6)
    Shot '08-ctrl-shift-w'
    Check-Binding 1623
    [GlassKeyReview]::Click(360,42)
    [GlassKeyReview]::Open($false)
    Shot '09-reopen'
    [GlassKeyReview]::Click(335,226)
    Check-Option ShowHud 0
    Shot '15-hud-off'
    $native=Test-Path "$pwd/observations/vendor.json"
    if ($native){
        [GlassKeyReview]::Click(335,405)
        Check-Option RightClickOriginal 0
        Shot '16-route-off'
    }
    [GlassKeyReview]::Click(360,42)
    [GlassKeyReview]::Open($false)
    Check-Option ShowHud 0
    if ($native){Check-Option RightClickOriginal 0}
    Shot '17-settings-reopened'
    [GlassKeyReview]::Click(335,226)
    Check-Option ShowHud 1
    if ($native){
        [GlassKeyReview]::Click(335,405)
        Check-Option RightClickOriginal 1
    }
    Shot '18-settings-restored'
    if($native){
        if(Get-Process iFlyIMEConfig -ErrorAction Ignore){throw 'Unexpected settings before test'}
        [GlassKeyReview]::Click(335,345)
        $end=[DateTime]::UtcNow.AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 200
            $w=[VendorProbe]::Windows()|Where-Object {$_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -eq 940 -and $_.height -eq 580}|Select-Object -First 1
        } while(!$w -and [DateTime]::UtcNow -lt $end)
        if(!$w -or [GlassKeyReview]::PanelOpen()){throw 'Native window absent or B panel still visible'}
        $config=Get-Process -Id $w.pid
        if($config.SessionId -ne $app.SessionId -or (Get-FileHash $config.Path).Hash -ne 'e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc'){
            throw 'Wrong native settings owner'
        }
        Start-Sleep -Milliseconds 550
        if([VendorProbe]::ForegroundPid() -ne $w.pid){throw 'Original settings did not become foreground'}
        Shot '19-original'
        if(!$config.CloseMainWindow() -or !$config.WaitForExit(5000)){throw 'Native window stayed open'}
        Check-Option RightClickOriginal 1
    } else {
        [GlassKeyReview]::Click(360,42)
    }
    Check-Binding 1623
    [ordered]@{pass=$true; conflict=$reserved; preserved=369; saved=1623;
        panel='B'; hudToggle=$true; routeToggle=$native; originalOpenedAlone=$native;
        exeSHA256=(Get-FileHash "$dir\ImeSolo.exe").Hash
    } | ConvertTo-Json | Set-Content "$pwd\observations\shortcuts.json" -Encoding utf8
    Write-Host 'KEYS bindings PASS'
} catch {
    @{pass=$false;error=$_.Exception.Message} | ConvertTo-Json | Set-Content "$pwd\observations\shortcuts.json" -Encoding utf8
    Write-Warning "KEYS $($_.Exception.Message) line=$($_.InvocationInfo.ScriptLineNumber)"
    & "$PSScriptRoot/snapshot.ps1" 'hot-error'
} finally {
    if($app -and !$app.HasExited){
        try {
            if($null -ne (Get-Process -Id $app.Id -ErrorAction SilentlyContinue)){
                [GlassKeyReview]::Open($true)
                Shot '10-menu'
                if($env:REVIEW_AI -eq '1'){
                    [GlassKeyReview]::MenuClick(8)
                    [GlassKeyReview]::Open($true)
                    Shot '12-ai-loading'
                    [System.Windows.Forms.SendKeys]::SendWait('{ESC}')
                    $until=[DateTime]::UtcNow.AddSeconds(120)
                    while([DateTime]::UtcNow -lt $until -and [IO.File]::ReadAllText("$dir\ImeSolo.ini") -notmatch 'Polish=1'){
                        Start-Sleep -Seconds 1
                    }
                    [GlassKeyReview]::Open($true)
                    Shot '13-ai-on'
                    if([IO.File]::ReadAllText("$dir\ImeSolo.ini") -match 'Polish=1'){
                        [GlassKeyReview]::MenuClick(8)
                        [GlassKeyReview]::Open($true)
                        Shot '14-ai-off'
                        Write-Host "KEYS AI on→off $([IO.File]::ReadAllText("$dir\ImeSolo.ini") -match 'Polish=0')"
                    }
                }
                if([GlassKeyReview]::Submenu()){Shot '11-ifly'}else{Write-Warning 'KEYS native menu missing'}
            }
        } catch {Write-Warning "KEYS menu $($_.Exception.Message)"}
        [GlassKeyReview]::Close()
        if(!$app.WaitForExit(2000)){$app.Kill();$null=$app.WaitForExit(3000)}
    }
    Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue
}

if((Test-Path "$pwd/observations/vendor.json") -and (Test-Path "$pwd/speech.wav")){
    & "$PSScriptRoot/hud-hidden.ps1" -PortableDir $PortableDir
}
