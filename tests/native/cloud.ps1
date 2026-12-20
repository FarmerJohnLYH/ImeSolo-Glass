# User-initiated observation only. Never launch this on a personal desktop.
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('observe','blocked','online','control')][string]$Phase,
    [Parameter(Mandatory)][switch]$IsolatedDesktop,
    [string]$HomeDir="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756",
    [string]$Wav='speech.wav',
    [switch]$InFlight,
    [string]$ReportDir='observations'
)
$ErrorActionPreference='Stop'
if($InFlight -and $Phase -ne 'control'){throw 'In-flight probe requires isolated controls'}
if(!$IsolatedDesktop -or !$IsWindows -or ![Environment]::UserInteractive -or ![Environment]::Is64BitProcess){
    throw 'Use 64-bit PowerShell 7 in a new interactive Windows test VM'
}
$null=New-Item -Path $ReportDir -ItemType Directory -Force
$out=(Resolve-Path $ReportDir).Path
$report=[ordered]@{stage='preflight';phase=$Phase;complete=$false;sha=@{};route='unconfirmed';originalInstalled=$false}
$cfg=$voice=$editor=$null
$expected=@{
    'iFlyVoice.exe'='7de9ec1dfc6d17c07beaa2671cfd9b8ec4d35efdf006cd3f3247ebde5d05ac1d'
    'iFlySpeechLogic.dll'='7eb19ad64ef7285bd953198a5c622a58c76952b445ea5819cc92deb23e26d181'
    'iFlyIMEConfig.exe'='e8254b734036e6573f0d23a29efb38e887251adf0f3ecb6b4a9d23540b28fbfc'
}
function Offline-Files {
    @(Get-ChildItem -LiteralPath $HomeDir -Recurse -Force | Where-Object {
        $_.Name -in 'esr','msc','EdgeEsr.dll','EdgeMlp.dll','msc.dll'
    } | Select-Object -ExpandProperty Name -Unique)
}
function Voice-Settings([bool]$Restore,[switch]$ReadOnly) {
    $program=Join-Path $HomeDir 'iFlyIMEConfig.exe'
    $script:cfg=Start-Process -FilePath $program -WorkingDirectory $HomeDir -ArgumentList '--select 5' -PassThru
    Start-Sleep -Milliseconds 2400
    $w=[VendorProbe]::Windows()|Where-Object {$_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -eq 940 -and $_.height -eq 580}|Select-Object -First 1
    if(!$w -or (Get-Process -Id $w.pid).Path -ne $program){throw 'Unexpected vendor settings frame'}
    $script:cfg=Get-Process -Id $w.pid
    if([VendorProbe]::ForegroundPid() -ne $w.pid -and [CloudProbe]::Owned($w.pid,$w.x+210,$w.y+20)){
        [VendorProbe]::Click(($w.x+210),($w.y+20),$false)
    }
    function Wait-Settings([string]$Part){
        for($i=0;$i -lt 12;$i++){
            if([VendorProbe]::ForegroundPid() -eq $w.pid){return}
            if($Restore -and $i -in 1,6){[CloudProbe]::RestoreSettings($w.hwnd,$w.pid)}
            if($i -in 3,8 -and [CloudProbe]::Owned($w.pid,$w.x+305,$w.y+24)){
                [VendorProbe]::Click(($w.x+305),($w.y+24),$false)
            }
            Start-Sleep -Milliseconds 120
        }
        $pnow=[VendorProbe]::ForegroundPid()
        $current=(Get-Process -Id $pnow -ErrorAction Ignore).ProcessName
        if($Restore -and $Part -like 'click-85-*' -and [CloudProbe]::Owned($w.pid,$w.x+85,$w.y+431)){
            [VendorProbe]::Click(($w.x+85),($w.y+431),$false)
            if([VendorProbe]::ForegroundPid() -eq $w.pid){return}
        }
        throw "Not foreground at $Part ($current)"
    }
    function Click-Setting([int]$X,[int]$Y){
        Wait-Settings "click-$X-$Y"
        [VendorProbe]::Click(($w.x+$X),($w.y+$Y),$false)
    }
    function Crop-Voice([string]$Name) {
        Wait-Settings $Name
        $b=[Drawing.Bitmap]::new(700,260)
        $g=[Drawing.Graphics]::FromImage($b)
        try{$g.CopyFromScreen(($w.x+171),($w.y+85),0,0,$b.Size);$b.Save("$out/cloud-$Name.png",[Drawing.Imaging.ImageFormat]::Png)}
        finally{$g.Dispose();$b.Dispose()}
    }
    try{
        Click-Setting 85 431
        if($ReadOnly){Crop-Voice 'reopened';return}
        if(!$Restore){Crop-Voice 'before'}
        Click-Setting 439 257
        $dropdown=[VendorProbe]::Windows() |Where-Object {
            $_.visible -and $_.pid -eq $w.pid -and $_.x -le ($w.x+310) -and $_.y -le ($w.y+289) -and
            $_.width -lt 215 -and $_.height -ge 128 -and $_.height -le 161 -and
            ($_.x+$_.width) -gt ($w.x+310) -and ($_.y+$_.height) -gt ($w.y+396)
        } | Select-Object -First 1
        if(!$dropdown){throw 'Unexpected offline voice choices'}
        if($Restore){Click-Setting 310 326;Crop-Voice 'restored'}
        else{$report.requestedOff=$true;Click-Setting 310 395;Crop-Voice 'off'}
    }finally{if(!$cfg.HasExited){$null=$cfg.CloseMainWindow()}; Start-Sleep -Milliseconds 850}
}
try {
    Add-Type -Path "$PSScriptRoot/cloud.cs"
    $probe=[CloudProbe]::new()
    $probe.CableOnly()
    $HomeDir=(Resolve-Path -LiteralPath $HomeDir).Path
    $Wav=(Resolve-Path -LiteralPath $Wav).Path
    $report.wav=(Get-FileHash -LiteralPath $Wav).Hash.ToLowerInvariant()
    if($report.wav -notin 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912','a1bd32dc78493c123f9625a66deee562aed2895f53fbc39f2cca3be7e6f4f20f'){throw 'Only verified public WAVs allowed'}
    foreach($file in $expected.Keys){
        $hash=(Get-FileHash -LiteralPath (Join-Path $HomeDir $file)).Hash.ToLowerInvariant()
        $report.sha[$file]=$hash
        if($hash -ne $expected[$file]){throw "Unexpected $file"}
    }
    if(Get-Process -Name iFlyVoice,ImeSolo -ErrorAction SilentlyContinue){throw 'Pre-existing voice client'}
    $report.excludedBefore=@(Offline-Files)
    $report.originalInstalled=(Test-Path "${env:ProgramFiles(x86)}\iFlytek\iFlyIME") -or [bool](Get-Process iFlyInput -ErrorAction Ignore)
    $report.link=[Net.NetworkInformation.NetworkInterface]::GetIsNetworkAvailable()
    if(($Phase -eq 'blocked') -eq $report.link){throw 'Invalid external network state'}
    if($Phase -eq 'control'){
        & "$PSScriptRoot/cloud-control.ps1"
        return
    }
    if($Phase -ne 'observe' -and ($report.excludedBefore.Count -or $report.originalInstalled)){throw 'Control requires clean copy, no model or installation'}
    if($Phase -eq 'observe' -and $env:RUNNER_ENVIRONMENT -eq 'github-hosted' -and $env:USE_VENDOR -eq '1'){
        $report.stage='settings'
        $state=Get-Content ./observations/vendor.json -Raw | ConvertFrom-Json
        if($state.stage -ne 'pass' -or !$state.setupPid -or !$state.registered -or !$state.typed){throw 'Require same fresh vendor install'}
        if(!(Get-Process iFlyIMEConfig -ErrorAction Ignore)){
            try{Voice-Settings $false;$report.requestedOff=$true}
            catch{$report.settingError=$_.Exception.Message}
        }
    }
    $report.stage='notepad'
    $editor=Start-Process "$env:windir\System32\notepad.exe" -WindowStyle Maximized -PassThru
    Start-Sleep -Seconds 2
    $editor.Refresh()
    $probe.Attach($editor.MainWindowHandle,$editor.Id)
    $report.stage='speech'
    $voice=Start-Process (Join-Path $HomeDir 'iFlyVoice.exe') -WorkingDirectory $HomeDir -ArgumentList 'source=2' -PassThru
    $probe.Play($Wav,$HomeDir,$voice,$report.link)
    $report.stage='observed';$report.complete=$true
} catch {
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
} finally {
    if($voice -and !$voice.HasExited){
        $null=$voice.CloseMainWindow()
        if(!$voice.WaitForExit(2500)){$voice.Kill();$null=$voice.WaitForExit(1800)}
    }
    if($editor -and !$editor.HasExited){$editor.Kill();$null=$editor.WaitForExit(2000)}
    if($report.requestedOff){
        Start-Sleep -Milliseconds 1500
        for($j=0;$j -lt 2;$j++){
            try{
                Voice-Settings $true
                $report.restoreRequested=$true
                break
            }catch{
                if($j){$report.restoreError=$_.Exception.Message}
                else{$report.restoreRetry=$_.Exception.Message;Start-Sleep -Seconds 2}
            }
        }
    }
    if($probe -and $Phase -ne 'control'){$report.probe=$probe}
    if(Test-Path -LiteralPath $HomeDir){$report.excludedAfter=@(Offline-Files)}
    $report | ConvertTo-Json -Depth 6 | Set-Content -LiteralPath "$out/cloud-$Phase.json" -Encoding utf8
    Write-Host "Official client trial: $($report.stage) $($report.error)"
}
