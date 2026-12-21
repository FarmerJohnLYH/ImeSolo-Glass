# Dedicated interactive desktop only. The source portable folder stays untouched.
param(
 [Parameter(Mandatory)][string]$EditorExe,
 [Parameter(Mandatory)][string]$PortableDir,
 [Parameter(Mandatory)][string]$Wav,
 [Parameter(Mandatory)][string]$Expected,
 [Parameter(Mandatory)][string]$Report,
 [ValidateRange(2,75)][int]$Repeats=2
)
$ErrorActionPreference='Stop'
$Report=[IO.Path]::GetFullPath($Report)
$info=[ordered]@{pass=$false;domain='Windows WinMM VB-CABLE';editor=$EditorExe;desktopInteractive=[Environment]::UserInteractive;session=[Diagnostics.Process]::GetCurrentProcess().SessionId;os=[Environment]::OSVersion.VersionString}
$tmp=Join-Path $env:TEMP ("ime-e2e-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null
try {
    if($env:OS -ne 'Windows_NT'){throw 'Native Windows required'}
    if((Get-Process ImeSolo -ErrorAction SilentlyContinue)){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Resolve-Path -LiteralPath $EditorExe).Path
    if((Split-Path $EditorExe -Leaf) -notin @('Code.exe','Kiro.exe','VSCodium.exe','Code - Insiders.exe')){throw 'Editor executable not supported'}
    $kiro=(Split-Path $EditorExe -Leaf) -eq 'Kiro.exe'
    if($kiro){
        # Fresh Kiro profiles can display sign-in while the underlying file
        # receives keystrokes. A successful save proves only the document path.
        $info.testScope='document-only'
        $info.authenticatedUiVerified=$false
        $info.setupActivationAttempts=0
    }
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    if(!('DictationDesktop' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'Desktop.cs')}
    $desk=New-Object DictationDesktop
    $desk.checkOrb=($env:CHECK_ORB -eq '1' -and $env:USE_VENDOR -eq '1')
    $desk.OpenAudio()
    $profileDir=Join-Path $tmp 'profile'
    $user=Join-Path $profileDir 'User'
    $null=New-Item -ItemType Directory -Path $user -Force
    $cfg=@{
        'workbench.startupEditor'='none';'workbench.welcomePage.walkthroughs.openOnInstall'=$false;
        'workbench.enableExperiments'=$false;'security.workspace.trust.enabled'=$false;
        'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;
        'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;
        'editor.fontSize'=20;'editor.minimap.enabled'=$false;'update.mode'='none';'telemetry.telemetryLevel'='off';
        'extensions.autoUpdate'=$false;'extensions.autoCheckUpdates'=$false
    }
    [IO.File]::WriteAllText((Join-Path $user 'settings.json'),($cfg|ConvertTo-Json))
    $name=[guid]::NewGuid().ToString('N')+'.txt'
    $doc=Join-Path $tmp $name
    [IO.File]::WriteAllText($doc,'AB')
    $exe=Join-Path $tmp 'ImeSolo.exe'
    Copy-Item -LiteralPath (Join-Path $PortableDir 'ImeSolo.exe') -Destination $exe
    Copy-Item -LiteralPath (Join-Path $PortableDir 'runtime') -Destination $tmp -Recurse
    $info.exeSHA256=(Get-FileHash -LiteralPath $exe).Hash
    $info.version=[Diagnostics.FileVersionInfo]::GetVersionInfo($exe).FileVersion
    # English rounds also exercise an upgrade with the retired switch still on.
    $ini=Join-Path $tmp 'ImeSolo.ini'
    $config="[Keys]`r`nShortcut=369`r`n"
    $upgraded=$env:ORB_ENGLISH -eq '1'
    if($upgraded){$config+="[Features]`r`nPolish=1`r`n"}
    [IO.File]::WriteAllText($ini,$config,[Text.Encoding]::ASCII)
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Seconds 2
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $argsList="--user-data-dir `"$profileDir`" --new-window --disable-extensions --disable-gpu --skip-welcome --skip-release-notes `"$doc`""
    $ide=Start-Process $EditorExe -ArgumentList $argsList -PassThru
    $until=[datetime]::UtcNow.AddSeconds(60)
    $activateAfter=$until.AddSeconds(-49)
    $attemptsLeft=if($kiro){3}else{1}
    while(![DictationDesktop]::ForegroundIs($EditorExe,$name)){
        # Setup only. After an earlier failed case, Windows can leave the
        # fixture behind Notepad. Activate only our uniquely named document.
        # AppActivate can return true even when the foreground stays on the
        # vendor test window. Re-check ForegroundIs on each setup attempt.
        if($attemptsLeft -gt 0 -and [datetime]::UtcNow -gt $activateAfter){
            $matchesForTest=@(Get-Process -Name ([IO.Path]::GetFileNameWithoutExtension($EditorExe)) -ErrorAction SilentlyContinue | Where-Object {
                $_.MainWindowHandle -and $_.MainWindowTitle.Contains($name) -and $_.Path -eq $EditorExe
            })
            if($matchesForTest.Count -eq 1){
                $attemptsLeft--
                $activateAfter=[datetime]::UtcNow.AddSeconds(5)
                if($kiro){$info.setupActivationAttempts++}
                $info.setupActivation=(New-Object -ComObject WScript.Shell).AppActivate([int]$matchesForTest[0].Id)
            }
        }
        if([datetime]::UtcNow -gt $until){throw 'Editor did not foreground the disposable document. Check interactive desktop or first-run dialogs.'}
        Start-Sleep -Milliseconds 200
    }
    $desk.PrepareReview($EditorExe,$name)
    Start-Sleep -Seconds 6
    if(![DictationDesktop]::ForegroundIs($EditorExe,$name)){throw 'Editor lost foreground before dictation'}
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
    if($upgraded){
        $info.legacyIgnored=[IO.File]::ReadAllText($ini) -ceq $config -and !(Test-Path "$tmp/ai") -and !(Test-Path "$tmp/ImeSolo-AI.log")
        if(!$info.legacyIgnored){throw 'Legacy setting changed or retired component created files'}
    }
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
