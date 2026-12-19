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
$tmp=Join-Path $env:TEMP ("ime-writer-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null

function Add-WriterDesktop {
    if('WriterDesktop' -as [type]){return}
    # Compile the existing native guard, WinMM player and test sequence with
    # the autosave reader adapted to the target. Fail if the harness changed.
    $src=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Desktop.cs'))
    $patch=[ordered]@{
        'public sealed class DictationDesktop :'='public sealed partial class WriterDesktop :';
        'string Text(){'='string DiskText(){';
        'title=Path.GetFileName(filename);'='title=Path.GetFileNameWithoutExtension(filename);';
        ' autoSave '=' Writer Ctrl+S ';
        'long at=clock.ElapsedMilliseconds;'='long at=clock.ElapsedMilliseconds;playAt=at;';
        'for(int i=0;i<200 && Text()!=full;i++)Delay(40);'='for(int i=0;i<8 && Text()!=full;i++){Chord(0x11,0x53,30);Delay(600);}';
        'Delay(120);Chord(0x11,0x53,25);Delay(500);'='Delay(180);Chord(0x11,0x53,25);Delay(950);';
    }
    foreach($key in $patch.Keys){
        if(!$src.Contains($key)){throw "Desktop.cs adapter needs updating for $key"}
        $src=$src.Replace($key,$patch[$key])
    }
    $src+=@'

public sealed partial class WriterDesktop {
    public int checkpoints, documentReads, readErrors;
    public string readDiagnostic, lastParagraph;
    public int lastParagraphCount=-1;
    long playAt;
    public static string ForegroundStatus(){
        var w=GetForegroundWindow();
        return "owner="+Owner(w);
    }
    string Text(){
        // Check the underlying flat OpenDocument. No clipboard, UNO API,
        // macro, selection change, focus restoration or editor test hook.
        long elapsed=clock.ElapsedMilliseconds-playAt;
        if(phase=="play"&&!beforeStop&&checkpoints<2&&
           elapsed>audioMs*(checkpoints==0?64:82)/100&&elapsed<audioMs-700){
            Chord(0x11,0x53,30);
            checkpoints++;
            trace.Add(clock.ElapsedMilliseconds+" Writer intermediate save");
        }
        if(phase=="play"&&checkpoints==0)return "";
        // Writer can keep a writable handle after replacing a FODT on save.
        // File.ReadAllText shares only read access, which can reject even a
        // completed save on Windows. Never reuse an earlier value on failure.
        try {
            using(var stream=new FileStream(doc,FileMode.Open,FileAccess.Read,
                    FileShare.ReadWrite|FileShare.Delete)){
                var x=new System.Xml.XmlDocument();
                x.XmlResolver=null;
                x.PreserveWhitespace=true;
                x.Load(stream);
                var ps=x.SelectNodes("/*[local-name()='document']/*[local-name()='body']/*[local-name()='text']/*[local-name()='p']");
                documentReads++;
                lastParagraphCount=ps==null?-1:ps.Count;
                if(lastParagraphCount!=1){
                    readDiagnostic="paragraph count "+lastParagraphCount;
                    return "";
                }
                lastParagraph=ps[0].InnerText;
                return lastParagraph;
            }
        } catch(Exception ex) when (ex is IOException || ex is System.Xml.XmlException){
            readErrors++;
            readDiagnostic=ex.Message;
            return "";
        }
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
    if($leaf -ne 'soffice.exe'){throw 'Expected LibreOffice launcher'}
    $base=Split-Path -Parent $EditorExe
    $worker=Join-Path $base 'soffice.bin'
    $info.writerBinary=(Get-FileHash -LiteralPath $worker).Hash
    $info.editorSHA256=(Get-FileHash -LiteralPath $EditorExe).Hash
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    Add-WriterDesktop
    $desk=New-Object WriterDesktop
    $desk.checkOrb=($env:CHECK_ORB -eq "1" -and $env:USE_VENDOR -eq "1")

    $desk.OpenAudio()
    $null=New-Item -ItemType Directory -Path $tmp
    $token='Dictation-'+[guid]::NewGuid().ToString('N').Substring(0,8)
    $doc=Join-Path $tmp ($token+'.fodt')
    $exe=Join-Path $tmp 'ImeSolo.exe'
    Copy-Item -LiteralPath (Join-Path $PortableDir 'ImeSolo.exe') -Destination $exe
    Copy-Item -LiteralPath (Join-Path $PortableDir 'runtime') -Destination $tmp -Recurse
    $info.exeSHA256=(Get-FileHash -LiteralPath $exe).Hash
    $info.version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
    Set-Content -LiteralPath (Join-Path $tmp 'ImeSolo.ini') -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Seconds 2
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $xml=@'
<?xml version="1.0" encoding="UTF-8"?>
<office:document xmlns:office="urn:oasis:names:tc:opendocument:xmlns:office:1.0" xmlns:text="urn:oasis:names:tc:opendocument:xmlns:text:1.0" office:mimetype="application/vnd.oasis.opendocument.text" office:version="1.3">
<office:body><office:text><text:p>AB</text:p></office:text></office:body>
</office:document>
'@
    [IO.File]::WriteAllText($doc,$xml)
    $prefs=@'
<?xml version="1.0" encoding="UTF-8"?>
<oor:items xmlns:oor="http://openoffice.org/2001/registry">
<item oor:path="/org.openoffice.Office.Common/Misc"><prop oor:name="ShowTipOfTheDay" oor:op="fuse"><value>false</value></prop></item>
<item oor:path="/org.openoffice.Setup/Product"><prop oor:name="WhatsNew" oor:op="fuse"><value>false</value></prop></item>
<item oor:path="/org.openoffice.Setup/Product"><prop oor:name="WhatsNewDialog" oor:op="fuse"><value>false</value></prop></item>
<item oor:path="/org.openoffice.Office.Common/Misc"><prop oor:name="FirstRun" oor:op="fuse"><value>false</value></prop></item>
<item oor:path="/org.openoffice.Setup/Office"><prop oor:name="ooSetupInstCompleted" oor:op="fuse"><value>true</value></prop></item>
</oor:items>
'@
    $cfg=Join-Path $tmp 'soffice-profile'
    $null=New-Item -ItemType Directory -Path "$cfg\user" -Force
    [IO.File]::WriteAllText("$cfg\user\registrymodifications.xcu",$prefs)
    $profileUrl=([uri]$cfg).AbsoluteUri
    $argsList='-env:UserInstallation='+$profileUrl+' --writer --nologo --nofirststartwizard --norestore "'+$doc+'"'
    $launcher=Start-Process -FilePath $EditorExe -WorkingDirectory $base -ArgumentList $argsList -PassThru
    $info.launchedPid=$launcher.Id
    $until=[datetime]::UtcNow.AddSeconds(45)
    while(![WriterDesktop]::ForegroundIs($worker,$token)){
        if([datetime]::UtcNow -gt $until){throw 'Writer did not foreground the temporary document'}
        Start-Sleep -Milliseconds 200
    }
    $ide=Get-Process -Name 'soffice.bin' | Where-Object {$_.Path -eq $worker -and $_.MainWindowTitle.Contains($token)} | Select-Object -First 1
    $desk.PrepareReview($worker,$token)
    Start-Sleep -Seconds 3
    if(![WriterDesktop]::ForegroundIs($worker,$token)){throw 'Writer lost foreground before dictation'}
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
    if($desk){$info.foreground=[WriterDesktop]::ForegroundStatus()}
    if($doc -and (Test-Path -LiteralPath $doc)){
        try{
            $snapshot=[IO.File]::Open($doc,[IO.FileMode]::Open,[IO.FileAccess]::Read,
                [IO.FileShare]::ReadWrite -bor [IO.FileShare]::Delete)
            try {
                $info.documentBytes=$snapshot.Length
                $copy=[IO.File]::Create([IO.Path]::ChangeExtension($Report,'failed.fodt'))
                try {$snapshot.CopyTo($copy)} finally {$copy.Dispose()}
            } finally {$snapshot.Dispose()}
        }catch{$info.documentCaptureError=$_.Exception.Message}
    }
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

    if(!$ide -and $launcher -and $worker -and $cfg){
        # An unexpected first-run panel can cover the document. Stop only
        # a child whose exact executable and unique test profile both match.
        $child=Get-CimInstance Win32_Process -Filter "Name='soffice.bin'" -ErrorAction SilentlyContinue |
            Where-Object {$_.ExecutablePath -eq $worker -and $_.CommandLine -like "*$profileUrl*"} | Select-Object -First 1
        if($child){$ide=Get-Process -Id $child.ProcessId -ErrorAction SilentlyContinue}
    }
    if($ide -and !$ide.HasExited){
        $null=$ide.CloseMainWindow()
        if(!$ide.WaitForExit(4000)){$ide.Kill()}
    }
    if($launcher -and !$launcher.HasExited){
        $null=$launcher.WaitForExit(1800)
    }
    $json=$info|ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($Report,$json)
    Write-Output $json
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if(!$info.pass){throw "Native dictation test failed. See $Report"}
