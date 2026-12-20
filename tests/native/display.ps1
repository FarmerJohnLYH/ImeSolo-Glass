# Run from the display branch of matrix.ps1, after vendor.ps1.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or $env:USE_VENDOR -ne '1'){throw 'Prepared hosted desktop required'}
$report=Join-Path $pwd 'observations'
$root=Join-Path $env:RUNNER_TEMP ('ime-monitor-'+[guid]::NewGuid())
$null=New-Item -Type Directory $root
$env:ORB_ENGLISH='0'
$env:CHECK_FINAL_LANGUAGE='0'
$state=[ordered]@{cases=@();restored=$false}
function Write-State {
    $state|ConvertTo-Json -Depth 8|Set-Content "$report/display.json" -Encoding UTF8
}
function Patch([string]$code,[string]$from,[string]$to){
    if(!$code.Contains($from)){throw "Test adapter no longer matches $from"}
    $code.Replace($from,$to)
}
# First probe the actual desktop software. No installation/login or product activation.
try { & "$PSScriptRoot/mso.ps1" } catch { $state.officeDiagnostic=$_.Exception.Message }
Add-Type -Path "$PSScriptRoot/display.cs"
$old=[DisplayProbe]::SetThreadDpiAwarenessContext([IntPtr](-4))
try {
    if($old -eq [IntPtr]::Zero){throw 'Per-monitor DPI context unavailable'}
    $state.before=[DisplayProbe]::Screens()
    Write-State
    # Use the unmodified application's Notepad input path. Capture the actual
    # foreground and popup monitor, work area and window DPI at both live stages.
    $src=Get-Content "$PSScriptRoot/Desktop.cs" -Raw
    $src=Patch $src 'public string input,output' @'
    [DllImport("user32.dll")] static extern IntPtr MonitorFromWindow(IntPtr w,int flags);
    [DllImport("user32.dll")] static extern bool GetMonitorInfoW(IntPtr h,ref Monitor m);
    [StructLayout(LayoutKind.Sequential)] struct Monitor {public int size;public Rect screen,work;public int flags;}
    public class Placement {public string stage;public int x,y,width,height,dpi,left,top,right,bottom;}
    public List<Placement> placements=new List<Placement>();
    void PlacementCheck(string stage){
        if(stage!="02-start"&&stage!="03-partial")return;
        IntPtr target=MonitorFromWindow(frame,0);
        Check(target!=IntPtr.Zero&&target==MonitorFromWindow(tray,0),"HUD on wrong monitor");
        Monitor mon=new Monitor{size=Marshal.SizeOf(typeof(Monitor))};
        Check(GetMonitorInfoW(target,ref mon),"monitor not found");
        Rect r;
        Check(GetWindowRect(tray,out r),"HUD bounds not available");
        Rect a=mon.work;
        int dpi=(int)GetDpiForWindow(tray);
        placements.Add(new Placement{stage=stage,x=r.left,y=r.top,width=r.right-r.left,height=r.bottom-r.top,dpi=dpi,
            left=a.left,top=a.top,right=a.right,bottom=a.bottom});
        Check(r.left>=a.left&&r.right<=a.right&&r.top>=a.top&&r.bottom<=a.bottom,"HUD outside work area");
        Check(dpi>=96&&r.bottom-r.top==(54*dpi+48)/96&&r.right>r.left,"HUD size or DPI differs");
    }
    public string input,output
'@
    $src=Patch $src 'if(checkOrb&&!shots.ContainsKey(stage))CheckOrbFrame(stage);' 'if(checkOrb&&!shots.ContainsKey(stage)){CheckOrbFrame(stage);PlacementCheck(stage);}'
    $src=Patch $src 'int width=GetSystemMetrics(0),height=GetSystemMetrics(1);' 'int width=GetSystemMetrics(78),height=GetSystemMetrics(79);'
    $src=Patch $src 'height,screen,0,0,0x40CC0020' 'height,screen,GetSystemMetrics(76),GetSystemMetrics(77),0x40CC0020'
    $src|Set-Content "$root/Desktop.cs" -Encoding UTF8
    $run=Get-Content "$PSScriptRoot/extra.ps1" -Raw
    $run=Patch $run '$desk.PrepareReview($EditorExe,$token)' @'
    [DisplayProbe]::MoveForeground([int]$env:IME_QA_MONITOR)
    Start-Sleep -Milliseconds 400
    if(![DisplayDesktop]::ForegroundIs($EditorExe,$token)){throw 'Lost editor on monitor switch'}
    $desk.PrepareReview($EditorExe,$token)
'@
    $run.Replace('ExtraDesktop','DisplayDesktop')|Set-Content "$root/display-run.ps1" -Encoding UTF8
    Copy-Item "$PSScriptRoot/runtime.ps1" $root
    try {
        $state.mode=[DisplayProbe]::Enlarge()
        Start-Sleep -Milliseconds 1700
        $state.scale=[DisplayProbe]::Increase()
    } catch { $state.scaleDiagnostic=$_.Exception.GetBaseException().Message }
    Start-Sleep -Seconds 3
    # On new extended desktops Explorer may create the secondary taskbars
    # tens of seconds after plug-in. Start the strict comparison only after
    # they settle, and retain the independent per-document observations.
    if($state.before.Length -gt 1){
        $state.shellSamples=@()
        for($wait=0;$wait -lt 20;$wait++){
            $topology=[DisplayProbe]::Screens()
            $state.shellSamples+=,($topology|ForEach-Object { $_.screen.bottom-$_.work.bottom })
            $unsettled=@($topology|Where-Object {$_.screen.bottom -eq $_.work.bottom})
            if(!$unsettled.Count){break}
            Start-Sleep -Seconds 3
        }
        Start-Sleep -Seconds 3
    }
    $state.active=[DisplayProbe]::Screens()
    Write-State
    foreach($i in 0..($state.active.Length-1)){
        $env:IME_QA_MONITOR="$i"
        $name="Notepad-display$i"
        $state.cases+=$name
        try {
            & "$root/display-run.ps1" -EditorExe "$env:windir\System32\notepad.exe" -PortableDir "$pwd\pack\ImeSolo" -Wav "$pwd\speech.wav" -Expected '立法机关采纳了第二种意见。' -Report "$report/$name.json" | Out-Null
        } catch { $state[$name]=$_.Exception.Message }
        Write-State
    }
} catch {
    $state.diagnostic=$_.Exception.Message
    $state.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    try {
        $state.restored=[DisplayProbe]::Restore()
        Start-Sleep -Milliseconds 1200
        $state.after=[DisplayProbe]::Screens()
    } catch { $state.restoreDiagnostic=$_.Exception.Message }
    if($old -ne [IntPtr]::Zero){$null=[DisplayProbe]::SetThreadDpiAwarenessContext($old)}
    Remove-Item -LiteralPath $root -Recurse -Force -ErrorAction SilentlyContinue
    Remove-Item Env:IME_QA_MONITOR -ErrorAction SilentlyContinue
    Write-State
    $state|ConvertTo-Json -Depth 8
}
