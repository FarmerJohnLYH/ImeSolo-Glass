# Dedicated interactive desktop only. The source portable folder stays untouched.
param(
 [Parameter(Mandatory)][string]$EditorExe,
 [Parameter(Mandatory)][string]$PortableDir,
 [Parameter(Mandatory)][string]$Wav,
 [Parameter(Mandatory)][string]$Expected,
 [Parameter(Mandatory)][string]$Report,
 [Parameter(Mandatory)][string]$ArchiveSHA256,
 [ValidateRange(2,5)][int]$Repeats=2
)
$ErrorActionPreference='Stop'
$Report=[IO.Path]::GetFullPath($Report)
$info=[ordered]@{pass=$false;domain='Windows WinMM VB-CABLE';editor=$EditorExe;desktopInteractive=[Environment]::UserInteractive;session=[Diagnostics.Process]::GetCurrentProcess().SessionId;os=[Environment]::OSVersion.VersionString}
$tmp=Join-Path $env:RUNNER_TEMP ("ime-more-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null
try {
    if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or $env:OS -ne 'Windows_NT'){throw 'Native Windows required'}
    if((Get-Process ImeSolo -ErrorAction SilentlyContinue)){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Resolve-Path -LiteralPath $EditorExe).Path
    if((Split-Path $EditorExe -Leaf) -notin @('sublime_text.exe','gvim.exe')){throw 'Editor executable not supported'}
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    $info.archiveSHA256=$ArchiveSHA256
    $info.editorSHA256=(Get-FileHash -LiteralPath $EditorExe).Hash
    $vim=(Split-Path $EditorExe -Leaf) -eq 'gvim.exe'
    if(!('MoreDesktop' -as [type])){
        # Preserve all stock timing, focus, language, and caret assertions.
        # Sublime has no built-in continuous save. Take a single mid-audio
        # checkpoint with its native save command and observe only real files.
        $src=[IO.File]::ReadAllText((Join-Path $PSScriptRoot 'Desktop.cs'))
        $checkpoint=@'
if(manualCheckpoint && !checkpoint && clock.ElapsedMilliseconds-at>=audioMs*2/3){
    Chord(0x11,0x53,25);
    trace.Add(clock.ElapsedMilliseconds+" intermediate Ctrl+S");
    checkpoint=true;
}
var now=Text();
'@
        $patch=[ordered]@{
            'class DictationDesktop :'='partial class MoreDesktop :'
            'public bool checkOrb,'='public bool manualCheckpoint,checkpoint; public bool checkOrb,'
            'var now=Text();'=$checkpoint
            ' autoSave '=' observed '
            'Stage("start");Chord(0xa4,0x71,120);Delay(950);started=true;'='StartAndObserve();'
        }
        foreach($key in $patch.Keys){
            if(!$src.Contains($key)){throw "Incompatible Desktop.cs: $key"}
            $src=$src.Replace($key,$patch[$key])
        }
        $src+=@'

public sealed partial class MoreDesktop {
    [DllImport("user32.dll")] static extern IntPtr GetDlgItem(IntPtr dialog,int id);
    [DllImport("user32.dll",EntryPoint="PostMessageW",ExactSpelling=true)]
    static extern bool PostButton(IntPtr h,uint msg,IntPtr wp,IntPtr lp);
    public static bool DeclineRegistration(int pid,string exe){
        // The portable gVim build can show an OLE type-library registration
        // question on a new machine. Never accept registration or send Enter.
        var dlg=FindWindow("#32770","Vim Initialisation");
        if(dlg==IntPtr.Zero||dlg!=GetForegroundWindow()||Owner(dlg)!=pid||
           !ForegroundIs(exe,"Vim Initialisation"))return false;
        var yes=GetDlgItem(dlg,6);
        var no=GetDlgItem(dlg,7);
        if(yes==IntPtr.Zero||no==IntPtr.Zero||Owner(no)!=pid||!IsWindowVisible(no))return false;
        return PostButton(no,0xf5,IntPtr.Zero,IntPtr.Zero); // BM_CLICK on IDNO
    }
    public long startReadyMs=-1;
    void StartAndObserve(){
        // The first start on a cold runner may be slower than one second.
        // Send exactly one real chord. Observe() continues through Delay()
        // so any focus, document or pointer change during startup fails.
        Stage("start");
        long at=clock.ElapsedMilliseconds;
        Chord(0xa4,0x71,120);
        while(OrbState()!=2||!IsWindowVisible(tray)){
            Check(clock.ElapsedMilliseconds-at<5000,"Alt+F2 did not show the recording HUD and orb. Orb="+OrbState());
            Delay(15);
        }
        startReadyMs=clock.ElapsedMilliseconds-at;
        trace.Add(clock.ElapsedMilliseconds+" recording HUD and orb ready");
        Delay((int)Math.Max(250L,1070L-startReadyMs));
        started=true;
    }
}
'@
        Add-Type -TypeDefinition $src
    }
    $desk=New-Object MoreDesktop
    $desk.manualCheckpoint=!$vim
    $desk.checkOrb=($env:CHECK_ORB -eq '1' -and $env:USE_VENDOR -eq '1')
    $desk.OpenAudio()
    $null=New-Item -ItemType Directory -Path $tmp
    $name='Dictation-'+[guid]::NewGuid().ToString('N').Substring(0,8)+'.txt'
    $doc=Join-Path $tmp $name
    [IO.File]::WriteAllText($doc,'AB',[Text.UTF8Encoding]::new($true))
    $base=Split-Path -Parent $EditorExe
    if($vim){
        $vimrc=Join-Path $tmp 'test.vim'
        # Feed the normal-mode i command once, before activating the test IME.
        # Log entry into insert mode. No expected words are supplied to Vim.
        $settings=@'
set nocompatible encoding=utf-8 fileencodings=ucs-bom,utf-8
set title titlestring=%t noswapfile nobackup nowritebackup
set nofixeol noshowcmd nomodeline
inoremap <C-S> <Cmd>silent update<CR>
autocmd InsertEnter *.txt call writefile([v:insertmode], expand('%:p') . '.mode')
autocmd TextChangedI,TextChangedP *.txt silent update
autocmd VimEnter * call feedkeys('i', 'nt')
'@
        [IO.File]::WriteAllText($vimrc,$settings)
        $argsList="-f -N -u `"$vimrc`" -U NONE -i NONE --noplugin `"$doc`""
    }else{
        $user=Join-Path $base 'Data\Packages\User'
        $null=New-Item -ItemType Directory -Path $user -Force
        [IO.File]::WriteAllText((Join-Path $user 'Preferences.sublime-settings'),
            '{"font_size":18,"hot_exit":false,"remember_open_files":false,"show_full_path":false}')
        $argsList="-n `"$doc`""
    }
    $exe=Join-Path $tmp 'ImeSolo.exe'
    Copy-Item -LiteralPath (Join-Path $PortableDir 'ImeSolo.exe') -Destination $exe
    if(!$env:USE_VENDOR){Copy-Item -LiteralPath (Join-Path $PortableDir 'runtime') -Destination $tmp -Recurse}
    $info.exeSHA256=(Get-FileHash -LiteralPath $exe).Hash
    $info.version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
    Set-Content -LiteralPath (Join-Path $tmp 'ImeSolo.ini') -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Seconds 2
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $ide=Start-Process $EditorExe -ArgumentList $argsList -WorkingDirectory $base -PassThru
    $info.launchedPid=$ide.Id
    $info.declinedRegistration=$false
    $until=[datetime]::UtcNow.AddSeconds(25)
    while(![MoreDesktop]::ForegroundIs($EditorExe,$name)){
        if($ide.HasExited){throw "Editor exited before opening document: $($ide.ExitCode)"}
        if($vim -and !$info.declinedRegistration){
            $info.declinedRegistration=[MoreDesktop]::DeclineRegistration($ide.Id,$EditorExe)
        }
        if([datetime]::UtcNow -gt $until){throw 'Editor did not foreground the disposable document. Check interactive desktop or first-run dialogs.'}
        Start-Sleep -Milliseconds 200
    }
    $desk.PrepareReview($EditorExe,$name)
    Start-Sleep -Seconds 3
    if($vim){
        $info.insertMode=[IO.File]::ReadAllText("$doc.mode").Trim()
        if($info.insertMode -ne 'i'){throw 'gVim did not enter Insert mode'}
    }
    if(![MoreDesktop]::ForegroundIs($EditorExe,$name)){throw 'Editor lost foreground before dictation'}
    if($env:USE_VENDOR){
        $null=[VendorProbe]::Activate('{B722B5D7-0C4C-4933-A7B9-DF8C91F2C643}','{0C7479AF-F27F-488C-A46B-5BDA6BF43E50}')
        Start-Sleep -Milliseconds 800
        $info.tsf=[VendorProbe]::Active()
        $info.layout=[VendorProbe]::Layout()
        $info.runtime='installed'
        Write-Host "TSF $($info.tsf) keyboard=$($info.layout)"
        if($info.tsf -notmatch 'b722b5d7' -or $info.layout -ne '08040804'){throw 'IME inactive'}
    }
    if(![MoreDesktop]::ForegroundIs($EditorExe,$name)){throw 'Editor lost foreground after activating IME'}
    $desk.Run($doc,$Wav,$Repeats,$info.expected,$app.Id)
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $info.pass=$true
} catch {
    $info.error=$_.Exception.GetBaseException().Message
    & "$PSScriptRoot/snapshot.ps1" ([IO.Path]::GetFileNameWithoutExtension($Report))
    $info.line=$_.InvocationInfo.ScriptLineNumber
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
