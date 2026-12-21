# Only in the isolated matrix job. Installs nothing and never records audio.
param([switch]$Native)
$ErrorActionPreference='Stop'
if(!$IsWindows -or !$env:GITHUB_ACTIONS -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   ![Environment]::UserInteractive -or ![Environment]::Is64BitProcess -or $env:USE_VENDOR -ne '1'){
    throw 'Requires the disposable Windows voice test desktop'
}
$mode=if($Native){'native'}else{'local'}
$report=[ordered]@{stage='preflight';mode=$mode;pass=$false}
$dir=(Resolve-Path pack/ImeSolo).Path
$exe=Join-Path $dir ImeSolo.exe
$ini=Join-Path $dir ImeSolo.ini
$doc=Join-Path $env:RUNNER_TEMP ("mic-stop-"+[guid]::NewGuid()+".txt")
$app=$editor=$probe=$null
$created=$false
try{
    $vendor=Get-Content observations/vendor.json -Raw | ConvertFrom-Json
    if(!$vendor.typed -or !$vendor.registered -or $vendor.stage -ne 'pass' -or !$vendor.setupPid -or
       (Get-Process ImeSolo,iFlyVoice,iFlyIMEConfig -ErrorAction Ignore) -or (Test-Path $ini)){
        throw 'Requires clean, verified original IME installation and clean staged portable'
    }
    $wav=(Resolve-Path speech.wav).Path
    $report.wavSha=(Get-FileHash $wav).Hash
    $report.exeSha=(Get-FileHash $exe).Hash
    if($report.wavSha -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){
        throw 'Unexpected Mandarin fixture'
    }
    $source=Get-Content -Raw "$PSScriptRoot/cloud.cs"
    Add-Type -TypeDefinition ($source.Replace('public sealed class CloudProbe {','public sealed partial class MicStopProbe {')+
        [Environment]::NewLine+(Get-Content -Raw "$PSScriptRoot/mic-stop.cs"))
    $probe=[MicStopProbe]::new()
    $probe.CableOnly()
    $report.stage='launch'
    [IO.File]::WriteAllText($ini,"[Keys]`r`nShortcut=369`r`n[Interface]`r`nShowHud=1`r`n[Voice]`r`nNative=$([int]$Native.IsPresent)`r`n",[Text.Encoding]::ASCII)
    $created=$true
    $app=Start-Process $exe -WorkingDirectory $dir -PassThru
    Start-Sleep -Milliseconds 1600
    if($app.HasExited){throw 'Shell exited prematurely'}
    [IO.File]::WriteAllText($doc,'',[Text.Encoding]::ASCII)
    $editor=Start-Process "$env:windir\System32\notepad.exe" -ArgumentList ('"'+$doc+'"') -WindowStyle Maximized -PassThru
    Start-Sleep -Milliseconds 1800
    $editor.Refresh()
    [MicStopProbe]::RaiseForSetup($editor.MainWindowHandle,$editor.Id)
    Start-Sleep -Milliseconds 500
    $report.shellPid=$app.Id
    $probe.Setup($editor.MainWindowHandle,$editor.Id,$app.Id,$Native.IsPresent)
    foreach($action in 'Alt+F2','Esc','rapid','hide','exit','kill'){
        $report.stage=$action
        $probe.Run($action,$wav)
        if($action -in 'exit','kill'){
            if(!$app.WaitForExit(4000)){throw 'Process did not exit'}
            if($action -eq 'exit'){
                $app=Start-Process $exe -WorkingDirectory $dir -ArgumentList '--background' -PassThru
                Start-Sleep -Milliseconds 1600
                if($app.HasExited){throw 'Shell did not restart'}
                $report.restartPid=$app.Id
                [MicStopProbe]::RaiseForSetup($editor.MainWindowHandle,$editor.Id)
                Start-Sleep -Milliseconds 500
                $probe.Setup($editor.MainWindowHandle,$editor.Id,$app.Id,$Native.IsPresent)
            }
        }elseif($app.HasExited){throw 'Unexpected application exit'}
    }
    $report.stage='observed'
    $report.pass=$true
}catch{
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    throw
}finally{
    if($probe){
        $report.input=$probe.input
        $report.output=$probe.output
        $report.focusStable=$probe.focusStable
        $report.cases=$probe.cases
    }
    $report|ConvertTo-Json -Depth 8|Set-Content "observations/mic-stop-$mode.json" -Encoding utf8
    Write-Host "MIC STOP $mode $($report.stage) pass=$($report.pass) $($report.error)"
    if($probe){$probe.Close()}
    if($app -and !$app.HasExited -and !$app.WaitForExit(3500)){$app.Kill()}
    if($editor -and !$editor.HasExited){$editor.Kill()}
    Remove-Item -LiteralPath $doc -Force -ErrorAction Ignore
    if($created){Remove-Item -LiteralPath $ini -Force -ErrorAction Ignore}
}
