# Optional separate check, BEFORE vendor.ps1 on a fresh disposable desktop.
# The orb cannot exist without iFlyIME, so send its public request to the tray
# owner. This exercises fallback dispatch, never counted as an actual orb click.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or
    (Test-Path "${env:ProgramFiles(x86)}\iFlytek\iFlyIME") -or
    (Get-Process ImeSolo,iFlyInput,iFlyIMEConfig -ErrorAction Ignore)){throw 'Requires an empty hosted desktop'}
Add-Type @'
using System;
using System.Runtime.InteropServices;
public static class RouteFallback {
    [DllImport("user32",CharSet=CharSet.Unicode)] static extern IntPtr FindWindow(string cls,string name);
    [DllImport("user32")] static extern uint GetWindowThreadProcessId(IntPtr hwnd,out int pid);
    [DllImport("user32")] static extern bool PostMessage(IntPtr h,int msg,IntPtr w,IntPtr l);
    [DllImport("user32")] static extern bool AllowSetForegroundWindow(int pid);
    [DllImport("user32")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32")] static extern bool IsWindowVisible(IntPtr h);
    public static IntPtr Wait(string cls,int id,bool active){
        for(int i=0;i<60;i++){
            int pid;
            var w=FindWindow(cls,null);
            if(w!=IntPtr.Zero && GetWindowThreadProcessId(w,out pid)!=0 && pid==id &&
               (!active || (IsWindowVisible(w) && GetForegroundWindow()==w)))return w;
            System.Threading.Thread.Sleep(110);
        }
        throw new Exception("Missing "+cls);
    }
    public static void Open(IntPtr owner,int id){
        AllowSetForegroundWindow(id);
        if(!PostMessage(owner,0x8000+132,IntPtr.Zero,IntPtr.Zero))throw new Exception("Request failed");
    }
    public static void Close(IntPtr win){PostMessage(win,16,IntPtr.Zero,IntPtr.Zero);}
}
'@
$path=Join-Path $env:RUNNER_TEMP ('route-'+[guid]::NewGuid())
$null=New-Item -Type Directory $path
$app=$null
$result=[ordered]@{pass=$false; method='orb-request-message';installed=$false}
try {
    Copy-Item -LiteralPath pack/ImeSolo/ImeSolo.exe -Destination $path
    $result.exeSHA256=(Get-FileHash "$path/ImeSolo.exe").Hash
    $ini="$path/ImeSolo.ini"
    [IO.File]::WriteAllText($ini,"[Interface]`r`nRightClickOriginal=1`r`n",[Text.Encoding]::ASCII)
    $before=(Get-FileHash $ini).Hash
    $app=Start-Process "$path/ImeSolo.exe" -WorkingDirectory $path -ArgumentList '--background' -PassThru
    $owner=[RouteFallback]::Wait('ImeSolo.LocalEvaluation.Tray',$app.Id,$false)
    Start-Sleep -Milliseconds 580
    [RouteFallback]::Open($owner,$app.Id)
    $editor=[RouteFallback]::Wait('ImeSolo.Keys',$app.Id,$true)
    & "$PSScriptRoot/snapshot.ps1" 'route-no-vendor'
    if(!(Test-Path observations/route-no-vendor.png) -or (Get-Process iFlyIMEConfig -ErrorAction Ignore)){
        throw 'No evidence of in-process fallback'
    }
    [RouteFallback]::Close($editor)
    Start-Sleep -Milliseconds 400
    [RouteFallback]::Close($owner)
    if(!$app.WaitForExit(5000) -or (Get-FileHash $ini).Hash -ne $before){throw 'Switch overwritten or failed to exit'}
    $result.pass=$true
    $result.window='ImeSolo.Keys'
    $result.preserved=$true
}catch{
    $result.error=$_.Exception.Message
    Write-Warning "Standalone settings check $($result.error)"
}finally{
    if($app -and !$app.HasExited){$app.Kill();$null=$app.WaitForExit(2000)}
    $result | ConvertTo-Json | Set-Content observations/route-no-vendor.json -Encoding utf8
    Remove-Item -LiteralPath $path -Recurse -Force
}
