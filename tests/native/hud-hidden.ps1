# Run after shortcuts.ps1 in the same interactive, disposable matrix desktop.
# The application and original Desktop.cs stay unchanged. This separate adapter
# inverts only the expected HUD visibility and uses the orb as the start signal.
param([Parameter(Mandatory)][string]$PortableDir)
$ErrorActionPreference='Stop'
if($env:RUNNER_ENVIRONMENT -ne 'github-hosted' -or ![Environment]::UserInteractive -or
   $env:CHECK_ORB -ne '1' -or !(Get-Content observations/vendor.json -Raw|ConvertFrom-Json).typed -or
   (Get-Process ImeSolo,iFlyIMEConfig -ErrorAction Ignore)){throw 'Expected prepared isolated desktop'}
$root=Join-Path $env:RUNNER_TEMP ('hidden-hud-'+[guid]::NewGuid())
$oldMode=$env:USE_VENDOR
$null=New-Item -ItemType Directory -Path $root
try {
    $env:USE_VENDOR='1'
    $src=Get-Content -Raw "$PSScriptRoot/Desktop.cs"
    $changes=[ordered]@{
        'if(stage!="04-stop")Check(s.hudVisible==(stage=="02-start"||stage=="03-partial"),'='Check(!s.hudVisible,'
        'Check(startOverlay&&stopOverlay,"missing HUD while starting or stopping");'='Check(!startOverlay&&!stopOverlay,"HUD appeared while disabled");'
        'while(checkOrb&&(OrbState()!=2||!IsWindowVisible(tray)))'='while(checkOrb&&OrbState()!=2)'
        'Alt+F2 did not show the recording HUD and orb.'='Alt+F2 did not show the recording orb.'
        'recording HUD and orb ready'='recording orb ready with HUD disabled'
        'Check(overlaySamples>0,"dictation overlay missing");'='Check(overlaySamples==0,"HUD appeared while disabled");'
    }
    foreach($entry in $changes.GetEnumerator()){
        if(!$src.Contains($entry.Key)){throw "Desktop adapter expected $($entry.Key)"}
        $src=$src.Replace($entry.Key,$entry.Value)
    }
    Set-Content -Path "$root/Desktop.cs" -Value $src -Encoding UTF8
    $run=Get-Content -Raw "$PSScriptRoot/extra.ps1"
    $key='[Keys]`r`nShortcut=369'
    if(!$run.Contains($key)){throw 'No temporary binding to augment'}
    $run.Replace($key,$key+'`r`n[Interface]`r`nShowHud=0')|Set-Content "$root/hidden.ps1" -Encoding UTF8
    Copy-Item "$PSScriptRoot/runtime.ps1","$PSScriptRoot/snapshot.ps1" -Destination $root
    & "$root/hidden.ps1" -EditorExe "$env:windir\System32\notepad.exe" -PortableDir $PortableDir -Wav "$pwd/speech.wav" -Expected '立法机关采纳了第二种意见。' -Report "$pwd/observations/Notepad-hidden.json" | Out-Null
} finally {
    $env:USE_VENDOR=$oldMode
    Remove-Item $root -Recurse -Force -ErrorAction SilentlyContinue
}
