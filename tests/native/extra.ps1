# Disposable interactive Windows desktop. Requires the same VB-CABLE and
# production portable folder as run.ps1. Does not modify Desktop.cs.
param(
 [Parameter(Mandatory)][string]$EditorExe,
 [Parameter(Mandatory)][string]$PortableDir,
 [Parameter(Mandatory)][string]$Wav,
 [Parameter(Mandatory)][string]$Expected,
 [Parameter(Mandatory)][string]$Report,
 [ValidateRange(2,5)][int]$Repeats=2
)
$ErrorActionPreference='Stop'
$Report=[IO.Path]::GetFullPath($Report)
$info=[ordered]@{pass=$false;domain='Windows WinMM VB-CABLE';editor=$EditorExe;desktopInteractive=[Environment]::UserInteractive;session=[Diagnostics.Process]::GetCurrentProcess().SessionId;os=[Environment]::OSVersion.VersionString}
$tmp=Join-Path $env:TEMP ("ime-extra-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null

function Add-ExtraDesktop {
    if('ExtraDesktop' -as [type]){return}
    # Compile the existing native guard, WinMM player and test sequence with
    # the autosave reader adapted to the target. Fail if the harness changed.
    $src=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Desktop.cs'))
    $patch=[ordered]@{
        'public sealed class DictationDesktop :'='public sealed partial class ExtraDesktop :';
        'string Text(){'='string DiskText(){';
        'title=Path.GetFileName(filename);'='title=Path.GetFileNameWithoutExtension(filename);';
        'Chord(0x11,0x53,30);'='Save();';
        'Chord(0x11,0x53,25);'='Save();';
        ' autoSave '=' observed ';
        'long at=clock.ElapsedMilliseconds;'='long at=clock.ElapsedMilliseconds;playAt=at;';
        'no partial prefix seen on disk'='no partial prefix seen in editor';
    }
    foreach($key in $patch.Keys){
        if(!$src.Contains($key)){throw "Desktop.cs adapter needs updating for $key"}
        $src=$src.Replace($key,$patch[$key])
    }
    $src+=@'

public sealed partial class ExtraDesktop {
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr SendMessageTimeoutW(IntPtr w,uint message,UIntPtr arg,
        StringBuilder text,uint options,uint timeout,out UIntPtr result);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern int GetClassNameW(IntPtr w,StringBuilder text,int size);
    public bool browser;
    public string control;
    public int domStart=-1,domEnd=-1,blurCount=-1;
    public int saves,readTimeouts,successfulReads,midplaySaves;
    long playAt;
    public static string ForegroundStatus(){
        var w=GetForegroundWindow();
        int pid=Owner(w);
        var s=new StringBuilder(128);
        GetClassNameW(w,s,128);
        return "owner="+pid+" class="+s;
    }
    void Save(){
        if(!browser){Chord(0x11,0x53,30);saves++;}
    }
    string Text(){
        if(browser){
            // The page publishes its own actual textarea value and selection.
            // Neither the reference nor the transcript is given to the page.
            string caption=Caption(frame);
            int pos=caption.IndexOf(title+"|",StringComparison.Ordinal);
            if(pos<0)return "";
            var parts=caption.Substring(pos).Split('|');
            if(parts.Length<6||!int.TryParse(parts[1],out blurCount)||
                !int.TryParse(parts[2],out domStart)||!int.TryParse(parts[3],out domEnd))return "";
            Check(blurCount==0,"textarea lost DOM focus");
            string value=Uri.UnescapeDataString(parts[4]);
            if(phase=="marker")Check(domStart==domEnd&&domStart==value.Length-1,"DOM caret position");
            return value;
        }
        if(saves!=0)return DiskText();
        if(control==null){
            var name=new StringBuilder(128);
            GetClassNameW(focus,name,128);
            control=name.ToString();
            Check(control.Equals("Edit",StringComparison.OrdinalIgnoreCase)||
                control.StartsWith("RichEdit",StringComparison.OrdinalIgnoreCase)||
                control.Equals("Scintilla",StringComparison.OrdinalIgnoreCase),
                "unexpected native focus control "+control);
        }
        // Some Scintilla versions don't expose Unicode text through WM_GETTEXT.
        // Take a real on-disk checkpoint when needed, separate from the final
        // two saves. Never infer text from the title or from the audio length.
        long t=clock.ElapsedMilliseconds-playAt;
        if(phase=="play"&&!beforeStop&&midplaySaves==0&&t>audioMs*2/3&&
           t<audioMs-750&&control.Equals("Scintilla",StringComparison.OrdinalIgnoreCase)){
            Chord(0x11,0x53,25);
            midplaySaves++;
            trace.Add(clock.ElapsedMilliseconds+" intermediate Ctrl+S");
        }
        if(midplaySaves!=0&&phase=="play"&&!beforeStop){
            var saved=DiskText();
            if(saved.Length>2)return saved;
        }
        // Native EDIT can stall on its first CJK font load. Keep monitoring
        // keyboard focus and win events. A failed read contributes no evidence.
        UIntPtr copied;
        var text=new StringBuilder(2048);
        if(SendMessageTimeoutW(focus,13,(UIntPtr)2048,text,2,25,out copied)==IntPtr.Zero){
            int error=Marshal.GetLastWin32Error();
            if(++readTimeouts<=4)trace.Add(clock.ElapsedMilliseconds+" WM_GETTEXT skipped error="+error);
            return "";
        }
        successfulReads++;
        return text.ToString().TrimEnd('\n','\r');
    }
}
'@
    Add-Type -TypeDefinition $src
}

try {
    if($env:OS -ne 'Windows_NT'){throw 'Native Windows required'}
    if(Get-Process ImeSolo -ErrorAction SilentlyContinue){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Get-Command $EditorExe -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
    $leaf=Split-Path $EditorExe -Leaf
    if($leaf -notin @('notepad.exe','notepad++.exe','msedge.exe','chrome.exe')){throw 'Expected Notepad, Notepad++, Edge or Chrome'}
    $browser=$leaf -in @('msedge.exe','chrome.exe')
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    Add-ExtraDesktop
    $desk=New-Object ExtraDesktop
    $desk.checkOrb=($env:CHECK_ORB -eq "1" -and $env:USE_VENDOR -eq "1")
    $desk.browser=$browser
    $desk.OpenAudio()
    $null=New-Item -ItemType Directory -Path $tmp
    $token=[guid]::NewGuid().ToString('N')
    $doc=Join-Path $tmp ($token+'.txt')
    $exe=Join-Path $tmp 'ImeSolo.exe'
    Copy-Item -LiteralPath (Join-Path $PortableDir 'ImeSolo.exe') -Destination $exe
    Copy-Item -LiteralPath (Join-Path $PortableDir 'runtime') -Destination $tmp -Recurse
    $info.exeSHA256=(Get-FileHash -LiteralPath $exe).Hash
    $info.version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
    Set-Content -LiteralPath (Join-Path $tmp 'ImeSolo.ini') -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Seconds 2
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    if($browser){
        $doc=Join-Path $tmp ($token+'.html')
        $html=@'
<!doctype html><meta charset="utf-8">
<textarea autofocus spellcheck="false" rows="10" cols="80">AB</textarea>
<script>
const box = document.querySelector("textarea");
let watching = false, blurred = 0;
function publish() {
  document.title = ["TOKEN", blurred, box.selectionStart, box.selectionEnd,
    encodeURIComponent(box.value), "end"].join("|");
}
box.addEventListener("keydown", e => { if(e.key === "Home" && e.ctrlKey) watching = true; });
box.addEventListener("blur", () => { if(watching) ++blurred; publish(); });
for(const name of ["input","select","keyup","focus"]) box.addEventListener(name,publish);
window.addEventListener("load", () => { box.focus(); publish(); });
</script>
'@
        [IO.File]::WriteAllText($doc,$html.Replace('TOKEN',$token))
        $url=([uri]$doc).AbsoluteUri
        $argsList="--user-data-dir=`"$tmp\browser`" --no-first-run --no-default-browser-check --disable-gpu --new-window `"$url`""
    }else{
        # UTF-8 BOM forces classic Notepad to preserve Chinese on Ctrl+S.
        [IO.File]::WriteAllText($doc,'AB',[Text.UTF8Encoding]::new($true))
        $argsList="`"$doc`""
        if($leaf -eq 'notepad++.exe'){$argsList="-multiInst -nosession -noPlugin $argsList"}
    }
    $base=Split-Path -Parent $EditorExe
    $ide=Start-Process -FilePath $EditorExe -WorkingDirectory $base -ArgumentList $argsList -PassThru
    $info.launchedPid=$ide.Id
    $until=[datetime]::UtcNow.AddSeconds(35)
    while(![ExtraDesktop]::ForegroundIs($EditorExe,$token)){
        if($leaf -eq 'notepad++.exe' -and $ide.HasExited){
            throw ("Notepad++ exited before document start. ExitCode=0x{0:X8}" -f $ide.ExitCode)
        }
        if([datetime]::UtcNow -gt $until){throw 'Disposable editor document not foreground'}
        Start-Sleep -Milliseconds 200
    }
    $desk.PrepareReview($EditorExe,$token)
    Start-Sleep -Seconds 2
    if(![ExtraDesktop]::ForegroundIs($EditorExe,$token)){throw 'Editor lost foreground before dictation'}
    if($env:USE_VENDOR){
        $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
        Start-Sleep -Milliseconds 800
        $info.tsf=[VendorProbe]::Active()
        $info.layout=[VendorProbe]::Layout()
        $info.runtime='installed'
        Write-Host "TSF $($info.tsf) keyboard=$($info.layout)"
        if($info.tsf -notmatch 'b722b5d7' -or $info.layout -ne '08040804'){throw 'IME inactive'}
    }
    $desk.Run($doc,$Wav,$Repeats,$info.expected,$app.Id)
    $info.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $tmp
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $info.pass=$true
} catch {
    $info.error=$_.Exception.GetBaseException().Message
    $info.line=$_.InvocationInfo.ScriptLineNumber
    if($desk){$info.foreground=[ExtraDesktop]::ForegroundStatus()}
    if($ide){
        $ide.Refresh()
        $info.processExited=$ide.HasExited
        if($ide.HasExited){$info.editorExitCode=$ide.ExitCode}
        else{$info.editorWindow=$ide.MainWindowHandle.ToInt64()}
    }
    try{
        if(Test-Path -LiteralPath "$PSScriptRoot/snapshot.ps1"){
            & "$PSScriptRoot/snapshot.ps1" ([IO.Path]::GetFileNameWithoutExtension($Report))
        }
    }catch{$info.snapshotError=$_.Exception.Message}
} finally {
    if($desk){
        try {
            if($env:RUNNER_ENVIRONMENT -eq 'github-hosted'){
                Add-Type -AssemblyName System.Drawing
                $basePath=Join-Path ([IO.Path]::GetDirectoryName($Report)) ([IO.Path]::GetFileNameWithoutExtension($Report))
                foreach($shot in $desk.ReviewFrames().GetEnumerator()){
                    $image=[Drawing.Image]::FromHbitmap($shot.Value)
                    try { $image.Save("$basePath-$($shot.Key).png",[Drawing.Imaging.ImageFormat]::Png) }
                    finally { $image.Dispose() }
                }
            }
        } catch { $info.snapshotError=$_.Exception.Message }
        $desk.Dispose()
        $info.observations=$desk
    }
    if($app -and !$app.HasExited){
        if($desk){$desk.CloseTestApp($app.Id)}
        if(!$app.WaitForExit(2500)){$app.Kill();$null=$app.WaitForExit(3000)}
    }

    if($ide -and !$ide.HasExited){
        $null=$ide.CloseMainWindow()
        if(!$ide.WaitForExit(4000)){$ide.Kill()}
    }
    $json=$info|ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($Report,$json)
    Write-Output $json
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if(!$info.pass){throw "Native dictation test failed. See $Report"}
