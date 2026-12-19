# Dedicated interactive desktop only. The source portable folder stays untouched.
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
$tmp=Join-Path $env:TEMP ("ime-e2e-"+[guid]::NewGuid().ToString("N"))
$desk=$null
$app=$null
$ide=$null
try {
    if($env:OS -ne 'Windows_NT'){throw 'Native Windows required'}
    if((Get-Process ImeSolo -ErrorAction SilentlyContinue)){throw 'Use an isolated desktop with ImeSolo exited'}
    $EditorExe=(Resolve-Path -LiteralPath $EditorExe).Path
    if((Split-Path $EditorExe -Leaf) -notin @('Code.exe','Kiro.exe')){throw 'Expected Code.exe or Kiro.exe'}
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $info.editorVersion=[Diagnostics.FileVersionInfo]::GetVersionInfo($EditorExe).ProductVersion
    $info.audioSHA256=(Get-FileHash -LiteralPath $Wav).Hash
    $info.expected=$Expected*$Repeats
    if(!('DictationDesktop' -as [type])){Add-Type -Path (Join-Path $PSScriptRoot 'Desktop.cs')}
    $desk=New-Object DictationDesktop
    $desk.OpenAudio()
    $profileDir=Join-Path $tmp 'profile'
    $user=Join-Path $profileDir 'User'
    $null=New-Item -ItemType Directory -Path $user -Force
    $cfg=@{
        'workbench.startupEditor'='none';'workbench.welcomePage.walkthroughs.openOnInstall'=$false;
        'workbench.enableExperiments'=$false;'security.workspace.trust.enabled'=$false;
        'files.autoSave'='afterDelay';'files.autoSaveDelay'=100;
        'files.insertFinalNewline'=$false;'editor.formatOnSave'=$false;
        'update.mode'='none';'telemetry.telemetryLevel'='off';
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
    Set-Content -LiteralPath (Join-Path $tmp 'ImeSolo.ini') -Value "[Keys]`r`nShortcut=369" -Encoding Ascii
    $app=Start-Process $exe -WorkingDirectory $tmp -PassThru
    Start-Sleep -Seconds 2
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $argsList="--user-data-dir `"$profileDir`" --new-window --disable-extensions --disable-gpu --skip-welcome --skip-release-notes `"$doc`""
    $ide=Start-Process $EditorExe -ArgumentList $argsList -PassThru
    $until=[datetime]::UtcNow.AddSeconds(60)
    while(![DictationDesktop]::ForegroundIs($EditorExe,$name)){
        if([datetime]::UtcNow -gt $until){throw 'Editor did not foreground the disposable document. Check interactive desktop or first-run dialogs.'}
        Start-Sleep -Milliseconds 200
    }
    Start-Sleep -Seconds 3
    if(![DictationDesktop]::ForegroundIs($EditorExe,$name)){throw 'Editor lost foreground before dictation'}
    $desk.Run($doc,$Wav,$Repeats,$info.expected,$app.Id)
    if($app.HasExited){throw "ImeSolo exited $($app.ExitCode)"}
    $info.pass=$true
} catch {
    $info.error=$_.Exception.GetBaseException().Message
    $info.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    if($desk){
        $desk.Dispose()
        $info.observations=$desk
    }
    if($app -and !$app.HasExited){$app.Kill();$null=$app.WaitForExit(3000)}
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
