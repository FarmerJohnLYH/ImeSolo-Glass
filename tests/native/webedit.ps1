# Local, disposable browser document. No authenticated sessions, live domains,
# or web APIs. The page never receives speech or the expected transcript.
param(
 [Parameter(Mandatory)][string]$EditorExe,
 [Parameter(Mandatory)][string]$PortableDir,
 [Parameter(Mandatory)][string]$Wav,
 [Parameter(Mandatory)][string]$Expected,
 [Parameter(Mandatory)][string]$Report,
 [ValidateSet('Input','Editable','Rich','Frame','CodeMirror')][string]$Surface='Editable',
 [ValidateRange(2,5)][int]$Repeats=2
)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT' -or ![Environment]::UserInteractive){
    throw 'Only an isolated interactive hosted Windows VM is supported'
}
if($env:USE_VENDOR -ne '1' -or $env:CHECK_ORB -ne '1' -or !('VendorProbe' -as [type])){throw 'Install and activate the vendor IME first'}
$Report=[IO.Path]::GetFullPath($Report)
$info=[ordered]@{pass=$false;domain='Windows WinMM VB-CABLE';surface=$Surface;editor=$EditorExe;desktopInteractive=$true;session=(Get-Process -Id $PID).SessionId;os=[Environment]::OSVersion.VersionString}
$tmp=Join-Path $env:TEMP ("ime-web-"+[guid]::NewGuid().ToString("N"))
$desk=$app=$ide=$null

function Add-WebDesktop {
    if('WebDesktop' -as [type]){return}
    # Adapt only the document reader and the editor-specific Ctrl+S commands.
    $src=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Desktop.cs'))
    $patch=[ordered]@{
        'public sealed class DictationDesktop :'='public sealed partial class WebDesktop :';
        'string Text(){'='string UnusedDiskText(){';
        'title=Path.GetFileName(filename);'='title=Path.GetFileNameWithoutExtension(filename);';
        'Chord(0x11,0x53,30);'='/* writable DOM, no Save As */';
        'Chord(0x11,0x53,25);'='/* writable DOM, no Save As */';
        'Capture("01-position");'='Capture("01-position"); Check(Text()=="AB" && domStart==1 && domEnd==1,"DOM caret not between A and B before Alt+F2");';
        ' autoSave '=' observed ';
        'no partial prefix seen on disk'='no partial prefix seen in editor';
    }
    foreach($key in $patch.Keys){
        if(!$src.Contains($key)){throw "Desktop.cs adapter needs updating for $key"}
        $src=$src.Replace($key,$patch[$key])
    }
    $src+=@'

public sealed partial class WebDesktop {
    public int domStart=-1,domEnd=-1,blurCount=-1,domReads;
    public bool armed,structure;
    // A visible tab title does not imply that the editor owns keyboard input.
    // Require End to reach the real field and stay there before Run.
    public static int WaitForInput(string exe,string token){
        var elapsed=Stopwatch.StartNew();
        while(elapsed.ElapsedMilliseconds<18000){
            Check(ForegroundIs(exe,token+"|"),"Firefox lost the local test document");
            try{Down(0x23);Thread.Sleep(30);}finally{Up(0x23);}
            Thread.Sleep(250);
            string ready=token+"|0|2|2|AB|0|1|end|ready";
            if(ForegroundIs(exe,ready)){
                Thread.Sleep(350);
                if(ForegroundIs(exe,ready))return (int)elapsed.ElapsedMilliseconds;
            }
        }
        throw new Exception("Firefox startup blocked keyboard input before dictation");
    }
    string Text(){
        string caption=Caption(frame);
        int pos=caption.IndexOf(title+"|",StringComparison.Ordinal);
        if(pos<0)return "";
        var parts=caption.Substring(pos).Split('|');
        if(parts.Length<8||!int.TryParse(parts[1],out blurCount)||
           !int.TryParse(parts[2],out domStart)||!int.TryParse(parts[3],out domEnd))return "";
        domReads++;
        armed=parts[5]=="1";structure=parts[6]=="1";
        Check(armed,"DOM did not receive positioning key");
        Check(blurCount==0,"editable lost DOM focus");
        Check(structure,"neighboring HTML or editor selection changed unexpectedly");
        var text=Uri.UnescapeDataString(parts[4]);
        if(phase=="marker")Check(domStart==domEnd&&domStart==text.Length-1,"DOM caret position");
        return text;
    }
}
'@
    Add-Type -TypeDefinition $src
}

try {
    if(Get-Process ImeSolo -ErrorAction SilentlyContinue){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Resolve-Path -LiteralPath $EditorExe).Path
    $leaf=Split-Path $EditorExe -Leaf
    if($leaf -notin @('firefox.exe','msedge.exe','chrome.exe')){throw 'Unsupported browser'}
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    Add-WebDesktop
    $desk=New-Object WebDesktop
    $desk.checkOrb=$true
    $desk.OpenAudio()
    $null=New-Item -ItemType Directory -Path $tmp
    $token=[guid]::NewGuid().ToString('N')
    $doc=Join-Path $tmp ($token+'.html')
    $exe=Join-Path $tmp 'ImeSolo.exe'
    Copy-Item -LiteralPath (Join-Path $PortableDir 'ImeSolo.exe') -Destination $exe
    Copy-Item -LiteralPath (Join-Path $PortableDir 'runtime') -Destination $tmp -Recurse
    $info.exeSHA256=(Get-FileHash -LiteralPath $exe).Hash
    $info.version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
    Set-Content -LiteralPath (Join-Path $tmp 'ImeSolo.ini') -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $resources=''
    if($Surface -eq 'CodeMirror'){
        # Pinned upstream npm tarball. No package manager, lifecycle scripts or network-loaded JS.
        $tgz=Join-Path $tmp 'cm.tgz'
        $info.library='CodeMirror 5.65.18'
        curl.exe -fsSL --retry 1 --connect-timeout 8 --max-time 22 -o $tgz 'https://registry.npmjs.org/codemirror/-/codemirror-5.65.18.tgz'
        if($LASTEXITCODE){throw 'Cannot download CodeMirror'}
        $info.librarySHA256=(Get-FileHash -LiteralPath $tgz).Hash
        if($info.librarySHA256 -ne '775b7a711166c3f39899e56179a7fc8b5b755c3a043ee973c54ae5838023400f'){throw 'CodeMirror tarball mismatch'}
        tar.exe -xzf $tgz -C $tmp package/lib/codemirror.js package/lib/codemirror.css package/LICENSE
        if($LASTEXITCODE){throw 'Cannot extract CodeMirror'}
        $resources='<link rel="stylesheet" href="package/lib/codemirror.css"><script src="package/lib/codemirror.js"></script>'
    }
    $html=@'
<!doctype html>
<meta charset="utf-8">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'self' file: 'unsafe-inline'; style-src 'self' file: 'unsafe-inline'; frame-src 'self' file: about:; connect-src 'none'">
RESOURCES
<style>
body{margin:32px;font:20px "Segoe UI",sans-serif;color:#25354a}
input,.field,iframe,.CodeMirror{font-size:20px;border:1px solid #457f8d;border-radius:6px;width:95%;padding:12px}
.field,iframe{min-height:165px}
</style>
<h3>ImeSolo · SURFACE</h3>
<main></main>
<script>
const mode="SURFACE", host=document.querySelector("main");
if(mode==="Input")host.innerHTML='<input id="box" type="text" value="AB">';
if(mode==="Editable")host.innerHTML='<div id="box" class="field" contenteditable="true">AB</div>';
if(mode==="Rich")host.innerHTML='<div id="box" class="field" contenteditable="true"><div id="first"><strong><span>AB</span></strong></div><div id="tail"><em>Second line</em> · <code>const x = 42;</code></div></div>';
if(mode==="Frame")host.innerHTML='<iframe srcdoc=\'<body style="font:20px sans-serif"><div id="box" contenteditable="true">AB</div></body>\'></iframe>';
const cm=mode==="CodeMirror"?CodeMirror(host,{value:"AB",lineNumbers:true,inputStyle:"textarea",lineWrapping:true}):null;
window.addEventListener("load",()=>{
  const frame=document.querySelector("iframe"), doc=frame?frame.contentDocument:document;
  const box=cm?cm.getInputField():doc.getElementById("box");
  const line=mode==="Rich"?doc.getElementById("first"):box;
  const tail=doc.getElementById("tail"), originalTail=tail&&tail.outerHTML;
  let armed=false, blurCount=0, receivedEnd=false;
  function publish(){
    let from=-1,to=-1,value="",ok=true;
    if(cm){
      value=cm.getValue();from=cm.indexFromPos(cm.getCursor("from"));to=cm.indexFromPos(cm.getCursor("to"));
    }else if(mode==="Input"){
      value=box.value;from=box.selectionStart;to=box.selectionEnd;
    }else{
      value=line.textContent;
      const sel=doc.getSelection();
      const at=(node,offset)=>{
        if(!node||!line.contains(node))return -1;
        const r=doc.createRange();r.selectNodeContents(line);r.setEnd(node,offset);return r.toString().length;
      };
      from=at(sel.anchorNode,sel.anchorOffset);to=at(sel.focusNode,sel.focusOffset);
      if(tail)ok=tail.parentElement===box&&line.parentElement===box&&box.children.length===2&&tail.outerHTML===originalTail;
    }
    const ready=receivedEnd&&doc.hasFocus()&&doc.activeElement===box;
    // Percent-escaping every CJK character makes Firefox truncate the
    // window caption before the selection flags. Encode delimiters only.
    const serialized=value.replace(/[%|\s]/gu, c=>encodeURIComponent(c));
    document.title=["TOKEN",blurCount,from,to,serialized,armed?1:0,ok?1:0,"end",ready?"ready":"idle"].join("|");
  }
  doc.addEventListener("keydown",e=>{
    if(!e.isTrusted||e.target!==box)return;
    if(e.key==="End")receivedEnd=true;
    if(e.key==="Home"&&e.ctrlKey){armed=true;publish();}
  },true);
  box.addEventListener("blur",()=>{if(armed)blurCount++;publish();});
  for(const name of ["input","keyup","focus","select"])box.addEventListener(name,publish);
  doc.addEventListener("selectionchange",publish);
  if(cm){cm.on("change",publish);cm.on("cursorActivity",publish);cm.focus();}
  else{box.spellcheck=false;box.focus();}
  // Firefox may construct the tab before its first activation. This one-shot
  // setup ends with the first trusted End. No refocusing during dictation.
  if(mode==="Input"&&navigator.userAgent.includes("Firefox/")){
    const activate=()=>{if(!receivedEnd&&!armed){box.focus();publish();}};
    window.addEventListener("focus",activate,{once:true});
    window.addEventListener("pageshow",activate,{once:true});
  }
  publish();
});
</script>
'@
    [IO.File]::WriteAllText($doc,$html.Replace('TOKEN',$token).Replace('SURFACE',$Surface).Replace('RESOURCES',$resources))
    $url=([uri]$doc).AbsoluteUri
    $profileDir=Join-Path $tmp 'browser'
    $null=New-Item -ItemType Directory -Path $profileDir
    if($leaf -eq 'firefox.exe'){
        # Use the installed Firefox binary in Mozilla's own automation mode.
        # No persistent profile, consent flags, WebDriver commands or page
        # interaction via a remote connection. Win32 still drives every key.
        $info.browserMode='Firefox Marionette / disposable profile / native keyboard'
        $prefs=@'
user_pref("marionette.port",0);
user_pref("remote.prefs.recommended",true);
user_pref("browser.shell.checkDefaultBrowser",false);
user_pref("browser.startup.homepage_override.mstone","ignore");
user_pref("browser.startup.page",0);
user_pref("browser.aboutwelcome.enabled",false);
user_pref("browser.aboutwelcome.experimentsGate.enabled",false);
user_pref("startup.homepage_welcome_url","");
user_pref("browser.tabs.warnOnClose",false);
user_pref("browser.warnOnQuitShortcut",false);
user_pref("datareporting.policy.dataSubmissionEnabled",false);
'@
        [IO.File]::WriteAllText((Join-Path $profileDir 'user.js'),$prefs)
        $argsList="-no-remote -marionette -profile `"$profileDir`" -new-window `"$url`""
    }else{
        $argsList="--user-data-dir=`"$profileDir`" --no-first-run --no-default-browser-check --disable-gpu --new-window `"$url`""
    }
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Milliseconds 1100
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $ide=Start-Process $EditorExe -WorkingDirectory (Split-Path $EditorExe -Parent) -ArgumentList $argsList -PassThru
    $info.launchedPid=$ide.Id
    $until=[datetime]::UtcNow.AddSeconds(18)
    while(![WebDesktop]::ForegroundIs($EditorExe,($token+'|'))){
        if([datetime]::UtcNow -gt $until){throw 'Local browser document not foreground'}
        Start-Sleep -Milliseconds 150
    }
    $desk.PrepareReview($EditorExe,$token)
    Start-Sleep -Milliseconds 1000
    if($leaf -eq 'firefox.exe' -and $Surface -eq 'Input'){
        $info.keyboardReadyMs=[WebDesktop]::WaitForInput($EditorExe,$token)
    }
    $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
    Start-Sleep -Milliseconds 850
    $info.tsf=[VendorProbe]::Active()
    $info.layout=[VendorProbe]::Layout()
    $info.runtime='installed'
    if($info.tsf -notmatch 'b722b5d7' -or $info.layout -ne '08040804'){throw 'IME inactive'}
    if(![WebDesktop]::ForegroundIs($EditorExe,($token+'|'))){throw 'Browser lost foreground before dictation'}
    if($leaf -eq 'firefox.exe' -and $Surface -eq 'Input'){
        $info.keyboardImeReadyMs=[WebDesktop]::WaitForInput($EditorExe,$token)
    }
    $desk.Run($doc,$Wav,$Repeats,$info.expected,$app.Id)
    $info.bundledEngine=& "$PSScriptRoot/runtime.ps1" $app.Id $tmp
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $info.pass=$true
} catch {
    $info.error=$_.Exception.GetBaseException().Message
    $info.line=$_.InvocationInfo.ScriptLineNumber
    if($ide -and [WebDesktop]::ForegroundIs($EditorExe,$token)){
        try{& "$PSScriptRoot/snapshot.ps1" ([IO.Path]::GetFileNameWithoutExtension($Report))}catch{$info.snapshotError=$_.Exception.Message}
    }
} finally {
    if($desk){
        try{
            Add-Type -AssemblyName System.Drawing
            $basePath=Join-Path ([IO.Path]::GetDirectoryName($Report)) ([IO.Path]::GetFileNameWithoutExtension($Report))
            foreach($shot in $desk.ReviewFrames().GetEnumerator()){
                $image=[Drawing.Image]::FromHbitmap($shot.Value)
                try { $image.Save("$basePath-$($shot.Key).png",[Drawing.Imaging.ImageFormat]::Png) }
                finally { $image.Dispose() }
            }
        }catch{$info.snapshotError=$_.Exception.Message}
        $desk.Dispose()
        $info.observations=$desk
    }
    if($app -and !$app.HasExited){
        if($desk){$desk.CloseTestApp($app.Id)}
        if(!$app.WaitForExit(2000)){$app.Kill();$null=$app.WaitForExit(3000)}
    }
    if($ide -and !$ide.HasExited){
        $null=$ide.CloseMainWindow()
        if(!$ide.WaitForExit(2500)){$ide.Kill()}
    }
    $json=$info|ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($Report,$json)
    Write-Output $json
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
}
if(!$info.pass){throw "Native web dictation failed ($Surface). See $Report"}
