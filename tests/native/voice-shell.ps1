# Run only after matrix.ps1 has verified a fresh, logged-out vendor install.
# The only audio permitted here is a pinned public Mandarin fixture.
$ErrorActionPreference='Stop'
if(!$IsWindows -or !$env:GITHUB_ACTIONS -or $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or
   ![Environment]::UserInteractive -or ![Environment]::Is64BitProcess -or $env:USE_VENDOR -ne '1'){
    throw 'Requires the disposable Windows voice test desktop'
}
$report=[ordered]@{stage='preflight';pass=$false;frames=@();sha=@{}}
$app=$editor=$probe=$null
$dir=(Resolve-Path pack/ImeSolo).Path
$exe=Join-Path $dir ImeSolo.exe
$ini=Join-Path $dir ImeSolo.ini
$voiceExe="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756\iFlyVoice.exe"
$doc=Join-Path $env:RUNNER_TEMP ("voice-shell-"+[guid]::NewGuid()+".txt")
function Save-Frame([string]$Label){
    $frame=@([VendorProbe]::Windows()|Where-Object {$_.process -eq 'iFlyVoice' -and $_.cls -eq 'BaseGui'}|
        Select-Object pid,cls,visible,x,y,width,height,@{n='region';e={[VoiceShellProbe]::Region($_.hwnd)}},@{n='voicePanel';e={$_.title -eq '语音悬浮窗'}})
    $report.frames+=@([ordered]@{label=$Label;windows=$frame})
    & "$PSScriptRoot/snapshot.ps1" "voice-shell-$Label"
}
try{
    $vendor=Get-Content observations/vendor.json -Raw | ConvertFrom-Json
    if(!$vendor.typed -or !$vendor.registered -or $vendor.stage -ne 'pass' -or !$vendor.setupPid -or
       (Get-Process ImeSolo,iFlyVoice,iFlyIMEConfig -ErrorAction Ignore) -or (Test-Path $ini)){
        throw 'Expected clean, verified original IME installation and clean staged portable'
    }
    $wav=(Resolve-Path speech.wav).Path
    foreach($path in $wav,$voiceExe,$exe){$report.sha[(Split-Path $path -Leaf)]=(Get-FileHash $path).Hash}
    if($report.sha['speech.wav'] -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912' -or
       $report.sha['iFlyVoice.exe'] -ne '7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d'){
        throw 'Unexpected speech or official voice executable'
    }
    $source=Get-Content -Raw "$PSScriptRoot/cloud.cs"
    if(!$source.Contains('public sealed class CloudProbe {')){throw 'Cloud probe adapter needs updating'}
    Add-Type -TypeDefinition ($source.Replace('public sealed class CloudProbe {','public sealed partial class VoiceShellProbe {')+
        [Environment]::NewLine+(Get-Content -Raw "$PSScriptRoot/voice-shell.cs"))
    $probe=[VoiceShellProbe]::new()
    $probe.CableOnly()
    $report.stage='launch'
    [IO.File]::WriteAllText($ini,"[Keys]`r`nShortcut=369`r`n[Interface]`r`nShowHud=1`r`n[Voice]`r`nNative=1`r`n",[Text.Encoding]::ASCII)
    $app=Start-Process $exe -WorkingDirectory $dir -PassThru
    Start-Sleep -Milliseconds 1600
    if($app.HasExited){throw 'Shell exited prematurely'}
    [IO.File]::WriteAllText($doc,'AB',[Text.Encoding]::ASCII)
    $editor=Start-Process "$env:windir\System32\notepad.exe" -ArgumentList ('"'+$doc+'"') -WindowStyle Maximized -PassThru
    Start-Sleep -Milliseconds 1800
    $editor.Refresh()
    [VoiceShellProbe]::RaiseForSetup($editor.MainWindowHandle,$editor.Id)
    Start-Sleep -Milliseconds 500
    $report.profile=[VendorProbe]::Active()
    $probe.Open($editor.MainWindowHandle,$editor.Id,$app.Id,$voiceExe)
    Save-Frame '01-ready'
    $report.stage='start'
    $probe.Toggle($false)
    for($i=0;$i -lt 65;$i++){
        $probe.Step(95)
        if($i -ge 12 -and $probe.panelVisible -and $probe.warmMic -ge 2){break}
    }
    Save-Frame '02-start'
    if(!$probe.exactProcess -or !$probe.panelVisible){throw 'No live official voice panel after hotkey'}
    $report.stage='play'
    $probe.PlayFixture($wav,[Action]{Save-Frame '03-audio'})
    $probe.Step(1800)
    Save-Frame '04-tail'
    $report.stage='stop'
    $probe.Toggle($true)
    for($i=0;$i -lt 90;$i++){
        $probe.Step(95)
        if(!$probe.panelVisible -and !$probe.hudVisible -and !$probe.mic -and $probe.text -eq $probe.expected){break}
    }
    $probe.Finish()
    Save-Frame '05-final'
    $report.exactPunctuation=$probe.text -ceq $probe.expected
    $report.checks=[ordered]@{
        original=$probe.exactProcess -and $probe.activeSamples -gt 0 -and $probe.played
        masked=$probe.masked -gt 0 -and $probe.unmaskedDuringAudio -eq 0
        artMasked=$probe.artSeen -gt 0 -and $probe.artUnmaskedDuringAudio -eq 0
        paired=$probe.playSamples -gt 0 -and $probe.missingPairDuringAudio -eq 0 -and $probe.bothMaskedDuringAudio -eq $probe.playSamples
        streaming=$probe.partialPrefix -and $probe.firstPrefixMs -ge 0 -and $probe.firstPrefixMs -lt ($probe.audioEnd-$probe.audioStart)
        hud=$probe.maskedWithHud -gt 0 -and $probe.hudWhilePlaying -gt 0
        focus=$probe.focusStable
        text=$report.exactPunctuation -or $probe.text -ceq $probe.expected.Replace('。立','，立')
        caret=$probe.caretExact
        stopped=$probe.stopAt -ge 0 -and !$probe.panelVisible -and !$probe.hudVisible -and !$probe.mic
        alive=!$app.HasExited
    }
    $report.pass=$report.checks.Values -notcontains $false
    $report.stage='observed'
}catch{
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    if($editor){try{Save-Frame 'error'}catch{}}
}finally{
    if($probe){$probe.Close();$report.probe=$probe}
    $report|ConvertTo-Json -Depth 8|Set-Content observations/voice-shell.json -Encoding utf8
    Write-Host "VOICE SHELL $($report.stage) pass=$($report.pass) $($report.error)"
    if($app -and !$app.HasExited -and !$app.WaitForExit(2500)){$app.Kill()}
    if($editor -and !$editor.HasExited){$editor.Kill()}
    Remove-Item -LiteralPath $doc -Force -ErrorAction Ignore
}
