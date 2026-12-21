# No tray callbacks, activation calls, or test-only UI hooks. Exercise the
# executable from the staged portable, before installing any vendor software.
$ErrorActionPreference='Stop'
if(!$IsWindows -or !$env:GITHUB_ACTIONS -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   ![Environment]::UserInteractive -or (Get-Process ImeSolo,iFlyVoice -ErrorAction Ignore)){
    throw 'Requires a clean, interactive hosted Windows desktop'
}
$dir=(Resolve-Path pack/ImeSolo).Path
$exe=Join-Path $dir ImeSolo.exe
$ini=Join-Path $dir ImeSolo.ini
if(Test-Path -LiteralPath $ini){throw 'Unexpected configuration in staged portable'}
$null=New-Item -ItemType Directory -Force observations
$report=[ordered]@{pass=$false;stage='setup';exeSha=(Get-FileHash $exe).Hash;cases=@()}
$app=$child=$null
$created=$false
Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class StartupProbe {
    [StructLayout(LayoutKind.Sequential)] struct Rect { public int left,top,right,bottom; }
    [StructLayout(LayoutKind.Sequential)] struct Point { public int x,y; }
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern IntPtr FindWindowEx(IntPtr root,IntPtr after,string cls,string title);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr w,out int pid);
    [DllImport("user32")] static extern bool GetWindowRect(IntPtr w,out Rect rect);
    [DllImport("user32")] static extern IntPtr WindowFromPoint(Point p);
    [DllImport("user32")] static extern bool IsIconic(IntPtr w);
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr w);
    [DllImport("user32")] static extern bool PostMessageW(IntPtr w,uint msg,IntPtr wp,IntPtr lp);
    [DllImport("user32")] static extern IntPtr GetForegroundWindow();
    static IntPtr Find(string cls,int app) {
        IntPtr found=IntPtr.Zero, w=IntPtr.Zero;
        while((w=FindWindowEx(IntPtr.Zero,w,cls,null))!=IntPtr.Zero) {
            if(GetWindowThreadProcessId(w,out int id)==0||id!=app)continue;
            if(found!=IntPtr.Zero)throw new Exception("Duplicate "+cls);
            found=w;
        }
        return found;
    }
    public static IntPtr Tray(int app) {
        if(Find("#32770",app)!=IntPtr.Zero)throw new Exception("Unexpected modal dialog");
        var tray=Find("ImeSolo.LocalEvaluation.Tray",app);
        if(IsWindowVisible(tray))throw new Exception("Unexpected HUD on launch");
        return tray;
    }
    public static IntPtr Panel(int app){return Find("ImeSolo.Keys",app);}
    public static bool Visible(IntPtr w) {
        if(w==IntPtr.Zero||!IsWindowVisible(w)||IsIconic(w)||!GetWindowRect(w,out Rect r))return false;
        if(r.right-r.left<250||r.bottom-r.top<250)return false;
        var p=new Point{x=(r.left+r.right)/2,y=(r.top+r.bottom)/2};
        return WindowFromPoint(p)==w;
    }
    public static bool Foreground(IntPtr w){return GetForegroundWindow()==w;}
    public static void Close(IntPtr w,int app) {
        if(GetWindowThreadProcessId(w,out int pid)==0||pid!=app||
           !PostMessageW(w,16,IntPtr.Zero,IntPtr.Zero))throw new Exception("Cannot close owned window");
    }
}
'@
function Confirm-SingleInstance {
    $alive=@(Get-Process ImeSolo -ErrorAction Ignore | Where-Object {!$_.HasExited})
    if($app.HasExited -or $alive.Count -ne 1 -or $alive[0].Id -ne $app.Id -or
       [StartupProbe]::Tray($app.Id) -eq [IntPtr]::Zero -or (Get-Process iFlyVoice -ErrorAction Ignore)){
        throw 'Expected the original tray owner only, with no speech process'
    }
}
function Confirm-Panel([string]$Name,[IntPtr]$Existing=[IntPtr]::Zero) {
    do {
        if($app.HasExited){throw 'Original owner exited'}
        $panel=[StartupProbe]::Panel($app.Id)
        if([StartupProbe]::Visible($panel)){break}
        if($clock.ElapsedMilliseconds -ge 8000){throw 'No visible settings panel'}
        Start-Sleep -Milliseconds 25
    }while($true)
    $elapsed=$clock.ElapsedMilliseconds
    Start-Sleep -Milliseconds 500
    Confirm-SingleInstance
    if(![StartupProbe]::Visible($panel) -or ![StartupProbe]::Foreground($panel) -or ($Existing -ne [IntPtr]::Zero -and $Existing -ne $panel)){
        throw 'Settings disappeared, remained in background or was duplicated'
    }
    $report.cases+=[ordered]@{name=$Name;visibleMs=$elapsed;owner=$app.Id;window=$panel.ToInt64();
        foreground=[StartupProbe]::Foreground($panel);singleInstance=$true;visible=$true}
    if($Name -ne 'same-panel'){
        & "$PSScriptRoot/snapshot.ps1" "startup-$Name"
        if(!(Test-Path "observations/startup-$Name.png")){throw "Missing $Name screenshot"}
    }
}
function Close-Settings {
    [StartupProbe]::Close([StartupProbe]::Panel($app.Id),$app.Id)
    for($i=0;$i -lt 60 -and [StartupProbe]::Panel($app.Id) -ne [IntPtr]::Zero;$i++){Start-Sleep -Milliseconds 50}
    if([StartupProbe]::Panel($app.Id) -ne [IntPtr]::Zero){throw 'Settings did not close'}
    Confirm-SingleInstance
}
function Start-Again {
    $clock.Restart()
    $script:child=Start-Process -FilePath $exe -WorkingDirectory $dir -PassThru
    if(!$child.WaitForExit(5000) -or $child.ExitCode -ne 0){throw 'Second launch stalled or failed'}
}
function Stop-Owner {
    [StartupProbe]::Close([StartupProbe]::Tray($app.Id),$app.Id)
    if(!$app.WaitForExit(5000) -or $app.ExitCode -ne 0){throw 'App did not exit cleanly'}
}
try {
    # Keep the runner console and its diagnostics out of the screenshots.
    (New-Object -ComObject Shell.Application).MinimizeAll()
    Start-Sleep -Milliseconds 800
    $report.stage='cold'
    $clock=[Diagnostics.Stopwatch]::StartNew()
    $app=Start-Process -FilePath $exe -WorkingDirectory $dir -PassThru
    Confirm-Panel '01-default'
    $original=[StartupProbe]::Panel($app.Id)
    $report.stage='already-open'
    Start-Again
    Confirm-Panel 'same-panel' $original
    $report.stage='reopen'
    Close-Settings
    Start-Again
    Confirm-Panel '02-reopen'
    Close-Settings
    Stop-Owner
    $report.stage='background'
    [IO.File]::WriteAllText($ini,"[Keys]`r`nShortcut=369`r`n[Interface]`r`nShowHud=0`r`nRightClickOriginal=1`r`n",[Text.Encoding]::ASCII)
    $created=$true
    $before=(Get-FileHash $ini).Hash
    $app=Start-Process -FilePath $exe -WorkingDirectory $dir -ArgumentList '--background' -PassThru
    $clock.Restart()
    do {
        if($app.HasExited -or [StartupProbe]::Panel($app.Id) -ne [IntPtr]::Zero){throw 'Background launch showed settings or exited'}
        Start-Sleep -Milliseconds 40
    }while($clock.ElapsedMilliseconds -lt 1500)
    Confirm-SingleInstance
    $report.backgroundSilent=$true
    $report.stage='configured'
    Start-Again
    Confirm-Panel '03-configured'
    Close-Settings
    Stop-Owner
    if((Get-FileHash $ini).Hash -ne $before){throw 'Launch modified configuration'}
    $report.configPreserved=$true
    $report.stage='complete'
    $report.pass=$true
}catch{
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    & "$PSScriptRoot/snapshot.ps1" 'startup-error'
    throw
}finally{
    $report | ConvertTo-Json -Depth 6 | Set-Content observations/startup.json -Encoding utf8
    foreach($process in $child,$app){
        if($process -and !$process.HasExited){$process.Kill();$null=$process.WaitForExit(3000)}
    }
    if($created){Remove-Item -LiteralPath $ini -Force -ErrorAction Ignore}
}
