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
$tmp=Join-Path $env:RUNNER_TEMP ("ime-classic-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null

function Add-ClassicDesktop {
    if('ClassicDesktop' -as [type]){return}
    # Compile the existing native guard, WinMM player and test sequence with
    # the autosave reader adapted to the target. Fail if the harness changed.
    $src=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Desktop.cs'))
    $patch=[ordered]@{
        'public sealed class DictationDesktop :'='public sealed partial class ClassicDesktop :';
        'string Text(){'='string DiskText(){';
        'title=Path.GetFileName(filename);'='title=Path.GetFileNameWithoutExtension(filename);';
        'Chord(0x11,0x53,30);'='Save();';
        'Chord(0x11,0x53,25);'='Save();';
        ' autoSave '=' observed ';
        'long at=clock.ElapsedMilliseconds;'='long at=clock.ElapsedMilliseconds;playAt=at;';
        'no partial prefix seen on disk'='no partial prefix seen in editor';
        'Process.GetProcessById(Owner(w)).MainModule.FileName,Path.GetFullPath(exe)'='LongPath(Process.GetProcessById(Owner(w)).MainModule.FileName),LongPath(exe)';
    }
    foreach($key in $patch.Keys){
        if(!$src.Contains($key)){throw "Desktop.cs adapter needs updating for $key"}
        $src=$src.Replace($key,$patch[$key])
    }
    $src+=@'

public sealed partial class ClassicDesktop {
    // GetFullPath alone does not expand 8.3 names. Process.MainModule and
    // PowerShell can name the exact same binary using different paths.
    [DllImport("kernel32.dll",CharSet=CharSet.Unicode,ExactSpelling=true,SetLastError=true)]
    static extern uint GetLongPathNameW(string path,StringBuilder output,uint capacity);
    public static string LongPath(string path){
        var result=new StringBuilder(32768);
        uint n=GetLongPathNameW(Path.GetFullPath(path),result,(uint)result.Capacity);
        if(n==0||n>=result.Capacity)throw new IOException("GetLongPathNameW error "+Marshal.GetLastWin32Error());
        return result.ToString();
    }
    public static bool IsTestWindow(int pid,string exe,string token){
        var w=GetForegroundWindow();
        return w!=IntPtr.Zero&&Owner(w)==pid&&ForegroundIs(exe,token)&&GetForegroundWindow()==w;
    }
    [DllImport("user32.dll",CharSet=CharSet.Unicode,SetLastError=true)]
    static extern IntPtr SendMessageTimeoutW(IntPtr w,uint message,UIntPtr arg,
        StringBuilder text,uint options,uint timeout,out UIntPtr result);
    [DllImport("user32.dll",CharSet=CharSet.Unicode)]
    static extern int GetClassNameW(IntPtr w,StringBuilder text,int size);
    public Func<string,string> readRtf;
    public string control;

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
        Chord(0x11,0x53,30);saves++;
    }
    string Text(){
        if(saves!=0) return readRtf==null ? DiskText() : readRtf(doc);
        if(control==null){
            var name=new StringBuilder(128);
            GetClassNameW(focus,name,128);
            control=name.ToString();
            Check(control.Equals("Edit",StringComparison.OrdinalIgnoreCase)||
                control.StartsWith("RichEdit",StringComparison.OrdinalIgnoreCase)||
                control.StartsWith("AkelEdit",StringComparison.OrdinalIgnoreCase)||
                control.StartsWith("Scintilla",StringComparison.OrdinalIgnoreCase),
                "unexpected native focus control "+control);
        }
        // Some Scintilla versions don't expose Unicode text through WM_GETTEXT.
        // Take a real on-disk checkpoint when needed, separate from the final
        // two saves. Never infer text from the title or from the audio length.
        long t=clock.ElapsedMilliseconds-playAt;
        if(phase=="play"&&!beforeStop&&midplaySaves==0&&t>audioMs*2/3&&
           t<audioMs-750&&readRtf==null){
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
        string value=text.ToString().TrimEnd('\n','\r');
        // ANSI Scintilla sometimes returns packed UTF-8 bytes through a
        // Unicode buffer. Require both sentinels or use the saved checkpoint.
        if(!value.StartsWith("A",StringComparison.Ordinal) ||
           !value.EndsWith("B",StringComparison.Ordinal)) return "";
        successfulReads++;
        return value;
    }
}
'@
    Add-Type -TypeDefinition $src
}

try {
    if($env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Hosted test VM only'}
    if($env:OS -ne 'Windows_NT'){throw 'Native Windows required'}
    if(Get-Process ImeSolo -ErrorAction SilentlyContinue){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Get-Command $EditorExe -CommandType Application -ErrorAction Stop|Select-Object -First 1).Source
    $leaf=Split-Path $EditorExe -Leaf
    if($leaf -notin @('SciTE.exe','Notepad2.exe','Notepad3.exe','Notepad4.exe','AkelPad.exe','wordpad.exe')){
        throw "Unexpected classic editor $leaf"
    }
    $info.editorSHA256=(Get-FileHash -LiteralPath $EditorExe).Hash
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    Add-ClassicDesktop
    $EditorExe=[ClassicDesktop]::LongPath($EditorExe)
    $info.resolvedEditor=$EditorExe
    $desk=New-Object ClassicDesktop
    $desk.checkOrb=($env:CHECK_ORB -eq "1" -and $env:USE_VENDOR -eq "1")

    $desk.OpenAudio()
    $null=New-Item -ItemType Directory -Path $tmp
    $token='Dictation-'+[guid]::NewGuid().ToString('N').Substring(0,8)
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
    if($leaf -eq 'wordpad.exe'){
        # Use native RTF so WordPad will neither prompt for format nor lose
        # Chinese on an ANSI save. The helper is never displayed or typed in.
        $doc=Join-Path $tmp ($token+'.rtf')
        [IO.File]::WriteAllText($doc,'{\rtf1\ansi\deff0{\fonttbl{\f0 Segoe UI;}}\f0\fs28 AB}',[Text.Encoding]::ASCII)
        Add-Type -AssemblyName System.Windows.Forms
        $desk.readRtf=[Func[string,string]]{
            param($path)
            $rd=[Windows.Forms.RichTextBox]::new()
            try {
                $rd.LoadFile($path,[Windows.Forms.RichTextBoxStreamType]::RichText)
                return $rd.Text.TrimEnd([char]10,[char]13)
            } finally { $rd.Dispose() }
        }
    } else {
        [IO.File]::WriteAllText($doc,'AB',[Text.UTF8Encoding]::new($true))
    }
    $argsList = '"'+$doc+'"'
    $base=Split-Path -Parent $EditorExe
    $ide=Start-Process -FilePath $EditorExe -WorkingDirectory $base -ArgumentList $argsList -PassThru
    $info.launchedPid=$ide.Id
    $until=[datetime]::UtcNow.AddSeconds(12)
    while(![ClassicDesktop]::IsTestWindow($ide.Id,$EditorExe,$token)){
        if($ide.HasExited){
            throw ("$leaf exited before document start. ExitCode=0x{0:X8}" -f $ide.ExitCode)
        }
        if([datetime]::UtcNow -gt $until){throw 'Disposable editor document not foreground'}
        Start-Sleep -Milliseconds 200
    }
    $info.runningEditor=$ide.MainModule.FileName
    $desk.PrepareReview($EditorExe,$token)
    Start-Sleep -Seconds 2
    if(![ClassicDesktop]::IsTestWindow($ide.Id,$EditorExe,$token)){throw 'Editor lost foreground before dictation'}
    if($env:USE_VENDOR){
        $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
        Start-Sleep -Milliseconds 800
        $info.tsf=[VendorProbe]::Active()
        $info.layout=[VendorProbe]::Layout()
        $info.runtime='installed'
        Write-Host "TSF $($info.tsf) keyboard=$($info.layout)"
        if($info.tsf -notmatch 'b722b5d7' -or $info.layout -ne '08040804'){throw 'IME inactive'}
    }
    if(![ClassicDesktop]::IsTestWindow($ide.Id,$EditorExe,$token)){throw 'Editor lost foreground after activating IME'}
    $desk.Run($doc,$Wav,$Repeats,$info.expected,$app.Id)
    $info.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $tmp
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $info.pass=$true
} catch {
    $info.error=$_.Exception.GetBaseException().Message
    $info.line=$_.InvocationInfo.ScriptLineNumber
    if($desk){$info.foreground=[ClassicDesktop]::ForegroundStatus()}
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
        $desk.readRtf=$null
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
