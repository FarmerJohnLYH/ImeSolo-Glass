# Child scope for cloud.ps1 only. The explicit request, hardware and hash checks
# precede this script. Never change any adapter or default firewall policy.
$exe=Join-Path $HomeDir 'iFlyVoice.exe'
if($Phase -ne 'control' -or !$IsolatedDesktop -or $env:USE_VENDOR -ne '1' -or
   $env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or !$env:RUNNER_TEMP -or
   $HomeDir -ne "${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756" -or !$report.link -or
   $report.wav -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912' -or
   (Get-Process iFlyIMEConfig,ImeSolo,iFlyVoice -ErrorAction Ignore)){
    throw 'Requires the prepared disposable vendor test desktop'
}
$state=Get-Content "$out/vendor.json" -Raw|ConvertFrom-Json
if($state.stage -ne 'pass' -or !$state.setupPid -or !$state.registered -or !$state.typed -or
   $state.signature -ne 'Valid' -or $state.sha256 -ne '9ad30c26291b6b3fe2f1dbbf92af989378c5571fafd252ce5beff27e47f12038'){
    throw 'Need exact newly installed signed vendor'
}
# The maximized Pinyin fixture from vendor.ps1 can cover every subsequent
# window once Windows' foreground timeout expires. Minimize only this known
# synthetic document before opening any client or measuring focus.
$fixture=@($state.frames | Where-Object label -eq 'committed' |
    ForEach-Object {$_.windows} | Where-Object {$_.process -eq 'notepad' -and $_.cls -eq 'Notepad' -and $_.visible})
if($fixture.Count -ne 1 -or (Get-Process -Id $fixture[0].pid).Path -ne "$env:windir\System32\notepad.exe"){
    throw 'Cannot identify the temporary Pinyin editor'
}
[CloudProbe]::MinimizeFixture($fixture[0].hwnd,$fixture[0].pid)
Start-Sleep -Milliseconds 480
$report.signatures=@{}
foreach($file in $expected.Keys){
    $sig=Get-AuthenticodeSignature -LiteralPath (Join-Path $HomeDir $file)
    $report.signatures[$file]=[string]$sig.Status
}
$report.stage='settings'
Voice-Settings $false
Voice-Settings $false -ReadOnly
function Label-Hash([string]$Name) {
    $b=[Drawing.Bitmap]::new("$out/cloud-$Name.png")
    try{
        $box=$b.Clone([Drawing.Rectangle]::new(107,162,135,22),[Drawing.Imaging.PixelFormat]::Format24bppRgb)
        try{
            $st=[IO.MemoryStream]::new()
            try{
                $box.Save($st,[Drawing.Imaging.ImageFormat]::Png)
                return [Convert]::ToHexString([Security.Cryptography.SHA256]::HashData($st.ToArray()))
            }finally{$st.Dispose()}
        }finally{$box.Dispose()}
    }finally{$b.Dispose()}
}
$report.labels=@{before=Label-Hash before;off=Label-Hash off;reopen=Label-Hash reopened}
if($report.labels.off -ne $report.labels.reopen -or $report.labels.before -eq $report.labels.off){throw 'Offline choice not persistently changed'}
$report.trials=@()
function Trial([string]$Kind) {
    $item=[ordered]@{kind=$Kind;complete=$false}
    $report.trials+=@($item)
    $app=$doc=$null
    $p=[CloudProbe]::new()
    try{
        if(Get-Process iFlyVoice,ImeSolo -ErrorAction Ignore){throw 'Test voice client already running'}
        if((Get-FileHash $exe).Hash -ne $expected['iFlyVoice.exe']){throw 'Executable changed'}
        $doc=Start-Process "$env:windir\System32\notepad.exe" -WindowStyle Maximized -PassThru
        Start-Sleep -Milliseconds 1900
        $doc.Refresh()
        $item.docPid=$doc.Id
        for($i=0;$i -lt 3;$i++){
            $doc.Refresh()
            [CloudProbe]::RaiseForSetup($doc.MainWindowHandle,$doc.Id)
            Start-Sleep -Milliseconds 180
            if([CloudProbe]::Owned($doc.Id,100,165)){
                [VendorProbe]::Click(100,165,$false)
                if([VendorProbe]::ForegroundPid() -eq $doc.Id){break}
            }
        }
        # No further targeting, focus changes or retries after this point.
        $item.focusPidBefore=[VendorProbe]::ForegroundPid()
        $p.Attach($doc.MainWindowHandle,$doc.Id)
        if($Kind -eq 'in-flight'){
            $p.SetControl([Action]{
                $null=Enable-NetFirewallRule -Name $rule -ErrorAction Stop
                Confirm-Isolation
            })
        }
        $app=Start-Process $exe -WorkingDirectory $HomeDir -ArgumentList 'source=2' -PassThru
        $p.Play($Wav,$HomeDir,$app,$true)
        if([VendorProbe]::ForegroundPid() -ne $doc.Id){throw 'Editor lost foreground'}
        $b=[Drawing.Bitmap]::new(780,142)
        $g=[Drawing.Graphics]::FromImage($b)
        try{$g.CopyFromScreen(0,0,0,0,$b.Size);$b.Save("$out/cloud-$Kind-note.png",[Drawing.Imaging.ImageFormat]::Png)}
        finally{$g.Dispose();$b.Dispose()}
        $item.complete=$true
    }catch{
        $item.error=$_.Exception.Message
        $item.line=$_.InvocationInfo.ScriptLineNumber
        $pidNow=[VendorProbe]::ForegroundPid()
        $item.foreground=(Get-Process -Id $pidNow -ErrorAction SilentlyContinue).ProcessName
    }finally{
        $item.probe=$p
        if($app -and !$app.HasExited){
            $null=$app.CloseMainWindow()
            if(!$app.WaitForExit(2200)){$app.Kill();$null=$app.WaitForExit(2200)}
        }
        if($doc -and !$doc.HasExited){$doc.Kill();$null=$doc.WaitForExit(2200)}
        Start-Sleep -Milliseconds 850
    }
}
# Some first runs display a separate Windows or vendor window before capture
# starts. Record a cold run independently; never silently retry test evidence.
$report.stage='cold-start'
Trial 'cold-start'
$report.cold=$report.trials[0]
$report.trials=@()
$report.stage='baseline'
Trial 'online'
$report.stage='program-control'
$rule='ImeSolo-Cloud-Test-'+[guid]::NewGuid().ToString('N')
$report.ruleRemoved=$false
$report.ruleActive=$false
function Confirm-Isolation {
    $active=Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore -ErrorAction Stop
    $application=$active | Get-NetFirewallApplicationFilter -ErrorAction Stop
    if(!$active -or $active.Direction -ne 'Outbound' -or $active.Action -ne 'Block' -or
       [string]$active.Enabled -ne 'True' -or [Environment]::ExpandEnvironmentVariables($application.Program) -ne $exe){
       throw 'Program-only outbound isolation is not active'
    }
    $report.ruleActive=$true
}
try{
    $initialState=if($InFlight){'False'}else{'True'}
    $null=New-NetFirewallRule -Name $rule -DisplayName $rule -Direction Outbound -Action Block -Program $exe -Profile Any -Enabled $initialState -ErrorAction Stop
    Start-Sleep -Seconds 1
    if($InFlight){
        $report.inFlight=$true
        if([string](Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore -ErrorAction Stop).Enabled -ne 'False'){
            throw 'Cannot arm program-level trial'
        }
        Trial 'in-flight'
    }else{
        Confirm-Isolation
        Trial 'blocked'
    }
}finally{
    if(Get-NetFirewallRule -Name $rule -ErrorAction SilentlyContinue){
        Remove-NetFirewallRule -Name $rule -ErrorAction Stop
    }
    Start-Sleep -Milliseconds 1400
    $report.ruleRemoved=!(Get-NetFirewallRule -Name $rule -PolicyStore ActiveStore -ErrorAction SilentlyContinue)
}
if(!$report.ruleRemoved){throw 'Rule cleanup not verified'}
$report.stage='reconnected'
Trial 'restored-network'
$report.stage='captured'
$report.complete=(@($report.trials|Where-Object complete).Count -eq 3)
