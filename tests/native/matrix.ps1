# Run one suite per disposable, interactive Windows job. Do not reuse a desktop.
param(
    [ValidateSet('legacy','two','extra','chrome','editors','classic','web','office','more','orb','controls','stress','rapid','long','firefox','shortcuts','ssh','display','lex','cloud','route','dual','voice','levels','baseline','kiro','kirounc','micstop','micnative')]
    [string]$Suite='legacy'
)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted'){throw 'Isolated hosted desktop required'}
$null=New-Item -ItemType Directory -Force -Path observations

if(!(Test-Path 'pack/ImeSolo/ImeSolo.exe')){throw 'Stage portable in pack/ImeSolo first'}
if($Suite -eq 'route'){ & "$PSScriptRoot/route-standalone.ps1" }
if($Suite -eq 'lex'){ & "$PSScriptRoot/lex.ps1"; return }
if($Suite -ne 'legacy'){
    if(!(Test-Path './Glass.exe') -and !(Test-Path './build/Glass.exe')){throw 'Missing Glass.exe'}
    $env:CHECK_INSTALLED='1'
    $env:ORB_ENGLISH='0'
    $env:CHECK_FINAL_LANGUAGE=if($Suite -eq 'two'){'1'}else{'0'}
    $env:STRESS_HUD=if($Suite -in 'rapid','stress'){'1'}else{'0'}
    $env:RAPID_ONLY=if($Suite -eq 'rapid'){'1'}else{'0'}
    $env:PROBE_IME=if($Suite -eq 'controls'){'1'}else{'0'}
    $key='HKCU:\Software\Microsoft\Windows\CurrentVersion\Notifications\Settings\Windows.SystemToast.StartupApp'
    New-Item $key -Force|Out-Null
    New-ItemProperty $key -Name Enabled -PropertyType DWord -Value 0 -Force|Out-Null
}
Write-Host "DIAG Session=$((Get-Process -Id $PID).SessionId) interactive=$([Environment]::UserInteractive)"
& "$PSScriptRoot/setup-cable.ps1"
Get-Service Audiosrv,AudioEndpointBuilder,camSvc | Format-Table | Out-Host
# Enable capture consent solely in this throw-away runner with no physical microphone.
$cap='SOFTWARE\Microsoft\Windows\CurrentVersion\CapabilityAccessManager\ConsentStore\microphone'
foreach($key in @("HKCU:\$cap","HKCU:\$cap\NonPackaged","HKLM:\$cap")){
    if(!(Test-Path $key)){ $null=New-Item -Path $key -Force }
    Write-Host 'DIAG mic consent' $key (Get-ItemProperty -LiteralPath $key -ErrorAction SilentlyContinue).Value
    New-ItemProperty -Path $key -Name Value -PropertyType String -Value Allow -Force | Out-Null
}
Start-Service -Name camsvc -ErrorAction Continue
try {Restart-Service -Name Audiosrv -Force} catch {Start-Sleep 3; Start-Service -Name Audiosrv}
Start-Sleep -Seconds 3
Get-PnpDevice -Class AudioEndpoint | Format-Table -AutoSize | Out-Host
function Fetch($url,$name){
    curl.exe -fsSL --retry 3 --connect-timeout 15 --max-time 100 -o $name $url
    if($LASTEXITCODE){throw "Could not download $name"}
}
Fetch 'https://huggingface.co/spaces/k2-fsa/automatic-speech-recognition/resolve/main/test_wavs/aishell2/ID0012W0162.wav' 'speech.wav'
if((Get-FileHash speech.wav).Hash -ne 'aacdc76fc8b37bc2bdd1c05a4bfd42a5ac3333a53c06088abe9814fb1e5e0912'){throw 'WAV checksum'}
if($Suite -in 'orb','controls'){
    $env:ORB_INTERACTION='1'
    & "$PSScriptRoot/vendor.ps1" -WaitSeconds 55
    return
}
if($env:CHECK_INSTALLED -eq '1'){
    $env:CHECK_ORB='1'
    $env:SHORT_DICT='1'
    $env:SKIP_RESTORE='1'
    if($Suite -in 'route','cloud','ssh','display','dual','shortcuts','voice','levels','baseline','kiro','kirounc','micstop','micnative'){$env:USE_VENDOR='1'}
    & "$PSScriptRoot/vendor.ps1" -WaitSeconds 60
    $vendorState=Get-Content -Raw ./observations/vendor.json | ConvertFrom-Json
    if($vendorState.stage -ne 'pass' -or !$vendorState.registered -or !$vendorState.typed){
        throw "Blocked at iFlyIME setup ($($vendorState.stage)). No applications were tested."
    }
    $env:USE_VENDOR='1'
}

if($Suite -in 'voice','kiro','micnative'){
    try { & "$PSScriptRoot/voice-streaming.ps1" }
    catch {Write-Warning "Streaming setting not confirmed: $($_.Exception.Message)"}
}
switch($Suite){
    'micstop'   { & "$PSScriptRoot/mic-stop.ps1"; return }
    'micnative' { & "$PSScriptRoot/mic-stop.ps1" -Native; return }
    'voice'     { & "$PSScriptRoot/voice-shell.ps1"; return }
    'baseline'  { & "$PSScriptRoot/levels.ps1" -IncludeBaseline; return }
    'levels'    { & "$PSScriptRoot/levels.ps1"; return }
    'kirounc'   { & "$PSScriptRoot/kiro-control.ps1"; return }
    'kiro'      { & "$PSScriptRoot/kiro-remote.ps1"; return }
    'dual'      { & "$PSScriptRoot/dual.ps1"; & "$PSScriptRoot/display.ps1"; return }
    'route'     { & "$PSScriptRoot/route.ps1"; return }
    'cloud'     { & "$PSScriptRoot/cloud.ps1" -Phase control -IsolatedDesktop -InFlight; return }
    'ssh'       { & "$PSScriptRoot/ssh.ps1"; return }
    'display'   { & "$PSScriptRoot/display.ps1"; return }
    'web'       { & "$PSScriptRoot/web-run.ps1"; return }
    'firefox'   { & "$PSScriptRoot/web-run.ps1" -FirefoxOnly; return }
    'shortcuts' { & "$PSScriptRoot/shortcuts.ps1"; return }
    'editors'   { & "$PSScriptRoot/editors.ps1"; return }
    'office'    { & "$PSScriptRoot/office.ps1"; return }
    'classic'   { & "$PSScriptRoot/classic.ps1"; return }
    'more'      { & "$PSScriptRoot/more.ps1"; return }
}
if($Suite -eq 'chrome'){$env:ORB_STILL='1'}
function Invoke-LiveCase([string]$Test,[string]$Application,[string]$Label) {
    $rounds=if($Suite -in 'two','extra','chrome'){'zh','en'}elseif($Suite -eq 'long'){'5min'}else{'default'}
    foreach($round in $rounds){
        $env:ORB_ENGLISH=if($round -eq 'en'){'1'}else{'0'}
        $suffix=if($round -eq 'default'){''}else{"-$round"}
        $arguments=@{
            EditorExe=$Application
            PortableDir="$pwd\pack\ImeSolo"
            Wav="$pwd\speech.wav"
            Expected='立法机关采纳了第二种意见。'
            Report="$pwd\observations\$Label$suffix.json"
        }
        if($Suite -eq 'long'){$arguments.Repeats=68}
        try {
            & "$PSScriptRoot/$Test.ps1" @arguments
            Write-Host "RESULT $Label$suffix PASS"
        } catch {Write-Warning "RESULT $Label$suffix FAIL $($_.Exception.Message)"}
    }
}
if($Suite -in 'two','legacy','stress','rapid','long'){
    $names=if($Suite -eq 'long'){'Code'}else{'Code','Kiro'}
    foreach ($name in $names){
     try {
        if($name -eq 'Code'){
            $exe="$env:ProgramFiles\Microsoft VS Code\Code.exe"
            if(!(Test-Path $exe)){
                Fetch 'https://update.code.visualstudio.com/latest/win32-x64-archive/stable' 'editor.zip'
                $null=mkdir editor; tar.exe -xf editor.zip -C editor
                $exe="$pwd\editor\Code.exe"
            }
        } else {
            $meta=Invoke-RestMethod 'https://prod.download.desktop.kiro.dev/stable/metadata-win32-x64-user-stable.json'
            $u=$meta.releases[0].updateTo.url
            if(!$u.StartsWith('https://prod.download.desktop.kiro.dev/')){throw 'Unexpected IDE vendor URL'}
            Fetch $u 'KiroSetup.exe'
            if((Get-AuthenticodeSignature .\KiroSetup.exe).Status -ne 'Valid'){throw 'Unsigned Kiro'}
            $dest=Join-Path $env:RUNNER_TEMP 'Kiro'
            $p=Start-Process .\KiroSetup.exe -ArgumentList "/VERYSILENT /SUPPRESSMSGBOXES /NORESTART /MERGETASKS=!runcode /DIR=`"$dest`"" -PassThru
            if(!$p.WaitForExit(95000)){throw 'Installer timed out'}
            $exe="$dest\Kiro.exe"
        }
        Write-Host "DIAG $exe"
        if((Get-AuthenticodeSignature $exe).Status -ne 'Valid'){throw 'Editor signature'}
        Invoke-LiveCase run $exe $name
     } catch { Write-Warning "RESULT $name FAIL $($_.Exception.Message)" }
    }
}
if($Suite -in 'legacy','extra','chrome'){
    $editors=@{
      Notepad="$env:windir\System32\notepad.exe";
      Edge="${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe";
      Chrome="$env:ProgramFiles\Google\Chrome\Application\chrome.exe";
      Npp="$env:ProgramFiles\Notepad++\notepad++.exe"
    }
    foreach($name in 'Notepad','Edge','Chrome','Npp'){
     if($Suite -eq 'chrome' -and $name -ne 'Chrome'){continue}
     try {
        if($name -eq 'Npp' -and !(Test-Path $editors[$name])){
            $meta=Invoke-RestMethod 'https://api.github.com/repos/notepad-plus-plus/notepad-plus-plus/releases/latest'
            $asset=$meta.assets | Where-Object name -like '*portable.x64.zip' | Select-Object -First 1
            Fetch $asset.browser_download_url 'npp.zip'
            if("sha256:$((Get-FileHash npp.zip).Hash)" -ne $asset.digest){throw 'Notepad++ checksum'}
            Expand-Archive npp.zip .\npp
            $editors[$name]="$pwd\npp\notepad++.exe"
        }
        Invoke-LiveCase extra $editors[$name] $name
     } catch { Write-Warning "RESULT $name FAIL $($_.Exception.Message)" }
    }
}
