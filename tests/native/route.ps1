# Single-use desktop only. The test has no access to existing settings files.
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or
   $env:USE_VENDOR -ne '1' -or !(Get-Content observations/vendor.json -Raw|ConvertFrom-Json).typed -or
   (Get-Process ImeSolo,iFlyIMEConfig -ErrorAction Ignore)){throw 'Expected an isolated desktop after vendor.ps1'}
Add-Type -Path "$PSScriptRoot/route.cs"
$dir=(Resolve-Path pack/ImeSolo).Path
$exe="$dir/ImeSolo.exe"
$ini="$dir/ImeSolo.ini"
$cfg="${env:ProgramFiles(x86)}\iFlytek\iFlyIME\3.0.1756\iFlyIMEConfig.exe"
$note=[VendorProbe]::Windows()|Where-Object {$_.visible -and $_.cls -eq 'Notepad' -and $_.process -eq 'notepad'}|Select-Object -First 1
if(!$note -or (Test-Path $ini)){throw 'Missing test editor or existing config'}
[IO.File]::WriteAllText($ini,"[Keys]`r`nShortcut=369`r`n[Features]`r`nPolish=1`r`n[QA]`r`nOther=preserve`r`n",[Text.Encoding]::ASCII)
$report=[ordered]@{pass=$false;exeSHA256=(Get-FileHash $exe).Hash;launches=@();steps=@();choices=@();preserved=$false}
function Start-App {
    $script:app=Start-Process $exe -WorkingDirectory $dir -ArgumentList '--background' -PassThru
    [RouteUI]::Start($app.Id)
    $report.launches+=@($app.Id)
}
function Stop-App {
    [RouteUI]::Stop()
    if(!$app.WaitForExit(6500)){throw 'Quit failed'}
    Start-Sleep -Milliseconds 420
}
function Frame([string]$label){
    & "$PSScriptRoot/snapshot.ps1" "route-$label"
    if(!(Test-Path "observations/route-$label.png")){throw 'Screenshot missing'}
}
function Check-Config([int]$expected) {
    $data=[IO.File]::ReadAllText($ini)
    foreach($field in 'Shortcut=369','Polish=1','Other=preserve'){
        if($data -notmatch "(?m)^$field`r?$"){throw "Changed $field"}
    }
    if($data -notmatch "(?m)^\[Interface\]\r?\nRightClickOriginal=$expected\r?$"){throw 'Unexpected INI mode'}
}
function Document {
    [RouteUI]::Document([Convert]::ToInt64($note.hwnd,16))
}
function Choice([string]$label,[int]$command,[bool]$expected) {
    Document
    $checked=[RouteUI]::Open()
    Frame $label
    if($checked -ne $expected){throw "Check mark mismatch at $label"}
    $text=[RouteUI]::Select($command)
    $report.choices+=@([ordered]@{label=$label;id=$command;checked=$checked;title=$text;app=$app.Id})
}
function Page([string]$label,[bool]$stock,[bool]$orb=$true){
    if($orb){ Document; [RouteUI]::Orb() }
    $step=[ordered]@{label=$label;app=$app.Id;orb=$orb;foreground=$false}
    if($stock){
        $end=[DateTime]::UtcNow.AddSeconds(10)
        do {
            Start-Sleep -Milliseconds 120
            $w=[VendorProbe]::Windows() | Where-Object { $_.visible -and $_.process -eq 'iFlyIMEConfig' -and $_.width -eq 940 -and $_.height -eq 580 } | Select-Object -First 1
        } while(!$w -and [DateTime]::UtcNow -lt $end)
        if(!$w -or [RouteUI]::Enhanced()){throw 'Expected only original UI'}
        $proc=Get-Process -Id $w.pid
        $cmd=(Get-CimInstance Win32_Process -Filter "ProcessId=$($w.pid)" -Property CommandLine).CommandLine
        if($proc.Path -ne $cfg -or $proc.SessionId -ne $app.SessionId -or $cmd -notmatch '(?:^|\s)--select\s+1\s*$'){throw 'Wrong native settings owner or arguments'}
        $step.program='iFlyIMEConfig.exe'
        $step.args='--select 1'
        $step.sha=(Get-FileHash $cfg).Hash
        $step.owner=$w.pid
        $wnd=[Convert]::ToInt64($w.hwnd,16)
        Start-Sleep -Milliseconds 1000
    }else{
        $wnd=[RouteUI]::Editor()
        if([VendorProbe]::Windows()|Where-Object {$_.visible -and $_.process -eq 'iFlyIMEConfig'}){throw 'Second panel visible'}
        $step.program='ImeSolo.exe'
        $step.owner=$app.Id
        $step.window='ImeSolo.Keys'
    }
    if([VendorProbe]::ForegroundPid() -ne $step.owner){throw "Panel lacks focus $label"}
    $step.foreground=$true
    Frame $label
    [RouteUI]::Close($wnd,$step.owner)
    $report.steps+=@($step)
}
try {
    Start-App
    Page '01-default' $true
    Choice '02-toggle-off' 11 $true
    Check-Config 0
    Page '03-enhanced' $false
    Stop-App
    Document
    Start-App
    Page '04-restart' $false
    Choice '05-direct' 302 $false
    Page '06-native' $true $false
    Check-Config 0
    Choice '07-toggle-on' 11 $false
    Check-Config 1
    Stop-App
    Document
    Start-App
    Page '08-restart' $true
    Choice '09-back' 5 $true
    Page '10-enhanced' $false $false
    Check-Config 1
    $before=(Get-FileHash $ini).Hash
    [IO.File]::SetAttributes($ini,[IO.FileAttributes]::ReadOnly)
    try { Choice '11-readonly' 11 $true }
    finally { [IO.File]::SetAttributes($ini,[IO.FileAttributes]::Normal) }
    if((Get-FileHash $ini).Hash -ne $before){throw 'Write to read-only config'}
    Check-Config 1
    Page '12-unchanged' $true
    Stop-App
    $report.preserved=$true
    $report.pass=$true
} catch {
    $report.error=$_.Exception.Message
    $report.line=$_.InvocationInfo.ScriptLineNumber
    $report.trace=$_.ScriptStackTrace
    Write-Warning "Route $($report.error) $($report.trace)"
    Frame 'error'
} finally {
    $report|ConvertTo-Json -Depth 6|Set-Content observations/route.json -Encoding utf8
    if($app -and !$app.HasExited){$app.Kill()}
}
